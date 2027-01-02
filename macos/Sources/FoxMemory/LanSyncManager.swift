import Foundation
import Network
import CryptoKit
import SwiftUI

struct DiscoveredPeer: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
}

final class LanSyncManager: ObservableObject {
    static let serviceType = "_foxmemory._tcp"
    static let shareableFiles = [
        "foxmemory_indexed.db.enc",
        "foxmemory_indexed.db",
        "foxmemory.db.enc",
        "foxmemory.db",
        "foxmemory_vault.json",
        "sync_manifest.json"
    ]
    static let mediaDirs = ["media", "media-extra", "avatars"]

    @Published var isHosting = false
    @Published var hostPort: UInt16 = 0
    @Published var pinCode = ""
    @Published var isBrowsing = false
    @Published var peers: [DiscoveredPeer] = []
    @Published var statusText = ""

    // Receiver progress
    @Published var isPulling = false
    @Published var pullProgress: Double = 0
    @Published var doneFiles = 0
    @Published var totalFiles = 0
    @Published var doneBytes: Int64 = 0
    @Published var totalBytes: Int64 = 0
    @Published var currentFile = ""
    @Published var transferSpeedText = ""

    // Sender progress
    @Published var sentFiles = 0
    @Published var sentBytes: Int64 = 0
    @Published var lastSentFile = ""
    @Published var filteredSessionCount = 0

    private var listener: NWListener?
    private var browser: NWBrowser?
    private var hostedDir: URL?
    private var hostedAccountName: String = "默认账号"
    private var filteredPackage: FilteredSharePackage?
    private let queue = DispatchQueue(label: "foxmemory.lansync.queue", qos: .userInitiated)
    private var cancelPullFlag = false
    private var keepAwakeActivity: NSObjectProtocol?
    private var activeResolveConnection: NWConnection?

    private func updateKeepAwake() {
        let shouldKeep = isHosting || isPulling
        DispatchQueue.main.async {
            if shouldKeep {
                if self.keepAwakeActivity == nil {
                    self.keepAwakeActivity = ProcessInfo.processInfo.beginActivity(options: .idleSystemSleepDisabled, reason: "FoxSync 局域网传输")
                }
            } else if let act = self.keepAwakeActivity {
                ProcessInfo.processInfo.endActivity(act)
                self.keepAwakeActivity = nil
            }
        }
    }

    static func isSafeRelPath(_ rel: String) -> Bool {
        if rel.isEmpty || rel.hasPrefix("/") || rel.contains("\\") { return false }
        let parts = rel.split(separator: "/").map(String.init)
        if parts.isEmpty || parts.contains(".") || parts.contains("..") { return false }
        if parts.count == 1 && shareableFiles.contains(parts[0]) { return true }
        if parts.count >= 2 && mediaDirs.contains(parts[0]) { return true }
        // WeFlow layout: <session_folder>/(media|media-extra|avatars)/...
        if parts.count >= 3 && mediaDirs.contains(parts[1]) { return true }
        return false
    }

    static func enumerateShareableFiles(in dir: URL) -> [[String: Any]] {
        let fm = FileManager.default
        var results: [[String: Any]] = []
        var seen = Set<String>()
        let basePath = dir.standardizedFileURL.path
        let prefix = basePath.hasSuffix("/") ? basePath : basePath + "/"

        func walkMediaDir(_ mURL: URL) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: mURL.path, isDirectory: &isDir), isDir.boolValue,
                  let enumerator = fm.enumerator(
                    at: mURL,
                    includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
                    options: [.skipsHiddenFiles]
                  ) else { return }
            for case let fileURL as URL in enumerator {
                let name = fileURL.lastPathComponent
                if name.hasSuffix(".tmp") || name.hasSuffix(".part") { continue }
                guard let rv = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                      rv.isRegularFile == true else { continue }
                let fullPath = fileURL.standardizedFileURL.path
                guard fullPath.hasPrefix(prefix) else { continue }
                let rel = String(fullPath.dropFirst(prefix.count))
                if seen.insert(rel).inserted {
                    let size = Int64(rv.fileSize ?? 0)
                    results.append(["name": rel, "size": size])
                }
            }
        }

        for name in shareableFiles {
            let url = dir.appendingPathComponent(name)
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = (attrs[.size] as? NSNumber)?.int64Value,
               seen.insert(name).inserted {
                results.append(["name": name, "size": size])
            }
        }
        for mdir in mediaDirs {
            walkMediaDir(dir.appendingPathComponent(mdir))
        }
        // Also scan WeFlow per-session folders: <session_folder>/(media|media-extra|avatars)/...
        if let children = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let rv = try? child.resourceValues(forKeys: [.isDirectoryKey])
                guard rv?.isDirectory == true, !mediaDirs.contains(child.lastPathComponent) else { continue }
                for mdir in mediaDirs {
                    walkMediaDir(child.appendingPathComponent(mdir))
                }
            }
        }
        return results
    }

    func startHosting(directory: URL, accountName: String, filteredPackage: FilteredSharePackage? = nil) {
        stopHosting()
        let pin = String(format: "%04d", Int.random(in: 0...9999))
        self.pinCode = pin
        self.hostedDir = directory
        self.hostedAccountName = accountName
        self.filteredPackage = filteredPackage
        self.filteredSessionCount = filteredPackage?.sessionCount ?? 0
        self.sentFiles = 0
        self.sentBytes = 0
        self.lastSentFile = ""

        do {
            let listener = try NWListener(using: .tcp)
            let deviceName = (Host.current().localizedName ?? "Mac")
            listener.service = NWListener.Service(name: "FoxMemory-\(deviceName)", type: Self.serviceType)
            listener.stateUpdateHandler = { [weak self] state in
                DispatchQueue.main.async {
                    guard let self else { return }
                    switch state {
                    case .ready:
                        self.isHosting = true
                        self.hostPort = listener.port?.rawValue ?? 0
                        self.updateKeepAwake()
                        let scopeText = self.filteredSessionCount > 0 ? "仅 \(self.filteredSessionCount) 个已选联系人" : "含 media 媒体"
                        self.statusText = "正在广播（\(scopeText) · 配对码 \(self.pinCode) · 端口 \(self.hostPort)）"
                    case .failed(let err):
                        self.isHosting = false
                        self.updateKeepAwake()
                        self.statusText = "开启共享失败：\(err.localizedDescription)"
                    default:
                        break
                    }
                }
            }
            listener.newConnectionHandler = { [weak self] conn in
                self?.handleIncomingConnection(conn)
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            statusText = "无法启动本地服务：\(error.localizedDescription)"
        }
    }

    func stopHosting() {
        listener?.cancel()
        listener = nil
        isHosting = false
        hostPort = 0
        filteredPackage?.cleanup()
        filteredPackage = nil
        filteredSessionCount = 0
        updateKeepAwake()
    }

    func startBrowsing() {
        stopBrowsing()
        let browser = NWBrowser(for: .bonjour(type: Self.serviceType, domain: nil), using: .tcp)
        browser.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                if case .ready = state {
                    self?.isBrowsing = true
                } else if case .failed(let err) = state {
                    self?.isBrowsing = false
                    self?.statusText = "发现设备失败：\(err.localizedDescription)"
                }
            }
        }
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            let found = results.compactMap { res -> DiscoveredPeer? in
                guard case .service(let name, _, _, _) = res.endpoint else { return nil }
                return DiscoveredPeer(id: name, name: name, endpoint: res.endpoint)
            }.sorted { $0.name < $1.name }
            DispatchQueue.main.async {
                self?.peers = found
            }
        }
        self.browser = browser
        browser.start(queue: queue)
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        isBrowsing = false
        peers = []
    }

    func cancelPull() {
        cancelPullFlag = true
    }

    func stopAll() {
        cancelPullFlag = true
        stopHosting()
        stopBrowsing()
    }

    private func handleIncomingConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, err in
            guard let self, err == nil, let data, let req = String(data: data, encoding: .utf8) else {
                conn.cancel()
                return
            }
            let firstLine = req.components(separatedBy: "\r\n").first ?? ""
            let parts = firstLine.split(separator: " ")
            guard parts.count >= 2 else {
                conn.cancel()
                return
            }
            let rawPath = String(parts[1])
            let comps = URLComponents(string: "http://local\(rawPath)")
            let path = comps?.path ?? ""
            let queryItems = comps?.queryItems ?? []
            var pin = queryItems.first(where: { $0.name == "pin" })?.value ?? ""
            if pin.isEmpty {
                for line in req.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("x-fox-pin:") {
                        pin = line.dropFirst("x-fox-pin:".count).trimmingCharacters(in: .whitespaces)
                        break
                    }
                }
            }

            guard pin == self.pinCode else {
                self.sendJSON(conn, status: "403 Forbidden", body: ["ok": false, "error": "配对码错误"])
                return
            }
            guard let dir = self.hostedDir else {
                self.sendJSON(conn, status: "500 Internal Server Error", body: ["ok": false, "error": "无可用目录"])
                return
            }

            if path == "/fx/hello" {
                let files: [[String: Any]]
                if let pkg = self.filteredPackage {
                    var list: [[String: Any]] = []
                    if let attrs = try? FileManager.default.attributesOfItem(atPath: pkg.stagedDBURL.path),
                       let size = (attrs[.size] as? NSNumber)?.int64Value {
                        list.append(["name": pkg.dbName, "size": size])
                    }
                    for (ename, eurl) in pkg.extraFiles.sorted(by: { $0.key < $1.key }) {
                        if let attrs = try? FileManager.default.attributesOfItem(atPath: eurl.path),
                           let size = (attrs[.size] as? NSNumber)?.int64Value {
                            list.append(["name": ename, "size": size])
                        }
                    }
                    let basePrefix = dir.standardizedFileURL.path.hasSuffix("/") ? dir.standardizedFileURL.path : dir.standardizedFileURL.path + "/"
                    for rel in pkg.allowedMediaPaths.sorted() where Self.isSafeRelPath(rel) {
                        let u = dir.appendingPathComponent(rel).standardizedFileURL
                        guard u.path.hasPrefix(basePrefix),
                              let attrs = try? FileManager.default.attributesOfItem(atPath: u.path),
                              let size = (attrs[.size] as? NSNumber)?.int64Value else { continue }
                        list.append(["name": rel, "size": size])
                    }
                    files = list
                } else {
                    files = Self.enumerateShareableFiles(in: dir)
                }
                let totalBytes = files.reduce(Int64(0)) { $0 + (($1["size"] as? Int64) ?? 0) }
                self.sendJSON(conn, status: "200 OK", body: [
                    "ok": true,
                    "protocol": "foxmemory-sync-v1",
                    "device": (Host.current().localizedName ?? "Mac"),
                    "platform": "macos",
                    "account": self.hostedAccountName,
                    "total_files": files.count,
                    "total_bytes": totalBytes,
                    "files": files
                ])
                return
            }

            if path == "/fx/file" {
                guard let name = queryItems.first(where: { $0.name == "name" })?.value?.removingPercentEncoding
                        ?? queryItems.first(where: { $0.name == "name" })?.value,
                      Self.isSafeRelPath(name) else {
                    self.sendJSON(conn, status: "403 Forbidden", body: ["ok": false, "error": "不允许访问该路径"])
                    return
                }
                let fileURL: URL
                if let pkg = self.filteredPackage {
                    if name == pkg.dbName {
                        fileURL = pkg.stagedDBURL
                    } else if let eurl = pkg.extraFiles[name] {
                        fileURL = eurl
                    } else if pkg.allowedMediaPaths.contains(name) {
                        let candidate = dir.appendingPathComponent(name).standardizedFileURL
                        let basePrefix = dir.standardizedFileURL.path.hasSuffix("/") ? dir.standardizedFileURL.path : dir.standardizedFileURL.path + "/"
                        guard candidate.path.hasPrefix(basePrefix) else {
                            self.sendJSON(conn, status: "403 Forbidden", body: ["ok": false, "error": "非法路径"])
                            return
                        }
                        fileURL = candidate
                    } else {
                        self.sendJSON(conn, status: "403 Forbidden", body: ["ok": false, "error": "未授权共享该文件"])
                        return
                    }
                } else {
                    let candidate = dir.appendingPathComponent(name).standardizedFileURL
                    let basePrefix = dir.standardizedFileURL.path.hasSuffix("/") ? dir.standardizedFileURL.path : dir.standardizedFileURL.path + "/"
                    guard candidate.path.hasPrefix(basePrefix) else {
                        self.sendJSON(conn, status: "403 Forbidden", body: ["ok": false, "error": "非法路径"])
                        return
                    }
                    fileURL = candidate
                }
                var startOffset: Int64 = 0
                for line in req.components(separatedBy: "\r\n") {
                    if line.lowercased().hasPrefix("range:") {
                        let rawVal = line.dropFirst("range:".count).trimmingCharacters(in: .whitespaces)
                        if rawVal.lowercased().hasPrefix("bytes=") {
                            let spec = rawVal.dropFirst(6).split(separator: ",").first ?? ""
                            let startStr = spec.split(separator: "-").first.map(String.init) ?? ""
                            if let parsed = Int64(startStr), parsed >= 0 {
                                startOffset = parsed
                            }
                        }
                        break
                    }
                }
                guard let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path),
                      let size = (attrs[.size] as? NSNumber)?.int64Value,
                      let fh = try? FileHandle(forReadingFrom: fileURL) else {
                    self.sendJSON(conn, status: "404 Not Found", body: ["ok": false, "error": "无法读取文件"])
                    return
                }
                if startOffset >= size { startOffset = 0 }
                if startOffset > 0 {
                    try? fh.seek(toOffset: UInt64(startOffset))
                }
                let remaining = size - startOffset
                let header: String
                if startOffset > 0 {
                    header = "HTTP/1.1 206 Partial Content\r\nAccept-Ranges: bytes\r\nContent-Range: bytes \(startOffset)-\(size - 1)/\(size)\r\nContent-Type: application/octet-stream\r\nContent-Length: \(remaining)\r\nConnection: close\r\n\r\n"
                } else {
                    header = "HTTP/1.1 200 OK\r\nAccept-Ranges: bytes\r\nContent-Type: application/octet-stream\r\nContent-Length: \(size)\r\nConnection: close\r\n\r\n"
                }
                conn.send(content: header.data(using: .utf8), completion: .contentProcessed { _ in
                    self.streamFileHandle(fh, relName: name, expectedSize: remaining, over: conn)
                })
                return
            }

            self.sendJSON(conn, status: "404 Not Found", body: ["ok": false, "error": "未知路径"])
        }
    }

    private func streamFileHandle(_ fh: FileHandle, relName: String, expectedSize: Int64, over conn: NWConnection) {
        let chunk = (try? fh.read(upToCount: 512 * 1024)) ?? Data()
        if chunk.isEmpty {
            try? fh.close()
            DispatchQueue.main.async { [weak self] in
                self?.sentFiles += 1
                self?.sentBytes += expectedSize
                self?.lastSentFile = relName
            }
            conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
                conn.cancel()
            })
            return
        }
        conn.send(content: chunk, completion: .contentProcessed { [weak self] err in
            if err != nil {
                try? fh.close()
                conn.cancel()
            } else {
                self?.streamFileHandle(fh, relName: relName, expectedSize: expectedSize, over: conn)
            }
        })
    }

    private func sendJSON(_ conn: NWConnection, status: String, body: [String: Any]) {
        let data = (try? JSONSerialization.data(withJSONObject: body)) ?? Data("{}".utf8)
        let header = "HTTP/1.1 \(status)\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(data.count)\r\nConnection: close\r\n\r\n"
        var payload = Data(header.utf8)
        payload.append(data)
        conn.send(content: payload, completion: .contentProcessed { _ in
            conn.cancel()
        })
    }

    func resolveAndPull(peer: DiscoveredPeer, pin: String, into dir: URL, completion: @escaping (Result<Int, Error>) -> Void) {
        activeResolveConnection?.cancel()
        let conn = NWConnection(to: peer.endpoint, using: .tcp)
        activeResolveConnection = conn
        conn.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready:
                guard let self else {
                    conn.cancel()
                    return
                }
                if self.activeResolveConnection === conn {
                    self.activeResolveConnection = nil
                }
                if let ep = conn.currentPath?.remoteEndpoint,
                   case .hostPort(let host, let port) = ep {
                    let hostStr = "\(host)".components(separatedBy: "%").first ?? "\(host)"
                    let portNum = Int(port.rawValue)
                    conn.cancel()
                    self.pull(host: hostStr, port: portNum, pin: pin, into: dir, completion: completion)
                } else {
                    conn.cancel()
                    DispatchQueue.main.async {
                        completion(.failure(NSError(domain: "FoxSync", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法解析对方设备地址"])))
                    }
                }
            case .failed(let err):
                if self?.activeResolveConnection === conn {
                    self?.activeResolveConnection = nil
                }
                conn.cancel()
                DispatchQueue.main.async {
                    completion(.failure(err))
                }
            case .cancelled:
                if self?.activeResolveConnection === conn {
                    self?.activeResolveConnection = nil
                }
            default:
                break
            }
        }
        conn.start(queue: queue)
    }

    func pull(host: String, port: Int, pin: String, into dir: URL, completion: @escaping (Result<Int, Error>) -> Void) {
        cancelPullFlag = false
        DispatchQueue.main.async {
            self.isPulling = true
            self.pullProgress = 0
            self.updateKeepAwake()
            self.doneFiles = 0
            self.totalFiles = 0
            self.doneBytes = 0
            self.totalBytes = 0
            self.currentFile = "正在握手..."
            self.transferSpeedText = ""
        }

        let cleanHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanPin = pin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let helloURL = URL(string: "http://\(cleanHost):\(port)/fx/hello?pin=\(cleanPin)") else {
            DispatchQueue.main.async {
                self.isPulling = false
                self.updateKeepAwake()
                completion(.failure(NSError(domain: "FoxSync", code: 2, userInfo: [NSLocalizedDescriptionKey: "地址无效"])))
            }
            return
        }

        var req = URLRequest(url: helloURL)
        req.setValue(cleanPin, forHTTPHeaderField: "X-Fox-Pin")
        req.timeoutInterval = 12

        URLSession.shared.dataTask(with: req) { [weak self] data, _, err in
            guard let self else { return }
            if let err {
                DispatchQueue.main.async {
                    self.isPulling = false
                    self.updateKeepAwake()
                    completion(.failure(err))
                }
                return
            }
            guard let data,
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  (obj["ok"] as? Bool) == true,
                  let rawFiles = obj["files"] as? [[String: Any]] else {
                DispatchQueue.main.async {
                    self.isPulling = false
                    self.updateKeepAwake()
                    completion(.failure(NSError(domain: "FoxSync", code: 3, userInfo: [NSLocalizedDescriptionKey: "握手失败或配对码错误"])))
                }
                return
            }

            let items = rawFiles.compactMap { entry -> (String, Int64)? in
                guard let name = entry["name"] as? String, Self.isSafeRelPath(name) else { return nil }
                let size = (entry["size"] as? NSNumber)?.int64Value ?? 0
                return (name, size)
            }
            let totalBytes = items.reduce(Int64(0)) { $0 + $1.1 }
            let totalCount = items.count
            let startTime = Date()

            DispatchQueue.main.async {
                self.totalFiles = totalCount
                self.totalBytes = totalBytes
                self.statusText = "正在接收 \(totalCount) 个文件..."
            }

            self.queue.async {
                let fm = FileManager.default
                try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
                var doneCount = 0
                var transferredBytes: Int64 = 0
                var lastUiUpdate = Date.distantPast
                let config = URLSessionConfiguration.ephemeral
                config.timeoutIntervalForRequest = 60
                config.timeoutIntervalForResource = 300
                let session = URLSession(configuration: config)

                for (name, expectedSize) in items {
                    if self.cancelPullFlag {
                        DispatchQueue.main.async {
                            self.isPulling = false
                            self.updateKeepAwake()
                            completion(.failure(NSError(domain: "FoxSync", code: 4, userInfo: [NSLocalizedDescriptionKey: "已取消接收"])))
                        }
                        session.invalidateAndCancel()
                        return
                    }

                    let destURL = dir.appendingPathComponent(name)
                    let parentURL = destURL.deletingLastPathComponent()
                    try? fm.createDirectory(at: parentURL, withIntermediateDirectories: true)

                    if expectedSize > 0,
                       let attrs = try? fm.attributesOfItem(atPath: destURL.path),
                       let existingSize = (attrs[.size] as? NSNumber)?.int64Value,
                       existingSize == expectedSize {
                        doneCount += 1
                        transferredBytes += expectedSize
                        let now = Date()
                        if now.timeIntervalSince(lastUiUpdate) > 0.12 || doneCount == totalCount {
                            lastUiUpdate = now
                            self.publishPullProgress(doneCount: doneCount, totalCount: totalCount, doneBytes: transferredBytes, totalBytes: totalBytes, file: "已存在跳过: \(name)", start: startTime)
                        }
                        continue
                    }

                    let partURL = parentURL.appendingPathComponent(".\(destURL.lastPathComponent).part")
                    var existingPartSize: Int64 = 0
                    if let pAttrs = try? fm.attributesOfItem(atPath: partURL.path),
                       let ps = (pAttrs[.size] as? NSNumber)?.int64Value,
                       ps > 0 && (expectedSize == 0 || ps < expectedSize) {
                        existingPartSize = ps
                    }

                    var comps = URLComponents()
                    comps.scheme = "http"
                    comps.host = cleanHost
                    comps.port = port
                    comps.path = "/fx/file"
                    comps.queryItems = [
                        URLQueryItem(name: "name", value: name),
                        URLQueryItem(name: "pin", value: cleanPin)
                    ]
                    guard let fileURL = comps.url else { continue }
                    var fReq = URLRequest(url: fileURL)
                    fReq.setValue(cleanPin, forHTTPHeaderField: "X-Fox-Pin")
                    if existingPartSize > 0 {
                        fReq.setValue("bytes=\(existingPartSize)-", forHTTPHeaderField: "Range")
                    }

                    let streamHelper = ResumableFileStream(
                        request: fReq,
                        partURL: partURL,
                        destURL: destURL,
                        expectedOffset: existingPartSize,
                        onBytes: { [weak self] delta in
                            guard let self else { return }
                            transferredBytes += delta
                            let now = Date()
                            if now.timeIntervalSince(lastUiUpdate) > 0.12 {
                                lastUiUpdate = now
                                self.publishPullProgress(doneCount: doneCount, totalCount: totalCount, doneBytes: transferredBytes, totalBytes: totalBytes, file: name, start: startTime)
                            }
                        }
                    )
                    if existingPartSize > 0 {
                        transferredBytes += existingPartSize
                    }
                    let downloadErr = streamHelper.runBlocking(config: config) { self.cancelPullFlag }

                    if let downloadErr {
                        // Preserve .part and all already-completed files for resume!
                        if !name.contains("/") || self.cancelPullFlag {
                            DispatchQueue.main.async {
                                self.isPulling = false
                                self.updateKeepAwake()
                                completion(.failure(downloadErr))
                            }
                            session.finishTasksAndInvalidate()
                            return
                        }
                    } else {
                        doneCount += 1
                    }

                    let now = Date()
                    if now.timeIntervalSince(lastUiUpdate) > 0.1 || doneCount == totalCount {
                        lastUiUpdate = now
                        self.publishPullProgress(doneCount: doneCount, totalCount: totalCount, doneBytes: transferredBytes, totalBytes: totalBytes, file: name, start: startTime)
                    }
                }

                session.finishTasksAndInvalidate()
                DispatchQueue.main.async {
                    self.isPulling = false
                    self.pullProgress = 1.0
                    self.updateKeepAwake()
                    self.doneFiles = doneCount
                    self.doneBytes = transferredBytes
                    self.currentFile = "传输完成"
                    completion(.success(doneCount))
                }
            }
        }.resume()
    }

    private func publishPullProgress(doneCount: Int, totalCount: Int, doneBytes: Int64, totalBytes: Int64, file: String, start: Date) {
        let elapsed = max(0.1, Date().timeIntervalSince(start))
        let bps = Double(doneBytes) / elapsed
        let mbps = bps / (1024.0 * 1024.0)
        let frac: Double = totalBytes > 0 ? min(1.0, Double(doneBytes) / Double(totalBytes)) : (totalCount > 0 ? Double(doneCount) / Double(totalCount) : 0)
        DispatchQueue.main.async {
            self.doneFiles = doneCount
            self.totalFiles = totalCount
            self.doneBytes = doneBytes
            self.totalBytes = totalBytes
            self.pullProgress = frac
            self.currentFile = file
            self.transferSpeedText = String(format: "%.1f MB/s", mbps)
        }
    }
}

private final class ResumableFileStream: NSObject, URLSessionDataDelegate {
    private let request: URLRequest
    private let partURL: URL
    private let destURL: URL
    private let expectedOffset: Int64
    private let onBytes: (Int64) -> Void

    private let sem = DispatchSemaphore(value: 0)
    private var fileHandle: FileHandle?
    private var finalError: Error?
    private var responseOK = false
    private var didSignal = false

    init(request: URLRequest, partURL: URL, destURL: URL, expectedOffset: Int64, onBytes: @escaping (Int64) -> Void) {
        self.request = request
        self.partURL = partURL
        self.destURL = destURL
        self.expectedOffset = expectedOffset
        self.onBytes = onBytes
    }

    func runBlocking(config: URLSessionConfiguration, isCancelled: @escaping () -> Bool) -> Error? {
        let session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
        let task = session.dataTask(with: request)
        task.resume()
        while sem.wait(timeout: .now() + 0.25) == .timedOut {
            if isCancelled() {
                task.cancel()
                finish(error: NSError(domain: "FoxSync", code: 4, userInfo: [NSLocalizedDescriptionKey: "已暂停接收"]))
                break
            }
        }
        session.finishTasksAndInvalidate()
        return finalError
    }

    private func finish(error: Error?) {
        try? fileHandle?.close()
        fileHandle = nil
        if finalError == nil { finalError = error }
        if !didSignal {
            didSignal = true
            sem.signal()
        }
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse, completionHandler: @escaping (URLSession.ResponseDisposition) -> Void) {
        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            finish(error: NSError(domain: "FoxSync", code: 5, userInfo: [NSLocalizedDescriptionKey: "服务器返回错误"]))
            completionHandler(.cancel)
            return
        }
        let fm = FileManager.default
        let isPartial = (http.statusCode == 206 && expectedOffset > 0)
        if !isPartial {
            fm.createFile(atPath: partURL.path, contents: nil)
        } else if !fm.fileExists(atPath: partURL.path) {
            fm.createFile(atPath: partURL.path, contents: nil)
        }
        guard let fh = try? FileHandle(forWritingTo: partURL) else {
            finish(error: NSError(domain: "FoxSync", code: 6, userInfo: [NSLocalizedDescriptionKey: "无法写入临时文件"]))
            completionHandler(.cancel)
            return
        }
        if isPartial {
            try? fh.seekToEnd()
        } else {
            try? fh.truncate(atOffset: 0)
        }
        self.fileHandle = fh
        self.responseOK = true
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        guard responseOK, let fh = fileHandle else { return }
        do {
            try fh.write(contentsOf: data)
            onBytes(Int64(data.count))
        } catch {
            dataTask.cancel()
            finish(error: error)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error {
            // Keep .part on disk for resume!
            finish(error: error)
            return
        }
        try? fileHandle?.close()
        fileHandle = nil
        let fm = FileManager.default
        try? fm.removeItem(at: destURL)
        do {
            try fm.moveItem(at: partURL, to: destURL)
            finish(error: nil)
        } catch {
            finish(error: error)
        }
    }
}


// MARK: - Global Theme, Contrast Helpers, Liquid Glass Search & Grid Color Palette
