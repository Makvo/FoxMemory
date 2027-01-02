import SwiftUI
import UIKit
import UniformTypeIdentifiers
import Network

struct ContentView: View {
    @EnvironmentObject private var db: DatabaseManager
    @EnvironmentObject private var vault: VaultManager
    @ObservedObject private var pinnedStore = PinnedSessionsStore.shared
    @ObservedObject private var favoritesStore = FavoritesStore.shared
    @State private var searchText = ""
    @State private var sessionSearchResults: [SessionSearchResult] = []
    @State private var isSearchingMessages = false
    @State private var hasRunDeepSearch = false
    @State private var searchWorkItem: DispatchWorkItem?
    @State private var showSecuritySettings = false
    @State private var showSettings = false
    @State private var showTimeTravel = false
    @State private var showFavorites = false
    @State private var showSearchDatePicker = false
    @State private var selectedSearchDate = Date()
    @State private var activeSearchDateKey: String? = nil
    @State private var dateSessions: [DayChatSessionEntry] = []
    @State private var isLoadingDateSessions = false
    @AppStorage("foxmemory.ui.theme") private var uiTheme: String = "list"
    @AppStorage("foxmemory.session.sort") private var sortOptionRaw: String = SessionSortOption.timeDesc.rawValue
    @AppStorage("foxmemory.list.showPreview") private var showListPreview: Bool = true
    @AppStorage("foxmemory.list.showDividers") private var showListDividers: Bool = true
    @AppStorage("foxmemory.bgColor") private var bgColorHex: String = "default"
    @AppStorage("foxmemory.bubbleColor") private var bubbleColorHex: String = "#007AFF"
    @AppStorage("foxmemory.textColor") private var textColorHex: String = "auto"
    @State private var navPath: [Route] = []
    @State private var sessionToDelete: ChatSession?

    private var sortOption: SessionSortOption {
        SessionSortOption(rawValue: sortOptionRaw) ?? .timeDesc
    }

    private func storageBytes(for session: ChatSession) -> Int64 {
        db.sessionStorageBytes[session.username] ?? session.storageBytes
    }

    private var sortedSessions: [ChatSession] {
        let base = db.sessions
        let pinned = pinnedStore.pinnedUsernames
        let sortedByOption: [ChatSession]
        switch sortOption {
        case .timeDesc:
            sortedByOption = base.sorted { $0.lastTimestamp > $1.lastTimestamp }
        case .timeAsc:
            sortedByOption = base.sorted { $0.lastTimestamp < $1.lastTimestamp }
        case .countDesc:
            sortedByOption = base.sorted { $0.messageCount > $1.messageCount }
        case .countAsc:
            sortedByOption = base.sorted { $0.messageCount < $1.messageCount }
        case .sizeDesc:
            sortedByOption = base.sorted { storageBytes(for: $0) > storageBytes(for: $1) }
        case .sizeAsc:
            sortedByOption = base.sorted { storageBytes(for: $0) < storageBytes(for: $1) }
        }
        guard !pinned.isEmpty else { return sortedByOption }
        let top = sortedByOption.filter { pinned.contains($0.username) }
        let rest = sortedByOption.filter { !pinned.contains($0.username) }
        return top + rest
    }

    private var trimmedQuery: String {
        searchText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filteredSessions: [ChatSession] {
        let terms = DatabaseManager.splitSearchKeywords(trimmedQuery).map { $0.lowercased() }
        let base = sortedSessions
        guard !terms.isEmpty else { return base }
        let contactMatches = base.filter { DatabaseManager.matchesContactQuery(session: $0, terms: terms) }
        let contactIDs = Set(contactMatches.map(\.id))
        let previewMatches = base.filter { session in
            guard !contactIDs.contains(session.id) else { return false }
            let preview = session.lastPreview.lowercased()
            return terms.allSatisfy { preview.contains($0) }
        }
        return contactMatches + previewMatches
    }

    private var totalMatchedMessages: Int {
        sessionSearchResults.reduce(0) { $0 + $1.matchCount }
    }

    var body: some View {
        NavigationStack(path: $navPath) {
            Group {
                if !db.isLoaded {
                    emptyStateView
                } else if let dateKey = activeSearchDateKey {
                    List {
                        Section {
                            if isLoadingDateSessions {
                                HStack(spacing: 8) {
                                    ProgressView().scaleEffect(0.85)
                                    Text("正在查询 \(dateKey) 的聊天记录...")
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                }
                            } else if dateSessions.isEmpty {
                                Text("\(dateKey) 没有找到聊天记录")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            } else {
                                ForEach(dateSessions) { entry in
                                    NavigationLink(value: Route.session(entry.session)) {
                                        HStack {
                                            VStack(alignment: .leading, spacing: 3) {
                                                Text(entry.session.title)
                                                    .font(.body.weight(.medium))
                                                    .lineLimit(1)
                                                HStack(spacing: 8) {
                                                    Text("\(entry.messageCount) 条消息")
                                                        .font(.caption)
                                                        .foregroundColor(.secondary)
                                                    if entry.mediaCount > 0 {
                                                        Text("· \(entry.mediaCount) 条媒体")
                                                            .font(.caption)
                                                            .foregroundColor(.teal)
                                                    }
                                                }
                                            }
                                            Spacer()
                                        }
                                    }
                                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                                }
                            }
                        } header: {
                            HStack {
                                Text("日期筛选：\(dateKey)（\(dateSessions.count) 个会话）")
                                    .textCase(nil)
                                Spacer()
                                Button("清除") {
                                    activeSearchDateKey = nil
                                    dateSessions = []
                                }
                                .font(.caption.weight(.medium))
                                .textCase(nil)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                } else if trimmedQuery.isEmpty {
                    if uiTheme == "capsule" {
                        CapsuleCanvasView(sessions: sortedSessions) { session in
                            navPath.append(.session(session))
                        }
                    } else if uiTheme == "capsule_grid" {
                        CapsuleTwoColumnView(
                            sessions: sortedSessions,
                            bgColorHex: bgColorHex,
                            showStorageSize: sortOption.isStorageSort,
                            pinnedUsernames: pinnedStore.pinnedUsernames,
                            storageBytesProvider: { storageBytes(for: $0) },
                            onSelect: { session in
                                navPath.append(.session(session))
                            },
                            onTogglePin: { session in
                                pinnedStore.togglePin(session.username)
                            },
                            onDelete: { session in
                                sessionToDelete = session
                            }
                        )
                        .refreshable {
                            db.reloadDatabase()
                        }
                    } else {
                        List(sortedSessions) { session in
                            let isPinned = pinnedStore.isPinned(session.username)
                            NavigationLink(value: Route.session(session)) {
                                SessionRowView(
                                    session: session,
                                    showPreview: showListPreview,
                                    primaryColor: ThemePalette.primaryTextColor(for: textColorHex, bgHex: bgColorHex),
                                    secondaryColor: ThemePalette.secondaryTextColor(for: textColorHex, bgHex: bgColorHex),
                                    storageBytes: sortOption.isStorageSort ? storageBytes(for: session) : nil,
                                    isPinned: isPinned
                                )
                            }
                            .listRowInsets(EdgeInsets(top: showListPreview ? 10 : 8, leading: 16, bottom: showListPreview ? 10 : 8, trailing: 16))
                            .listRowSeparator(showListDividers ? .visible : .hidden)
                            .listRowBackground(ThemePalette.backgroundColor(for: bgColorHex))
                            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                                Button {
                                    pinnedStore.togglePin(session.username)
                                } label: {
                                    Label(isPinned ? "取消置顶" : "置顶", systemImage: isPinned ? "star.slash" : "star.fill")
                                }
                                .tint(.orange)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                Button("删除", role: .destructive) {
                                    sessionToDelete = session
                                }
                            }
                            .contextMenu {
                                Button {
                                    pinnedStore.togglePin(session.username)
                                } label: {
                                    Label(isPinned ? "取消置顶" : "置顶对话", systemImage: isPinned ? "star.slash" : "star.fill")
                                }
                                Button(role: .destructive) {
                                    sessionToDelete = session
                                } label: {
                                    Label("删除对话", systemImage: "trash")
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                        .background(ThemePalette.backgroundColor(for: bgColorHex))
                        .refreshable {
                            db.reloadDatabase()
                        }
                    }
                } else {
                    List {
                        Section {
                            if isSearchingMessages && sessionSearchResults.isEmpty {
                                HStack(spacing: 8) {
                                    ProgressView().scaleEffect(0.85)
                                    Text("正在深度搜索全部聊天记录...")
                                        .font(.subheadline)
                                        .foregroundColor(.secondary)
                                }
                            } else if sessionSearchResults.isEmpty {
                                Text("未找到包含「\(trimmedQuery)」的联系人或聊天记录")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            } else {
                                ForEach(sessionSearchResults) { result in
                                    let targetRoute: Route = result.matchCount > 0
                                        ? .sessionWithSearch(result.session, trimmedQuery)
                                        : .session(result.session)
                                    NavigationLink(value: targetRoute) {
                                        SessionSearchResultRow(result: result)
                                    }
                                    .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                                }
                            }
                        } header: {
                            HStack(alignment: .center, spacing: 8) {
                                if isSearchingMessages {
                                    ProgressView().scaleEffect(0.75)
                                    Text("正在搜索...")
                                        .textCase(nil)
                                        .lineLimit(1)
                                } else {
                                    Text("搜索到\(sessionSearchResults.count)个会话 \(totalMatchedMessages)条记录")
                                        .textCase(nil)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.85)
                                }
                                Spacer(minLength: 6)
                                Button {
                                    runDeepSearch(query: trimmedQuery)
                                } label: {
                                    HStack(spacing: 4) {
                                        if isSearchingMessages {
                                            ProgressView().scaleEffect(0.65)
                                        } else {
                                            Image(systemName: "magnifyingglass.circle.fill")
                                        }
                                        Text(hasRunDeepSearch ? "重新深度搜索" : "深度搜索")
                                    }
                                    .font(.caption.weight(.medium))
                                    .textCase(nil)
                                    .fixedSize(horizontal: true, vertical: false)
                                }
                                .buttonStyle(.borderless)
                                .disabled(isSearchingMessages)
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                    .scrollDismissesKeyboard(.immediately)
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $searchText, prompt: "搜索联系人或聊天文字")
            .onChange(of: searchText) { newValue in
                scheduleGlobalSearch(query: newValue)
            }
            .onAppear {
                if sortOption.isStorageSort {
                    db.computeSessionStorageIfNeeded()
                }
                TimeTravelModelManager.shared.checkForModelUpdatesIfNeeded()
            }
            .overlay(alignment: .bottom) {
                if db.isCalculatingStorage && sortOption.isStorageSort {
                    HStack(spacing: 8) {
                        ProgressView().scaleEffect(0.8)
                        Text("正在计算各会话存储占用...")
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 18)
                }
            }
            .navigationDestination(for: Route.self) { route in
                switch route {
                case .session(let session):
                    ChatDetailView(session: session)
                case .sessionWithSearch(let session, let keyword):
                    ChatDetailView(session: session, initialSearchKeyword: keyword)
                case .messageHit(let hit):
                    ChatDetailView(session: hit.session, initialJumpMessage: hit.message)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape")
                    }
                    .accessibilityLabel("设置与账号管理")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    TimeTravelOrbButton {
                        showTimeTravel = true
                    }
                }
            }
            .sheet(isPresented: $showSearchDatePicker) {
                NavigationStack {
                    VStack(spacing: 16) {
                        DatePicker(
                            "选择日期",
                            selection: $selectedSearchDate,
                            displayedComponents: [.date]
                        )
                        .datePickerStyle(.graphical)
                        .padding(.horizontal)

                        HStack(spacing: 12) {
                            if activeSearchDateKey != nil {
                                Button("清除筛选", role: .destructive) {
                                    activeSearchDateKey = nil
                                    dateSessions = []
                                    showSearchDatePicker = false
                                }
                                .buttonStyle(.bordered)
                            }
                            Button("查看该日全部聊天") {
                                let fmt = DateFormatter()
                                fmt.dateFormat = "yyyy-MM-dd"
                                fmt.locale = Locale(identifier: "zh_CN")
                                fmt.timeZone = .current
                                let key = fmt.string(from: selectedSearchDate)
                                activeSearchDateKey = key
                                isLoadingDateSessions = true
                                showSearchDatePicker = false
                                Task {
                                    let list = await db.fetchSessionsOnDate(dateKey: key)
                                    await MainActor.run {
                                        dateSessions = list
                                        isLoadingDateSessions = false
                                    }
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        Spacer()
                    }
                    .navigationTitle("按日期查找聊天")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("取消") { showSearchDatePicker = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showSettings) {
                SettingsView(
                    onOpenSecurity: {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            showSecuritySettings = true
                        }
                    },
                    onOpenFavorites: {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            showFavorites = true
                        }
                    },
                    onOpenDateFilter: {
                        showSettings = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                            showSearchDatePicker = true
                        }
                    }
                )
                .environmentObject(vault)
                .environmentObject(db)
            }
            .sheet(isPresented: $showSecuritySettings) {
                SecuritySettingsView()
                    .environmentObject(vault)
                    .environmentObject(db)
            }
            .sheet(isPresented: $showFavorites) {
                FavoritesView()
                    .environmentObject(db)
            }
            .sheet(isPresented: $showTimeTravel) {
                TimeTravelSheet(
                    onSelectSession: { session in
                        showTimeTravel = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            navPath.append(.session(session))
                        }
                    },
                    onSelectMessageHit: { hit in
                        showTimeTravel = false
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) {
                            navPath.append(.messageHit(hit))
                        }
                    }
                )
                .environmentObject(db)
            }
            .alert("删除对话", isPresented: Binding(
                get: { sessionToDelete != nil },
                set: { if !$0 { sessionToDelete = nil } }
            )) {
                Button("取消", role: .cancel) { sessionToDelete = nil }
                Button("删除", role: .destructive) {
                    if let target = sessionToDelete {
                        db.deleteSession(target)
                    }
                    sessionToDelete = nil
                }
            } message: {
                Text("确认从列表中移除「\(sessionToDelete?.title ?? "")」吗？不会删除原始数据库文件。")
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
            hasRunDeepSearch = false
            return
        }
        hasRunDeepSearch = false
        let quickMatches = filteredSessions.map {
            SessionSearchResult(session: $0, matchCount: 0, latestMatch: nil, matchedName: true)
        }
        sessionSearchResults = quickMatches
        let work = DispatchWorkItem {
            self.runDeepSearch(query: q)
        }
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
            self.hasRunDeepSearch = true
            self.isSearchingMessages = false
        }
    }

    private var emptyStateView: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "externaldrive.badge.plus")
                    .font(.system(size: 52))
                    .foregroundColor(.accentColor)

                Text("尚未导入聊天记录")
                    .font(.title3.weight(.semibold))

                Text("首次使用或当前账号暂无数据时，请先在电脑端使用 FoxMemory Studio 导出聊天记录包，再导入到手机。")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                VStack(alignment: .leading, spacing: 10) {
                    Text("快速开始：")
                        .font(.subheadline.weight(.semibold))
                    Text("1. 前往 GitHub 仓库 Makvo/FoxMemory 的 Releases 下载电脑端 FoxMemory Studio（macOS / Windows）")
                    Text("2. 在 Studio 中选择「电脑端直连导出」或「iOS 未加密备份直读」，导出聊天记录包")
                    Text("3. 通过「设置 → 聊天记录管理」Wi-Fi 无线互传导入，或通过 Finder 放入本 App 目录：")
                    Text("   • foxmemory_indexed.db（或 .enc）\n   • media/\n   • media-extra/video/（可选）")
                        .font(.caption.monospaced())
                        .foregroundColor(.secondary)
                }
                .font(.subheadline)
                .padding(16)
                .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 20)

                HStack(spacing: 12) {
                    NavigationLink {
                        UsageGuideView()
                    } label: {
                        Label("查看详细使用引导", systemImage: "book")
                    }
                    .buttonStyle(.bordered)

                    Button("重新扫描") {
                        db.reloadDatabase()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .padding(.top, 4)

                Button("前往设置导入 / 切换账号") {
                    showSettings = true
                }
                .font(.footnote)
                .foregroundColor(.secondary)
            }
            .padding(.vertical, 28)
        }
    }
}

// MARK: - Lock Screen & Security Settings

struct LockScreenView: View {
    @EnvironmentObject private var vault: VaultManager
    @EnvironmentObject private var db: DatabaseManager
    @State private var passcode = ""
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 56))
                .foregroundColor(.accentColor)
            Text("FoxMemory")
                .font(.title.weight(.bold))
            Text("输入加密口令或使用面容 ID 解锁档案")
                .font(.subheadline)
                .foregroundColor(.secondary)

            SecureField("加密口令", text: $passcode)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                .submitLabel(.done)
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

                if vault.isFaceIDEnabled {
                    Button {
                        tryBiometricUnlock()
                    } label: {
                        Label("面容解锁", systemImage: "faceid")
                    }
                    .buttonStyle(.bordered)
                }
            }
            Spacer()
        }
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
        NavigationStack {
            Form {
                Section("数据加密状态") {
                    HStack {
                        Text("已加密文件")
                        Spacer()
                        if isScanning {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Text("\(stats.encryptedCount) 个")
                                .foregroundColor(stats.encryptedCount > 0 ? .green : .secondary)
                        }
                    }
                    HStack {
                        Text("明文待加密文件")
                        Spacer()
                        if isScanning {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Text("\(stats.plainCount) 个")
                                .foregroundColor(stats.plainCount > 0 ? .orange : .green)
                        }
                    }
                    HStack {
                        Text("已扫描账号目录")
                        Spacer()
                        if isScanning {
                            ProgressView().scaleEffect(0.75)
                        } else {
                            Text("\(stats.scannedRoots) 个")
                                .foregroundColor(.secondary)
                        }
                    }
                    Button {
                        refreshStats(manual: true)
                    } label: {
                        HStack(spacing: 8) {
                            if isScanning {
                                ProgressView().scaleEffect(0.8)
                                Text("正在扫描档案目录...")
                                    .foregroundColor(.secondary)
                            } else {
                                Image(systemName: "arrow.clockwise")
                                Text("重新扫描档案目录")
                            }
                        }
                        .font(.footnote)
                    }
                    .disabled(isScanning || vault.isEncrypting)
                }

                if !vault.isVaultConfigured {
                    Section {
                        SecureField("设置加密口令（至少 4 位）", text: $newPasscode)
                        SecureField("再次确认口令", text: $confirmPasscode)
                        Button("创建加密库并开始原地加密") {
                            setupAndEncrypt()
                        }
                        .disabled(vault.isEncrypting)
                    } header: {
                        Text("启用 AES-256-GCM 原地加密")
                    } footer: {
                        Text("会逐个文件加密为 .enc 并校验后删除明文原文件，几乎不额外占用空间。请务必牢记口令并在 Mac 上保留原始备份！")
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
                        Toggle("启用面容 ID / 设备密码解锁", isOn: $vault.isFaceIDEnabled)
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
            .navigationTitle("安全与加密")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .disabled(vault.isEncrypting)
                }
            }
            .onAppear {
                refreshStats(manual: false)
            }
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

private enum Route: Hashable {
    case session(ChatSession)
    case sessionWithSearch(ChatSession, String)
    case messageHit(GlobalSearchHit)
}

private struct SessionSearchResultRow: View {
    let result: SessionSearchResult

    var body: some View {
        HStack(spacing: 12) {
            AvatarCircle(
                text: result.session.avatarText,
                seed: result.session.username,
                size: 46,
                avatarURL: DatabaseManager.resolveMediaURLStatic(
                    relativePath: result.session.avatarPath,
                    accountId: UserDefaults.standard.string(forKey: "foxmemory.local.activeAccountId") ?? "default"
                )
            )
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 8) {
                    Text(result.session.title)
                        .font(.body.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if result.matchCount > 0 {
                        Text("共\(result.matchCount)条")
                            .font(.caption.weight(.medium))
                            .foregroundColor(.accentColor)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.accentColor.opacity(0.12), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    } else if result.matchedName {
                        Text("匹配联系人")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
                if let latest = result.latestMatch {
                    Text(SpecialMessageParser.searchPreviewText(for: latest.content))
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                } else if !result.session.lastPreview.isEmpty {
                    Text(result.session.lastPreview)
                        .font(.footnote)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct GlobalSearchHitRow: View {
    let hit: GlobalSearchHit
    let sessionHitCount: Int

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(hit.session.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                Text("\(sessionHitCount)条")
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.secondary.opacity(0.14), in: Capsule())
                Spacer()
                Text(Self.formatter.string(from: hit.message.date))
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
            Text(SpecialMessageParser.searchPreviewText(for: hit.message.content))
                .font(.footnote)
                .foregroundColor(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 2)
    }
}

struct SessionRowView: View {
    let session: ChatSession
    var showPreview: Bool = true
    var primaryColor: Color = .primary
    var secondaryColor: Color = .secondary
    var storageBytes: Int64? = nil
    var isPinned: Bool = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f
    }()

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d"
        return f
    }()

    var formattedDate: String {
        guard let date = session.lastDate else { return "" }
        let cal = Calendar.current
        if cal.isDateInToday(date) {
            return Self.timeFormatter.string(from: date)
        } else if cal.isDateInYesterday(date) {
            return "昨天"
        }
        return Self.dateFormatter.string(from: date)
    }

    private var trailingBadgeText: String? {
        if let bytes = storageBytes, bytes > 0 {
            return SessionSortOption.formatBytes(bytes)
        }
        if session.messageCount > 0 {
            return "\(session.messageCount)"
        }
        return nil
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            AvatarCircle(
                text: session.avatarText,
                seed: session.username,
                size: 48,
                avatarURL: DatabaseManager.resolveMediaURLStatic(relativePath: session.avatarPath, accountId: UserDefaults.standard.string(forKey: "foxmemory.local.activeAccountId") ?? "default")
            )

            if showPreview {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if isPinned {
                            Image(systemName: "star.fill")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.orange)
                        }
                        Text(session.title)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(primaryColor)
                            .lineLimit(1)
                        Spacer()
                        Text(formattedDate)
                            .font(.system(size: 13))
                            .foregroundColor(secondaryColor)
                    }

                    HStack {
                        Text(session.lastPreview.isEmpty ? " " : session.lastPreview)
                            .font(.system(size: 14))
                            .foregroundColor(secondaryColor)
                            .lineLimit(2)
                        Spacer()
                        if let badge = trailingBadgeText {
                            Text(badge)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundColor(secondaryColor.opacity(0.85))
                        }
                    }
                }
            } else {
                HStack(alignment: .center, spacing: 6) {
                    if isPinned {
                        Image(systemName: "star.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    Text(session.title)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundColor(primaryColor)
                        .lineLimit(1)
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        if !formattedDate.isEmpty {
                            Text(formattedDate)
                                .font(.system(size: 12.5))
                                .foregroundColor(secondaryColor)
                        }
                        if let badge = trailingBadgeText {
                            Text(badge)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundColor(secondaryColor.opacity(0.85))
                        }
                    }
                }
                .frame(minHeight: 48)
            }
        }
    }
}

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
                .overlay(
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 0.6)
                )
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


// MARK: - Static Two-Column Capsule List Theme (No Floating Animation, Matches Capsule Canvas Style)

private struct CapsulePressButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

struct CapsuleTwoColumnView: View {
    let sessions: [ChatSession]
    let bgColorHex: String
    var showStorageSize: Bool = false
    var pinnedUsernames: Set<String> = []
    var storageBytesProvider: ((ChatSession) -> Int64)? = nil
    let onSelect: (ChatSession) -> Void
    var onTogglePin: ((ChatSession) -> Void)? = nil
    var onDelete: ((ChatSession) -> Void)? = nil

    private let columns = [
        GridItem(.flexible(), spacing: 12),
        GridItem(.flexible(), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(sessions) { session in
                    let bytes = storageBytesProvider?(session) ?? session.storageBytes
                    let isPinned = pinnedUsernames.contains(session.username)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        onSelect(session)
                    } label: {
                        StaticCapsulePillView(
                            session: session,
                            subtitleText: showStorageSize && bytes > 0
                                ? SessionSortOption.formatBytes(bytes)
                                : (session.messageCount > 0 ? "\(session.messageCount) 条" : nil),
                            isPinned: isPinned
                        )
                    }
                    .buttonStyle(CapsulePressButtonStyle())
                    .contextMenu {
                        if let onTogglePin {
                            Button {
                                onTogglePin(session)
                            } label: {
                                Label(isPinned ? "取消置顶" : "置顶对话", systemImage: isPinned ? "star.slash" : "star.fill")
                            }
                        }
                        if let onDelete {
                            Button(role: .destructive) {
                                onDelete(session)
                            } label: {
                                Label("删除对话", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(
            (bgColorHex == "default" || bgColorHex.isEmpty
             ? Color(.systemGroupedBackground)
             : ThemePalette.backgroundColor(for: bgColorHex))
            .ignoresSafeArea()
        )
    }
}

private struct StaticCapsulePillView: View {
    let session: ChatSession
    let subtitleText: String?
    var isPinned: Bool = false

    private static let accentPalette: [Color] = [
        Color(red: 0.16, green: 0.49, blue: 0.98),
        Color(red: 0.20, green: 0.68, blue: 0.44),
        Color(red: 0.95, green: 0.48, blue: 0.24),
        Color(red: 0.56, green: 0.36, blue: 0.94),
        Color(red: 0.36, green: 0.45, blue: 0.56)
    ]

    private var accentColor: Color {
        var h: UInt64 = 5381
        for b in session.username.utf8 {
            h = ((h << 5) &+ h) &+ UInt64(b)
        }
        return Self.accentPalette[Int(h % UInt64(Self.accentPalette.count))]
    }

    var body: some View {
        HStack(spacing: 8) {
            AvatarCircle(
                text: session.avatarText,
                seed: session.username,
                size: 34,
                avatarURL: DatabaseManager.resolveMediaURLStatic(
                    relativePath: session.avatarPath,
                    accountId: UserDefaults.standard.string(forKey: "foxmemory.local.activeAccountId") ?? "default"
                )
            )

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 3) {
                    if isPinned {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.orange)
                    }
                    Text(session.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                if let subtitleText {
                    Text(subtitleText)
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 9)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity)
        .frame(height: 54)
        .background(
            ZStack {
                Capsule(style: .continuous)
                    .fill(Color(.secondarySystemGroupedBackground).opacity(0.95))
                Capsule(style: .continuous)
                    .fill(accentColor.opacity(0.08))
            }
        )
        .overlay(
            Capsule(style: .continuous)
                .stroke(accentColor.opacity(0.28), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.06), radius: 3, x: 0, y: 2)
        .contentShape(Capsule(style: .continuous))
    }
}

// MARK: - Flat Staggered Capsule Canvas Theme (Native UIKit UIScrollView + CADisplayLink)

struct CapsuleCanvasView: View {
    let sessions: [ChatSession]
    let onSelect: (ChatSession) -> Void

    @State private var showRecenter: Bool = false
    @State private var recenterTrigger: Int = 0

    var body: some View {
        ZStack {
            CapsuleScrollViewRepresentable(
                sessions: sessions,
                recenterTrigger: recenterTrigger,
                onSelect: onSelect,
                onShowRecenterChanged: { shouldShow in
                    if showRecenter != shouldShow {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            showRecenter = shouldShow
                        }
                    }
                }
            )
            .ignoresSafeArea(edges: .bottom)

            if showRecenter {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            recenterTrigger += 1
                        } label: {
                            Label("回到顶部", systemImage: "scope")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(Color(.secondarySystemGroupedBackground).opacity(0.95), in: Capsule())
                                .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.7))
                                .shadow(color: .black.opacity(0.10), radius: 5, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 18)
                        .padding(.bottom, 18)
                    }
                }
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
    }
}

private struct CapsuleScrollViewRepresentable: UIViewRepresentable {
    let sessions: [ChatSession]
    let recenterTrigger: Int
    let onSelect: (ChatSession) -> Void
    let onShowRecenterChanged: (Bool) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> CapsuleCanvasUIView {
        let view = CapsuleCanvasUIView()
        view.onSelect = onSelect
        view.onShowRecenterChanged = onShowRecenterChanged
        view.updateSessions(sessions)
        context.coordinator.lastRecenterTrigger = recenterTrigger
        return view
    }

    func updateUIView(_ uiView: CapsuleCanvasUIView, context: Context) {
        uiView.onSelect = onSelect
        uiView.onShowRecenterChanged = onShowRecenterChanged
        uiView.updateSessions(sessions)
        if context.coordinator.lastRecenterTrigger != recenterTrigger {
            context.coordinator.lastRecenterTrigger = recenterTrigger
            uiView.recenterToTop(animated: true)
        }
    }

    final class Coordinator {
        var lastRecenterTrigger: Int = 0
    }
}

private final class DisplayLinkProxy: NSObject {
    weak var target: CapsuleCanvasUIView?

    init(target: CapsuleCanvasUIView) {
        self.target = target
    }

    @objc func tick(_ link: CADisplayLink) {
        target?.handleDisplayLinkTick(link)
    }
}

private final class CapsuleCanvasUIView: UIView, UIScrollViewDelegate {
    var onSelect: ((ChatSession) -> Void)?
    var onShowRecenterChanged: ((Bool) -> Void)?

    private let scrollView = UIScrollView()
    private let contentView = UIView()
    private var pillViews: [CapsulePillView] = []
    private var lastSessionSignature: String = ""
    private var didSetInitialOffset: Bool = false
    private var isInteracting: Bool = false
    private var lastShowRecenter: Bool = false

    private var displayLink: CADisplayLink?
    private var driftPhaseTime: CFTimeInterval = 0
    private var lastTickTimestamp: CFTimeInterval?

    private let capsuleWidth: CGFloat = 158
    private let capsuleHeight: CGFloat = 54
    private let colSpacing: CGFloat = 174
    private let rowSpacing: CGFloat = 70
    private let canvasPaddingX: CGFloat = 44
    private let canvasPaddingY: CGFloat = 56

    private static let accentPalette: [UIColor] = [
        UIColor(red: 0.16, green: 0.49, blue: 0.98, alpha: 1.0),
        UIColor(red: 0.20, green: 0.68, blue: 0.44, alpha: 1.0),
        UIColor(red: 0.95, green: 0.48, blue: 0.24, alpha: 1.0),
        UIColor(red: 0.56, green: 0.36, blue: 0.94, alpha: 1.0),
        UIColor(red: 0.36, green: 0.45, blue: 0.56, alpha: 1.0)
    ]

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .systemGroupedBackground

        scrollView.frame = bounds
        scrollView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.delegate = self
        scrollView.minimumZoomScale = 0.55
        scrollView.maximumZoomScale = 1.85
        scrollView.bounces = true
        scrollView.bouncesZoom = true
        scrollView.alwaysBounceVertical = true
        scrollView.alwaysBounceHorizontal = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.decelerationRate = .normal
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delaysContentTouches = true
        scrollView.canCancelContentTouches = true
        addSubview(scrollView)

        contentView.backgroundColor = .clear
        scrollView.addSubview(contentView)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppWillResignActive),
            name: UIApplication.willResignActiveNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAppDidBecomeActive),
            name: UIApplication.didBecomeActiveNotification,
            object: nil
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        stopDisplayLink()
        NotificationCenter.default.removeObserver(self)
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window != nil {
            startDisplayLinkIfNeeded()
        } else {
            stopDisplayLink()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if !didSetInitialOffset && bounds.width > 0 && !pillViews.isEmpty {
            didSetInitialOffset = true
            recenterToTop(animated: false)
        }
    }

    override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        super.traitCollectionDidChange(previousTraitCollection)
        guard traitCollection.hasDifferentColorAppearance(comparedTo: previousTraitCollection) else { return }
        for pill in pillViews {
            pill.updateAppearanceColors()
        }
    }

    func updateSessions(_ sessions: [ChatSession]) {
        let sig = "\(sessions.count)|\(sessions.first?.id ?? "")|\(sessions.last?.id ?? "")|\(sessions.first?.messageCount ?? 0)"
        guard sig != lastSessionSignature else { return }
        lastSessionSignature = sig

        for pill in pillViews {
            pill.removeFromSuperview()
        }
        pillViews.removeAll(keepingCapacity: true)

        guard !sessions.isEmpty else {
            contentView.frame = CGRect(origin: .zero, size: bounds.size)
            scrollView.contentSize = bounds.size
            return
        }

        let cols = max(3, min(10, Int(ceil(sqrt(Double(sessions.count)) * 0.95))))
        let rows = Int(ceil(Double(sessions.count) / Double(cols)))
        let contentW = CGFloat(cols) * colSpacing + colSpacing * 0.5 + canvasPaddingX * 2
        let contentH = CGFloat(rows) * rowSpacing + canvasPaddingY * 2

        scrollView.setZoomScale(1.0, animated: false)
        contentView.frame = CGRect(x: 0, y: 0, width: contentW, height: contentH)
        scrollView.contentSize = CGSize(width: contentW, height: contentH)

        let tapFeedback = UIImpactFeedbackGenerator(style: .light)
        tapFeedback.prepare()

        pillViews.reserveCapacity(sessions.count)
        for (index, session) in sessions.enumerated() {
            let row = index / cols
            let col = index % cols
            let rowShift: CGFloat = (row % 2 == 1) ? (colSpacing * 0.48) : 0
            let originX = canvasPaddingX + CGFloat(col) * colSpacing + rowShift
            let originY = canvasPaddingY + CGFloat(row) * rowSpacing

            var h: UInt64 = 5381
            for b in session.username.utf8 {
                h = ((h << 5) &+ h) &+ UInt64(b)
            }
            let phase = Double(h % 628) / 100.0
            let speed = 0.42 + Double((h >> 8) % 35) / 100.0
            let accent = Self.accentPalette[Int(h % UInt64(Self.accentPalette.count))]

            let frame = CGRect(x: originX, y: originY, width: capsuleWidth, height: capsuleHeight)
            let pill = CapsulePillView(
                frame: frame,
                session: session,
                accentColor: accent,
                phase: phase,
                speed: speed
            )
            pill.onTap = { [weak self] selected in
                self?.onSelect?(selected)
            }
            contentView.addSubview(pill)
            pillViews.append(pill)
        }

        if bounds.width > 0 {
            didSetInitialOffset = true
            recenterToTop(animated: false)
        } else {
            didSetInitialOffset = false
        }
        startDisplayLinkIfNeeded()
    }

    func recenterToTop(animated: Bool) {
        let targetX = max(0, (scrollView.contentSize.width - scrollView.bounds.width) * 0.5)
        let targetOffset = CGPoint(x: targetX, y: 0)
        if animated {
            scrollView.setZoomScale(1.0, animated: true)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                guard let self else { return }
                let x = max(0, (self.scrollView.contentSize.width - self.scrollView.bounds.width) * 0.5)
                self.scrollView.setContentOffset(CGPoint(x: x, y: 0), animated: true)
            }
        } else {
            scrollView.setZoomScale(1.0, animated: false)
            scrollView.setContentOffset(targetOffset, animated: false)
        }
        updateRecenterVisibility()
    }

    // MARK: - UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        contentView
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        setInteracting(true)
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate {
            setInteracting(false)
        }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        setInteracting(false)
    }

    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        setInteracting(true)
    }

    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        setInteracting(false)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        updateRecenterVisibility()
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        centerContentIfSmallerThanBounds()
        updateRecenterVisibility()
    }

    private func centerContentIfSmallerThanBounds() {
        let offsetX = max((scrollView.bounds.width - scrollView.contentSize.width) * 0.5, 0)
        let offsetY = max((scrollView.bounds.height - scrollView.contentSize.height) * 0.5, 0)
        scrollView.contentInset = UIEdgeInsets(top: offsetY, left: offsetX, bottom: offsetY, right: offsetX)
    }

    private func updateRecenterVisibility() {
        let centerX = max(0, (scrollView.contentSize.width - scrollView.bounds.width) * 0.5)
        let moved = abs(scrollView.contentOffset.x - centerX) > 65 ||
                    scrollView.contentOffset.y > 90 ||
                    abs(scrollView.zoomScale - 1.0) > 0.08
        if moved != lastShowRecenter {
            lastShowRecenter = moved
            onShowRecenterChanged?(moved)
        }
    }

    // MARK: - Low-power CADisplayLink idle drift

    private func setInteracting(_ active: Bool) {
        isInteracting = active
        lastTickTimestamp = nil
        displayLink?.isPaused = active
    }

    private func startDisplayLinkIfNeeded() {
        guard displayLink == nil, window != nil else { return }
        let proxy = DisplayLinkProxy(target: self)
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        // Smooth & energy-efficient idle motion
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        link.add(to: .main, forMode: .common)
        link.isPaused = isInteracting
        displayLink = link
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard !isInteracting, !pillViews.isEmpty, window != nil else { return }
        let dt: CFTimeInterval
        if let last = lastTickTimestamp {
            dt = min(0.05, max(0, link.timestamp - last))
        } else {
            dt = 0
        }
        lastTickTimestamp = link.timestamp
        driftPhaseTime += dt
        guard dt > 0 else { return }

        let elapsed = driftPhaseTime
        let blend = CGFloat(1.0 - exp(-dt * 3.5))
        let visibleRect = scrollView.convert(scrollView.bounds, to: contentView).insetBy(dx: -80, dy: -80)

        for pill in pillViews {
            guard pill.baseFrame.intersects(visibleRect) else { continue }
            let targetX = CGFloat(sin(elapsed * pill.speed + pill.phase) * 4.5)
            let targetY = CGFloat(cos(elapsed * pill.speed * 0.82 + pill.phase * 1.3) * 3.5)
            pill.currentDriftX += (targetX - pill.currentDriftX) * blend
            pill.currentDriftY += (targetY - pill.currentDriftY) * blend
            pill.transform = CGAffineTransform(translationX: pill.currentDriftX, y: pill.currentDriftY)
        }
    }

    @objc private func handleAppWillResignActive() {
        lastTickTimestamp = nil
        displayLink?.isPaused = true
    }

    @objc private func handleAppDidBecomeActive() {
        if !isInteracting {
            lastTickTimestamp = nil
            displayLink?.isPaused = false
        }
    }
}

private final class CapsulePillView: UIView {
    let session: ChatSession
    let accentColor: UIColor
    let phase: Double
    let speed: Double
    let baseFrame: CGRect
    var currentDriftX: CGFloat = 0
    var currentDriftY: CGFloat = 0
    var onTap: ((ChatSession) -> Void)?

    private let avatarView = UIView()
    private let avatarLabel = UILabel()
    private let avatarImageView = UIImageView()
    private let titleLabel = UILabel()
    private let countLabel = UILabel()
    private let tintOverlay = UIView()

    init(frame: CGRect, session: ChatSession, accentColor: UIColor, phase: Double, speed: Double) {
        self.session = session
        self.accentColor = accentColor
        self.phase = phase
        self.speed = speed
        self.baseFrame = frame
        self.currentDriftX = CGFloat(sin(phase) * 4.5)
        self.currentDriftY = CGFloat(cos(phase * 1.3) * 3.5)
        super.init(frame: frame)
        self.transform = CGAffineTransform(translationX: currentDriftX, y: currentDriftY)

        layer.cornerRadius = frame.height * 0.5
        layer.cornerCurve = .continuous
        layer.borderWidth = 0.9
        // Pre-computed shadowPath eliminates expensive offscreen blur passes
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.06
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 2)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: layer.cornerRadius).cgPath

        tintOverlay.frame = bounds
        tintOverlay.layer.cornerRadius = layer.cornerRadius
        tintOverlay.layer.cornerCurve = .continuous
        tintOverlay.isUserInteractionEnabled = false
        addSubview(tintOverlay)

        let avatarSize: CGFloat = 34
        avatarView.frame = CGRect(x: 9, y: (frame.height - avatarSize) * 0.5, width: avatarSize, height: avatarSize)
        avatarView.backgroundColor = accentColor
        avatarView.layer.cornerRadius = avatarSize * 0.5
        avatarView.clipsToBounds = true
        avatarView.isUserInteractionEnabled = false
        addSubview(avatarView)

        avatarLabel.frame = avatarView.bounds
        avatarLabel.text = session.avatarText
        avatarLabel.textColor = .white
        avatarLabel.textAlignment = .center
        avatarLabel.font = .systemFont(ofSize: avatarSize * 0.42, weight: .semibold)
        avatarView.addSubview(avatarLabel)

        avatarImageView.frame = avatarView.bounds
        avatarImageView.contentMode = .scaleAspectFill
        avatarImageView.clipsToBounds = true
        avatarImageView.isHidden = true
        avatarView.addSubview(avatarImageView)

        let activeAccountId = UserDefaults.standard.string(forKey: "foxmemory.local.activeAccountId") ?? "default"
        if let avatarURL = DatabaseManager.resolveMediaURLStatic(relativePath: session.avatarPath, accountId: activeAccountId) {
            let maxPx: CGFloat = max(96, avatarSize * 2)
            let cacheKey = "\(avatarURL.path)|\(Int(maxPx))" as NSString
            if let cached = ThumbnailMemoryCache.shared.object(forKey: cacheKey) {
                avatarImageView.image = cached
                avatarImageView.isHidden = false
                avatarLabel.isHidden = true
            } else {
                DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                    guard let loaded = ImageLoader.downsample(url: avatarURL, maxPixelSize: maxPx) else { return }
                    let cost = Int(loaded.size.width * loaded.size.height * 4)
                    ThumbnailMemoryCache.shared.setObject(loaded, forKey: cacheKey, cost: cost)
                    DispatchQueue.main.async {
                        guard let self else { return }
                        self.avatarImageView.image = loaded
                        self.avatarImageView.isHidden = false
                        self.avatarLabel.isHidden = true
                    }
                }
            }
        }

        let textX = avatarView.frame.maxX + 8
        let textW = frame.width - textX - 12

        if session.messageCount > 0 {
            titleLabel.frame = CGRect(x: textX, y: 11, width: textW, height: 18)
            countLabel.frame = CGRect(x: textX, y: 29, width: textW, height: 14)
            countLabel.text = "\(session.messageCount) 条"
            countLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .medium)
            countLabel.textColor = .secondaryLabel
            addSubview(countLabel)
        } else {
            titleLabel.frame = CGRect(x: textX, y: (frame.height - 18) * 0.5, width: textW, height: 18)
        }
        titleLabel.text = session.title
        titleLabel.font = .systemFont(ofSize: 13.5, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.lineBreakMode = .byTruncatingTail
        addSubview(titleLabel)

        updateAppearanceColors()

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateAppearanceColors() {
        backgroundColor = UIColor.secondarySystemGroupedBackground.withAlphaComponent(0.95)
        tintOverlay.backgroundColor = accentColor.withAlphaComponent(0.08)
        layer.borderColor = accentColor.withAlphaComponent(0.28).cgColor
        layer.shadowColor = UIColor.black.cgColor
    }

    @objc private func handleTap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        UIView.animate(withDuration: 0.1, delay: 0, options: [.curveEaseOut]) {
            self.transform = self.transform.scaledBy(x: 0.93, y: 0.93)
        } completion: { _ in
            UIView.animate(withDuration: 0.22, delay: 0, usingSpringWithDamping: 0.72, initialSpringVelocity: 0.5) {
                self.transform = CGAffineTransform(translationX: self.currentDriftX, y: self.currentDriftY)
            }
            self.onTap?(self.session)
        }
    }
}


// MARK: - Settings, Multi-Account & Cross-Device Export/Import

struct SettingsView: View {
    let onOpenSecurity: () -> Void
    var onOpenFavorites: (() -> Void)? = nil
    var onOpenDateFilter: (() -> Void)? = nil

    @EnvironmentObject private var db: DatabaseManager
    @EnvironmentObject private var vault: VaultManager
    @ObservedObject private var timeTravelManager = TimeTravelModelManager.shared
    @Environment(\.dismiss) private var dismiss

    @AppStorage("foxmemory.session.sort") private var sortOptionRaw: String = SessionSortOption.timeDesc.rawValue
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
    @State private var isDownloadingEmojis = false
    @State private var emojiDownloadStatus: String? = nil
    @State private var emojiDownloadTask: Task<Void, Never>? = nil

    var body: some View {
        NavigationStack {
            Form {
                accountsSection
                Section("列表与收藏") {
                    if let onOpenFavorites {
                        Button {
                            onOpenFavorites()
                        } label: {
                            Label("收藏夹", systemImage: "bookmark")
                        }
                    }
                    if let onOpenDateFilter {
                        Button {
                            onOpenDateFilter()
                        } label: {
                            Label("按日期选择聊天", systemImage: "calendar")
                        }
                    }
                    Picker("聊天记录排序方式", selection: $sortOptionRaw) {
                        ForEach(SessionSortOption.allCases) { opt in
                            Text(opt.label).tag(opt.rawValue)
                        }
                    }
                    .onChange(of: sortOptionRaw) { _, newValue in
                        if let opt = SessionSortOption(rawValue: newValue), opt.isStorageSort {
                            db.computeSessionStorageIfNeeded()
                        }
                    }
                }
                securitySection
                aiSection
                chatManagementSection
                appearanceSection
                aboutSection
                if let toastMessage {
                    Section {
                        Text(toastMessage)
                            .font(.footnote)
                            .foregroundColor(.accentColor)
                    }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showSharePicker) {
                LanShareContactPickerSheet(
                    sessions: db.sessions,
                    selectedUsernames: $selectedShareUsernames
                )
            }
            .alert("新建本地账号", isPresented: $showAddAccount) {
                TextField("例如：备用账号 / 2024归档", text: $newAccountName)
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
                            toastMessage = "已将账号重命名为「\(trimmed)」"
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
    }

    @ViewBuilder
    private var accountsSection: some View {
        Section("本地账号管理（不同账号对应独立记录包）") {
            ForEach(db.accounts) { acc in
                Button {
                    db.switchAccount(to: acc.id)
                    toastMessage = "已切换到「\(acc.name)」"
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(acc.name)
                                .foregroundColor(.primary)
                                .font(.body.weight(acc.id == db.activeAccountId ? .semibold : .regular))
                            Text(acc.isDefault ? "主目录 Documents/" : "独立目录 accounts/\(acc.id)/")
                                .font(.caption2.monospaced())
                                .foregroundColor(.secondary)
                        }
                        Spacer()
                        if acc.id == db.activeAccountId {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(.accentColor)
                        }
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !acc.isDefault {
                        Button("删除", role: .destructive) {
                            accountToDelete = acc
                        }
                    }
                    Button("重命名") {
                        renameAccountText = acc.name
                        accountToRename = acc
                    }
                    .tint(.accentColor)
                }
            }

            Button {
                newAccountName = ""
                showAddAccount = true
            } label: {
                Label("新建本地账号", systemImage: "person.badge.plus")
            }
        }
    }

    @ViewBuilder
    private var securitySection: some View {
        Section("安全") {
            Button {
                onOpenSecurity()
            } label: {
                HStack {
                    Label("安全与加密设置", systemImage: vault.isVaultConfigured ? "lock.shield.fill" : "lock.open")
                    Spacer()
                    Text(vault.isVaultConfigured ? "已启用" : "未开启")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var aiSection: some View {
        Section("AI 与时间旅行") {
            NavigationLink {
                TimeTravelSettingsView()
            } label: {
                HStack {
                    Label("时间旅行与本地模型", systemImage: "sparkles")
                    Spacer()
                    if timeTravelManager.availableUpdateCount > 0 {
                        Text("有 \(timeTravelManager.availableUpdateCount) 个可更新")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var chatManagementSection: some View {
        Section("聊天记录管理") {
            ArchiveIndexMergeSectionView { msg in
                toastMessage = msg
            }

            LanSyncSectionView(
                selectedShareUsernames: $selectedShareUsernames,
                onOpenSharePicker: { showSharePicker = true },
                onImported: { msg in toastMessage = msg }
            )

            MemoryIndexSettingsRow()
        }
    }

    @ViewBuilder
    private var appearanceSection: some View {
        Section {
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
                    .font(.system(size: 16 * fontScale))
                    .foregroundColor(ThemePalette.bubbleTextColor(for: bubbleColorHex))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(ThemePalette.bubbleColor(for: bubbleColorHex), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(ThemePalette.isLightHex(bubbleColorHex) ? Color.black.opacity(0.12) : Color.clear, lineWidth: 0.8)
                    )
            }
            .padding(.vertical, 4)

            Toggle("列表显示最新一条消息内容", isOn: $showListPreview)
            Toggle("显示列表条目分割线", isOn: $showListDividers)

            let assetDoneKey = "foxmemory.assets.downloaded.\(db.activeAccountId)"
            let assetResultKey = "foxmemory.assets.result.\(db.activeAccountId)"
            let isAssetsDownloaded = UserDefaults.standard.bool(forKey: assetDoneKey)
            let savedAssetsResult = UserDefaults.standard.string(forKey: assetResultKey)
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("缺失头像与表情包")
                    Spacer()
                    if isDownloadingEmojis {
                        Button("取消") {
                            emojiDownloadTask?.cancel()
                            emojiDownloadTask = nil
                            isDownloadingEmojis = false
                            emojiDownloadStatus = "已取消下载"
                        }
                        .font(.subheadline)
                        .foregroundStyle(.red)
                    } else if isAssetsDownloaded {
                        Label("已执行下载", systemImage: "checkmark.circle.fill")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Button("下载缺失头像与表情包") {
                            isDownloadingEmojis = true
                            emojiDownloadStatus = "正在扫描缺失头像与表情包..."
                            emojiDownloadTask = Task {
                                let avatarResult = await db.downloadMissingAvatars()
                                if Task.isCancelled { return }
                                let xmls = await db.fetchEmojiMessageContents()
                                if Task.isCancelled { return }
                                var emojiSummary = "未发现表情消息"
                                if !xmls.isEmpty {
                                    let result = await RemoteEmojiFetcher.downloadMissing(xmlContents: xmls) { current, done in
                                        emojiDownloadStatus = "表情包进度 \(done)/\(current.total) · 新增 \(current.downloaded) · 已存在 \(current.skipped) · 失败 \(current.failed)"
                                    }
                                    if Task.isCancelled { return }
                                    if result.total == 0 {
                                        emojiSummary = "无可用表情链接"
                                    } else {
                                        emojiSummary = "共 \(result.total) · 新增 \(result.downloaded) · 已存在 \(result.skipped) · 失败 \(result.failed)"
                                    }
                                }
                                let avatarSummary: String
                                if avatarResult.missingCount == 0 {
                                    avatarSummary = "均已存在"
                                } else if avatarResult.totalWithUrl == 0 {
                                    avatarSummary = "缺失 \(avatarResult.missingCount)（归档无远程头像链接）"
                                } else {
                                    avatarSummary = "缺失 \(avatarResult.missingCount) · 新增 \(avatarResult.downloaded) · 已存在 \(avatarResult.skipped) · 失败 \(avatarResult.failed)"
                                }
                                let finalSummary = "已完成下载 — 头像：\(avatarSummary)；表情包：\(emojiSummary)"
                                await MainActor.run {
                                    UserDefaults.standard.set(true, forKey: assetDoneKey)
                                    UserDefaults.standard.set(finalSummary, forKey: assetResultKey)
                                    isDownloadingEmojis = false
                                    emojiDownloadTask = nil
                                    emojiDownloadStatus = finalSummary
                                }
                            }
                        }
                        .font(.subheadline)
                    }
                }
                if let status = emojiDownloadStatus ?? savedAssetsResult {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 2)

            Picker("主界面布局", selection: $uiTheme) {
                Text("列表视图").tag("list")
                Text("胶囊双列").tag("capsule_grid")
                Text("胶囊画布").tag("capsule")
            }

            DisclosureGroup("主题与色彩自定义") {
                VStack(alignment: .leading, spacing: 14) {
                    Text("内置全局主题配色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ThemePresetGridPicker(
                        presets: ThemePalette.presets,
                        selectedPresetId: themePresetId
                    ) { preset in
                        themePresetId = preset.id
                        bgColorHex = preset.bgHex
                        bubbleColorHex = preset.bubbleHex
                        textColorHex = preset.textHex
                        accentHex = preset.accentHex
                    }

                    Divider()
                    Text("全局背景颜色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ColorGridPicker(
                        swatches: ThemePalette.backgroundSwatches,
                        selectedHex: $bgColorHex
                    )

                    Divider()
                    Text("全局文字颜色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ColorGridPicker(
                        swatches: ThemePalette.textSwatches,
                        selectedHex: $textColorHex
                    )

                    Divider()
                    Text("对话气泡颜色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ColorGridPicker(
                        swatches: ThemePalette.bubbleSwatches,
                        selectedHex: $bubbleColorHex
                    )
                }
                .padding(.vertical, 6)
            }
        } header: {
            Text("外观与主题")
        } footer: {
            Text("已将配色、背景、文字与气泡颜色归类折叠，减少设置页滚动距离。")
        }
    }

    @ViewBuilder
    private var aboutSection: some View {
        Section {
            NavigationLink {
                SponsorDeveloperView()
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.white)
                    Text("赞助开发者")
                        .font(.body.weight(.semibold))
                        .foregroundColor(.white)
                    Spacer()
                    Text("请喝杯咖啡")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.white.opacity(0.9))
                }
                .padding(.vertical, 4)
            }
            .listRowBackground(Color(red: 0.08, green: 0.42, blue: 0.25))
            .tint(.white)
        }

        Section("关于") {
            HStack {
                Text("开发者")
                Spacer()
                Text("小宗Makvo")
                    .foregroundColor(.secondary)
            }
            HStack {
                Text("版本")
                Spacer()
                Text("FoxMemory 1.3.5 (59)")
                    .foregroundColor(.secondary)
            }
            NavigationLink {
                UsageGuideView()
            } label: {
                Text("使用引导")
            }
            NavigationLink {
                OpenSourceLicensesView()
            } label: {
                Text("开源许可与版权声明")
            }
        }
    }
}

struct SponsorDeveloperView: View {
    @State private var statusMessage: String?

    private var qrImage: UIImage? {
        UIImage(named: "SponsorQR")
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                VStack(spacing: 8) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.system(size: 36))
                        .foregroundStyle(Color(red: 0.08, green: 0.42, blue: 0.25))
                    Text("感谢使用FoxMemory，如果您喜欢，可以请开发者一杯咖啡。")
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("开发者：小宗Makvo")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 8)

                VStack(spacing: 12) {
                    if let img = qrImage {
                        Image(uiImage: img)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                    } else {
                        VStack(spacing: 8) {
                            Image(systemName: "qrcode")
                                .font(.system(size: 64))
                                .foregroundStyle(.secondary)
                            Text("未找到收款码图片（SponsorQR）")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                            Text("请将微信收款码命名为 SponsorQR.jpg 放入\nios/FoxMemory/Assets.xcassets/SponsorQR.imageset/")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 36)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    Text("可保存收款码到相册，再使用微信「扫一扫 → 相册」识别并输入任意金额支持开发者。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(16)
                .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(spacing: 10) {
                    Button {
                        openAlipayForPayment()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.right.square.fill")
                            Text("跳转支付宝支持")
                                .font(.body.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color(red: 0.09, green: 0.47, blue: 1.0), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundColor(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        openWeChatForPayment()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                            Text("跳转微信扫一扫")
                                .font(.body.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color(red: 0.08, green: 0.42, blue: 0.25), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundColor(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        saveQRCodeToPhotos()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "square.and.arrow.down")
                            Text("保存微信收款码到相册")
                                .font(.body.weight(.medium))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .foregroundColor(.primary)
                    }
                    .buttonStyle(.plain)
                    .disabled(qrImage == nil)
                    .opacity(qrImage == nil ? 0.5 : 1.0)
                }

                if let statusMessage {
                    Text(statusMessage)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Color(red: 0.08, green: 0.42, blue: 0.25))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("赞助开发者")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func openAlipayForPayment() {
        let rawQR = "https://qr.alipay.com/fkx11451ejhrvfggtaqv55c"
        let encoded = rawQR.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? rawQR
        if let appURL = URL(string: "alipays://platformapi/startapp?saId=10000007&qrcode=\(encoded)"),
           UIApplication.shared.canOpenURL(appURL) {
            UIApplication.shared.open(appURL)
            statusMessage = "已打开支付宝付款页面，感谢你的支持。"
        } else if let webURL = URL(string: rawQR) {
            UIApplication.shared.open(webURL)
            statusMessage = "未检测到支付宝客户端，已在浏览器打开收款链接。"
        }
    }

    private func saveQRCodeToPhotos() {
        guard let img = qrImage else {
            statusMessage = "暂无可保存的收款码图片。"
            return
        }
        UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        statusMessage = "收款码已保存到相册，可在微信「扫一扫 → 相册」中识别。"
    }

    private func openWeChatForPayment() {
        if let img = qrImage {
            UIImageWriteToSavedPhotosAlbum(img, nil, nil, nil)
        }
        let scanURL = URL(string: "weixin://scanqrcode")!
        let fallbackURL = URL(string: "weixin://")!
        if UIApplication.shared.canOpenURL(scanURL) {
            UIApplication.shared.open(scanURL)
            statusMessage = "已打开微信扫一扫，请在相册中选择收款码。"
        } else if UIApplication.shared.canOpenURL(fallbackURL) {
            UIApplication.shared.open(fallbackURL)
            statusMessage = "已打开微信，请在「扫一扫 → 相册」中选择收款码。"
        } else {
            statusMessage = "未检测到微信，请先保存收款码后使用微信扫码。"
        }
    }
}

struct UsageGuideView: View {
    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text("欢迎使用 FoxMemory")
                        .font(.headline)
                    Text("FoxMemory 是一款纯免费、本地离线的聊天记录归档与查阅工具。所有聊天数据与媒体均保存在你的设备本地，不上传任何服务器。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Text("电脑端下载：前往 GitHub 仓库 Makvo/FoxMemory 的 Releases 页面下载 FoxMemory Studio（支持 macOS / Windows）。")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Color.accentColor)
                }
                .padding(.vertical, 4)
            }

            Section("快速开始（4 步完成）") {
                guideStep(
                    index: "1",
                    title: "下载电脑端 FoxMemory Studio",
                    detail: "前往 GitHub 仓库 Makvo/FoxMemory 的 Releases 页面，下载适用于 macOS 或 Windows 的 FoxMemory Studio 客户端。"
                )
                guideStep(
                    index: "2",
                    title: "导出聊天记录包",
                    detail: "打开 Studio，二选一选择数据来源：\n• 电脑端直连导出（推荐，完整保留文件、红包、头像与表情）\n• iOS 未加密备份直读（支持联网补全头像/表情包与 .wxgf 自动转码）"
                )
                guideStep(
                    index: "3",
                    title: "导入到手机 FoxMemory",
                    detail: "将导出的归档包传到手机，二选一：\n• Wi-Fi 局域网无线互传：在「设置 → 聊天记录管理」开启接收，按提示输入 4 位配对 PIN。\n• 文件共享：通过 Finder（macOS）或「文件」App 放入本 App 文档目录。"
                )
                guideStep(
                    index: "4",
                    title: "开始查阅与归档管理",
                    detail: "返回首页即可按联系人/胶囊视图浏览，或点击「重新扫描」刷新数据；如需保护隐私，可在「设置 → 安全与加密」开启锁屏与本地加密。"
                )
            }

            Section("导入目录说明") {
                Text("手动拷贝时，请将以下内容直接放入 FoxMemory 文档目录（不要拖入源码文件夹）：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("• foxmemory_indexed.db（或 .enc）\n• media/\n• media-extra/video/（可选）")
                    .font(.caption.monospaced())
                    .padding(.vertical, 2)
            }

        }
        .navigationTitle("使用引导")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func guideStep(index: String, title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(index)
                .font(.caption.bold())
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(Color.accentColor, in: Circle())
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 2)
    }

    private func guideBullet(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

struct OpenSourceLicenseItem: Identifiable {
    let id = UUID()
    let name: String
    let copyright: String
    let license: String
    let url: String
    let usage: String
    let notice: String
}

private let foxMemoryOpenSourceLicenses: [OpenSourceLicenseItem] = [
    OpenSourceLicenseItem(
        name: "llama.cpp",
        copyright: "Copyright (c) 2023-2024 The ggml authors",
        license: "MIT License",
        url: "https://github.com/ggml-org/llama.cpp",
        usage: "端侧离线 GGUF 模型推理构建脚本",
        notice: "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
    ),
    OpenSourceLicenseItem(
        name: "whisper.cpp",
        copyright: "Copyright (c) 2023-2024 The ggml authors",
        license: "MIT License",
        url: "https://github.com/ggml-org/whisper.cpp",
        usage: "可选语音转文字模型（ggml-base-q5_1.bin）",
        notice: "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
    ),
    OpenSourceLicenseItem(
        name: "ONNX Runtime",
        copyright: "Copyright (c) Microsoft Corporation",
        license: "MIT License",
        url: "https://github.com/microsoft/onnxruntime",
        usage: "可选 ONNX 语音识别模型推理标准",
        notice: "Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated documentation files (the \"Software\"), to deal in the Software without restriction, including without limitation the rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, subject to the following conditions: The above copyright notice and this permission notice shall be included in all copies or substantial portions of the Software."
    ),
    OpenSourceLicenseItem(
        name: "Qwen3.5 / Qwen3-ASR",
        copyright: "Copyright (c) Alibaba Cloud (Qwen Team)",
        license: "Apache License 2.0",
        url: "https://huggingface.co/Qwen",
        usage: "可选下载的时间旅行与语音转文字预置模型",
        notice: "Licensed under the Apache License, Version 2.0. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0"
    ),
    OpenSourceLicenseItem(
        name: "Gemma 4",
        copyright: "Copyright (c) Google LLC",
        license: "Apache License 2.0",
        url: "https://huggingface.co/google",
        usage: "可选下载的多模态预置模型（Gemma 4 E2B）",
        notice: "Licensed under the Apache License, Version 2.0. You may obtain a copy of the License at http://www.apache.org/licenses/LICENSE-2.0"
    ),
    OpenSourceLicenseItem(
        name: "SenseVoiceSmall",
        copyright: "Copyright (c) FunASR / Alibaba Tongyi Lab",
        license: "FunASR Model License v1.1",
        url: "https://github.com/FunAudioLLM/SenseVoice",
        usage: "可选下载的中文语音转文字预置模型",
        notice: "遵循 FunASR Model License v1.1，商用需保留原作者署名与许可说明。"
    ),
    OpenSourceLicenseItem(
        name: "FFmpeg",
        copyright: "Copyright (c) FFmpeg developers",
        license: "LGPL v2.1+ / GPL v2+",
        url: "https://ffmpeg.org",
        usage: "桌面端 FoxMemory Studio 外部调用，用于 .wxgf 媒体转码",
        notice: "FoxMemory App 本身不内置 FFmpeg 二进制；仅在桌面端检测到系统已安装 ffmpeg 时按需外部调用。"
    ),
    OpenSourceLicenseItem(
        name: "SQLCipher",
        copyright: "Copyright (c) Zetetic LLC",
        license: "BSD-3-Clause License",
        url: "https://www.zetetic.net/sqlcipher/",
        usage: "桌面端 FoxMemory Studio 外部调用，用于本地数据库解密校验",
        notice: "Redistribution and use in source and binary forms, with or without modification, are permitted provided that the copyright notice and disclaimer are retained."
    )
]

struct OpenSourceLicensesView: View {
    var body: some View {
        List {
            Section {
                Text("FoxMemory 感谢以下开源项目与模型作者。下表保留了本应用及相关组件所使用的开源项目原作者版权声明与许可证摘要。用户自行通过链接添加的第三方模型由对应作者协议约束。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            ForEach(foxMemoryOpenSourceLicenses) { item in
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(item.name)
                                .font(.headline)
                            Spacer()
                            Text(item.license)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.accentColor.opacity(0.14))
                                .foregroundStyle(Color.accentColor)
                                .clipShape(Capsule())
                        }
                        Text(item.copyright)
                            .font(.caption)
                            .foregroundStyle(.primary)
                        Text(item.usage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(item.notice)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.top, 2)
                        if let link = URL(string: item.url) {
                            Link(item.url, destination: link)
                                .font(.caption2)
                                .padding(.top, 2)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .navigationTitle("开源许可与版权声明")
        .navigationBarTitleDisplayMode(.inline)
    }
}


// MARK: - FoxSync v1 LAN Discovery & Wi-Fi Handshake (iOS <-> Android <-> Desktop)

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
    private var bgTaskID: UIBackgroundTaskIdentifier = .invalid
    private var activeResolveConnection: NWConnection?

    private func updateKeepAwake() {
        let shouldKeep = isHosting || isPulling
        DispatchQueue.main.async {
            UIApplication.shared.isIdleTimerDisabled = shouldKeep
            if shouldKeep {
                self.beginKeepAliveBackgroundTask()
            } else {
                self.endKeepAliveBackgroundTask()
            }
        }
    }

    private func beginKeepAliveBackgroundTask() {
        guard bgTaskID == .invalid else { return }
        bgTaskID = UIApplication.shared.beginBackgroundTask(withName: "FoxSyncTransfer") { [weak self] in
            self?.endKeepAliveBackgroundTask()
        }
    }

    private func endKeepAliveBackgroundTask() {
        guard bgTaskID != .invalid else { return }
        let id = bgTaskID
        bgTaskID = .invalid
        UIApplication.shared.endBackgroundTask(id)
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
            let deviceName = UIDevice.current.name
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
                    "device": UIDevice.current.name,
                    "platform": "ios",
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
        DisclosureGroup("Wi-Fi 局域网握手互传（含全部媒体）") {
            Toggle("仅分享部分联系人", isOn: $shareOnlySelected)
                .disabled(sync.isHosting || isPreparingShare)

            if shareOnlySelected {
                Button {
                    onOpenSharePicker()
                } label: {
                    HStack {
                        Label("选择要共享的联系人", systemImage: "person.2.circle")
                        Spacer()
                        Text("已选 \(selectedShareUsernames.count) 个")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .disabled(sync.isHosting || isPreparingShare)
            }

            if !shareErrorText.isEmpty {
                Text(shareErrorText)
                    .font(.caption)
                    .foregroundColor(.red)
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

            if isPreparingShare {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在生成筛选后的临时共享库…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            if sync.isHosting {
                if sync.filteredSessionCount > 0 {
                    Text("当前仅共享 \(sync.filteredSessionCount) 个已选联系人及关联媒体")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                HStack {
                    Text("配对码")
                    Spacer()
                    Text(sync.pinCode)
                        .font(.title3.weight(.bold).monospacedDigit())
                        .foregroundColor(.accentColor)
                }
                if sync.sentFiles > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("已发送 \(sync.sentFiles) 个文件（\(fmtMB(sync.sentBytes))）")
                            .font(.caption.monospacedDigit())
                            .foregroundColor(.green)
                        Text(sync.lastSentFile)
                            .font(.caption2.monospaced())
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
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
                    Text(sync.currentFile)
                        .font(.caption2.monospaced())
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                    Button("取消接收", role: .destructive) {
                        sync.cancelPull()
                    }
                    .font(.caption)
                }
                .padding(.vertical, 4)
            }

            Button {
                if sync.isBrowsing { sync.stopBrowsing() } else { sync.startBrowsing() }
            } label: {
                Label(sync.isBrowsing ? "停止搜索附近设备" : "搜索附近 FoxMemory 设备", systemImage: "wifi")
            }

            ForEach(sync.peers) { peer in
                Button {
                    if selectedPeer?.id == peer.id {
                        selectedPeer = nil
                    } else {
                        inputPin = ""
                        peerTargetAccountId = Self.newAccountTag
                        peerTargetName = peer.name
                        selectedPeer = peer
                    }
                } label: {
                    HStack {
                        Image(systemName: "desktopcomputer.and.iphone")
                            .foregroundColor(.accentColor)
                        Text(peer.name)
                            .foregroundColor(.primary)
                        Spacer()
                        Text(selectedPeer?.id == peer.id ? "收起" : "接收")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.accentColor)
                    }
                }
                .disabled(sync.isPulling)
            }

            if let peer = selectedPeer {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("配对设备：\(peer.name)", systemImage: "link")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Button("取消") {
                            selectedPeer = nil
                        }
                        .font(.caption)
                        .foregroundColor(.secondary)
                    }

                    TextField("输入 4 位配对码", text: $inputPin)
                        .keyboardType(.numberPad)
                        .textFieldStyle(.roundedBorder)

                    Picker("目标本地账号", selection: $peerTargetAccountId) {
                        Text("新建 / 按名称独立目录").tag(Self.newAccountTag)
                        ForEach(db.accounts) { acc in
                            Text("已有：\(acc.name)").tag(acc.id)
                        }
                    }

                    if peerTargetAccountId == Self.newAccountTag {
                        TextField("新账号名称（留空则用设备名）", text: $peerTargetName)
                            .textFieldStyle(.roundedBorder)
                    }

                    Text("导入第二个账号时，请输入新的账号名称（例如「小号」），避免覆盖已有账号目录。")
                        .font(.caption2)
                        .foregroundColor(.secondary)

                    HStack {
                        Spacer()
                        Button("开始接收") {
                            let pin = inputPin.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !pin.isEmpty else { return }
                            let acc = resolveTargetAccount(
                                selectedId: peerTargetAccountId,
                                customName: peerTargetName,
                                fallbackName: peer.name
                            )
                            selectedPeer = nil
                            sync.statusText = "正在与 \(peer.name) 握手（目标：\(acc.name)，自动断点续传）..."
                            sync.resolveAndPull(peer: peer, pin: pin, into: db.directoryURL(for: acc.id)) { res in
                                handlePullResult(res, accountId: acc.id, accountName: acc.name)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(inputPin.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || sync.isPulling)
                    }
                }
                .padding(.vertical, 6)
            }

            Button("手动输入 IP 与配对码接收...") {
                showManual.toggle()
            }
            .font(.footnote)

            if showManual {
                HStack {
                    TextField("对方 IP", text: $manualHost)
                        .keyboardType(.decimalPad)
                    TextField("端口", text: $manualPort)
                        .keyboardType(.numberPad)
                        .frame(width: 72)
                    TextField("配对码", text: $inputPin)
                        .keyboardType(.numberPad)
                        .frame(width: 68)
                }
                Picker("接收到账号", selection: $manualTargetAccountId) {
                    Text("新建 / 按名称独立目录").tag(Self.newAccountTag)
                    ForEach(db.accounts) { acc in
                        Text("已有：\(acc.name)").tag(acc.id)
                    }
                }
                if manualTargetAccountId == Self.newAccountTag {
                    TextField("新账号名称（如：小号 / 2026归档）", text: $manualTargetName)
                }
                Button("立即握手接收") {
                    guard let p = Int(manualPort), !manualHost.isEmpty, !inputPin.isEmpty else { return }
                    let acc = resolveTargetAccount(
                        selectedId: manualTargetAccountId,
                        customName: manualTargetName,
                        fallbackName: "Wi-Fi 接收"
                    )
                    sync.pull(host: manualHost, port: p, pin: inputPin, into: db.directoryURL(for: acc.id)) { res in
                        handlePullResult(res, accountId: acc.id, accountName: acc.name)
                    }
                }
                .disabled(sync.isPulling)
            }

            if sync.isHosting || sync.isPulling {
                Label("传输中已启用屏幕常亮与后台保活任务", systemImage: "bolt.shield.fill")
                    .font(.caption2)
                    .foregroundColor(.green)
            }

            if !sync.statusText.isEmpty {
                Text(sync.statusText)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }

        .onDisappear {
            if !sync.isHosting && !sync.isPulling {
                sync.stopAll()
            }
        }
    }

    private func resolveTargetAccount(selectedId: String, customName: String, fallbackName: String) -> LocalAccount {
        if selectedId != Self.newAccountTag,
           let existing = db.accounts.first(where: { $0.id == selectedId }) {
            return existing
        }
        let trimmed = customName.trimmingCharacters(in: .whitespacesAndNewlines)
        return reuseOrCreateAccount(named: trimmed.isEmpty ? fallbackName : trimmed)
    }

    private func reuseOrCreateAccount(named name: String) -> LocalAccount {
        if let existing = db.accounts.first(where: { $0.name == name }) {
            return existing
        }
        return db.createAccount(name: name)
    }

    private func handlePullResult(_ result: Result<Int, Error>, accountId: String, accountName: String) {
        switch result {
        case .success(let count):
            db.switchAccount(to: accountId)
            sync.statusText = "接收完成：共 \(count) 个文件（含数据库与媒体）"
            onImported("已从 Wi-Fi 接收 \(count) 个文件并切换至「\(accountName)」")
        case .failure(let err):
            // Keep account & all downloaded/.part files so the next attempt resumes automatically!
            sync.statusText = "已暂停并保留进度：\(err.localizedDescription)（再次点击可断点续传）"
            onImported("传输中断，已保留已下载文件，再次选择「\(accountName)」即可断点续传")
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

struct ThemePreset: Identifiable {
    let id: String
    let name: String
    let subtitle: String
    let bgHex: String
    let bubbleHex: String
    let textHex: String
    let accentHex: String
    let schemeRaw: String // "system" | "light" | "dark"
}

struct ThemeSwatch: Identifiable {
    let id: String
    let name: String
    let hex: String
    let color: Color
    var isSystemDefault: Bool = false
}

enum ThemePalette {
    static let presets: [ThemePreset] = [
        ThemePreset(id: "system", name: "系统默认", subtitle: "跟随深浅模式", bgHex: "default", bubbleHex: "#007AFF", textHex: "auto", accentHex: "#007AFF", schemeRaw: "system"),
        ThemePreset(id: "wechat", name: "经典绿", subtitle: "清爽浅底绿泡", bgHex: "#F5F5F7", bubbleHex: "#07C160", textHex: "#111111", accentHex: "#07C160", schemeRaw: "light"),
        ThemePreset(id: "ocean", name: "海雾清蓝", subtitle: "宁静青蓝阅读", bgHex: "#E8F1F2", bubbleHex: "#0A4D8C", textHex: "#1A365D", accentHex: "#0A4D8C", schemeRaw: "light"),
        ThemePreset(id: "paper", name: "暖纸书卷", subtitle: "柔和象牙护眼", bgHex: "#FBF8F1", bubbleHex: "#4A3426", textHex: "#2C2C2E", accentHex: "#8C5A3C", schemeRaw: "light"),
        ThemePreset(id: "mint", name: "薄荷森绿", subtitle: "轻盈自然色调", bgHex: "#EDF4F0", bubbleHex: "#1E4631", textHex: "#1E4631", accentHex: "#2B7A54", schemeRaw: "light"),
        ThemePreset(id: "sakura", name: "樱花粉黛", subtitle: "温柔玫瑰氛围", bgHex: "#FCEFF2", bubbleHex: "#FF2D55", textHex: "#2C2C2E", accentHex: "#FF2D55", schemeRaw: "light"),
        ThemePreset(id: "slate", name: "深空石板", subtitle: "低对比度暗色", bgHex: "#2C2F36", bubbleHex: "#007AFF", textHex: "#F5F5F7", accentHex: "#4A9EFF", schemeRaw: "dark"),
        ThemePreset(id: "midnight", name: "午夜曜黑", subtitle: "沉浸深紫夜景", bgHex: "#1C1C1E", bubbleHex: "#5856D6", textHex: "#F2EFE9", accentHex: "#7A78F0", schemeRaw: "dark")
    ]

    static func accentColor(for hex: String) -> Color {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6 else { return Color(hex: "#007AFF") }
        return Color(hex: hex)
    }

    static func preferredColorScheme(for presetId: String) -> ColorScheme? {
        guard let preset = presets.first(where: { $0.id == presetId }) else { return nil }
        switch preset.schemeRaw {
        case "light": return .light
        case "dark": return .dark
        default: return nil
        }
    }
    static let backgroundSwatches: [ThemeSwatch] = [
        ThemeSwatch(id: "default", name: "系统", hex: "default", color: Color(.systemBackground), isSystemDefault: true),
        ThemeSwatch(id: "#FFFFFF", name: "纯白", hex: "#FFFFFF", color: Color(hex: "#FFFFFF")),
        ThemeSwatch(id: "#FBF8F1", name: "象牙", hex: "#FBF8F1", color: Color(hex: "#FBF8F1")),
        ThemeSwatch(id: "#F5F5F7", name: "浅灰", hex: "#F5F5F7", color: Color(hex: "#F5F5F7")),
        ThemeSwatch(id: "#F8F4EC", name: "暖米", hex: "#F8F4EC", color: Color(hex: "#F8F4EC")),
        ThemeSwatch(id: "#F3EAE0", name: "杏仁", hex: "#F3EAE0", color: Color(hex: "#F3EAE0")),
        ThemeSwatch(id: "#EDF4F0", name: "薄荷", hex: "#EDF4F0", color: Color(hex: "#EDF4F0")),
        ThemeSwatch(id: "#E8F1F2", name: "海雾", hex: "#E8F1F2", color: Color(hex: "#E8F1F2")),
        ThemeSwatch(id: "#EEF3FB", name: "雾蓝", hex: "#EEF3FB", color: Color(hex: "#EEF3FB")),
        ThemeSwatch(id: "#E6EEFA", name: "冰蓝", hex: "#E6EEFA", color: Color(hex: "#E6EEFA")),
        ThemeSwatch(id: "#F5EFFA", name: "淡紫", hex: "#F5EFFA", color: Color(hex: "#F5EFFA")),
        ThemeSwatch(id: "#FCEFF2", name: "樱粉", hex: "#FCEFF2", color: Color(hex: "#FCEFF2")),
        ThemeSwatch(id: "#2C2F36", name: "石板", hex: "#2C2F36", color: Color(hex: "#2C2F36")),
        ThemeSwatch(id: "#1C1C1E", name: "深灰", hex: "#1C1C1E", color: Color(hex: "#1C1C1E")),
        ThemeSwatch(id: "#0B0B0D", name: "纯黑", hex: "#0B0B0D", color: Color(hex: "#0B0B0D"))
    ]

    static let textSwatches: [ThemeSwatch] = [
        ThemeSwatch(id: "auto", name: "自动", hex: "auto", color: Color(.label), isSystemDefault: true),
        ThemeSwatch(id: "#111111", name: "曜黑", hex: "#111111", color: Color(hex: "#111111")),
        ThemeSwatch(id: "#2C2C2E", name: "深炭", hex: "#2C2C2E", color: Color(hex: "#2C2C2E")),
        ThemeSwatch(id: "#48484A", name: "石板灰", hex: "#48484A", color: Color(hex: "#48484A")),
        ThemeSwatch(id: "#6E6E73", name: "中灰", hex: "#6E6E73", color: Color(hex: "#6E6E73")),
        ThemeSwatch(id: "#FFFFFF", name: "纯白", hex: "#FFFFFF", color: Color(hex: "#FFFFFF")),
        ThemeSwatch(id: "#F2EFE9", name: "象牙白", hex: "#F2EFE9", color: Color(hex: "#F2EFE9")),
        ThemeSwatch(id: "#1A365D", name: "海蓝", hex: "#1A365D", color: Color(hex: "#1A365D")),
        ThemeSwatch(id: "#1E4631", name: "墨绿", hex: "#1E4631", color: Color(hex: "#1E4631")),
        ThemeSwatch(id: "#4A3426", name: "暖棕", hex: "#4A3426", color: Color(hex: "#4A3426"))
    ]

    static let bubbleSwatches: [ThemeSwatch] = [
        ThemeSwatch(id: "#FFFFFF", name: "纯白", hex: "#FFFFFF", color: Color(hex: "#FFFFFF")),
        ThemeSwatch(id: "#F2F2F7", name: "浅灰", hex: "#F2F2F7", color: Color(hex: "#F2F2F7")),
        ThemeSwatch(id: "#FFF3D6", name: "奶油", hex: "#FFF3D6", color: Color(hex: "#FFF3D6")),
        ThemeSwatch(id: "#007AFF", name: "经典蓝", hex: "#007AFF", color: Color(hex: "#007AFF")),
        ThemeSwatch(id: "#0A4D8C", name: "深海蓝", hex: "#0A4D8C", color: Color(hex: "#0A4D8C")),
        ThemeSwatch(id: "#07C160", name: "翡翠绿", hex: "#07C160", color: Color(hex: "#07C160")),
        ThemeSwatch(id: "#34C759", name: "翠绿", hex: "#34C759", color: Color(hex: "#34C759")),
        ThemeSwatch(id: "#65C466", name: "青柠", hex: "#65C466", color: Color(hex: "#65C466")),
        ThemeSwatch(id: "#00B8D9", name: "晴青", hex: "#00B8D9", color: Color(hex: "#00B8D9")),
        ThemeSwatch(id: "#5856D6", name: "靛紫", hex: "#5856D6", color: Color(hex: "#5856D6")),
        ThemeSwatch(id: "#AF52DE", name: "兰紫", hex: "#AF52DE", color: Color(hex: "#AF52DE")),
        ThemeSwatch(id: "#FF2D55", name: "玫瑰", hex: "#FF2D55", color: Color(hex: "#FF2D55")),
        ThemeSwatch(id: "#FF6B57", name: "珊瑚", hex: "#FF6B57", color: Color(hex: "#FF6B57")),
        ThemeSwatch(id: "#FF9500", name: "琥珀", hex: "#FF9500", color: Color(hex: "#FF9500")),
        ThemeSwatch(id: "#3A3A3C", name: "石墨", hex: "#3A3A3C", color: Color(hex: "#3A3A3C"))
    ]

    static func backgroundColor(for hex: String) -> Color {
        if hex == "default" || hex.isEmpty {
            return Color(.systemBackground)
        }
        return Color(hex: hex)
    }

    static func bubbleColor(for hex: String) -> Color {
        if hex.isEmpty {
            return Color(hex: "#007AFF")
        }
        return Color(hex: hex)
    }

    static func isLightHex(_ hex: String) -> Bool {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard clean.count == 6, let val = UInt64(clean, radix: 16) else { return false }
        let r = Double((val >> 16) & 0xFF) / 255.0
        let g = Double((val >> 8) & 0xFF) / 255.0
        let b = Double(val & 0xFF) / 255.0
        return (0.299 * r + 0.587 * g + 0.114 * b) > 0.60
    }

    static func isLightBackground(for bgHex: String) -> Bool {
        if bgHex == "default" || bgHex.isEmpty { return true }
        return isLightHex(bgHex)
    }

    static func primaryTextColor(for textHex: String, bgHex: String) -> Color {
        if textHex == "auto" || textHex.isEmpty {
            if bgHex == "default" || bgHex.isEmpty {
                return .primary
            }
            return isLightHex(bgHex) ? Color(hex: "#111111") : Color(hex: "#F5F5F7")
        }
        return Color(hex: textHex)
    }

    static func secondaryTextColor(for textHex: String, bgHex: String) -> Color {
        if textHex == "auto" || textHex.isEmpty {
            if bgHex == "default" || bgHex.isEmpty {
                return .secondary
            }
            return isLightHex(bgHex) ? Color(hex: "#5E6066") : Color(hex: "#A1A1A6")
        }
        return Color(hex: textHex).opacity(0.68)
    }

    static func bubbleTextColor(for bubbleHex: String) -> Color {
        return isLightHex(bubbleHex) ? Color(hex: "#111111") : .white
    }
}

struct LiquidGlassSearchBar: View {
    @Binding var text: String
    var placeholder: String = "搜索联系人或聊天文字"
    var searchButtonTitle: String? = nil
    var onSubmit: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(isDark ? Color.white.opacity(0.72) : Color.black.opacity(0.55))

            TextField("", text: $text, prompt: Text(placeholder).foregroundColor(isDark ? Color.white.opacity(0.48) : Color.black.opacity(0.42)))
                .font(.system(size: 15.5))
                .foregroundColor(isDark ? Color.white.opacity(0.95) : Color.black.opacity(0.92))
                .tint(isDark ? .white : .accentColor)
                .submitLabel(.search)
                .onSubmit { onSubmit?() }

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundColor(isDark ? Color.white.opacity(0.48) : Color.black.opacity(0.35))
                }
                .buttonStyle(.plain)
            }

            if let title = searchButtonTitle {
                Button {
                    onSubmit?()
                } label: {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(Color.accentColor, in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, searchButtonTitle != nil ? 6 : 14)
        .padding(.vertical, searchButtonTitle != nil ? 5 : 10)
        .background(
            ZStack {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(isDark ? Color.white.opacity(0.12) : Color.white.opacity(0.55))
            }
        )
        .overlay(
            Capsule()
                .strokeBorder(
                    LinearGradient(
                        colors: isDark
                            ? [Color.white.opacity(0.36), Color.white.opacity(0.10)]
                            : [Color.white.opacity(0.90), Color.black.opacity(0.12)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.0
                )
        )
        .shadow(color: Color.black.opacity(isDark ? 0.30 : 0.08), radius: 10, x: 0, y: 4)
    }
}

private struct ThemePresetGridPicker: View {
    let presets: [ThemePreset]
    let selectedPresetId: String
    let onSelect: (ThemePreset) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 2)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(presets) { preset in
                let isSelected = selectedPresetId == preset.id
                let previewBg = preset.bgHex == "default" ? Color(.systemBackground) : Color(hex: preset.bgHex)
                let previewBubble = Color(hex: preset.bubbleHex)
                let previewAccent = Color(hex: preset.accentHex)
                Button {
                    onSelect(preset)
                } label: {
                    HStack(spacing: 10) {
                        ZStack {
                            Circle()
                                .fill(previewBg)
                                .frame(width: 30, height: 30)
                                .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.8))
                            Circle()
                                .fill(previewBubble)
                                .frame(width: 14, height: 14)
                                .offset(x: 6, y: 6)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(preset.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            Text(preset.subtitle)
                                .font(.system(size: 10.5))
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundColor(previewAccent)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(Color(.secondarySystemGroupedBackground))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(isSelected ? previewAccent : Color.primary.opacity(0.10), lineWidth: isSelected ? 1.8 : 0.7)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }
}

private struct ColorGridPicker: View {
    let swatches: [ThemeSwatch]
    @Binding var selectedHex: String

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(swatches) { swatch in
                let isSelected = selectedHex.lowercased() == swatch.hex.lowercased()
                Button {
                    selectedHex = swatch.hex
                } label: {
                    VStack(spacing: 4) {
                        ZStack {
                            Circle()
                                .fill(swatch.color)
                                .frame(width: 34, height: 34)
                                .overlay(
                                    Circle()
                                        .stroke(isSelected ? Color.accentColor : Color.primary.opacity(0.22), lineWidth: isSelected ? 2.6 : 0.9)
                                )
                            if isSelected {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundColor(isLight(swatch.hex) ? .black : .white)
                            } else if swatch.isSystemDefault {
                                Text("A")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(swatch.hex == "auto" ? Color(.systemBackground) : .primary)
                            }
                        }
                        Text(swatch.name)
                            .font(.system(size: 10.5))
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func isLight(_ hex: String) -> Bool {
        if hex == "default" { return true }
        if hex == "auto" { return false }
        return ThemePalette.isLightHex(hex)
    }
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: clean).scanHexInt64(&int)
        let r, g, b: UInt64
        switch clean.count {
        case 6:
            (r, g, b) = ((int >> 16) & 0xFF, (int >> 8) & 0xFF, int & 0xFF)
        default:
            (r, g, b) = (0, 122, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255.0,
            green: Double(g) / 255.0,
            blue: Double(b) / 255.0,
            opacity: 1.0
        )
    }
}


private struct LanShareContactPickerSheet: View {
    let sessions: [ChatSession]
    @Binding var selectedUsernames: Set<String>
    @Environment(\.dismiss) private var dismiss
    @State private var searchText = ""

    private var filteredSessions: [ChatSession] {
        let terms = DatabaseManager.splitSearchKeywords(searchText).map { $0.lowercased() }
        if terms.isEmpty { return sessions }
        return sessions.filter {
            DatabaseManager.matchesContactQuery(session: $0, terms: terms)
        }
    }

    var body: some View {
        NavigationStack {
            List(filteredSessions) { session in
                let isSelected = selectedUsernames.contains(session.username)
                Button {
                    if isSelected {
                        selectedUsernames.remove(session.username)
                    } else {
                        selectedUsernames.insert(session.username)
                    }
                } label: {
                    HStack {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(isSelected ? .accentColor : .secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(session.title)
                                .foregroundColor(.primary)
                                .lineLimit(1)
                            if session.messageCount > 0 {
                                Text("\(session.messageCount) 条消息")
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                        }
                        Spacer()
                    }
                }
            }
            .searchable(text: $searchText, prompt: "搜索联系人 / 群聊")
            .navigationTitle("选择共享联系人（\(selectedUsernames.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(selectedUsernames.count == filteredSessions.count && !filteredSessions.isEmpty ? "清空" : "全选") {
                        let visible = Set(filteredSessions.map { $0.username })
                        if visible.isSubset(of: selectedUsernames) && !visible.isEmpty {
                            selectedUsernames.subtract(visible)
                        } else {
                            selectedUsernames.formUnion(visible)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 收藏夹列表与详情页（独立快照平铺气泡浏览）

struct FavoritesView: View {
    @ObservedObject private var favoritesStore = FavoritesStore.shared
    @Environment(\.dismiss) private var dismiss

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            Group {
                if favoritesStore.entries.isEmpty {
                    ContentUnavailableView(
                        "暂无收藏",
                        systemImage: "bookmark",
                        description: Text("在聊天页面长按消息或多选消息即可添加到收藏夹。已收藏的消息会独立保存快照。")
                    )
                } else {
                    List {
                        ForEach(favoritesStore.entries) { entry in
                            NavigationLink {
                                FavoriteDetailView(entry: entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    HStack {
                                        Text(entry.sessionTitle)
                                            .font(.body.weight(.semibold))
                                            .lineLimit(1)
                                        Spacer()
                                        Text("\(entry.messages.count) 条")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(.secondary)
                                    }
                                    if let first = entry.messages.first {
                                        Text(favoriteListPreview(for: first))
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                    Text("收藏于 \(Self.dateFormatter.string(from: entry.savedDate))")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 3)
                            }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("取消收藏", role: .destructive) {
                                    favoritesStore.removeEntry(id: entry.id)
                                }
                            }
                        }
                    }
                    .listStyle(.insetGrouped)
                }
            }
            .navigationTitle("收藏夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func favoriteListPreview(for msg: FavoriteMessageSnapshot) -> String {
        switch msg.kind {
        case .image: return "[图片]"
        case .video: return "[视频]"
        case .voice: return "[语音消息]"
        case .emoji: return "[表情]"
        default:
            let parsed = SpecialMessageParser.searchPreviewText(for: msg.content)
            return parsed.isEmpty ? "[消息]" : parsed
        }
    }
}

struct FavoriteDetailView: View {
    let entry: FavoriteEntry
    @EnvironmentObject private var db: DatabaseManager
    @ObservedObject private var favoritesStore = FavoritesStore.shared
    @StateObject private var voiceManager = VoiceAudioManager()
    @Environment(\.dismiss) private var dismiss

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    private var snapshotMessages: [ChatMessage] {
        entry.messages.map { msg in
            ChatMessage(
                localId: msg.localId,
                serverId: msg.serverId,
                sortSeq: 0,
                realSenderId: 0,
                createTime: msg.createTime,
                localType: msg.localType,
                content: msg.content,
                isFromMe: msg.isFromMe,
                mediaPath: msg.mediaPath,
                mediaKind: msg.mediaKind
            )
        }
    }

    private var galleryItems: [MediaItem] {
        snapshotMessages.compactMap { msg in
            guard msg.kind == .image || msg.kind == .video,
                  let url = db.resolveMediaURL(relativePath: msg.mediaPath) else { return nil }
            return MediaItem(
                localId: msg.localId,
                serverId: msg.serverId,
                createTime: msg.createTime,
                isVideo: msg.kind == .video,
                url: url
            )
        }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                VStack(spacing: 6) {
                    Text(entry.sessionTitle)
                        .font(.title3.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text("共 \(entry.messages.count) 条已收藏消息 · 独立快照保存")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
                .padding(.bottom, 8)

                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(snapshotMessages) { msg in
                        VStack(alignment: msg.isFromMe ? .trailing : .leading, spacing: 3) {
                            Text(Self.timeFormatter.string(from: msg.date))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 4)

                            MessageBubbleRow(
                                message: msg,
                                mediaURL: db.resolveMediaURL(relativePath: msg.mediaPath),
                                voiceManager: voiceManager,
                                onTapImage: { url in openGallery(at: url) },
                                onTapVideo: { url in openGallery(at: url) }
                            )
                        }
                        .frame(maxWidth: .infinity, alignment: msg.isFromMe ? .trailing : .leading)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 24)
            }
        }
        .navigationTitle("收藏详情")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("取消收藏", role: .destructive) {
                    favoritesStore.removeEntry(id: entry.id)
                    dismiss()
                }
            }
        }
        .onDisappear {
            voiceManager.stop()
        }
    }

    private func openGallery(at url: URL) {
        let items = galleryItems
        guard let idx = items.firstIndex(where: { $0.url == url }) else { return }
        NativeMediaGalleryController.present(
            items: items,
            initialIndex: idx,
            sourceFrameProvider: { _ in nil }
        )
    }
}

private struct MemoryIndexSettingsRow: View {
    @EnvironmentObject var db: DatabaseManager
    @ObservedObject private var memoryIndex = MemoryIndexManager.shared
    @ObservedObject private var modelManager = TimeTravelModelManager.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("本地记忆索引", systemImage: "brain.head.profile")
                Spacer()
                if memoryIndex.isIndexing {
                    Button("取消") {
                        memoryIndex.cancelIndexing()
                    }
                    .font(.caption)
                    .foregroundColor(.secondary)
                } else {
                    Button(memoryIndex.chunkCount > 0 ? "重建索引" : "建立索引") {
                        memoryIndex.rebuildIndex(db: db, embeddingModelURL: modelManager.localEmbeddingModelURL)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundColor(.teal)
                }
            }

            if memoryIndex.isIndexing {
                ProgressView(value: memoryIndex.progress)
                    .tint(.teal)
            }

            Text(memoryIndex.statusText)
                .font(.caption)
                .foregroundColor(.secondary)

            if modelManager.localEmbeddingModelURL == nil {
                Text("提示：当前使用段落上下文 + 结构化索引。如需语义向量召回，将轻量 Embedding GGUF（如 bge-small-zh-v1.5）放入模型目录后点击重建即可。")
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.vertical, 2)
        .onAppear {
            memoryIndex.refreshStats(accountId: db.activeAccountId)
        }
    }
}
