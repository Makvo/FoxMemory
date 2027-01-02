import Foundation
import CryptoKit
import CommonCrypto
import Security
import LocalAuthentication
import UIKit

final class VaultManager: ObservableObject {
    static let shared = VaultManager()

    private static let magicBytes: [UInt8] = [0x46, 0x4D, 0x58, 0x31] // "FMX1"
    private static let defaultChunkSize: UInt32 = 1_048_576 // 1 MB
    private static let pbkdf2Iterations: UInt32 = 150_000
    private static let keychainService = "com.ming.foxmemory.vault"
    private static let keychainAccount = "master_key"
    private static let vaultFileName = "foxmemory_vault.json"
    private static let faceIDDefaultsKey = "foxmemory.faceid.enabled"

    struct VaultMetadata: Codable {
        let version: Int
        let saltBase64: String
        let iterations: UInt32
        let wrappedKeyBase64: String
    }

    @Published var isVaultConfigured: Bool = false
    @Published var isUnlocked: Bool = false
    @Published var isFaceIDEnabled: Bool {
        didSet { UserDefaults.standard.set(isFaceIDEnabled, forKey: Self.faceIDDefaultsKey) }
    }

    // Encryption progress state
    @Published var isEncrypting: Bool = false
    @Published var encryptedDoneCount: Int = 0
    @Published var encryptTotalCount: Int = 0
    @Published var encryptCurrentFile: String = ""
    @Published var encryptStatusText: String = ""

    private var masterKey: SymmetricKey?
    private var cancelRequested: Bool = false

    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var tempDecryptedDir: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("fm_decrypted", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                 attributes: [.protectionKey: FileProtectionType.complete])
        return dir
    }

    static var vaultMetadataURL: URL {
        documentsURL.appendingPathComponent(vaultFileName)
    }

    private init() {
        self.isFaceIDEnabled = UserDefaults.standard.object(forKey: Self.faceIDDefaultsKey) as? Bool ?? true
        refreshState()
    }

    func refreshState() {
        let exists = FileManager.default.fileExists(atPath: Self.vaultMetadataURL.path)
        self.isVaultConfigured = exists
        if !exists {
            self.isUnlocked = true
            self.masterKey = nil
        } else if self.masterKey == nil {
            self.isUnlocked = false
        }
    }

    func lock() {
        guard isVaultConfigured else { return }
        self.masterKey = nil
        self.isUnlocked = false
        Self.wipeTempDecryptedFiles()
    }

    static func wipeTempDecryptedFiles() {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("fm_decrypted", isDirectory: true)
        try? fm.removeItem(at: dir)
    }

    // MARK: - Key Derivation & Keychain

    private static func deriveKey(passcode: String, salt: Data, iterations: UInt32) -> SymmetricKey? {
        guard let passwordData = passcode.data(using: .utf8) else { return nil }
        var derivedBytes = [UInt8](repeating: 0, count: 32)
        let status = derivedBytes.withUnsafeMutableBytes { derivedBuf in
            salt.withUnsafeBytes { saltBuf in
                passwordData.withUnsafeBytes { passBuf in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passBuf.baseAddress?.assumingMemoryBound(to: Int8.self),
                        passwordData.count,
                        saltBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        iterations,
                        derivedBuf.baseAddress?.assumingMemoryBound(to: UInt8.self),
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return SymmetricKey(data: Data(derivedBytes))
    }

    private static func saveMasterKeyToKeychain(_ keyData: Data) {
        let deleteQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount
        ]
        SecItemDelete(deleteQuery as CFDictionary)

        let addQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecValueData as String: keyData,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        ]
        SecItemAdd(addQuery as CFDictionary, nil)
    }

    private static func loadMasterKeyFromKeychain() -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: keychainAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else { return nil }
        return data
    }

    func createVault(passcode: String) throws {
        var salt = Data(count: 32)
        _ = salt.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }
        var masterBytes = Data(count: 32)
        _ = masterBytes.withUnsafeMutableBytes { SecRandomCopyBytes(kSecRandomDefault, 32, $0.baseAddress!) }

        guard let kek = Self.deriveKey(passcode: passcode, salt: salt, iterations: Self.pbkdf2Iterations) else {
            throw NSError(domain: "FoxMemoryVault", code: 1, userInfo: [NSLocalizedDescriptionKey: "密钥派生失败"])
        }
        let sealed = try AES.GCM.seal(masterBytes, using: kek)
        guard let combined = sealed.combined else {
            throw NSError(domain: "FoxMemoryVault", code: 2, userInfo: [NSLocalizedDescriptionKey: "主密钥封装失败"])
        }

        let meta = VaultMetadata(
            version: 1,
            saltBase64: salt.base64EncodedString(),
            iterations: Self.pbkdf2Iterations,
            wrappedKeyBase64: combined.base64EncodedString()
        )
        let data = try JSONEncoder().encode(meta)
        try data.write(to: Self.vaultMetadataURL, options: [.atomic, .completeFileProtection])
        Self.saveMasterKeyToKeychain(masterBytes)

        self.masterKey = SymmetricKey(data: masterBytes)
        self.isVaultConfigured = true
        self.isUnlocked = true
    }

    func unlockWithPasscode(_ passcode: String) -> Bool {
        guard let data = try? Data(contentsOf: Self.vaultMetadataURL),
              let meta = try? JSONDecoder().decode(VaultMetadata.self, from: data),
              let salt = Data(base64Encoded: meta.saltBase64),
              let wrapped = Data(base64Encoded: meta.wrappedKeyBase64),
              let kek = Self.deriveKey(passcode: passcode, salt: salt, iterations: meta.iterations),
              let sealed = try? AES.GCM.SealedBox(combined: wrapped),
              let masterBytes = try? AES.GCM.open(sealed, using: kek),
              masterBytes.count == 32 else {
            return false
        }
        Self.saveMasterKeyToKeychain(masterBytes)
        self.masterKey = SymmetricKey(data: masterBytes)
        self.isUnlocked = true
        return true
    }

    func unlockWithBiometrics(completion: @escaping (Bool, String?) -> Void) {
        guard isFaceIDEnabled, let keyData = Self.loadMasterKeyFromKeychain() else {
            completion(false, "请使用加密口令解锁")
            return
        }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            completion(false, error?.localizedDescription ?? "设备未启用面容或密码")
            return
        }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: "解锁 FoxMemory 加密聊天档案") { [weak self] success, evalErr in
            DispatchQueue.main.async {
                if success, let self {
                    self.masterKey = SymmetricKey(data: keyData)
                    self.isUnlocked = true
                    completion(true, nil)
                } else {
                    completion(false, evalErr?.localizedDescription)
                }
            }
        }
    }

    // MARK: - Chunked AES-256-GCM File Format ("FMX1")

    private static func makeAAD(chunkIndex: UInt64) -> Data {
        var aad = Data(magicBytes)
        var le = chunkIndex.littleEndian
        withUnsafeBytes(of: &le) { aad.append(contentsOf: $0) }
        return aad
    }

    static func isEncryptedFile(_ url: URL) -> Bool {
        url.pathExtension.lowercased() == "enc"
    }

    static func hasValidFMX1Header(_ url: URL) -> Bool {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? fh.close() }
        guard let header = try? fh.read(upToCount: 4), header.count == 4 else { return false }
        return Array(header) == magicBytes
    }

    func encryptFile(sourceURL: URL, destinationURL: URL) throws {
        guard let key = masterKey else {
            throw NSError(domain: "FoxMemoryVault", code: 3, userInfo: [NSLocalizedDescriptionKey: "密钥库未解锁"])
        }
        let fm = FileManager.default
        let attrs = try fm.attributesOfItem(atPath: sourceURL.path)
        let originalSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0

        let tmpURL = destinationURL.appendingPathExtension("tmp")
        try? fm.removeItem(at: tmpURL)
        fm.createFile(atPath: tmpURL.path, contents: nil,
                      attributes: [.protectionKey: FileProtectionType.complete])

        guard let reader = try? FileHandle(forReadingFrom: sourceURL),
              let writer = try? FileHandle(forWritingTo: tmpURL) else {
            try? fm.removeItem(at: tmpURL)
            throw NSError(domain: "FoxMemoryVault", code: 4, userInfo: [NSLocalizedDescriptionKey: "无法打开文件进行加密"])
        }

        defer {
            try? reader.close()
            try? writer.close()
        }

        // Write header: magic (4) + chunkSize (4) + originalSize (8)
        var header = Data(Self.magicBytes)
        var chunkSizeLE = Self.defaultChunkSize.littleEndian
        var origSizeLE = originalSize.littleEndian
        withUnsafeBytes(of: &chunkSizeLE) { header.append(contentsOf: $0) }
        withUnsafeBytes(of: &origSizeLE) { header.append(contentsOf: $0) }
        try writer.write(contentsOf: header)

        var chunkIndex: UInt64 = 0
        while true {
            let shouldContinue: Bool = try autoreleasepool {
                guard let chunk = try reader.read(upToCount: Int(Self.defaultChunkSize)), !chunk.isEmpty else {
                    return false
                }
                let aad = Self.makeAAD(chunkIndex: chunkIndex)
                let sealed = try AES.GCM.seal(chunk, using: key, authenticating: aad)
                guard let combined = sealed.combined else {
                    throw NSError(domain: "FoxMemoryVault", code: 5, userInfo: [NSLocalizedDescriptionKey: "加密数据块失败"])
                }
                var lenLE = UInt32(combined.count).littleEndian
                var block = Data(capacity: 4 + combined.count)
                withUnsafeBytes(of: &lenLE) { block.append(contentsOf: $0) }
                block.append(combined)
                try writer.write(contentsOf: block)
                chunkIndex += 1
                return true
            }
            if !shouldContinue { break }
        }

        try writer.close()
        try reader.close()

        guard Self.hasValidFMX1Header(tmpURL) else {
            try? fm.removeItem(at: tmpURL)
            throw NSError(domain: "FoxMemoryVault", code: 6, userInfo: [NSLocalizedDescriptionKey: "加密文件头校验失败"])
        }

        try? fm.removeItem(at: destinationURL)
        try fm.moveItem(at: tmpURL, to: destinationURL)
        try? fm.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: destinationURL.path)
    }

    func decryptFileToData(_ url: URL) throws -> Data {
        guard let key = masterKey else {
            throw NSError(domain: "FoxMemoryVault", code: 3, userInfo: [NSLocalizedDescriptionKey: "密钥库未解锁"])
        }
        guard let reader = try? FileHandle(forReadingFrom: url) else {
            throw NSError(domain: "FoxMemoryVault", code: 7, userInfo: [NSLocalizedDescriptionKey: "无法打开加密文件"])
        }
        defer { try? reader.close() }

        guard let header = try reader.read(upToCount: 16), header.count == 16,
              Array(header.prefix(4)) == Self.magicBytes else {
            throw NSError(domain: "FoxMemoryVault", code: 8, userInfo: [NSLocalizedDescriptionKey: "加密文件格式无效"])
        }

        let origSize = header.subdata(in: 8..<16).withUnsafeBytes { $0.load(as: UInt64.self) }.littleEndian
        var output = Data()
        if origSize < 200_000_000 {
            output.reserveCapacity(Int(origSize))
        }

        var chunkIndex: UInt64 = 0
        while let lenData = try reader.read(upToCount: 4), lenData.count == 4 {
            let blockLen = Int(lenData.withUnsafeBytes { $0.load(as: UInt32.self) }.littleEndian)
            guard let combined = try reader.read(upToCount: blockLen), combined.count == blockLen else {
                throw NSError(domain: "FoxMemoryVault", code: 9, userInfo: [NSLocalizedDescriptionKey: "加密数据块不完整"])
            }
            let sealed = try AES.GCM.SealedBox(combined: combined)
            let aad = Self.makeAAD(chunkIndex: chunkIndex)
            let plain = try AES.GCM.open(sealed, using: key, authenticating: aad)
            output.append(plain)
            chunkIndex += 1
        }
        return output
    }

    func decryptFileToTempURL(_ url: URL, preferredExtension: String) throws -> URL {
        guard let key = masterKey else {
            throw NSError(domain: "FoxMemoryVault", code: 3, userInfo: [NSLocalizedDescriptionKey: "密钥库未解锁"])
        }
        let hash = SHA256.hash(data: Data(url.path.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
        let outURL = Self.tempDecryptedDir.appendingPathComponent("\(hash).\(preferredExtension)")
        if FileManager.default.fileExists(atPath: outURL.path) {
            return outURL
        }

        let tmpOut = outURL.appendingPathExtension("tmp")
        try? FileManager.default.removeItem(at: tmpOut)
        FileManager.default.createFile(atPath: tmpOut.path, contents: nil,
                                       attributes: [.protectionKey: FileProtectionType.complete])

        guard let reader = try? FileHandle(forReadingFrom: url),
              let writer = try? FileHandle(forWritingTo: tmpOut) else {
            try? FileManager.default.removeItem(at: tmpOut)
            throw NSError(domain: "FoxMemoryVault", code: 10, userInfo: [NSLocalizedDescriptionKey: "无法创建解密临时文件"])
        }
        defer {
            try? reader.close()
            try? writer.close()
        }

        guard let header = try reader.read(upToCount: 16), header.count == 16,
              Array(header.prefix(4)) == Self.magicBytes else {
            throw NSError(domain: "FoxMemoryVault", code: 8, userInfo: [NSLocalizedDescriptionKey: "加密文件格式无效"])
        }

        var chunkIndex: UInt64 = 0
        while true {
            let more: Bool = try autoreleasepool {
                guard let lenData = try reader.read(upToCount: 4), lenData.count == 4 else {
                    return false
                }
                let blockLen = Int(lenData.withUnsafeBytes { $0.load(as: UInt32.self) }.littleEndian)
                guard let combined = try reader.read(upToCount: blockLen), combined.count == blockLen else {
                    throw NSError(domain: "FoxMemoryVault", code: 9, userInfo: [NSLocalizedDescriptionKey: "加密数据块不完整"])
                }
                let sealed = try AES.GCM.SealedBox(combined: combined)
                let aad = Self.makeAAD(chunkIndex: chunkIndex)
                let plain = try AES.GCM.open(sealed, using: key, authenticating: aad)
                try writer.write(contentsOf: plain)
                chunkIndex += 1
                return true
            }
            if !more { break }
        }
        try writer.synchronize()
        try writer.close()
        try? FileManager.default.removeItem(at: outURL)
        try FileManager.default.moveItem(at: tmpOut, to: outURL)
        return outURL
    }

    // MARK: - Resumable In-Place Archive Encryption

    struct ArchiveStats {
        let plainCount: Int
        let encryptedCount: Int
        let scannedRoots: Int
    }

    private static let mediaSubdirNames: Set<String> = ["media", "media-extra", "avatars"]

    private static func allArchiveRootURLs(additionalRoots: [URL] = []) -> [URL] {
        let fm = FileManager.default
        var roots: [URL] = []
        var seen = Set<String>()

        func addRoot(_ url: URL) {
            let key = url.standardizedFileURL.resolvingSymlinksInPath().path
            if fm.fileExists(atPath: url.path) && seen.insert(key).inserted {
                roots.append(url)
            }
        }

        addRoot(documentsURL)
        for extra in additionalRoots {
            addRoot(extra)
        }
        let accountsRoot = documentsURL.appendingPathComponent("accounts", isDirectory: true)
        if let children = try? fm.contentsOfDirectory(
            at: accountsRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                var isDir: ObjCBool = false
                if fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue {
                    addRoot(child)
                }
            }
        }
        return roots
    }

    private static func collectArchiveFiles(
        additionalRoots: [URL] = [],
        includeEncrypted: Bool,
        cleanupTmp: Bool
    ) -> (files: [URL], rootCount: Int) {
        let fm = FileManager.default
        var results: [URL] = []
        var seen = Set<String>()

        func appendIfNew(_ url: URL) {
            let key = url.standardizedFileURL.resolvingSymlinksInPath().path
            if seen.insert(key).inserted {
                results.append(url)
            }
        }

        func walkDirectory(_ dir: URL) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: dir.path, isDirectory: &isDir), isDir.boolValue,
                  let enumerator = fm.enumerator(
                    at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                  ) else { return }
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent
                if name == ".DS_Store" || name.hasSuffix(".part") { continue }
                if name.hasSuffix(".tmp") {
                    if cleanupTmp { try? fm.removeItem(at: fileURL) }
                    continue
                }
                let isEnc = fileURL.pathExtension.lowercased() == "enc"
                if isEnc && !includeEncrypted { continue }
                if let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey]),
                   vals.isRegularFile == true {
                    appendIfNew(fileURL)
                }
            }
        }

        let roots = allArchiveRootURLs(additionalRoots: additionalRoots)
        for root in roots {
            // Top-level SQLite databases
            for dbName in ["foxmemory_indexed.db", "foxmemory.db"] {
                let plainURL = root.appendingPathComponent(dbName)
                if fm.fileExists(atPath: plainURL.path) {
                    appendIfNew(plainURL)
                }
                if includeEncrypted {
                    let encURL = root.appendingPathComponent(dbName + ".enc")
                    if fm.fileExists(atPath: encURL.path) {
                        appendIfNew(encURL)
                    }
                }
            }

            // Top-level media/, media-extra/, avatars/
            for sub in mediaSubdirNames {
                walkDirectory(root.appendingPathComponent(sub, isDirectory: true))
            }

            // WeFlow per-session layout: <session_folder>/(media|media-extra|avatars)/...
            if let children = try? fm.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            ) {
                for child in children {
                    let cname = child.lastPathComponent
                    if cname == "accounts" || mediaSubdirNames.contains(cname) { continue }
                    var isDir: ObjCBool = false
                    guard fm.fileExists(atPath: child.path, isDirectory: &isDir), isDir.boolValue else { continue }
                    for sub in mediaSubdirNames {
                        walkDirectory(child.appendingPathComponent(sub, isDirectory: true))
                    }
                }
            }
        }
        return (results, roots.count)
    }

    static func scanArchiveStats(additionalRoots: [URL] = []) -> ArchiveStats {
        let scan = collectArchiveFiles(additionalRoots: additionalRoots, includeEncrypted: true, cleanupTmp: false)
        var plain = 0
        var enc = 0
        for fileURL in scan.files {
            if fileURL.pathExtension.lowercased() == "enc" {
                enc += 1
            } else {
                plain += 1
            }
        }
        return ArchiveStats(plainCount: plain, encryptedCount: enc, scannedRoots: scan.rootCount)
    }

    func cancelEncryption() {
        cancelRequested = true
    }

    func encryptAllInPlace(additionalRoots: [URL] = [], onComplete: @escaping (Bool, String) -> Void) {
        guard !isEncrypting, masterKey != nil else {
            onComplete(false, masterKey == nil ? "密钥库未解锁，请重新输入口令解锁" : "当前已有加密任务正在进行")
            return
        }
        cancelRequested = false
        isEncrypting = true
        encryptedDoneCount = 0
        encryptTotalCount = 0
        encryptStatusText = "正在扫描待加密文件..."
        UIApplication.shared.isIdleTimerDisabled = true

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self else { return }
            let fm = FileManager.default
            let targets = Self.collectArchiveFiles(additionalRoots: additionalRoots, includeEncrypted: false, cleanupTmp: true).files

            DispatchQueue.main.async {
                self.encryptTotalCount = targets.count
                if targets.isEmpty {
                    self.isEncrypting = false
                    self.encryptStatusText = "未发现待加密的明文文件"
                    UIApplication.shared.isIdleTimerDisabled = false
                    onComplete(true, "未发现待加密的明文文件")
                }
            }
            guard !targets.isEmpty else { return }

            var done = 0
            var failed = 0
            var firstError: String?
            var lastUIUpdate = Date.distantPast
            let total = targets.count

            for url in targets {
                if self.cancelRequested {
                    break
                }
                autoreleasepool {
                    let encURL = url.appendingPathExtension("enc")
                    do {
                        try self.encryptFile(sourceURL: url, destinationURL: encURL)
                        try fm.removeItem(at: url)
                        done += 1
                    } catch {
                        failed += 1
                        if firstError == nil {
                            firstError = "\(url.lastPathComponent): \(error.localizedDescription)"
                        }
                    }
                }
                let now = Date()
                if done == total || now.timeIntervalSince(lastUIUpdate) >= 0.2 {
                    lastUIUpdate = now
                    let snapshotDone = done
                    let snapshotName = url.lastPathComponent
                    DispatchQueue.main.async {
                        self.encryptedDoneCount = snapshotDone
                        self.encryptCurrentFile = snapshotName
                        self.encryptStatusText = "正在加密 \(snapshotDone) / \(total)"
                    }
                }
            }

            let cancelled = self.cancelRequested
            DispatchQueue.main.async {
                self.encryptedDoneCount = done
                self.isEncrypting = false
                self.encryptCurrentFile = ""
                UIApplication.shared.isIdleTimerDisabled = false
                if cancelled {
                    let msg = "已暂停（已加密 \(done) 个文件，下次可继续）"
                    self.encryptStatusText = msg
                    onComplete(false, msg)
                } else if failed > 0 {
                    let detail = firstError.map { "，首个错误：\($0)" } ?? ""
                    let msg = "完成 \(done) 个，失败 \(failed) 个\(detail)"
                    self.encryptStatusText = msg
                    onComplete(false, msg)
                } else {
                    let msg = "已完成全部 \(done) 个文件的原地加密"
                    self.encryptStatusText = msg
                    onComplete(true, msg)
                }
            }
        }
    }
}
