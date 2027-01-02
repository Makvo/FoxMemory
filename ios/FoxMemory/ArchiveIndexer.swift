import Foundation
import SQLite3
import CryptoKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - 本地索引与增量合并（iOS 原生 SQLite3 实现）

enum ArchiveSourceFormat: String {
    case weflowExport = "weflow_export"
    case sqliteArchive = "foxmemory_archive"
    case unknown = "unknown"
}

struct ArchiveIndexResult {
    let outputDir: URL
    let format: ArchiveSourceFormat
    let sessions: Int
    let messages: Int
    let mediaRows: Int
    let skippedWxgf: Int
    let mappedAvatars: Int
    let sizeMB: Double
}

struct ArchiveMergeResult {
    let baseDir: URL
    let patchDir: URL
    let newSessions: Int
    let touchedSessions: Int
    let addedMessages: Int
    let skippedMessages: Int
    let copiedMedia: Int
    let skippedMedia: Int
    let addedResourceLines: Int
    let backupPath: String?
    let indexResult: ArchiveIndexResult
}

enum ArchiveIndexerError: LocalizedError {
    case invalidDirectory(String)
    case missingArchiveDB(String)
    case sameDirectory
    case sqliteOpenFailed(String)
    case sqliteExecFailed(String)
    case noWeFlowSessions

    var errorDescription: String? {
        switch self {
        case .invalidDirectory(let path): return "目录无效或无权访问：\(path)"
        case .missingArchiveDB(let path): return "未找到 foxmemory.db：\(path)"
        case .sameDirectory: return "主归档目录与增量归档目录不能相同"
        case .sqliteOpenFailed(let msg): return "无法打开 SQLite 数据库：\(msg)"
        case .sqliteExecFailed(let msg): return "SQLite 执行失败：\(msg)"
        case .noWeFlowSessions: return "未在所选目录中找到有效的 .sql 会话目录"
        }
    }
}

enum ArchiveIndexer {
    typealias ProgressHandler = (String, Double) -> Void

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let emojiKinds: Set<String> = ["emoji", "wxgf_emoji", "sticker", "emoticon", "expression"]
    private static let emojiHints: [String] = [
        "/emoji/", "/emojis/", "/sticker/", "/stickers/",
        "/emoticon/", "/emoticons/", "/expression/", "/expressions/"
    ]
    private static let prefixRegex = try? NSRegularExpression(pattern: "^\\d+-(.+)$")

    static func detectFormat(at root: URL) -> ArchiveSourceFormat {
        let fm = FileManager.default
        if fm.fileExists(atPath: root.appendingPathComponent("foxmemory.db").path) {
            return .sqliteArchive
        }
        if !weflowSessionDirs(in: root).isEmpty {
            return .weflowExport
        }
        if fm.fileExists(atPath: root.appendingPathComponent("foxmemory_indexed.db").path) {
            return .sqliteArchive
        }
        return .unknown
    }

    static func indexArchive(
        at rawURL: URL,
        skipWxgf: Bool = true,
        progress: ProgressHandler? = nil
    ) throws -> ArchiveIndexResult {
        let root = rawURL.standardizedFileURL
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw ArchiveIndexerError.invalidDirectory(root.path)
        }
        let format = detectFormat(at: root)
        switch format {
        case .weflowExport:
            return try importWeFlowAndIndex(root: root, skipWxgf: skipWxgf, progress: progress)
        case .sqliteArchive:
            let idx = try buildIndexedDB(at: root, skipWxgf: skipWxgf, progress: progress)
            writeSyncManifest(
                in: root,
                sourceType: "foxmemory_archive_indexed",
                sourcePath: root.path,
                extra: [
                    "sessions": idx.sessions,
                    "media_rows": idx.mediaRows,
                    "skipped_wxgf": idx.skippedWxgf,
                    "size_mb": idx.sizeMB
                ]
            )
            return idx
        case .unknown:
            throw ArchiveIndexerError.invalidDirectory("未识别出有效的 SQLite（foxmemory.db）或 .sql 导出目录")
        }
    }

    // MARK: - WeFlow SQL Import

    private static func weflowSessionDirs(in root: URL) -> [URL] {
        let fm = FileManager.default
        guard let children = try? fm.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        var matched: [URL] = []
        var checkedHeader = 0
        for dir in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let isDir = (try? dir.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
            guard isDir else { continue }
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            let sqls = files.filter { $0.pathExtension.lowercased() == "sql" }
            guard !sqls.isEmpty else { continue }
            if checkedHeader < 3 {
                checkedHeader += 1
                if let handle = try? FileHandle(forReadingFrom: sqls[0]) {
                    let headData = handle.readData(ofLength: 2048)
                    try? handle.close()
                    let head = String(decoding: headData, as: UTF8.self)
                    if !head.contains("weflow_messages") {
                        continue
                    }
                }
            }
            matched.append(dir)
        }
        return matched
    }

    private static func cleanSessionTitle(_ folderName: String) -> String {
        guard let regex = prefixRegex else { return folderName.trimmingCharacters(in: .whitespaces) }
        let ns = folderName as NSString
        if let m = regex.firstMatch(in: folderName, range: NSRange(location: 0, length: ns.length)),
           m.range(at: 1).location != NSNotFound {
            return ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespaces)
        }
        return folderName.trimmingCharacters(in: .whitespaces)
    }

    private static func detectSelfAvatar(sessionDirs: [URL]) -> String? {
        let fm = FileManager.default
        let exts: Set<String> = ["jpg", "jpeg", "png", "webp"]
        var counts: [String: Int] = [:]
        for dir in sessionDirs {
            let avDir = dir.appendingPathComponent("avatars", isDirectory: true)
            guard let files = try? fm.contentsOfDirectory(at: avDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            for f in files where exts.contains(f.pathExtension.lowercased()) {
                counts[f.lastPathComponent, default: 0] += 1
            }
        }
        guard let best = counts.max(by: { $0.value < $1.value }) else { return nil }
        let threshold = max(3, sessionDirs.count / 10)
        return best.value >= threshold ? best.key : nil
    }

    private static func importWeFlowAndIndex(
        root: URL,
        skipWxgf: Bool,
        progress: ProgressHandler?
    ) throws -> ArchiveIndexResult {
        let fm = FileManager.default
        let sessionDirs = weflowSessionDirs(in: root)
        guard !sessionDirs.isEmpty else { throw ArchiveIndexerError.noWeFlowSessions }

        progress?("检测到 \(sessionDirs.count) 个 SQL 会话，正在识别头像映射...", 0.03)
        let selfAvatarName = detectSelfAvatar(sessionDirs: sessionDirs)

        let outDB = root.appendingPathComponent("foxmemory.db")
        let tmpDB = root.appendingPathComponent(".foxmemory.db.tmp")
        try? fm.removeItem(at: tmpDB)

        let con = try openSQLite(path: tmpDB.path, readonly: false)
        defer { sqlite3_close(con) }
        exec(con, "PRAGMA journal_mode=OFF;")
        exec(con, "PRAGMA synchronous=OFF;")
        exec(con, "CREATE TABLE contact (username TEXT PRIMARY KEY, nick_name TEXT);")
        exec(con, "CREATE TABLE SessionTable (username TEXT PRIMARY KEY, session_title TEXT, last_timestamp INTEGER);")
        exec(con, "CREATE TABLE Name2Id (user_name TEXT NOT NULL UNIQUE);")
        exec(con, "CREATE TABLE SendInfo (chat_name_id INTEGER NOT NULL, msg_local_id INTEGER NOT NULL, PRIMARY KEY (chat_name_id, msg_local_id));")
        exec(con, "CREATE TABLE contact_avatars (username TEXT PRIMARY KEY, avatar_path TEXT);")

        let rrTmp = root.appendingPathComponent(".resource-report.jsonl.tmp")
        let rrFinal = root.appendingPathComponent("resource-report.jsonl")
        try? fm.removeItem(at: rrTmp)
        fm.createFile(atPath: rrTmp.path, contents: nil)
        let rrHandle = try FileHandle(forWritingTo: rrTmp)
        defer { try? rrHandle.close() }

        var nameToCid: [String: Int64] = [:]
        var seenTables: Set<String> = []
        var selfAvatarRel: String?
        var mappedAvatars = 0
        var totalMessages = 0
        var totalSessions = 0

        exec(con, "BEGIN;")
        for (idx, sdir) in sessionDirs.enumerated() {
            if idx % 5 == 0 || idx == sessionDirs.count - 1 {
                let pct = 0.05 + 0.65 * Double(idx + 1) / Double(max(1, sessionDirs.count))
                progress?("正在导入 SQL 会话 (\(idx + 1)/\(sessionDirs.count))...", pct)
            }
            guard let files = try? fm.contentsOfDirectory(at: sdir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            let sqlFiles = files.filter { $0.pathExtension.lowercased() == "sql" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
            if sqlFiles.isEmpty { continue }

            let titleGuess = cleanSessionTitle(sdir.lastPathComponent)
            var seenMediaKeys: Set<String> = []
            var sessionUsernames: Set<String> = []
            var sessionLastTs: [String: Int64] = [:]

            for sqlURL in sqlFiles {
                guard let sqlText = try? String(contentsOf: sqlURL, encoding: .utf8) else { continue }
                let memDB = try openSQLite(path: ":memory:", readonly: false)
                defer { sqlite3_close(memDB) }
                executeScript(memDB, sqlText)

                guard tableExists(memDB, name: "weflow_messages") else { continue }
                var stmt: OpaquePointer?
                let q = "SELECT session_id, local_id, message_id, create_time, is_send, local_type, media_type, content, media_path FROM weflow_messages ORDER BY create_time ASC"
                guard sqlite3_prepare_v2(memDB, q, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { continue }
                defer { sqlite3_finalize(s) }

                while sqlite3_step(s) == SQLITE_ROW {
                    let rawUname = columnText(s, 0).trimmingCharacters(in: .whitespacesAndNewlines)
                    let uname = rawUname.isEmpty ? sdir.lastPathComponent : rawUname
                    guard !uname.isEmpty else { continue }
                    sessionUsernames.insert(uname)

                    let tname = "Msg_" + md5Hex(uname)
                    if !seenTables.contains(tname) {
                        createMsgTable(con, tableName: tname)
                        seenTables.insert(tname)
                    }

                    let cid: Int64
                    if let existing = nameToCid[uname] {
                        cid = existing
                    } else {
                        runParam(con, "INSERT OR IGNORE INTO Name2Id (user_name) VALUES (?)", [.text(uname)])
                        let fetched = queryInt64(con, "SELECT rowid FROM Name2Id WHERE user_name=?", params: [.text(uname)]) ?? 0
                        nameToCid[uname] = fetched
                        cid = fetched
                    }

                    let localIdFallback = sqlite3_column_int64(s, 1)
                    let rawMid = columnText(s, 2).trimmingCharacters(in: .whitespacesAndNewlines)
                    let ts = sqlite3_column_int64(s, 3)
                    if ts > (sessionLastTs[uname] ?? 0) {
                        sessionLastTs[uname] = ts
                    }
                    let isSend = sqlite3_column_int64(s, 4)
                    let ltype = sqlite3_column_type(s, 5) == SQLITE_NULL ? 1 : sqlite3_column_int64(s, 5)
                    let mediaType = columnText(s, 6)
                    let msgContent = columnText(s, 7)
                    let mediaPath = columnText(s, 8).trimmingCharacters(in: .whitespacesAndNewlines)

                    let mid = rawMid.isEmpty ? "wf_\(localIdFallback)_\(ts)" : rawMid
                    let senderFlag: Int64 = (isSend == 1) ? 2 : 1

                    runParam(
                        con,
                        "INSERT INTO \"\(tname)\" (server_id, local_type, sort_seq, real_sender_id, create_time, message_content) VALUES (?, ?, ?, ?, ?, ?)",
                        [.text(mid), .int(ltype), .int(ts), .int(senderFlag), .int(ts), .text(msgContent)]
                    )
                    let newLid = sqlite3_last_insert_rowid(con)
                    if senderFlag == 2 && newLid > 0 && cid > 0 {
                        runParam(con, "INSERT OR IGNORE INTO SendInfo (chat_name_id, msg_local_id) VALUES (?, ?)", [.int(cid), .int(newLid)])
                    }
                    totalMessages += 1

                    let normalizedMP = mediaPath.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    if !normalizedMP.isEmpty && !(skipWxgf && normalizedMP.lowercased().hasSuffix(".wxgf")) {
                        let rel = "\(sdir.lastPathComponent)/\(normalizedMP)"
                        let key = "\(mid)|\(rel)"
                        if seenMediaKeys.insert(key).inserted {
                            let kind = normalizeKind(mediaType, localType: ltype, relPath: rel)
                            writeResourceLine(handle: rrHandle, messageId: mid, kind: kind, relPath: rel, name: (normalizedMP as NSString).lastPathComponent)
                        }
                    }
                }
            }

            // Pick up media-manifest.json
            let mfURL = sdir.appendingPathComponent("media-manifest.json")
            if let data = try? Data(contentsOf: mfURL),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let items = obj["items"] as? [[String: Any]] {
                for it in items {
                    guard (it["status"] as? String) == "included",
                          let rawRel = it["relative_path"] as? String,
                          let rawMid = it["message_id"] as? String else { continue }
                    let relPart = rawRel.replacingOccurrences(of: "\\", with: "/").trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                    let mid = rawMid.trimmingCharacters(in: .whitespacesAndNewlines)
                    if relPart.isEmpty || mid.isEmpty { continue }
                    if skipWxgf && relPart.lowercased().hasSuffix(".wxgf") { continue }
                    let rel = "\(sdir.lastPathComponent)/\(relPart)"
                    let key = "\(mid)|\(rel)"
                    if seenMediaKeys.insert(key).inserted {
                        let kind = normalizeKind(it["media_kind"] as? String, localType: 0, relPath: rel)
                        let origName = (it["original_filename"] as? String) ?? (relPart as NSString).lastPathComponent
                        writeResourceLine(handle: rrHandle, messageId: mid, kind: kind, relPath: rel, name: origName)
                    }
                }
            }

            // Map avatars
            let avDir = sdir.appendingPathComponent("avatars", isDirectory: true)
            var contactAvatarRel: String?
            if let avFiles = try? fm.contentsOfDirectory(at: avDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                let valid = avFiles.filter { ["jpg", "jpeg", "png", "webp"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
                for af in valid {
                    let relAv = "\(sdir.lastPathComponent)/avatars/\(af.lastPathComponent)"
                    if let selfName = selfAvatarName, af.lastPathComponent == selfName {
                        if selfAvatarRel == nil { selfAvatarRel = relAv }
                    } else if contactAvatarRel == nil {
                        contactAvatarRel = relAv
                    }
                }
            }

            for uname in sessionUsernames {
                let lts = sessionLastTs[uname] ?? 0
                runParam(con, "INSERT OR REPLACE INTO contact (username, nick_name) VALUES (?, ?)", [.text(uname), .text(titleGuess)])
                runParam(con, "INSERT OR REPLACE INTO SessionTable (username, session_title, last_timestamp) VALUES (?, ?, ?)", [.text(uname), .text(titleGuess), .int(lts)])
                if let av = contactAvatarRel {
                    runParam(con, "INSERT OR REPLACE INTO contact_avatars (username, avatar_path) VALUES (?, ?)", [.text(uname), .text(av)])
                    mappedAvatars += 1
                }
                totalSessions += 1
            }
        }

        if let selfAv = selfAvatarRel {
            runParam(con, "INSERT OR REPLACE INTO contact_avatars (username, avatar_path) VALUES (?, ?)", [.text("__self__"), .text(selfAv)])
        }
        exec(con, "COMMIT;")
        exec(con, "PRAGMA journal_mode=DELETE;")
        try? rrHandle.close()

        atomicReplace(tmp: tmpDB, dst: outDB)
        atomicReplace(tmp: rrTmp, dst: rrFinal)

        let idx = try buildIndexedDB(at: root, skipWxgf: skipWxgf) { msg, frac in
            progress?(msg, 0.72 + frac * 0.25)
        }
        writeSyncManifest(
            in: root,
            sourceType: "weflow_export",
            sourcePath: root.path,
            extra: [
                "total_sessions": totalSessions,
                "total_messages": totalMessages,
                "media_rows": idx.mediaRows,
                "mapped_avatars": mappedAvatars,
                "skipped_wxgf": idx.skippedWxgf,
                "size_mb": idx.sizeMB
            ]
        )
        progress?("SQLite 索引完成：\(totalSessions) 个会话、\(totalMessages) 条消息、\(idx.mediaRows) 条媒体索引", 1.0)
        return ArchiveIndexResult(
            outputDir: root,
            format: .weflowExport,
            sessions: totalSessions,
            messages: totalMessages,
            mediaRows: idx.mediaRows,
            skippedWxgf: idx.skippedWxgf,
            mappedAvatars: mappedAvatars,
            sizeMB: idx.sizeMB
        )
    }

    // MARK: - Build foxmemory_indexed.db

    static func buildIndexedDB(
        at root: URL,
        skipWxgf: Bool = true,
        progress: ProgressHandler? = nil
    ) throws -> ArchiveIndexResult {
        let fm = FileManager.default
        let srcDB = root.appendingPathComponent("foxmemory.db")
        let rrURL = root.appendingPathComponent("resource-report.jsonl")
        let dstDB = root.appendingPathComponent("foxmemory_indexed.db")
        guard fm.fileExists(atPath: srcDB.path) else {
            throw ArchiveIndexerError.missingArchiveDB(srcDB.path)
        }

        progress?("正在复制基础数据库 foxmemory.db ...", 0.1)
        let tmpDst = root.appendingPathComponent(".foxmemory_indexed.db.tmp")
        try? fm.removeItem(at: tmpDst)
        try fm.copyItem(at: srcDB, to: tmpDst)

        let con = try openSQLite(path: tmpDst.path, readonly: false)
        defer { sqlite3_close(con) }
        exec(con, "PRAGMA journal_mode=OFF;")
        exec(con, "PRAGMA synchronous=OFF;")
        exec(con, "DROP TABLE IF EXISTS media_index;")
        exec(con, """
            CREATE TABLE media_index (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                message_id TEXT NOT NULL,
                kind TEXT,
                rel_path TEXT,
                role TEXT,
                status TEXT,
                name TEXT
            );
            """)

        var inserted = 0
        var skippedWxgf = 0

        if fm.fileExists(atPath: rrURL.path), let content = try? String(contentsOf: rrURL, encoding: .utf8) {
            progress?("正在建立媒体文件索引 ...", 0.35)
            exec(con, "BEGIN;")
            var insertStmt: OpaquePointer?
            sqlite3_prepare_v2(con, "INSERT INTO media_index (message_id, kind, rel_path, role, status, name) VALUES (?, ?, ?, ?, ?, ?)", -1, &insertStmt, nil)
            defer { sqlite3_finalize(insertStmt) }

            for line in content.split(whereSeparator: \.isNewline) {
                guard let lineData = line.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                      let mid = (obj["message_id"].map { "\($0)" })?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !mid.isEmpty,
                      let resources = obj["resources"] as? [[String: Any]] else { continue }
                let topKind = (obj["kind"] as? String) ?? ""
                let topStatus = (obj["status"] as? String) ?? ""

                for r in resources {
                    let relPath = ((r["path"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if relPath.isEmpty { continue }
                    let rStatus = (r["status"] as? String) ?? topStatus
                    if rStatus != "available" { continue }

                    var finalRel = relPath
                    var origKind = (r["kind"] as? String) ?? topKind
                    var origRole = (r["role"] as? String) ?? ""
                    let rName = (r["name"] as? String) ?? ""

                    if relPath.lowercased().hasSuffix(".wxgf") {
                        var companion: String?
                        for ext in [".gif", ".jpg"] {
                            let cand = root.appendingPathComponent(relPath + ext)
                            if let attrs = try? fm.attributesOfItem(atPath: cand.path),
                               let sz = attrs[.size] as? Int64, sz > 0 {
                                companion = relPath + ext
                                break
                            }
                        }
                        if let comp = companion {
                            finalRel = comp
                            let lowComp = comp.replacingOccurrences(of: "\\", with: "/").lowercased()
                            if isEmojiLike(kind: origKind, role: origRole, lowerPath: lowComp) {
                                origKind = "wxgf_emoji"
                                origRole = "emoji"
                            } else {
                                origKind = (origKind.isEmpty || origKind.lowercased() == "wxgf") ? "image" : origKind
                                origRole = origRole.isEmpty ? "main" : origRole
                            }
                        } else if skipWxgf {
                            skippedWxgf += 1
                            continue
                        }
                    } else {
                        let lowRel = relPath.replacingOccurrences(of: "\\", with: "/").lowercased()
                        if isEmojiLike(kind: origKind, role: origRole, lowerPath: lowRel) {
                            origKind = lowRel.contains(".wxgf.") ? "wxgf_emoji" : "emoji"
                            origRole = "emoji"
                        }
                    }

                    if let st = insertStmt {
                        sqlite3_reset(st)
                        bindText(st, 1, mid)
                        bindText(st, 2, origKind)
                        bindText(st, 3, finalRel)
                        bindText(st, 4, origRole)
                        bindText(st, 5, rStatus)
                        bindText(st, 6, rName)
                        if sqlite3_step(st) == SQLITE_DONE {
                            inserted += 1
                        }
                    }
                }
            }
            exec(con, "COMMIT;")
        }

        exec(con, "CREATE INDEX IF NOT EXISTS idx_media_message_id ON media_index(message_id);")

        progress?("正在汇总会话列表与最后一条消息预览 ...", 0.72)
        exec(con, "DROP TABLE IF EXISTS session_meta;")
        exec(con, """
            CREATE TABLE session_meta (
                username TEXT PRIMARY KEY,
                chat_name_id INTEGER,
                table_name TEXT,
                msg_count INTEGER,
                last_local_type INTEGER,
                last_preview TEXT,
                last_ts INTEGER
            );
            """)

        var nameToId: [String: Int64] = [:]
        if tableExists(con, name: "Name2Id") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(con, "SELECT user_name, rowid FROM Name2Id", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    let u = columnText(s, 0)
                    if !u.isEmpty { nameToId[u] = sqlite3_column_int64(s, 1) }
                }
                sqlite3_finalize(s)
            }
        }

        let msgTables = Set(listTables(con, prefix: "Msg_"))
        var sessionRows: [(String, Int64)] = []
        if tableExists(con, name: "SessionTable") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(con, "SELECT username, last_timestamp FROM SessionTable", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    let u = columnText(s, 0)
                    if !u.isEmpty { sessionRows.append((u, sqlite3_column_int64(s, 1))) }
                }
                sqlite3_finalize(s)
            }
        }

        var totalMessages = 0
        var metaCount = 0
        exec(con, "BEGIN;")
        var metaStmt: OpaquePointer?
        sqlite3_prepare_v2(con, "INSERT OR REPLACE INTO session_meta (username, chat_name_id, table_name, msg_count, last_local_type, last_preview, last_ts) VALUES (?, ?, ?, ?, ?, ?, ?)", -1, &metaStmt, nil)
        defer { sqlite3_finalize(metaStmt) }

        for (username, fallbackTs) in sessionRows {
            let tname = "Msg_" + md5Hex(username)
            guard msgTables.contains(tname) else { continue }
            let cnt = Int(queryInt64(con, "SELECT COUNT(*) FROM \"\(tname)\"", params: []) ?? 0)
            totalMessages += cnt

            var ltype: Int64 = 0
            var preview = ""
            var ts = fallbackTs
            var lastStmt: OpaquePointer?
            if sqlite3_prepare_v2(con, "SELECT local_type, message_content, create_time FROM \"\(tname)\" ORDER BY create_time DESC, sort_seq DESC, local_id DESC LIMIT 1", -1, &lastStmt, nil) == SQLITE_OK, let ls = lastStmt {
                if sqlite3_step(ls) == SQLITE_ROW {
                    ltype = sqlite3_column_int64(ls, 0)
                    let content = columnText(ls, 1)
                    let lts = sqlite3_column_int64(ls, 2)
                    preview = makePreview(localType: ltype, content: content)
                    ts = lts > 0 ? lts : fallbackTs
                }
                sqlite3_finalize(ls)
            }

            if let ms = metaStmt {
                sqlite3_reset(ms)
                bindText(ms, 1, username)
                if let cid = nameToId[username] { sqlite3_bind_int64(ms, 2, cid) } else { sqlite3_bind_null(ms, 2) }
                bindText(ms, 3, tname)
                sqlite3_bind_int64(ms, 4, Int64(cnt))
                sqlite3_bind_int64(ms, 5, ltype)
                bindText(ms, 6, preview)
                sqlite3_bind_int64(ms, 7, ts)
                if sqlite3_step(ms) == SQLITE_DONE { metaCount += 1 }
            }
        }
        exec(con, "COMMIT;")
        exec(con, "PRAGMA journal_mode=DELETE;")
        exec(con, "VACUUM;")

        atomicReplace(tmp: tmpDst, dst: dstDB)
        let bytes = (try? fm.attributesOfItem(atPath: dstDB.path)[.size] as? Int64) ?? 0
        let sizeMB = (Double(bytes) / 1024.0 / 1024.0 * 100).rounded() / 100

        progress?("索引完成：\(metaCount) 个会话，\(inserted) 条媒体索引", 1.0)
        return ArchiveIndexResult(
            outputDir: root,
            format: .sqliteArchive,
            sessions: metaCount,
            messages: totalMessages,
            mediaRows: inserted,
            skippedWxgf: skippedWxgf,
            mappedAvatars: 0,
            sizeMB: sizeMB
        )
    }

    // MARK: - Incremental SQLite Merge

    static func mergeArchives(
        baseDir rawBase: URL,
        patchDir rawPatch: URL,
        skipWxgf: Bool = true,
        createBackup: Bool = true,
        progress: ProgressHandler? = nil
    ) throws -> ArchiveMergeResult {
        let fm = FileManager.default
        let base = rawBase.standardizedFileURL
        let patch = rawPatch.standardizedFileURL
        if base.path == patch.path {
            throw ArchiveIndexerError.sameDirectory
        }
        let baseDB = base.appendingPathComponent("foxmemory.db")
        let patchDB = patch.appendingPathComponent("foxmemory.db")
        guard fm.fileExists(atPath: baseDB.path) else {
            throw ArchiveIndexerError.missingArchiveDB(baseDB.path)
        }
        guard fm.fileExists(atPath: patchDB.path) else {
            throw ArchiveIndexerError.missingArchiveDB(patchDB.path)
        }

        progress?("正在准备临时工作库（不会直接改动原库）...", 0.05)
        let tmpDB = base.appendingPathComponent(".foxmemory_merge.db.tmp")
        try? fm.removeItem(at: tmpDB)
        try fm.copyItem(at: baseDB, to: tmpDB)

        let mcon = try openSQLite(path: tmpDB.path, readonly: false)
        defer { sqlite3_close(mcon) }
        exec(mcon, "PRAGMA journal_mode=OFF;")
        exec(mcon, "PRAGMA synchronous=OFF;")
        ensureBaseTables(mcon)

        let pcon = try openSQLite(path: patchDB.path, readonly: true)
        defer { sqlite3_close(pcon) }

        progress?("正在合并联系人与会话元数据...", 0.12)
        exec(mcon, "BEGIN;")

        // 1. Merge contact
        if tableExists(pcon, name: "contact") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(pcon, "SELECT username, nick_name FROM contact", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    let u = columnText(s, 0)
                    let nick = columnText(s, 1)
                    if u.isEmpty { continue }
                    if !nick.isEmpty {
                        runParam(mcon, "INSERT OR REPLACE INTO contact (username, nick_name) VALUES (?, ?)", [.text(u), .text(nick)])
                    } else {
                        runParam(mcon, "INSERT OR IGNORE INTO contact (username, nick_name) VALUES (?, ?)", [.text(u), .text(nick)])
                    }
                }
                sqlite3_finalize(s)
            }
        }

        // 2. Merge Name2Id & map patch rowid -> merged rowid
        var patchNameToId: [String: Int64] = [:]
        if tableExists(pcon, name: "Name2Id") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(pcon, "SELECT rowid, user_name FROM Name2Id", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    let rid = sqlite3_column_int64(s, 0)
                    let u = columnText(s, 1)
                    if !u.isEmpty {
                        patchNameToId[u] = rid
                        runParam(mcon, "INSERT OR IGNORE INTO Name2Id (user_name) VALUES (?)", [.text(u)])
                    }
                }
                sqlite3_finalize(s)
            }
        }
        var mergedNameToId: [String: Int64] = [:]
        do {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(mcon, "SELECT user_name, rowid FROM Name2Id", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    mergedNameToId[columnText(s, 0)] = sqlite3_column_int64(s, 1)
                }
                sqlite3_finalize(s)
            }
        }

        // 3. Patch SendInfo map
        var patchSendByCid: [Int64: Set<Int64>] = [:]
        if tableExists(pcon, name: "SendInfo") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(pcon, "SELECT chat_name_id, msg_local_id FROM SendInfo", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    let cid = sqlite3_column_int64(s, 0)
                    let lid = sqlite3_column_int64(s, 1)
                    patchSendByCid[cid, default: []].insert(lid)
                }
                sqlite3_finalize(s)
            }
        }

        var md5ToUsername: [String: String] = [:]
        for u in mergedNameToId.keys { md5ToUsername[md5Hex(u)] = u }
        for u in patchNameToId.keys { md5ToUsername[md5Hex(u)] = u }

        // 4. Merge SessionTable
        var mergedSessions: [String: (String, Int64)] = [:]
        if tableExists(mcon, name: "SessionTable") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(mcon, "SELECT username, session_title, last_timestamp FROM SessionTable", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    let u = columnText(s, 0)
                    if !u.isEmpty { mergedSessions[u] = (columnText(s, 1).isEmpty ? u : columnText(s, 1), sqlite3_column_int64(s, 2)) }
                }
                sqlite3_finalize(s)
            }
        }
        if tableExists(pcon, name: "SessionTable") {
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(pcon, "SELECT username, session_title, last_timestamp FROM SessionTable", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                while sqlite3_step(s) == SQLITE_ROW {
                    let u = columnText(s, 0)
                    if u.isEmpty { continue }
                    let pTitle = columnText(s, 1).isEmpty ? u : columnText(s, 1)
                    let pTs = sqlite3_column_int64(s, 2)
                    if let old = mergedSessions[u] {
                        let newTs = max(old.1, pTs)
                        let newTitle = (pTs >= old.1 && !pTitle.isEmpty) ? pTitle : old.0
                        mergedSessions[u] = (newTitle, newTs)
                    } else {
                        mergedSessions[u] = (pTitle, pTs)
                    }
                }
                sqlite3_finalize(s)
            }
        }
        for (u, info) in mergedSessions {
            runParam(mcon, "INSERT OR REPLACE INTO SessionTable (username, session_title, last_timestamp) VALUES (?, ?, ?)", [.text(u), .text(info.0), .int(info.1)])
        }

        // 5. Merge Msg_<md5> tables
        let patchTables = listTables(pcon, prefix: "Msg_")
        var existingTables = Set(listTables(mcon, prefix: "Msg_"))
        var newSessions = 0
        var touchedSessions = 0
        var addedMessages = 0
        var skippedMessages = 0

        for (idx, tname) in patchTables.enumerated() {
            progress?("正在去重合并消息表 (\(idx + 1)/\(max(1, patchTables.count)))...", 0.18 + 0.42 * Double(idx + 1) / Double(max(1, patchTables.count)))
            let pCols = tableColumns(pcon, tableName: tname)
            guard pCols.contains("create_time"), pCols.contains("message_content") else { continue }

            let isNewTable = !existingTables.contains(tname)
            if isNewTable {
                ensureMsgTable(mcon, tableName: tname, srcDB: pcon)
                existingTables.insert(tname)
                newSessions += 1
            }

            let bCols = tableColumns(mcon, tableName: tname)
            let bColSet = Set(bCols)
            let pColSet = Set(pCols)

            var existingSids: Set<String> = []
            var existingFps: Set<String> = []
            if !isNewTable {
                let selSid = bColSet.contains("server_id") ? "CAST(server_id AS TEXT)" : "''"
                let selType = bColSet.contains("local_type") ? "local_type" : "0"
                let selSeq = bColSet.contains("sort_seq") ? "sort_seq" : "0"
                var es: OpaquePointer?
                if sqlite3_prepare_v2(mcon, "SELECT \(selSid), \(selType), create_time, \(selSeq), message_content FROM \"\(tname)\"", -1, &es, nil) == SQLITE_OK, let s = es {
                    while sqlite3_step(s) == SQLITE_ROW {
                        let sid = columnText(s, 0)
                        if !sid.isEmpty && sid != "0" { existingSids.insert(sid) }
                        let fp = msgFingerprint(
                            localType: sqlite3_column_int64(s, 1),
                            createTime: sqlite3_column_int64(s, 2),
                            sortSeq: sqlite3_column_int64(s, 3),
                            content: columnText(s, 4)
                        )
                        existingFps.insert(fp)
                    }
                    sqlite3_finalize(s)
                }
            }

            let insertCols = pCols.filter { bColSet.contains($0) && $0 != "local_id" }
            if insertCols.isEmpty { continue }
            let selectCols = [pColSet.contains("local_id") ? "local_id" : "rowid"] + insertCols
            let quotedSelect = selectCols.map { "\"\($0)\"" }.joined(separator: ", ")
            let quotedInsert = insertCols.map { "\"\($0)\"" }.joined(separator: ", ")
            let placeholders = Array(repeating: "?", count: insertCols.count).joined(separator: ", ")

            let sidIdx = insertCols.firstIndex(of: "server_id").map { $0 + 1 }
            let typeIdx = insertCols.firstIndex(of: "local_type").map { $0 + 1 }
            let ctsIdx = insertCols.firstIndex(of: "create_time").map { $0 + 1 }
            let seqIdx = insertCols.firstIndex(of: "sort_seq").map { $0 + 1 }
            let contentIdx = insertCols.firstIndex(of: "message_content").map { $0 + 1 }

            let md5HexVal = String(tname.dropFirst(4))
            let uname = md5ToUsername[md5HexVal]
            let pCid = uname.flatMap { patchNameToId[$0] }
            let mCid = uname.flatMap { mergedNameToId[$0] }
            let sentLids = pCid.flatMap { patchSendByCid[$0] } ?? []

            var insStmt: OpaquePointer?
            sqlite3_prepare_v2(mcon, "INSERT INTO \"\(tname)\" (\(quotedInsert)) VALUES (\(placeholders))", -1, &insStmt, nil)
            defer { sqlite3_finalize(insStmt) }

            var pStmt: OpaquePointer?
            var tableAdded = 0
            var maxTs: Int64 = 0
            if sqlite3_prepare_v2(pcon, "SELECT \(quotedSelect) FROM \"\(tname)\"", -1, &pStmt, nil) == SQLITE_OK, let ps = pStmt {
                while sqlite3_step(ps) == SQLITE_ROW {
                    let pLid = sqlite3_column_int64(ps, 0)
                    let sid = sidIdx.map { columnText(ps, Int32($0)) } ?? ""
                    let ltype = typeIdx.map { sqlite3_column_int64(ps, Int32($0)) } ?? 0
                    let cts = ctsIdx.map { sqlite3_column_int64(ps, Int32($0)) } ?? 0
                    let sseq = seqIdx.map { sqlite3_column_int64(ps, Int32($0)) } ?? 0
                    let content = contentIdx.map { columnText(ps, Int32($0)) } ?? ""

                    let hasRealSid = !sid.isEmpty && sid != "0"
                    if hasRealSid && existingSids.contains(sid) {
                        skippedMessages += 1
                        continue
                    }
                    let fp = msgFingerprint(localType: ltype, createTime: cts, sortSeq: sseq, content: content)
                    if !hasRealSid && existingFps.contains(fp) {
                        skippedMessages += 1
                        continue
                    }

                    if let ist = insStmt {
                        sqlite3_reset(ist)
                        for i in 0..<insertCols.count {
                            let srcCol = Int32(i + 1)
                            let dstCol = Int32(i + 1)
                            switch sqlite3_column_type(ps, srcCol) {
                            case SQLITE_INTEGER:
                                sqlite3_bind_int64(ist, dstCol, sqlite3_column_int64(ps, srcCol))
                            case SQLITE_FLOAT:
                                sqlite3_bind_double(ist, dstCol, sqlite3_column_double(ps, srcCol))
                            case SQLITE_BLOB:
                                if let ptr = sqlite3_column_blob(ps, srcCol) {
                                    let len = sqlite3_column_bytes(ps, srcCol)
                                    sqlite3_bind_blob(ist, dstCol, ptr, len, sqliteTransient)
                                } else {
                                    sqlite3_bind_null(ist, dstCol)
                                }
                            case SQLITE_NULL:
                                sqlite3_bind_null(ist, dstCol)
                            default:
                                bindText(ist, dstCol, columnText(ps, srcCol))
                            }
                        }
                        if sqlite3_step(ist) == SQLITE_DONE {
                            let newLid = sqlite3_last_insert_rowid(mcon)
                            if sentLids.contains(pLid), let mc = mCid, newLid > 0 {
                                runParam(mcon, "INSERT OR IGNORE INTO SendInfo (chat_name_id, msg_local_id) VALUES (?, ?)", [.int(mc), .int(newLid)])
                            }
                            if hasRealSid { existingSids.insert(sid) }
                            existingFps.insert(fp)
                            if cts > maxTs { maxTs = cts }
                            tableAdded += 1
                            addedMessages += 1
                        }
                    }
                }
                sqlite3_finalize(ps)
            }

            if tableAdded > 0 {
                touchedSessions += 1
                if let u = uname, maxTs > 0, let old = mergedSessions[u], maxTs > old.1 {
                    runParam(mcon, "UPDATE SessionTable SET last_timestamp = ? WHERE username = ?", [.int(maxTs), .text(u)])
                }
            }
        }

        exec(mcon, "COMMIT;")
        exec(mcon, "PRAGMA journal_mode=DELETE;")

        // 6. Backup & swap
        var backupPath: String?
        if createBackup {
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyyMMdd_HHmmss"
            let bak = base.appendingPathComponent("foxmemory.db.bak_\(fmt.string(from: Date()))")
            try? fm.copyItem(at: baseDB, to: bak)
            backupPath = bak.path
        }
        atomicReplace(tmp: tmpDB, dst: baseDB)

        // 7. Merge media dirs
        progress?("正在增量复制新增媒体文件...", 0.65)
        let (copiedMedia, skippedMedia) = mergeMediaDirs(baseDir: base, patchDir: patch, skipWxgf: skipWxgf)

        // 8. Merge resource-report.jsonl
        progress?("正在合并媒体索引清单 resource-report.jsonl ...", 0.74)
        let addedRR = mergeResourceReport(baseDir: base, patchDir: patch)

        // 9. Rebuild foxmemory_indexed.db
        let idx = try buildIndexedDB(at: base, skipWxgf: skipWxgf) { msg, frac in
            progress?(msg, 0.78 + frac * 0.19)
        }

        writeSyncManifest(
            in: base,
            sourceType: "foxmemory_archive_merged",
            sourcePath: patch.path,
            extra: [
                "sessions": idx.sessions,
                "media_rows": idx.mediaRows,
                "added_messages": addedMessages,
                "skipped_messages": skippedMessages,
                "copied_media": copiedMedia,
                "backup_path": backupPath ?? ""
            ]
        )
        progress?("合并完成：新增 \(addedMessages) 条消息、\(copiedMedia) 个媒体（跳过重复 \(skippedMessages) 条）", 1.0)
        return ArchiveMergeResult(
            baseDir: base,
            patchDir: patch,
            newSessions: newSessions,
            touchedSessions: touchedSessions,
            addedMessages: addedMessages,
            skippedMessages: skippedMessages,
            copiedMedia: copiedMedia,
            skippedMedia: skippedMedia,
            addedResourceLines: addedRR,
            backupPath: backupPath,
            indexResult: idx
        )
    }

    // MARK: - Media & Resource Report Merge

    private static func mergeMediaDirs(baseDir: URL, patchDir: URL, skipWxgf: Bool) -> (Int, Int) {
        let fm = FileManager.default
        var copied = 0
        var skipped = 0

        func copyTree(srcRoot: URL, dstRoot: URL) {
            guard fm.fileExists(atPath: srcRoot.path) else { return }
            guard let enumerator = fm.enumerator(at: srcRoot, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey], options: [.skipsHiddenFiles]) else { return }
            for case let srcURL as URL in enumerator {
                let rv = try? srcURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                guard rv?.isRegularFile == true else { continue }
                let fn = srcURL.lastPathComponent
                if fn.hasPrefix(".") || fn.hasSuffix(".tmp") || fn.hasSuffix(".part") { continue }
                if skipWxgf && fn.lowercased().hasSuffix(".wxgf") {
                    skipped += 1
                    continue
                }
                let rel = srcURL.path.replacingOccurrences(of: srcRoot.path + "/", with: "")
                let dstURL = dstRoot.appendingPathComponent(rel)
                let srcSize = rv?.fileSize ?? 0
                if let dAttrs = try? fm.attributesOfItem(atPath: dstURL.path),
                   let dstSize = dAttrs[.size] as? Int, dstSize == srcSize {
                    skipped += 1
                    continue
                }
                do {
                    try fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                    if fm.fileExists(atPath: dstURL.path) { try? fm.removeItem(at: dstURL) }
                    try fm.copyItem(at: srcURL, to: dstURL)
                    copied += 1
                } catch {
                    continue
                }
            }
        }

        for sub in ["media", "media-extra", "avatars"] {
            copyTree(srcRoot: patchDir.appendingPathComponent(sub), dstRoot: baseDir.appendingPathComponent(sub))
        }
        // Also support WeFlow per-session subdirs
        if let children = try? fm.contentsOfDirectory(at: patchDir, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]) {
            for child in children {
                let isDir = (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if !isDir || ["media", "media-extra", "avatars"].contains(child.lastPathComponent) { continue }
                for sub in ["media", "media-extra", "avatars"] {
                    let s = child.appendingPathComponent(sub)
                    if fm.fileExists(atPath: s.path) {
                        copyTree(srcRoot: s, dstRoot: baseDir.appendingPathComponent(child.lastPathComponent).appendingPathComponent(sub))
                    }
                }
            }
        }
        return (copied, skipped)
    }

    private static func mergeResourceReport(baseDir: URL, patchDir: URL) -> Int {
        let fm = FileManager.default
        let patchRR = patchDir.appendingPathComponent("resource-report.jsonl")
        guard fm.fileExists(atPath: patchRR.path),
              let patchText = try? String(contentsOf: patchRR, encoding: .utf8) else { return 0 }

        let baseRR = baseDir.appendingPathComponent("resource-report.jsonl")
        var seen: Set<String> = []
        if let existing = try? String(contentsOf: baseRR, encoding: .utf8) {
            for line in existing.split(whereSeparator: \.isNewline) {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { seen.insert(resourceLineKey(trimmed)) }
            }
        }

        var newLines: [String] = []
        for line in patchText.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { continue }
            let key = resourceLineKey(trimmed)
            if seen.insert(key).inserted {
                newLines.append(trimmed)
            }
        }
        guard !newLines.isEmpty else { return 0 }
        let payload = (newLines.joined(separator: "\n") + "\n").data(using: .utf8) ?? Data()
        if fm.fileExists(atPath: baseRR.path), let fh = try? FileHandle(forWritingTo: baseRR) {
            fh.seekToEndOfFile()
            fh.write(payload)
            try? fh.close()
        } else {
            try? payload.write(to: baseRR)
        }
        return newLines.count
    }

    private static func resourceLineKey(_ line: String) -> String {
        if let data = line.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let mid = obj["message_id"].map({ "\($0)" })?.trimmingCharacters(in: .whitespaces),
           !mid.isEmpty {
            let firstPath = ((obj["resources"] as? [[String: Any]])?.first?["path"] as? String) ?? ""
            return "\(mid)|\(firstPath)"
        }
        return "h:\(sha1Hex(line))"
    }

    private static func writeSyncManifest(in dir: URL, sourceType: String, sourcePath: String, extra: [String: Any]) {
        let fm = FileManager.default
        var filesInfo: [String: Any] = [:]
        var totalBytes: Int64 = 0
        for name in ["foxmemory_indexed.db", "foxmemory.db", "resource-report.jsonl"] {
            let fp = dir.appendingPathComponent(name)
            if let attrs = try? fm.attributesOfItem(atPath: fp.path) {
                let sz = (attrs[.size] as? Int64) ?? 0
                let mt = Int((attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0)
                filesInfo[name] = ["size": sz, "mtime": mt]
                totalBytes += sz
            }
        }
        var manifest: [String: Any] = [
            "schema": "foxmemory-sync-v1",
            "bundle_id": "com.ming.foxmemory",
            "updated_at": Int(Date().timeIntervalSince1970),
            "source_type": sourceType,
            "source_path": sourcePath,
            "files": filesInfo,
            "total_bytes": totalBytes
        ]
        for (k, v) in extra { manifest[k] = v }
        if let data = try? JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: dir.appendingPathComponent("sync_manifest.json"))
        }
    }

    // MARK: - Helpers

    private enum SQLParam {
        case text(String)
        case int(Int64)
    }

    private static func openSQLite(path: String, readonly: Bool) throws -> OpaquePointer {
        var db: OpaquePointer?
        let flags = readonly ? SQLITE_OPEN_READONLY : (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
        let rc = sqlite3_open_v2(path, &db, flags, nil)
        guard rc == SQLITE_OK, let opened = db else {
            let msg = db.map { String(cString: sqlite3_errmsg($0)) } ?? "rc=\(rc)"
            if let db { sqlite3_close(db) }
            throw ArchiveIndexerError.sqliteOpenFailed(msg)
        }
        return opened
    }

    private static func exec(_ db: OpaquePointer, _ sql: String) {
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private static func executeScript(_ db: OpaquePointer, _ sql: String) {
        if sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK { return }
        var buf = ""
        for line in sql.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.uppercased() == "BEGIN;" || trimmed.uppercased() == "COMMIT;" { continue }
            buf.append(contentsOf: line)
            buf.append("\n")
            if trimmed.hasSuffix(";") {
                sqlite3_exec(db, buf, nil, nil, nil)
                buf.removeAll(keepingCapacity: true)
            }
        }
    }

    private static func runParam(_ db: OpaquePointer, _ sql: String, _ params: [SQLParam]) {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return }
        defer { sqlite3_finalize(s) }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .text(let str): bindText(s, idx, str)
            case .int(let v): sqlite3_bind_int64(s, idx, v)
            }
        }
        sqlite3_step(s)
    }

    private static func bindText(_ stmt: OpaquePointer, _ idx: Int32, _ str: String) {
        _ = str.withCString { ptr in
            sqlite3_bind_text(stmt, idx, ptr, -1, sqliteTransient)
        }
    }

    private static func columnText(_ stmt: OpaquePointer, _ idx: Int32) -> String {
        guard let cstr = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: cstr)
    }

    private static func queryInt64(_ db: OpaquePointer, _ sql: String, params: [SQLParam]) -> Int64? {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return nil }
        defer { sqlite3_finalize(s) }
        for (i, p) in params.enumerated() {
            let idx = Int32(i + 1)
            switch p {
            case .text(let str): bindText(s, idx, str)
            case .int(let v): sqlite3_bind_int64(s, idx, v)
            }
        }
        return sqlite3_step(s) == SQLITE_ROW ? sqlite3_column_int64(s, 0) : nil
    }

    private static func tableExists(_ db: OpaquePointer, name: String) -> Bool {
        (queryInt64(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1", params: [.text(name)]) ?? 0) == 1
    }

    private static func listTables(_ db: OpaquePointer, prefix: String) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT name FROM sqlite_master WHERE type='table' AND name LIKE ?", -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return [] }
        defer { sqlite3_finalize(s) }
        bindText(s, 1, prefix + "%")
        var out: [String] = []
        while sqlite3_step(s) == SQLITE_ROW {
            let n = columnText(s, 0)
            if !n.isEmpty { out.append(n) }
        }
        return out
    }

    private static func tableColumns(_ db: OpaquePointer, tableName: String) -> [String] {
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\"\(tableName)\")", -1, &stmt, nil) == SQLITE_OK, let s = stmt else { return [] }
        defer { sqlite3_finalize(s) }
        var cols: [String] = []
        while sqlite3_step(s) == SQLITE_ROW {
            let n = columnText(s, 1)
            if !n.isEmpty { cols.append(n) }
        }
        return cols
    }

    private static func ensureBaseTables(_ db: OpaquePointer) {
        exec(db, "CREATE TABLE IF NOT EXISTS contact (username TEXT PRIMARY KEY, nick_name TEXT);")
        exec(db, "CREATE TABLE IF NOT EXISTS SessionTable (username TEXT PRIMARY KEY, session_title TEXT, last_timestamp INTEGER);")
        exec(db, "CREATE TABLE IF NOT EXISTS Name2Id (user_name TEXT NOT NULL UNIQUE);")
        exec(db, "CREATE TABLE IF NOT EXISTS SendInfo (chat_name_id INTEGER NOT NULL, msg_local_id INTEGER NOT NULL, PRIMARY KEY (chat_name_id, msg_local_id));")
    }

    private static func createMsgTable(_ db: OpaquePointer, tableName: String) {
        exec(db, """
            CREATE TABLE IF NOT EXISTS "\(tableName)" (
                local_id INTEGER PRIMARY KEY AUTOINCREMENT,
                server_id TEXT,
                local_type INTEGER,
                sort_seq INTEGER,
                real_sender_id INTEGER,
                create_time INTEGER,
                message_content TEXT,
                compress_content BLOB
            );
            """)
    }

    private static func ensureMsgTable(_ db: OpaquePointer, tableName: String, srcDB: OpaquePointer) {
        if tableExists(db, name: tableName) { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(srcDB, "SELECT sql FROM sqlite_master WHERE type='table' AND name=?", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
            bindText(s, 1, tableName)
            if sqlite3_step(s) == SQLITE_ROW {
                let ddl = columnText(s, 0)
                if !ddl.isEmpty {
                    exec(db, ddl)
                    sqlite3_finalize(s)
                    return
                }
            }
            sqlite3_finalize(s)
        }
        createMsgTable(db, tableName: tableName)
    }

    private static func isEmojiLike(kind: String, role: String, lowerPath: String) -> Bool {
        if emojiKinds.contains(kind.lowercased()) || emojiKinds.contains(role.lowercased()) {
            return true
        }
        return emojiHints.contains { lowerPath.contains($0) }
    }

    private static func normalizeKind(_ rawKind: String?, localType: Int64, relPath: String) -> String {
        let k = (rawKind ?? "").trimmingCharacters(in: .whitespaces).lowercased()
        let low = relPath.replacingOccurrences(of: "\\", with: "/").lowercased()
        if localType == 47 || isEmojiLike(kind: k, role: k, lowerPath: low) { return "emoji" }
        if ["image", "video", "voice", "file"].contains(k) { return k }
        if localType == 3 { return "image" }
        if localType == 34 { return "voice" }
        if localType == 43 { return "video" }
        return "file"
    }

    private static func makePreview(localType: Int64, content: String) -> String {
        switch localType {
        case 3: return "[图片]"
        case 34: return "[语音]"
        case 43: return "[视频]"
        case 47: return "[动画表情]"
        case 10000: return "[系统消息]"
        default:
            let t = content.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
            return t.isEmpty ? "[消息]" : String(t.prefix(80))
        }
    }

    private static func msgFingerprint(localType: Int64, createTime: Int64, sortSeq: Int64, content: String) -> String {
        "\(localType)|\(createTime)|\(sortSeq)|\(sha1Hex(content))"
    }

    private static func md5Hex(_ input: String) -> String {
        let digest = Insecure.MD5.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func sha1Hex(_ input: String) -> String {
        let digest = Insecure.SHA1.hash(data: Data(input.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func writeResourceLine(handle: FileHandle, messageId: String, kind: String, relPath: String, name: String) {
        let obj: [String: Any] = [
            "message_id": messageId,
            "kind": kind,
            "status": "available",
            "resources": [
                [
                    "kind": kind,
                    "path": relPath,
                    "role": kind,
                    "status": "available",
                    "name": name
                ]
            ]
        ]
        if let data = try? JSONSerialization.data(withJSONObject: obj),
           let nl = "\n".data(using: .utf8) {
            handle.write(data)
            handle.write(nl)
        }
    }

    private static func atomicReplace(tmp: URL, dst: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: dst.path) {
            _ = try? fm.replaceItemAt(dst, withItemAt: tmp)
        } else {
            try? fm.moveItem(at: tmp, to: dst)
        }
    }
}

// MARK: - iOS 设置页 UI 组件

struct ArchiveIndexMergeSectionView: View {
    @EnvironmentObject private var db: DatabaseManager
    var onMessage: (String) -> Void

    @State private var showIndexPicker = false
    @State private var showBasePicker = false
    @State private var showPatchPicker = false

    @State private var baseURL: URL?
    @State private var patchURL: URL?
    @State private var isBusy = false
    @State private var progressMessage = ""
    @State private var progressValue = 0.0
    @State private var statusSummary: String?
    @State private var errorMessage: String?
    @State private var skipWxgf = true
    @State private var createBackup = true

    var body: some View {
        DisclosureGroup("本地索引与增量合并") {
            VStack(alignment: .leading, spacing: 10) {
                Toggle("跳过未转换的 .wxgf 原始文件", isOn: $skipWxgf)
                    .disabled(isBusy)

                Button {
                    showIndexPicker = true
                } label: {
                    Label("选择并索引聊天记录包（SQLite / SQL）", systemImage: "folder.badge.gearshape")
                }
                .disabled(isBusy)

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("增量合并 SQLite 归档")
                        .font(.subheadline.weight(.semibold))

                    HStack {
                        Button(baseURL == nil ? "选择主归档目录" : "主归档：\(baseURL!.lastPathComponent)") {
                            showBasePicker = true
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(isBusy)

                        Button(patchURL == nil ? "选择增量归档目录" : "增量：\(patchURL!.lastPathComponent)") {
                            showPatchPicker = true
                        }
                        .buttonStyle(.bordered)
                        .font(.caption)
                        .disabled(isBusy)
                    }

                    Toggle("合并前自动备份原 foxmemory.db", isOn: $createBackup)
                        .font(.caption)
                        .disabled(isBusy)

                    Button {
                        runMerge()
                    } label: {
                        Label("开始增量合并", systemImage: "arrow.triangle.merge")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(isBusy || baseURL == nil || patchURL == nil)
                }

                if isBusy {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: progressValue)
                        Text(progressMessage)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } else if let statusSummary {
                    Text(statusSummary)
                        .font(.caption)
                        .foregroundColor(.green)
                } else if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundColor(.red)
                }

                Text("可直接导入 SQLite（foxmemory.db）或批量 .sql 导出包，在本地生成 foxmemory.db、foxmemory_indexed.db、resource-report.jsonl 与 sync_manifest.json。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            .padding(.vertical, 6)
        }
        .fileImporter(isPresented: $showIndexPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                runIndex(url: url)
            }
        }
        .fileImporter(isPresented: $showBasePicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                baseURL = url
            }
        }
        .fileImporter(isPresented: $showPatchPicker, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            if case .success(let urls) = result, let url = urls.first {
                patchURL = url
            }
        }
    }

    private func runIndex(url: URL) {
        isBusy = true
        statusSummary = nil
        errorMessage = nil
        progressValue = 0.02
        progressMessage = "正在读取所选目录..."
        let skip = skipWxgf

        DispatchQueue.global(qos: .userInitiated).async {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let res = try ArchiveIndexer.indexArchive(at: url, skipWxgf: skip) { msg, frac in
                    DispatchQueue.main.async {
                        progressMessage = msg
                        progressValue = frac
                    }
                }
                DispatchQueue.main.async {
                    isBusy = false
                    let text = "索引完成（SQLite）：\(res.sessions) 个会话，\(res.messages) 条消息，\(res.mediaRows) 条媒体索引（\(res.sizeMB) MB）"
                    statusSummary = text
                    onMessage(text)
                    db.reloadDatabase()
                }
            } catch {
                DispatchQueue.main.async {
                    isBusy = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func runMerge() {
        guard let base = baseURL, let patch = patchURL else { return }
        isBusy = true
        statusSummary = nil
        errorMessage = nil
        progressValue = 0.02
        progressMessage = "正在初始化合并任务..."
        let skip = skipWxgf
        let backup = createBackup

        DispatchQueue.global(qos: .userInitiated).async {
            let scopedBase = base.startAccessingSecurityScopedResource()
            let scopedPatch = patch.startAccessingSecurityScopedResource()
            defer {
                if scopedBase { base.stopAccessingSecurityScopedResource() }
                if scopedPatch { patch.stopAccessingSecurityScopedResource() }
            }
            do {
                let res = try ArchiveIndexer.mergeArchives(baseDir: base, patchDir: patch, skipWxgf: skip, createBackup: backup) { msg, frac in
                    DispatchQueue.main.async {
                        progressMessage = msg
                        progressValue = frac
                    }
                }
                DispatchQueue.main.async {
                    isBusy = false
                    let text = "合并完成：新增 \(res.addedMessages) 条消息、\(res.copiedMedia) 个媒体，跳过重复 \(res.skippedMessages) 条"
                    statusSummary = text
                    onMessage(text)
                    db.reloadDatabase()
                }
            } catch {
                DispatchQueue.main.async {
                    isBusy = false
                    errorMessage = error.localizedDescription
                }
            }
        }
    }
}
