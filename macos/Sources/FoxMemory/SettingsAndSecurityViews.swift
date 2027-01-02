import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - Lock Screen

struct LockScreenView: View {
    @EnvironmentObject private var vault: VaultManager
    @EnvironmentObject private var db: DatabaseManager
    @State private var passcode = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 56))
                .foregroundColor(.accentColor)
            Text("FoxMemory")
                .font(.largeTitle.weight(.bold))
            Text("输入加密口令或使用触控 ID 解锁档案")
                .font(.subheadline)
                .foregroundColor(.secondary)

            SecureField("加密口令", text: $passcode)
                .textFieldStyle(.roundedBorder)
                .frame(width: 280)
                .onSubmit { attemptPasscodeUnlock() }

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundColor(.red)
            }

            HStack(spacing: 12) {
                Button("口令解锁") {
                    attemptPasscodeUnlock()
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)

                if vault.isFaceIDEnabled {
                    Button {
                        tryBiometricUnlock()
                    } label: {
                        Label("触控 ID 解锁", systemImage: "touchid")
                    }
                    .buttonStyle(.bordered)
                }
            }
            Spacer()
        }
        .frame(minWidth: 520, minHeight: 400)
        .padding()
        .onAppear {
            if vault.isFaceIDEnabled {
                tryBiometricUnlock()
            }
        }
    }

    private func attemptPasscodeUnlock() {
        errorMessage = nil
        guard !passcode.isEmpty else { return }
        if vault.unlockWithPasscode(passcode) {
            passcode = ""
            db.reloadDatabase()
        } else {
            errorMessage = "口令不正确，请重试"
        }
    }

    private func tryBiometricUnlock() {
        vault.unlockWithBiometrics { success, msg in
            if success {
                db.reloadDatabase()
            } else if let msg, !msg.isEmpty {
                errorMessage = msg
            }
        }
    }
}

// MARK: - Security & Encryption Settings

struct SecuritySettingsView: View {
    @EnvironmentObject private var vault: VaultManager
    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss

    @State private var stats = VaultManager.ArchiveStats(plainCount: 0, encryptedCount: 0, scannedRoots: 0)
    @State private var isScanning = false
    @State private var newPasscode = ""
    @State private var confirmPasscode = ""
    @State private var message: String?
    @State private var isError = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("安全与加密")
                    .font(.headline)
                Spacer()
                Button("完成") { dismiss() }
                    .disabled(vault.isEncrypting)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            Form {
                Section("数据加密状态") {
                    LabeledContent("已加密文件") {
                        if isScanning {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Text("\(stats.encryptedCount) 个")
                                .foregroundColor(stats.encryptedCount > 0 ? .green : .secondary)
                        }
                    }
                    LabeledContent("明文待加密文件") {
                        if isScanning {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Text("\(stats.plainCount) 个")
                                .foregroundColor(stats.plainCount > 0 ? .orange : .green)
                        }
                    }
                    LabeledContent("已扫描账号目录") {
                        if isScanning {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Text("\(stats.scannedRoots) 个")
                                .foregroundColor(.secondary)
                        }
                    }
                    Button {
                        refreshStats(manual: true)
                    } label: {
                        Label(isScanning ? "正在扫描档案目录..." : "重新扫描档案目录", systemImage: "arrow.clockwise")
                    }
                    .disabled(isScanning || vault.isEncrypting)
                }

                if !vault.isVaultConfigured {
                    Section("启用 AES-256-GCM 原地加密") {
                        SecureField("设置加密口令（至少 4 位）", text: $newPasscode)
                        SecureField("再次确认口令", text: $confirmPasscode)
                        Button("创建加密库并开始原地加密") {
                            setupAndEncrypt()
                        }
                        .disabled(vault.isEncrypting)
                        Text("会逐个文件加密为 .enc 并校验后删除明文原文件，几乎不额外占用空间。请务必牢记口令并保留原始备份。")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                } else {
                    Section("一键原地加密 / 续传") {
                        if vault.isEncrypting {
                            VStack(alignment: .leading, spacing: 8) {
                                ProgressView(
                                    value: Double(vault.encryptedDoneCount),
                                    total: Double(max(1, vault.encryptTotalCount))
                                )
                                Text(vault.encryptStatusText)
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                if !vault.encryptCurrentFile.isEmpty {
                                    Text(vault.encryptCurrentFile)
                                        .font(.caption2.monospaced())
                                        .foregroundColor(.secondary)
                                        .lineLimit(1)
                                }
                                Button("暂停加密", role: .destructive) {
                                    vault.cancelEncryption()
                                }
                            }
                            .padding(.vertical, 4)
                        } else if stats.plainCount > 0 {
                            Button("继续原地加密剩余 \(stats.plainCount) 个文件") {
                                startEncryption()
                            }
                        } else {
                            Label("全部档案文件已完成加密", systemImage: "checkmark.shield.fill")
                                .foregroundColor(.green)
                        }
                    }

                    Section("访问保护") {
                        Toggle("启用触控 ID / 登录密码解锁", isOn: $vault.isFaceIDEnabled)
                        Button("立即锁定并清理临时解密缓存", role: .destructive) {
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                                vault.lock()
                            }
                        }
                    }
                }

                if let message {
                    Section {
                        Text(message)
                            .font(.footnote)
                            .foregroundColor(isError ? .red : .secondary)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 480)
        .onAppear {
            refreshStats(manual: false)
        }
    }

    private func refreshStats(manual: Bool) {
        guard !isScanning else { return }
        isScanning = true
        if manual {
            message = nil
            isError = false
        }
        let roots = db.accounts.map { db.directoryURL(for: $0.id) }
        DispatchQueue.global(qos: .userInitiated).async {
            let s = VaultManager.scanArchiveStats(additionalRoots: roots)
            DispatchQueue.main.async {
                self.stats = s
                self.isScanning = false
                if manual {
                    self.isError = false
                    self.message = "扫描完成：已加密 \(s.encryptedCount) 个，待加密 \(s.plainCount) 个（共扫描 \(s.scannedRoots) 个目录）"
                }
            }
        }
    }

    private func setupAndEncrypt() {
        message = nil
        isError = false
        guard newPasscode.count >= 4 else {
            isError = true
            message = "口令长度至少需要 4 位"
            return
        }
        guard newPasscode == confirmPasscode else {
            isError = true
            message = "两次输入的口令不一致"
            return
        }
        do {
            try vault.createVault(passcode: newPasscode)
            newPasscode = ""
            confirmPasscode = ""
            startEncryption()
        } catch {
            isError = true
            message = error.localizedDescription
        }
    }

    private func startEncryption() {
        let roots = db.accounts.map { db.directoryURL(for: $0.id) }
        db.closeDatabase()
        vault.encryptAllInPlace(additionalRoots: roots) { ok, msg in
            self.isError = !ok
            self.message = msg
            self.refreshStats(manual: false)
            self.db.reloadDatabase()
        }
    }
}

// MARK: - Settings View (Accounts, Data Import, LAN Sync, Security, Appearance)

struct SettingsView: View {
    var onOpenSecurity: (() -> Void)? = nil

    @EnvironmentObject private var db: DatabaseManager
    @EnvironmentObject private var vault: VaultManager
    @ObservedObject private var timeTravelManager = TimeTravelModelManager.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage("foxmemory.fontScale") private var fontScale: Double = 1.0
    @AppStorage("foxmemory.ui.theme") private var uiTheme: String = "list"
    @AppStorage("foxmemory.list.showPreview") private var showListPreview: Bool = true
    @AppStorage("foxmemory.list.showDividers") private var showListDividers: Bool = true
    @AppStorage("foxmemory.bgColor") private var bgColorHex: String = "default"
    @AppStorage("foxmemory.bubbleColor") private var bubbleColorHex: String = "#007AFF"
    @AppStorage("foxmemory.textColor") private var textColorHex: String = "auto"
    @AppStorage("foxmemory.theme.preset") private var themePresetId: String = "system"
    @AppStorage("foxmemory.accentHex") private var accentHex: String = "#007AFF"

    @State private var showAddAccount = false
    @State private var newAccountName = ""
    @State private var accountToRename: LocalAccount?
    @State private var renameAccountText = ""
    @State private var accountToDelete: LocalAccount?
    @State private var toastMessage: String?
    @State private var showSharePicker = false
    @State private var selectedShareUsernames: Set<String> = []
    @State private var showSecuritySheet = false

    private var appVersionString: String {
        let ver = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.3.5"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "58"
        return "FoxMemory \(ver) (\(build))"
    }

    var body: some View {
        TabView {
            // Tab 1: Accounts & Data
            Form {
                Section("本地账号管理（不同账号对应独立记录包）") {
                    ForEach(db.accounts) { acc in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(acc.name)
                                    .font(.body.weight(acc.id == db.activeAccountId ? .semibold : .regular))
                                Text(acc.isDefault ? "默认目录" : "accounts/\(acc.id)/")
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            if acc.id == db.activeAccountId {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(.accentColor)
                            } else {
                                Button("切换") {
                                    db.switchAccount(to: acc.id)
                                    toastMessage = "已切换到「\(acc.name)」"
                                }
                                .buttonStyle(.bordered)
                            }
                            Button("重命名") {
                                renameAccountText = acc.name
                                accountToRename = acc
                            }
                            .buttonStyle(.borderless)
                            if !acc.isDefault {
                                Button("删除", role: .destructive) {
                                    accountToDelete = acc
                                }
                                .buttonStyle(.borderless)
                            }
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            newAccountName = ""
                            showAddAccount = true
                        } label: {
                            Label("新建本地账号", systemImage: "person.badge.plus")
                        }

                        Button {
                            importFolderIntoCurrentAccount()
                        } label: {
                            Label("导入聊天记录文件夹...", systemImage: "folder.badge.plus")
                        }

                        Button {
                            NSWorkspace.shared.open(db.directoryURL(for: db.activeAccountId))
                        } label: {
                            Label("在访达中打开数据目录", systemImage: "folder")
                        }
                    }
                }

                Section("安全") {
                    HStack {
                        Label("安全与加密设置", systemImage: vault.isVaultConfigured ? "lock.shield.fill" : "lock.open")
                        Spacer()
                        Text(vault.isVaultConfigured ? "已启用" : "未开启")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Button("管理...") {
                            if let onOpenSecurity {
                                onOpenSecurity()
                            } else {
                                showSecuritySheet = true
                            }
                        }
                    }
                }

                Section("关于") {
                    LabeledContent("开发者", value: "小宗Makvo")
                    LabeledContent("版本", value: appVersionString)
                    LabeledContent("数据目录", value: DatabaseManager.documentsURL.path)
                    DisclosureGroup("开源许可与版权声明") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("llama.cpp — Copyright (c) 2023-2024 The ggml authors (MIT License)")
                            Text("whisper.cpp — Copyright (c) 2023-2024 The ggml authors (MIT License)")
                            Text("ONNX Runtime — Copyright (c) Microsoft Corporation (MIT License)")
                            Text("Qwen3.5 / Qwen3-ASR — Copyright (c) Alibaba Cloud (Qwen Team) (Apache License 2.0)")
                            Text("Gemma 4 — Copyright (c) Google LLC (Apache License 2.0)")
                            Text("SenseVoiceSmall — Copyright (c) FunASR / Alibaba Tongyi Lab (FunASR Model License v1.1)")
                            Text("FFmpeg — Copyright (c) FFmpeg developers (LGPL v2.1+ / GPL v2+, 桌面端外部调用)")
                            Text("SQLCipher — Copyright (c) Zetetic LLC (BSD-3-Clause, 桌面端外部调用)")
                            Text("用户自行通过链接添加的第三方模型由对应作者协议约束。")
                                .foregroundColor(.secondary)
                        }
                        .font(.caption)
                        .padding(.vertical, 4)
                    }
                }

                if let toastMessage {
                    Section {
                        Text(toastMessage)
                            .font(.footnote)
                            .foregroundColor(.accentColor)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("账号与数据", systemImage: "person.2") }

            // Tab 2: LAN Sync & Index
            Form {
                ArchiveIndexMergeSectionView { msg in
                    toastMessage = msg
                }

                LanSyncSectionView(
                    selectedShareUsernames: $selectedShareUsernames,
                    onOpenSharePicker: { showSharePicker = true },
                    onImported: { msg in toastMessage = msg }
                )
            }
            .formStyle(.grouped)
            .tabItem { Label("局域网互传", systemImage: "wifi") }

            // Tab 3: Appearance
            Form {
                Section("内置全局主题配色") {
                    ThemePresetGridPicker(
                        selectedPresetId: $themePresetId,
                        onSelect: { preset in
                            themePresetId = preset.id
                            bgColorHex = preset.bgHex
                            bubbleColorHex = preset.bubbleHex
                            textColorHex = preset.textHex
                            accentHex = preset.accentHex
                        }
                    )
                }

                Section("显示与字体大小") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("聊天气泡字体大小")
                            Spacer()
                            Text("\(Int(fontScale * 100))%")
                                .font(.caption.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                        Slider(value: $fontScale, in: 0.85...1.4, step: 0.05)
                        Text("你好，这是一条字体预览消息")
                            .font(.system(size: 14.5 * fontScale))
                            .foregroundColor(ThemePalette.bubbleTextColor(for: bubbleColorHex))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(ThemePalette.bubbleColor(for: bubbleColorHex), in: RoundedRectangle(cornerRadius: 12))
                    }
                    Toggle("列表显示最新一条消息内容", isOn: $showListPreview)
                    Toggle("显示列表条目分割线", isOn: $showListDividers)
                    Picker("侧边栏布局", selection: $uiTheme) {
                        Text("列表视图").tag("list")
                        Text("胶囊双列").tag("capsule_grid")
                    }
                }

                Section("全局背景颜色") {
                    MacColorGridPicker(swatches: ThemePalette.backgroundSwatches, selectedHex: $bgColorHex)
                }

                Section("全局文字颜色") {
                    MacColorGridPicker(swatches: ThemePalette.textSwatches, selectedHex: $textColorHex)
                }

                Section("对话气泡颜色") {
                    MacColorGridPicker(swatches: ThemePalette.bubbleSwatches, selectedHex: $bubbleColorHex)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("外观与主题", systemImage: "paintpalette") }

            // Tab 4: Time Travel
            TimeTravelSettingsTab()
                .tabItem {
                    let count = timeTravelManager.availableUpdateCount
                    Label(count > 0 ? "时间旅行 (\(count))" : "时间旅行", systemImage: "sparkles")
                }
        }
        .frame(width: 620, height: 520)
        .sheet(isPresented: $showSharePicker) {
            LanShareContactPickerSheet(sessions: db.sessions, selectedUsernames: $selectedShareUsernames)
        }
        .sheet(isPresented: $showSecuritySheet) {
            SecuritySettingsView()
                .environmentObject(vault)
                .environmentObject(db)
        }
        .alert("新建本地账号", isPresented: $showAddAccount) {
            TextField("例如：备用微信号 / 2024归档", text: $newAccountName)
            Button("取消", role: .cancel) {}
            Button("创建并切换") {
                let acc = db.createAccount(name: newAccountName)
                db.switchAccount(to: acc.id)
                toastMessage = "已创建并切换到「\(acc.name)」"
            }
        }
        .alert("重命名本地账号", isPresented: Binding(
            get: { accountToRename != nil },
            set: { if !$0 { accountToRename = nil } }
        )) {
            TextField("输入新账号名称", text: $renameAccountText)
            Button("取消", role: .cancel) { accountToRename = nil }
            Button("保存") {
                if let acc = accountToRename {
                    let trimmed = renameAccountText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        db.renameAccount(id: acc.id, to: trimmed)
                        toastMessage = "已重命名为「\(trimmed)」"
                    }
                }
                accountToRename = nil
            }
        }
        .alert("删除账号", isPresented: Binding(
            get: { accountToDelete != nil },
            set: { if !$0 { accountToDelete = nil } }
        )) {
            Button("取消", role: .cancel) { accountToDelete = nil }
            Button("删除", role: .destructive) {
                if let acc = accountToDelete {
                    db.deleteAccount(id: acc.id)
                    toastMessage = "已删除账号「\(acc.name)」"
                }
                accountToDelete = nil
            }
        } message: {
            Text("确认删除账号「\(accountToDelete?.name ?? "")」吗？此操作将移除该账号的本地目录及已导入的数据。")
        }
    }

    private func importFolderIntoCurrentAccount() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "导入"
        panel.message = "选择包含 foxmemory_indexed.db 与 media/ 的数据包文件夹，或直接选择 .db / .enc 文件"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                let destRoot = db.directoryURL(for: db.activeAccountId)
                toastMessage = "正在导入文件夹，请稍候..."
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let fm = FileManager.default
                        try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
                        let items = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                        var copied = 0
                        for item in items {
                            let dest = destRoot.appendingPathComponent(item.lastPathComponent)
                            if fm.fileExists(atPath: dest.path) {
                                try fm.removeItem(at: dest)
                            }
                            try fm.copyItem(at: item, to: dest)
                            copied += 1
                        }
                        DispatchQueue.main.async {
                            self.db.reloadDatabase()
                            self.toastMessage = "已导入 \(copied) 个项目到「\(self.db.activeAccount.name)」"
                        }
                    } catch {
                        DispatchQueue.main.async {
                            self.toastMessage = "导入失败：\(error.localizedDescription)"
                        }
                    }
                }
            } else {
                do {
                    let name = try db.importDatabaseFile(from: url, intoNewAccountNamed: nil)
                    toastMessage = "已导入 \(name)"
                } catch {
                    toastMessage = "导入失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

// MARK: - LAN Sync Section (macOS native)

private struct LanSyncSectionView: View {
    @Binding var selectedShareUsernames: Set<String>
    let onOpenSharePicker: () -> Void
    let onImported: (String) -> Void
    @EnvironmentObject private var db: DatabaseManager
    @StateObject private var sync = LanSyncManager()

    private static let newAccountTag = "__new__"

    @State private var selectedPeer: DiscoveredPeer?
    @State private var inputPin = ""
    @State private var manualHost = ""
    @State private var manualPort = ""
    @State private var showManual = false
    @State private var manualTargetAccountId = "__new__"
    @State private var manualTargetName = ""
    @State private var peerTargetAccountId = "__new__"
    @State private var peerTargetName = ""
    @State private var shareOnlySelected = false
    @State private var isPreparingShare = false
    @State private var shareErrorText = ""

    private func fmtMB(_ bytes: Int64) -> String {
        String(format: "%.1f MB", Double(bytes) / (1024.0 * 1024.0))
    }

    var body: some View {
        Section("Wi-Fi 局域网握手互传（含全部媒体）") {
            Toggle("仅分享部分联系人", isOn: $shareOnlySelected)
                .disabled(sync.isHosting || isPreparingShare)

            if shareOnlySelected {
                HStack {
                    Text("已选 \(selectedShareUsernames.count) 个联系人")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Button("选择联系人...") { onOpenSharePicker() }
                        .disabled(sync.isHosting || isPreparingShare)
                }
            }

            if !shareErrorText.isEmpty {
                Text(shareErrorText).font(.caption).foregroundColor(.red)
            }

            Toggle("共享当前账号给附近设备", isOn: Binding(
                get: { sync.isHosting },
                set: { enabled in
                    shareErrorText = ""
                    if enabled {
                        let targetDir = db.directoryURL(for: db.activeAccountId)
                        let accName = db.activeAccount.name
                        if shareOnlySelected {
                            guard !selectedShareUsernames.isEmpty else {
                                shareErrorText = "请先选择至少一个要共享的联系人"
                                return
                            }
                            isPreparingShare = true
                            db.prepareFilteredSharePackage(usernames: selectedShareUsernames) { result in
                                isPreparingShare = false
                                switch result {
                                case .success(let pkg):
                                    sync.startHosting(directory: targetDir, accountName: accName, filteredPackage: pkg)
                                case .failure(let err):
                                    shareErrorText = err.localizedDescription
                                }
                            }
                        } else {
                            sync.startHosting(directory: targetDir, accountName: accName)
                        }
                    } else {
                        sync.stopHosting()
                    }
                }
            ))
            .disabled(isPreparingShare)

            if sync.isHosting {
                LabeledContent("配对码") {
                    Text(sync.pinCode)
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundColor(.accentColor)
                }
                if sync.sentFiles > 0 {
                    Text("已发送 \(sync.sentFiles) 个文件（\(fmtMB(sync.sentBytes))）")
                        .font(.caption.monospacedDigit())
                        .foregroundColor(.green)
                }
            }

            if sync.isPulling {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: sync.pullProgress)
                    HStack {
                        Text("\(sync.doneFiles)/\(sync.totalFiles) 个文件 · \(fmtMB(sync.doneBytes))/\(fmtMB(sync.totalBytes))")
                            .font(.caption.monospacedDigit())
                        Spacer()
                        Text("\(Int(sync.pullProgress * 100))%  \(sync.transferSpeedText)")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.accentColor)
                    }
                    Button("取消接收", role: .destructive) { sync.cancelPull() }
                        .font(.caption)
                }
            }

            Button {
                if sync.isBrowsing { sync.stopBrowsing() } else { sync.startBrowsing() }
            } label: {
                Label(sync.isBrowsing ? "停止搜索附近设备" : "搜索附近 FoxMemory 设备", systemImage: "wifi")
            }

            ForEach(sync.peers) { peer in
                HStack {
                    Image(systemName: "iphone")
                        .foregroundColor(.accentColor)
                    Text(peer.name)
                    Spacer()
                    Button(selectedPeer?.id == peer.id ? "收起" : "接收") {
                        if selectedPeer?.id == peer.id {
                            selectedPeer = nil
                        } else {
                            inputPin = ""
                            peerTargetAccountId = Self.newAccountTag
                            peerTargetName = peer.name
                            selectedPeer = peer
                        }
                    }
                    .disabled(sync.isPulling)
                }
            }

            if let peer = selectedPeer {
                VStack(alignment: .leading, spacing: 8) {
                    TextField("输入 4 位配对码", text: $inputPin)
                    Picker("目标本地账号", selection: $peerTargetAccountId) {
                        Text("新建 / 按名称独立目录").tag(Self.newAccountTag)
                        ForEach(db.accounts) { acc in
                            Text("已有：\(acc.name)").tag(acc.id)
                        }
                    }
                    if peerTargetAccountId == Self.newAccountTag {
                        TextField("新账号名称（留空则用设备名）", text: $peerTargetName)
                    }
                    Button("开始接收") {
                        let pin = inputPin.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !pin.isEmpty else { return }
                        let acc = resolveTargetAccount(selectedId: peerTargetAccountId, customName: peerTargetName, fallbackName: peer.name)
                        selectedPeer = nil
                        sync.resolveAndPull(peer: peer, pin: pin, into: db.directoryURL(for: acc.id)) { res in
                            handlePullResult(res, accountId: acc.id, accountName: acc.name)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(inputPin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sync.isPulling)
                }
            }

            DisclosureGroup("手动输入 IP 与配对码接收", isExpanded: $showManual) {
                HStack {
                    TextField("对方 IP", text: $manualHost)
                    TextField("端口", text: $manualPort).frame(width: 72)
                    TextField("配对码", text: $inputPin).frame(width: 72)
                }
                Picker("接收到账号", selection: $manualTargetAccountId) {
                    Text("新建 / 按名称独立目录").tag(Self.newAccountTag)
                    ForEach(db.accounts) { acc in
                        Text("已有：\(acc.name)").tag(acc.id)
                    }
                }
                if manualTargetAccountId == Self.newAccountTag {
                    TextField("新账号名称", text: $manualTargetName)
                }
                Button("立即握手接收") {
                    guard let p = Int(manualPort), !manualHost.isEmpty, !inputPin.isEmpty else { return }
                    let acc = resolveTargetAccount(selectedId: manualTargetAccountId, customName: manualTargetName, fallbackName: "Wi-Fi 接收")
                    sync.pull(host: manualHost, port: p, pin: inputPin, into: db.directoryURL(for: acc.id)) { res in
                        handlePullResult(res, accountId: acc.id, accountName: acc.name)
                    }
                }
                .disabled(sync.isPulling)
            }

            if !sync.statusText.isEmpty {
                Text(sync.statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .onDisappear {
            if !sync.isHosting && !sync.isPulling { sync.stopAll() }
        }
    }

    private func resolveTargetAccount(selectedId: String, customName: String, fallbackName: String) -> LocalAccount {
        if selectedId != Self.newAccountTag, let existing = db.accounts.first(where: { $0.id == selectedId }) {
            return existing
        }
        let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? fallbackName : trimmed
        return db.accounts.first(where: { $0.name == finalName }) ?? db.createAccount(name: finalName)
    }

    private func handlePullResult(_ result: Result<Int, Error>, accountId: String, accountName: String) {
        switch result {
        case .success(let count):
            db.switchAccount(to: accountId)
            sync.statusText = "接收完成：共 \(count) 个文件"
            onImported("已从 Wi-Fi 接收 \(count) 个文件并切换至「\(accountName)」")
        case .failure(let err):
            sync.statusText = "已暂停并保留进度：\(err.localizedDescription)"
        }
    }
}

// MARK: - Color Grid Picker & Share Picker

private struct ThemePresetGridPicker: View {
    @Binding var selectedPresetId: String
    let onSelect: (ThemePreset) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(ThemePalette.presets) { preset in
                let isSelected = selectedPresetId == preset.id
                Button {
                    onSelect(preset)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(preset.bgHex == "default" ? Color(nsColor: .windowBackgroundColor) : Color(hex: preset.bgHex))
                                .frame(height: 22)
                                .overlay(
                                    HStack(spacing: 3) {
                                        Circle()
                                            .fill(Color(hex: preset.accentHex))
                                            .frame(width: 8, height: 8)
                                        RoundedRectangle(cornerRadius: 3)
                                            .fill(Color(hex: preset.bubbleHex))
                                            .frame(width: 24, height: 10)
                                    }
                                )
                                .overlay(
                                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                                        .stroke(Color.primary.opacity(0.12), lineWidth: 0.6)
                                )
                        }
                        HStack(spacing: 3) {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(preset.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(.primary)
                                    .lineLimit(1)
                                Text(preset.subtitle)
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.caption)
                                    .foregroundColor(Color(hex: preset.accentHex))
                            }
                        }
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(isSelected ? Color(hex: preset.accentHex).opacity(0.10) : Color(nsColor: .controlBackgroundColor))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(isSelected ? Color(hex: preset.accentHex) : Color.primary.opacity(0.10), lineWidth: isSelected ? 1.5 : 0.7)
                    )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }
}

private struct MacColorGridPicker: View {
    let swatches: [ThemeSwatch]
    @Binding var selectedHex: String

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 8), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(swatches) { swatch in
                let isSelected = selectedHex.lowercased() == swatch.hex.lowercased()
                Button {
                    selectedHex = swatch.hex
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 28, height: 28)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.22), lineWidth: isSelected ? 2.4 : 0.8)
                                )
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundColor(isLight(swatch.hex) ? .black : .white)
                            }
                        }
                        Text(swatch.name)
                            .font(.caption2)
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.vertical, 4)
    }

    private func isLight(_ hex: String) -> Bool {
        if hex == "default" { return true }
        if hex == "auto" { return false }
        return ThemePalette.isLightHex(hex)
    }
}

struct LanShareContactPickerSheet: View {
    let sessions: [ChatSession]
    @Binding var selectedUsernames: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filteredSessions: [ChatSession] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return sessions }
        return sessions.filter {
            $0.title.lowercased().contains(q) || $0.username.lowercased().contains(q)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("选择共享联系人（\(selectedUsernames.count)）")
                    .font(.headline)
                Spacer()
                Button(selectedUsernames.count == filteredSessions.count && !filteredSessions.isEmpty ? "清空" : "全选") {
                    let visible = Set(filteredSessions.map(\.username))
                    if visible.isSubset(of: selectedUsernames) && !visible.isEmpty {
                        selectedUsernames.subtract(visible)
                    } else {
                        selectedUsernames.formUnion(visible)
                    }
                }
                Button("完成") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(14)
            .background(.bar)

            TextField("搜索联系人 / 群聊", text: $searchText)
                .textFieldStyle(.roundedBorder)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)

            Divider()

            List(filteredSessions) { session in
                let isSelected = selectedUsernames.contains(session.username)
                Button {
                    if isSelected { selectedUsernames.remove(session.username) } else { selectedUsernames.insert(session.username) }
                } label: {
                    HStack {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(session.title).lineLimit(1)
                            if session.messageCount > 0 {
                                Text("\(session.messageCount) 条消息")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .frame(width: 440, height: 480)
    }
}
