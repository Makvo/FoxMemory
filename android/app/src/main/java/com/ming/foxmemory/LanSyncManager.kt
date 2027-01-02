package com.ming.foxmemory

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Handler
import android.net.wifi.WifiManager
import android.os.Looper
import android.os.PowerManager
import org.json.JSONArray
import org.json.JSONObject
import java.io.BufferedInputStream
import java.io.BufferedOutputStream
import java.io.BufferedReader
import java.io.File
import java.io.FileInputStream
import java.io.InputStreamReader
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.ServerSocket
import java.net.Socket
import java.net.URL
import java.net.URLDecoder
import java.net.URLEncoder
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import kotlin.random.Random

data class DiscoveredPeer(
    val name: String,
    val host: String,
    val port: Int
) {
    val id: String get() = "$name@$host:$port"
}

data class TransferProgress(
    val isPulling: Boolean = false,
    val doneFiles: Int = 0,
    val totalFiles: Int = 0,
    val doneBytes: Long = 0L,
    val totalBytes: Long = 0L,
    val currentFile: String = "",
    val speedBps: Double = 0.0
) {
    val fraction: Float
        get() = when {
            totalBytes > 0L -> (doneBytes.toDouble() / totalBytes.toDouble()).toFloat().coerceIn(0f, 1f)
            totalFiles > 0 -> (doneFiles.toFloat() / totalFiles.toFloat()).coerceIn(0f, 1f)
            else -> 0f
        }
}

/**
 * Cross-platform LAN handshake & Wi-Fi transfer manager implementing FoxSync v1.
 * Transfers both database/vault files AND media/ + media-extra/ recursively with live progress.
 */
class LanSyncManager(private val context: Context) {
    companion object {
        const val SERVICE_TYPE = "_foxmemory._tcp."
        const val PROTOCOL = "foxmemory-sync-v1"
        val SHAREABLE_FILES = listOf(
            "foxmemory_indexed.db.enc",
            "foxmemory_indexed.db",
            "foxmemory.db.enc",
            "foxmemory.db",
            "foxmemory_vault.json",
            "sync_manifest.json"
        )
        val MEDIA_DIRS = listOf("media", "media-extra", "avatars")

        fun isSafeRelPath(rel: String): Boolean {
            if (rel.isBlank() || rel.startsWith("/") || rel.contains("\\")) return false
            val parts = rel.split("/").filter { it.isNotEmpty() }
            if (parts.isEmpty() || parts.any { it == "." || it == ".." }) return false
            if (parts.size == 1 && parts[0] in SHAREABLE_FILES) return true
            if (parts.size >= 2 && parts[0] in MEDIA_DIRS) return true
            // WeFlow layout: <session_folder>/(media|media-extra|avatars)/...
            if (parts.size >= 3 && parts[1] in MEDIA_DIRS) return true
            return false
        }
    }

    private val mainHandler = Handler(Looper.getMainLooper())
    private val nsdManager = context.getSystemService(Context.NSD_SERVICE) as NsdManager
    private val executor = Executors.newCachedThreadPool()

    private var serverSocket: ServerSocket? = null
    private var registrationListener: NsdManager.RegistrationListener? = null
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private var isResolving = false
    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    private fun acquireKeepAwake(title: String, text: String) {
        try {
            if (wakeLock == null) {
                val pm = context.applicationContext.getSystemService(Context.POWER_SERVICE) as PowerManager
                wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "FoxMemory:FoxSyncWakeLock")
                wakeLock?.setReferenceCounted(false)
            }
            if (wakeLock?.isHeld != true) wakeLock?.acquire(4 * 60 * 60 * 1000L)
        } catch (_: Exception) {
        }
        try {
            if (wifiLock == null) {
                val wm = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                wifiLock = wm.createWifiLock(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, "FoxMemory:FoxSyncWifiLock")
                wifiLock?.setReferenceCounted(false)
            }
            if (wifiLock?.isHeld != true) wifiLock?.acquire()
        } catch (_: Exception) {
        }
        try {
            TransferForegroundService.start(context.applicationContext, title, text)
        } catch (_: Exception) {
        }
    }

    private fun releaseKeepAwakeIfIdle(forcePullDone: Boolean = false) {
        if (isHosting && !forcePullDone) return
        if (!isHosting) {
            try {
                if (wakeLock?.isHeld == true) wakeLock?.release()
            } catch (_: Exception) {
            }
            try {
                if (wifiLock?.isHeld == true) wifiLock?.release()
            } catch (_: Exception) {
            }
            TransferForegroundService.stop(context.applicationContext)
        }
    }

    @Volatile
    var isHosting: Boolean = false
        private set

    @Volatile
    var hostingPort: Int = 0
        private set

    @Volatile
    var pinCode: String = generatePin()
        private set

    @Volatile
    var isBrowsing: Boolean = false
        private set

    @Volatile
    private var cancelPullFlag = false

    private val sentFilesCount = AtomicInteger(0)
    private val sentBytesCount = AtomicLong(0L)
    @Volatile
    private var lastSentFileName = ""

    private var currentRootDir: File? = null
    private var currentAccountName: String = "默认账号"
    private var currentFilteredPackage: FilteredSharePackage? = null
    @Volatile
    var filteredSessionCount: Int = 0
        private set

    var onPeersChanged: ((List<DiscoveredPeer>) -> Unit)? = null
    var onStatusChanged: ((String) -> Unit)? = null
    var onProgressChanged: ((TransferProgress) -> Unit)? = null
    var onSendStatsChanged: ((Int, Long, String) -> Unit)? = null

    private val peersMap = LinkedHashMap<String, DiscoveredPeer>()

    private fun generatePin(): String = "%04d".format(Random.nextInt(0, 10000))

    fun localIpAddress(): String? {
        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return null
            for (intf in interfaces) {
                if (!intf.isUp || intf.isLoopback) continue
                val addrs = intf.inetAddresses
                while (addrs.hasMoreElements()) {
                    val addr = addrs.nextElement()
                    if (addr is Inet4Address && !addr.isLoopbackAddress) {
                        val ip = addr.hostAddress ?: continue
                        if (!ip.startsWith("169.254.")) return ip
                    }
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun enumerateShareableFiles(dir: File): List<Pair<String, Long>> {
        val result = mutableListOf<Pair<String, Long>>()
        val seen = HashSet<String>()
        val basePath = dir.canonicalPath + File.separator

        fun walkMediaDir(mDir: File) {
            if (!mDir.isDirectory) return
            mDir.walkTopDown()
                .filter { it.isFile && !it.name.startsWith(".") && !it.name.endsWith(".tmp") && !it.name.endsWith(".part") }
                .forEach { f ->
                    val cp = f.canonicalPath
                    if (cp.startsWith(basePath)) {
                        val rel = cp.removePrefix(basePath).replace(File.separatorChar, '/')
                        if (seen.add(rel)) {
                            result.add(rel to f.length())
                        }
                    }
                }
        }

        for (name in SHAREABLE_FILES) {
            val f = File(dir, name)
            if (f.isFile && seen.add(name)) result.add(name to f.length())
        }
        for (mdir in MEDIA_DIRS) {
            walkMediaDir(File(dir, mdir))
        }
        // Also scan WeFlow per-session folders: <session_folder>/(media|media-extra|avatars)/...
        dir.listFiles()?.sortedBy { it.name }?.forEach { child ->
            if (!child.isDirectory || child.name.startsWith(".") || child.name in MEDIA_DIRS) return@forEach
            for (mdir in MEDIA_DIRS) {
                walkMediaDir(File(child, mdir))
            }
        }
        return result
    }

    fun startHosting(rootDir: File, accountName: String, filteredPackage: FilteredSharePackage? = null) {
        stopHosting()
        currentRootDir = rootDir
        currentAccountName = accountName
        currentFilteredPackage = filteredPackage
        filteredSessionCount = filteredPackage?.sessionCount ?: 0
        pinCode = generatePin()
        sentFilesCount.set(0)
        sentBytesCount.set(0L)
        lastSentFileName = ""

        try {
            val ss = ServerSocket(0)
            serverSocket = ss
            hostingPort = ss.localPort
            isHosting = true
            registerNsdService(hostingPort)
            val ip = localIpAddress() ?: "本机局域网IP"
            acquireKeepAwake("FoxMemory 正在共享", "$ip:$hostingPort · PIN $pinCode")
            val scopeText = if (filteredSessionCount > 0) "仅 $filteredSessionCount 个已选联系人" else "含 media 媒体"
            postStatus("已开启共享（$scopeText）：$ip:$hostingPort（PIN $pinCode）")

            executor.execute {
                while (!ss.isClosed) {
                    try {
                        val client = ss.accept()
                        executor.execute { handleClient(client) }
                    } catch (_: Exception) {
                        break
                    }
                }
            }
        } catch (e: Exception) {
            isHosting = false
            postStatus("开启共享失败：${e.message}")
        }
    }

    fun stopHosting() {
        isHosting = false
        hostingPort = 0
        try {
            registrationListener?.let { nsdManager.unregisterService(it) }
        } catch (_: Exception) {
        }
        registrationListener = null
        try {
            serverSocket?.close()
        } catch (_: Exception) {
        }
        serverSocket = null
        currentFilteredPackage?.cleanup()
        currentFilteredPackage = null
        filteredSessionCount = 0
        releaseKeepAwakeIfIdle()
    }

    private fun registerNsdService(port: Int) {
        val deviceName = "${Build.MODEL.ifBlank { "Android" }}-FoxMemory"
        val info = NsdServiceInfo().apply {
            serviceName = deviceName
            serviceType = SERVICE_TYPE
            this.port = port
        }
        val listener = object : NsdManager.RegistrationListener {
            override fun onRegistrationFailed(serviceInfo: NsdServiceInfo?, errorCode: Int) {
                postStatus("局域网广播注册失败（错误码 $errorCode）")
            }

            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo?, errorCode: Int) {}
            override fun onServiceRegistered(serviceInfo: NsdServiceInfo?) {}
            override fun onServiceUnregistered(serviceInfo: NsdServiceInfo?) {}
        }
        registrationListener = listener
        try {
            nsdManager.registerService(info, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (_: Exception) {
        }
    }

    fun startBrowsing() {
        stopBrowsing()
        peersMap.clear()
        postPeers()
        val listener = object : NsdManager.DiscoveryListener {
            override fun onStartDiscoveryFailed(serviceType: String?, errorCode: Int) {
                isBrowsing = false
                postStatus("搜索附近设备失败（错误码 $errorCode）")
            }

            override fun onStopDiscoveryFailed(serviceType: String?, errorCode: Int) {}

            override fun onDiscoveryStarted(serviceType: String?) {
                isBrowsing = true
                postStatus("正在搜索同一 Wi-Fi 下的 FoxMemory 设备…")
            }

            override fun onDiscoveryStopped(serviceType: String?) {
                isBrowsing = false
            }

            override fun onServiceFound(serviceInfo: NsdServiceInfo?) {
                val info = serviceInfo ?: return
                if (!info.serviceType.contains("_foxmemory._tcp")) return
                if (isResolving) return
                isResolving = true
                try {
                    nsdManager.resolveService(info, object : NsdManager.ResolveListener {
                        override fun onResolveFailed(si: NsdServiceInfo?, errorCode: Int) {
                            isResolving = false
                        }

                        override fun onServiceResolved(si: NsdServiceInfo?) {
                            isResolving = false
                            val resolved = si ?: return
                            val host = resolved.host?.hostAddress ?: return
                            val peer = DiscoveredPeer(resolved.serviceName, host, resolved.port)
                            if (resolved.port == hostingPort && host == localIpAddress()) return
                            peersMap[peer.id] = peer
                            postPeers()
                        }
                    })
                } catch (_: Exception) {
                    isResolving = false
                }
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo?) {
                val name = serviceInfo?.serviceName ?: return
                val keys = peersMap.keys.filter { it.startsWith("$name@") }
                keys.forEach { peersMap.remove(it) }
                postPeers()
            }
        }
        discoveryListener = listener
        try {
            nsdManager.discoverServices(SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (e: Exception) {
            postStatus("启动搜索失败：${e.message}")
        }
    }

    fun stopBrowsing() {
        isBrowsing = false
        try {
            discoveryListener?.let { nsdManager.stopServiceDiscovery(it) }
        } catch (_: Exception) {
        }
        discoveryListener = null
    }

    fun cancelPull() {
        cancelPullFlag = true
    }

    fun stopAll() {
        cancelPullFlag = true
        stopHosting()
        stopBrowsing()
    }

    private fun handleClient(socket: Socket) {
        socket.use { s ->
            try {
                s.soTimeout = 30_000
                val reader = BufferedReader(InputStreamReader(BufferedInputStream(s.getInputStream()), Charsets.UTF_8))
                val out = BufferedOutputStream(s.getOutputStream())
                val requestLine = reader.readLine() ?: return
                val parts = requestLine.split(" ")
                if (parts.size < 2) return
                val target = parts[1]

                var headerPin: String? = null
                var rangeHeader: String? = null
                while (true) {
                    val line = reader.readLine() ?: break
                    if (line.isEmpty()) break
                    val idx = line.indexOf(':')
                    if (idx > 0) {
                        val k = line.substring(0, idx).trim()
                        val v = line.substring(idx + 1).trim()
                        if (k.equals("X-Fox-Pin", ignoreCase = true)) headerPin = v
                        if (k.equals("Range", ignoreCase = true)) rangeHeader = v
                    }
                }

                val path = target.substringBefore('?')
                val query = target.substringAfter('?', "")
                val params = parseQuery(query)
                val providedPin = params["pin"] ?: params["token"] ?: headerPin ?: ""

                if (providedPin != pinCode) {
                    sendJson(out, 403, "Forbidden", JSONObject().put("ok", false).put("error", "PIN 不正确"))
                    return
                }

                val dir = currentRootDir ?: run {
                    sendJson(out, 404, "Not Found", JSONObject().put("ok", false).put("error", "未找到共享目录"))
                    return
                }

                when (path) {
                    "/fx/hello" -> {
                        val pkg = currentFilteredPackage
                        val items = if (pkg != null) {
                            val list = mutableListOf<Pair<String, Long>>()
                            if (pkg.stagedDbFile.isFile) {
                                list.add(pkg.dbName to pkg.stagedDbFile.length())
                            }
                            for ((ename, efile) in pkg.extraFiles.toSortedMap()) {
                                if (efile.isFile) {
                                    list.add(ename to efile.length())
                                }
                            }
                            val basePrefix = dir.canonicalPath + File.separator
                            for (rel in pkg.allowedMediaPaths.sorted()) {
                                if (!isSafeRelPath(rel)) continue
                                val mf = File(dir, rel)
                                if (mf.canonicalPath.startsWith(basePrefix) && mf.isFile) {
                                    list.add(rel to mf.length())
                                }
                            }
                            list
                        } else {
                            enumerateShareableFiles(dir)
                        }
                        val filesArr = JSONArray()
                        var totalBytes = 0L
                        for ((name, size) in items) {
                            filesArr.put(JSONObject().put("name", name).put("size", size))
                            totalBytes += size
                        }
                        val payload = JSONObject()
                            .put("ok", true)
                            .put("protocol", PROTOCOL)
                            .put("device", Build.MODEL.ifBlank { "Android" })
                            .put("platform", "android")
                            .put("account", currentAccountName)
                            .put("total_files", items.size)
                            .put("total_bytes", totalBytes)
                            .put("files", filesArr)
                        sendJson(out, 200, "OK", payload)
                    }

                    "/fx/file" -> {
                        val fileName = params["name"] ?: ""
                        if (!isSafeRelPath(fileName)) {
                            sendJson(out, 403, "Forbidden", JSONObject().put("ok", false).put("error", "不允许访问该路径"))
                            return
                        }
                        val pkg = currentFilteredPackage
                        val f = if (pkg != null) {
                            when {
                                fileName == pkg.dbName -> pkg.stagedDbFile
                                fileName in pkg.extraFiles -> pkg.extraFiles[fileName]!!
                                fileName in pkg.allowedMediaPaths -> {
                                    val candidate = File(dir, fileName)
                                    val basePrefix = dir.canonicalPath + File.separator
                                    if (!candidate.canonicalPath.startsWith(basePrefix)) {
                                        sendJson(out, 403, "Forbidden", JSONObject().put("ok", false).put("error", "非法路径"))
                                        return
                                    }
                                    candidate
                                }
                                else -> {
                                    sendJson(out, 403, "Forbidden", JSONObject().put("ok", false).put("error", "未授权共享该文件"))
                                    return
                                }
                            }
                        } else {
                            val candidate = File(dir, fileName)
                            val basePrefix = dir.canonicalPath + File.separator
                            if (!candidate.canonicalPath.startsWith(basePrefix)) {
                                sendJson(out, 403, "Forbidden", JSONObject().put("ok", false).put("error", "非法路径"))
                                return
                            }
                            candidate
                        }
                        if (!f.isFile) {
                            sendJson(out, 404, "Not Found", JSONObject().put("ok", false).put("error", "文件不存在"))
                            return
                        }
                        val fileSize = f.length()
                        var startOffset = 0L
                        if (rangeHeader != null && rangeHeader!!.lowercase().startsWith("bytes=")) {
                            val spec = rangeHeader!!.substring(6).substringBefore(',').trim()
                            val startStr = spec.substringBefore('-').trim()
                            val parsed = startStr.toLongOrNull()
                            if (parsed != null && parsed in 0L until fileSize) {
                                startOffset = parsed
                            }
                        }
                        val remaining = fileSize - startOffset
                        val header = buildString {
                            if (startOffset > 0L) {
                                append("HTTP/1.1 206 Partial Content\r\n")
                                append("Content-Range: bytes $startOffset-${fileSize - 1}/$fileSize\r\n")
                            } else {
                                append("HTTP/1.1 200 OK\r\n")
                            }
                            append("Accept-Ranges: bytes\r\n")
                            append("Content-Type: application/octet-stream\r\n")
                            append("Content-Length: $remaining\r\n")
                            append("Connection: close\r\n\r\n")
                        }
                        out.write(header.toByteArray(Charsets.UTF_8))
                        var sentForFile = 0L
                        FileInputStream(f).use { input ->
                            if (startOffset > 0L) {
                                var skipped = 0L
                                while (skipped < startOffset) {
                                    val s = input.skip(startOffset - skipped)
                                    if (s <= 0L) break
                                    skipped += s
                                }
                            }
                            val buf = ByteArray(64 * 1024)
                            while (true) {
                                val read = input.read(buf)
                                if (read <= 0) break
                                out.write(buf, 0, read)
                                sentForFile += read
                            }
                        }
                        out.flush()
                        val fc = sentFilesCount.incrementAndGet()
                        val bc = sentBytesCount.addAndGet(sentForFile)
                        lastSentFileName = fileName
                        mainHandler.post { onSendStatsChanged?.invoke(fc, bc, fileName) }
                    }

                    else -> sendJson(out, 404, "Not Found", JSONObject().put("ok", false).put("error", "未知接口"))
                }
            } catch (_: Exception) {
            }
        }
    }

    private fun sendJson(out: BufferedOutputStream, code: Int, reason: String, body: JSONObject) {
        val bytes = body.toString().toByteArray(Charsets.UTF_8)
        val header = buildString {
            append("HTTP/1.1 $code $reason\r\n")
            append("Content-Type: application/json; charset=utf-8\r\n")
            append("Content-Length: ${bytes.size}\r\n")
            append("Connection: close\r\n\r\n")
        }
        out.write(header.toByteArray(Charsets.UTF_8))
        out.write(bytes)
        out.flush()
    }

    private fun parseQuery(query: String): Map<String, String> {
        if (query.isBlank()) return emptyMap()
        val map = mutableMapOf<String, String>()
        for (pair in query.split('&')) {
            val idx = pair.indexOf('=')
            if (idx <= 0) continue
            val k = URLDecoder.decode(pair.substring(0, idx), "UTF-8")
            val v = URLDecoder.decode(pair.substring(idx + 1), "UTF-8")
            map[k] = v
        }
        return map
    }

    fun pullFromPeer(
        host: String,
        port: Int,
        pin: String,
        targetDir: File
    ): Result<Pair<String, Int>> = runCatching {
        cancelPullFlag = false
        acquireKeepAwake("FoxMemory 正在接收数据", "正在握手连接…")
        postProgress(TransferProgress(isPulling = true, currentFile = "正在握手..."))
        val cleanHost = host.trim()
        val cleanPin = URLEncoder.encode(pin.trim(), "UTF-8")
        val helloUrl = URL("http://$cleanHost:$port/fx/hello?pin=$cleanPin")
        val helloConn = (helloUrl.openConnection() as HttpURLConnection).apply {
            connectTimeout = 8_000
            readTimeout = 15_000
            requestMethod = "GET"
            setRequestProperty("X-Fox-Pin", pin.trim())
        }
        val helloCode = helloConn.responseCode
        val helloText = (if (helloCode in 200..299) helloConn.inputStream else helloConn.errorStream)
            ?.bufferedReader(Charsets.UTF_8)?.use { it.readText() } ?: ""
        helloConn.disconnect()

        if (helloCode !in 200..299) {
            throw IllegalStateException("握手失败（HTTP $helloCode），请检查 PIN 或对方是否仍在共享")
        }
        val obj = JSONObject(helloText)
        if (!obj.optBoolean("ok", false)) {
            throw IllegalStateException(obj.optString("error", "对方拒绝握手"))
        }
        val device = obj.optString("device", cleanHost)
        val rawFiles = obj.optJSONArray("files") ?: JSONArray()
        val items = mutableListOf<Pair<String, Long>>()
        for (i in 0 until rawFiles.length()) {
            val item = rawFiles.getJSONObject(i)
            val name = item.optString("name", "").trim()
            if (!isSafeRelPath(name)) continue
            items.add(name to item.optLong("size", 0L))
        }
        if (items.isEmpty()) {
            throw IllegalStateException("对方当前账号暂无可传输的数据库或媒体文件")
        }

        targetDir.mkdirs()
        val totalFiles = items.size
        val totalBytes = items.sumOf { it.second }
        var doneFiles = 0
        var doneBytes = 0L
        val startMs = System.currentTimeMillis()
        var lastEmitMs = 0L

        for ((name, expectedSize) in items) {
            if (cancelPullFlag) {
                throw IllegalStateException("已取消接收")
            }
            val dest = File(targetDir, name)
            dest.parentFile?.mkdirs()

            // Resume: skip identical-size file already present
            if (expectedSize > 0L && dest.isFile && dest.length() == expectedSize) {
                doneFiles++
                doneBytes += expectedSize
                val now = System.currentTimeMillis()
                if (now - lastEmitMs > 120 || doneFiles == totalFiles) {
                    lastEmitMs = now
                    val elapsedSec = ((now - startMs).coerceAtLeast(100L)) / 1000.0
                    postProgress(
                        TransferProgress(
                            isPulling = true,
                            doneFiles = doneFiles,
                            totalFiles = totalFiles,
                            doneBytes = doneBytes,
                            totalBytes = totalBytes,
                            currentFile = "已存在跳过: $name",
                            speedBps = doneBytes / elapsedSec
                        )
                    )
                }
                continue
            }

            val tmp = File(dest.parentFile, ".${dest.name}.part")
            val existingPart = if (tmp.isFile && (expectedSize == 0L || tmp.length() < expectedSize)) tmp.length() else 0L
            val encName = URLEncoder.encode(name, "UTF-8")
            val fileUrl = URL("http://$cleanHost:$port/fx/file?name=$encName&pin=$cleanPin")
            val conn = (fileUrl.openConnection() as HttpURLConnection).apply {
                connectTimeout = 8_000
                readTimeout = 120_000
                requestMethod = "GET"
                setRequestProperty("X-Fox-Pin", pin.trim())
                if (existingPart > 0L) setRequestProperty("Range", "bytes=$existingPart-")
            }
            if (conn.responseCode in 200..299) {
                val isPartial = conn.responseCode == 206 && existingPart > 0L
                if (isPartial) doneBytes += existingPart
                conn.inputStream.use { input ->
                    java.io.FileOutputStream(tmp, isPartial).use { output ->
                        val buf = ByteArray(64 * 1024)
                        while (true) {
                            if (cancelPullFlag) {
                                // Keep .part for resume!
                                conn.disconnect()
                                throw IllegalStateException("已暂停接收（已保留进度）")
                            }
                            val r = input.read(buf)
                            if (r <= 0) break
                            output.write(buf, 0, r)
                            doneBytes += r
                            val now = System.currentTimeMillis()
                            if (now - lastEmitMs > 120) {
                                lastEmitMs = now
                                val elapsedSec = ((now - startMs).coerceAtLeast(100L)) / 1000.0
                                postProgress(
                                    TransferProgress(
                                        isPulling = true,
                                        doneFiles = doneFiles,
                                        totalFiles = totalFiles,
                                        doneBytes = doneBytes,
                                        totalBytes = totalBytes,
                                        currentFile = name,
                                        speedBps = doneBytes / elapsedSec
                                    )
                                )
                            }
                        }
                    }
                }
                if (dest.exists()) dest.delete()
                tmp.renameTo(dest)
                doneFiles++
            }
            conn.disconnect()
        }

        postProgress(
            TransferProgress(
                isPulling = false,
                doneFiles = doneFiles,
                totalFiles = totalFiles,
                doneBytes = doneBytes,
                totalBytes = totalBytes,
                currentFile = "传输完成"
            )
        )
        device to doneFiles
    }.onFailure {
        postProgress(TransferProgress(isPulling = false))
    }

    private fun postPeers() {
        val snapshot = peersMap.values.toList()
        mainHandler.post { onPeersChanged?.invoke(snapshot) }
    }

    private fun postStatus(msg: String) {
        mainHandler.post { onStatusChanged?.invoke(msg) }
    }

    private fun postProgress(p: TransferProgress) {
        if (p.isPulling) {
            val pct = (p.fraction * 100).toInt()
            val text = if (p.totalFiles > 0) "${p.doneFiles}/${p.totalFiles} · ${p.currentFile}" else p.currentFile
            TransferForegroundService.update(
                context.applicationContext,
                "FoxMemory Wi-Fi 接收中 ($pct%)",
                text,
                pct,
                indeterminate = p.totalFiles == 0
            )
        } else {
            releaseKeepAwakeIfIdle(forcePullDone = true)
        }
        mainHandler.post { onProgressChanged?.invoke(p) }
    }
}
