package com.ming.foxmemory

import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.net.Uri
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.UUID

/**
 * Multi-account SQLite manager for FoxMemory Android.
 * Transparently supports both plain (.db / media) and iOS FMX1-encrypted (.enc) archives.
 */

data class FilteredSharePackage(
    val dbName: String,
    val stagedDbFile: File,
    val tempDir: File,
    val allowedMediaPaths: Set<String>,
    val extraFiles: Map<String, File> = emptyMap(),
    val sessionCount: Int,
    val isEncrypted: Boolean = false
) {
    fun cleanup() {
        try {
            tempDir.deleteRecursively()
        } catch (_: Exception) {
        }
    }
}

class DatabaseManager(private val context: Context) {
    private val prefs = context.getSharedPreferences("foxmemory_prefs", Context.MODE_PRIVATE)
    val baseRootDir: File = context.getExternalFilesDir(null) ?: context.filesDir
    private val accountsRootDir: File = File(baseRootDir, "accounts")
    val vault = VaultManager(context)

    var accounts: List<LocalAccount> = emptyList()
        private set
    var activeAccountId: String = "default"
        private set

    var fontScale: Float
        get() = prefs.getFloat("font_scale", 1.0f).coerceIn(0.85f, 1.40f)
        set(value) {
            prefs.edit().putFloat("font_scale", value.coerceIn(0.85f, 1.40f)).apply()
        }

    var showListPreview: Boolean
        get() = prefs.getBoolean("show_list_preview", true)
        set(value) { prefs.edit().putBoolean("show_list_preview", value).apply() }

    var showListDividers: Boolean
        get() = prefs.getBoolean("show_list_dividers", true)
        set(value) { prefs.edit().putBoolean("show_list_dividers", value).apply() }

    var uiTheme: String
        get() = prefs.getString("ui_theme", "list") ?: "list"
        set(value) { prefs.edit().putString("ui_theme", value).apply() }

    var sortOptionKey: String
        get() = prefs.getString("session_sort", SessionSortOption.TIME_DESC.key) ?: SessionSortOption.TIME_DESC.key
        set(value) { prefs.edit().putString("session_sort", value).apply() }

    var bgColorHex: String
        get() = prefs.getString("bg_color_hex", "default") ?: "default"
        set(value) { prefs.edit().putString("bg_color_hex", value).apply() }

    var bubbleColorHex: String
        get() = prefs.getString("bubble_color_hex", "#007AFF") ?: "#007AFF"
        set(value) { prefs.edit().putString("bubble_color_hex", value).apply() }

    var textColorHex: String
        get() = prefs.getString("text_color_hex", "auto") ?: "auto"
        set(value) { prefs.edit().putString("text_color_hex", value).apply() }

    var themePresetId: String
        get() = prefs.getString("theme_preset_id", "system") ?: "system"
        set(value) { prefs.edit().putString("theme_preset_id", value).apply() }

    var accentHex: String
        get() = prefs.getString("accent_hex", "#007AFF") ?: "#007AFF"
        set(value) { prefs.edit().putString("accent_hex", value).apply() }

    val activeAccount: LocalAccount
        get() = accounts.firstOrNull { it.id == activeAccountId }
            ?: LocalAccount("default", "默认账号", 0L)

    val rootDir: File
        get() = directoryFor(activeAccountId)

    private var db: SQLiteDatabase? = null
    private var activeDbFile: File? = null
    val isLoaded: Boolean get() = db?.isOpen == true
    var needsUnlock: Boolean = false
        private set
    var statusMessage: String = "尚未检测到聊天记录数据库"
        private set
    var sessions: List<ChatSession> = emptyList()
        private set
    var isSortIndexStale: Boolean = false
        private set
    var cachedSortStorageMap: Map<String, Long> = emptyMap()
        private set

    init {
        loadAccountsState()
    }

    fun directoryFor(accountId: String): File {
        return if (accountId == "default") baseRootDir else File(accountsRootDir, accountId)
    }

    private fun loadAccountsState() {
        val raw = prefs.getString("local_accounts", null)
        val parsed = mutableListOf<LocalAccount>()
        if (!raw.isNullOrBlank()) {
            try {
                val arr = JSONArray(raw)
                for (i in 0 until arr.length()) {
                    val obj = arr.getJSONObject(i)
                    parsed.add(
                        LocalAccount(
                            id = obj.getString("id"),
                            name = obj.optString("name", "未命名账号"),
                            createdAt = obj.optLong("createdAt", 0L)
                        )
                    )
                }
            } catch (_: Exception) {
            }
        }
        if (parsed.none { it.id == "default" }) {
            parsed.add(0, LocalAccount("default", "默认账号", 0L))
        }
        accounts = parsed
        val savedId = prefs.getString("active_account_id", "default") ?: "default"
        activeAccountId = if (accounts.any { it.id == savedId }) savedId else "default"
        saveAccountsState()
    }

    private fun saveAccountsState() {
        val arr = JSONArray()
        for (a in accounts) {
            arr.put(
                JSONObject()
                    .put("id", a.id)
                    .put("name", a.name)
                    .put("createdAt", a.createdAt)
            )
        }
        prefs.edit()
            .putString("local_accounts", arr.toString())
            .putString("active_account_id", activeAccountId)
            .apply()
    }

    fun createAccount(name: String): LocalAccount {
        val trimmed = name.trim().ifEmpty { "账号 ${accounts.size + 1}" }
        val newId = "acc_" + UUID.randomUUID().toString().take(8)
        val acc = LocalAccount(newId, trimmed, System.currentTimeMillis())
        directoryFor(newId).mkdirs()
        accounts = accounts + acc
        saveAccountsState()
        return acc
    }

    fun switchAccount(accountId: String): Boolean {
        if (accounts.none { it.id == accountId }) return false
        activeAccountId = accountId
        saveAccountsState()
        return openIfAvailable()
    }

    fun deleteAccount(accountId: String) {
        if (accountId == "default") return
        val dir = directoryFor(accountId)
        if (activeAccountId == accountId) {
            activeAccountId = "default"
        }
        accounts = accounts.filterNot { it.id == accountId }
        saveAccountsState()
        dir.deleteRecursively()
        openIfAvailable()
    }

    fun isVaultConfiguredForActive(): Boolean =
        vault.isVaultConfigured(rootDir, baseRootDir)

    fun unlockActiveVault(passcode: String): Boolean {
        val ok = vault.unlockWithPasscode(passcode, rootDir, baseRootDir)
        if (ok) {
            openIfAvailable()
        }
        return ok
    }

    fun lockVault() {
        close()
        vault.lock()
        sessions = emptyList()
        needsUnlock = isVaultConfiguredForActive()
        statusMessage = if (needsUnlock) "加密数据包已锁定，请输入口令解锁" else "已锁定"
    }

    fun exportableDatabaseFile(): File? {
        val dir = rootDir
        for (name in listOf("foxmemory_indexed.db.enc", "foxmemory_indexed.db", "foxmemory.db.enc", "foxmemory.db")) {
            val f = File(dir, name)
            if (f.isFile) return f
        }
        return null
    }

    fun exportDatabaseToUri(uri: Uri): Result<String> {
        val src = exportableDatabaseFile()
            ?: return Result.failure(IllegalStateException("当前账号暂无可导出的数据库文件"))
        return runCatching {
            val out = context.contentResolver.openOutputStream(uri)
                ?: throw IllegalStateException("无法写入目标位置")
            out.use { output ->
                FileInputStream(src).use { input ->
                    input.copyTo(output, bufferSize = 64 * 1024)
                }
            }
            src.name
        }
    }

    fun importDatabaseFromUri(uri: Uri, newAccountName: String?, isEncrypted: Boolean = false, isVaultMeta: Boolean = false): Result<String> {
        return runCatching {
            val targetId = if (!newAccountName.isNullOrBlank()) {
                createAccount(newAccountName).id
            } else {
                activeAccountId
            }
            val destDir = directoryFor(targetId)
            destDir.mkdirs()
            val fileName = when {
                isVaultMeta -> VaultManager.VAULT_FILE_NAME
                isEncrypted -> "foxmemory_indexed.db.enc"
                else -> "foxmemory_indexed.db"
            }
            val destFile = File(destDir, fileName)
            val input = context.contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("无法读取所选文件")
            input.use { src ->
                destFile.outputStream().use { dst ->
                    src.copyTo(dst, bufferSize = 64 * 1024)
                }
            }
            if (!isVaultMeta && !isEncrypted && VaultManager.hasValidFMX1Header(destFile)) {
                val encDest = File(destDir, "foxmemory_indexed.db.enc")
                if (encDest.exists()) encDest.delete()
                destFile.renameTo(encDest)
                sortIndexFile(targetId).delete()
                switchAccount(targetId)
                return@runCatching encDest.name
            }
            if (!isVaultMeta) {
                sortIndexFile(targetId).delete()
            }
            switchAccount(targetId)
            destFile.name
        }
    }

    fun openIfAvailable(): Boolean {
        close()
        needsUnlock = false
        val dir = rootDir
        val candidates = listOf(
            File(dir, "foxmemory_indexed.db.enc") to true,
            File(dir, "foxmemory_indexed.db") to false,
            File(dir, "foxmemory.db.enc") to true,
            File(dir, "foxmemory.db") to false
        )
        val found = candidates.firstOrNull { it.first.isFile }
        if (found == null) {
            sessions = emptyList()
            statusMessage = "请导入聊天记录包（支持 .db 与 iOS 加密 .enc），或放入：\n${dir.absolutePath}"
            return false
        }

        val (targetFile, isEncrypted) = found
        val openFile: File = if (isEncrypted) {
            if (!vault.isUnlocked) {
                needsUnlock = true
                sessions = emptyList()
                statusMessage = if (isVaultConfiguredForActive()) {
                    "检测到加密数据库（${targetFile.name}），请输入 iOS 端加密口令解锁"
                } else {
                    "检测到加密数据库（${targetFile.name}），请先将 foxmemory_vault.json 一并放入目录或导入"
                }
                return false
            }
            try {
                vault.decryptFileToTempFile(targetFile, "db")
            } catch (e: Exception) {
                needsUnlock = true
                sessions = emptyList()
                statusMessage = "解密数据库失败：${e.message}"
                return false
            }
        } else {
            targetFile
        }

        return try {
            db = SQLiteDatabase.openDatabase(
                openFile.absolutePath,
                null,
                SQLiteDatabase.OPEN_READONLY
            )
            activeDbFile = targetFile
            val loaded = loadSessionsInternal()
            val cached = loadSortIndexIfMatching(targetFile)
            if (cached != null) {
                val (storageMap, countMap) = cached
                cachedSortStorageMap = storageMap
                isSortIndexStale = false
                sessions = loaded.map { s ->
                    val bytes = storageMap[s.username] ?: s.storageBytes
                    val cnt = if (s.messageCount == 0) (countMap[s.username] ?: 0) else s.messageCount
                    s.copy(storageBytes = bytes, messageCount = cnt)
                }
            } else {
                cachedSortStorageMap = emptyMap()
                sessions = loaded
                isSortIndexStale = loaded.isNotEmpty()
            }
            statusMessage = "已加载 ${sessions.size} 个会话（${targetFile.name}）"
            true
        } catch (e: Exception) {
            activeDbFile = null
            cachedSortStorageMap = emptyMap()
            isSortIndexStale = false
            sessions = emptyList()
            statusMessage = "打开数据库失败：${e.message}"
            false
        }
    }

    fun close() {
        try {
            db?.close()
        } catch (_: Exception) {
        }
        db = null
    }

    fun resolveMediaFile(relativePath: String?): File? {
        if (relativePath.isNullOrBlank()) return null
        val candidates = listOf(
            File(rootDir, "$relativePath.enc"),
            File(rootDir, relativePath),
            File(File(rootDir, "media"), "$relativePath.enc"),
            File(File(rootDir, "media"), relativePath)
        )
        return candidates.firstOrNull { it.isFile }
    }

    fun loadDecryptedBytes(file: File): ByteArray? {
        return try {
            if (VaultManager.isEncryptedFile(file)) {
                if (!vault.isUnlocked) return null
                vault.decryptFileToByteArray(file)
            } else {
                file.readBytes()
            }
        } catch (_: Exception) {
            null
        }
    }

    fun resolvePlayableFile(file: File): File? {
        return try {
            if (VaultManager.isEncryptedFile(file)) {
                if (!vault.isUnlocked) return null
                val origName = file.name.removeSuffix(".enc")
                val ext = origName.substringAfterLast('.', "bin")
                vault.decryptFileToTempFile(file, ext)
            } else {
                file
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun md5(input: String): String {
        val bytes = MessageDigest.getInstance("MD5").digest(input.toByteArray(Charsets.UTF_8))
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private fun tableExists(database: SQLiteDatabase, name: String): Boolean {
        database.rawQuery(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1",
            arrayOf(name)
        ).use { c -> return c.moveToFirst() }
    }

    private fun mediaSubquerySql(): String {
        val priorityOrder = """
            ORDER BY
                CASE WHEN LOWER(mi.rel_path) LIKE '%thumb%' THEN 1 ELSE 0 END ASC,
                CASE WHEN LOWER(mi.rel_path) LIKE '%.wxgf.%' THEN 1 ELSE 0 END ASC,
                CASE WHEN LOWER(COALESCE(mi.role, '')) = 'main' THEN 0 ELSE 1 END ASC,
                CASE WHEN LOWER(COALESCE(mi.kind, '')) = 'wxgf_emoji' THEN 1 ELSE 0 END ASC,
                mi.rowid ASC
        """.trimIndent()
        return """
            (SELECT mi.rel_path FROM media_index mi
             WHERE mi.message_id = CAST(m.server_id AS TEXT)
               AND mi.status = 'available'
               AND LOWER(mi.rel_path) NOT LIKE '%.wxgf'
             $priorityOrder
             LIMIT 1) AS media_path,
            (SELECT CASE
                WHEN LOWER(mi.rel_path) LIKE '%.wxgf.jpg' OR LOWER(mi.rel_path) LIKE '%.wxgf.png'
                THEN 'image'
                ELSE mi.kind
             END
             FROM media_index mi
             WHERE mi.message_id = CAST(m.server_id AS TEXT)
               AND mi.status = 'available'
               AND LOWER(mi.rel_path) NOT LIKE '%.wxgf'
             $priorityOrder
             LIMIT 1) AS media_kind
        """.trimIndent()
    }

    fun fetchAllMedia(session: ChatSession): List<MediaItem> {
        val database = db ?: return emptyList()
        if (!tableExists(database, session.tableName)) return emptyList()
        val hasMediaIndex = tableExists(database, "media_index")
        if (!hasMediaIndex) return emptyList()

        val sql = """
            SELECT m.local_id, m.server_id, m.create_time, m.local_type, ${mediaSubquerySql()}
            FROM "${session.tableName}" m
            WHERE m.local_type IN (3, 43)
            ORDER BY m.create_time ASC, m.sort_seq ASC, m.local_id ASC
        """.trimIndent()

        val result = mutableListOf<MediaItem>()
        database.rawQuery(sql, null).use { c ->
            while (c.moveToNext()) {
                val localId = c.getLong(0)
                val serverId = c.getLong(1)
                val createTime = c.getLong(2)
                val localType = c.getInt(3)
                val mediaPath = if (c.isNull(4)) null else c.getString(4)
                val mediaKind = if (c.isNull(5)) null else c.getString(5)
                if (mediaPath.isNullOrBlank()) continue
                val lowerKind = mediaKind?.lowercase() ?: ""
                val lowerPath = mediaPath.lowercase()
                val isEmoji = lowerKind in setOf("emoji", "wxgf_emoji", "sticker", "emoticon", "expression") ||
                    lowerPath.contains(".wxgf.") ||
                    lowerPath.contains("/emoji/") || lowerPath.contains("/emojis/") ||
                    lowerPath.contains("/sticker/") || lowerPath.contains("/stickers/")
                if (localType == 3 && isEmoji) continue
                val file = resolveMediaFile(mediaPath) ?: continue
                result.add(
                    MediaItem(
                        localId = localId,
                        serverId = serverId,
                        createTime = createTime,
                        isVideo = localType == 43,
                        file = file
                    )
                )
            }
        }
        return result
    }

    private fun loadSessionsInternal(): List<ChatSession> {
        val database = db ?: return emptyList()
        val list = mutableListOf<ChatSession>()
        val hasAvatars = tableExists(database, "contact_avatars")
        val avatarSelect = if (hasAvatars) "ca.avatar_path" else "NULL"
        val avatarJoin = if (hasAvatars) "LEFT JOIN contact_avatars ca ON ca.username = s.username" else ""

        if (tableExists(database, "session_meta") && tableExists(database, "SessionTable")) {
            val sql = """
                SELECT s.username, s.session_title, m.table_name, m.chat_name_id,
                       m.msg_count, m.last_ts, m.last_preview, $avatarSelect
                FROM SessionTable s
                LEFT JOIN session_meta m ON s.username = m.username
                $avatarJoin
                ORDER BY COALESCE(m.last_ts, s.last_timestamp, 0) DESC
            """.trimIndent()
            database.rawQuery(sql, null).use { c ->
                while (c.moveToNext()) {
                    val username = c.getString(0) ?: continue
                    val title = c.getString(1)?.takeIf { it.isNotBlank() } ?: username
                    val tableName = c.getString(2) ?: "Msg_${md5(username)}"
                    val chatNameId = if (c.isNull(3)) -1L else c.getLong(3)
                    val msgCount = if (c.isNull(4)) 0 else c.getInt(4)
                    val lastTs = if (c.isNull(5)) 0L else c.getLong(5)
                    val preview = c.getString(6) ?: ""
                    val avatarPath = if (c.isNull(7)) null else c.getString(7)?.takeIf { it.isNotBlank() }
                    list.add(ChatSession(username, title, tableName, chatNameId, msgCount, lastTs, preview, avatarPath = avatarPath))
                }
            }
            return list
        }

        if (tableExists(database, "SessionTable")) {
            val sql = """
                SELECT s.username, s.session_title, s.last_timestamp, $avatarSelect
                FROM SessionTable s
                $avatarJoin
                ORDER BY s.last_timestamp DESC
            """.trimIndent()
            database.rawQuery(sql, null).use { c ->
                while (c.moveToNext()) {
                    val username = c.getString(0) ?: continue
                    val title = c.getString(1)?.takeIf { it.isNotBlank() } ?: username
                    val ts = if (c.isNull(2)) 0L else c.getLong(2)
                    val avatarPath = if (c.isNull(3)) null else c.getString(3)?.takeIf { it.isNotBlank() }
                    list.add(ChatSession(username, title, "Msg_${md5(username)}", -1L, 0, ts, "", avatarPath = avatarPath))
                }
            }
        }
        return list
    }

    fun fetchMessages(
        session: ChatSession,
        limit: Int = 80,
        beforeCreateTime: Long? = null,
        beforeLocalId: Long? = null
    ): List<ChatMessage> {
        val database = db ?: return emptyList()
        if (!tableExists(database, session.tableName)) return emptyList()

        val hasMediaIndex = tableExists(database, "media_index")
        val mediaSelect = if (hasMediaIndex) {
            mediaSubquerySql()
        } else {
            "NULL AS media_path, NULL AS media_kind"
        }

        val whereClause = if (beforeCreateTime != null && beforeLocalId != null) {
            "WHERE (m.create_time < ? OR (m.create_time = ? AND m.local_id < ?))"
        } else {
            ""
        }
        val sql = """
            SELECT m.local_id, m.server_id, m.create_time, m.sort_seq,
                   m.local_type, m.real_sender_id, m.message_content, $mediaSelect
            FROM "${session.tableName}" m
            $whereClause
            ORDER BY m.create_time DESC, m.sort_seq DESC, m.local_id DESC
            LIMIT ?
        """.trimIndent()

        val args = if (beforeCreateTime != null && beforeLocalId != null) {
            arrayOf(beforeCreateTime.toString(), beforeCreateTime.toString(), beforeLocalId.toString(), limit.toString())
        } else {
            arrayOf(limit.toString())
        }
        val rows = mutableListOf<ChatMessage>()
        database.rawQuery(sql, args).use { c ->
            while (c.moveToNext()) {
                val localId = c.getLong(0)
                val serverId = c.getLong(1)
                val createTime = c.getLong(2)
                val sortSeq = c.getLong(3)
                val localType = c.getLong(4)
                val senderId = c.getInt(5)
                val content = c.getString(6) ?: ""
                val mediaPath = if (c.isNull(7)) null else c.getString(7)
                val mediaKind = if (c.isNull(8)) null else c.getString(8)
                rows.add(
                    ChatMessage(
                        localId = localId,
                        serverId = serverId,
                        createTime = createTime,
                        sortSeq = sortSeq,
                        localType = localType,
                        isFromMe = senderId == 2,
                        content = content,
                        mediaPath = mediaPath,
                        mediaKind = mediaKind
                    )
                )
            }
        }
        return rows.reversed()
    }

    fun searchMessagesInSession(session: ChatSession, keyword: String, limit: Int = 500): List<ChatMessage> {
        val database = db ?: return emptyList()
        if (keyword.contains('\u2006')) return emptyList()
        val cleanedKeyword = keyword.replace(Regex("[\u200B\u200C\u200D\uFEFF]"), "")
        val terms = cleanedKeyword.trim().split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (terms.isEmpty() || !tableExists(database, session.tableName)) return emptyList()
        val termClauses = terms.joinToString(" AND ") { "m.message_content LIKE ? ESCAPE '\\'" }
        val sql = """
            SELECT m.local_id, m.server_id, m.create_time, m.sort_seq,
                   m.local_type, m.real_sender_id, m.message_content
            FROM "${session.tableName}" m
            WHERE m.local_type IN (1, 244813135921, 25769803825, 8589934592049, 8594229559345) AND ($termClauses)
            ORDER BY m.create_time DESC, m.sort_seq DESC, m.local_id DESC
            LIMIT ?
        """.trimIndent()
        val args = terms.map { "%${it.replace("\\", "\\\\").replace("%", "\\%").replace("_", "\\_")}%" } + limit.toString()
        val rows = mutableListOf<ChatMessage>()
        database.rawQuery(sql, args.toTypedArray()).use { c ->
            while (c.moveToNext()) {
                rows.add(
                    ChatMessage(
                        localId = c.getLong(0),
                        serverId = c.getLong(1),
                        createTime = c.getLong(2),
                        sortSeq = c.getLong(3),
                        localType = c.getLong(4),
                        isFromMe = c.getInt(5) == 2,
                        content = c.getString(6) ?: "",
                        mediaPath = null
                    )
                )
            }
        }
        return rows
    }

    fun fetchMessagesAround(session: ChatSession, target: ChatMessage, radius: Int = 40): List<ChatMessage> {
        val database = db ?: return emptyList()
        if (!tableExists(database, session.tableName)) return emptyList()
        val hasMediaIndex = tableExists(database, "media_index")
        val mediaSelect = if (hasMediaIndex) {
            mediaSubquerySql()
        } else {
            "NULL AS media_path, NULL AS media_kind"
        }

        fun queryHalf(before: Boolean): List<ChatMessage> {
            val cmp = if (before) "(m.create_time < ? OR (m.create_time = ? AND m.local_id <= ?))"
            else "(m.create_time > ? OR (m.create_time = ? AND m.local_id > ?))"
            val order = if (before) "ORDER BY m.create_time DESC, m.local_id DESC"
            else "ORDER BY m.create_time ASC, m.local_id ASC"
            val sql = """
                SELECT m.local_id, m.server_id, m.create_time, m.sort_seq,
                       m.local_type, m.real_sender_id, m.message_content, $mediaSelect
                FROM "${session.tableName}" m
                WHERE $cmp
                $order
                LIMIT ?
            """.trimIndent()
            val list = mutableListOf<ChatMessage>()
            database.rawQuery(
                sql,
                arrayOf(
                    target.createTime.toString(),
                    target.createTime.toString(),
                    target.localId.toString(),
                    radius.toString()
                )
            ).use { c ->
                while (c.moveToNext()) {
                    list.add(
                        ChatMessage(
                            localId = c.getLong(0),
                            serverId = c.getLong(1),
                            createTime = c.getLong(2),
                            sortSeq = c.getLong(3),
                            localType = c.getLong(4),
                            isFromMe = c.getInt(5) == 2,
                            content = c.getString(6) ?: "",
                            mediaPath = if (c.isNull(7)) null else c.getString(7),
                            mediaKind = if (c.isNull(8)) null else c.getString(8)
                        )
                    )
                }
            }
            return if (before) list.reversed() else list
        }

        return queryHalf(true) + queryHalf(false)
    }

    fun fetchQuotedTarget(
        session: ChatSession,
        serverId: String?,
        createTime: Long?,
        fallbackText: String?,
        beforeCreateTime: Long? = null,
        excludeLocalId: Long? = null,
        refLocalType: Int? = null,
        refTimestampHint: Long? = null,
        refContentHint: String? = null
    ): ChatMessage? {
        val database = db ?: return null
        if (!tableExists(database, session.tableName)) return null
        val placeholders = setOf("[图片]", "[视频]", "[语音]", "[表情]", "[链接]", "[位置]", "[转账]", "[文件]", "[小程序]", "[卡片]", "[引用消息]")
        val trimmedSvr = serverId?.trim().orEmpty()
        val trimmedText = fallbackText?.trim().orEmpty()
        val usableText = trimmedText.takeIf { it.isNotEmpty() && it !in placeholders }

        fun queryRows(whereSql: String, args: Array<String>, orderSql: String = "", limit: Int = 1): List<ChatMessage> {
            val sql = """
                SELECT m.local_id, m.server_id, m.create_time, m.sort_seq,
                       m.local_type, m.real_sender_id, m.message_content
                FROM "${session.tableName}" m
                WHERE $whereSql
                $orderSql
                LIMIT $limit
            """.trimIndent()
            val list = mutableListOf<ChatMessage>()
            database.rawQuery(sql, args).use { c ->
                while (c.moveToNext()) {
                    list.add(
                        ChatMessage(
                            localId = c.getLong(0),
                            serverId = c.getLong(1),
                            createTime = c.getLong(2),
                            sortSeq = c.getLong(3),
                            localType = c.getLong(4),
                            isFromMe = c.getInt(5) == 2,
                            content = c.getString(6) ?: "",
                            mediaPath = null
                        )
                    )
                }
            }
            return list
        }

        var found: ChatMessage? = null

        if (trimmedSvr.isNotEmpty() && trimmedSvr != "0") {
            found = queryRows(
                whereSql = "(TRIM(CAST(m.server_id AS TEXT)) = ? OR m.server_id = ?)",
                args = arrayOf(trimmedSvr, trimmedSvr),
                limit = 1
            ).firstOrNull { it.localId != excludeLocalId }
        }

        if (found == null && createTime != null && createTime > 0L) {
            val rows = queryRows(
                whereSql = "m.create_time = ?",
                args = arrayOf(createTime.toString()),
                orderSql = "ORDER BY m.local_id ASC",
                limit = 10
            ).filter { it.localId != excludeLocalId }
            found = if (usableText != null && rows.size > 1) {
                val snippet = usableText.take(40)
                rows.firstOrNull { it.content.contains(snippet) } ?: rows.firstOrNull()
            } else {
                rows.firstOrNull()
            }
        }

        if (found == null && refTimestampHint != null && refTimestampHint > 0L) {
            val maxAllowed = beforeCreateTime?.plus(60L) ?: Long.MAX_VALUE
            if (refTimestampHint <= maxAllowed) {
                for (window in longArrayOf(60L, 300L)) {
                    if (found != null) break
                    val clauses = mutableListOf("m.create_time BETWEEN ? AND ?")
                    val args = mutableListOf((refTimestampHint - window).toString(), (refTimestampHint + window).toString())
                    if (refLocalType != null) {
                        if (refLocalType == 43) {
                            clauses.add("m.local_type IN (43, 62)")
                        } else {
                            clauses.add("m.local_type = ?")
                            args.add(refLocalType.toString())
                        }
                    }
                    if (excludeLocalId != null) {
                        clauses.add("m.local_id != ?")
                        args.add(excludeLocalId.toString())
                    }
                    if (beforeCreateTime != null && beforeCreateTime > 0L) {
                        clauses.add("m.create_time <= ?")
                        args.add(beforeCreateTime.toString())
                    }
                    args.add(refTimestampHint.toString())
                    found = queryRows(
                        whereSql = clauses.joinToString(" AND "),
                        args = args.toTypedArray(),
                        orderSql = "ORDER BY ABS(m.create_time - ?) ASC, m.local_id DESC",
                        limit = 1
                    ).firstOrNull()
                }
            }
        }

        if (found == null) {
            val hintText = refContentHint?.trim().orEmpty()
            if (hintText.length >= 2) {
                val clauses = mutableListOf("m.message_content LIKE ?")
                val args = mutableListOf("%${hintText.take(60)}%")
                if (refLocalType != null) {
                    if (refLocalType == 43) {
                        clauses.add("m.local_type IN (43, 62)")
                    } else {
                        clauses.add("m.local_type = ?")
                        args.add(refLocalType.toString())
                    }
                }
                if (excludeLocalId != null) {
                    clauses.add("m.local_id != ?")
                    args.add(excludeLocalId.toString())
                }
                if (beforeCreateTime != null && beforeCreateTime > 0L) {
                    clauses.add("m.create_time <= ?")
                    args.add(beforeCreateTime.toString())
                }
                found = queryRows(
                    whereSql = clauses.joinToString(" AND "),
                    args = args.toTypedArray(),
                    orderSql = "ORDER BY m.create_time DESC, m.local_id DESC",
                    limit = 1
                ).firstOrNull()
            }
        }

        if (found == null && usableText != null && usableText.length >= 2) {
            val snippet = usableText.take(60)
            val clauses = mutableListOf("m.message_content LIKE ?")
            val args = mutableListOf("%$snippet%")
            if (excludeLocalId != null) {
                clauses.add("m.local_id != ?")
                args.add(excludeLocalId.toString())
            }
            if (beforeCreateTime != null && beforeCreateTime > 0L) {
                clauses.add("m.create_time <= ?")
                args.add(beforeCreateTime.toString())
            }
            found = queryRows(
                whereSql = clauses.joinToString(" AND "),
                args = args.toTypedArray(),
                orderSql = "ORDER BY (CASE WHEN m.local_type = 1 THEN 0 ELSE 1 END) ASC, m.create_time DESC, m.local_id DESC",
                limit = 1
            ).firstOrNull()
        }

        return found
    }

    fun fetchFirstMessageOnOrAfter(session: ChatSession, timestampSec: Long): ChatMessage? {
        val database = db ?: return null
        if (!tableExists(database, session.tableName)) return null
        fun queryOne(after: Boolean): ChatMessage? {
            val cmp = if (after) "m.create_time >= ?" else "m.create_time < ?"
            val order = if (after) "ORDER BY m.create_time ASC, m.local_id ASC" else "ORDER BY m.create_time DESC, m.local_id DESC"
            val sql = """
                SELECT m.local_id, m.server_id, m.create_time, m.sort_seq,
                       m.local_type, m.real_sender_id, m.message_content
                FROM "${session.tableName}" m
                WHERE $cmp
                $order
                LIMIT 1
            """.trimIndent()
            database.rawQuery(sql, arrayOf(timestampSec.toString())).use { c ->
                if (c.moveToFirst()) {
                    return ChatMessage(
                        localId = c.getLong(0),
                        serverId = c.getLong(1),
                        createTime = c.getLong(2),
                        sortSeq = c.getLong(3),
                        localType = c.getLong(4),
                        isFromMe = c.getInt(5) == 2,
                        content = c.getString(6) ?: "",
                        mediaPath = null
                    )
                }
            }
            return null
        }
        return queryOne(true) ?: queryOne(false)
    }

    fun fetchContactProfile(session: ChatSession): ContactProfile {
        val database = db ?: return ContactProfile(session.username, session.title, session.messageCount, 0, 0, 0, 0)
        if (!tableExists(database, session.tableName)) {
            return ContactProfile(session.username, session.title, session.messageCount, 0, 0, 0, 0)
        }
        var total = 0
        var text = 0
        var img = 0
        var vid = 0
        var voice = 0
        database.rawQuery(
            """SELECT local_type, COUNT(*) FROM "${session.tableName}" GROUP BY local_type""",
            null
        ).use { c ->
            while (c.moveToNext()) {
                val t = c.getInt(0)
                val n = c.getInt(1)
                total += n
                when (t) {
                    1 -> text += n
                    3 -> img += n
                    43 -> vid += n
                    34 -> voice += n
                }
            }
        }
        return ContactProfile(session.username, session.title, total, text, img, vid, voice)
    }

    fun fetchGroupMembers(session: ChatSession): List<GroupMember> {
        val database = db ?: return emptyList()
        if (!session.username.endsWith("@chatroom")) return emptyList()
        if (!tableExists(database, session.tableName)) return emptyList()

        val hasName2Id = tableExists(database, "Name2Id")
        val hasContact = tableExists(database, "contact")
        val hasSessionTable = tableExists(database, "SessionTable")
        val hasAvatars = tableExists(database, "contact_avatars")

        val unameExpr = if (hasName2Id) "COALESCE(n.user_name, '')" else "''"
        val nickExpr = if (hasContact) "COALESCE(NULLIF(c.nick_name, ''), '')" else "''"
        val sessTitleExpr = if (hasSessionTable) "COALESCE(NULLIF(s.session_title, ''), '')" else "''"
        val avatarExpr = if (hasAvatars) "COALESCE(ca.avatar_path, '')" else "''"

        val joins = buildString {
            if (hasName2Id) append(" LEFT JOIN Name2Id n ON n.rowid = m.real_sender_id")
            if (hasContact && hasName2Id) append(" LEFT JOIN contact c ON c.username = n.user_name")
            if (hasSessionTable && hasName2Id) append(" LEFT JOIN SessionTable s ON s.username = n.user_name")
            if (hasAvatars && hasName2Id) append(" LEFT JOIN contact_avatars ca ON ca.username = n.user_name")
        }

        val sql = """
            SELECT m.real_sender_id,
                   COUNT(*),
                   $unameExpr,
                   $nickExpr,
                   $sessTitleExpr,
                   $avatarExpr
            FROM "${session.tableName}" m
            $joins
            WHERE m.real_sender_id IS NOT NULL
            GROUP BY m.real_sender_id
            ORDER BY COUNT(*) DESC
        """.trimIndent()

        val byUsername = linkedMapOf<String, GroupMember>()
        database.rawQuery(sql, null).use { c ->
            while (c.moveToNext()) {
                val sid = c.getLong(0)
                val count = c.getInt(1)
                val rawUsername = c.getString(2)?.trim().orEmpty()
                val nick = c.getString(3)?.trim().orEmpty()
                val sessTitle = c.getString(4)?.trim().orEmpty()
                val rawAvatar = c.getString(5)?.trim().orEmpty()

                val username = rawUsername.ifEmpty { "sender_$sid" }
                val isMe = username.startsWith("iphone:") || username.startsWith("mac:") || sid == 2L
                val displayName = when {
                    nick.isNotEmpty() -> nick
                    sessTitle.isNotEmpty() -> sessTitle
                    isMe -> "我"
                    else -> username
                }
                val avatarPath = rawAvatar.ifEmpty { null }
                val existing = byUsername[username]
                if (existing != null) {
                    byUsername[username] = existing.copy(
                        displayName = existing.displayName.ifEmpty { displayName },
                        avatarPath = existing.avatarPath ?: avatarPath,
                        messageCount = existing.messageCount + count,
                        isMe = existing.isMe || isMe
                    )
                } else {
                    byUsername[username] = GroupMember(
                        username = username,
                        displayName = displayName,
                        avatarPath = avatarPath,
                        messageCount = count,
                        isMe = isMe
                    )
                }
            }
        }
        return byUsername.values.sortedWith(
            compareByDescending<GroupMember> { it.messageCount }.thenBy { it.displayName }
        )
    }

    private fun sortIndexFile(accountId: String = activeAccountId): File {
        return File(directoryFor(accountId), "session_sort_index.json")
    }

    private fun loadSortIndexIfMatching(dbFile: File): Pair<Map<String, Long>, Map<String, Int>>? {
        val idxFile = sortIndexFile()
        if (!idxFile.isFile) return null
        return try {
            val root = JSONObject(idxFile.readText(Charsets.UTF_8))
            if (root.optInt("version", 0) != 1) return null
            if (root.optString("dbFileName") != dbFile.name) return null
            if (root.optLong("dbSize", -1L) != dbFile.length()) return null
            if (root.optLong("dbMtime", -1L) != (dbFile.lastModified() / 1000L)) return null
            val sessObj = root.optJSONObject("sessions") ?: return null
            val storageMap = HashMap<String, Long>()
            val countMap = HashMap<String, Int>()
            val keys = sessObj.keys()
            while (keys.hasNext()) {
                val k = keys.next()
                val entry = sessObj.optJSONObject(k) ?: continue
                storageMap[k] = entry.optLong("storageBytes", 0L)
                countMap[k] = entry.optInt("messageCount", 0)
            }
            storageMap to countMap
        } catch (_: Exception) {
            null
        }
    }

    private fun saveSortIndex(dbFile: File, storageMap: Map<String, Long>, countMap: Map<String, Int>) {
        try {
            val sessionsJson = JSONObject()
            for ((username, bytes) in storageMap) {
                val entry = JSONObject()
                    .put("storageBytes", bytes)
                    .put("messageCount", countMap[username] ?: 0)
                sessionsJson.put(username, entry)
            }
            val root = JSONObject()
                .put("version", 1)
                .put("dbFileName", dbFile.name)
                .put("dbSize", dbFile.length())
                .put("dbMtime", dbFile.lastModified() / 1000L)
                .put("updatedAt", System.currentTimeMillis() / 1000L)
                .put("sessions", sessionsJson)
            val dest = sortIndexFile()
            val tmp = File(dest.parentFile, "${dest.name}.tmp")
            tmp.writeText(root.toString(), Charsets.UTF_8)
            if (!tmp.renameTo(dest)) {
                dest.writeText(root.toString(), Charsets.UTF_8)
                tmp.delete()
            }
        } catch (_: Exception) {
        }
    }

    /**
     * Computes approximate storage bytes & message counts per session and persists to session_sort_index.json.
     * Skips recomputation when the cached index matches the current database file fingerprint.
     */
    fun computeSessionStorageBytes(force: Boolean = false): Map<String, Long> {
        val database = db ?: return emptyMap()
        val dbFile = activeDbFile
        if (!force && dbFile != null) {
            loadSortIndexIfMatching(dbFile)?.let { (cachedStorage, cachedCounts) ->
                cachedSortStorageMap = cachedStorage
                isSortIndexStale = false
                sessions = sessions.map { s ->
                    val bytes = cachedStorage[s.username] ?: s.storageBytes
                    val cnt = if (s.messageCount == 0) (cachedCounts[s.username] ?: 0) else s.messageCount
                    s.copy(storageBytes = bytes, messageCount = cnt)
                }
                return cachedStorage
            }
        }

        val snapshot = sessions
        val hasMediaIndex = tableExists(database, "media_index")
        val pathSizeCache = HashMap<String, Long>()
        val result = HashMap<String, Long>(snapshot.size)
        val countMap = HashMap<String, Int>(snapshot.size)

        for (session in snapshot) {
            if (!tableExists(database, session.tableName)) {
                result[session.username] = 0L
                countMap[session.username] = session.messageCount
                continue
            }
            var totalBytes = 0L
            var msgCount = session.messageCount
            try {
                database.rawQuery(
                    """SELECT COUNT(*), COALESCE(SUM(LENGTH(CAST(message_content AS BLOB))), 0) FROM "${session.tableName}"""",
                    null
                ).use { c ->
                    if (c.moveToFirst()) {
                        if (msgCount == 0) msgCount = c.getInt(0)
                        totalBytes += c.getLong(1)
                    }
                }
            } catch (_: Exception) {
            }

            if (hasMediaIndex) {
                val seenPaths = HashSet<String>()
                try {
                    val sql = """
                        SELECT DISTINCT mi.rel_path
                        FROM "${session.tableName}" m
                        INNER JOIN media_index mi ON mi.message_id = CAST(m.server_id AS TEXT)
                        WHERE mi.status = 'available' AND mi.rel_path IS NOT NULL
                    """.trimIndent()
                    database.rawQuery(sql, null).use { c ->
                        while (c.moveToNext()) {
                            val rel = c.getString(0) ?: continue
                            if (!seenPaths.add(rel)) continue
                            val size = pathSizeCache.getOrPut(rel) {
                                resolveMediaFile(rel)?.length() ?: 0L
                            }
                            totalBytes += size
                        }
                    }
                } catch (_: Exception) {
                }
            }
            result[session.username] = totalBytes
            countMap[session.username] = msgCount
        }

        if (dbFile != null) {
            saveSortIndex(dbFile, result, countMap)
        }
        cachedSortStorageMap = result
        isSortIndexStale = false
        sessions = snapshot.map { s ->
            val bytes = result[s.username] ?: s.storageBytes
            val cnt = if (s.messageCount == 0) (countMap[s.username] ?: 0) else s.messageCount
            s.copy(storageBytes = bytes, messageCount = cnt)
        }
        return result
    }

    fun prepareFilteredSharePackage(usernames: Set<String>): Result<FilteredSharePackage> {
        val selected = usernames.map { it.trim() }.filter { it.isNotEmpty() }
        if (selected.isEmpty()) {
            return Result.failure(IllegalArgumentException("请至少选择一个联系人"))
        }
        val dir = rootDir
        val candidates = listOf(
            "foxmemory_indexed.db.enc" to true,
            "foxmemory_indexed.db" to false,
            "foxmemory.db.enc" to true,
            "foxmemory.db" to false
        )
        val found = candidates.firstOrNull { File(dir, it.first).isFile }
            ?: return Result.failure(IllegalStateException("未找到可共享的数据库文件"))
        val sourceDb = File(dir, found.first)
        val dbName = found.first
        val isEncrypted = found.second

        if (isEncrypted && !vault.isUnlocked) {
            return Result.failure(IllegalStateException("请先解锁加密密钥库后再选择部分联系人共享"))
        }

        val tempDir = File(context.cacheDir, "foxmemory_share_${java.util.UUID.randomUUID()}")
        val workingPlainDb = File(tempDir, "working_plain.db")
        val finalStagedDb = File(tempDir, dbName)
        try {
            if (!tempDir.mkdirs() && !tempDir.isDirectory) {
                return Result.failure(IllegalStateException("无法创建临时共享目录"))
            }
            if (isEncrypted) {
                val decryptedTemp = vault.decryptFileToTempFile(sourceDb, "db")
                decryptedTemp.copyTo(workingPlainDb, overwrite = true)
            } else {
                sourceDb.copyTo(workingPlainDb, overwrite = true)
            }

            val keepTables = selected.map { "msg_" + md5(it).lowercase() }.toSet()
            val msgTableRegex = Regex("^Msg_[0-9a-fA-F]{32}$")
            val allowedMedia = HashSet<String>()

            fun normRel(raw: String): String {
                var s = raw.trim().replace("\\", "/")
                while (s.startsWith("/")) s = s.drop(1)
                return s
            }
            fun addAllowed(raw: String) {
                val norm = normRel(raw)
                if (norm.isEmpty()) return
                allowedMedia.add(norm)
                if (isEncrypted && !norm.lowercase().endsWith(".enc")) {
                    allowedMedia.add("$norm.enc")
                }
            }

            val wdb = SQLiteDatabase.openDatabase(workingPlainDb.absolutePath, null, SQLiteDatabase.OPEN_READWRITE)
            try {
                val allTables = mutableListOf<String>()
                wdb.rawQuery("SELECT name FROM sqlite_master WHERE type='table'", null).use { c ->
                    while (c.moveToNext()) {
                        allTables.add(c.getString(0) ?: continue)
                    }
                }
                val keptMsgTables = mutableListOf<String>()
                for (t in allTables) {
                    if (msgTableRegex.matches(t)) {
                        if (t.lowercase() in keepTables) {
                            keptMsgTables.add(t)
                        } else {
                            wdb.execSQL("DROP TABLE IF EXISTS \"$t\"")
                        }
                    }
                }

                val placeholders = selected.joinToString(",") { "?" }
                val selArgs = selected.toTypedArray()
                for (tbl in listOf("SessionTable", "session_meta")) {
                    if (tableExists(wdb, tbl)) {
                        wdb.delete(tbl, "username NOT IN ($placeholders)", selArgs)
                    }
                }

                if (tableExists(wdb, "media_index")) {
                    wdb.execSQL("CREATE TEMP TABLE _keep_mids (mid TEXT PRIMARY KEY)")
                    for (t in keptMsgTables) {
                        try {
                            wdb.execSQL("INSERT OR IGNORE INTO _keep_mids(mid) SELECT CAST(server_id AS TEXT) FROM \"$t\" WHERE server_id IS NOT NULL")
                        } catch (_: Exception) {
                        }
                    }
                    wdb.execSQL("DELETE FROM media_index WHERE CAST(message_id AS TEXT) NOT IN (SELECT mid FROM _keep_mids)")
                    wdb.execSQL("DROP TABLE IF EXISTS _keep_mids")
                    wdb.rawQuery("SELECT rel_path FROM media_index WHERE rel_path IS NOT NULL AND rel_path != ''", null).use { c ->
                        while (c.moveToNext()) {
                            addAllowed(c.getString(0) ?: "")
                        }
                    }
                }

                if (tableExists(wdb, "contact_avatars")) {
                    wdb.rawQuery("SELECT avatar_path FROM contact_avatars WHERE avatar_path IS NOT NULL AND avatar_path != ''", null).use { c ->
                        while (c.moveToNext()) {
                            addAllowed(c.getString(0) ?: "")
                        }
                    }
                }

                wdb.execSQL("VACUUM")
            } finally {
                wdb.close()
            }

            val extraFiles = mutableMapOf<String, File>()
            if (isEncrypted) {
                vault.encryptFile(workingPlainDb, finalStagedDb)
                workingPlainDb.delete()
                val vaultMeta = vault.vaultMetadataFile(dir, rootDir)
                if (vaultMeta != null && vaultMeta.isFile) {
                    extraFiles["foxmemory_vault.json"] = vaultMeta
                }
            } else {
                if (!workingPlainDb.renameTo(finalStagedDb)) {
                    workingPlainDb.copyTo(finalStagedDb, overwrite = true)
                    workingPlainDb.delete()
                }
            }

            return Result.success(
                FilteredSharePackage(
                    dbName = dbName,
                    stagedDbFile = finalStagedDb,
                    tempDir = tempDir,
                    allowedMediaPaths = allowedMedia,
                    extraFiles = extraFiles,
                    sessionCount = selected.size,
                    isEncrypted = isEncrypted
                )
            )
        } catch (e: Exception) {
            try { tempDir.deleteRecursively() } catch (_: Exception) {}
            return Result.failure(e)
        }
    }

    fun fetchActiveDates(): List<String> {
        val database = db ?: return emptyList()
        val snapshot = sessions
        val dates = linkedSetOf<String>()
        val fmt = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US)
        for (session in snapshot) {
            if (!tableExists(database, session.tableName)) continue
            try {
                database.rawQuery(
                    """SELECT DISTINCT strftime('%Y-%m-%d', create_time, 'unixepoch', 'localtime') AS d FROM "${session.tableName}" WHERE create_time > 946684800 ORDER BY d ASC""",
                    null
                ).use { c ->
                    while (c.moveToNext()) {
                        val d = c.getString(0)
                        if (!d.isNullOrBlank()) {
                            dates.add(d)
                        }
                    }
                }
            } catch (_: Exception) {
                try {
                    database.rawQuery(
                        """SELECT create_time FROM "${session.tableName}" WHERE create_time > 946684800""",
                        null
                    ).use { c ->
                        while (c.moveToNext()) {
                            dates.add(fmt.format(java.util.Date(c.getLong(0) * 1000L)))
                        }
                    }
                } catch (_: Exception) {
                }
            }
        }
        return dates.sorted()
    }

    fun fetchEmojiMessageContents(): List<String> {
        val database = db ?: return emptyList()
        val snapshot = sessions
        val contents = ArrayList<String>()
        for (session in snapshot) {
            if (!tableExists(database, session.tableName)) continue
            try {
                database.rawQuery(
                    """SELECT COALESCE(message_content, '') FROM "${session.tableName}" WHERE local_type = 47""",
                    null
                ).use { c ->
                    while (c.moveToNext()) {
                        val content = c.getString(0)
                        if (!content.isNullOrBlank()) {
                            contents.add(content)
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }
        return contents
    }

    data class DayChatSessionEntry(
        val session: ChatSession,
        val messageCount: Int,
        val mediaCount: Int,
        val firstMessageTs: Long
    )

    fun fetchSessionsOnDate(dateKey: String): List<DayChatSessionEntry> {
        val database = db ?: return emptyList()
        val fmt = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.US)
        val startDate = runCatching { fmt.parse(dateKey) }.getOrNull() ?: return emptyList()
        val cal = java.util.Calendar.getInstance()
        cal.time = startDate
        cal.set(java.util.Calendar.HOUR_OF_DAY, 0)
        cal.set(java.util.Calendar.MINUTE, 0)
        cal.set(java.util.Calendar.SECOND, 0)
        cal.set(java.util.Calendar.MILLISECOND, 0)
        val startSec = cal.timeInMillis / 1000L
        cal.add(java.util.Calendar.DAY_OF_MONTH, 1)
        val endSec = cal.timeInMillis / 1000L
        val snapshot = sessions
        val entries = ArrayList<DayChatSessionEntry>()
        for (session in snapshot) {
            if (!tableExists(database, session.tableName)) continue
            try {
                database.rawQuery(
                    """
                    SELECT COUNT(*),
                           SUM(CASE WHEN local_type IN (3, 34, 43, 47) THEN 1 ELSE 0 END),
                           MIN(create_time)
                    FROM "${session.tableName}"
                    WHERE create_time >= ? AND create_time < ?
                    """.trimIndent(),
                    arrayOf(startSec.toString(), endSec.toString())
                ).use { c ->
                    if (c.moveToFirst()) {
                        val count = c.getInt(0)
                        if (count > 0) {
                            entries.add(
                                DayChatSessionEntry(
                                    session = session,
                                    messageCount = count,
                                    mediaCount = c.getInt(1),
                                    firstMessageTs = c.getLong(2)
                                )
                            )
                        }
                    }
                }
            } catch (_: Exception) {
            }
        }
        return entries.sortedWith(compareByDescending<DayChatSessionEntry> { it.messageCount }.thenByDescending { it.firstMessageTs })
    }

    fun fetchDayArchive(dateKey: String, dayStartSec: Long, dayEndSec: Long): TimeTravelDaySummary {
        val database = db ?: return TimeTravelDaySummary(
            dateKey = dateKey,
            totalMessages = 0,
            sentByMe = 0,
            received = 0,
            activeSessionCount = 0,
            peakHour = null,
            imageCount = 0,
            videoCount = 0,
            voiceCount = 0,
            emojiCount = 0,
            linkQuoteCount = 0,
            fileCount = 0,
            redPacketTransferCount = 0,
            topContacts = emptyList(),
            sampleLines = emptyList()
        )
        var totalMessages = 0
        var sentByMe = 0
        var received = 0
        var activeSessionCount = 0
        var imageCount = 0
        var videoCount = 0
        var voiceCount = 0
        var voiceTotalDurationSec = 0
        val voiceSampleLines = mutableListOf<String>()
        var emojiCount = 0
        var linkQuoteCount = 0
        var fileCount = 0
        var redPacketTransferCount = 0
        var locationCount = 0
        var callCount = 0
        var miniProgramCount = 0
        var mergedForwardCount = 0
        var channelsVideoCount = 0
        var contactCardCount = 0
        var patPatRecallCount = 0
        val specialMessageHighlights = mutableListOf<String>()

        fun extractXmlTag(xml: String, tag: String): String? {
            val open = "<$tag>"
            val close = "</$tag>"
            val s = xml.indexOf(open)
            if (s < 0) return null
            val e = xml.indexOf(close, s + open.length)
            if (e < 0) return null
            var v = xml.substring(s + open.length, e)
            val cs = v.indexOf("<![CDATA[")
            if (cs >= 0) {
                val ce = v.indexOf("]]>", cs + 9)
                if (ce >= 0) v = v.substring(cs + 9, ce)
            }
            return v.replace(Regex("\\s+"), " ").trim().takeIf { it.isNotEmpty() }
        }

        fun extractXmlAttr(xml: String, attr: String): String? {
            val key = "$attr=\""
            val s = xml.indexOf(key)
            if (s < 0) return null
            val e = xml.indexOf("\"", s + key.length)
            if (e < 0) return null
            return xml.substring(s + key.length, e).trim().takeIf { it.isNotEmpty() }
        }
        val hourCounts = IntArray(24)
        val cal = java.util.Calendar.getInstance()
        val contactStats = mutableListOf<TimeTravelContactStat>()
        val sampleLines = mutableListOf<String>()

        for (session in sessions) {
            if (!tableExists(database, session.tableName)) continue
            var sTotal = 0
            var sMedia = 0
            try {
                database.rawQuery(
                    """SELECT create_time, local_type, real_sender_id, message_content FROM "${session.tableName}" WHERE create_time >= ? AND create_time < ? ORDER BY create_time ASC""",
                    arrayOf(dayStartSec.toString(), dayEndSec.toString())
                ).use { c ->
                    while (c.moveToNext()) {
                        val ts = c.getLong(0)
                        val ltype = c.getLong(1)
                        val senderId = c.getInt(2)
                        val rawContent = c.getString(3) ?: ""
                        totalMessages++
                        sTotal++
                        if (senderId == 2) sentByMe++ else received++

                        cal.timeInMillis = ts * 1000L
                        val hour = cal.get(java.util.Calendar.HOUR_OF_DAY)
                        if (hour in 0..23) hourCounts[hour]++

                        when (ltype) {
                            3L -> { imageCount++; sMedia++ }
                            43L, 62L -> { videoCount++; sMedia++ }
                            34L -> {
                                voiceCount++; sMedia++
                                var durSec = 0
                                val ms = extractXmlAttr(rawContent, "voicelength")?.toIntOrNull() ?: 0
                                if (ms > 0) {
                                    durSec = maxOf(1, (ms + 500) / 1000)
                                    voiceTotalDurationSec += durSec
                                }
                                val trans = extractXmlTag(rawContent, "voicetrans")
                                if (trans != null && voiceSampleLines.size < 10) {
                                    val durLabel = if (durSec > 0) "(${durSec}s) " else ""
                                    voiceSampleLines.add("${session.title}：${durLabel}${trans.take(60)}")
                                }
                            }
                            47L -> { emojiCount++; sMedia++ }
                            48L -> {
                                locationCount++
                                val label = extractXmlAttr(rawContent, "label") ?: extractXmlAttr(rawContent, "poiname")
                                if (label != null && specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("位置：${session.title} · ${label.take(36)}")
                                }
                            }
                            42L -> {
                                contactCardCount++
                                val nick = extractXmlAttr(rawContent, "nickname")
                                if (nick != null && specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("名片：${session.title} 分享了「${nick.take(24)}」")
                                }
                            }
                            50L -> {
                                callCount++
                                if (specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("音视频通话：${session.title}")
                                }
                            }
                            49L, 21474836529L -> {
                                val subType = extractXmlTag(rawContent, "type")?.toIntOrNull() ?: 0
                                val title = extractXmlTag(rawContent, "title")
                                when (subType) {
                                    6 -> {
                                        fileCount++; sMedia++
                                        if (title != null && specialMessageHighlights.size < 12) {
                                            specialMessageHighlights.add("文件：${title.take(36)}")
                                        }
                                    }
                                    19 -> {
                                        mergedForwardCount++
                                        if (title != null && specialMessageHighlights.size < 12) {
                                            specialMessageHighlights.add("合并转发：${title.take(36)}")
                                        }
                                    }
                                    33, 36 -> {
                                        miniProgramCount++
                                        if (title != null && specialMessageHighlights.size < 12) {
                                            specialMessageHighlights.add("小程序：${title.take(36)}")
                                        }
                                    }
                                    51 -> {
                                        channelsVideoCount++
                                        if (title != null && specialMessageHighlights.size < 12) {
                                            specialMessageHighlights.add("视频号：${title.take(36)}")
                                        }
                                    }
                                    2000, 2001 -> {
                                        redPacketTransferCount++
                                        if (title != null && specialMessageHighlights.size < 12) {
                                            specialMessageHighlights.add("红包/转账：${title.take(30)}")
                                        }
                                    }
                                    else -> {
                                        linkQuoteCount++
                                        if (title != null && specialMessageHighlights.size < 12) {
                                            specialMessageHighlights.add("链接/引用：${title.take(36)}")
                                        }
                                    }
                                }
                            }
                            244813135921L -> {
                                linkQuoteCount++
                                val title = extractXmlTag(rawContent, "title")
                                if (title != null && specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("引用：${title.take(36)}")
                                }
                            }
                            25769803825L -> {
                                fileCount++; sMedia++
                                val title = extractXmlTag(rawContent, "title")
                                if (title != null && specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("文件：${title.take(36)}")
                                }
                            }
                            141733920817L -> {
                                miniProgramCount++
                                val title = extractXmlTag(rawContent, "title")
                                if (title != null && specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("小程序：${title.take(36)}")
                                }
                            }
                            103079215153L -> {
                                mergedForwardCount++
                                val title = extractXmlTag(rawContent, "title")
                                if (title != null && specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("合并转发：${title.take(36)}")
                                }
                            }
                            140737488355328L -> {
                                channelsVideoCount++
                                val title = extractXmlTag(rawContent, "title")
                                if (title != null && specialMessageHighlights.size < 12) {
                                    specialMessageHighlights.add("视频号：${title.take(36)}")
                                }
                            }
                            8589934592049L, 8594229559345L -> { redPacketTransferCount++ }
                            10000L, 10002L, 266287972401L -> {
                                patPatRecallCount++
                                if (specialMessageHighlights.size < 12) {
                                    val title = extractXmlTag(rawContent, "title") ?: extractXmlTag(rawContent, "replacemsg")
                                    if (title != null) {
                                        specialMessageHighlights.add("互动/提醒：${title.take(36)}")
                                    }
                                }
                            }
                            1L -> {
                                val clean = rawContent
                                    .replace(Regex("\\s+"), " ")
                                    .trim()
                                if (clean.isNotEmpty() && !clean.startsWith("<") && sampleLines.size < 20) {
                                    sampleLines.add("${session.title}：${clean.take(80)}")
                                }
                            }
                        }
                    }
                }
            } catch (_: Exception) {
            }
            if (sTotal > 0) {
                activeSessionCount++
                contactStats.add(
                    TimeTravelContactStat(
                        talker = session.username,
                        displayName = session.title,
                        messageCount = sTotal,
                        mediaCount = sMedia
                    )
                )
            }
        }

        val maxHourVal = hourCounts.maxOrNull() ?: 0
        val peakHour = if (maxHourVal > 0) hourCounts.indexOfFirst { it == maxHourVal } else null
        val topContacts = contactStats.sortedByDescending { it.messageCount }.take(5)

        return TimeTravelDaySummary(
            dateKey = dateKey,
            totalMessages = totalMessages,
            sentByMe = sentByMe,
            received = received,
            activeSessionCount = activeSessionCount,
            peakHour = peakHour,
            imageCount = imageCount,
            videoCount = videoCount,
            voiceCount = voiceCount,
            voiceTotalDurationSec = voiceTotalDurationSec,
            voiceSampleLines = voiceSampleLines,
            emojiCount = emojiCount,
            linkQuoteCount = linkQuoteCount,
            fileCount = fileCount,
            redPacketTransferCount = redPacketTransferCount,
            locationCount = locationCount,
            callCount = callCount,
            miniProgramCount = miniProgramCount,
            mergedForwardCount = mergedForwardCount,
            channelsVideoCount = channelsVideoCount,
            contactCardCount = contactCardCount,
            patPatRecallCount = patPatRecallCount,
            specialMessageHighlights = specialMessageHighlights,
            topContacts = topContacts,
            sampleLines = sampleLines
        )
    }
}

data class FoxMemoryQAResult(
    val answer: String,
    val suggestedDateKeys: List<String> = emptyList(),
    val matchedSnippets: List<String> = emptyList()
)

fun DatabaseManager.fetchTopActiveDay(): Pair<String, Int>? {
    val db = try {
        val f = this::class.java.getDeclaredField("db").apply { isAccessible = true }
        f.get(this) as? android.database.sqlite.SQLiteDatabase
    } catch (_: Exception) { null } ?: return null
    val fmt = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.CHINA)
    val dayCounts = mutableMapOf<String, Int>()
    for (session in sessions) {
        try {
            db.rawQuery("SELECT create_time FROM \"${session.tableName}\" WHERE create_time > 0", null).use { c ->
                while (c.moveToNext()) {
                    val ts = c.getLong(0)
                    val key = fmt.format(java.util.Date(ts * 1000L))
                    dayCounts[key] = (dayCounts[key] ?: 0) + 1
                }
            }
        } catch (_: Exception) {}
    }
    return dayCounts.maxByOrNull { it.value }?.let { it.key to it.value }
}

fun DatabaseManager.searchArchiveForMemory(query: String, limit: Int = 12): FoxMemoryQAResult {
    val trimmed = query.trim()
    if (trimmed.contains("聊得最多") || trimmed.contains("话最多") || trimmed.contains("最热闹")) {
        val top = fetchTopActiveDay()
        return if (top != null) {
            FoxMemoryQAResult(
                answer = "我聊得最多的一天是 ${top.first}，那一天一共留下了 ${top.second} 条消息！点下方日期可以直接让 Fox 带你回到那一天。",
                suggestedDateKeys = listOf(top.first)
            )
        } else {
            FoxMemoryQAResult(answer = "当前账号暂时没有足够的聊天记录可供统计。")
        }
    }
    if (trimmed.contains("最常联系") || trimmed.contains("联系最多") || trimmed.contains("聊天最多的人")) {
        val top = sessions.sortedByDescending { it.messageCount }.take(5)
        if (top.isEmpty()) return FoxMemoryQAResult(answer = "当前账号还没有会话记录。")
        val lines = top.mapIndexed { idx, s -> "${idx + 1}. ${s.title}（${s.messageCount} 条）" }
        return FoxMemoryQAResult(answer = "根据消息总数，我最常联系的会话是：\n" + lines.joinToString("\n"))
    }
    val stopPhrases = listOf(
        "我是在哪天去的", "是在哪天去的", "哪天去的", "什么时候去的", "什么时候", "什么时间",
        "和谁一起去的", "和谁一起", "和谁", "帮我找一下", "帮我查一下", "帮我找", "帮我查",
        "我记得", "好像", "模糊", "哪里", "哪儿", "怎么", "为什么", "上次", "最近", "之前", "以前",
        "聊天记录", "聊天", "记录", "对话", "消息", "一下", "的", "了", "吗", "呢", "啊", "吧",
        "？", "?", "，", ",", "。", ".", "、", "：", ":"
    )
    val stopSet = setOf("我", "你", "您", "他", "她", "它", "是", "有", "在", "去", "到", "和", "与", "跟", "给", "这", "那")
    var cleaned = trimmed
    for (sp in stopPhrases) cleaned = cleaned.replace(sp, " ")
    val tokens = cleaned.split(Regex("\\s+"))
        .map { it.trim() }
        .filter { it.length >= 2 && it !in stopSet }
        .distinct()
    val keywords = if (tokens.isEmpty()) listOf(trimmed) else tokens.take(5)

    val db = try {
        val f = this::class.java.getDeclaredField("db").apply { isAccessible = true }
        f.get(this) as? android.database.sqlite.SQLiteDatabase
    } catch (_: Exception) { null } ?: return FoxMemoryQAResult(answer = "数据库未就绪，请稍后再试。")

    val fmt = java.text.SimpleDateFormat("yyyy-MM-dd", java.util.Locale.CHINA)
    data class Hit(val score: Int, val ts: Long, val dateKey: String, val who: String, val text: String)
    val hits = mutableListOf<Hit>()
    val whereClause = keywords.joinToString(" OR ") { "message_content LIKE ?" }
    val whereArgs = keywords.map { "%$it%" }.toTypedArray()
    for (session in sessions) {
        try {
            db.rawQuery(
                "SELECT create_time, local_type, COALESCE(message_content, '') FROM \"${session.tableName}\" WHERE ($whereClause) ORDER BY create_time DESC LIMIT 15",
                whereArgs
            ).use { c ->
                while (c.moveToNext()) {
                    val ts = c.getLong(0)
                    val ltype = c.getLong(1)
                    val content = c.getString(2) ?: ""
                    var score = 0
                    for (kw in keywords) {
                        if (content.contains(kw, ignoreCase = true)) {
                            score += if (kw.length >= 4) 14 else 10
                        }
                    }
                    if (score == 0) continue
                    val dateKey = fmt.format(java.util.Date(ts * 1000L))
                    val prefix = when (ltype) {
                        48L -> "[位置] "
                        34L -> "[语音转写] "
                        else -> ""
                    }
                    val flat = content.replace(Regex("\\s+"), " ").trim().take(70)
                    hits.add(Hit(score, ts, dateKey, session.title, "$prefix$flat"))
                }
            }
        } catch (_: Exception) {}
        if (hits.size >= limit * 4) break
    }
    if (hits.isEmpty()) {
        return FoxMemoryQAResult(
            answer = "暂时没有在本地记录里找到和「${keywords.joinToString("、")}」直接相关的消息，可以换个更短的关键词再试一次。"
        )
    }
    val rankedHits = hits.sortedWith(compareByDescending<Hit> { it.score }.thenByDescending { it.ts })
    val bestScore = rankedHits.first().score
    val cutoff = kotlin.math.max(10, kotlin.math.ceil(bestScore * 0.58).toInt())
    val topHits = rankedHits.filter { it.score >= cutoff }.take(limit)
    val uniqueDates = topHits.map { it.dateKey }.distinct()
    val uniqueWho = topHits.map { it.who }.distinct()
    val snippets = topHits.take(6).map { "${it.dateKey} · ${it.who}：${it.text}" }
    return FoxMemoryQAResult(
        answer = "我找到了 ${hits.size} 条和「${keywords.joinToString(" ")}」相关的线索，主要集中在 ${uniqueDates.take(3).joinToString("、")}，涉及 ${uniqueWho.take(4).joinToString("、")}。点下方日期可直接回顾当天详情。",
        suggestedDateKeys = uniqueDates.take(5),
        matchedSnippets = snippets
    )
}

data class AvatarDownloadResult(
    val missingCount: Int,
    val totalWithUrl: Int,
    val downloaded: Int,
    val skipped: Int,
    val failed: Int
)

fun DatabaseManager.downloadMissingAvatars(): AvatarDownloadResult {
    val missingSessions = sessions.filter { s ->
        val path = s.avatarPath
        path.isNullOrBlank() || resolveMediaFile(path) == null
    }
    val missingCount = missingSessions.size
    val missingSet = missingSessions.map { it.username }.toSet()
    val urlRegex = Regex("""https?://(?:wx|thirdwx)\.qlogo\.cn/[^\s"'<>\\)]+""", RegexOption.IGNORE_CASE)
    val candidates = linkedMapOf<String, String>()

    val database = this.javaClass.getDeclaredField("db").let { f ->
        f.isAccessible = true
        f.get(this) as? android.database.sqlite.SQLiteDatabase
    } ?: return AvatarDownloadResult(missingCount, 0, 0, 0, 0)

    try {
        database.rawQuery("SELECT username, COALESCE(avatar_path, '') FROM contact_avatars", null).use { c ->
            while (c.moveToNext()) {
                val uname = c.getString(0) ?: continue
                val value = c.getString(1) ?: continue
                if (uname in missingSet && (value.startsWith("http://") || value.startsWith("https://"))) {
                    candidates[uname] = value
                }
            }
        }
    } catch (_: Exception) {}

    if (candidates.size < missingCount) {
        try {
            database.rawQuery("SELECT * FROM contact", null).use { c ->
                val cols = c.columnCount
                while (c.moveToNext()) {
                    val uname = c.getString(0) ?: continue
                    if (uname !in missingSet || candidates.containsKey(uname)) continue
                    for (i in 1 until cols) {
                        val raw = try { c.getString(i) } catch (_: Exception) { null } ?: continue
                        if (!raw.contains("qlogo.cn", ignoreCase = true)) continue
                        val m = urlRegex.find(raw)
                        if (m != null) {
                            candidates[uname] = m.value
                            break
                        }
                    }
                }
            }
        } catch (_: Exception) {}
    }

    if (candidates.isEmpty()) {
        return AvatarDownloadResult(missingCount, 0, 0, 0, 0)
    }

    val avatarsDir = File(directoryFor(activeAccountId), "avatars").apply { mkdirs() }
    var downloaded = 0
    var skipped = 0
    var failed = 0
    val updatedPaths = mutableListOf<Pair<String, String>>()

    for ((uname, urlStr) in candidates) {
        val safeName = uname.replace(Regex("[^A-Za-z0-9._-]"), "_")
        val dest = File(avatarsDir, "$safeName.jpg")
        if (dest.exists() && dest.length() > 0L) {
            skipped++
            updatedPaths.add(uname to "avatars/$safeName.jpg")
            continue
        }
        try {
            val conn = (java.net.URL(urlStr).openConnection() as java.net.HttpURLConnection).apply {
                connectTimeout = 8000
                readTimeout = 8000
                setRequestProperty("User-Agent", "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.50")
            }
            if (conn.responseCode in 200..299) {
                val bytes = conn.inputStream.use { it.readBytes() }
                if (bytes.size in 64..(4 * 1024 * 1024)) {
                    dest.writeBytes(bytes)
                    downloaded++
                    updatedPaths.add(uname to "avatars/$safeName.jpg")
                } else {
                    failed++
                }
            } else {
                failed++
            }
            conn.disconnect()
        } catch (_: Exception) {
            failed++
        }
    }

    for ((uname, rel) in updatedPaths) {
        try {
            database.execSQL(
                "INSERT OR REPLACE INTO contact_avatars (username, avatar_path) VALUES (?, ?)",
                arrayOf(uname, rel)
            )
        } catch (_: Exception) {}
    }

    return AvatarDownloadResult(missingCount, candidates.size, downloaded, skipped, failed)
}
