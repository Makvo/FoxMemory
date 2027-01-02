import SwiftUI
import AppKit

@main
struct FoxMemoryApp: App {
    @StateObject private var db = DatabaseManager()
    @StateObject private var vault = VaultManager.shared
    @AppStorage("foxmemory.theme.preset") private var themePresetId: String = "system"
    @AppStorage("foxmemory.accentHex") private var accentHex: String = "#007AFF"

    var body: some Scene {
        WindowGroup {
            Group {
                if vault.isVaultConfigured && !vault.isUnlocked {
                    LockScreenView()
                        .environmentObject(vault)
                        .environmentObject(db)
                } else {
                    MainSplitView()
                        .environmentObject(db)
                        .environmentObject(vault)
                }
            }
            .tint(ThemePalette.accentColor(for: accentHex))
            .preferredColorScheme(ThemePalette.preferredColorScheme(for: themePresetId))
            .frame(minWidth: 920, minHeight: 600)
            .onChange(of: vault.isUnlocked) { unlocked in
                if unlocked {
                    db.reloadDatabase()
                } else {
                    db.closeDatabase()
                    VaultManager.wipeTempDecryptedFiles()
                }
            }
            .onAppear {
                VaultManager.wipeTempDecryptedFiles()
                if vault.isUnlocked {
                    db.reloadDatabase()
                }
                TimeTravelModelManager.shared.checkForModelUpdatesIfNeeded()
            }
        }
        .defaultSize(width: 1180, height: 760)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("重新扫描数据目录") {
                    db.reloadDatabase()
                }
                .keyboardShortcut("r", modifiers: [.command])

                if vault.isVaultConfigured && vault.isUnlocked {
                    Button("锁定档案") {
                        vault.lock()
                    }
                    .keyboardShortcut("l", modifiers: [.command, .control])
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(db)
                .environmentObject(vault)
        }
    }
}

// MARK: - Main Native macOS Split View

struct MainSplitView: View {
    @EnvironmentObject private var db: DatabaseManager
    @EnvironmentObject private var vault: VaultManager

    @State private var selectedSession: ChatSession?
    @State private var initialSearchKeywordForDetail: String?
    @State private var searchText = ""
    @State private var sessionSearchResults: [SessionSearchResult] = []
    @State private var isSearchingMessages = false
    @State private var searchWorkItem: DispatchWorkItem?
    @State private var showSettingsSheet = false
    @State private var showTimeTravel = false
    @State private var showSecuritySheet = false
    @State private var sessionToDelete: ChatSession?

    @AppStorage("foxmemory.ui.theme") private var uiTheme: String = "list"
    @AppStorage("foxmemory.session.sort") private var sortOptionRaw: String = SessionSortOption.timeDesc.rawValue
    @AppStorage("foxmemory.list.showPreview") private var showListPreview: Bool = true
    @AppStorage("foxmemory.list.showDividers") private var showListDividers: Bool = true
    @AppStorage("foxmemory.bgColor") private var bgColorHex: String = "default"
    @AppStorage("foxmemory.textColor") private var textColorHex: String = "auto"

    private var sortOption: SessionSortOption {
        SessionSortOption(rawValue: sortOptionRaw) ?? .timeDesc
    }

    private func storageBytes(for session: ChatSession) -> Int64 {
        db.sessionStorageBytes[session.username] ?? session.storageBytes
    }

    private var sortedSessions: [ChatSession] {
        let base = db.sessions
        switch sortOption {
        case .timeDesc: return base.sorted { $0.lastTimestamp > $1.lastTimestamp }
        case .timeAsc: return base.sorted { $0.lastTimestamp < $1.lastTimestamp }
        case .countDesc: return base.sorted { $0.messageCount > $1.messageCount }
        case .countAsc: return base.sorted { $0.messageCount < $1.messageCount }
        case .sizeDesc: return base.sorted { storageBytes(for: $0) > storageBytes(for: $1) }
        case .sizeAsc: return base.sorted { storageBytes(for: $0) < storageBytes(for: $1) }
        }
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var totalMatchedMessages: Int {
        sessionSearchResults.reduce(0) { $0 + $1.matchCount }
    }

    var body: some View {
        NavigationSplitView {
            sidebarContent
                .navigationSplitViewColumnWidth(min: 260, ideal: 310, max: 420)
        } detail: {
            if let session = selectedSession {
                ChatDetailView(
                    session: session,
                    initialSearchKeyword: initialSearchKeywordForDetail,
                    onOpenSession: { target in
                        initialSearchKeywordForDetail = nil
                        selectedSession = target
                    }
                )
                .id(session.id)
                .environmentObject(db)
            } else if !db.isLoaded {
                emptyDatabaseView
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("从左侧选择一个会话开始浏览")
                        .font(.headline)
                        .foregroundColor(.secondary)
                    Text("当前账号：\(db.activeAccount.name) · 共 \(db.sessions.count) 个会话")
                        .font(.caption)
                        .foregroundColor(.secondary.opacity(0.8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .sheet(isPresented: $showSettingsSheet) {
            VStack(spacing: 0) {
                HStack {
                    Text("设置")
                        .font(.headline)
                    Spacer()
                    Button("完成") { showSettingsSheet = false }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.bar)
                Divider()
                SettingsView(onOpenSecurity: {
                    showSettingsSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        showSecuritySheet = true
                    }
                })
                .environmentObject(db)
                .environmentObject(vault)
            }
        }
        .sheet(isPresented: $showSecuritySheet) {
            SecuritySettingsView()
                .environmentObject(vault)
                .environmentObject(db)
        }
        .sheet(isPresented: $showTimeTravel) {
            TimeTravelSheet()
                .environmentObject(db)
        }
        .alert("删除对话", isPresented: Binding(
            get: { sessionToDelete != nil },
            set: { if !$0 { sessionToDelete = nil } }
        )) {
            Button("取消", role: .cancel) { sessionToDelete = nil }
            Button("删除", role: .destructive) {
                if let target = sessionToDelete {
                    if selectedSession?.id == target.id { selectedSession = nil }
                    db.deleteSession(target)
                }
                sessionToDelete = nil
            }
        } message: {
            Text("确认从列表中移除「\(sessionToDelete?.title ?? "")」吗？不会删除原始数据库文件。")
        }
    }

    private var sidebarContent: some View {
        VStack(spacing: 0) {
            // Account switcher header (aligned native macOS toolbar row)
            HStack(spacing: 4) {
                Menu {
                    ForEach(db.accounts) { acc in
                        Button {
                            selectedSession = nil
                            db.switchAccount(to: acc.id)
                        } label: {
                            if acc.id == db.activeAccountId {
                                Label(acc.name, systemImage: "checkmark")
                            } else {
                                Text(acc.name)
                            }
                        }
                    }
                    Divider()
                    Button("账号与导入设置...") {
                        showSettingsSheet = true
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "person.crop.circle.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.accentColor)
                        Text(db.activeAccount.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(.primary)
                            .lineLimit(1)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.secondary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 5)
                    .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize(horizontal: true, vertical: false)

                Spacer(minLength: 8)

                HStack(spacing: 2) {
                    Menu {
                        ForEach(SessionSortOption.allCases) { opt in
                            Button {
                                sortOptionRaw = opt.rawValue
                                if opt.isStorageSort {
                                    db.computeSessionStorageIfNeeded()
                                }
                            } label: {
                                if sortOption == opt {
                                    Label(opt.label, systemImage: "checkmark")
                                } else {
                                    Text(opt.label)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("排序会话")

                    TimeTravelOrbButton {
                        showTimeTravel = true
                    }

                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .help("设置与账号管理")
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 6)

            // Search box
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("搜索联系人或聊天文字", text: $searchText)
                    .textFieldStyle(.plain)
                    .onChange(of: searchText) { newValue in
                        scheduleGlobalSearch(query: newValue)
                    }
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .foxGlassCapsule(interactive: true)
            .padding(.horizontal, 10)
            .padding(.bottom, 8)

            Divider()

            if !db.isLoaded {
                VStack(spacing: 10) {
                    Spacer()
                    Text("尚未加载数据")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Button("导入文件夹...") {
                        openImportFolderPanel()
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                }
                .padding()
            } else if !trimmedQuery.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        if isSearchingMessages {
                            ProgressView().scaleEffect(0.6)
                            Text("正在深度搜索...")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        } else {
                            Text("找到 \(sessionSearchResults.count) 个会话 · \(totalMatchedMessages) 条记录")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        Button("深度搜索") { runDeepSearch(query: trimmedQuery) }
                            .font(.caption)
                            .buttonStyle(.borderless)
                            .disabled(isSearchingMessages)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)

                    List(sessionSearchResults, selection: $selectedSession) { result in
                        SessionSearchResultRow(result: result)
                            .tag(result.session)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                initialSearchKeywordForDetail = result.matchCount > 0 ? trimmedQuery : nil
                                selectedSession = result.session
                            }
                    }
                    .listStyle(.sidebar)
                }
            } else if uiTheme == "capsule_grid" {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                        ForEach(sortedSessions) { session in
                            Button {
                                initialSearchKeywordForDetail = nil
                                selectedSession = session
                            } label: {
                                HStack(spacing: 6) {
                                    AvatarCircle(
                                        text: session.avatarText,
                                        seed: session.username,
                                        size: 28,
                                        avatarURL: db.resolveMediaURL(relativePath: session.avatarPath)
                                    )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(session.title)
                                            .font(.caption.weight(.semibold))
                                            .lineLimit(1)
                                        Text(sortOption.isStorageSort && storageBytes(for: session) > 0
                                             ? SessionSortOption.formatBytes(storageBytes(for: session))
                                             : "\(session.messageCount) 条")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 6)
                                .foxGlassCapsule(interactive: true)
                                .overlay(
                                    Capsule()
                                        .stroke(selectedSession?.id == session.id ? Color.accentColor : Color.clear, lineWidth: 1.4)
                                )
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                sessionContextMenu(session)
                            }
                        }
                    }
                    .padding(10)
                }
            } else {
                List(sortedSessions, selection: $selectedSession) { session in
                    SessionRowView(
                        session: session,
                        showPreview: showListPreview,
                        storageBytes: sortOption.isStorageSort ? storageBytes(for: session) : nil
                    )
                    .tag(session)
                    .listRowSeparator(showListDividers ? .visible : .hidden)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        initialSearchKeywordForDetail = nil
                        selectedSession = session
                    }
                    .contextMenu {
                        sessionContextMenu(session)
                    }
                }
                .listStyle(.sidebar)
            }
        }
    }

    @ViewBuilder
    private func sessionContextMenu(_ session: ChatSession) -> some View {
        Button("打开对话") {
            initialSearchKeywordForDetail = nil
            selectedSession = session
        }
        Button("复制微信 ID") {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(session.username, forType: .string)
        }
        Divider()
        Button("从列表中删除", role: .destructive) {
            sessionToDelete = session
        }
    }

    private var emptyDatabaseView: some View {
        VStack(spacing: 16) {
            Image(systemName: "externaldrive.badge.plus")
                .font(.system(size: 52))
                .foregroundColor(.accentColor)

            Text("尚未导入聊天记录")
                .font(.title2.weight(.semibold))

            Text(db.statusMessage)
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)

            Text("可直接导入包含 foxmemory_indexed.db（或 .enc）与 media/ 的文件夹，也可以在「设置 → 局域网互传」中从 iPhone / Android 一键接收。")
                .font(.caption)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)

            HStack(spacing: 12) {
                Button("导入聊天记录文件夹...") {
                    openImportFolderPanel()
                }
                .buttonStyle(.borderedProminent)

                Button("打开数据目录") {
                    NSWorkspace.shared.open(db.directoryURL(for: db.activeAccountId))
                }
                .buttonStyle(.bordered)

                Button("重新扫描") {
                    db.reloadDatabase()
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func openImportFolderPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.prompt = "导入"
        panel.message = "选择包含 foxmemory_indexed.db 与 media/ 的数据包文件夹"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            if isDir.boolValue {
                let destRoot = db.directoryURL(for: db.activeAccountId)
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let fm = FileManager.default
                        try fm.createDirectory(at: destRoot, withIntermediateDirectories: true)
                        let items = try fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                        for item in items {
                            let dest = destRoot.appendingPathComponent(item.lastPathComponent)
                            if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                            try fm.copyItem(at: item, to: dest)
                        }
                        DispatchQueue.main.async { self.db.reloadDatabase() }
                    } catch {
                        DispatchQueue.main.async { self.db.statusMessage = "导入失败：\(error.localizedDescription)" }
                    }
                }
            } else {
                _ = try? db.importDatabaseFile(from: url, intoNewAccountNamed: nil)
            }
        }
    }

    private func scheduleGlobalSearch(query: String) {
        searchWorkItem?.cancel()
        if DatabaseManager.hasActiveIMEMarkedText(query) {
            isSearchingMessages = false
            return
        }
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else {
            sessionSearchResults = []
            isSearchingMessages = false
            return
        }
        let terms = DatabaseManager.splitSearchKeywords(q).map { $0.lowercased() }
        let quick = sortedSessions.filter { s in
            DatabaseManager.matchesContactQuery(session: s, terms: terms)
        }.map { SessionSearchResult(session: $0, matchCount: 0, latestMatch: nil, matchedName: true) }
        sessionSearchResults = quick

        let work = DispatchWorkItem { self.runDeepSearch(query: q) }
        searchWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: work)
    }

    private func runDeepSearch(query: String) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearchingMessages = true
        db.searchSessionsWithCounts(keyword: q, sessions: db.sessions) { results in
            guard self.trimmedQuery == q else { return }
            self.sessionSearchResults = results
            self.isSearchingMessages = false
        }
    }
}

// MARK: - Shared Avatar & Session Row Components

struct AvatarCircle: View {
    let text: String
    let seed: String
    let size: CGFloat
    var avatarURL: URL? = nil

    private var gradientColors: [Color] {
        let palette: [[Color]] = [
            [Color(red: 0.35, green: 0.65, blue: 1.0), Color(red: 0.16, green: 0.45, blue: 0.96)],
            [Color(red: 0.45, green: 0.80, blue: 0.56), Color(red: 0.20, green: 0.64, blue: 0.40)],
            [Color(red: 0.98, green: 0.65, blue: 0.36), Color(red: 0.92, green: 0.42, blue: 0.26)],
            [Color(red: 0.68, green: 0.54, blue: 0.98), Color(red: 0.49, green: 0.33, blue: 0.90)],
            [Color(red: 0.54, green: 0.60, blue: 0.68), Color(red: 0.36, green: 0.42, blue: 0.50)]
        ]
        let idx = abs(seed.hashValue) % palette.count
        return palette[idx]
    }

    var body: some View {
        if let avatarURL {
            AsyncThumbnailImage(url: avatarURL, maxPixelSize: max(96, size * 2))
                .frame(width: size, height: size)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.6))
        } else {
            Circle()
                .fill(LinearGradient(colors: gradientColors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: size, height: size)
                .overlay(
                    Text(text)
                        .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                        .foregroundColor(.white)
                )
        }
    }
}

private struct SessionRowView: View {
    let session: ChatSession
    var showPreview: Bool = true
    var storageBytes: Int64? = nil

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "HH:mm"; return f
    }()
    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy/M/d"; return f
    }()

    private var formattedDate: String {
        guard let date = session.lastDate else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) { return Self.timeFormatter.string(from: date) }
        if cal.isDateInYesterday(date) { return "昨天" }
        return Self.dateFormatter.string(from: date)
    }

    var body: some View {
        HStack(spacing: 10) {
            AvatarCircle(
                text: session.avatarText,
                seed: session.username,
                size: 38,
                avatarURL: DatabaseManager.resolveMediaURLStatic(
                    relativePath: session.avatarPath,
                    accountId: UserDefaults.standard.string(forKey: "foxmemory.local.activeAccountId") ?? "default"
                )
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(session.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(formattedDate)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                if showPreview {
                    HStack {
                        Text(session.lastPreview.isEmpty ? " " : session.lastPreview)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                        Spacer()
                        if let b = storageBytes, b > 0 {
                            Text(SessionSortOption.formatBytes(b))
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                        } else if session.messageCount > 0 {
                            Text("\(session.messageCount)")
                                .font(.caption2.monospacedDigit())
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .padding(.vertical, 3)
    }
}

private struct SessionSearchResultRow: View {
    let result: SessionSearchResult

    var body: some View {
        HStack(spacing: 10) {
            AvatarCircle(
                text: result.session.avatarText,
                seed: result.session.username,
                size: 36,
                avatarURL: DatabaseManager.resolveMediaURLStatic(
                    relativePath: result.session.avatarPath,
                    accountId: UserDefaults.standard.string(forKey: "foxmemory.local.activeAccountId") ?? "default"
                )
            )
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(result.session.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                    Spacer()
                    if result.matchCount > 0 {
                        Text("共\(result.matchCount)条")
                            .font(.caption2.weight(.medium))
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                    } else if result.matchedName {
                        Text("联系人")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                }
                if let latest = result.latestMatch {
                    Text(SpecialMessageParser.searchPreviewText(for: latest.content))
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }
}
