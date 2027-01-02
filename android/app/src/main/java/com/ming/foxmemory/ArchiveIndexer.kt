package com.ming.foxmemory

import android.content.ContentValues
import android.database.sqlite.SQLiteDatabase
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.security.MessageDigest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

enum class ArchiveSourceFormat {
    WEFLOW_EXPORT,
    SQLITE_ARCHIVE,
    UNKNOWN
}

data class ArchiveIndexResult(
    val outputDir: File,
    val format: ArchiveSourceFormat,
    val sessions: Int,
    val messages: Int,
    val mediaRows: Int,
    val skippedWxgf: Int,
    val mappedAvatars: Int,
    val sizeMB: Double
)

data class ArchiveMergeResult(
    val baseDir: File,
    val patchDir: File,
    val newSessions: Int,
    val touchedSessions: Int,
    val addedMessages: Int,
    val skippedMessages: Int,
    val copiedMedia: Int,
    val skippedMedia: Int,
    val addedResourceLines: Int,
    val backupPath: String?,
    val indexResult: ArchiveIndexResult
)

object ArchiveIndexer {
    private val emojiKinds = setOf("emoji", "wxgf_emoji", "sticker", "emoticon", "expression")
    private val emojiHints = listOf(
        "/emoji/", "/emojis/", "/sticker/", "/stickers/",
        "/emoticon/", "/emoticons/", "/expression/", "/expressions/"
    )
    private val prefixRegex = Regex("^\\d+-(.+)$")

    fun detectFormat(root: File): ArchiveSourceFormat {
        if (File(root, "foxmemory.db").isFile) return ArchiveSourceFormat.SQLITE_ARCHIVE
        if (weflowSessionDirs(root).isNotEmpty()) return ArchiveSourceFormat.WEFLOW_EXPORT
        if (File(root, "foxmemory_indexed.db").isFile) return ArchiveSourceFormat.SQLITE_ARCHIVE
        return ArchiveSourceFormat.UNKNOWN
    }

    fun indexArchive(
        root: File,
        skipWxgf: Boolean = true,
        progress: ((String, Float) -> Unit)? = null
    ): ArchiveIndexResult {
        require(root.exists() && root.isDirectory) { "目录无效或不存在：${root.absolutePath}" }
        return when (detectFormat(root)) {
            ArchiveSourceFormat.WEFLOW_EXPORT -> importWeFlowAndIndex(root, skipWxgf, progress)
            ArchiveSourceFormat.SQLITE_ARCHIVE -> {
                val res = buildIndexedDb(root, skipWxgf, progress)
                writeSyncManifest(
                    root, "foxmemory_archive_indexed", root.absolutePath,
                    mapOf(
                        "sessions" to res.sessions,
                        "media_rows" to res.mediaRows,
                        "skipped_wxgf" to res.skippedWxgf,
                        "size_mb" to res.sizeMB
                    )
                )
                res
            }
            ArchiveSourceFormat.UNKNOWN -> throw IllegalArgumentException("未识别出有效的 SQLite（foxmemory.db）或 .sql 导出目录")
        }
    }

    private fun weflowSessionDirs(root: File): List<File> {
        val children = root.listFiles()?.filter { it.isDirectory && !it.name.startsWith(".") }?.sortedBy { it.name } ?: return emptyList()
        val matched = mutableListOf<File>()
        var checked = 0
        for (dir in children) {
            val sqls = dir.listFiles()?.filter { it.isFile && it.extension.equals("sql", true) } ?: continue
            if (sqls.isEmpty()) continue
            if (checked < 3) {
                checked++
                val head = runCatching {
                    sqls[0].inputStream().use { ins ->
                        val buf = ByteArray(2048)
                        val n = ins.read(buf)
                        if (n > 0) String(buf, 0, n, Charsets.UTF_8) else ""
                    }
                }.getOrDefault("")
                if (!head.contains("weflow_messages")) continue
            }
            matched.add(dir)
        }
        return matched
    }

    private fun cleanSessionTitle(folderName: String): String {
        val m = prefixRegex.matchEntire(folderName)
        return m?.groupValues?.getOrNull(1)?.trim()?.takeIf { it.isNotEmpty() } ?: folderName.trim()
    }

    private fun detectSelfAvatar(sessionDirs: List<File>): String? {
        val exts = setOf("jpg", "jpeg", "png", "webp")
        val counts = mutableMapOf<String, Int>()
        for (dir in sessionDirs) {
            val avDir = File(dir, "avatars")
            if (!avDir.isDirectory) continue
            avDir.listFiles()?.forEach { f ->
                if (f.isFile && f.extension.lowercase(Locale.ROOT) in exts) {
                    counts[f.name] = (counts[f.name] ?: 0) + 1
                }
            }
        }
        val best = counts.maxByOrNull { it.value } ?: return null
        val threshold = maxOf(3, sessionDirs.size / 10)
        return if (best.value >= threshold) best.key else null
    }

    private fun importWeFlowAndIndex(
        root: File,
        skipWxgf: Boolean,
        progress: ((String, Float) -> Unit)?
    ): ArchiveIndexResult {
        val sessionDirs = weflowSessionDirs(root)
        require(sessionDirs.isNotEmpty()) { "未找到有效的 .sql 会话目录" }

        progress?.invoke("检测到 ${sessionDirs.size} 个 SQL 会话，正在识别头像映射...", 0.03f)
        val selfAvatarName = detectSelfAvatar(sessionDirs)

        val outDb = File(root, "foxmemory.db")
        val tmpDb = File(root, ".foxmemory.db.tmp")
        if (tmpDb.exists()) tmpDb.delete()

        val rrTmp = File(root, ".resource-report.jsonl.tmp")
        val rrFinal = File(root, "resource-report.jsonl")
        if (rrTmp.exists()) rrTmp.delete()

        var mappedAvatars = 0
        var totalMessages = 0
        var totalSessions = 0
        var selfAvatarRel: String? = null

        val con = SQLiteDatabase.openOrCreateDatabase(tmpDb, null)
        try {
            con.execSQL("CREATE TABLE contact (username TEXT PRIMARY KEY, nick_name TEXT)")
            con.execSQL("CREATE TABLE SessionTable (username TEXT PRIMARY KEY, session_title TEXT, last_timestamp INTEGER)")
            con.execSQL("CREATE TABLE Name2Id (user_name TEXT NOT NULL UNIQUE)")
            con.execSQL("CREATE TABLE SendInfo (chat_name_id INTEGER NOT NULL, msg_local_id INTEGER NOT NULL, PRIMARY KEY (chat_name_id, msg_local_id))")
            con.execSQL("CREATE TABLE contact_avatars (username TEXT PRIMARY KEY, avatar_path TEXT)")

            val nameToCid = mutableMapOf<String, Long>()
            val seenTables = mutableSetOf<String>()

            rrTmp.bufferedWriter(Charsets.UTF_8).use { rrWriter ->
                con.beginTransaction()
                try {
                    sessionDirs.forEachIndexed { idx, sdir ->
                        if (idx % 5 == 0 || idx == sessionDirs.size - 1) {
                            progress?.invoke(
                                "正在导入 SQL 会话 (${idx + 1}/${sessionDirs.size})...",
                                0.05f + 0.65f * (idx + 1).toFloat() / maxOf(1, sessionDirs.size)
                            )
                        }
                        val sqlFiles = sdir.listFiles()?.filter { it.isFile && it.extension.equals("sql", true) }?.sortedBy { it.name } ?: return@forEachIndexed
                        val titleGuess = cleanSessionTitle(sdir.name)
                        val seenMediaKeys = mutableSetOf<String>()
                        val sessionUsernames = mutableSetOf<String>()
                        val sessionLastTs = mutableMapOf<String, Long>()

                        for (sqlFile in sqlFiles) {
                            val memDb = SQLiteDatabase.create(null)
                            try {
                                execScript(memDb, sqlFile.readText(Charsets.UTF_8))
                                if (!tableExists(memDb, "weflow_messages")) continue
                                memDb.rawQuery(
                                    "SELECT session_id, local_id, message_id, create_time, is_send, local_type, media_type, content, media_path FROM weflow_messages ORDER BY create_time ASC",
                                    null
                                ).use { c ->
                                    while (c.moveToNext()) {
                                        val uname = (c.getString(0) ?: "").trim().ifEmpty { sdir.name }
                                        if (uname.isEmpty()) continue
                                        sessionUsernames.add(uname)

                                        val tname = "Msg_${md5Hex(uname)}"
                                        if (seenTables.add(tname)) createMsgTable(con, tname)

                                        val cid = nameToCid.getOrPut(uname) {
                                            con.execSQL("INSERT OR IGNORE INTO Name2Id (user_name) VALUES (?)", arrayOf(uname))
                                            queryLong(con, "SELECT rowid FROM Name2Id WHERE user_name=?", arrayOf(uname)) ?: 0L
                                        }

                                        val localFallback = c.getLong(1)
                                        val rawMid = (c.getString(2) ?: "").trim()
                                        val ts = c.getLong(3)
                                        if (ts > (sessionLastTs[uname] ?: 0L)) sessionLastTs[uname] = ts
                                        val isSend = c.getLong(4)
                                        val ltype = if (c.isNull(5)) 1L else c.getLong(5)
                                        val mediaType = c.getString(6) ?: ""
                                        val msgContent = c.getString(7) ?: ""
                                        val mediaPath = (c.getString(8) ?: "").trim().replace("\\", "/").trimStart('/')

                                        val mid = rawMid.ifEmpty { "wf_${localFallback}_$ts" }
                                        val senderFlag = if (isSend == 1L) 2L else 1L

                                        val cv = ContentValues().apply {
                                            put("server_id", mid)
                                            put("local_type", ltype)
                                            put("sort_seq", ts)
                                            put("real_sender_id", senderFlag)
                                            put("create_time", ts)
                                            put("message_content", msgContent)
                                        }
                                        val newLid = con.insert("\"$tname\"", null, cv)
                                        if (senderFlag == 2L && newLid > 0L && cid > 0L) {
                                            con.execSQL("INSERT OR IGNORE INTO SendInfo (chat_name_id, msg_local_id) VALUES (?, ?)", arrayOf(cid, newLid))
                                        }
                                        totalMessages++

                                        if (mediaPath.isNotEmpty() && !(skipWxgf && mediaPath.lowercase(Locale.ROOT).endsWith(".wxgf"))) {
                                            val rel = "${sdir.name}/$mediaPath"
                                            if (seenMediaKeys.add("$mid|$rel")) {
                                                val kind = normalizeKind(mediaType, ltype, rel)
                                                rrWriter.write(buildResourceJsonLine(mid, kind, rel, File(mediaPath).name))
                                                rrWriter.newLine()
                                            }
                                        }
                                    }
                                }
                            } catch (_: Exception) {
                            } finally {
                                memDb.close()
                            }
                        }

                        // media-manifest.json
                        val mfFile = File(sdir, "media-manifest.json")
                        if (mfFile.isFile) {
                            runCatching {
                                val rootObj = JSONObject(mfFile.readText(Charsets.UTF_8))
                                val items = rootObj.optJSONArray("items") ?: JSONArray()
                                for (i in 0 until items.length()) {
                                    val it = items.optJSONObject(i) ?: continue
                                    if (it.optString("status") != "included") continue
                                    val relPart = it.optString("relative_path").trim().replace("\\", "/").trimStart('/')
                                    val mid = it.optString("message_id").trim()
                                    if (relPart.isEmpty() || mid.isEmpty()) continue
                                    if (skipWxgf && relPart.lowercase(Locale.ROOT).endsWith(".wxgf")) continue
                                    val rel = "${sdir.name}/$relPart"
                                    if (seenMediaKeys.add("$mid|$rel")) {
                                        val kind = normalizeKind(it.optString("media_kind"), 0L, rel)
                                        val name = it.optString("original_filename").ifEmpty { File(relPart).name }
                                        rrWriter.write(buildResourceJsonLine(mid, kind, rel, name))
                                        rrWriter.newLine()
                                    }
                                }
                            }
                        }

                        // avatars
                        val avDir = File(sdir, "avatars")
                        var contactAvatarRel: String? = null
                        if (avDir.isDirectory) {
                            val avFiles = avDir.listFiles()?.filter {
                                it.isFile && it.extension.lowercase(Locale.ROOT) in setOf("jpg", "jpeg", "png", "webp")
                            }?.sortedBy { it.name } ?: emptyList()
                            for (af in avFiles) {
                                val relAv = "${sdir.name}/avatars/${af.name}"
                                if (selfAvatarName != null && af.name == selfAvatarName) {
                                    if (selfAvatarRel == null) selfAvatarRel = relAv
                                } else if (contactAvatarRel == null) {
                                    contactAvatarRel = relAv
                                }
                            }
                        }

                        for (uname in sessionUsernames) {
                            val lts = sessionLastTs[uname] ?: 0L
                            con.execSQL("INSERT OR REPLACE INTO contact (username, nick_name) VALUES (?, ?)", arrayOf(uname, titleGuess))
                            con.execSQL("INSERT OR REPLACE INTO SessionTable (username, session_title, last_timestamp) VALUES (?, ?, ?)", arrayOf(uname, titleGuess, lts))
                            if (contactAvatarRel != null) {
                                con.execSQL("INSERT OR REPLACE INTO contact_avatars (username, avatar_path) VALUES (?, ?)", arrayOf(uname, contactAvatarRel))
                                mappedAvatars++
                            }
                            totalSessions++
                        }
                    }
                    if (selfAvatarRel != null) {
                        con.execSQL("INSERT OR REPLACE INTO contact_avatars (username, avatar_path) VALUES (?, ?)", arrayOf("__self__", selfAvatarRel))
                    }
                    con.setTransactionSuccessful()
                } finally {
                    con.endTransaction()
                }
            }
        } finally {
            con.close()
        }

        atomicReplace(tmpDb, outDb)
        atomicReplace(rrTmp, rrFinal)

        val idx = buildIndexedDb(root, skipWxgf) { msg, frac ->
            progress?.invoke(msg, 0.72f + frac * 0.25f)
        }
        writeSyncManifest(
            root, "weflow_export", root.absolutePath,
            mapOf(
                "total_sessions" to totalSessions,
                "total_messages" to totalMessages,
                "media_rows" to idx.mediaRows,
                "mapped_avatars" to mappedAvatars,
                "skipped_wxgf" to idx.skippedWxgf,
                "size_mb" to idx.sizeMB
            )
        )
        progress?.invoke("SQLite 索引完成：$totalSessions 个会话、$totalMessages 条消息、${idx.mediaRows} 条媒体索引", 1.0f)
        return ArchiveIndexResult(
            outputDir = root,
            format = ArchiveSourceFormat.WEFLOW_EXPORT,
            sessions = totalSessions,
            messages = totalMessages,
            mediaRows = idx.mediaRows,
            skippedWxgf = idx.skippedWxgf,
            mappedAvatars = mappedAvatars,
            sizeMB = idx.sizeMB
        )
    }

    fun buildIndexedDb(
        root: File,
        skipWxgf: Boolean = true,
        progress: ((String, Float) -> Unit)? = null
    ): ArchiveIndexResult {
        val srcDb = File(root, "foxmemory.db")
        val rrFile = File(root, "resource-report.jsonl")
        val dstDb = File(root, "foxmemory_indexed.db")
        require(srcDb.isFile) { "未找到 foxmemory.db：${srcDb.absolutePath}" }

        progress?.invoke("正在复制基础数据库 foxmemory.db ...", 0.1f)
        val tmpDst = File(root, ".foxmemory_indexed.db.tmp")
        if (tmpDst.exists()) tmpDst.delete()
        srcDb.copyTo(tmpDst, overwrite = true)

        var inserted = 0
        var skippedWxgf = 0
        var metaCount = 0
        var totalMessages = 0

        val con = SQLiteDatabase.openOrCreateDatabase(tmpDst, null)
        try {
            con.execSQL("DROP TABLE IF EXISTS media_index")
            con.execSQL(
                """
                CREATE TABLE media_index (
                    id INTEGER PRIMARY KEY AUTOINCREMENT,
                    message_id TEXT NOT NULL,
                    kind TEXT,
                    rel_path TEXT,
                    role TEXT,
                    status TEXT,
                    name TEXT
                )
                """.trimIndent()
            )

            if (rrFile.isFile) {
                progress?.invoke("正在建立媒体文件索引 ...", 0.35f)
                con.beginTransaction()
                try {
                    val stmt = con.compileStatement("INSERT INTO media_index (message_id, kind, rel_path, role, status, name) VALUES (?, ?, ?, ?, ?, ?)")
                    rrFile.forEachLine(Charsets.UTF_8) { line ->
                        val trimmed = line.trim()
                        if (trimmed.isEmpty()) return@forEachLine
                        val obj = runCatching { JSONObject(trimmed) }.getOrNull() ?: return@forEachLine
                        val mid = obj.optString("message_id").trim()
                        if (mid.isEmpty()) return@forEachLine
                        val topKind = obj.optString("kind")
                        val topStatus = obj.optString("status")
                        val resources = obj.optJSONArray("resources") ?: return@forEachLine
                        for (i in 0 until resources.length()) {
                            val r = resources.optJSONObject(i) ?: continue
                            val relPath = r.optString("path").trim()
                            if (relPath.isEmpty()) continue
                            val rStatus = r.optString("status", topStatus)
                            if (rStatus != "available") continue
                            var finalRel = relPath
                            var origKind = r.optString("kind", topKind)
                            var origRole = r.optString("role", "")
                            val rName = r.optString("name", "")

                            if (relPath.lowercase(Locale.ROOT).endsWith(".wxgf")) {
                                var companion: String? = null
                                for (ext in listOf(".gif", ".jpg")) {
                                    val cand = File(root, relPath + ext)
                                    if (cand.isFile && cand.length() > 0L) {
                                        companion = relPath + ext
                                        break
                                    }
                                }
                                if (companion != null) {
                                    finalRel = companion
                                    val lowComp = companion.replace("\\", "/").lowercase(Locale.ROOT)
                                    if (isEmojiLike(origKind, origRole, lowComp)) {
                                        origKind = "wxgf_emoji"
                                        origRole = "emoji"
                                    } else {
                                        origKind = if (origKind.isEmpty() || origKind.equals("wxgf", true)) "image" else origKind
                                        origRole = origRole.ifEmpty { "main" }
                                    }
                                } else if (skipWxgf) {
                                    skippedWxgf++
                                    continue
                                }
                            } else {
                                val lowRel = relPath.replace("\\", "/").lowercase(Locale.ROOT)
                                if (isEmojiLike(origKind, origRole, lowRel)) {
                                    origKind = if (lowRel.contains(".wxgf.")) "wxgf_emoji" else "emoji"
                                    origRole = "emoji"
                                }
                            }
                            stmt.clearBindings()
                            stmt.bindString(1, mid)
                            stmt.bindString(2, origKind)
                            stmt.bindString(3, finalRel)
                            stmt.bindString(4, origRole)
                            stmt.bindString(5, rStatus)
                            stmt.bindString(6, rName)
                            stmt.executeInsert()
                            inserted++
                        }
                    }
                    con.setTransactionSuccessful()
                } finally {
                    con.endTransaction()
                }
            }

            con.execSQL("CREATE INDEX IF NOT EXISTS idx_media_message_id ON media_index(message_id)")

            progress?.invoke("正在汇总会话列表与最后一条消息预览 ...", 0.72f)
            con.execSQL("DROP TABLE IF EXISTS session_meta")
            con.execSQL(
                """
                CREATE TABLE session_meta (
                    username TEXT PRIMARY KEY,
                    chat_name_id INTEGER,
                    table_name TEXT,
                    msg_count INTEGER,
                    last_local_type INTEGER,
                    last_preview TEXT,
                    last_ts INTEGER
                )
                """.trimIndent()
            )

            val nameToId = mutableMapOf<String, Long>()
            if (tableExists(con, "Name2Id")) {
                con.rawQuery("SELECT user_name, rowid FROM Name2Id", null).use { c ->
                    while (c.moveToNext()) {
                        val u = c.getString(0) ?: continue
                        nameToId[u] = c.getLong(1)
                    }
                }
            }

            val msgTables = listTables(con, "Msg_").toSet()
            val sessions = mutableListOf<Pair<String, Long>>()
            if (tableExists(con, "SessionTable")) {
                con.rawQuery("SELECT username, last_timestamp FROM SessionTable", null).use { c ->
                    while (c.moveToNext()) {
                        val u = c.getString(0) ?: continue
                        sessions.add(u to c.getLong(1))
                    }
                }
            }

            con.beginTransaction()
            try {
                for ((username, fallbackTs) in sessions) {
                    val tname = "Msg_${md5Hex(username)}"
                    if (tname !in msgTables) continue
                    val cnt = (queryLong(con, "SELECT COUNT(*) FROM \"$tname\"", null) ?: 0L).toInt()
                    totalMessages += cnt
                    var ltype = 0L
                    var preview = ""
                    var ts = fallbackTs
                    con.rawQuery(
                        "SELECT local_type, message_content, create_time FROM \"$tname\" ORDER BY create_time DESC, sort_seq DESC, local_id DESC LIMIT 1",
                        null
                    ).use { c ->
                        if (c.moveToFirst()) {
                            ltype = c.getLong(0)
                            val content = c.getString(1) ?: ""
                            val lts = c.getLong(2)
                            preview = makePreview(ltype, content)
                            ts = if (lts > 0L) lts else fallbackTs
                        }
                    }
                    val cv = ContentValues().apply {
                        put("username", username)
                        nameToId[username]?.let { put("chat_name_id", it) }
                        put("table_name", tname)
                        put("msg_count", cnt)
                        put("last_local_type", ltype)
                        put("last_preview", preview)
                        put("last_ts", ts)
                    }
                    con.insertWithOnConflict("session_meta", null, cv, SQLiteDatabase.CONFLICT_REPLACE)
                    metaCount++
                }
                con.setTransactionSuccessful()
            } finally {
                con.endTransaction()
            }
            con.execSQL("VACUUM")
        } finally {
            con.close()
        }

        atomicReplace(tmpDst, dstDb)
        val sizeMB = kotlin.math.round(dstDb.length().toDouble() / 1024.0 / 1024.0 * 100.0) / 100.0
        progress?.invoke("索引完成：$metaCount 个会话，$inserted 条媒体索引", 1.0f)
        return ArchiveIndexResult(root, ArchiveSourceFormat.SQLITE_ARCHIVE, metaCount, totalMessages, inserted, skippedWxgf, 0, sizeMB)
    }

    fun mergeArchives(
        baseDir: File,
        patchDir: File,
        skipWxgf: Boolean = true,
        createBackup: Boolean = true,
        progress: ((String, Float) -> Unit)? = null
    ): ArchiveMergeResult {
        require(baseDir.canonicalPath != patchDir.canonicalPath) { "主归档目录与增量归档目录不能相同" }
        val baseDb = File(baseDir, "foxmemory.db")
        val patchDb = File(patchDir, "foxmemory.db")
        require(baseDb.isFile) { "主归档目录未找到 foxmemory.db" }
        require(patchDb.isFile) { "增量归档目录未找到 foxmemory.db" }

        progress?.invoke("正在准备临时工作库（不会直接改动原库）...", 0.05f)
        val tmpDb = File(baseDir, ".foxmemory_merge.db.tmp")
        if (tmpDb.exists()) tmpDb.delete()
        baseDb.copyTo(tmpDb, overwrite = true)

        var newSessions = 0
        var touchedSessions = 0
        var addedMessages = 0
        var skippedMessages = 0

        val mcon = SQLiteDatabase.openOrCreateDatabase(tmpDb, null)
        val pcon = SQLiteDatabase.openDatabase(patchDb.absolutePath, null, SQLiteDatabase.OPEN_READONLY)
        try {
            ensureBaseTables(mcon)
            progress?.invoke("正在合并联系人与会话元数据...", 0.12f)
            mcon.beginTransaction()
            try {
                if (tableExists(pcon, "contact")) {
                    pcon.rawQuery("SELECT username, nick_name FROM contact", null).use { c ->
                        while (c.moveToNext()) {
                            val u = c.getString(0) ?: continue
                            val nick = c.getString(1) ?: ""
                            if (nick.isNotEmpty()) {
                                mcon.execSQL("INSERT OR REPLACE INTO contact (username, nick_name) VALUES (?, ?)", arrayOf(u, nick))
                            } else {
                                mcon.execSQL("INSERT OR IGNORE INTO contact (username, nick_name) VALUES (?, ?)", arrayOf(u, nick))
                            }
                        }
                    }
                }

                val patchNameToId = mutableMapOf<String, Long>()
                if (tableExists(pcon, "Name2Id")) {
                    pcon.rawQuery("SELECT rowid, user_name FROM Name2Id", null).use { c ->
                        while (c.moveToNext()) {
                            val rid = c.getLong(0)
                            val u = c.getString(1) ?: continue
                            patchNameToId[u] = rid
                            mcon.execSQL("INSERT OR IGNORE INTO Name2Id (user_name) VALUES (?)", arrayOf(u))
                        }
                    }
                }
                val mergedNameToId = mutableMapOf<String, Long>()
                mcon.rawQuery("SELECT user_name, rowid FROM Name2Id", null).use { c ->
                    while (c.moveToNext()) {
                        mergedNameToId[c.getString(0) ?: continue] = c.getLong(1)
                    }
                }

                val patchSendByCid = mutableMapOf<Long, MutableSet<Long>>()
                if (tableExists(pcon, "SendInfo")) {
                    pcon.rawQuery("SELECT chat_name_id, msg_local_id FROM SendInfo", null).use { c ->
                        while (c.moveToNext()) {
                            patchSendByCid.getOrPut(c.getLong(0)) { mutableSetOf() }.add(c.getLong(1))
                        }
                    }
                }

                val md5ToUsername = mutableMapOf<String, String>()
                mergedNameToId.keys.forEach { md5ToUsername[md5Hex(it)] = it }
                patchNameToId.keys.forEach { md5ToUsername[md5Hex(it)] = it }

                val mergedSessions = mutableMapOf<String, Pair<String, Long>>()
                if (tableExists(mcon, "SessionTable")) {
                    mcon.rawQuery("SELECT username, session_title, last_timestamp FROM SessionTable", null).use { c ->
                        while (c.moveToNext()) {
                            val u = c.getString(0) ?: continue
                            val t = (c.getString(1) ?: "").ifEmpty { u }
                            mergedSessions[u] = t to c.getLong(2)
                        }
                    }
                }
                if (tableExists(pcon, "SessionTable")) {
                    pcon.rawQuery("SELECT username, session_title, last_timestamp FROM SessionTable", null).use { c ->
                        while (c.moveToNext()) {
                            val u = c.getString(0) ?: continue
                            val pTitle = (c.getString(1) ?: "").ifEmpty { u }
                            val pTs = c.getLong(2)
                            val old = mergedSessions[u]
                            mergedSessions[u] = if (old != null) {
                                (if (pTs >= old.second) pTitle else old.first) to maxOf(old.second, pTs)
                            } else {
                                pTitle to pTs
                            }
                        }
                    }
                }
                mergedSessions.forEach { (u, info) ->
                    mcon.execSQL("INSERT OR REPLACE INTO SessionTable (username, session_title, last_timestamp) VALUES (?, ?, ?)", arrayOf(u, info.first, info.second))
                }

                val patchTables = listTables(pcon, "Msg_")
                val existingTables = listTables(mcon, "Msg_").toMutableSet()

                patchTables.forEachIndexed { idx, tname ->
                    progress?.invoke("正在去重合并消息表 (${idx + 1}/${maxOf(1, patchTables.size)})...", 0.18f + 0.42f * (idx + 1).toFloat() / maxOf(1, patchTables.size))
                    val pCols = tableColumns(pcon, tname)
                    if (!pCols.contains("create_time") || !pCols.contains("message_content")) return@forEachIndexed
                    val isNew = tname !in existingTables
                    if (isNew) {
                        ensureMsgTable(mcon, tname, pcon)
                        existingTables.add(tname)
                        newSessions++
                    }
                    val bColSet = tableColumns(mcon, tname).toSet()
                    val existingSids = mutableSetOf<String>()
                    val existingFps = mutableSetOf<String>()
                    if (!isNew) {
                        val selSid = if ("server_id" in bColSet) "CAST(server_id AS TEXT)" else "''"
                        val selType = if ("local_type" in bColSet) "local_type" else "0"
                        val selSeq = if ("sort_seq" in bColSet) "sort_seq" else "0"
                        mcon.rawQuery("SELECT $selSid, $selType, create_time, $selSeq, message_content FROM \"$tname\"", null).use { c ->
                            while (c.moveToNext()) {
                                val sid = c.getString(0) ?: ""
                                if (sid.isNotEmpty() && sid != "0") existingSids.add(sid)
                                existingFps.add(msgFingerprint(c.getLong(1), c.getLong(2), c.getLong(3), c.getString(4) ?: ""))
                            }
                        }
                    }

                    val insertCols = pCols.filter { it in bColSet && it != "local_id" }
                    if (insertCols.isEmpty()) return@forEachIndexed
                    val selectCols = listOf(if ("local_id" in pCols) "local_id" else "rowid") + insertCols
                    val quotedSel = selectCols.joinToString(", ") { "\"$it\"" }

                    val sidIdx = insertCols.indexOf("server_id").takeIf { it >= 0 }?.plus(1)
                    val typeIdx = insertCols.indexOf("local_type").takeIf { it >= 0 }?.plus(1)
                    val ctsIdx = insertCols.indexOf("create_time").takeIf { it >= 0 }?.plus(1)
                    val seqIdx = insertCols.indexOf("sort_seq").takeIf { it >= 0 }?.plus(1)
                    val contentIdx = insertCols.indexOf("message_content").takeIf { it >= 0 }?.plus(1)

                    val uname = md5ToUsername[tname.removePrefix("Msg_")]
                    val pCid = uname?.let { patchNameToId[it] }
                    val mCid = uname?.let { mergedNameToId[it] }
                    val sentLids = pCid?.let { patchSendByCid[it] } ?: emptySet()

                    var tableAdded = 0
                    var maxTs = 0L
                    pcon.rawQuery("SELECT $quotedSel FROM \"$tname\"", null).use { c ->
                        while (c.moveToNext()) {
                            val pLid = c.getLong(0)
                            val sid = sidIdx?.let { c.getString(it) ?: "" } ?: ""
                            val ltype = typeIdx?.let { c.getLong(it) } ?: 0L
                            val cts = ctsIdx?.let { c.getLong(it) } ?: 0L
                            val sseq = seqIdx?.let { c.getLong(it) } ?: 0L
                            val content = contentIdx?.let { c.getString(it) ?: "" } ?: ""

                            val hasRealSid = sid.isNotEmpty() && sid != "0"
                            if (hasRealSid && sid in existingSids) {
                                skippedMessages++
                                continue
                            }
                            val fp = msgFingerprint(ltype, cts, sseq, content)
                            if (!hasRealSid && fp in existingFps) {
                                skippedMessages++
                                continue
                            }

                            val cv = ContentValues()
                            insertCols.forEachIndexed { i, col ->
                                val srcIdx = i + 1
                                when (c.getType(srcIdx)) {
                                    android.database.Cursor.FIELD_TYPE_INTEGER -> cv.put(col, c.getLong(srcIdx))
                                    android.database.Cursor.FIELD_TYPE_FLOAT -> cv.put(col, c.getDouble(srcIdx))
                                    android.database.Cursor.FIELD_TYPE_BLOB -> cv.put(col, c.getBlob(srcIdx))
                                    android.database.Cursor.FIELD_TYPE_NULL -> cv.putNull(col)
                                    else -> cv.put(col, c.getString(srcIdx))
                                }
                            }
                            val newLid = mcon.insert("\"$tname\"", null, cv)
                            if (newLid > 0L) {
                                if (pLid in sentLids && mCid != null) {
                                    mcon.execSQL("INSERT OR IGNORE INTO SendInfo (chat_name_id, msg_local_id) VALUES (?, ?)", arrayOf(mCid, newLid))
                                }
                                if (hasRealSid) existingSids.add(sid)
                                existingFps.add(fp)
                                if (cts > maxTs) maxTs = cts
                                tableAdded++
                                addedMessages++
                            }
                        }
                    }
                    if (tableAdded > 0) {
                        touchedSessions++
                        if (uname != null && maxTs > 0L) {
                            val old = mergedSessions[uname]
                            if (old != null && maxTs > old.second) {
                                mcon.execSQL("UPDATE SessionTable SET last_timestamp = ? WHERE username = ?", arrayOf(maxTs, uname))
                            }
                        }
                    }
                }
                mcon.setTransactionSuccessful()
            } finally {
                mcon.endTransaction()
            }
        } finally {
            pcon.close()
            mcon.close()
        }

        var backupPath: String? = null
        if (createBackup) {
            val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date())
            val bak = File(baseDir, "foxmemory.db.bak_$stamp")
            baseDb.copyTo(bak, overwrite = true)
            backupPath = bak.absolutePath
        }
        atomicReplace(tmpDb, baseDb)

        progress?.invoke("正在增量复制新增媒体文件...", 0.65f)
        val (copiedMedia, skippedMedia) = mergeMediaDirs(baseDir, patchDir, skipWxgf)

        progress?.invoke("正在合并媒体索引清单 resource-report.jsonl ...", 0.74f)
        val addedRR = mergeResourceReport(baseDir, patchDir)

        val idx = buildIndexedDb(baseDir, skipWxgf) { msg, frac ->
            progress?.invoke(msg, 0.78f + frac * 0.19f)
        }
        writeSyncManifest(
            baseDir, "foxmemory_archive_merged", patchDir.absolutePath,
            mapOf(
                "sessions" to idx.sessions,
                "media_rows" to idx.mediaRows,
                "added_messages" to addedMessages,
                "skipped_messages" to skippedMessages,
                "copied_media" to copiedMedia,
                "backup_path" to (backupPath ?: "")
            )
        )
        progress?.invoke("合并完成：新增 $addedMessages 条消息、$copiedMedia 个媒体（跳过重复 $skippedMessages 条）", 1.0f)
        return ArchiveMergeResult(baseDir, patchDir, newSessions, touchedSessions, addedMessages, skippedMessages, copiedMedia, skippedMedia, addedRR, backupPath, idx)
    }

    private fun mergeMediaDirs(baseDir: File, patchDir: File, skipWxgf: Boolean): Pair<Int, Int> {
        var copied = 0
        var skipped = 0
        fun copyTree(srcRoot: File, dstRoot: File) {
            if (!srcRoot.isDirectory) return
            srcRoot.walkTopDown().forEach { src ->
                if (!src.isFile) return@forEach
                val fn = src.name
                if (fn.startsWith(".") || fn.endsWith(".tmp") || fn.endsWith(".part")) return@forEach
                if (skipWxgf && fn.lowercase(Locale.ROOT).endsWith(".wxgf")) {
                    skipped++
                    return@forEach
                }
                val rel = src.relativeTo(srcRoot).path
                val dst = File(dstRoot, rel)
                if (dst.isFile && dst.length() == src.length()) {
                    skipped++
                    return@forEach
                }
                runCatching {
                    dst.parentFile?.mkdirs()
                    src.copyTo(dst, overwrite = true)
                    copied++
                }
            }
        }
        listOf("media", "media-extra", "avatars").forEach { copyTree(File(patchDir, it), File(baseDir, it)) }
        patchDir.listFiles()?.forEach { child ->
            if (!child.isDirectory || child.name in listOf("media", "media-extra", "avatars")) return@forEach
            listOf("media", "media-extra", "avatars").forEach { sub ->
                val s = File(child, sub)
                if (s.isDirectory) copyTree(s, File(File(baseDir, child.name), sub))
            }
        }
        return copied to skipped
    }

    private fun mergeResourceReport(baseDir: File, patchDir: File): Int {
        val patchRR = File(patchDir, "resource-report.jsonl")
        if (!patchRR.isFile) return 0
        val baseRR = File(baseDir, "resource-report.jsonl")
        val seen = mutableSetOf<String>()
        if (baseRR.isFile) {
            baseRR.forEachLine(Charsets.UTF_8) { ln ->
                val t = ln.trim()
                if (t.isNotEmpty()) seen.add(resourceLineKey(t))
            }
        }
        val newLines = mutableListOf<String>()
        patchRR.forEachLine(Charsets.UTF_8) { ln ->
            val t = ln.trim()
            if (t.isNotEmpty() && seen.add(resourceLineKey(t))) {
                newLines.add(t)
            }
        }
        if (newLines.isNotEmpty()) {
            baseRR.appendText(newLines.joinToString("\n") + "\n", Charsets.UTF_8)
        }
        return newLines.size
    }

    private fun resourceLineKey(line: String): String {
        val obj = runCatching { JSONObject(line) }.getOrNull()
        val mid = obj?.optString("message_id")?.trim().orEmpty()
        if (mid.isNotEmpty()) {
            val firstPath = obj?.optJSONArray("resources")?.optJSONObject(0)?.optString("path").orEmpty()
            return "$mid|$firstPath"
        }
        return "h:${sha1Hex(line)}"
    }

    private fun writeSyncManifest(dir: File, sourceType: String, sourcePath: String, extra: Map<String, Any>) {
        val filesObj = JSONObject()
        var totalBytes = 0L
        listOf("foxmemory_indexed.db", "foxmemory.db", "resource-report.jsonl").forEach { name ->
            val f = File(dir, name)
            if (f.isFile) {
                filesObj.put(name, JSONObject().put("size", f.length()).put("mtime", f.lastModified() / 1000L))
                totalBytes += f.length()
            }
        }
        val manifest = JSONObject().apply {
            put("schema", "foxmemory-sync-v1")
            put("bundle_id", "com.ming.foxmemory")
            put("updated_at", System.currentTimeMillis() / 1000L)
            put("source_type", sourceType)
            put("source_path", sourcePath)
            put("files", filesObj)
            put("total_bytes", totalBytes)
            extra.forEach { (k, v) -> put(k, v) }
        }
        File(dir, "sync_manifest.json").writeText(manifest.toString(2), Charsets.UTF_8)
    }

    private fun ensureBaseTables(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE IF NOT EXISTS contact (username TEXT PRIMARY KEY, nick_name TEXT)")
        db.execSQL("CREATE TABLE IF NOT EXISTS SessionTable (username TEXT PRIMARY KEY, session_title TEXT, last_timestamp INTEGER)")
        db.execSQL("CREATE TABLE IF NOT EXISTS Name2Id (user_name TEXT NOT NULL UNIQUE)")
        db.execSQL("CREATE TABLE IF NOT EXISTS SendInfo (chat_name_id INTEGER NOT NULL, msg_local_id INTEGER NOT NULL, PRIMARY KEY (chat_name_id, msg_local_id))")
    }

    private fun createMsgTable(db: SQLiteDatabase, tname: String) {
        db.execSQL(
            """
            CREATE TABLE IF NOT EXISTS "$tname" (
                local_id INTEGER PRIMARY KEY AUTOINCREMENT,
                server_id TEXT,
                local_type INTEGER,
                sort_seq INTEGER,
                real_sender_id INTEGER,
                create_time INTEGER,
                message_content TEXT,
                compress_content BLOB
            )
            """.trimIndent()
        )
    }

    private fun ensureMsgTable(db: SQLiteDatabase, tname: String, srcDb: SQLiteDatabase) {
        if (tableExists(db, tname)) return
        srcDb.rawQuery("SELECT sql FROM sqlite_master WHERE type='table' AND name=?", arrayOf(tname)).use { c ->
            if (c.moveToFirst()) {
                val ddl = c.getString(0)
                if (!ddl.isNullOrBlank()) {
                    db.execSQL(ddl)
                    return
                }
            }
        }
        createMsgTable(db, tname)
    }

    private fun execScript(db: SQLiteDatabase, sql: String) {
        val sb = StringBuilder()
        for (line in sql.lineSequence()) {
            val t = line.trim()
            if (t.isEmpty() || t.equals("BEGIN;", true) || t.equals("COMMIT;", true)) continue
            sb.append(line).append('\n')
            if (t.endsWith(";")) {
                runCatching { db.execSQL(sb.toString()) }
                sb.clear()
            }
        }
    }

    private fun tableExists(db: SQLiteDatabase, name: String): Boolean =
        (queryLong(db, "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1", arrayOf(name)) ?: 0L) == 1L

    private fun listTables(db: SQLiteDatabase, prefix: String): List<String> {
        val out = mutableListOf<String>()
        db.rawQuery("SELECT name FROM sqlite_master WHERE type='table' AND name LIKE ?", arrayOf("$prefix%")).use { c ->
            while (c.moveToNext()) out.add(c.getString(0))
        }
        return out
    }

    private fun tableColumns(db: SQLiteDatabase, tableName: String): List<String> {
        val out = mutableListOf<String>()
        db.rawQuery("PRAGMA table_info(\"$tableName\")", null).use { c ->
            while (c.moveToNext()) out.add(c.getString(1))
        }
        return out
    }

    private fun queryLong(db: SQLiteDatabase, sql: String, args: Array<String>?): Long? {
        db.rawQuery(sql, args).use { c ->
            return if (c.moveToFirst()) c.getLong(0) else null
        }
    }

    private fun isEmojiLike(kind: String, role: String, lowerPath: String): Boolean =
        kind.lowercase(Locale.ROOT) in emojiKinds ||
            role.lowercase(Locale.ROOT) in emojiKinds ||
            emojiHints.any { lowerPath.contains(it) }

    private fun normalizeKind(rawKind: String?, localType: Long, relPath: String): String {
        val k = (rawKind ?: "").trim().lowercase(Locale.ROOT)
        val low = relPath.replace("\\", "/").lowercase(Locale.ROOT)
        if (localType == 47L || isEmojiLike(k, k, low)) return "emoji"
        if (k in setOf("image", "video", "voice", "file")) return k
        return when (localType) {
            3L -> "image"
            34L -> "voice"
            43L -> "video"
            else -> "file"
        }
    }

    private fun makePreview(localType: Long, content: String): String = when (localType) {
        3L -> "[图片]"
        34L -> "[语音]"
        43L -> "[视频]"
        47L -> "[动画表情]"
        10000L -> "[系统消息]"
        else -> content.replace('\n', ' ').trim().take(80).ifEmpty { "[消息]" }
    }

    private fun msgFingerprint(localType: Long, createTime: Long, sortSeq: Long, content: String): String =
        "$localType|$createTime|$sortSeq|${sha1Hex(content)}"

    private fun md5Hex(input: String): String =
        MessageDigest.getInstance("MD5").digest(input.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

    private fun sha1Hex(input: String): String =
        MessageDigest.getInstance("SHA-1").digest(input.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }

    private fun buildResourceJsonLine(mid: String, kind: String, relPath: String, name: String): String {
        val resObj = JSONObject()
            .put("kind", kind)
            .put("path", relPath)
            .put("role", kind)
            .put("status", "available")
            .put("name", name)
        return JSONObject()
            .put("message_id", mid)
            .put("kind", kind)
            .put("status", "available")
            .put("resources", JSONArray().put(resObj))
            .toString()
    }

    private fun atomicReplace(tmp: File, dst: File) {
        if (dst.exists()) dst.delete()
        if (!tmp.renameTo(dst)) {
            tmp.copyTo(dst, overwrite = true)
            tmp.delete()
        }
    }
}
