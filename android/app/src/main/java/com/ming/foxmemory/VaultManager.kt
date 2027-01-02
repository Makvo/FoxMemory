package com.ming.foxmemory

import android.content.Context
import android.util.Base64
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.Cipher
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/**
 * Byte-for-byte compatible with FoxMemory iOS VaultManager.swift ("FMX1" format):
 *  - Metadata file: foxmemory_vault.json (version, saltBase64, iterations, wrappedKeyBase64)
 *  - KDF: PBKDF2-HMAC-SHA256 -> 32-byte KEK
 *  - Wrapped masterKey: AES-256-GCM combined (12-byte nonce || ciphertext || 16-byte tag)
 *  - Encrypted file (.enc):
 *      Header (16 bytes): "FMX1" (4) + chunkSize UInt32 LE (4) + originalSize UInt64 LE (8)
 *      Chunks: blockLen UInt32 LE (4) + combined (12-byte nonce || ciphertext || 16-byte tag)
 *      AAD per chunk: "FMX1" (4) + chunkIndex UInt64 LE (8)
 */
class VaultManager(private val context: Context) {
    companion object {
        private val MAGIC_BYTES = byteArrayOf(0x46, 0x4D, 0x58, 0x31) // "FMX1"
        const val VAULT_FILE_NAME = "foxmemory_vault.json"
        private const val GCM_TAG_BITS = 128
        private const val NONCE_SIZE = 12

        fun isEncryptedFile(file: File): Boolean =
            file.extension.equals("enc", ignoreCase = true)

        fun hasValidFMX1Header(file: File): Boolean {
            if (!file.isFile || file.length() < 16) return false
            return try {
                FileInputStream(file).use { input ->
                    val buf = ByteArray(4)
                    val read = input.read(buf)
                    read == 4 && buf.contentEquals(MAGIC_BYTES)
                }
            } catch (_: Exception) {
                false
            }
        }

        private fun makeAAD(chunkIndex: Long): ByteArray {
            val buf = ByteBuffer.allocate(12).order(ByteOrder.LITTLE_ENDIAN)
            buf.put(MAGIC_BYTES)
            buf.putLong(chunkIndex)
            return buf.array()
        }

        private fun readFully(input: FileInputStream, dest: ByteArray): Int {
            var total = 0
            while (total < dest.size) {
                val n = input.read(dest, total, dest.size - total)
                if (n <= 0) break
                total += n
            }
            return total
        }

        private fun deriveKey(passcode: String, salt: ByteArray, iterations: Int): SecretKeySpec {
            val spec = PBEKeySpec(passcode.toCharArray(), salt, iterations, 256)
            val factory = SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            val keyBytes = factory.generateSecret(spec).encoded
            return SecretKeySpec(keyBytes, "AES")
        }

        private fun decryptCombined(combined: ByteArray, key: SecretKeySpec, aad: ByteArray?): ByteArray {
            require(combined.size > NONCE_SIZE + 16) { "密文数据块长度无效" }
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            val spec = GCMParameterSpec(GCM_TAG_BITS, combined, 0, NONCE_SIZE)
            cipher.init(Cipher.DECRYPT_MODE, key, spec)
            if (aad != null) {
                cipher.updateAAD(aad)
            }
            return cipher.doFinal(combined, NONCE_SIZE, combined.size - NONCE_SIZE)
        }
    }

    private var masterKey: SecretKeySpec? = null
    private var unlockedForDir: String? = null

    val tempDecryptedDir: File
        get() = File(context.cacheDir, "fm_decrypted").apply { mkdirs() }

    fun vaultMetadataFile(accountDir: File, fallbackRootDir: File): File? {
        val local = File(accountDir, VAULT_FILE_NAME)
        if (local.isFile) return local
        val root = File(fallbackRootDir, VAULT_FILE_NAME)
        if (root.isFile) return root
        return null
    }

    fun isVaultConfigured(accountDir: File, fallbackRootDir: File): Boolean =
        vaultMetadataFile(accountDir, fallbackRootDir) != null

    fun isUnlockedFor(accountDir: File): Boolean =
        masterKey != null && unlockedForDir == accountDir.absolutePath

    val isUnlocked: Boolean get() = masterKey != null

    fun lock() {
        masterKey = null
        unlockedForDir = null
        wipeTempDecryptedFiles()
    }

    fun wipeTempDecryptedFiles() {
        try {
            File(context.cacheDir, "fm_decrypted").deleteRecursively()
        } catch (_: Exception) {
        }
    }

    fun unlockWithPasscode(passcode: String, accountDir: File, fallbackRootDir: File): Boolean {
        val metaFile = vaultMetadataFile(accountDir, fallbackRootDir) ?: return false
        return try {
            val json = JSONObject(metaFile.readText(Charsets.UTF_8))
            val salt = Base64.decode(json.getString("saltBase64"), Base64.DEFAULT)
            val iterations = json.getInt("iterations")
            val wrapped = Base64.decode(json.getString("wrappedKeyBase64"), Base64.DEFAULT)

            val kek = deriveKey(passcode, salt, iterations)
            val rawMaster = decryptCombined(wrapped, kek, aad = null)
            if (rawMaster.size != 32) return false

            masterKey = SecretKeySpec(rawMaster, "AES")
            unlockedForDir = accountDir.absolutePath
            true
        } catch (_: Exception) {
            false
        }
    }

    fun decryptFileToByteArray(file: File): ByteArray {
        val key = masterKey ?: throw IllegalStateException("密钥库未解锁")
        FileInputStream(file).use { input ->
            val header = ByteArray(16)
            require(readFully(input, header) == 16 && header.copyOfRange(0, 4).contentEquals(MAGIC_BYTES)) {
                "加密文件格式无效（非 FMX1）"
            }
            val origSize = ByteBuffer.wrap(header, 8, 8).order(ByteOrder.LITTLE_ENDIAN).long
            val out = ByteArrayOutputStream(
                if (origSize in 1 until 64_000_000L) origSize.toInt() else 65_536
            )
            val lenBuf = ByteArray(4)
            var chunkIndex = 0L
            while (true) {
                val lenRead = readFully(input, lenBuf)
                if (lenRead == 0) break
                require(lenRead == 4) { "加密数据块长度头不完整" }
                val blockLen = ByteBuffer.wrap(lenBuf).order(ByteOrder.LITTLE_ENDIAN).int
                require(blockLen > 0) { "加密数据块长度异常" }
                val combined = ByteArray(blockLen)
                require(readFully(input, combined) == blockLen) { "加密数据块不完整" }
                val plain = decryptCombined(combined, key, makeAAD(chunkIndex))
                out.write(plain)
                chunkIndex++
            }
            return out.toByteArray()
        }
    }

    fun decryptFileToTempFile(file: File, preferredExtension: String): File {
        val key = masterKey ?: throw IllegalStateException("密钥库未解锁")
        val sha = MessageDigest.getInstance("SHA-256")
            .digest(file.absolutePath.toByteArray(Charsets.UTF_8))
            .take(8)
            .joinToString("") { "%02x".format(it) }
        val outFile = File(tempDecryptedDir, "$sha.$preferredExtension")
        if (outFile.isFile && outFile.length() > 0) {
            return outFile
        }
        val tmpFile = File(tempDecryptedDir, "$sha.$preferredExtension.tmp")
        if (tmpFile.exists()) tmpFile.delete()

        FileInputStream(file).use { input ->
            val header = ByteArray(16)
            require(readFully(input, header) == 16 && header.copyOfRange(0, 4).contentEquals(MAGIC_BYTES)) {
                "加密文件格式无效（非 FMX1）"
            }
            FileOutputStream(tmpFile).use { output ->
                val lenBuf = ByteArray(4)
                var chunkIndex = 0L
                while (true) {
                    val lenRead = readFully(input, lenBuf)
                    if (lenRead == 0) break
                    require(lenRead == 4) { "加密数据块长度头不完整" }
                    val blockLen = ByteBuffer.wrap(lenBuf).order(ByteOrder.LITTLE_ENDIAN).int
                    require(blockLen > 0) { "加密数据块长度异常" }
                    val combined = ByteArray(blockLen)
                    require(readFully(input, combined) == blockLen) { "加密数据块不完整" }
                    val plain = decryptCombined(combined, key, makeAAD(chunkIndex))
                    output.write(plain)
                    chunkIndex++
                }
                output.fd.sync()
            }
        }
        if (outFile.exists()) outFile.delete()
        tmpFile.renameTo(outFile)
        return outFile
    }

    fun encryptFile(sourceFile: File, destinationFile: File) {
        val key = masterKey ?: throw IllegalStateException("密钥库未解锁")
        val chunkSize = 1_048_576
        val originalSize = sourceFile.length()
        val tmpFile = File(destinationFile.parentFile, "${destinationFile.name}.tmp")
        if (tmpFile.exists()) tmpFile.delete()
        val rng = SecureRandom()

        FileInputStream(sourceFile).use { input ->
            FileOutputStream(tmpFile).use { output ->
                val header = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN)
                header.put(MAGIC_BYTES)
                header.putInt(chunkSize)
                header.putLong(originalSize)
                output.write(header.array())

                val buf = ByteArray(chunkSize)
                var chunkIndex = 0L
                val lenBuf = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN)
                while (true) {
                    val read = input.read(buf)
                    if (read <= 0) break
                    val nonce = ByteArray(NONCE_SIZE)
                    rng.nextBytes(nonce)
                    val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                    cipher.init(Cipher.ENCRYPT_MODE, key, GCMParameterSpec(GCM_TAG_BITS, nonce))
                    cipher.updateAAD(makeAAD(chunkIndex))
                    val encrypted = cipher.doFinal(buf, 0, read)
                    val blockLen = nonce.size + encrypted.size
                    lenBuf.clear()
                    lenBuf.putInt(blockLen)
                    output.write(lenBuf.array())
                    output.write(nonce)
                    output.write(encrypted)
                    chunkIndex++
                }
                output.fd.sync()
            }
        }
        if (destinationFile.exists()) destinationFile.delete()
        tmpFile.renameTo(destinationFile)
    }
}
