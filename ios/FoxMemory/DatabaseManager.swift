import Foundation
import CryptoKit
import SQLite3

private let SQLITE_TRANSIENT_DESTRUCTOR = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

final class DatabaseManager: ObservableObject {
    @Published var sessions: [ChatSession] = []
    @Published var sessionStorageBytes: [String: Int64] = [:]
    @Published var isCalculatingStorage: Bool = false
    @Published var isLoaded: Bool = false
    @Published var statusMessage: String = "正在查找聊天数据库..."
    @Published var activeDatabaseURL: URL?
    @Published var accounts: [LocalAccount] = []
    @Published var activeAccountId: String = "default"

    private let accountsKey = "foxmemory.local.accounts"
    private let activeAccountKey = "foxmemory.local.activeAccountId"

    private var db: OpaquePointer?
    private var activeOpenPath: String?
    private let queue = DispatchQueue(label: "foxmemory.sqlite.queue", qos: .userInitiated)
    private var hasMediaIndex: Bool = false
    private var hasSessionMeta: Bool = false
    private var hasContactAvatars: Bool = false
    private var mySenderId: Int64?

    static var documentsURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    static var accountsRootURL: URL {
        documentsURL.appendingPathComponent("accounts", isDirectory: true)
    }

    var activeAccount: LocalAccount {
        accounts.first(where: { $0.id == activeAccountId })
            ?? LocalAccount(id: "default", name: "默认账号", createdAt: 0)
    }

    func directoryURL(for accountId: String) -> URL {
        if accountId == "default" {
            return Self.documentsURL
        }
        return Self.accountsRootURL.appendingPathComponent(accountId, isDirectory: true)
    }

    private var activeDataRootURL: URL {
        directoryURL(for: activeAccountId)
    }

    private var mediaRootURL: URL {
        activeDataRootURL
    }

    init() {
        loadAccountsState()
        if VaultManager.shared.isUnlocked {
            reloadDatabase()
        }
    }

    private func loadAccountsState() {
        let ud = UserDefaults.standard
        if let data = ud.data(forKey: accountsKey),
           let decoded = try? JSONDecoder().decode([LocalAccount].self, from: data),
           !decoded.isEmpty {
            accounts = decoded
        } else {
            accounts = [LocalAccount(id: "default", name: "默认账号", createdAt: Date().timeIntervalSince1970)]
        }
        if !accounts.contains(where: { $0.id == "default" }) {
            accounts.insert(LocalAccount(id: "default", name: "默认账号", createdAt: 0), at: 0)
        }
        let savedActive = ud.string(forKey: activeAccountKey) ?? "default"
        activeAccountId = accounts.contains(where: { $0.id == savedActive }) ? savedActive : "default"
        saveAccountsState()
    }

    private func saveAccountsState() {
        let ud = UserDefaults.standard
        if let data = try? JSONEncoder().encode(accounts) {
            ud.set(data, forKey: accountsKey)
        }
        ud.set(activeAccountId, forKey: activeAccountKey)
    }

    @discardableResult
    func createAccount(name: String) -> LocalAccount {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "账号 \(accounts.count + 1)" : trimmed
        let newId = "acc_" + UUID().uuidString.prefix(8).lowercased()
        let acc = LocalAccount(id: newId, name: finalName, createdAt: Date().timeIntervalSince1970)
        try? FileManager.default.createDirectory(at: directoryURL(for: newId), withIntermediateDirectories: true)
        accounts.append(acc)
        saveAccountsState()
        return acc
    }

    func switchAccount(to accountId: String) {
        guard accounts.contains(where: { $0.id == accountId }) else { return }
        activeAccountId = accountId
        saveAccountsState()
        closeDatabase()
        reloadDatabase()
    }

    func renameAccount(id: String, to newName: String) {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let idx = accounts.firstIndex(where: { $0.id == id }) else { return }
        accounts[idx].name = trimmed
        saveAccountsState()
    }

    private func deletedSessionsFileURL(for accountId: String) -> URL {
        directoryURL(for: accountId).appendingPathComponent("deleted_sessions.json")
    }

    private func loadDeletedSessions(for accountId: String) -> Set<String> {
        let url = deletedSessionsFileURL(for: accountId)
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(list)
    }

    func deleteSession(_ session: ChatSession) {
        let accountId = activeAccountId
        var deleted = loadDeletedSessions(for: accountId)
        deleted.insert(session.username)
        let url = deletedSessionsFileURL(for: accountId)
        if let data = try? JSONEncoder().encode(Array(deleted)) {
            try? data.write(to: url, options: [.atomic])
        }
        sessions.removeAll { $0.id == session.id || $0.username == session.username }
        statusMessage = "已删除会话「\(session.title)」"
    }

    func deleteAccount(id: String) {
        guard id != "default" else { return }
        let dir = directoryURL(for: id)
        if activeAccountId == id {
            activeAccountId = "default"
        }
        accounts.removeAll { $0.id == id }
        saveAccountsState()
        try? FileManager.default.removeItem(at: dir)
        closeDatabase()
        reloadDatabase()
    }

    func exportableDatabaseURL() -> URL? {
        let docs = activeDataRootURL
        let fm = FileManager.default
        for name in ["foxmemory_indexed.db", "foxmemory.db", "foxmemory_indexed.db.enc", "foxmemory.db.enc"] {
            let url = docs.appendingPathComponent(name)
            if fm.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    func importDatabaseFile(from sourceURL: URL, intoNewAccountNamed newName: String?) throws -> String {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if scoped { sourceURL.stopAccessingSecurityScopedResource() }
        }
        let targetAccountId: String
        if let newName {
            targetAccountId = createAccount(name: newName).id
        } else {
            targetAccountId = activeAccountId
        }
        let destDir = directoryURL(for: targetAccountId)
        try FileManager.default.createDirectory(at: destDir, withIntermediateDirectories: true)

        let ext = sourceURL.pathExtension.lowercased()
        let destName: String
        if ext == "enc" {
            destName = sourceURL.lastPathComponent.contains("indexed") ? "foxmemory_indexed.db.enc" : "foxmemory.db.enc"
        } else {
            destName = sourceURL.lastPathComponent.contains("indexed") ? "foxmemory_indexed.db" : "foxmemory_indexed.db"
        }
        let destURL = destDir.appendingPathComponent(destName)
        if FileManager.default.fileExists(atPath: destURL.path) {
            try FileManager.default.removeItem(at: destURL)
        }
        try FileManager.default.copyItem(at: sourceURL, to: destURL)
        try? FileManager.default.removeItem(at: sessionSortIndexURL(for: targetAccountId))
        switchAccount(to: targetAccountId)
        return destName
    }

    deinit {
        if let db {
            sqlite3_close(db)
        }
    }

    /// Closes the SQLite handle without clearing UI state (safe on app backgrounding).
    func closeHandleOnly() {
        queue.sync {
            if let db {
                sqlite3_close(db)
                self.db = nil
            }
            self.activeOpenPath = nil
        }
    }

    func closeDatabase() {
        closeHandleOnly()
        DispatchQueue.main.async {
            self.isLoaded = false
            self.sessions = []
            self.sessionStorageBytes = [:]
            self.isCalculatingStorage = false
            self.activeDatabaseURL = nil
        }
    }

    private func ensureOpenOnQueue() -> OpaquePointer? {
        if let db, let path = activeOpenPath, FileManager.default.fileExists(atPath: path) {
            return db
        }
        openIfAvailable()
        return self.db
    }

    func reloadDatabase() {
        queue.async { [weak self] in
            guard let self else { return }
            self.openIfAvailable()
        }
    }

    private func openIfAvailable() {
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        self.activeOpenPath = nil

        let docs = activeDataRootURL
        let fm = FileManager.default
        let candidates = [
            (docs.appendingPathComponent("foxmemory_indexed.db.enc"), true),
            (docs.appendingPathComponent("foxmemory_indexed.db"), false),
            (docs.appendingPathComponent("foxmemory.db.enc"), true),
            (docs.appendingPathComponent("foxmemory.db"), false)
        ]

        guard let found = candidates.first(where: { fm.fileExists(atPath: $0.0.path) }) else {
            DispatchQueue.main.async {
                self.isLoaded = false
                self.activeDatabaseURL = nil
                self.sessions = []
                self.statusMessage = "未在 App 文稿目录中找到 foxmemory_indexed.db（或 .enc）"
            }
            return
        }

        let target = found.0
        let isEncrypted = found.1
        let openURL: URL
        if isEncrypted {
            guard VaultManager.shared.isUnlocked else {
                DispatchQueue.main.async {
                    self.isLoaded = false
                    self.statusMessage = "数据库已加密，请先解锁"
                }
                return
            }
            do {
                openURL = try VaultManager.shared.decryptFileToTempURL(target, preferredExtension: "db")
            } catch {
                DispatchQueue.main.async {
                    self.isLoaded = false
                    self.statusMessage = "解密数据库失败: \(error.localizedDescription)"
                }
                return
            }
        } else {
            openURL = target
        }

        var handle: OpaquePointer?
        let rc = sqlite3_open_v2(openURL.path, &handle, SQLITE_OPEN_READONLY, nil)
        guard rc == SQLITE_OK, let opened = handle else {
            let err = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "未知错误"
            if let handle { sqlite3_close(handle) }
            DispatchQueue.main.async {
                self.isLoaded = false
                self.activeDatabaseURL = nil
                self.sessions = []
                self.statusMessage = "打开数据库失败: \(err)"
            }
            return
        }

        self.db = opened
        self.activeOpenPath = openURL.path
        self.hasMediaIndex = tableExists("media_index")
        self.hasSessionMeta = tableExists("session_meta")
        self.hasContactAvatars = tableExists("contact_avatars")
        self.mySenderId = detectMySenderId()

        let accountId = self.activeAccountId
        let fp = dbFingerprint(for: target)
        let cachedIndex = loadSortIndex(for: accountId, matching: fp)
        var loadedSessions = fetchSessionsSync()
        var cachedBytesMap: [String: Int64] = [:]
        if let cachedIndex {
            for i in loadedSessions.indices {
                if let entry = cachedIndex.sessions[loadedSessions[i].username] {
                    loadedSessions[i].storageBytes = entry.storageBytes
                    cachedBytesMap[loadedSessions[i].username] = entry.storageBytes
                    if loadedSessions[i].messageCount == 0 && entry.messageCount > 0 {
                        loadedSessions[i].messageCount = entry.messageCount
                    }
                }
            }
        }
        let finalSessions = loadedSessions
        let needsIndexBuild = (cachedIndex == nil) && !finalSessions.isEmpty
        DispatchQueue.main.async {
            self.activeDatabaseURL = target
            self.sessions = finalSessions
            self.sessionStorageBytes = cachedBytesMap
            self.isCalculatingStorage = false
            self.isLoaded = true
            self.statusMessage = "已加载 \(finalSessions.count) 个会话"
            if needsIndexBuild {
                self.computeSessionStorage(force: true)
            }
        }
    }

    private struct SessionSortIndexEntry: Codable {
        let storageBytes: Int64
        let messageCount: Int
    }

    private struct SessionSortIndex: Codable {
        let version: Int
        let dbFileName: String
        let dbSize: Int64
        let dbMtime: Int64
        let updatedAt: Int64
        let sessions: [String: SessionSortIndexEntry]
    }

    private func sessionSortIndexURL(for accountId: String) -> URL {
        directoryURL(for: accountId).appendingPathComponent("session_sort_index.json")
    }

    private func dbFingerprint(for url: URL) -> (fileName: String, size: Int64, mtime: Int64) {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        let mtime = Int64(((attrs?[.modificationDate] as? Date)?.timeIntervalSince1970) ?? 0)
        return (url.lastPathComponent, size, mtime)
    }

    private func loadSortIndex(for accountId: String, matching fp: (fileName: String, size: Int64, mtime: Int64)) -> SessionSortIndex? {
        let url = sessionSortIndexURL(for: accountId)
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(SessionSortIndex.self, from: data),
              decoded.version == 1,
              decoded.dbFileName == fp.fileName,
              decoded.dbSize == fp.size,
              decoded.dbMtime == fp.mtime else {
            return nil
        }
        return decoded
    }

    private func saveSortIndex(_ index: SessionSortIndex, for accountId: String) {
        let url = sessionSortIndexURL(for: accountId)
        if let data = try? JSONEncoder().encode(index) {
            try? data.write(to: url, options: [.atomic])
        }
    }

    func computeSessionStorageIfNeeded() {
        computeSessionStorage(force: false)
    }

    func computeSessionStorage(force: Bool) {
        guard !isCalculatingStorage, !sessions.isEmpty else { return }
        if !force, sessionStorageBytes.count == sessions.count { return }
        let snapshot = sessions
        let accountId = activeAccountId
        let targetURL = activeDatabaseURL
        DispatchQueue.main.async {
            self.isCalculatingStorage = true
        }
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue() else {
                DispatchQueue.main.async { self?.isCalculatingStorage = false }
                return
            }
            let fp = targetURL.map { self.dbFingerprint(for: $0) } ?? ("", 0, 0)
            if !force, let cached = self.loadSortIndex(for: accountId, matching: fp) {
                var cachedBytes: [String: Int64] = [:]
                var cachedCounts: [String: Int] = [:]
                for (k, v) in cached.sessions {
                    cachedBytes[k] = v.storageBytes
                    cachedCounts[k] = v.messageCount
                }
                DispatchQueue.main.async {
                    self.sessionStorageBytes = cachedBytes
                    for i in self.sessions.indices {
                        let u = self.sessions[i].username
                        if let b = cachedBytes[u] { self.sessions[i].storageBytes = b }
                        if self.sessions[i].messageCount == 0, let c = cachedCounts[u], c > 0 {
                            self.sessions[i].messageCount = c
                        }
                    }
                    self.isCalculatingStorage = false
                }
                return
            }

            let fm = FileManager.default
            let root = self.mediaRootURL
            var fileSizeCache: [String: Int64] = [:]
            var result: [String: Int64] = [:]
            var countMap: [String: Int] = [:]
            var indexEntries: [String: SessionSortIndexEntry] = [:]
            result.reserveCapacity(snapshot.count)

            for session in snapshot {
                guard self.isValidMsgTable(session.tableName) else {
                    result[session.username] = 0
                    countMap[session.username] = session.messageCount
                    indexEntries[session.username] = SessionSortIndexEntry(storageBytes: 0, messageCount: session.messageCount)
                    continue
                }
                var totalBytes: Int64 = 0
                var msgCount = session.messageCount

                let textSQL = "SELECT COUNT(*), COALESCE(SUM(LENGTH(CAST(message_content AS BLOB))), 0) FROM \"\(session.tableName)\""
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, textSQL, -1, &stmt, nil) == SQLITE_OK {
                    if sqlite3_step(stmt) == SQLITE_ROW {
                        if msgCount == 0 {
                            msgCount = Int(sqlite3_column_int64(stmt, 0))
                        }
                        totalBytes += sqlite3_column_int64(stmt, 1)
                    }
                }
                sqlite3_finalize(stmt)

                if self.hasMediaIndex {
                    let mediaSQL = """
                        SELECT DISTINCT mi.rel_path
                        FROM "\(session.tableName)" m
                        INNER JOIN media_index mi ON CAST(mi.message_id AS TEXT) = CAST(m.server_id AS TEXT)
                        WHERE mi.status = 'available'
                          AND m.local_type IN (3, 34, 43, 47)
                    """
                    var mStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, mediaSQL, -1, &mStmt, nil) == SQLITE_OK {
                        while sqlite3_step(mStmt) == SQLITE_ROW {
                            let rel = self.columnText(mStmt, 0)
                            guard !rel.isEmpty else { continue }
                            if let cached = fileSizeCache[rel] {
                                totalBytes += cached
                                continue
                            }
                            var fSize: Int64 = 0
                            let encURL = root.appendingPathComponent(rel + ".enc")
                            let plainURL = root.appendingPathComponent(rel)
                            if let attrs = try? fm.attributesOfItem(atPath: encURL.path),
                               let sz = (attrs[.size] as? NSNumber)?.int64Value {
                                fSize = sz
                            } else if let attrs = try? fm.attributesOfItem(atPath: plainURL.path),
                                      let sz = (attrs[.size] as? NSNumber)?.int64Value {
                                fSize = sz
                            }
                            fileSizeCache[rel] = fSize
                            totalBytes += fSize
                        }
                    }
                    sqlite3_finalize(mStmt)
                }
                result[session.username] = totalBytes
                countMap[session.username] = msgCount
                indexEntries[session.username] = SessionSortIndexEntry(storageBytes: totalBytes, messageCount: msgCount)
            }

            if !fp.fileName.isEmpty {
                let indexObj = SessionSortIndex(
                    version: 1,
                    dbFileName: fp.fileName,
                    dbSize: fp.size,
                    dbMtime: fp.mtime,
                    updatedAt: Int64(Date().timeIntervalSince1970),
                    sessions: indexEntries
                )
                self.saveSortIndex(indexObj, for: accountId)
            }

            DispatchQueue.main.async {
                self.sessionStorageBytes = result
                for i in self.sessions.indices {
                    let u = self.sessions[i].username
                    if let bytes = result[u] {
                        self.sessions[i].storageBytes = bytes
                    }
                    if self.sessions[i].messageCount == 0, let cnt = countMap[u], cnt > 0 {
                        self.sessions[i].messageCount = cnt
                    }
                }
                self.isCalculatingStorage = false
            }
        }
    }

    private func tableExists(_ name: String) -> Bool {
        guard let db else { return false }
        let sql = "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_text(stmt, 1, (name as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
        return sqlite3_step(stmt) == SQLITE_ROW
    }

    private func detectMySenderId() -> Int64? {
        guard let db else { return nil }
        let sql = "SELECT rowid FROM Name2Id WHERE user_name LIKE 'iphone:%' OR user_name LIKE 'mac:%' LIMIT 1"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        if sqlite3_step(stmt) == SQLITE_ROW {
            return sqlite3_column_int64(stmt, 0)
        }
        return nil
    }

    static func md5Hex(_ string: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(string.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private func isValidMsgTable(_ name: String) -> Bool {
        name.range(of: #"^Msg_[0-9a-fA-F]{32}$"#, options: .regularExpression) != nil
    }

    private func loadContactAvatarsMap() -> [String: String] {
        guard let db, hasContactAvatars else { return [:] }
        var map: [String: String] = [:]
        let sql = "SELECT username, avatar_path FROM contact_avatars WHERE avatar_path IS NOT NULL AND avatar_path != ''"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let uname = columnText(stmt, 0)
                let path = columnText(stmt, 1)
                if !uname.isEmpty && !path.isEmpty {
                    map[uname] = path
                }
            }
        }
        return map
    }

    private func fetchSessionsSync() -> [ChatSession] {
        guard let db else { return [] }
        let avatars = loadContactAvatarsMap()
        let deleted = loadDeletedSessions(for: activeAccountId)
        var results: [ChatSession] = []

        if hasSessionMeta {
            let sql = """
                SELECT s.username,
                       COALESCE(NULLIF(c.nick_name, ''), NULLIF(s.session_title, ''), s.username),
                       m.table_name,
                       m.chat_name_id,
                       COALESCE(m.last_ts, s.last_timestamp, 0),
                       COALESCE(m.last_preview, ''),
                       COALESCE(m.msg_count, 0)
                FROM SessionTable s
                LEFT JOIN contact c ON c.username = s.username
                LEFT JOIN session_meta m ON m.username = s.username
                WHERE m.table_name IS NOT NULL
                ORDER BY COALESCE(m.last_ts, s.last_timestamp, 0) DESC
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let username = columnText(stmt, 0)
                    if deleted.contains(username) { continue }
                    let title = columnText(stmt, 1)
                    let tableName = columnText(stmt, 2)
                    let chatNameId: Int64? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 3)
                    let lastTs = sqlite3_column_int64(stmt, 4)
                    let preview = columnText(stmt, 5)
                    let count = Int(sqlite3_column_int64(stmt, 6))
                    results.append(ChatSession(
                        username: username,
                        title: title,
                        tableName: tableName,
                        chatNameId: chatNameId,
                        lastTimestamp: lastTs,
                        lastPreview: preview,
                        messageCount: count,
                        avatarPath: avatars[username]
                    ))
                }
            }
            return results
        }

        let sql = """
            SELECT s.username,
                   COALESCE(NULLIF(c.nick_name, ''), NULLIF(s.session_title, ''), s.username),
                   COALESCE(s.last_timestamp, 0),
                   n.rowid
            FROM SessionTable s
            LEFT JOIN contact c ON c.username = s.username
            LEFT JOIN Name2Id n ON n.user_name = s.username
            ORDER BY COALESCE(s.last_timestamp, 0) DESC
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let username = columnText(stmt, 0)
                if deleted.contains(username) { continue }
                let title = columnText(stmt, 1)
                let lastTs = sqlite3_column_int64(stmt, 2)
                let chatNameId: Int64? = sqlite3_column_type(stmt, 3) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, 3)
                let tableName = "Msg_" + Self.md5Hex(username)
                if tableExists(tableName) {
                    results.append(ChatSession(
                        username: username,
                        title: title,
                        tableName: tableName,
                        chatNameId: chatNameId,
                        lastTimestamp: lastTs,
                        lastPreview: "点击查看聊天记录",
                        messageCount: 0
                    ))
                }
            }
        }
        return results
    }

    /// Fast O(log N) batch lookup hitting idx_media_message_id instead of full-table scanning media_index with GROUP BY.
    private func mediaPriority(path: String, kind: String, role: String) -> Int {
        let lp = path.lowercased()
        let lk = kind.lowercased()
        let lr = role.lowercased()
        let isWxgfConverted = lp.contains(".wxgf.")
        let isExplicitEmoji = lk == "emoji" || lk == "sticker" || lk == "emoticon" || lk == "expression"
            || lp.contains("/emoji/") || lp.contains("/emojis/")
            || lp.contains("/sticker/") || lp.contains("/stickers/")
            || lp.contains("/emoticon/") || lp.contains("/emoticons/")
            || lp.contains("/expression/") || lp.contains("/expressions/")
        // Prefer standard decoded main images (e.g. media/.../image/*.png) over .wxgf fallback duplicates
        if !isWxgfConverted && (lr == "main" || lk == "image" || lk == "video" || lk == "voice" || lk == "file") { return 4 }
        if !isWxgfConverted && !isExplicitEmoji { return 3 }
        if isExplicitEmoji && lp.hasSuffix(".gif") { return 3 }
        if isWxgfConverted && lp.hasSuffix(".gif") { return 2 }
        return 1
    }

    private static let mediaHashRegex = try? NSRegularExpression(
        pattern: #"\b(?:rawmd5|cdnthumbmd5|md5)\s*=\s*["']([0-9a-fA-F]{32})["']"#,
        options: [.caseInsensitive]
    )

    private static func extractMediaHashes(from content: String) -> [String] {
        guard let regex = mediaHashRegex, !content.isEmpty else { return [] }
        let range = NSRange(content.startIndex..<content.endIndex, in: content)
        var out: [String] = []
        var seen = Set<String>()
        for match in regex.matches(in: content, options: [], range: range) {
            guard match.numberOfRanges >= 2,
                  let r = Range(match.range(at: 1), in: content) else { continue }
            let h = String(content[r]).lowercased()
            if seen.insert(h).inserted {
                out.append(h)
            }
        }
        return out
    }

    private func resolveLocalEmojiFallback(hashes: [String]) -> String? {
        guard !hashes.isEmpty else { return nil }
        let fm = FileManager.default
        let root = mediaRootURL
        for h in hashes {
            for ext in ["gif", "png", "webp", "jpg"] {
                let rel = "media/_emojis/\(h).\(ext)"
                if fm.fileExists(atPath: root.appendingPathComponent(rel + ".enc").path)
                    || fm.fileExists(atPath: root.appendingPathComponent(rel).path) {
                    return rel
                }
            }
        }
        return nil
    }

    private func attachMediaMetadata(to messages: inout [ChatMessage], db: OpaquePointer) {
        guard !messages.isEmpty else { return }

        var msgHashes: [[String]] = Array(repeating: [], count: messages.count)
        var candidateIdSet = Set<String>()
        candidateIdSet.reserveCapacity(messages.count * 2)

        for i in messages.indices {
            let m = messages[i]
            if !m.serverId.isEmpty && m.serverId != "0" {
                candidateIdSet.insert(m.serverId)
            }
            if m.localId > 0 {
                candidateIdSet.insert(String(m.localId))
            }
            if m.localType == 3 || m.localType == 43 || m.localType == 47 {
                let hashes = Self.extractMediaHashes(from: m.content)
                msgHashes[i] = hashes
                for h in hashes {
                    candidateIdSet.insert(h)
                }
            }
        }

        var map: [String: (path: String, kind: String, score: Int)] = [:]
        if hasMediaIndex && !candidateIdSet.isEmpty {
            let ids = Array(candidateIdSet)
            map.reserveCapacity(ids.count)

            let chunkSize = 100
            var start = 0
            while start < ids.count {
                let end = min(start + chunkSize, ids.count)
                let slice = Array(ids[start..<end])
                let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ",")
                let sql = """
                    SELECT message_id, rel_path, kind, COALESCE(role, '')
                    FROM media_index
                    WHERE message_id IN (\(placeholders))
                      AND status = 'available'
                      AND lower(rel_path) NOT LIKE '%.wxgf'
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    for (idx, mid) in slice.enumerated() {
                        sqlite3_bind_text(stmt, Int32(idx + 1), (mid as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    }
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let mid = columnText(stmt, 0).trimmingCharacters(in: .whitespacesAndNewlines)
                        let path = columnText(stmt, 1)
                        if mid.isEmpty || path.isEmpty { continue }
                        let rawKind = columnText(stmt, 2)
                        let role = columnText(stmt, 3)
                        let score = mediaPriority(path: path, kind: rawKind, role: role)
                        let effectiveKind = (rawKind.lowercased() == "wxgf_emoji" && path.lowercased().hasSuffix(".wxgf.jpg"))
                            ? "image"
                            : rawKind
                        let keyLower = mid.lowercased()
                        for k in [mid, keyLower] {
                            if let existing = map[k] {
                                if score > existing.score {
                                    map[k] = (path: path, kind: effectiveKind, score: score)
                                }
                            } else {
                                map[k] = (path: path, kind: effectiveKind, score: score)
                            }
                        }
                    }
                }
                sqlite3_finalize(stmt)
                start = end
            }
        }

        for i in messages.indices {
            let m = messages[i]
            var hit: (path: String, kind: String, score: Int)?
            if !m.serverId.isEmpty && m.serverId != "0" {
                hit = map[m.serverId]
            }
            if hit == nil && m.localId > 0 {
                hit = map[String(m.localId)]
            }
            if hit == nil {
                for h in msgHashes[i] {
                    if let hHit = map[h] {
                        hit = hHit
                        break
                    }
                }
            }
            if let hit {
                messages[i] = ChatMessage(
                    localId: m.localId,
                    serverId: m.serverId,
                    sortSeq: m.sortSeq,
                    realSenderId: m.realSenderId,
                    createTime: m.createTime,
                    localType: m.localType,
                    content: m.content,
                    isFromMe: m.isFromMe,
                    mediaPath: hit.path,
                    mediaKind: hit.kind
                )
            } else if m.localType == 47, let emojiRel = resolveLocalEmojiFallback(hashes: msgHashes[i]) {
                messages[i] = ChatMessage(
                    localId: m.localId,
                    serverId: m.serverId,
                    sortSeq: m.sortSeq,
                    realSenderId: m.realSenderId,
                    createTime: m.createTime,
                    localType: m.localType,
                    content: m.content,
                    isFromMe: m.isFromMe,
                    mediaPath: emojiRel,
                    mediaKind: "emoji"
                )
            }
        }
    }

    func fetchMessages(
        for session: ChatSession,
        limit: Int = 60,
        beforeCreateTime: Int64? = nil,
        beforeLocalId: Int64? = nil,
        afterCreateTime: Int64? = nil,
        afterLocalId: Int64? = nil,
        searchKeyword: String? = nil,
        completion: @escaping ([ChatMessage]) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue(), self.isValidMsgTable(session.tableName) else {
                DispatchQueue.main.async { completion([]) }
                return
            }

            let tbl = session.tableName
            var clauses: [String] = []
            if beforeCreateTime != nil && beforeLocalId != nil {
                clauses.append("(m.create_time < ? OR (m.create_time = ? AND m.local_id < ?))")
            }
            if afterCreateTime != nil && afterLocalId != nil {
                clauses.append("(m.create_time > ? OR (m.create_time = ? AND m.local_id > ?))")
            }
            let searchTerms = Self.splitSearchKeywords(searchKeyword ?? "")
            if !searchTerms.isEmpty {
                let termClauses = searchTerms.map { _ in "m.message_content LIKE ?" }.joined(separator: " AND ")
                clauses.append("m.local_type IN (1, 244813135921, 25769803825, 8589934592049, 8594229559345) AND (\(termClauses))")
            }
            let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
            let ascending = (afterCreateTime != nil && afterLocalId != nil)
            let orderSQL = ascending ? "ORDER BY m.create_time ASC, m.local_id ASC" : "ORDER BY m.create_time DESC, m.local_id DESC"

            let sendJoin = session.chatNameId != nil
                ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                : ""
            let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"

            let sql = """
                SELECT m.local_id,
                       COALESCE(m.server_id, ''),
                       COALESCE(m.sort_seq, 0),
                       COALESCE(m.real_sender_id, 0),
                       COALESCE(m.create_time, 0),
                       COALESCE(m.local_type, 1),
                       COALESCE(m.message_content, ''),
                       \(sendCol),
                       NULL, NULL
                FROM "\(tbl)" m
                \(sendJoin)
                \(whereSQL)
                \(orderSQL)
                LIMIT ?
            """

            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                DispatchQueue.main.async { completion([]) }
                return
            }

            var bindIdx: Int32 = 1
            if let cid = session.chatNameId {
                sqlite3_bind_int64(stmt, bindIdx, cid)
                bindIdx += 1
            }
            if let bct = beforeCreateTime, let blid = beforeLocalId {
                sqlite3_bind_int64(stmt, bindIdx, bct); bindIdx += 1
                sqlite3_bind_int64(stmt, bindIdx, bct); bindIdx += 1
                sqlite3_bind_int64(stmt, bindIdx, blid); bindIdx += 1
            }
            if let act = afterCreateTime, let alid = afterLocalId {
                sqlite3_bind_int64(stmt, bindIdx, act); bindIdx += 1
                sqlite3_bind_int64(stmt, bindIdx, act); bindIdx += 1
                sqlite3_bind_int64(stmt, bindIdx, alid); bindIdx += 1
            }
            for term in searchTerms {
                let pattern = "%\(term)%"
                sqlite3_bind_text(stmt, bindIdx, (pattern as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                bindIdx += 1
            }
            sqlite3_bind_int(stmt, bindIdx, Int32(limit))

            var rows = self.readMessages(stmt, isGroupChat: session.username.hasSuffix("@chatroom"))
            self.attachMediaMetadata(to: &rows, db: db)
            if !ascending {
                rows.reverse()
            }
            DispatchQueue.main.async {
                completion(rows)
            }
        }
    }

    func fetchFirstMessage(
        onOrAfter timestamp: Int64,
        for session: ChatSession,
        completion: @escaping (ChatMessage?) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue(), self.isValidMsgTable(session.tableName) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let tbl = session.tableName

            let sendJoin = session.chatNameId != nil
                ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                : ""
            let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"

            func queryOne(after: Bool) -> ChatMessage? {
                let cmp = after ? "m.create_time >= ?" : "m.create_time < ?"
                let order = after ? "ORDER BY m.create_time ASC, m.local_id ASC" : "ORDER BY m.create_time DESC, m.local_id DESC"
                let sql = """
                    SELECT m.local_id,
                           COALESCE(m.server_id, ''),
                           COALESCE(m.sort_seq, 0),
                           COALESCE(m.real_sender_id, 0),
                           COALESCE(m.create_time, 0),
                           COALESCE(m.local_type, 1),
                           COALESCE(m.message_content, ''),
                           \(sendCol),
                           NULL, NULL
                    FROM "\(tbl)" m
                    \(sendJoin)
                    WHERE \(cmp)
                    \(order)
                    LIMIT 1
                """
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
                var idx: Int32 = 1
                if let cid = session.chatNameId {
                    sqlite3_bind_int64(stmt, idx, cid); idx += 1
                }
                sqlite3_bind_int64(stmt, idx, timestamp)
                var msgs = self.readMessages(stmt, isGroupChat: session.username.hasSuffix("@chatroom"))
                self.attachMediaMetadata(to: &msgs, db: db)
                return msgs.first
            }

            let found = queryOne(after: true) ?? queryOne(after: false)
            DispatchQueue.main.async {
                completion(found)
            }
        }
    }

    func fetchMessagesAround(
        _ target: ChatMessage,
        for session: ChatSession,
        radius: Int = 30,
        completion: @escaping ([ChatMessage], Bool, Bool) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue(), self.isValidMsgTable(session.tableName) else {
                DispatchQueue.main.async { completion([], false, false) }
                return
            }
            let tbl = session.tableName

            let sendJoin = session.chatNameId != nil
                ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                : ""
            let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"

            func query(before: Bool, limit: Int) -> [ChatMessage] {
                let cmp = before
                    ? "(m.create_time < ? OR (m.create_time = ? AND m.local_id <= ?))"
                    : "(m.create_time > ? OR (m.create_time = ? AND m.local_id > ?))"
                let order = before
                    ? "ORDER BY m.create_time DESC, m.local_id DESC"
                    : "ORDER BY m.create_time ASC, m.local_id ASC"
                let sql = """
                    SELECT m.local_id,
                           COALESCE(m.server_id, ''),
                           COALESCE(m.sort_seq, 0),
                           COALESCE(m.real_sender_id, 0),
                           COALESCE(m.create_time, 0),
                           COALESCE(m.local_type, 1),
                           COALESCE(m.message_content, ''),
                           \(sendCol),
                           NULL, NULL
                    FROM "\(tbl)" m
                    \(sendJoin)
                    WHERE \(cmp)
                    \(order)
                    LIMIT ?
                """
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
                var idx: Int32 = 1
                if let cid = session.chatNameId {
                    sqlite3_bind_int64(stmt, idx, cid); idx += 1
                }
                sqlite3_bind_int64(stmt, idx, target.createTime); idx += 1
                sqlite3_bind_int64(stmt, idx, target.createTime); idx += 1
                sqlite3_bind_int64(stmt, idx, target.localId); idx += 1
                sqlite3_bind_int(stmt, idx, Int32(limit))
                var rows = self.readMessages(stmt, isGroupChat: session.username.hasSuffix("@chatroom"))
                self.attachMediaMetadata(to: &rows, db: db)
                if before { rows.reverse() }
                return rows
            }

            let older = query(before: true, limit: radius + 1)
            let newer = query(before: false, limit: radius)
            let combined = older + newer
            DispatchQueue.main.async {
                completion(combined, older.count == radius + 1, newer.count == radius)
            }
        }
    }

    func fetchQuotedTarget(
        for session: ChatSession,
        serverId: String?,
        createTime: Int64?,
        fallbackText: String?,
        beforeCreateTime: Int64? = nil,
        excludeLocalId: Int64? = nil,
        refLocalType: Int? = nil,
        refTimestampHint: Int64? = nil,
        refContentHint: String? = nil,
        completion: @escaping (ChatMessage?) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue(), self.isValidMsgTable(session.tableName) else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let tbl = session.tableName
            let sendJoin = session.chatNameId != nil
                ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                : ""
            let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"

            func queryRows(whereSQL: String, orderSQL: String = "", limit: Int = 1, bind: (OpaquePointer?, inout Int32) -> Void) -> [ChatMessage] {
                let sql = """
                    SELECT m.local_id,
                           COALESCE(m.server_id, ''),
                           COALESCE(m.sort_seq, 0),
                           COALESCE(m.real_sender_id, 0),
                           COALESCE(m.create_time, 0),
                           COALESCE(m.local_type, 1),
                           COALESCE(m.message_content, ''),
                           \(sendCol),
                           NULL, NULL
                    FROM "\(tbl)" m
                    \(sendJoin)
                    WHERE \(whereSQL)
                    \(orderSQL)
                    LIMIT ?
                """
                var stmt: OpaquePointer?
                defer { sqlite3_finalize(stmt) }
                guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
                var idx: Int32 = 1
                if let cid = session.chatNameId {
                    sqlite3_bind_int64(stmt, idx, cid); idx += 1
                }
                bind(stmt, &idx)
                sqlite3_bind_int(stmt, idx, Int32(limit))
                return self.readMessages(stmt, isGroupChat: session.username.hasSuffix("@chatroom"))
            }

            let trimmedSvr = serverId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let placeholders: Set<String> = ["[图片]", "[视频]", "[语音]", "[表情]", "[链接]", "[位置]", "[转账]", "[文件]", "[小程序]", "[卡片]", "[引用消息]"]
            let trimmedText = fallbackText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let usableText = (!trimmedText.isEmpty && !placeholders.contains(trimmedText)) ? trimmedText : nil

            var found: ChatMessage?

            if !trimmedSvr.isEmpty && trimmedSvr != "0" {
                let rows = queryRows(whereSQL: "(TRIM(CAST(m.server_id AS TEXT)) = ? OR m.server_id = ?)", limit: 1) { stmt, idx in
                    sqlite3_bind_text(stmt, idx, (trimmedSvr as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    idx += 1
                    sqlite3_bind_text(stmt, idx, (trimmedSvr as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    idx += 1
                }
                found = rows.first { $0.localId != excludeLocalId }
            }

            if found == nil, let ct = createTime, ct > 0 {
                let rows = queryRows(whereSQL: "m.create_time = ?", orderSQL: "ORDER BY m.local_id ASC", limit: 10) { stmt, idx in
                    sqlite3_bind_int64(stmt, idx, ct)
                    idx += 1
                }.filter { $0.localId != excludeLocalId }
                if let needle = usableText, rows.count > 1 {
                    let snippet = String(needle.prefix(40))
                    found = rows.first(where: { $0.content.contains(snippet) }) ?? rows.first
                } else {
                    found = rows.first
                }
            }

            if found == nil, let hint = refTimestampHint, hint > 0 {
                let maxAllowed = beforeCreateTime.map { $0 + 60 } ?? Int64.max
                if hint <= maxAllowed {
                    for window in [Int64(60), Int64(300)] where found == nil {
                        var clauses: [String] = ["m.create_time BETWEEN ? AND ?"]
                        if let rType = refLocalType {
                            if rType == 43 {
                                clauses.append("m.local_type IN (43, 62)")
                            } else {
                                clauses.append("m.local_type = ?")
                            }
                        }
                        if excludeLocalId != nil {
                            clauses.append("m.local_id != ?")
                        }
                        if let bct = beforeCreateTime, bct > 0 {
                            clauses.append("m.create_time <= ?")
                        }
                        let rows = queryRows(
                            whereSQL: clauses.joined(separator: " AND "),
                            orderSQL: "ORDER BY ABS(m.create_time - ?) ASC, m.local_id DESC",
                            limit: 1
                        ) { stmt, idx in
                            sqlite3_bind_int64(stmt, idx, hint - window); idx += 1
                            sqlite3_bind_int64(stmt, idx, hint + window); idx += 1
                            if let rType = refLocalType, rType != 43 {
                                sqlite3_bind_int64(stmt, idx, Int64(rType)); idx += 1
                            }
                            if let ex = excludeLocalId {
                                sqlite3_bind_int64(stmt, idx, ex); idx += 1
                            }
                            if let bct = beforeCreateTime, bct > 0 {
                                sqlite3_bind_int64(stmt, idx, bct); idx += 1
                            }
                            sqlite3_bind_int64(stmt, idx, hint); idx += 1
                        }
                        found = rows.first
                    }
                }
            }

            if found == nil, let hintText = refContentHint?.trimmingCharacters(in: .whitespacesAndNewlines), hintText.count >= 2 {
                let pattern = "%\(String(hintText.prefix(60)))%"
                var clauses: [String] = ["m.message_content LIKE ?"]
                if let rType = refLocalType {
                    if rType == 43 {
                        clauses.append("m.local_type IN (43, 62)")
                    } else {
                        clauses.append("m.local_type = ?")
                    }
                }
                if excludeLocalId != nil {
                    clauses.append("m.local_id != ?")
                }
                if let bct = beforeCreateTime, bct > 0 {
                    clauses.append("m.create_time <= ?")
                }
                let rows = queryRows(
                    whereSQL: clauses.joined(separator: " AND "),
                    orderSQL: "ORDER BY m.create_time DESC, m.local_id DESC",
                    limit: 1
                ) { stmt, idx in
                    sqlite3_bind_text(stmt, idx, (pattern as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR); idx += 1
                    if let rType = refLocalType, rType != 43 {
                        sqlite3_bind_int64(stmt, idx, Int64(rType)); idx += 1
                    }
                    if let ex = excludeLocalId {
                        sqlite3_bind_int64(stmt, idx, ex); idx += 1
                    }
                    if let bct = beforeCreateTime, bct > 0 {
                        sqlite3_bind_int64(stmt, idx, bct); idx += 1
                    }
                }
                found = rows.first
            }

            if found == nil, let needle = usableText, needle.count >= 2 {
                let snippet = String(needle.prefix(60))
                let pattern = "%\(snippet)%"
                var clauses: [String] = ["m.message_content LIKE ?"]
                if excludeLocalId != nil {
                    clauses.append("m.local_id != ?")
                }
                if let bct = beforeCreateTime, bct > 0 {
                    clauses.append("m.create_time <= ?")
                }
                let rows = queryRows(
                    whereSQL: clauses.joined(separator: " AND "),
                    orderSQL: "ORDER BY (CASE WHEN m.local_type = 1 THEN 0 ELSE 1 END) ASC, m.create_time DESC, m.local_id DESC",
                    limit: 1
                ) { stmt, idx in
                    sqlite3_bind_text(stmt, idx, (pattern as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    idx += 1
                    if let ex = excludeLocalId {
                        sqlite3_bind_int64(stmt, idx, ex)
                        idx += 1
                    }
                    if let bct = beforeCreateTime, bct > 0 {
                        sqlite3_bind_int64(stmt, idx, bct)
                        idx += 1
                    }
                }
                found = rows.first
            }

            DispatchQueue.main.async {
                completion(found)
            }
        }
    }

    func fetchAllMedia(for session: ChatSession, completion: @escaping ([MediaItem]) -> Void) {
        fetchAllMediaWithDiagnostics(for: session) { items, _ in
            completion(items)
        }
    }

    func fetchAllMediaWithDiagnostics(
        for session: ChatSession,
        completion: @escaping ([MediaItem], String) -> Void
    ) {
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue() else {
                DispatchQueue.main.async { completion([], "数据库未打开") }
                return
            }
            guard self.hasMediaIndex else {
                let dbName = self.activeDatabaseURL?.lastPathComponent ?? "未知"
                DispatchQueue.main.async {
                    completion([], "当前读取的是 \(dbName)，缺少 media_index 索引表。请放入 foxmemory_indexed.db。")
                }
                return
            }
            guard self.isValidMsgTable(session.tableName) else {
                DispatchQueue.main.async { completion([], "无效的会话表名: \(session.tableName)") }
                return
            }

            let tbl = session.tableName
            let sql = """
                SELECT m.local_id,
                       COALESCE(m.server_id, ''),
                       COALESCE(m.create_time, 0),
                       COALESCE(m.local_type, 3),
                       mi.rel_path
                FROM "\(tbl)" m
                INNER JOIN (
                    SELECT message_id, rel_path
                    FROM media_index
                    WHERE status = 'available'
                      AND lower(rel_path) NOT LIKE '%.wxgf'
                      AND lower(rel_path) NOT LIKE '%.wxgf.jpg'
                      AND lower(rel_path) NOT LIKE '%.wxgf.gif'
                      AND lower(COALESCE(kind, '')) NOT IN ('emoji', 'wxgf_emoji', 'sticker', 'emoticon', 'expression')
                      AND lower(COALESCE(role, '')) NOT IN ('emoji', 'sticker', 'emoticon', 'expression')
                      AND lower(rel_path) NOT LIKE '%/emoji/%'
                      AND lower(rel_path) NOT LIKE '%/emojis/%'
                      AND lower(rel_path) NOT LIKE '%/sticker/%'
                      AND lower(rel_path) NOT LIKE '%/stickers/%'
                      AND lower(rel_path) NOT LIKE '%/emoticon/%'
                      AND lower(rel_path) NOT LIKE '%/emoticons/%'
                      AND lower(rel_path) NOT LIKE '%/expression/%'
                      AND lower(rel_path) NOT LIKE '%/expressions/%'
                    GROUP BY message_id
                ) mi ON CAST(mi.message_id AS TEXT) = CAST(m.server_id AS TEXT)
                WHERE m.local_type IN (3, 43)
                ORDER BY m.create_time ASC, m.local_id ASC
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                let err = String(cString: sqlite3_errmsg(db))
                DispatchQueue.main.async { completion([], "SQL 错误: \(err)") }
                return
            }

            let fm = FileManager.default
            let root = self.mediaRootURL
            var sqlCount = 0
            var missingSample: String?
            var items: [MediaItem] = []

            while sqlite3_step(stmt) == SQLITE_ROW {
                sqlCount += 1
                let localId = sqlite3_column_int64(stmt, 0)
                let serverId = self.columnText(stmt, 1)
                let createTime = sqlite3_column_int64(stmt, 2)
                let localType = Int(sqlite3_column_int64(stmt, 3))
                let relPath = self.columnText(stmt, 4)
                guard !relPath.isEmpty else { continue }
                if let fileURL = self.resolveMediaURL(relativePath: relPath) {
                    items.append(MediaItem(
                        localId: localId,
                        serverId: serverId,
                        createTime: createTime,
                        isVideo: localType == 43,
                        url: fileURL
                    ))
                } else if missingSample == nil {
                    missingSample = relPath
                }
            }

            let diag: String
            if !items.isEmpty {
                diag = "共匹配 \(items.count) 项（数据库记录 \(sqlCount) 条）"
            } else if sqlCount == 0 {
                diag = "该会话在索引中没有可用的图片或视频记录"
            } else {
                diag = "数据库匹配到 \(sqlCount) 条记录，但磁盘上未找到对应文件。示例路径: \(missingSample ?? "无")"
            }

            DispatchQueue.main.async {
                completion(items, diag)
            }
        }
    }

    static func hasActiveIMEMarkedText(_ raw: String) -> Bool {
        raw.contains("\u{2006}")
    }

    static func escapeLikePattern(_ term: String) -> String {
        term.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "%", with: "\\%")
            .replacingOccurrences(of: "_", with: "\\_")
    }

    static func splitSearchKeywords(_ raw: String) -> [String] {
        if hasActiveIMEMarkedText(raw) {
            return []
        }
        let cleaned = raw
            .replacingOccurrences(of: "\u{200B}", with: "")
            .replacingOccurrences(of: "\u{200C}", with: "")
            .replacingOccurrences(of: "\u{200D}", with: "")
            .replacingOccurrences(of: "\u{FEFF}", with: "")
        return cleaned.components(separatedBy: .whitespacesAndNewlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private static let pinyinCacheLock = NSLock()
    private static var pinyinCache: [String: (initials: String, full: String)] = [:]

    static func pinyinInfo(for text: String) -> (initials: String, full: String) {
        guard !text.isEmpty else { return ("", "") }
        pinyinCacheLock.lock()
        if let cached = pinyinCache[text] {
            pinyinCacheLock.unlock()
            return cached
        }
        pinyinCacheLock.unlock()

        let mutable = NSMutableString(string: text) as CFMutableString
        CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
        let latin = (mutable as String).lowercased()
        let parts = latin.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let initials = parts.compactMap { $0.first.map(String.init) }.joined()
        let full = parts.joined()
        let result = (initials: initials, full: full)

        pinyinCacheLock.lock()
        if pinyinCache.count > 4096 {
            pinyinCache.removeAll(keepingCapacity: true)
        }
        pinyinCache[text] = result
        pinyinCacheLock.unlock()
        return result
    }

    static func matchesContactQuery(session: ChatSession, terms: [String]) -> Bool {
        guard !terms.isEmpty else { return true }
        let py = pinyinInfo(for: session.title)
        let haystack = "\(session.title)\n\(session.username)\n\(py.initials)\n\(py.full)".lowercased()
        return terms.allSatisfy { haystack.contains($0) }
    }

    func searchSessionsWithCounts(
        keyword: String,
        sessions: [ChatSession],
        completion: @escaping ([SessionSearchResult]) -> Void
    ) {
        let terms = Self.splitSearchKeywords(keyword)
        guard !terms.isEmpty else {
            completion([])
            return
        }
        let lowerTerms = terms.map { $0.lowercased() }
        let termClauses = terms.map { _ in "m.message_content LIKE ? ESCAPE '\\'" }.joined(separator: " AND ")
        let rawTermClauses = terms.map { _ in "message_content LIKE ? ESCAPE '\\'" }.joined(separator: " AND ")
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue() else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let patterns = terms.map { "%\(Self.escapeLikePattern($0))%" }
            var results: [SessionSearchResult] = []
            results.reserveCapacity(32)

            for session in sessions {
                let matchedName = Self.matchesContactQuery(session: session, terms: lowerTerms)

                var count = 0
                var latest: ChatMessage?

                if self.isValidMsgTable(session.tableName) {
                    let countSQL = "SELECT COUNT(*) FROM \"\(session.tableName)\" WHERE local_type IN (1, 244813135921, 25769803825, 8589934592049, 8594229559345) AND (\(rawTermClauses))"
                    var cStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, countSQL, -1, &cStmt, nil) == SQLITE_OK {
                        for (i, pat) in patterns.enumerated() {
                            sqlite3_bind_text(cStmt, Int32(i + 1), (pat as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                        }
                        if sqlite3_step(cStmt) == SQLITE_ROW {
                            count = Int(sqlite3_column_int64(cStmt, 0))
                        }
                    }
                    sqlite3_finalize(cStmt)

                    if count > 0 {
                        let sendJoin = session.chatNameId != nil
                            ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                            : ""
                        let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"
                        let latestSQL = """
                            SELECT m.local_id,
                                   COALESCE(m.server_id, ''),
                                   COALESCE(m.sort_seq, 0),
                                   COALESCE(m.real_sender_id, 0),
                                   COALESCE(m.create_time, 0),
                                   COALESCE(m.local_type, 1),
                                   COALESCE(m.message_content, ''),
                                   \(sendCol),
                                   NULL, NULL
                            FROM "\(session.tableName)" m
                            \(sendJoin)
                            WHERE m.local_type IN (1, 244813135921, 25769803825, 8589934592049, 8594229559345) AND (\(termClauses))
                            ORDER BY m.create_time DESC, m.local_id DESC
                            LIMIT 1
                        """
                        var lStmt: OpaquePointer?
                        if sqlite3_prepare_v2(db, latestSQL, -1, &lStmt, nil) == SQLITE_OK {
                            var idx: Int32 = 1
                            if let cid = session.chatNameId {
                                sqlite3_bind_int64(lStmt, idx, cid); idx += 1
                            }
                            for pat in patterns {
                                sqlite3_bind_text(lStmt, idx, (pat as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                                idx += 1
                            }
                            latest = self.readMessages(lStmt, isGroupChat: session.username.hasSuffix("@chatroom")).first
                        }
                        sqlite3_finalize(lStmt)
                    }
                }

                if matchedName || count > 0 {
                    results.append(SessionSearchResult(
                        session: session,
                        matchCount: count,
                        latestMatch: latest,
                        matchedName: matchedName
                    ))
                }
            }

            results.sort { a, b in
                if a.matchedName != b.matchedName {
                    return a.matchedName
                }
                if (a.matchCount > 0) != (b.matchCount > 0) {
                    return a.matchCount > 0
                }
                if a.matchCount != b.matchCount {
                    return a.matchCount > b.matchCount
                }
                let tsA = a.latestMatch?.createTime ?? a.session.lastTimestamp
                let tsB = b.latestMatch?.createTime ?? b.session.lastTimestamp
                return tsA > tsB
            }

            DispatchQueue.main.async {
                completion(results)
            }
        }
    }

    func searchMessagesAcrossSessions(
        keyword: String,
        sessions: [ChatSession],
        limit: Int = 80,
        completion: @escaping ([GlobalSearchHit]) -> Void
    ) {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            completion([])
            return
        }
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue() else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let pattern = "%\(trimmed)%"
            var hits: [GlobalSearchHit] = []
            for session in sessions {
                guard self.isValidMsgTable(session.tableName) else { continue }
                let sendJoin = session.chatNameId != nil
                    ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                    : ""
                let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"
                let remaining = max(1, min(15, limit - hits.count))
                let sql = """
                    SELECT m.local_id,
                           COALESCE(m.server_id, ''),
                           COALESCE(m.sort_seq, 0),
                           COALESCE(m.real_sender_id, 0),
                           COALESCE(m.create_time, 0),
                           COALESCE(m.local_type, 1),
                           COALESCE(m.message_content, ''),
                           \(sendCol),
                           NULL, NULL
                    FROM "\(session.tableName)" m
                    \(sendJoin)
                    WHERE m.local_type IN (1, 244813135921, 25769803825, 8589934592049, 8594229559345) AND m.message_content LIKE ?
                    ORDER BY m.create_time DESC, m.local_id DESC
                    LIMIT ?
                """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    var idx: Int32 = 1
                    if let cid = session.chatNameId {
                        sqlite3_bind_int64(stmt, idx, cid); idx += 1
                    }
                    sqlite3_bind_text(stmt, idx, (pattern as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR); idx += 1
                    sqlite3_bind_int(stmt, idx, Int32(remaining))
                    let msgs = self.readMessages(stmt, isGroupChat: session.username.hasSuffix("@chatroom"))
                    for m in msgs {
                        hits.append(GlobalSearchHit(session: session, message: m))
                    }
                }
                sqlite3_finalize(stmt)
                if hits.count >= limit { break }
            }
            hits.sort { $0.message.createTime > $1.message.createTime }
            DispatchQueue.main.async {
                completion(hits)
            }
        }
    }

    func fetchContactProfile(for session: ChatSession, completion: @escaping (ContactProfile) -> Void) {
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue() else {
                DispatchQueue.main.async {
                    completion(ContactProfile(
                        username: session.username,
                        nickName: session.title,
                        sessionTitle: session.title,
                        tableName: session.tableName,
                        totalMessages: session.messageCount,
                        textCount: 0,
                        imageCount: 0,
                        videoCount: 0,
                        voiceCount: 0,
                        firstTimestamp: nil,
                        lastTimestamp: session.lastTimestamp > 0 ? session.lastTimestamp : nil
                    ))
                }
                return
            }

            var nickName = ""
            var sessionTitle = ""
            var stmt: OpaquePointer?

            let infoSQL = """
                SELECT COALESCE(c.nick_name, ''), COALESCE(s.session_title, '')
                FROM SessionTable s
                LEFT JOIN contact c ON c.username = s.username
                WHERE s.username = ?
                LIMIT 1
            """
            if sqlite3_prepare_v2(db, infoSQL, -1, &stmt, nil) == SQLITE_OK {
                sqlite3_bind_text(stmt, 1, (session.username as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                if sqlite3_step(stmt) == SQLITE_ROW {
                    nickName = self.columnText(stmt, 0)
                    sessionTitle = self.columnText(stmt, 1)
                }
            }
            sqlite3_finalize(stmt)
            stmt = nil

            var total = 0
            var textCount = 0
            var imageCount = 0
            var videoCount = 0
            var voiceCount = 0
            var firstTs: Int64?
            var lastTs: Int64?

            if self.isValidMsgTable(session.tableName) {
                let tbl = session.tableName
                let statsSQL = """
                    SELECT
                        COUNT(*),
                        SUM(CASE WHEN local_type = 1 THEN 1 ELSE 0 END),
                        SUM(CASE WHEN local_type = 3 THEN 1 ELSE 0 END),
                        SUM(CASE WHEN local_type = 43 THEN 1 ELSE 0 END),
                        SUM(CASE WHEN local_type = 34 THEN 1 ELSE 0 END),
                        MIN(CASE WHEN create_time > 0 THEN create_time END),
                        MAX(create_time)
                    FROM "\(tbl)"
                """
                if sqlite3_prepare_v2(db, statsSQL, -1, &stmt, nil) == SQLITE_OK {
                    if sqlite3_step(stmt) == SQLITE_ROW {
                        total = Int(sqlite3_column_int64(stmt, 0))
                        textCount = Int(sqlite3_column_int64(stmt, 1))
                        imageCount = Int(sqlite3_column_int64(stmt, 2))
                        videoCount = Int(sqlite3_column_int64(stmt, 3))
                        voiceCount = Int(sqlite3_column_int64(stmt, 4))
                        if sqlite3_column_type(stmt, 5) != SQLITE_NULL {
                            firstTs = sqlite3_column_int64(stmt, 5)
                        }
                        if sqlite3_column_type(stmt, 6) != SQLITE_NULL {
                            lastTs = sqlite3_column_int64(stmt, 6)
                        }
                    }
                }
                sqlite3_finalize(stmt)
            }

            let profile = ContactProfile(
                username: session.username,
                nickName: nickName.isEmpty ? session.title : nickName,
                sessionTitle: sessionTitle,
                tableName: session.tableName,
                totalMessages: total,
                textCount: textCount,
                imageCount: imageCount,
                videoCount: videoCount,
                voiceCount: voiceCount,
                firstTimestamp: firstTs,
                lastTimestamp: lastTs
            )
            DispatchQueue.main.async {
                completion(profile)
            }
        }
    }


    func fetchGroupSenderNames(for session: ChatSession, completion: @escaping ([Int64: String]) -> Void) {
        guard session.username.hasSuffix("@chatroom"), isValidMsgTable(session.tableName) else {
            DispatchQueue.main.async { completion([:]) }
            return
        }
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue() else {
                DispatchQueue.main.async { completion([:]) }
                return
            }
            let tbl = session.tableName
            let sql = """
                SELECT DISTINCT m.real_sender_id,
                       COALESCE(NULLIF(c.nick_name, ''), NULLIF(s.session_title, ''), NULLIF(n.user_name, ''), '')
                FROM "\(tbl)" m
                LEFT JOIN Name2Id n ON n.rowid = m.real_sender_id
                LEFT JOIN contact c ON c.username = n.user_name
                LEFT JOIN SessionTable s ON s.username = n.user_name
                WHERE m.real_sender_id IS NOT NULL
            """
            var map: [Int64: String] = [:]
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                while sqlite3_step(stmt) == SQLITE_ROW {
                    let sid = sqlite3_column_int64(stmt, 0)
                    let name = self.columnText(stmt, 1).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !name.isEmpty {
                        map[sid] = name
                    }
                }
            }
            sqlite3_finalize(stmt)
            DispatchQueue.main.async {
                completion(map)
            }
        }
    }

    func fetchGroupMembers(for session: ChatSession, completion: @escaping ([GroupMember]) -> Void) {
        guard session.username.hasSuffix("@chatroom"), isValidMsgTable(session.tableName) else {
            DispatchQueue.main.async { completion([]) }
            return
        }
        queue.async { [weak self] in
            guard let self, let db = self.ensureOpenOnQueue() else {
                DispatchQueue.main.async { completion([]) }
                return
            }
            let tbl = session.tableName
            let avatarExpr = self.hasContactAvatars ? "COALESCE(ca.avatar_path, '')" : "''"
            let avatarJoin = self.hasContactAvatars ? "LEFT JOIN contact_avatars ca ON ca.username = n.user_name" : ""
            let sql = """
                SELECT m.real_sender_id,
                       COUNT(*),
                       COALESCE(n.user_name, ''),
                       COALESCE(NULLIF(c.nick_name, ''), ''),
                       COALESCE(NULLIF(s.session_title, ''), ''),
                       \(avatarExpr)
                FROM "\(tbl)" m
                LEFT JOIN Name2Id n ON n.rowid = m.real_sender_id
                LEFT JOIN contact c ON c.username = n.user_name
                LEFT JOIN SessionTable s ON s.username = n.user_name
                \(avatarJoin)
                WHERE m.real_sender_id IS NOT NULL
                GROUP BY m.real_sender_id
                ORDER BY COUNT(*) DESC
            """
            var stmt: OpaquePointer?
            defer { sqlite3_finalize(stmt) }
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
                DispatchQueue.main.async { completion([]) }
                return
            }

            var byUsername: [String: GroupMember] = [:]
            while sqlite3_step(stmt) == SQLITE_ROW {
                let sid = sqlite3_column_int64(stmt, 0)
                let count = Int(sqlite3_column_int64(stmt, 1))
                let rawUsername = self.columnText(stmt, 2).trimmingCharacters(in: .whitespacesAndNewlines)
                let nick = self.columnText(stmt, 3).trimmingCharacters(in: .whitespacesAndNewlines)
                let sessTitle = self.columnText(stmt, 4).trimmingCharacters(in: .whitespacesAndNewlines)
                let rawAvatar = self.columnText(stmt, 5).trimmingCharacters(in: .whitespacesAndNewlines)

                let username = rawUsername.isEmpty ? "sender_\(sid)" : rawUsername
                let isMe = username.hasPrefix("iphone:") || username.hasPrefix("mac:") || (self.mySenderId != nil && sid == self.mySenderId!)
                let displayName: String
                if !nick.isEmpty {
                    displayName = nick
                } else if !sessTitle.isEmpty {
                    displayName = sessTitle
                } else if isMe {
                    displayName = "我"
                } else {
                    displayName = username
                }
                let avatarPath = rawAvatar.isEmpty ? nil : rawAvatar

                if let existing = byUsername[username] {
                    byUsername[username] = GroupMember(
                        username: username,
                        displayName: existing.displayName.isEmpty ? displayName : existing.displayName,
                        avatarPath: existing.avatarPath ?? avatarPath,
                        messageCount: existing.messageCount + count,
                        isMe: existing.isMe || isMe
                    )
                } else {
                    byUsername[username] = GroupMember(
                        username: username,
                        displayName: displayName,
                        avatarPath: avatarPath,
                        messageCount: count,
                        isMe: isMe
                    )
                }
            }

            let members = byUsername.values.sorted { a, b in
                if a.messageCount != b.messageCount {
                    return a.messageCount > b.messageCount
                }
                return a.displayName < b.displayName
            }
            DispatchQueue.main.async {
                completion(members)
            }
        }
    }

    private static let groupSenderPrefixRegex = try? NSRegularExpression(
        pattern: "^(?!(?:https?|ftp):)[A-Za-z0-9_@.-]{3,64}:\\r?\\n",
        options: [.caseInsensitive]
    )

    static func stripGroupSenderPrefix(_ text: String) -> String {
        guard let regex = groupSenderPrefixRegex, !text.isEmpty else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              let swiftRange = Range(match.range, in: text) else {
            return text
        }
        return String(text[swiftRange.upperBound...])
    }

    private func readMessages(_ stmt: OpaquePointer?, isGroupChat: Bool = false) -> [ChatMessage] {
        var rows: [ChatMessage] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let localId = sqlite3_column_int64(stmt, 0)
            let serverId = columnText(stmt, 1)
            let sortSeq = sqlite3_column_int64(stmt, 2)
            let realSenderId = sqlite3_column_int64(stmt, 3)
            let createTime = sqlite3_column_int64(stmt, 4)
            let localType = Int(sqlite3_column_int64(stmt, 5))
            let rawContent = columnText(stmt, 6)
            var isFromMe = sqlite3_column_int(stmt, 7) == 1
            if !isFromMe, let myId = mySenderId, realSenderId == myId {
                isFromMe = true
            }
            let content = (isGroupChat && !isFromMe) ? Self.stripGroupSenderPrefix(rawContent) : rawContent
            let mediaPath = sqlite3_column_type(stmt, 8) == SQLITE_NULL ? nil : columnText(stmt, 8)
            let mediaKind = sqlite3_column_type(stmt, 9) == SQLITE_NULL ? nil : columnText(stmt, 9)

            rows.append(ChatMessage(
                localId: localId,
                serverId: serverId,
                sortSeq: sortSeq,
                realSenderId: realSenderId,
                createTime: createTime,
                localType: localType,
                content: content,
                isFromMe: isFromMe,
                mediaPath: mediaPath,
                mediaKind: mediaKind
            ))
        }
        return rows
    }

    func resolveMediaURL(relativePath: String?) -> URL? {
        guard let relativePath, !relativePath.isEmpty else { return nil }
        let fm = FileManager.default
        let encURL = mediaRootURL.appendingPathComponent(relativePath + ".enc")
        if fm.fileExists(atPath: encURL.path) {
            return encURL
        }
        let plainURL = mediaRootURL.appendingPathComponent(relativePath)
        if fm.fileExists(atPath: plainURL.path) {
            return plainURL
        }
        return nil
    }

    static func resolveMediaURLStatic(relativePath: String?, accountId: String) -> URL? {
        guard let relativePath, !relativePath.isEmpty else { return nil }
        let root = accountId == "default"
            ? documentsURL
            : accountsRootURL.appendingPathComponent(accountId, isDirectory: true)
        let fm = FileManager.default
        let encURL = root.appendingPathComponent(relativePath + ".enc")
        if fm.fileExists(atPath: encURL.path) {
            return encURL
        }
        let plainURL = root.appendingPathComponent(relativePath)
        if fm.fileExists(atPath: plainURL.path) {
            return plainURL
        }
        return nil
    }

    private func columnText(_ stmt: OpaquePointer?, _ index: Int32) -> String {
        guard let cStr = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cStr)
    }
}


struct FilteredSharePackage {
    let dbName: String
    let stagedDBURL: URL
    let tempDirURL: URL
    let allowedMediaPaths: Set<String>
    let extraFiles: [String: URL]
    let sessionCount: Int
    let isEncrypted: Bool

    func cleanup() {
        try? FileManager.default.removeItem(at: tempDirURL)
    }
}

extension DatabaseManager {
    /// Builds a temporary filtered SQLite DB (decrypting and re-encrypting if the archive is FMX1-encrypted)
    /// containing only selected sessions and returns allowed media rel paths.
    func prepareFilteredSharePackage(
        usernames: Set<String>,
        completion: @escaping (Result<FilteredSharePackage, Error>) -> Void
    ) {
        let selected = usernames.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard !selected.isEmpty else {
            completion(.failure(NSError(domain: "FoxSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "请至少选择一个联系人"])))
            return
        }
        let dir = directoryURL(for: activeAccountId)
        let fm = FileManager.default
        let candidates: [(name: String, encrypted: Bool)] = [
            ("foxmemory_indexed.db.enc", true),
            ("foxmemory_indexed.db", false),
            ("foxmemory.db.enc", true),
            ("foxmemory.db", false)
        ]
        guard let found = candidates.first(where: { fm.fileExists(atPath: dir.appendingPathComponent($0.name).path) }) else {
            completion(.failure(NSError(domain: "FoxSync", code: 2, userInfo: [NSLocalizedDescriptionKey: "未找到可共享的数据库文件"])))
            return
        }

        let sourceURL = dir.appendingPathComponent(found.name)
        let dbName = found.name
        let isEncrypted = found.encrypted
        if isEncrypted && !VaultManager.shared.isUnlocked {
            completion(.failure(NSError(domain: "FoxSync", code: 4, userInfo: [NSLocalizedDescriptionKey: "请先解锁加密密钥库后再选择部分联系人共享"])))
            return
        }

        let keepTables = Set(selected.map { "msg_" + Self.md5Hex($0).lowercased() })

        DispatchQueue.global(qos: .userInitiated).async {
            let tempDir = fm.temporaryDirectory.appendingPathComponent("foxmemory_share_\(UUID().uuidString)", isDirectory: true)
            let workingPlainDB = tempDir.appendingPathComponent("working_plain.db")
            let finalStagedDB = tempDir.appendingPathComponent(dbName)
            do {
                try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                if isEncrypted {
                    let decryptedTemp = try VaultManager.shared.decryptFileToTempURL(sourceURL, preferredExtension: "db")
                    try fm.copyItem(at: decryptedTemp, to: workingPlainDB)
                } else {
                    try fm.copyItem(at: sourceURL, to: workingPlainDB)
                }
            } catch {
                try? fm.removeItem(at: tempDir)
                DispatchQueue.main.async { completion(.failure(error)) }
                return
            }

            var wdb: OpaquePointer?
            guard sqlite3_open_v2(workingPlainDB.path, &wdb, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let handle = wdb else {
                try? fm.removeItem(at: tempDir)
                DispatchQueue.main.async {
                    completion(.failure(NSError(domain: "FoxSync", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法打开临时共享数据库"])))
                }
                return
            }

            func exec(_ sql: String) {
                sqlite3_exec(handle, sql, nil, nil, nil)
            }
            func hasTable(_ name: String) -> Bool {
                var st: OpaquePointer?
                defer { sqlite3_finalize(st) }
                guard sqlite3_prepare_v2(handle, "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1", -1, &st, nil) == SQLITE_OK else { return false }
                sqlite3_bind_text(st, 1, (name as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                return sqlite3_step(st) == SQLITE_ROW
            }
            func normRel(_ raw: String) -> String {
                var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\\", with: "/")
                while s.hasPrefix("/") { s.removeFirst() }
                return s
            }
            func insertAllowed(_ raw: String, into set: inout Set<String>) {
                let n = normRel(raw)
                guard !n.isEmpty else { return }
                set.insert(n)
                if isEncrypted && !n.lowercased().hasSuffix(".enc") {
                    set.insert(n + ".enc")
                }
            }

            var allTables: [String] = []
            var stTables: OpaquePointer?
            if sqlite3_prepare_v2(handle, "SELECT name FROM sqlite_master WHERE type='table'", -1, &stTables, nil) == SQLITE_OK {
                while sqlite3_step(stTables) == SQLITE_ROW {
                    if let c = sqlite3_column_text(stTables, 0) {
                        allTables.append(String(cString: c))
                    }
                }
            }
            sqlite3_finalize(stTables)

            let msgRegex = try? NSRegularExpression(pattern: "^Msg_[0-9a-fA-F]{32}$")
            var keptMsgTables: [String] = []
            for t in allTables {
                let range = NSRange(location: 0, length: (t as NSString).length)
                if msgRegex?.firstMatch(in: t, range: range) != nil {
                    if keepTables.contains(t.lowercased()) {
                        keptMsgTables.append(t)
                    } else {
                        exec("DROP TABLE IF EXISTS \"\(t)\"")
                    }
                }
            }

            let placeholders = Array(repeating: "?", count: selected.count).joined(separator: ",")
            for tbl in ["SessionTable", "session_meta"] where hasTable(tbl) {
                var stDel: OpaquePointer?
                let sql = "DELETE FROM \(tbl) WHERE username NOT IN (\(placeholders))"
                if sqlite3_prepare_v2(handle, sql, -1, &stDel, nil) == SQLITE_OK {
                    for (idx, u) in selected.enumerated() {
                        sqlite3_bind_text(stDel, Int32(idx + 1), (u as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                    }
                    sqlite3_step(stDel)
                }
                sqlite3_finalize(stDel)
            }

            var allowedMedia = Set<String>()
            if hasTable("media_index") {
                exec("CREATE TEMP TABLE _keep_mids (mid TEXT PRIMARY KEY)")
                for t in keptMsgTables {
                    exec("INSERT OR IGNORE INTO _keep_mids(mid) SELECT CAST(server_id AS TEXT) FROM \"\(t)\" WHERE server_id IS NOT NULL")
                }
                exec("DELETE FROM media_index WHERE CAST(message_id AS TEXT) NOT IN (SELECT mid FROM _keep_mids)")
                exec("DROP TABLE IF EXISTS _keep_mids")
                var stMedia: OpaquePointer?
                if sqlite3_prepare_v2(handle, "SELECT rel_path FROM media_index WHERE rel_path IS NOT NULL AND rel_path != ''", -1, &stMedia, nil) == SQLITE_OK {
                    while sqlite3_step(stMedia) == SQLITE_ROW {
                        if let c = sqlite3_column_text(stMedia, 0) {
                            insertAllowed(String(cString: c), into: &allowedMedia)
                        }
                    }
                }
                sqlite3_finalize(stMedia)
            }

            if hasTable("contact_avatars") {
                var stAv: OpaquePointer?
                if sqlite3_prepare_v2(handle, "SELECT avatar_path FROM contact_avatars WHERE avatar_path IS NOT NULL AND avatar_path != ''", -1, &stAv, nil) == SQLITE_OK {
                    while sqlite3_step(stAv) == SQLITE_ROW {
                        if let c = sqlite3_column_text(stAv, 0) {
                            insertAllowed(String(cString: c), into: &allowedMedia)
                        }
                    }
                }
                sqlite3_finalize(stAv)
            }

            exec("VACUUM")
            sqlite3_close(handle)

            var extraFiles: [String: URL] = [:]
            if isEncrypted {
                do {
                    try VaultManager.shared.encryptFile(sourceURL: workingPlainDB, destinationURL: finalStagedDB)
                    try? fm.removeItem(at: workingPlainDB)
                } catch {
                    try? fm.removeItem(at: tempDir)
                    DispatchQueue.main.async { completion(.failure(error)) }
                    return
                }
                let localVault = dir.appendingPathComponent("foxmemory_vault.json")
                if fm.fileExists(atPath: localVault.path) {
                    extraFiles["foxmemory_vault.json"] = localVault
                } else if fm.fileExists(atPath: VaultManager.vaultMetadataURL.path) {
                    extraFiles["foxmemory_vault.json"] = VaultManager.vaultMetadataURL
                }
            } else {
                do {
                    try fm.moveItem(at: workingPlainDB, to: finalStagedDB)
                } catch {
                    try? fm.removeItem(at: tempDir)
                    DispatchQueue.main.async { completion(.failure(error)) }
                    return
                }
            }

            let pkg = FilteredSharePackage(
                dbName: dbName,
                stagedDBURL: finalStagedDB,
                tempDirURL: tempDir,
                allowedMediaPaths: allowedMedia,
                extraFiles: extraFiles,
                sessionCount: selected.count,
                isEncrypted: isEncrypted
            )
            DispatchQueue.main.async {
                completion(.success(pkg))
            }
        }
    }

    func fetchActiveDates() async -> [String] {
        let snapshot = sessions
        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: [])
                    return
                }
                var dateSet = Set<String>()
                for session in snapshot where self.isValidMsgTable(session.tableName) {
                    let sql = "SELECT DISTINCT strftime('%Y-%m-%d', create_time, 'unixepoch', 'localtime') AS d FROM \"\(session.tableName)\" WHERE create_time > 946684800 ORDER BY d ASC"
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                        while sqlite3_step(stmt) == SQLITE_ROW {
                            let d = self.columnText(stmt, 0)
                            if !d.isEmpty {
                                dateSet.insert(d)
                            }
                        }
                    }
                    sqlite3_finalize(stmt)
                }
                continuation.resume(returning: dateSet.sorted())
            }
        }
    }

    func fetchDayArchive(dateKey: String, dayStartSec: Int64, dayEndSec: Int64) async -> TimeTravelDaySummary {
        let snapshot = sessions
        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: TimeTravelDaySummary(
                        dateKey: dateKey,
                        totalMessages: 0,
                        sentByMe: 0,
                        received: 0,
                        activeSessionCount: 0,
                        peakHour: nil,
                        imageCount: 0,
                        videoCount: 0,
                        voiceCount: 0,
                        voiceTotalDurationSec: 0,
                        voiceSampleLines: [],
                        emojiCount: 0,
                        linkQuoteCount: 0,
                        fileCount: 0,
                        redPacketTransferCount: 0,
                        locationCount: 0,
                        callCount: 0,
                        miniProgramCount: 0,
                        mergedForwardCount: 0,
                        channelsVideoCount: 0,
                        contactCardCount: 0,
                        patPatRecallCount: 0,
                        specialMessageHighlights: [],
                        topContacts: [],
                        sampleLines: [],
                        mediaThumbPaths: []
                    ))
                    return
                }

                var totalMessages = 0
                var sentByMe = 0
                var received = 0
                var activeSessionCount = 0
                var imageCount = 0
                var videoCount = 0
                var voiceCount = 0
                var voiceTotalDurationSec = 0
                var voiceSampleLines: [String] = []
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
                var specialMessageHighlights: [String] = []
                func extractXMLTag(_ xml: String, tag: String) -> String? {
                    let open = "<\(tag)>"
                    let close = "</\(tag)>"
                    guard let sRange = xml.range(of: open),
                          let eRange = xml.range(of: close, range: sRange.upperBound..<xml.endIndex) else {
                        return nil
                    }
                    var val = String(xml[sRange.upperBound..<eRange.lowerBound])
                    if let cdataStart = val.range(of: "<![CDATA["),
                       let cdataEnd = val.range(of: "]]>", range: cdataStart.upperBound..<val.endIndex) {
                        val = String(val[cdataStart.upperBound..<cdataEnd.lowerBound])
                    }
                    let cleaned = val.trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "\n", with: " ")
                    return cleaned.isEmpty ? nil : cleaned
                }

                func extractXMLAttr(_ xml: String, attr: String) -> String? {
                    let key = "\(attr)=\""
                    guard let sRange = xml.range(of: key),
                          let eRange = xml.range(of: "\"", range: sRange.upperBound..<xml.endIndex) else {
                        return nil
                    }
                    let cleaned = String(xml[sRange.upperBound..<eRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    return cleaned.isEmpty ? nil : cleaned
                }

                var hourCounts = Array(repeating: 0, count: 24)
                var contactStats: [TimeTravelContactStat] = []
                var sampleLines: [String] = []
                var mediaCandidateServerIds: [String] = []
                let cal = Calendar.current

                for session in snapshot where self.isValidMsgTable(session.tableName) {
                    var sTotal = 0
                    var sMedia = 0
                    let sendJoin = session.chatNameId != nil
                        ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                        : ""
                    let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"
                    let sql = """
                        SELECT m.create_time, m.local_type, COALESCE(m.real_sender_id, 0), COALESCE(m.message_content, ''), \(sendCol), COALESCE(m.server_id, '')
                        FROM "\(session.tableName)" m
                        \(sendJoin)
                        WHERE m.create_time >= ? AND m.create_time < ?
                        ORDER BY m.create_time ASC
                    """
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                        var bindIdx: Int32 = 1
                        if let cid = session.chatNameId {
                            sqlite3_bind_int64(stmt, bindIdx, cid)
                            bindIdx += 1
                        }
                        sqlite3_bind_int64(stmt, bindIdx, dayStartSec)
                        bindIdx += 1
                        sqlite3_bind_int64(stmt, bindIdx, dayEndSec)

                        while sqlite3_step(stmt) == SQLITE_ROW {
                            let ts = sqlite3_column_int64(stmt, 0)
                            let ltype = sqlite3_column_int64(stmt, 1)
                            let senderId = sqlite3_column_int64(stmt, 2)
                            let rawContent = self.columnText(stmt, 3)
                            var isFromMe = sqlite3_column_int(stmt, 4) == 1
                            if !isFromMe, let myId = self.mySenderId, senderId == myId {
                                isFromMe = true
                            }
                            let serverId = self.columnText(stmt, 5)

                            totalMessages += 1
                            sTotal += 1
                            if isFromMe { sentByMe += 1 } else { received += 1 }

                            let h = cal.component(.hour, from: Date(timeIntervalSince1970: TimeInterval(ts)))
                            if h >= 0 && h < 24 { hourCounts[h] += 1 }

                            switch ltype {
                            case 3:
                                imageCount += 1
                                sMedia += 1
                                if !serverId.isEmpty && mediaCandidateServerIds.count < 24 {
                                    mediaCandidateServerIds.append(serverId)
                                }
                            case 43, 62:
                                videoCount += 1
                                sMedia += 1
                            case 34:
                                voiceCount += 1
                                sMedia += 1
                                var durSec = 0
                                if let msStr = extractXMLAttr(rawContent, attr: "voicelength"),
                                   let ms = Int(msStr), ms > 0 {
                                    durSec = max(1, (ms + 500) / 1000)
                                    voiceTotalDurationSec += durSec
                                }
                                if let trans = extractXMLTag(rawContent, tag: "voicetrans"),
                                   voiceSampleLines.count < 16 {
                                    let durLabel = durSec > 0 ? "(\(durSec)s) " : ""
                                    let senderLabel = isFromMe ? "我" : session.title
                                    voiceSampleLines.append("\(senderLabel)：\(durLabel)\(String(trans.prefix(120)))")
                                }
                            case 47:
                                emojiCount += 1
                                sMedia += 1
                            case 48:
                                locationCount += 1
                                let label = extractXMLAttr(rawContent, attr: "label") ?? extractXMLAttr(rawContent, attr: "poiname")
                                if let label, specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("位置：\(session.title) · \(String(label.prefix(60)))")
                                }
                            case 42:
                                contactCardCount += 1
                                let nick = extractXMLAttr(rawContent, attr: "nickname")
                                if let nick, specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("名片：\(session.title) 分享了「\(String(nick.prefix(40)))」")
                                }
                            case 50:
                                callCount += 1
                                if specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("音视频通话：\(session.title)")
                                }
                            case 49, 21474836529:
                                let subType = extractXMLTag(rawContent, tag: "type").flatMap(Int.init) ?? 0
                                let title = extractXMLTag(rawContent, tag: "title")
                                switch subType {
                                case 6:
                                    fileCount += 1
                                    sMedia += 1
                                    if let title, specialMessageHighlights.count < 20 {
                                        specialMessageHighlights.append("文件：\(String(title.prefix(60)))")
                                    }
                                case 19:
                                    mergedForwardCount += 1
                                    if let title, specialMessageHighlights.count < 20 {
                                        specialMessageHighlights.append("合并转发：\(String(title.prefix(60)))")
                                    }
                                case 33, 36:
                                    miniProgramCount += 1
                                    if let title, specialMessageHighlights.count < 20 {
                                        specialMessageHighlights.append("小程序：\(String(title.prefix(60)))")
                                    }
                                case 51:
                                    channelsVideoCount += 1
                                    if let title, specialMessageHighlights.count < 20 {
                                        specialMessageHighlights.append("视频号：\(String(title.prefix(60)))")
                                    }
                                case 2000, 2001:
                                    redPacketTransferCount += 1
                                    if let title, specialMessageHighlights.count < 20 {
                                        specialMessageHighlights.append("红包/转账：\(String(title.prefix(50)))")
                                    }
                                default:
                                    linkQuoteCount += 1
                                    if let title, specialMessageHighlights.count < 20 {
                                        specialMessageHighlights.append("链接/引用：\(String(title.prefix(60)))")
                                    }
                                }
                            case 244813135921:
                                linkQuoteCount += 1
                                if let title = extractXMLTag(rawContent, tag: "title"), specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("引用：\(String(title.prefix(60)))")
                                }
                            case 25769803825:
                                fileCount += 1
                                sMedia += 1
                                if let title = extractXMLTag(rawContent, tag: "title"), specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("文件：\(String(title.prefix(60)))")
                                }
                            case 141733920817:
                                miniProgramCount += 1
                                if let title = extractXMLTag(rawContent, tag: "title"), specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("小程序：\(String(title.prefix(60)))")
                                }
                            case 103079215153:
                                mergedForwardCount += 1
                                if let title = extractXMLTag(rawContent, tag: "title"), specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("合并转发：\(String(title.prefix(60)))")
                                }
                            case 140737488355328:
                                channelsVideoCount += 1
                                if let title = extractXMLTag(rawContent, tag: "title"), specialMessageHighlights.count < 20 {
                                    specialMessageHighlights.append("视频号：\(String(title.prefix(60)))")
                                }
                            case 8589934592049, 8594229559345:
                                redPacketTransferCount += 1
                            case 10000, 10002, 266287972401:
                                patPatRecallCount += 1
                                if specialMessageHighlights.count < 20,
                                   let title = extractXMLTag(rawContent, tag: "title") ?? extractXMLTag(rawContent, tag: "replacemsg") {
                                    specialMessageHighlights.append("互动/提醒：\(String(title.prefix(60)))")
                                }
                            case 1:
                                let clean = rawContent
                                    .replacingOccurrences(of: "\n", with: " ")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                if !clean.isEmpty && !clean.hasPrefix("<") && sampleLines.count < 32 {
                                    let senderLabel = isFromMe ? "我" : session.title
                                    sampleLines.append("[\(session.title) · \(senderLabel)] \(String(clean.prefix(120)))")
                                }
                            default:
                                break
                            }
                        }
                    }
                    sqlite3_finalize(stmt)

                    if sTotal > 0 {
                        activeSessionCount += 1
                        contactStats.append(TimeTravelContactStat(
                            id: session.username,
                            displayName: session.title,
                            messageCount: sTotal,
                            mediaCount: sMedia
                        ))
                    }
                }

                var mediaThumbPaths: [URL] = []
                if self.hasMediaIndex && !mediaCandidateServerIds.isEmpty {
                    let placeholders = Array(repeating: "?", count: mediaCandidateServerIds.count).joined(separator: ",")
                    let mSQL = """
                        SELECT DISTINCT rel_path FROM media_index
                        WHERE message_id IN (\(placeholders))
                          AND status = 'available'
                          AND lower(rel_path) NOT LIKE '%.wxgf'
                        LIMIT 12
                    """
                    var mStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, mSQL, -1, &mStmt, nil) == SQLITE_OK {
                        for (i, mid) in mediaCandidateServerIds.enumerated() {
                            sqlite3_bind_text(mStmt, Int32(i + 1), (mid as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                        }
                        while sqlite3_step(mStmt) == SQLITE_ROW {
                            let rel = self.columnText(mStmt, 0)
                            if let url = self.resolveMediaURL(relativePath: rel) {
                                mediaThumbPaths.append(url)
                            }
                        }
                    }
                    sqlite3_finalize(mStmt)
                }

                let maxHourVal = hourCounts.max() ?? 0
                let peakHour: Int? = maxHourVal > 0 ? hourCounts.firstIndex(of: maxHourVal) : nil
                let topContacts = contactStats.sorted { $0.messageCount > $1.messageCount }.prefix(5).map { $0 }

                continuation.resume(returning: TimeTravelDaySummary(
                    dateKey: dateKey,
                    totalMessages: totalMessages,
                    sentByMe: sentByMe,
                    received: received,
                    activeSessionCount: activeSessionCount,
                    peakHour: peakHour,
                    imageCount: imageCount,
                    videoCount: videoCount,
                    voiceCount: voiceCount,
                    voiceTotalDurationSec: voiceTotalDurationSec,
                    voiceSampleLines: voiceSampleLines,
                    emojiCount: emojiCount,
                    linkQuoteCount: linkQuoteCount,
                    fileCount: fileCount,
                    redPacketTransferCount: redPacketTransferCount,
                    locationCount: locationCount,
                    callCount: callCount,
                    miniProgramCount: miniProgramCount,
                    mergedForwardCount: mergedForwardCount,
                    channelsVideoCount: channelsVideoCount,
                    contactCardCount: contactCardCount,
                    patPatRecallCount: patPatRecallCount,
                    specialMessageHighlights: specialMessageHighlights,
                    topContacts: topContacts,
                    sampleLines: sampleLines,
                    mediaThumbPaths: mediaThumbPaths
                ))
            }
        }
    }
}

// MARK: - Time Travel Natural-Language Q&A Helpers

struct FoxMemoryQAResult {
    let answer: String
    let suggestedDateKeys: [String]
    let matchedSnippets: [String]
    var matchedHits: [GlobalSearchHit] = []
}

extension DatabaseManager {
    /// Returns the single busiest date (YYYY-MM-DD, message count) across the active account.
    func fetchTopActiveDay() async -> (dateKey: String, count: Int)? {
        let snapshot = sessions
        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: nil)
                    return
                }
                var dayCounts: [String: Int] = [:]
                let fmt = DateFormatter()
                fmt.dateFormat = "yyyy-MM-dd"
                fmt.locale = Locale(identifier: "zh_CN")
                fmt.timeZone = .current

                for session in snapshot where self.isValidMsgTable(session.tableName) {
                    let sql = "SELECT create_time FROM \"\(session.tableName)\" WHERE create_time > 0"
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                        while sqlite3_step(stmt) == SQLITE_ROW {
                            let ts = sqlite3_column_int64(stmt, 0)
                            let key = fmt.string(from: Date(timeIntervalSince1970: TimeInterval(ts)))
                            dayCounts[key, default: 0] += 1
                        }
                    }
                    sqlite3_finalize(stmt)
                }
                let best = dayCounts.max { $0.value < $1.value }.map { ($0.key, $0.value) }
                continuation.resume(returning: best)
            }
        }
    }

    /// Fetches chronological messages for a session starting strictly after `afterLocalId` for local memory indexing.
    func fetchMessagesForIndexing(session: ChatSession, afterLocalId: Int64 = 0, limit: Int = 25000) async -> [ChatMessage] {
        guard isValidMsgTable(session.tableName) else { return [] }
        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: [])
                    return
                }
                let sendJoin = session.chatNameId != nil
                    ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                    : ""
                let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"
                let sql = """
                    SELECT m.local_id, COALESCE(m.server_id, ''), COALESCE(m.sort_seq, 0), COALESCE(m.real_sender_id, 0),
                           COALESCE(m.create_time, 0), COALESCE(m.local_type, 1), COALESCE(m.message_content, ''), \(sendCol)
                    FROM "\(session.tableName)" m
                    \(sendJoin)
                    WHERE m.local_id > ? AND COALESCE(m.create_time, 0) > 0
                    ORDER BY m.local_id ASC
                    LIMIT ?
                """
                var out: [ChatMessage] = []
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                    var bindIdx: Int32 = 1
                    if let cid = session.chatNameId {
                        sqlite3_bind_int64(stmt, bindIdx, cid)
                        bindIdx += 1
                    }
                    sqlite3_bind_int64(stmt, bindIdx, afterLocalId)
                    bindIdx += 1
                    sqlite3_bind_int64(stmt, bindIdx, Int64(max(1, limit)))
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let localId = sqlite3_column_int64(stmt, 0)
                        let serverId = self.columnText(stmt, 1)
                        let sortSeq = sqlite3_column_int64(stmt, 2)
                        let senderId = sqlite3_column_int64(stmt, 3)
                        let ts = sqlite3_column_int64(stmt, 4)
                        let ltype = Int(sqlite3_column_int64(stmt, 5))
                        let content = self.columnText(stmt, 6)
                        var isFromMe = sqlite3_column_int(stmt, 7) == 1
                        if !isFromMe, let myId = self.mySenderId, senderId == myId {
                            isFromMe = true
                        }
                        out.append(ChatMessage(
                            localId: localId,
                            serverId: serverId,
                            sortSeq: sortSeq,
                            realSenderId: senderId,
                            createTime: ts,
                            localType: ltype,
                            content: content,
                            isFromMe: isFromMe,
                            mediaPath: nil,
                            mediaKind: nil
                        ))
                    }
                }
                sqlite3_finalize(stmt)
                continuation.resume(returning: out)
            }
        }
    }

    /// Searches messages, locations, voice transcripts, and special titles for natural-language queries.
    func searchArchiveForMemory(query: String, keywordsOverride: [String]? = nil, limit: Int = 16) async -> FoxMemoryQAResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.contains("聊得最多") || trimmed.contains("话最多") || trimmed.contains("最热闹") {
            if let top = await fetchTopActiveDay() {
                return FoxMemoryQAResult(
                    answer: "我聊得最多的一天是 \(top.dateKey)，那一天一共留下了 \(top.count) 条消息。点下方日期可以直接回到那一天。",
                    suggestedDateKeys: [top.dateKey],
                    matchedSnippets: [],
                    matchedHits: []
                )
            }
            return FoxMemoryQAResult(answer: "当前账号暂时没有足够的聊天记录可供统计。", suggestedDateKeys: [], matchedSnippets: [], matchedHits: [])
        }
        if trimmed.contains("最常联系") || trimmed.contains("联系最多") || trimmed.contains("聊天最多的人") {
            let top = sessions.sorted { $0.messageCount > $1.messageCount }.prefix(5)
            if top.isEmpty {
                return FoxMemoryQAResult(answer: "当前账号还没有会话记录。", suggestedDateKeys: [], matchedSnippets: [], matchedHits: [])
            }
            let lines = top.enumerated().map { "\($0.offset + 1). \($0.element.title)（\($0.element.messageCount) 条）" }
            return FoxMemoryQAResult(
                answer: "根据消息总数，我最常联系的会话是：\n" + lines.joined(separator: "\n"),
                suggestedDateKeys: [],
                matchedSnippets: [],
                matchedHits: []
            )
        }

        let hardStop: Set<String> = [
            "我", "你", "您", "他", "她", "它", "的", "了", "吗", "呢", "啊", "吧",
            "上次", "最近", "什么时候", "哪天", "哪里", "怎么", "什么", "帮我", "找一下", "查一下",
            "聊天", "记录", "聊天记录", "对话", "消息", "一下", "之前", "以前"
        ]
        let keywords: [String]
        if let override = keywordsOverride?.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty && $0.count >= 2 && !hardStop.contains($0) }),
           !override.isEmpty {
            keywords = Array(override.prefix(6))
        } else {
            let stopPhrases = [
                "我是在哪天去的", "是在哪天去的", "哪天去的", "什么时候去的", "我上次", "上次", "什么时候",
                "和谁一起去的", "和谁一起", "和谁", "帮我找一下", "帮我找", "帮我查一下", "帮我查",
                "我记得", "好像", "模糊", "哪里去的", "哪里", "是什么时候", "是什么", "怎么",
                "的", "了", "吗", "呢", "啊", "吧", "？", "?", "，", ",", "。", ".", "、", "：", ":"
            ]
            var cleaned = trimmed
            for sp in stopPhrases {
                cleaned = cleaned.replacingOccurrences(of: sp, with: " ")
            }
            let tokens = cleaned
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
                .filter { !$0.isEmpty }
            keywords = tokens.isEmpty ? [trimmed] : Array(tokens.prefix(6))
        }

        let snapshot = sessions
        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: FoxMemoryQAResult(answer: "数据库未就绪，请稍后再试。", suggestedDateKeys: [], matchedSnippets: [], matchedHits: []))
                    return
                }
                let dayFmt = DateFormatter()
                dayFmt.dateFormat = "yyyy-MM-dd"
                dayFmt.locale = Locale(identifier: "zh_CN")
                dayFmt.timeZone = .current

                let timeFmt = DateFormatter()
                timeFmt.dateFormat = "yyyy-MM-dd HH:mm"
                timeFmt.locale = Locale(identifier: "zh_CN")
                timeFmt.timeZone = .current

                struct ScoredHit {
                    let score: Int
                    let createTime: Int64
                    let dateKey: String
                    let timeLabel: String
                    let session: ChatSession
                    let message: ChatMessage
                    let snippet: String
                }

                var scoredHits: [ScoredHit] = []
                let whereClauses = keywords.map { _ in "m.message_content LIKE ?" }.joined(separator: " OR ")

                for session in snapshot where self.isValidMsgTable(session.tableName) {
                    let sendJoin = session.chatNameId != nil
                        ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                        : ""
                    let sendCol = session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"
                    let sql = """
                        SELECT m.local_id, COALESCE(m.server_id, ''), COALESCE(m.sort_seq, 0), COALESCE(m.real_sender_id, 0),
                               COALESCE(m.create_time, 0), COALESCE(m.local_type, 1), COALESCE(m.message_content, ''), \(sendCol)
                        FROM "\(session.tableName)" m
                        \(sendJoin)
                        WHERE (\(whereClauses))
                        ORDER BY m.create_time DESC
                        LIMIT 20
                    """
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                        var bindIdx: Int32 = 1
                        if let cid = session.chatNameId {
                            sqlite3_bind_int64(stmt, bindIdx, cid)
                            bindIdx += 1
                        }
                        for kw in keywords {
                            let pattern = "%\(kw)%"
                            sqlite3_bind_text(stmt, bindIdx, (pattern as NSString).utf8String, -1, SQLITE_TRANSIENT_DESTRUCTOR)
                            bindIdx += 1
                        }
                        while sqlite3_step(stmt) == SQLITE_ROW {
                            let localId = sqlite3_column_int64(stmt, 0)
                            let serverId = self.columnText(stmt, 1)
                            let sortSeq = sqlite3_column_int64(stmt, 2)
                            let senderId = sqlite3_column_int64(stmt, 3)
                            let ts = sqlite3_column_int64(stmt, 4)
                            let ltype = Int(sqlite3_column_int64(stmt, 5))
                            let content = self.columnText(stmt, 6)
                            var isFromMe = sqlite3_column_int(stmt, 7) == 1
                            if !isFromMe, let myId = self.mySenderId, senderId == myId {
                                isFromMe = true
                            }

                            var score = 0
                            for kw in keywords where content.localizedCaseInsensitiveContains(kw) {
                                score += 10
                            }
                            if score == 0 { continue }
                            if ltype == 1 {
                                score += 2
                            } else if content.contains("<voicetrans>") || ltype == 48 {
                                score += 1
                            }

                            let msgDate = Date(timeIntervalSince1970: TimeInterval(ts))
                            let dateKey = dayFmt.string(from: msgDate)
                            let timeLabel = timeFmt.string(from: msgDate)
                            let preview = SpecialMessageParser.searchPreviewText(for: content)
                                .replacingOccurrences(of: "\n", with: " ")
                                .trimmingCharacters(in: .whitespacesAndNewlines)
                            let cleanText = preview.isEmpty ? content.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) : preview
                            let senderLabel = isFromMe ? "我" : session.title
                            let snippet = "\(timeLabel) · \(session.title) (\(senderLabel))：\(String(cleanText.prefix(100)))"

                            let msg = ChatMessage(
                                localId: localId,
                                serverId: serverId,
                                sortSeq: sortSeq,
                                realSenderId: senderId,
                                createTime: ts,
                                localType: ltype,
                                content: content,
                                isFromMe: isFromMe,
                                mediaPath: nil,
                                mediaKind: nil
                            )
                            scoredHits.append(ScoredHit(
                                score: score,
                                createTime: ts,
                                dateKey: dateKey,
                                timeLabel: timeLabel,
                                session: session,
                                message: msg,
                                snippet: snippet
                            ))
                        }
                    }
                    sqlite3_finalize(stmt)
                }

                if scoredHits.isEmpty {
                    continuation.resume(returning: FoxMemoryQAResult(
                        answer: "暂时没有在本地记录里找到和「\(keywords.joined(separator: "、"))」直接相关的消息，可以换个更短的关键词再试一次。",
                        suggestedDateKeys: [],
                        matchedSnippets: [],
                        matchedHits: []
                    ))
                    return
                }

                let rankedHits = scoredHits.sorted {
                    if $0.score != $1.score { return $0.score > $1.score }
                    return $0.createTime > $1.createTime
                }
                let bestHitScore = rankedHits.first?.score ?? 0
                let hitCutoff = max(10, Int((Double(bestHitScore) * 0.58).rounded(.up)))
                // Never pad with low-score unrelated records when only a few genuinely match
                let topHits = rankedHits.filter { $0.score >= hitCutoff }.prefix(limit)

                var uniqueDates: [String] = []
                var uniqueWho: [String] = []
                var snippets: [String] = []
                var hitsOut: [GlobalSearchHit] = []
                for h in topHits {
                    if !uniqueDates.contains(h.dateKey) { uniqueDates.append(h.dateKey) }
                    if !uniqueWho.contains(h.session.title) { uniqueWho.append(h.session.title) }
                    var contextSnippet = h.snippet
                    if self.isValidMsgTable(h.session.tableName) {
                        let sendJoin = h.session.chatNameId != nil
                            ? "LEFT JOIN SendInfo si ON si.chat_name_id = ? AND si.msg_local_id = m.local_id"
                            : ""
                        let sendCol = h.session.chatNameId != nil ? "CASE WHEN si.msg_local_id IS NOT NULL THEN 1 ELSE 0 END" : "0"
                        let ctxSql = """
                            SELECT m.local_id, COALESCE(m.real_sender_id, 0), COALESCE(m.create_time, 0),
                                   COALESCE(m.message_content, ''), \(sendCol)
                            FROM "\(h.session.tableName)" m
                            \(sendJoin)
                            WHERE m.local_id BETWEEN ? AND ?
                            ORDER BY m.local_id ASC
                            LIMIT 7
                        """
                        var cStmt: OpaquePointer?
                        var ctxLines: [String] = []
                        if sqlite3_prepare_v2(db, ctxSql, -1, &cStmt, nil) == SQLITE_OK {
                            var bi: Int32 = 1
                            if let cid = h.session.chatNameId {
                                sqlite3_bind_int64(cStmt, bi, cid)
                                bi += 1
                            }
                            sqlite3_bind_int64(cStmt, bi, max(1, h.message.localId - 2))
                            bi += 1
                            sqlite3_bind_int64(cStmt, bi, h.message.localId + 2)
                            while sqlite3_step(cStmt) == SQLITE_ROW {
                                let cSender = sqlite3_column_int64(cStmt, 1)
                                let cTs = sqlite3_column_int64(cStmt, 2)
                                let cRaw = self.columnText(cStmt, 3)
                                var cFromMe = sqlite3_column_int(cStmt, 4) == 1
                                if !cFromMe, let myId = self.mySenderId, cSender == myId { cFromMe = true }
                                let cPreview = SpecialMessageParser.searchPreviewText(for: cRaw)
                                    .replacingOccurrences(of: "\n", with: " ")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                                let cText = cPreview.isEmpty ? cRaw.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines) : cPreview
                                if cText.isEmpty { continue }
                                let cLabel = timeFmt.string(from: Date(timeIntervalSince1970: TimeInterval(cTs)))
                                let cWho = cFromMe ? "我" : h.session.title
                                ctxLines.append("[\(cLabel)] \(cWho)：\(String(cText.prefix(120)))")
                            }
                        }
                        sqlite3_finalize(cStmt)
                        if ctxLines.count >= 2 {
                            contextSnippet = "[\(h.dateKey) · \(h.session.title)]\n" + ctxLines.joined(separator: "\n")
                        }
                    }
                    snippets.append(contextSnippet)
                    hitsOut.append(GlobalSearchHit(session: h.session, message: h.message))
                }
                let answer = "我找到了 \(scoredHits.count) 条和「\(keywords.joined(separator: "、"))」相关的记录，主要分布在 \(uniqueDates.prefix(4).joined(separator: "、"))，涉及 \(uniqueWho.prefix(4).joined(separator: "、"))。点击下方相关记录可直接进入对话。"
                continuation.resume(returning: FoxMemoryQAResult(
                    answer: answer,
                    suggestedDateKeys: Array(uniqueDates.prefix(5)),
                    matchedSnippets: Array(snippets),
                    matchedHits: hitsOut
                ))
            }
        }
    }

    func fetchEmojiMessageContents() async -> [String] {
        let snapshot = sessions
        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: [])
                    return
                }
                var results: [String] = []
                for session in snapshot where self.isValidMsgTable(session.tableName) {
                    let sql = "SELECT COALESCE(message_content, '') FROM \"\(session.tableName)\" WHERE local_type = 47"
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                        while sqlite3_step(stmt) == SQLITE_ROW {
                            let content = self.columnText(stmt, 0)
                            if !content.isEmpty {
                                results.append(content)
                            }
                        }
                    }
                    sqlite3_finalize(stmt)
                }
                continuation.resume(returning: results)
            }
        }
    }

    func fetchSessionsOnDate(dateKey: String) async -> [DayChatSessionEntry] {
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = .current
        guard let startDate = fmt.date(from: dateKey),
              let endDate = Calendar.current.date(byAdding: .day, value: 1, to: startDate) else {
            return []
        }
        let startSec = Int64(startDate.timeIntervalSince1970)
        let endSec = Int64(endDate.timeIntervalSince1970)
        let snapshot = sessions
        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: [])
                    return
                }
                var entries: [DayChatSessionEntry] = []
                for session in snapshot where self.isValidMsgTable(session.tableName) {
                    let sql = """
                        SELECT COUNT(*),
                               SUM(CASE WHEN local_type IN (3, 34, 43, 47) THEN 1 ELSE 0 END),
                               MIN(create_time)
                        FROM "\(session.tableName)"
                        WHERE create_time >= ? AND create_time < ?
                    """
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK {
                        sqlite3_bind_int64(stmt, 1, startSec)
                        sqlite3_bind_int64(stmt, 2, endSec)
                        if sqlite3_step(stmt) == SQLITE_ROW {
                            let count = Int(sqlite3_column_int64(stmt, 0))
                            if count > 0 {
                                let mediaCount = Int(sqlite3_column_int64(stmt, 1))
                                let firstTs = sqlite3_column_int64(stmt, 2)
                                entries.append(DayChatSessionEntry(
                                    session: session,
                                    messageCount: count,
                                    mediaCount: mediaCount,
                                    firstMessageTs: firstTs
                                ))
                            }
                        }
                    }
                    sqlite3_finalize(stmt)
                }
                entries.sort {
                    if $0.messageCount != $1.messageCount {
                        return $0.messageCount > $1.messageCount
                    }
                    return $0.firstMessageTs > $1.firstMessageTs
                }
                continuation.resume(returning: entries)
            }
        }
    }
}

struct DayChatSessionEntry: Identifiable {
    var id: String { session.username }
    let session: ChatSession
    let messageCount: Int
    let mediaCount: Int
    let firstMessageTs: Int64
}

struct AvatarDownloadResult {
    let missingCount: Int
    let totalWithUrl: Int
    let downloaded: Int
    let skipped: Int
    let failed: Int
}

extension DatabaseManager {
    func downloadMissingAvatars() async -> AvatarDownloadResult {
        let missingSessions = sessions.filter { s in
            guard let path = s.avatarPath, !path.isEmpty else { return true }
            return resolveMediaURL(relativePath: path) == nil
        }
        let missingCount = missingSessions.count
        let missingSet = Set(missingSessions.map { $0.username })
        let candidates: [(username: String, url: URL)] = await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let db = self.ensureOpenOnQueue() else {
                    continuation.resume(returning: [])
                    return
                }
                var found: [String: URL] = [:]
                let regex = try? NSRegularExpression(
                    pattern: #"https?://(?:wx|thirdwx)\.qlogo\.cn/[^\s"'<>\\)]+"#,
                    options: [.caseInsensitive]
                )
                // Check contact_avatars for any stored remote URL
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT username, COALESCE(avatar_path, '') FROM contact_avatars", -1, &stmt, nil) == SQLITE_OK {
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        let uname = self.columnText(stmt, 0)
                        let val = self.columnText(stmt, 1)
                        guard missingSet.contains(uname),
                              val.hasPrefix("http://") || val.hasPrefix("https://"),
                              let url = URL(string: val) else { continue }
                        found[uname] = url
                    }
                }
                sqlite3_finalize(stmt)

                // Best-effort scan for any embedded qlogo.cn URLs in contact table if extra columns exist
                if let regex, found.count < missingCount {
                    var cStmt: OpaquePointer?
                    if sqlite3_prepare_v2(db, "SELECT * FROM contact", -1, &cStmt, nil) == SQLITE_OK {
                        let colCount = sqlite3_column_count(cStmt)
                        while sqlite3_step(cStmt) == SQLITE_ROW {
                            let uname = self.columnText(cStmt, 0)
                            guard missingSet.contains(uname), found[uname] == nil else { continue }
                            for i in 1..<colCount {
                                let raw = self.columnText(cStmt, i)
                                guard raw.contains("qlogo.cn") else { continue }
                                if let match = regex.firstMatch(in: raw, range: NSRange(raw.startIndex..., in: raw)),
                                   let range = Range(match.range, in: raw),
                                   let url = URL(string: String(raw[range])) {
                                    found[uname] = url
                                    break
                                }
                            }
                        }
                    }
                    sqlite3_finalize(cStmt)
                }
                continuation.resume(returning: found.map { ($0.key, $0.value) })
            }
        }

        guard !candidates.isEmpty else {
            return AvatarDownloadResult(missingCount: missingCount, totalWithUrl: 0, downloaded: 0, skipped: 0, failed: 0)
        }

        let avatarsDir = directoryURL(for: activeAccountId).appendingPathComponent("avatars", isDirectory: true)
        try? FileManager.default.createDirectory(at: avatarsDir, withIntermediateDirectories: true)

        var downloaded = 0
        var skipped = 0
        var failed = 0
        var updatedPaths: [(String, String)] = []

        for (uname, url) in candidates {
            if Task.isCancelled { break }
            let safeName = uname.replacingOccurrences(of: "[^A-Za-z0-9._-]", with: "_", options: .regularExpression)
            let dest = avatarsDir.appendingPathComponent("\(safeName).jpg")
            if FileManager.default.fileExists(atPath: dest.path) {
                skipped += 1
                updatedPaths.append((uname, "avatars/\(safeName).jpg"))
                continue
            }
            var req = URLRequest(url: url, timeoutInterval: 8.0)
            req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.50", forHTTPHeaderField: "User-Agent")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse,
               (200...299).contains(http.statusCode),
               data.count >= 64,
               data.count <= 4 * 1024 * 1024 {
                if (try? data.write(to: dest, options: .atomic)) != nil {
                    downloaded += 1
                    updatedPaths.append((uname, "avatars/\(safeName).jpg"))
                } else {
                    failed += 1
                }
            } else {
                failed += 1
            }
        }

        if !updatedPaths.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                queue.async { [weak self] in
                    guard let self, let db = self.ensureOpenOnQueue() else {
                        continuation.resume()
                        return
                    }
                    for (uname, rel) in updatedPaths {
                        var stmt: OpaquePointer?
                        if sqlite3_prepare_v2(db, "INSERT OR REPLACE INTO contact_avatars (username, avatar_path) VALUES (?, ?)", -1, &stmt, nil) == SQLITE_OK {
                            sqlite3_bind_text(stmt, 1, (uname as NSString).utf8String, -1, nil)
                            sqlite3_bind_text(stmt, 2, (rel as NSString).utf8String, -1, nil)
                            sqlite3_step(stmt)
                        }
                        sqlite3_finalize(stmt)
                    }
                    continuation.resume()
                }
            }
        }

        return AvatarDownloadResult(
            missingCount: missingCount,
            totalWithUrl: candidates.count,
            downloaded: downloaded,
            skipped: skipped,
            failed: failed
        )
    }
}
