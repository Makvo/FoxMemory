import Foundation
import SQLite3
import Combine

private let MEMORY_SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

struct MemoryChunkResult {
    let chunkId: Int64
    let sessionId: String
    let sessionTitle: String
    let dateKey: String
    let startTime: Int64
    let endTime: Int64
    let firstLocalId: Int64
    let score: Double
    let text: String
}

struct MemorySearchOutput {
    let answerHint: String?
    let suggestedDateKeys: [String]
    let contextSnippets: [String]
    let matchedHits: [GlobalSearchHit]
    let usedVectorSearch: Bool
    let usedStructuredQuery: Bool
}

/// Manages a standalone local SQLite memory index (conversation chunks, structured special events,
/// and optional GGUF semantic embeddings) per account so natural-language Q&A understands full
/// conversation context without touching the original archive database.
final class MemoryIndexManager: ObservableObject {
    static let shared = MemoryIndexManager()

    @Published var isIndexing: Bool = false
    @Published var progress: Double = 0
    @Published var statusText: String = "尚未建立记忆索引"
    @Published var chunkCount: Int = 0
    @Published var specialEventCount: Int = 0
    @Published var embeddedChunkCount: Int = 0
    @Published var lastIndexedAt: Date?

    private let queue = DispatchQueue(label: "com.ming.foxmemory.memoryindex", qos: .utility)
    private var dbHandle: OpaquePointer?
    private var openedAccountId: String = ""
    private var activeTask: Task<Void, Never>?

    private init() {}

    // MARK: - Paths & SQLite Lifecycle

    private func sanitizedAccountId(_ accountId: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = accountId.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned)
        return str.isEmpty ? "default" : str
    }

    private func indexURL(for accountId: String) -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        let dir = base.appendingPathComponent("FoxMemoryIndex", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("memory_index_\(sanitizedAccountId(accountId)).sqlite")
    }

    private func ensureOpenOnQueue(accountId: String) -> OpaquePointer? {
        let key = sanitizedAccountId(accountId)
        if let existing = dbHandle, openedAccountId == key {
            return existing
        }
        if let existing = dbHandle {
            sqlite3_close(existing)
            dbHandle = nil
            openedAccountId = ""
        }
        let url = indexURL(for: key)
        var handle: OpaquePointer?
        if sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nil) != SQLITE_OK {
            if let handle { sqlite3_close(handle) }
            return nil
        }
        exec(handle, "PRAGMA journal_mode=WAL;")
        exec(handle, "PRAGMA synchronous=NORMAL;")
        exec(handle, """
            CREATE TABLE IF NOT EXISTS meta (
                key TEXT PRIMARY KEY,
                value TEXT
            );
            CREATE TABLE IF NOT EXISTS chunks (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                session_id TEXT NOT NULL,
                session_title TEXT NOT NULL,
                table_name TEXT NOT NULL,
                date_key TEXT NOT NULL,
                start_time INTEGER NOT NULL,
                end_time INTEGER NOT NULL,
                first_local_id INTEGER NOT NULL,
                last_local_id INTEGER NOT NULL,
                msg_count INTEGER NOT NULL,
                text TEXT NOT NULL,
                keywords_norm TEXT NOT NULL,
                has_special INTEGER NOT NULL DEFAULT 0,
                embedding BLOB
            );
            CREATE INDEX IF NOT EXISTS idx_chunks_session ON chunks(session_id);
            CREATE INDEX IF NOT EXISTS idx_chunks_date ON chunks(date_key);
            CREATE INDEX IF NOT EXISTS idx_chunks_time ON chunks(end_time DESC);
            CREATE TABLE IF NOT EXISTS special_events (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                session_id TEXT NOT NULL,
                session_title TEXT NOT NULL,
                date_key TEXT NOT NULL,
                create_time INTEGER NOT NULL,
                local_id INTEGER NOT NULL,
                kind TEXT NOT NULL,
                amount_cents INTEGER,
                is_from_me INTEGER NOT NULL,
                title TEXT NOT NULL,
                summary TEXT NOT NULL
            );
            CREATE INDEX IF NOT EXISTS idx_special_kind ON special_events(kind);
            CREATE INDEX IF NOT EXISTS idx_special_date ON special_events(date_key);
            CREATE INDEX IF NOT EXISTS idx_special_time ON special_events(create_time DESC);
        """)
        dbHandle = handle
        openedAccountId = key
        return handle
    }

    private func exec(_ handle: OpaquePointer?, _ sql: String) {
        guard let handle else { return }
        sqlite3_exec(handle, sql, nil, nil, nil)
    }

    private func getMeta(_ handle: OpaquePointer?, key: String) -> String? {
        guard let handle else { return nil }
        var stmt: OpaquePointer?
        var out: String?
        if sqlite3_prepare_v2(handle, "SELECT value FROM meta WHERE key = ? LIMIT 1", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (key as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
            if sqlite3_step(stmt) == SQLITE_ROW, let c = sqlite3_column_text(stmt, 0) {
                out = String(cString: c)
            }
        }
        sqlite3_finalize(stmt)
        return out
    }

    private func setMeta(_ handle: OpaquePointer?, key: String, value: String) {
        guard let handle else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, "INSERT OR REPLACE INTO meta(key, value) VALUES(?, ?)", -1, &stmt, nil) == SQLITE_OK {
            sqlite3_bind_text(stmt, 1, (key as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
            sqlite3_bind_text(stmt, 2, (value as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
            sqlite3_step(stmt)
        }
        sqlite3_finalize(stmt)
    }

    private func columnText(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: c)
    }

    // MARK: - Stats Refresh

    func refreshStats(accountId: String) {
        queue.async { [weak self] in
            guard let self, let handle = self.ensureOpenOnQueue(accountId: accountId) else { return }
            let chunks = self.scalarInt(handle, "SELECT COUNT(*) FROM chunks")
            let specials = self.scalarInt(handle, "SELECT COUNT(*) FROM special_events")
            let embedded = self.scalarInt(handle, "SELECT COUNT(*) FROM chunks WHERE embedding IS NOT NULL")
            let tsStr = self.getMeta(handle, key: "last_indexed_at")
            let lastDate = tsStr.flatMap { Double($0) }.map { Date(timeIntervalSince1970: $0) }
            DispatchQueue.main.async {
                self.chunkCount = chunks
                self.specialEventCount = specials
                self.embeddedChunkCount = embedded
                self.lastIndexedAt = lastDate
                if !self.isIndexing {
                    if chunks > 0 {
                        let vecLabel = embedded > 0 ? "（含 \(embedded) 段语义向量）" : ""
                        self.statusText = "已建立 \(chunks) 段对话记忆\(vecLabel)"
                    } else {
                        self.statusText = "尚未建立记忆索引"
                    }
                }
            }
        }
    }

    private func scalarInt(_ handle: OpaquePointer?, _ sql: String) -> Int {
        guard let handle else { return 0 }
        var stmt: OpaquePointer?
        var out = 0
        if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK {
            if sqlite3_step(stmt) == SQLITE_ROW {
                out = Int(sqlite3_column_int64(stmt, 0))
            }
        }
        sqlite3_finalize(stmt)
        return out
    }

    // MARK: - Indexing (Incremental & Rebuild)

    func cancelIndexing() {
        activeTask?.cancel()
        activeTask = nil
    }

    func rebuildIndex(db: DatabaseManager, embeddingModelURL: URL? = nil) {
        cancelIndexing()
        let accountId = db.activeAccountId
        queue.sync {
            if let handle = self.ensureOpenOnQueue(accountId: accountId) {
                self.exec(handle, "DELETE FROM chunks; DELETE FROM special_events; DELETE FROM meta;")
            }
        }
        startIncrementalIndex(db: db, embeddingModelURL: embeddingModelURL)
    }

    func startIncrementalIndex(db: DatabaseManager, embeddingModelURL: URL? = nil) {
        guard !isIndexing else { return }
        let accountId = db.activeAccountId
        let sessionsSnapshot = db.sessions.filter { $0.messageCount > 0 }
        guard !sessionsSnapshot.isEmpty else {
            DispatchQueue.main.async {
                self.statusText = "当前账号暂无可索引的聊天记录"
            }
            return
        }

        DispatchQueue.main.async {
            self.isIndexing = true
            self.progress = 0
            self.statusText = "正在整理对话段落…"
        }

        activeTask = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            let dayFmt = DateFormatter()
            dayFmt.dateFormat = "yyyy-MM-dd"
            dayFmt.locale = Locale(identifier: "zh_CN")
            dayFmt.timeZone = .current

            let timeFmt = DateFormatter()
            timeFmt.dateFormat = "HH:mm"
            timeFmt.locale = Locale(identifier: "zh_CN")
            timeFmt.timeZone = .current

            let total = sessionsSnapshot.count
            var addedChunks = 0
            var addedSpecials = 0

            for (idx, session) in sessionsSnapshot.enumerated() {
                if Task.isCancelled { break }
                let cursorKey = "cursor:\(session.id)"
                let afterLocalId: Int64 = await withCheckedContinuation { cont in
                    self.queue.async {
                        let handle = self.ensureOpenOnQueue(accountId: accountId)
                        let val = self.getMeta(handle, key: cursorKey).flatMap { Int64($0) } ?? 0
                        cont.resume(returning: val)
                    }
                }

                let messages = await db.fetchMessagesForIndexing(session: session, afterLocalId: afterLocalId, limit: 25000)
                if !messages.isEmpty {
                    let (chunks, specials, maxLocalId) = self.buildChunksAndSpecials(
                        session: session,
                        messages: messages,
                        dayFmt: dayFmt,
                        timeFmt: timeFmt
                    )
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        self.queue.async {
                            if let handle = self.ensureOpenOnQueue(accountId: accountId) {
                                self.exec(handle, "BEGIN TRANSACTION;")
                                self.insertChunks(handle, chunks: chunks)
                                self.insertSpecialEvents(handle, events: specials)
                                self.setMeta(handle, key: cursorKey, value: String(maxLocalId))
                                self.exec(handle, "COMMIT;")
                            }
                            cont.resume()
                        }
                    }
                    addedChunks += chunks.count
                    addedSpecials += specials.count
                }

                let p = Double(idx + 1) / Double(max(1, total)) * (embeddingModelURL == nil ? 1.0 : 0.65)
                await MainActor.run {
                    self.progress = p
                    self.statusText = "正在整理记忆段落（\(idx + 1)/\(total)）…"
                }
            }

            // Optional Stage 2: Compute semantic embeddings for chunks missing vectors
            if !Task.isCancelled, let embURL = embeddingModelURL, FileManager.default.fileExists(atPath: embURL.path), LlamaBridge.isAvailable() {
                let modelName = embURL.lastPathComponent
                let savedModel = await withCheckedContinuation { (cont: CheckedContinuation<String?, Never>) in
                    self.queue.async {
                        let handle = self.ensureOpenOnQueue(accountId: accountId)
                        cont.resume(returning: self.getMeta(handle, key: "embed_model"))
                    }
                }
                if savedModel != modelName {
                    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                        self.queue.async {
                            if let handle = self.ensureOpenOnQueue(accountId: accountId) {
                                self.exec(handle, "UPDATE chunks SET embedding = NULL;")
                                self.setMeta(handle, key: "embed_model", value: modelName)
                            }
                            cont.resume()
                        }
                    }
                }

                let pending: [(Int64, String)] = await withCheckedContinuation { cont in
                    self.queue.async {
                        guard let handle = self.ensureOpenOnQueue(accountId: accountId) else {
                            cont.resume(returning: [])
                            return
                        }
                        var items: [(Int64, String)] = []
                        var stmt: OpaquePointer?
                        if sqlite3_prepare_v2(handle, "SELECT id, text FROM chunks WHERE embedding IS NULL ORDER BY end_time DESC LIMIT 1200", -1, &stmt, nil) == SQLITE_OK {
                            while sqlite3_step(stmt) == SQLITE_ROW {
                                let id = sqlite3_column_int64(stmt, 0)
                                let txt = self.columnText(stmt, 1)
                                items.append((id, txt))
                            }
                        }
                        sqlite3_finalize(stmt)
                        cont.resume(returning: items)
                    }
                }

                if !pending.isEmpty {
                    let pTotal = pending.count
                    for (i, item) in pending.enumerated() {
                        if Task.isCancelled { break }
                        let snippet = String(item.1.prefix(480))
                        if let vec = try? LlamaBridge.embedText(withModelPath: embURL.path, text: snippet) {
                            let floats = vec.map { $0.floatValue }
                            let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
                            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                                self.queue.async {
                                    if let handle = self.ensureOpenOnQueue(accountId: accountId) {
                                        var stmt: OpaquePointer?
                                        if sqlite3_prepare_v2(handle, "UPDATE chunks SET embedding = ? WHERE id = ?", -1, &stmt, nil) == SQLITE_OK {
                                            data.withUnsafeBytes { ptr in
                                                if let base = ptr.baseAddress {
                                                    sqlite3_bind_blob(stmt, 1, base, Int32(data.count), MEMORY_SQLITE_TRANSIENT)
                                                }
                                            }
                                            sqlite3_bind_int64(stmt, 2, item.0)
                                            sqlite3_step(stmt)
                                        }
                                        sqlite3_finalize(stmt)
                                    }
                                    cont.resume()
                                }
                            }
                        }
                        if i % 8 == 0 || i == pTotal - 1 {
                            let p = 0.65 + (Double(i + 1) / Double(max(1, pTotal))) * 0.35
                            await MainActor.run {
                                self.progress = p
                                self.statusText = "正在生成语义向量（\(i + 1)/\(pTotal)）…"
                            }
                        }
                    }
                }
            }

            let nowTs = Date().timeIntervalSince1970
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                self.queue.async {
                    if let handle = self.ensureOpenOnQueue(accountId: accountId) {
                        self.setMeta(handle, key: "last_indexed_at", value: String(nowTs))
                    }
                    cont.resume()
                }
            }

            await MainActor.run {
                self.isIndexing = false
                self.progress = 1.0
                self.activeTask = nil
                self.refreshStats(accountId: accountId)
                if addedChunks > 0 || addedSpecials > 0 {
                    self.statusText = "记忆索引已更新（+\(addedChunks) 段对话）"
                }
            }
        }
    }

    // MARK: - Chunking & Special Event Extraction

    private struct PendingChunk {
        let sessionId: String
        let sessionTitle: String
        let tableName: String
        let dateKey: String
        let startTime: Int64
        let endTime: Int64
        let firstLocalId: Int64
        let lastLocalId: Int64
        let msgCount: Int
        let text: String
        let keywordsNorm: String
        let hasSpecial: Int
    }

    private struct PendingSpecial {
        let sessionId: String
        let sessionTitle: String
        let dateKey: String
        let createTime: Int64
        let localId: Int64
        let kind: String
        let amountCents: Int64?
        let isFromMe: Int
        let title: String
        let summary: String
    }

    private func buildChunksAndSpecials(
        session: ChatSession,
        messages: [ChatMessage],
        dayFmt: DateFormatter,
        timeFmt: DateFormatter
    ) -> ([PendingChunk], [PendingSpecial], Int64) {
        var chunks: [PendingChunk] = []
        var specials: [PendingSpecial] = []
        var maxLocalId: Int64 = 0

        var bufferLines: [String] = []
        var bufChars = 0
        var bufStartTs: Int64 = 0
        var bufEndTs: Int64 = 0
        var bufFirstId: Int64 = 0
        var bufLastId: Int64 = 0
        var bufDateKey = ""
        var bufHasSpecial = 0

        func flush() {
            guard !bufferLines.isEmpty else { return }
            let body = bufferLines.joined(separator: "\n")
            let header = "[\(bufDateKey) · \(session.title)]"
            let full = "\(header)\n\(body)"
            chunks.append(PendingChunk(
                sessionId: session.id,
                sessionTitle: session.title,
                tableName: session.tableName,
                dateKey: bufDateKey,
                startTime: bufStartTs,
                endTime: bufEndTs,
                firstLocalId: bufFirstId,
                lastLocalId: bufLastId,
                msgCount: bufferLines.count,
                text: full,
                keywordsNorm: full.lowercased(),
                hasSpecial: bufHasSpecial
            ))
            bufferLines.removeAll(keepingCapacity: true)
            bufChars = 0
            bufHasSpecial = 0
        }

        for msg in messages {
            if msg.localId > maxLocalId { maxLocalId = msg.localId }
            let date = Date(timeIntervalSince1970: TimeInterval(msg.createTime))
            let dateKey = dayFmt.string(from: date)
            let timeStr = timeFmt.string(from: date)

            // Skip raw binary / empty system noise
            let preview = SpecialMessageParser.searchPreviewText(for: msg.content)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            var isSpecial = false
            if let sp = extractSpecialEvent(session: session, msg: msg, dateKey: dateKey, preview: preview) {
                specials.append(sp)
                isSpecial = true
            }

            let display: String
            if !preview.isEmpty {
                display = preview
            } else if msg.kind == .text {
                display = msg.content.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                display = ""
            }
            if display.isEmpty { continue }

            // Flush when session day changes, gap > 10 min, >= 10 messages, or >= 850 chars
            if !bufferLines.isEmpty {
                let gap = msg.createTime - bufEndTs
                if dateKey != bufDateKey || gap > 600 || bufferLines.count >= 10 || bufChars + display.count > 850 {
                    flush()
                }
            }

            if bufferLines.isEmpty {
                bufStartTs = msg.createTime
                bufFirstId = msg.localId
                bufDateKey = dateKey
            }
            bufEndTs = msg.createTime
            bufLastId = msg.localId
            if isSpecial { bufHasSpecial = 1 }

            let speaker = msg.isFromMe ? "我" : session.title
            let clipped = display.count > 220 ? String(display.prefix(220)) + "…" : display
            let line = "[\(timeStr)] \(speaker)：\(clipped)"
            bufferLines.append(line)
            bufChars += line.count
        }
        flush()

        return (chunks, specials, maxLocalId)
    }

    private func extractSpecialEvent(session: ChatSession, msg: ChatMessage, dateKey: String, preview: String) -> PendingSpecial? {
        let lower = msg.content.lowercased()
        if lower.contains("weixin://weixinhongbao") || lower.contains("redenvelope") || msg.content.contains("[红包]") || preview.contains("红包") {
            let cents = parseAmountCents(from: msg.content + " " + preview)
            return PendingSpecial(
                sessionId: session.id,
                sessionTitle: session.title,
                dateKey: dateKey,
                createTime: msg.createTime,
                localId: msg.localId,
                kind: "redpacket",
                amountCents: cents,
                isFromMe: msg.isFromMe ? 1 : 0,
                title: "红包",
                summary: preview.isEmpty ? "红包记录" : String(preview.prefix(120))
            )
        }
        if lower.contains("<wcpayinfo>") || lower.contains("transferid") || msg.content.contains("[转账]") || preview.contains("转账") {
            let cents = parseAmountCents(from: msg.content + " " + preview)
            return PendingSpecial(
                sessionId: session.id,
                sessionTitle: session.title,
                dateKey: dateKey,
                createTime: msg.createTime,
                localId: msg.localId,
                kind: "transfer",
                amountCents: cents,
                isFromMe: msg.isFromMe ? 1 : 0,
                title: "转账",
                summary: preview.isEmpty ? "转账记录" : String(preview.prefix(120))
            )
        }
        if msg.localType == 48 || lower.contains("<location ") {
            return PendingSpecial(
                sessionId: session.id,
                sessionTitle: session.title,
                dateKey: dateKey,
                createTime: msg.createTime,
                localId: msg.localId,
                kind: "location",
                amountCents: nil,
                isFromMe: msg.isFromMe ? 1 : 0,
                title: "位置",
                summary: preview.isEmpty ? "位置分享" : String(preview.prefix(120))
            )
        }
        if msg.localType == 50 || lower.contains("<voip") || preview.contains("通话时长") {
            return PendingSpecial(
                sessionId: session.id,
                sessionTitle: session.title,
                dateKey: dateKey,
                createTime: msg.createTime,
                localId: msg.localId,
                kind: "call",
                amountCents: nil,
                isFromMe: msg.isFromMe ? 1 : 0,
                title: "通话",
                summary: preview.isEmpty ? "音视频通话" : String(preview.prefix(120))
            )
        }
        if msg.content.contains("<voicetrans>") {
            return PendingSpecial(
                sessionId: session.id,
                sessionTitle: session.title,
                dateKey: dateKey,
                createTime: msg.createTime,
                localId: msg.localId,
                kind: "voice_transcript",
                amountCents: nil,
                isFromMe: msg.isFromMe ? 1 : 0,
                title: "语音转写",
                summary: preview.isEmpty ? "语音消息" : String(preview.prefix(160))
            )
        }
        return nil
    }

    private func parseAmountCents(from text: String) -> Int64? {
        let patterns = [
            "¥\\s*([0-9]+(?:\\.[0-9]{1,2})?)",
            "￥\\s*([0-9]+(?:\\.[0-9]{1,2})?)",
            "([0-9]+(?:\\.[0-9]{1,2})?)\\s*元",
            "<feedesc><!\\[CDATA\\[￥?¥?([0-9]+(?:\\.[0-9]{1,2})?)\\]\\]></feedesc>"
        ]
        for pat in patterns {
            if let regex = try? NSRegularExpression(pattern: pat, options: []),
               let match = regex.firstMatch(in: text, options: [], range: NSRange(text.startIndex..., in: text)),
               match.numberOfRanges >= 2,
               let r = Range(match.range(at: 1), in: text),
               let val = Double(text[r]), val > 0, val < 10_000_000 {
                return Int64((val * 100.0).rounded())
            }
        }
        return nil
    }

    private func insertChunks(_ handle: OpaquePointer?, chunks: [PendingChunk]) {
        guard let handle, !chunks.isEmpty else { return }
        let sql = """
            INSERT INTO chunks(session_id, session_title, table_name, date_key, start_time, end_time, first_local_id, last_local_id, msg_count, text, keywords_norm, has_special)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK {
            for c in chunks {
                sqlite3_reset(stmt)
                sqlite3_bind_text(stmt, 1, (c.sessionId as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, (c.sessionTitle as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 3, (c.tableName as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 4, (c.dateKey as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_int64(stmt, 5, c.startTime)
                sqlite3_bind_int64(stmt, 6, c.endTime)
                sqlite3_bind_int64(stmt, 7, c.firstLocalId)
                sqlite3_bind_int64(stmt, 8, c.lastLocalId)
                sqlite3_bind_int(stmt, 9, Int32(c.msgCount))
                sqlite3_bind_text(stmt, 10, (c.text as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 11, (c.keywordsNorm as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_int(stmt, 12, Int32(c.hasSpecial))
                sqlite3_step(stmt)
            }
        }
        sqlite3_finalize(stmt)
    }

    private func insertSpecialEvents(_ handle: OpaquePointer?, events: [PendingSpecial]) {
        guard let handle, !events.isEmpty else { return }
        let sql = """
            INSERT INTO special_events(session_id, session_title, date_key, create_time, local_id, kind, amount_cents, is_from_me, title, summary)
            VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK {
            for e in events {
                sqlite3_reset(stmt)
                sqlite3_bind_text(stmt, 1, (e.sessionId as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 2, (e.sessionTitle as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 3, (e.dateKey as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_int64(stmt, 4, e.createTime)
                sqlite3_bind_int64(stmt, 5, e.localId)
                sqlite3_bind_text(stmt, 6, (e.kind as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                if let cents = e.amountCents {
                    sqlite3_bind_int64(stmt, 7, cents)
                } else {
                    sqlite3_bind_null(stmt, 7)
                }
                sqlite3_bind_int(stmt, 8, Int32(e.isFromMe))
                sqlite3_bind_text(stmt, 9, (e.title as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_bind_text(stmt, 10, (e.summary as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                sqlite3_step(stmt)
            }
        }
        sqlite3_finalize(stmt)
    }

    // MARK: - Hybrid Retrieval (Structured + Vector + Keyword Chunks)

    func search(
        db: DatabaseManager,
        query: String,
        keywords: [String],
        embeddingModelURL: URL? = nil,
        limit: Int = 8
    ) async -> MemorySearchOutput? {
        let accountId = db.activeAccountId
        let sessionsById = Dictionary(uniqueKeysWithValues: db.sessions.map { ($0.id, $0) })

        // Compute query embedding if model available
        var queryVec: [Float]? = nil
        if let embURL = embeddingModelURL, FileManager.default.fileExists(atPath: embURL.path), LlamaBridge.isAvailable() {
            if let arr = try? LlamaBridge.embedText(withModelPath: embURL.path, text: query) {
                queryVec = arr.map { $0.floatValue }
            }
        }

        let stopSet: Set<String> = [
            "我", "你", "您", "他", "她", "它", "我们", "你们", "他们", "自己", "本人",
            "的", "了", "吗", "呢", "啊", "吧", "呀", "嘛", "哦", "嗯", "哈",
            "在", "有", "是", "去", "到", "和", "与", "跟", "给", "被", "把", "就", "都", "也", "还", "很", "太",
            "这", "那", "这个", "那个", "这些", "那些", "谁", "哪", "哪天", "哪里", "哪儿", "啥", "什么", "什么时间", "什么时候",
            "几", "多少", "怎么", "怎样", "为什么", "为何", "是否", "有没有", "是不是", "能不能", "可以", "应该",
            "上次", "上一次", "最近", "之前", "以前", "曾经", "刚刚", "刚才", "当时", "那次", "那天",
            "今天", "昨天", "前天", "明天", "今年", "去年", "前年", "上个月", "这个月", "这周", "上周",
            "帮我", "找一下", "查一下", "查找", "搜索", "看看", "问一下", "请问", "告诉", "告诉我",
            "聊天", "聊天记录", "记录", "对话", "消息", "内容", "事情", "东西", "地方", "时间", "时候", "一下", "一点", "一些", "一个"
        ]
        var seenKW = Set<String>()
        let normKeywords = keywords
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
            .filter { kw in
                guard !kw.isEmpty else { return false }
                if stopSet.contains(kw) { return false }
                // Filter bare single Chinese/ASCII chars that are overwhelmingly noisy
                if kw.count == 1 && !kw.allSatisfy({ $0.isNumber }) { return false }
                return seenKW.insert(kw).inserted
            }

        return await withCheckedContinuation { continuation in
            queue.async { [weak self] in
                guard let self, let handle = self.ensureOpenOnQueue(accountId: accountId) else {
                    continuation.resume(returning: nil)
                    return
                }
                let totalChunks = self.scalarInt(handle, "SELECT COUNT(*) FROM chunks")
                if totalChunks == 0 {
                    continuation.resume(returning: nil)
                    return
                }

                // 1. Check structured special-event query
                let lowerQ = query.lowercased()
                let isRedPacketQ = lowerQ.contains("红包")
                let isTransferQ = lowerQ.contains("转账") || lowerQ.contains("转了多少钱") || lowerQ.contains("转钱")
                let isLocationQ = lowerQ.contains("位置") || lowerQ.contains("定位") || lowerQ.contains("去过哪")
                let isCallQ = lowerQ.contains("通话") || lowerQ.contains("打电话") || lowerQ.contains("视频通话") || lowerQ.contains("语音通话")

                var specialSnippets: [String] = []
                var specialDates: [String] = []
                var usedStructured = false
                var structuredHint: String? = nil

                if isRedPacketQ || isTransferQ || isLocationQ || isCallQ {
                    var targetKinds: [String] = []
                    if isRedPacketQ { targetKinds.append("'redpacket'") }
                    if isTransferQ { targetKinds.append("'transfer'") }
                    if isLocationQ { targetKinds.append("'location'") }
                    if isCallQ { targetKinds.append("'call'") }
                    let kindIn = targetKinds.joined(separator: ",")
                    let countSql = "SELECT COUNT(*), COALESCE(SUM(amount_cents), 0) FROM special_events WHERE kind IN (\(kindIn))"
                    var cStmt: OpaquePointer?
                    var evCount = 0
                    var evSumCents: Int64 = 0
                    if sqlite3_prepare_v2(handle, countSql, -1, &cStmt, nil) == SQLITE_OK {
                        if sqlite3_step(cStmt) == SQLITE_ROW {
                            evCount = Int(sqlite3_column_int64(cStmt, 0))
                            evSumCents = sqlite3_column_int64(cStmt, 1)
                        }
                    }
                    sqlite3_finalize(cStmt)
                    if evCount > 0 {
                        usedStructured = true
                        let label = isRedPacketQ ? "红包" : (isTransferQ ? "转账" : (isLocationQ ? "位置" : "通话"))
                        if evSumCents > 0 {
                            let yuan = String(format: "%.2f", Double(evSumCents) / 100.0)
                            structuredHint = "我的本地结构化索引中共找到 \(evCount) 条\(label)相关记录（已解析金额合计约 ¥\(yuan)）。"
                        } else {
                            structuredHint = "我的本地结构化索引中共找到 \(evCount) 条\(label)相关记录。"
                        }
                        let filterKWs = normKeywords.filter { kw in
                            !["红包", "转账", "转钱", "位置", "定位", "通话", "打电话", "视频通话", "语音通话"].contains(kw)
                        }
                        let listSql: String
                        if !filterKWs.isEmpty {
                            let extra = filterKWs.map { _ in "(LOWER(session_title) LIKE ? OR LOWER(summary) LIKE ?)" }.joined(separator: " OR ")
                            listSql = "SELECT date_key, session_title, is_from_me, summary FROM special_events WHERE kind IN (\(kindIn)) AND (\(extra)) ORDER BY create_time DESC LIMIT 10"
                        } else {
                            listSql = "SELECT date_key, session_title, is_from_me, summary FROM special_events WHERE kind IN (\(kindIn)) ORDER BY create_time DESC LIMIT 10"
                        }
                        var lStmt: OpaquePointer?
                        if sqlite3_prepare_v2(handle, listSql, -1, &lStmt, nil) == SQLITE_OK {
                            if !filterKWs.isEmpty {
                                var bi: Int32 = 1
                                for kw in filterKWs {
                                    let pat = "%\(kw)%"
                                    sqlite3_bind_text(lStmt, bi, (pat as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT); bi += 1
                                    sqlite3_bind_text(lStmt, bi, (pat as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT); bi += 1
                                }
                            }
                            while sqlite3_step(lStmt) == SQLITE_ROW {
                                let dk = self.columnText(lStmt, 0)
                                let st = self.columnText(lStmt, 1)
                                let me = sqlite3_column_int(lStmt, 2) == 1
                                let sum = self.columnText(lStmt, 3)
                                if !specialDates.contains(dk) { specialDates.append(dk) }
                                specialSnippets.append("[\(dk) · \(st)] \(me ? "我" : st)：\(sum)")
                            }
                        }
                        sqlite3_finalize(lStmt)
                    }
                }

                // 2. Hybrid chunk scoring (vector cosine similarity + keyword match + recency)
                var scored: [MemoryChunkResult] = []
                var usedVector = false

                // Keyword candidates
                var candidateIds = Set<Int64>()
                if !normKeywords.isEmpty {
                    let clauses = normKeywords.map { _ in "keywords_norm LIKE ?" }.joined(separator: " OR ")
                    let kwSql = "SELECT id, session_id, session_title, date_key, start_time, end_time, first_local_id, text, keywords_norm, embedding FROM chunks WHERE \(clauses) ORDER BY end_time DESC LIMIT 240"
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(handle, kwSql, -1, &stmt, nil) == SQLITE_OK {
                        for (idx, kw) in normKeywords.enumerated() {
                            let pat = "%\(kw)%"
                            sqlite3_bind_text(stmt, Int32(idx + 1), (pat as NSString).utf8String, -1, MEMORY_SQLITE_TRANSIENT)
                        }
                        while sqlite3_step(stmt) == SQLITE_ROW {
                            let id = sqlite3_column_int64(stmt, 0)
                            let sid = self.columnText(stmt, 1)
                            let stitle = self.columnText(stmt, 2)
                            let dkey = self.columnText(stmt, 3)
                            let st = sqlite3_column_int64(stmt, 4)
                            let et = sqlite3_column_int64(stmt, 5)
                            let firstId = sqlite3_column_int64(stmt, 6)
                            let text = self.columnText(stmt, 7)
                            let knorm = self.columnText(stmt, 8)
                            var matchedKWCount = 0
                            var score = 0.0
                            for kw in normKeywords where knorm.contains(kw) {
                                matchedKWCount += 1
                                // Longer, more specific keywords carry more weight than short generic terms
                                let weight = kw.count >= 4 ? 2.2 : (kw.count >= 2 ? 1.5 : 0.8)
                                score += weight
                            }
                            if matchedKWCount >= 2 {
                                // Strong bonus when multiple distinct query concepts co-occur in the same chunk
                                score += Double(matchedKWCount - 1) * 1.4
                            }
                            if let qv = queryVec, let blob = self.readFloatBlob(stmt, 9) {
                                let sim = self.dotProduct(qv, blob)
                                if sim >= 0.48 {
                                    usedVector = true
                                    score += sim * 3.5
                                }
                            }
                            candidateIds.insert(id)
                            scored.append(MemoryChunkResult(
                                chunkId: id,
                                sessionId: sid,
                                sessionTitle: stitle,
                                dateKey: dkey,
                                startTime: st,
                                endTime: et,
                                firstLocalId: firstId,
                                score: score,
                                text: text
                            ))
                        }
                    }
                    sqlite3_finalize(stmt)
                }

                // Pure vector candidates (catches synonyms/paraphrases that missed LIKE!)
                if let qv = queryVec {
                    let vecSql = "SELECT id, session_id, session_title, date_key, start_time, end_time, first_local_id, text, embedding FROM chunks WHERE embedding IS NOT NULL ORDER BY end_time DESC LIMIT 1200"
                    var stmt: OpaquePointer?
                    if sqlite3_prepare_v2(handle, vecSql, -1, &stmt, nil) == SQLITE_OK {
                        while sqlite3_step(stmt) == SQLITE_ROW {
                            let id = sqlite3_column_int64(stmt, 0)
                            if candidateIds.contains(id) { continue }
                            if let blob = self.readFloatBlob(stmt, 8) {
                                let sim = self.dotProduct(qv, blob)
                                if sim >= 0.58 {
                                    usedVector = true
                                    scored.append(MemoryChunkResult(
                                        chunkId: id,
                                        sessionId: self.columnText(stmt, 1),
                                        sessionTitle: self.columnText(stmt, 2),
                                        dateKey: self.columnText(stmt, 3),
                                        startTime: sqlite3_column_int64(stmt, 4),
                                        endTime: sqlite3_column_int64(stmt, 5),
                                        firstLocalId: sqlite3_column_int64(stmt, 6),
                                        score: sim * 3.5,
                                        text: self.columnText(stmt, 7)
                                    ))
                                }
                            }
                        }
                    }
                    sqlite3_finalize(stmt)
                }

                if scored.isEmpty && specialSnippets.isEmpty {
                    continuation.resume(returning: nil)
                    return
                }

                let ranked = scored.sorted {
                    if abs($0.score - $1.score) > 0.001 { return $0.score > $1.score }
                    return $0.endTime > $1.endTime
                }
                let maxScore = ranked.first?.score ?? 0
                let minAbsoluteScore = (queryVec != nil) ? 1.9 : 1.4
                let relativeCutoff = max(minAbsoluteScore, maxScore * 0.58)
                // Keep only genuinely relevant chunks instead of padding up to `limit` with unrelated hits
                let topChunks = ranked
                    .filter { $0.score >= relativeCutoff }
                    .prefix(limit)

                var dates: [String] = specialDates
                var snippets: [String] = specialSnippets
                var hits: [GlobalSearchHit] = []

                for c in topChunks {
                    if !dates.contains(c.dateKey) { dates.append(c.dateKey) }
                    snippets.append(c.text)
                    if let session = sessionsById[c.sessionId] {
                        let bodyLines = c.text.components(separatedBy: "\n").dropFirst()
                        var bestLine = bodyLines.first ?? c.text
                        var bestLineScore = -1
                        for line in bodyLines {
                            let lowerLine = line.lowercased()
                            var s = 0
                            for kw in normKeywords where lowerLine.contains(kw) {
                                s += kw.count >= 2 ? (kw.count * 2) : 1
                            }
                            if s > bestLineScore {
                                bestLineScore = s
                                bestLine = line
                            }
                        }
                        // Strip leading "[HH:mm] 说话人：" prefix for clean card preview
                        let displayLine: String
                        if let colonRange = bestLine.range(of: "：") {
                            displayLine = String(bestLine[colonRange.upperBound...])
                        } else {
                            displayLine = bestLine
                        }
                        let isMeLine = bestLine.contains("] 我：")
                        let summaryLine = displayLine.trimmingCharacters(in: .whitespacesAndNewlines)
                        let dummyMsg = ChatMessage(
                            localId: c.firstLocalId,
                            serverId: "",
                            sortSeq: 0,
                            realSenderId: 0,
                            createTime: c.startTime,
                            localType: 1,
                            content: summaryLine,
                            isFromMe: isMeLine,
                            mediaPath: nil,
                            mediaKind: nil
                        )
                        hits.append(GlobalSearchHit(session: session, message: dummyMsg))
                    }
                }

                let out = MemorySearchOutput(
                    answerHint: structuredHint,
                    suggestedDateKeys: Array(dates.prefix(6)),
                    contextSnippets: Array(snippets.prefix(10)),
                    matchedHits: hits,
                    usedVectorSearch: usedVector,
                    usedStructuredQuery: usedStructured
                )
                continuation.resume(returning: out)
            }
        }
    }

    private func readFloatBlob(_ stmt: OpaquePointer?, _ col: Int32) -> [Float]? {
        let bytes = sqlite3_column_bytes(stmt, col)
        guard bytes >= 4, bytes % 4 == 0, let raw = sqlite3_column_blob(stmt, col) else { return nil }
        let count = Int(bytes) / 4
        var floats = [Float](repeating: 0, count: count)
        memcpy(&floats, raw, Int(bytes))
        return floats
    }

    private func dotProduct(_ a: [Float], _ b: [Float]) -> Double {
        let n = min(a.count, b.count)
        guard n > 0 else { return 0 }
        var sum = 0.0
        for i in 0..<n {
            sum += Double(a[i]) * Double(b[i])
        }
        return sum
    }
}
