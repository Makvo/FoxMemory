import SwiftUI
import UIKit
import AVFoundation
import QuickLook

struct ChatDetailView: View {
    let session: ChatSession
    var initialJumpMessage: ChatMessage? = nil
    var initialSearchKeyword: String? = nil

    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss
    @StateObject private var voiceManager = VoiceAudioManager()

    @State private var messages: [ChatMessage] = []
    @State private var displayRows: [ChatDisplayRow] = []
    @State private var senderNameMap: [Int64: String] = [:]
    @State private var mediaItems: [MediaItem] = []
    @State private var isLoading = false
    @State private var hasMoreOlder = true
    @State private var hasMoreNewer = false
    @State private var isLoadingOlder = false
    @State private var isLoadingNewer = false
    private let preloadThreshold = 25
    @State private var isReadyToDisplay = false
    @State private var canTriggerPreload = false
    @State private var highlightedMessageId: String?
    @State private var tableUpdateToken: Int = 0
    @State private var tableUpdateKind: ChatTableUpdateKind = .refreshVisible

    @AppStorage("foxmemory.bgColor") private var bgColorHex: String = "default"
    @AppStorage("foxmemory.textColor") private var textColorHex: String = "auto"
    @AppStorage("foxmemory.fontScale") private var fontScale: Double = 1.0
    @AppStorage("foxmemory.bubbleColor") private var bubbleColorHex: String = "#007AFF"
    @State private var showSearch = false
    @State private var searchKeyword = ""
    @State private var searchResults: [ChatMessage] = []
    @State private var isSearching = false

    @State private var activeSearchKeyword: String? = nil
    @State private var searchNavMatches: [ChatMessage] = []
    @State private var searchNavIndex: Int = 0
    @State private var isLoadingSearchNav = false
    @State private var showSearchNavList = false

    @State private var showProfile = false
    @State private var navigateToSession: ChatSession? = nil
    @State private var showMediaOverview = false
    @State private var pendingLocateItem: MediaItem? = nil
    private let anchorStore = MediaViewAnchorStore()
    @State private var isSelectingMedia = false
    @State private var selectedMediaIds: Set<String> = []
    @State private var isSavingMedia = false
    @State private var toastText: String?

    private let pageSize = 80

    var body: some View {
        ZStack(alignment: .top) {
            if messages.isEmpty && !isLoading {
                VStack(spacing: 12) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 36))
                        .foregroundColor(.secondary)
                    Text("暂无显示的消息")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Button("重新加载") {
                        isReadyToDisplay = false
                        canTriggerPreload = false
                        loadInitialLatest()
                    }
                    .buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ChatMessageTableView(
                    rows: displayRows,
                    updateToken: tableUpdateToken,
                    updateKind: tableUpdateKind,
                    db: db,
                    anchorStore: anchorStore,
                    voiceManager: voiceManager,
                    highlightedMessageId: highlightedMessageId,
                    senderNameMap: senderNameMap,
                    isGroupChat: session.username.hasSuffix("@chatroom"),
                    isSelectingMedia: isSelectingMedia,
                    selectedMediaIds: selectedMediaIds,
                    bgColorHex: bgColorHex,
                    textColorHex: textColorHex,
                    bubbleColorHex: bubbleColorHex,
                    fontScale: fontScale,
                    hasMoreOlder: hasMoreOlder,
                    hasMoreNewer: hasMoreNewer,
                    isLoading: isLoading,
                    isLoadingOlder: isLoadingOlder,
                    isLoadingNewer: isLoadingNewer,
                    canTriggerPreload: canTriggerPreload && isReadyToDisplay,
                    preloadThreshold: preloadThreshold,
                    onInitialLayoutComplete: {
                        self.isReadyToDisplay = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
                            self.canTriggerPreload = true
                        }
                    },
                    onLoadOlder: {
                        loadOlder()
                    },
                    onLoadNewer: {
                        loadNewer()
                    },
                    onTapImage: { msg, url in
                        if isSelectingMedia {
                            toggleMediaSelection(msg.id)
                        } else {
                            openGallery(for: msg, fallbackURL: url, isVideo: false)
                        }
                    },
                    onTapVideo: { msg, url in
                        if isSelectingMedia {
                            toggleMediaSelection(msg.id)
                        } else {
                            openGallery(for: msg, fallbackURL: url, isVideo: true)
                        }
                    },
                    onSaveSingleMedia: { url, isVideo in
                        MediaSaver.save(url: url, isVideo: isVideo) { _, msgText in
                            showToast(msgText)
                        }
                    },
                    onEnterMultiSelect: { msg in
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSelectingMedia = true
                            selectedMediaIds.insert(msg.id)
                            bumpTableUpdate(.refreshVisible)
                        }
                    },
                    onTapQuote: { msg, quote in
                        jumpToQuotedMessage(quote, from: msg)
                    },
                    onAddFavorite: { msg in
                        FavoritesStore.shared.addMessages(session: session, messages: [msg])
                        showToast("已添加到收藏夹")
                    },
                    onToggleSelect: { msg in
                        toggleMediaSelection(msg.id)
                    }
                )
                .ignoresSafeArea(edges: .bottom)
                .opacity(isReadyToDisplay ? 1 : 0)
            }

            if isLoading && !isReadyToDisplay {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }

            if hasMoreOlder && isLoadingOlder && !messages.isEmpty && isReadyToDisplay {
                HStack(spacing: 6) {
                    ProgressView()
                        .scaleEffect(0.75)
                    Text("正在加载更早消息...")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .shadow(color: Color.black.opacity(0.08), radius: 6, y: 2)
                .padding(.top, 8)
                .allowsHitTesting(false)
                .transition(.opacity)
            }
        }
        .background(ThemePalette.backgroundColor(for: bgColorHex).ignoresSafeArea())
        .onAppear {
            if messages.isEmpty {
                if let target = initialJumpMessage {
                    jumpToMessage(target)
                } else if let kw = initialSearchKeyword?.trimmingCharacters(in: .whitespacesAndNewlines), !kw.isEmpty {
                    activeSearchKeyword = kw
                    searchKeyword = kw
                    startSearchNavigation(keyword: kw)
                } else {
                    loadInitialLatest()
                }
            }
            if mediaItems.isEmpty {
                db.fetchAllMedia(for: session) { items in
                    self.mediaItems = items
                }
            }
            if session.username.hasSuffix("@chatroom") && senderNameMap.isEmpty {
                db.fetchGroupSenderNames(for: session) { map in
                    self.senderNameMap = map
                    self.bumpTableUpdate(.refreshVisible)
                }
            }
        }
        .sheet(isPresented: $showSearchNavList) {
            SearchMatchesListSheet(
                keyword: activeSearchKeyword ?? "",
                matches: searchNavMatches,
                currentIndex: searchNavIndex,
                onSelect: { idx in
                    showSearchNavList = false
                    jumpToSearchNavIndex(idx)
                }
            )
        }
        .sheet(isPresented: $showSearch) {
            InChatSearchSheet(
                keyword: $searchKeyword,
                results: $searchResults,
                isSearching: $isSearching,
                onSearch: { runInChatSearch() },
                onJumpByDate: { date in
                    let startOfDay = Calendar.current.startOfDay(for: date)
                    let ts = Int64(startOfDay.timeIntervalSince1970)
                    db.fetchFirstMessage(onOrAfter: ts, for: session) { msg in
                        showSearch = false
                        if let msg {
                            jumpToMessage(msg)
                        }
                    }
                },
                onSelect: { msg in
                    showSearch = false
                    jumpToMessage(msg)
                }
            )
        }
        .onChange(of: pendingLocateItem) { item in
            guard let item else { return }
            pendingLocateItem = nil
            let target = ChatMessage(
                localId: item.localId,
                serverId: item.serverId,
                sortSeq: 0,
                realSenderId: 0,
                createTime: item.createTime,
                localType: item.isVideo ? 43 : 3,
                content: "",
                isFromMe: false,
                mediaPath: nil,
                mediaKind: nil
            )
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                jumpToMessage(target)
            }
        }
        .onChange(of: voiceManager.playingURL) { _ in
            bumpTableUpdate(.refreshVisible)
        }
        .navigationBarBackButtonHidden(isSelectingMedia)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isSelectingMedia {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isSelectingMedia = false
                            selectedMediaIds.removeAll()
                            bumpTableUpdate(.refreshVisible)
                        }
                    }
                }
            }
            ToolbarItem(placement: .principal) {
                Button {
                    showProfile = true
                } label: {
                    Text(session.title)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundColor(ThemePalette.primaryTextColor(for: textColorHex, bgHex: bgColorHex))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("查看\(session.title)的个人资料")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !isSelectingMedia {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .accessibilityLabel("搜索聊天记录")
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if isSelectingMedia {
                HStack(spacing: 10) {
                    Text("已选 \(selectedMediaIds.count) 项")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Button {
                        saveSelectedToFavorites()
                    } label: {
                        Label("收藏所选", systemImage: "star")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .disabled(selectedMediaIds.isEmpty)
                    if hasSelectedSaveableMedia {
                        Button {
                            saveSelectedChatMedia()
                        } label: {
                            if isSavingMedia {
                                ProgressView().scaleEffect(0.85)
                            } else {
                                Label("保存到图库", systemImage: "square.and.arrow.down")
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isSavingMedia)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial)
            } else if let kw = activeSearchKeyword {
                searchNavigationBar(keyword: kw)
            }
        }
        .overlay(alignment: .bottom) {
            if let toastText {
                Text(toastText)
                    .font(.footnote.weight(.medium))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .padding(.bottom, (isSelectingMedia || activeSearchKeyword != nil) ? 76 : 24)
                    .transition(.opacity)
            }
        }
        .navigationDestination(
            isPresented: Binding(
                get: { navigateToSession != nil },
                set: { if !$0 { navigateToSession = nil } }
            )
        ) {
            if let target = navigateToSession {
                ChatDetailView(session: target)
                    .environmentObject(db)
            }
        }
        .sheet(isPresented: $showProfile) {
            ContactProfileView(
                session: session,
                onOpenMedia: {
                    showProfile = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        showMediaOverview = true
                    }
                },
                onOpenSearch: {
                    showProfile = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        showSearch = true
                    }
                },
                onOpenSession: { target in
                    showProfile = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        navigateToSession = target
                    }
                }
            )
            .environmentObject(db)
        }
        .sheet(isPresented: $showMediaOverview) {
            SessionMediaGridView(
                session: session,
                onSelect: { allItems, item, gridAnchorStore in
                    self.mediaItems = allItems
                    if let idx = allItems.firstIndex(where: { $0.id == item.id }) {
                        presentNativeGallery(
                            items: allItems,
                            index: idx,
                            showOverviewButton: false,
                            customAnchorStore: gridAnchorStore,
                            sourceCornerRadius: 0
                        )
                    }
                },
                onLocateInChat: { item in
                    pendingLocateItem = item
                }
            )
            .environmentObject(db)
        }
        .onDisappear {
            voiceManager.stop()
        }
    }

    private func buildDisplayRows(from list: [ChatMessage]) -> [ChatDisplayRow] {
        var result: [ChatDisplayRow] = []
        result.reserveCapacity(list.count)
        for idx in 0..<list.count {
            let msg = list[idx]
            let showTs: Bool
            if idx == 0 {
                showTs = true
            } else {
                showTs = abs(msg.createTime - list[idx - 1].createTime) > 300
            }
            result.append(ChatDisplayRow(id: msg.id, message: msg, showTimestamp: showTs))
        }
        return result
    }

    private func bumpTableUpdate(_ kind: ChatTableUpdateKind) {
        tableUpdateKind = kind
        tableUpdateToken &+= 1
    }

    private func loadInitialLatest() {
        isLoading = true
        canTriggerPreload = false
        db.fetchMessages(for: session, limit: pageSize) { rows in
            self.messages = rows
            self.displayRows = self.buildDisplayRows(from: rows)
            self.hasMoreOlder = rows.count == self.pageSize
            self.hasMoreNewer = false
            self.isLoading = false
            if rows.isEmpty {
                self.isReadyToDisplay = true
                self.canTriggerPreload = true
            } else {
                self.bumpTableUpdate(.initialBottom)
            }
        }
    }

    private func jumpToMessage(_ target: ChatMessage) {
        isLoading = true
        canTriggerPreload = false
        db.fetchMessagesAround(target, for: session, radius: 30) { rows, moreOlder, moreNewer in
            let resolvedId = rows.first(where: { $0.id == target.id })?.id
                ?? rows.first(where: { $0.localId == target.localId && $0.createTime == target.createTime })?.id
                ?? target.id
            self.messages = rows
            self.displayRows = self.buildDisplayRows(from: rows)
            self.hasMoreOlder = moreOlder
            self.hasMoreNewer = moreNewer
            self.isLoading = false
            self.highlightedMessageId = resolvedId
            self.bumpTableUpdate(.jumpTo(id: resolvedId))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                if self.highlightedMessageId == resolvedId {
                    self.highlightedMessageId = nil
                    self.bumpTableUpdate(.refreshVisible)
                }
            }
        }
    }

    private func jumpToQuotedMessage(_ quote: ParsedQuoteMessage, from source: ChatMessage) {
        let placeholders: Set<String> = ["[图片]", "[视频]", "[语音]", "[表情]", "[链接]", "[位置]", "[转账]", "[文件]", "[小程序]", "[卡片]", "[引用消息]"]
        let trimmedText = quote.quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let usableText = (!trimmedText.isEmpty && !placeholders.contains(trimmedText)) ? trimmedText : nil
        let svr = quote.refServerId?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Fast path: jump directly if the referenced message is already loaded in memory
        var localHit: ChatMessage?
        if let svr, !svr.isEmpty, svr != "0" {
            localHit = messages.first(where: { $0.localId != source.localId && $0.serverId.trimmingCharacters(in: .whitespacesAndNewlines) == svr })
        }
        if localHit == nil, let ct = quote.refCreateTime, ct > 0 {
            let candidates = messages.filter { $0.localId != source.localId && $0.createTime == ct }
            if let needle = usableText, candidates.count > 1 {
                let snippet = String(needle.prefix(40))
                localHit = candidates.first(where: { $0.content.contains(snippet) }) ?? candidates.first
            } else {
                localHit = candidates.first
            }
        }
        if localHit == nil, let hint = quote.refTimestampHint, hint > 0, hint <= source.createTime + 60 {
            let candidates = messages.filter { m in
                guard m.localId != source.localId else { return false }
                guard m.createTime <= source.createTime else { return false }
                guard abs(m.createTime - hint) <= 60 else { return false }
                if let rType = quote.refLocalType {
                    if rType == 43 { return m.localType == 43 || m.localType == 62 }
                    return m.localType == rType
                }
                return true
            }
            localHit = candidates.min(by: { abs($0.createTime - hint) < abs($1.createTime - hint) })
        }
        if let hit = localHit {
            self.highlightedMessageId = hit.id
            self.bumpTableUpdate(.jumpTo(id: hit.id))
            DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
                if self.highlightedMessageId == hit.id {
                    self.highlightedMessageId = nil
                    self.bumpTableUpdate(.refreshVisible)
                }
            }
            return
        }

        // Database lookup fallback when target is outside the loaded window
        db.fetchQuotedTarget(
            for: session,
            serverId: svr,
            createTime: quote.refCreateTime,
            fallbackText: usableText,
            beforeCreateTime: source.createTime,
            excludeLocalId: source.localId,
            refLocalType: quote.refLocalType,
            refTimestampHint: quote.refTimestampHint,
            refContentHint: quote.refContentHint
        ) { found in
            if let found {
                self.jumpToMessage(found)
            } else {
                self.showToast("未找到被引用的原始消息")
            }
        }
    }

    private func loadOlder() {
        guard let oldest = messages.first, !isLoading, !isLoadingOlder, hasMoreOlder else {
            return
        }
        isLoadingOlder = true
        db.fetchMessages(
            for: session,
            limit: pageSize,
            beforeCreateTime: oldest.createTime,
            beforeLocalId: oldest.localId
        ) { rows in
            guard !rows.isEmpty else {
                self.hasMoreOlder = false
                self.isLoadingOlder = false
                return
            }
            let existingIds = Set(self.messages.map(\.id))
            let uniqueOlder = rows.filter { !existingIds.contains($0.id) }
            guard !uniqueOlder.isEmpty else {
                self.hasMoreOlder = false
                self.isLoadingOlder = false
                return
            }
            let oldCount = self.messages.count
            let combined = uniqueOlder + self.messages
            self.hasMoreOlder = rows.count == self.pageSize
            self.messages = combined
            self.displayRows = self.buildDisplayRows(from: combined)
            self.bumpTableUpdate(.prepended(oldCount: oldCount))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self.isLoadingOlder = false
            }
        }
    }

    private func loadNewer() {
        guard let newest = messages.last, !isLoading, !isLoadingNewer, hasMoreNewer else { return }
        isLoadingNewer = true
        db.fetchMessages(
            for: session,
            limit: pageSize,
            afterCreateTime: newest.createTime,
            afterLocalId: newest.localId
        ) { rows in
            let existingIds = Set(self.messages.map(\.id))
            let uniqueNewer = rows.filter { !existingIds.contains($0.id) }
            self.hasMoreNewer = rows.count == self.pageSize
            if !uniqueNewer.isEmpty {
                let combined = self.messages + uniqueNewer
                self.messages = combined
                self.displayRows = self.buildDisplayRows(from: combined)
                self.bumpTableUpdate(.appended)
            }
            self.isLoadingNewer = false
        }
    }

    private func startSearchNavigation(keyword: String) {
        let terms = DatabaseManager.splitSearchKeywords(keyword)
        guard !terms.isEmpty else { return }
        let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        isLoadingSearchNav = true
        searchNavMatches = []
        searchNavIndex = 0
        db.fetchMessages(for: session, limit: 2000, searchKeyword: kw) { rows in
            let filtered = rows.reversed().filter { msg in
                if msg.content.lowercased().contains("<msg") {
                    let preview = SpecialMessageParser.searchPreviewText(for: msg.content)
                    return terms.allSatisfy { preview.localizedCaseInsensitiveContains($0) }
                }
                return true
            }
            self.searchNavMatches = Array(filtered)
            self.isLoadingSearchNav = false
            if !self.searchNavMatches.isEmpty {
                self.jumpToSearchNavIndex(0)
            } else {
                self.loadInitialLatest()
                self.showToast("未找到包含「\(kw)」的消息")
            }
        }
    }

    private func jumpToSearchNavIndex(_ idx: Int) {
        guard searchNavMatches.indices.contains(idx) else { return }
        searchNavIndex = idx
        jumpToMessage(searchNavMatches[idx])
    }

    private func searchNavigationBar(keyword: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(.accentColor)
                .padding(.leading, 2)

            if isLoadingSearchNav {
                ProgressView().scaleEffect(0.8)
                Text("定位中...")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    Text(keyword)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.primary)
                        .lineLimit(1)
                    Text(searchNavMatches.isEmpty ? "0 / 0" : "\(searchNavIndex + 1) / \(searchNavMatches.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }

            Spacer(minLength: 4)

            Button {
                showSearchNavList = true
            } label: {
                Image(systemName: "list.bullet")
                    .font(.system(size: 17, weight: .medium))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .disabled(searchNavMatches.isEmpty)
            .accessibilityLabel("展开搜索结果列表")

            Button {
                if searchNavIndex + 1 < searchNavMatches.count {
                    jumpToSearchNavIndex(searchNavIndex + 1)
                }
            } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .disabled(searchNavIndex + 1 >= searchNavMatches.count)
            .accessibilityLabel("上一条匹配")

            Button {
                if searchNavIndex - 1 >= 0 {
                    jumpToSearchNavIndex(searchNavIndex - 1)
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .disabled(searchNavIndex <= 0)
            .accessibilityLabel("下一条匹配")

            Button {
                activeSearchKeyword = nil
                searchNavMatches = []
                searchNavIndex = 0
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 19))
                    .foregroundColor(.secondary)
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .accessibilityLabel("关闭搜索定位栏")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .modifier(LiquidGlassCapsuleModifier())
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    private func runInChatSearch() {
        let terms = DatabaseManager.splitSearchKeywords(searchKeyword)
        guard !terms.isEmpty else {
            searchResults = []
            return
        }
        let kw = searchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        isSearching = true
        db.fetchMessages(for: session, limit: 2000, searchKeyword: kw) { rows in
            self.searchResults = rows.reversed().filter { msg in
                if msg.content.lowercased().contains("<msg") {
                    let preview = SpecialMessageParser.searchPreviewText(for: msg.content)
                    return terms.allSatisfy { preview.localizedCaseInsensitiveContains($0) }
                }
                return true
            }
            self.isSearching = false
        }
    }

    private func toggleMediaSelection(_ id: String) {
        if selectedMediaIds.contains(id) {
            selectedMediaIds.remove(id)
        } else {
            selectedMediaIds.insert(id)
        }
        bumpTableUpdate(.refreshVisible)
    }

    private func showToast(_ msg: String) {
        withAnimation { toastText = msg }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.0) {
            withAnimation {
                if toastText == msg { toastText = nil }
            }
        }
    }

    private func saveSelectedToFavorites() {
        let targets = messages.filter { selectedMediaIds.contains($0.id) }
        guard !targets.isEmpty else { return }
        FavoritesStore.shared.addMessages(session: session, messages: targets)
        isSelectingMedia = false
        selectedMediaIds.removeAll()
        bumpTableUpdate(.refreshVisible)
        showToast("已收藏 \(targets.count) 条消息")
    }

    private var hasSelectedSaveableMedia: Bool {
        messages.contains { msg in
            selectedMediaIds.contains(msg.id)
                && (msg.kind == .image || msg.kind == .video)
                && db.resolveMediaURL(relativePath: msg.mediaPath) != nil
        }
    }

    private func saveSelectedChatMedia() {
        let targets: [(url: URL, isVideo: Bool)] = messages.compactMap { msg in
            guard selectedMediaIds.contains(msg.id),
                  (msg.kind == .image || msg.kind == .video),
                  let url = db.resolveMediaURL(relativePath: msg.mediaPath) else { return nil }
            return (url: url, isVideo: msg.kind == .video)
        }
        guard !targets.isEmpty else { return }
        isSavingMedia = true
        MediaSaver.saveBatch(items: targets) { okCount, failCount in
            isSavingMedia = false
            isSelectingMedia = false
            selectedMediaIds.removeAll()
            bumpTableUpdate(.refreshVisible)
            if failCount == 0 {
                showToast("已保存 \(okCount) 项到图库")
            } else {
                showToast("成功 \(okCount) 项，失败 \(failCount) 项")
            }
        }
    }

    private func presentNativeGallery(
        items: [MediaItem],
        index: Int,
        showOverviewButton: Bool = true,
        customAnchorStore: MediaViewAnchorStore? = nil,
        sourceCornerRadius: CGFloat = 18
    ) {
        let activeStore = customAnchorStore ?? anchorStore
        NativeMediaGalleryController.present(
            items: items,
            initialIndex: index,
            sourceFrameProvider: { [activeStore] item in
                activeStore.globalFrame(for: mediaFrameKey(localId: item.localId, serverId: item.serverId))
            },
            sourceCornerRadius: sourceCornerRadius,
            onOpenOverview: showOverviewButton ? {
                showMediaOverview = true
            } : nil
        )
    }

    private func openGallery(for message: ChatMessage, fallbackURL: URL, isVideo: Bool) {
        if let idx = mediaItems.firstIndex(where: { $0.localId == message.localId && $0.serverId == message.serverId }) {
            var resolvedItems = mediaItems
            let existing = resolvedItems[idx]
            if existing.url != fallbackURL && existing.url.path.lowercased().contains("thumb") {
                resolvedItems[idx] = MediaItem(
                    localId: existing.localId,
                    serverId: existing.serverId,
                    createTime: existing.createTime,
                    isVideo: existing.isVideo,
                    url: fallbackURL
                )
            }
            presentNativeGallery(items: resolvedItems, index: idx)
        } else {
            let single = MediaItem(
                localId: message.localId,
                serverId: message.serverId,
                createTime: message.createTime,
                isVideo: isVideo,
                url: fallbackURL
            )
            presentNativeGallery(items: [single], index: 0)
        }
    }
}

func mediaFrameKey(localId: Int64, serverId: String) -> String {
    "\(localId)|\(serverId)"
}

// MARK: - iMessage-style Contact Profile Sheet

struct ContactProfileView: View {
    let session: ChatSession
    let onOpenMedia: () -> Void
    let onOpenSearch: () -> Void
    var onOpenSession: ((ChatSession) -> Void)? = nil

    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss
    @State private var profile: ContactProfile?
    @State private var groupMembers: [GroupMember] = []
    @State private var isLoadingMembers = false
    @State private var showAllMembers = false
    @State private var selectedMember: GroupMember? = nil
    @State private var copiedToast = false

    private var isGroupChat: Bool {
        session.username.hasSuffix("@chatroom")
    }

    private static let memberColumns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)
    private static let collapsedMemberLimit = 20 // 4 rows x 5 columns

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            ZStack {
                List {
                    if isGroupChat {
                        Section {
                            VStack(spacing: 12) {
                                if isLoadingMembers && groupMembers.isEmpty {
                                    ProgressView("正在加载群成员...")
                                        .font(.caption)
                                        .padding(.vertical, 16)
                                } else if groupMembers.isEmpty {
                                    AvatarCircle(
                                        text: session.avatarText,
                                        seed: session.username,
                                        size: 72,
                                        avatarURL: db.resolveMediaURL(relativePath: session.avatarPath)
                                    )
                                    Text("暂无群成员发言记录")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                } else {
                                    let visibleMembers = showAllMembers ? groupMembers : Array(groupMembers.prefix(Self.collapsedMemberLimit))
                                    LazyVGrid(columns: Self.memberColumns, spacing: 12) {
                                        ForEach(visibleMembers) { member in
                                            Button {
                                                handleMemberTap(member)
                                            } label: {
                                                VStack(spacing: 4) {
                                                    AvatarCircle(
                                                        text: member.avatarText,
                                                        seed: member.username,
                                                        size: 46,
                                                        avatarURL: db.resolveMediaURL(relativePath: member.avatarPath)
                                                    )
                                                    Text(member.displayName)
                                                        .font(.caption2)
                                                        .foregroundColor(.primary)
                                                        .lineLimit(1)
                                                        .truncationMode(.tail)
                                                }
                                                .frame(maxWidth: .infinity)
                                            }
                                            .buttonStyle(.plain)
                                        }
                                    }
                                    .padding(.top, 4)

                                    if groupMembers.count > Self.collapsedMemberLimit {
                                        Button {
                                            withAnimation(.easeInOut(duration: 0.2)) {
                                                showAllMembers.toggle()
                                            }
                                        } label: {
                                            HStack(spacing: 4) {
                                                Text(showAllMembers ? "收起" : "展开全部 \(groupMembers.count) 位成员")
                                                    .font(.caption.weight(.medium))
                                                Image(systemName: showAllMembers ? "chevron.up" : "chevron.down")
                                                    .font(.caption2.weight(.semibold))
                                            }
                                            .foregroundColor(.accentColor)
                                            .padding(.vertical, 4)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }

                                Text(profile?.displayName ?? session.title)
                                    .font(.title3.weight(.bold))
                                    .multilineTextAlignment(.center)
                                Text(session.username)
                                    .font(.footnote.monospaced())
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)

                                HStack(spacing: 14) {
                                    ProfileQuickAction(icon: "photo.on.rectangle", title: "全部媒体") {
                                        onOpenMedia()
                                    }
                                    ProfileQuickAction(icon: "magnifyingglass", title: "搜索记录") {
                                        onOpenSearch()
                                    }
                                    ProfileQuickAction(icon: "doc.on.doc", title: "复制 ID") {
                                        copyToClipboard(session.username)
                                    }
                                }
                                .padding(.top, 4)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                        }
                        .listRowBackground(Color(.secondarySystemGroupedBackground))
                    } else {
                        Section {
                            VStack(spacing: 12) {
                                AvatarCircle(
                                    text: session.avatarText,
                                    seed: session.username,
                                    size: 84,
                                    avatarURL: db.resolveMediaURL(relativePath: session.avatarPath)
                                )
                                Text(profile?.displayName ?? session.title)
                                    .font(.title2.weight(.bold))
                                    .multilineTextAlignment(.center)
                                Text(session.username)
                                    .font(.footnote.monospaced())
                                    .foregroundColor(.secondary)
                                    .textSelection(.enabled)

                                HStack(spacing: 14) {
                                    ProfileQuickAction(icon: "photo.on.rectangle", title: "全部媒体") {
                                        onOpenMedia()
                                    }
                                    ProfileQuickAction(icon: "magnifyingglass", title: "搜索记录") {
                                        onOpenSearch()
                                    }
                                    ProfileQuickAction(icon: "doc.on.doc", title: "复制 ID") {
                                        copyToClipboard(session.username)
                                    }
                                }
                                .padding(.top, 6)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                        }
                        .listRowBackground(Color.clear)
                    }

                    Section("账号信息") {
                        ProfileInfoRow(label: "账号昵称", value: profile?.nickName ?? session.title)
                        if let title = profile?.sessionTitle, !title.isEmpty, title != (profile?.nickName ?? "") {
                            ProfileInfoRow(label: "会话备注", value: title)
                        }
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(isGroupChat ? "群聊 ID" : "账号 ID")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text(session.username)
                                    .font(.subheadline.monospaced())
                                    .foregroundColor(.primary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Button {
                                copyToClipboard(session.username)
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.subheadline)
                                    .foregroundColor(.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Section("聊天统计") {
                        if let p = profile {
                            ProfileInfoRow(label: "消息总数", value: "\(p.totalMessages) 条")
                            if isGroupChat && !groupMembers.isEmpty {
                                ProfileInfoRow(label: "发言成员数", value: "\(groupMembers.count) 位")
                            }
                            ProfileInfoRow(label: "文字 / 图片 / 视频 / 语音",
                                           value: "\(p.textCount) / \(p.imageCount) / \(p.videoCount) / \(p.voiceCount)")
                            if let first = p.firstDate {
                                ProfileInfoRow(label: "最早聊天", value: Self.dateFormatter.string(from: first))
                            }
                            if let last = p.lastDate {
                                ProfileInfoRow(label: "最近聊天", value: Self.dateFormatter.string(from: last))
                            }
                            ProfileInfoRow(label: "分片表名", value: p.tableName, monospaced: true)
                        } else {
                            HStack(spacing: 8) {
                                ProgressView().scaleEffect(0.85)
                                Text("正在统计...")
                                    .font(.subheadline)
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)

                if copiedToast {
                    VStack {
                        Spacer()
                        Text("已复制账号 ID")
                            .font(.footnote.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .padding(.bottom, 28)
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle(isGroupChat ? "群聊信息" : "个人资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(item: $selectedMember) { member in
                MemberProfileView(member: member, groupTitle: session.title)
                    .environmentObject(db)
            }
            .onAppear {
                db.fetchContactProfile(for: session) { loaded in
                    self.profile = loaded
                }
                if isGroupChat && groupMembers.isEmpty {
                    isLoadingMembers = true
                    db.fetchGroupMembers(for: session) { members in
                        self.groupMembers = members
                        self.isLoadingMembers = false
                    }
                }
            }
        }
    }

    private func handleMemberTap(_ member: GroupMember) {
        if let target = db.sessions.first(where: { $0.username == member.username && !$0.username.hasSuffix("@chatroom") }) {
            onOpenSession?(target)
        } else {
            selectedMember = member
        }
    }

    private func copyToClipboard(_ text: String) {
        UIPasteboard.general.string = text
        withAnimation { copiedToast = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) {
            withAnimation { copiedToast = false }
        }
    }
}

private struct MemberProfileView: View {
    let member: GroupMember
    let groupTitle: String

    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss
    @State private var copiedToast = false

    var body: some View {
        NavigationStack {
            ZStack {
                List {
                    Section {
                        VStack(spacing: 12) {
                            AvatarCircle(
                                text: member.avatarText,
                                seed: member.username,
                                size: 84,
                                avatarURL: db.resolveMediaURL(relativePath: member.avatarPath)
                            )
                            Text(member.displayName)
                                .font(.title2.weight(.bold))
                                .multilineTextAlignment(.center)
                            Text(member.isMe ? "本人" : "非好友")
                                .font(.caption.weight(.medium))
                                .foregroundColor(member.isMe ? .accentColor : .secondary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 3)
                                .background(Color.secondary.opacity(0.14), in: Capsule())
                            Text(member.username)
                                .font(.footnote.monospaced())
                                .foregroundColor(.secondary)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    }
                    .listRowBackground(Color.clear)

                    Section("账户信息") {
                        ProfileInfoRow(label: "昵称", value: member.displayName)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("账号 ID")
                                    .font(.caption)
                                    .foregroundColor(.secondary)
                                Text(member.username)
                                    .font(.subheadline.monospaced())
                                    .foregroundColor(.primary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                            Button {
                                UIPasteboard.general.string = member.username
                                withAnimation { copiedToast = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { withAnimation { copiedToast = false } }
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.subheadline)
                                    .foregroundColor(.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                        ProfileInfoRow(label: "在本群发言", value: "\(member.messageCount) 条")
                        ProfileInfoRow(label: "来源群聊", value: groupTitle)
                    }
                }
                .listStyle(.insetGrouped)

                if copiedToast {
                    VStack {
                        Spacer()
                        Text("已复制账号 ID")
                            .font(.footnote.weight(.medium))
                            .foregroundColor(.white)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color.black.opacity(0.75), in: Capsule())
                            .padding(.bottom, 28)
                    }
                    .transition(.opacity)
                }
            }
            .navigationTitle("个人资料")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

private struct ProfileQuickAction: View {
    let icon: String
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .medium))
                    .foregroundColor(.accentColor)
                    .frame(width: 56, height: 42)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundColor(.accentColor)
            }
        }
        .buttonStyle(.plain)
    }
}

private struct ProfileInfoRow: View {
    let label: String
    let value: String
    var monospaced: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Text(value)
                .font(monospaced ? .footnote.monospaced() : .subheadline)
                .foregroundColor(.primary)
                .textSelection(.enabled)
        }
        .padding(.vertical, 1)
    }
}

private struct SearchMatchesListSheet: View {
    let keyword: String
    let matches: [ChatMessage]
    let currentIndex: Int
    let onSelect: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            List(Array(matches.enumerated()), id: \.element.id) { idx, msg in
                Button {
                    onSelect(idx)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(msg.isFromMe ? "我" : "对方")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(msg.isFromMe ? .accentColor : .secondary)
                            if idx == currentIndex {
                                Text("当前")
                                    .font(.caption2.weight(.medium))
                                    .foregroundColor(.accentColor)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                            }
                            Spacer()
                            Text(Self.formatter.string(from: msg.date))
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        Text(SpecialMessageParser.searchPreviewText(for: msg.content))
                            .font(.subheadline)
                            .foregroundColor(.primary)
                            .lineLimit(3)
                    }
                    .padding(.vertical, 2)
                }
            }
            .listStyle(.plain)
            .navigationTitle("「\(keyword)」(\(matches.count)条)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct InChatSearchSheet: View {
    @Binding var keyword: String
    @Binding var results: [ChatMessage]
    @Binding var isSearching: Bool
    let onSearch: () -> Void
    let onJumpByDate: (Date) -> Void
    let onSelect: (ChatMessage) -> Void

    @State private var selectedDate = Date()
    @Environment(\.dismiss) private var dismiss

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                LiquidGlassSearchBar(
                    text: $keyword,
                    placeholder: "搜索聊天记录文字...",
                    searchButtonTitle: "搜索",
                    onSubmit: { onSearch() }
                )
                .padding([.horizontal, .top])

                HStack(spacing: 10) {
                    Image(systemName: "calendar")
                        .foregroundColor(.accentColor)
                    DatePicker("按日期定位", selection: $selectedDate, displayedComponents: .date)
                        .labelsHidden()
                    Spacer()
                    Button("定位到该日期") {
                        onJumpByDate(selectedDate)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal)
                .padding(.vertical, 10)
                Divider()

                if isSearching {
                    Spacer()
                    ProgressView("正在搜索...")
                    Spacer()
                } else if results.isEmpty {
                    Spacer()
                    Text(keyword.trimmingCharacters(in: .whitespaces).isEmpty ? "输入关键词查找历史消息" : "未找到匹配的消息")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Spacer()
                } else {
                    HStack {
                        Text("搜索到\(results.count)条记录")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 6)
                    List(results) { msg in
                        Button {
                            onSelect(msg)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(msg.isFromMe ? "我" : "对方")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(msg.isFromMe ? .accentColor : .secondary)
                                    Spacer()
                                    Text(Self.formatter.string(from: msg.date))
                                        .font(.caption2)
                                        .foregroundColor(.secondary)
                                }
                                Text(SpecialMessageParser.searchPreviewText(for: msg.content))
                                    .font(.subheadline)
                                    .foregroundColor(.primary)
                                    .lineLimit(3)
                            }
                            .padding(.vertical, 2)
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationTitle("搜索会话")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

struct TimestampPill: View {
    let date: Date
    var color: Color = .secondary

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy年M月d日 HH:mm"
        return f
    }()

    var body: some View {
        Text(Self.formatter.string(from: date))
            .font(.system(size: 11, weight: .medium))
            .foregroundColor(color)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

struct SystemMessageRow: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        let display = SpecialMessageParser.cleanSystemMessage(text)
        Text(display.isEmpty ? "系统消息" : display)
            .font(.system(size: 12))
            .foregroundColor(color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, alignment: .center)
    }
}

struct MessageBubbleRow: View {
    let message: ChatMessage
    let mediaURL: URL?
    var anchorStore: MediaViewAnchorStore? = nil
    var isHighlighted: Bool = false
    var senderName: String? = nil
    var isSelectingMedia: Bool = false
    var isSelectedMedia: Bool = false
    @ObservedObject var voiceManager: VoiceAudioManager
    @AppStorage("foxmemory.fontScale") private var fontScale: Double = 1.0
    @AppStorage("foxmemory.bubbleColor") private var bubbleColorHex: String = "#007AFF"
    let onTapImage: (URL) -> Void
    let onTapVideo: (URL) -> Void
    var onSaveSingleMedia: ((URL, Bool) -> Void)? = nil
    var onEnterMultiSelect: (() -> Void)? = nil
    var onTapQuote: ((ParsedQuoteMessage) -> Void)? = nil
    var onAddFavorite: (() -> Void)? = nil
    var onToggleSelect: (() -> Void)? = nil

    private var outgoingColor: Color { ThemePalette.bubbleColor(for: bubbleColorHex) }
    private var outgoingTextColor: Color { ThemePalette.bubbleTextColor(for: bubbleColorHex) }
    private var outgoingBorderColor: Color {
        ThemePalette.isLightHex(bubbleColorHex) ? Color.black.opacity(0.12) : Color.clear
    }
    private var incomingColor: Color { Color(.secondarySystemBackground) }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if isSelectingMedia {
                Button {
                    onToggleSelect?()
                } label: {
                    Image(systemName: isSelectedMedia ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 22))
                        .foregroundColor(isSelectedMedia ? .accentColor : .secondary.opacity(0.7))
                        .frame(width: 28, height: 28)
                }
                .buttonStyle(.plain)
            }

            if message.isFromMe { Spacer(minLength: isSelectingMedia ? 28 : 56) }

            VStack(alignment: message.isFromMe ? .trailing : .leading, spacing: 3) {
                if !message.isFromMe, let name = senderName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                    Text(name)
                        .font(.system(size: 11.5))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                        .padding(.leading, 4)
                }
                bubbleContent
            }
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(isHighlighted ? Color.yellow : Color.clear, lineWidth: isHighlighted ? 3 : 0)
                )
                .allowsHitTesting(!isSelectingMedia)
                .contextMenu {
                    if let onAddFavorite {
                        Button {
                            onAddFavorite()
                        } label: {
                            Label("添加到收藏夹", systemImage: "star")
                        }
                    }
                    if let onEnterMultiSelect {
                        Button {
                            onEnterMultiSelect()
                        } label: {
                            Label("多选收藏 / 保存", systemImage: "checkmark.circle")
                        }
                    }
                }

            if !message.isFromMe { Spacer(minLength: isSelectingMedia ? 28 : 56) }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if isSelectingMedia {
                onToggleSelect?()
            }
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private var bubbleContent: some View {
        switch message.kind {
        case .image:
            if let mediaURL {
                let lowerPath = mediaURL.path.lowercased()
                let lowerKind = (message.mediaKind ?? "").lowercased()
                let isEmojiSticker = lowerKind == "wxgf_emoji"
                    || lowerKind == "emoji"
                    || lowerKind == "sticker"
                    || lowerKind == "emoticon"
                    || lowerKind == "expression"
                    || lowerPath.contains(".wxgf.")
                    || lowerPath.contains("/emoji/")
                    || lowerPath.contains("/emojis/")
                    || lowerPath.contains("/sticker/")
                    || lowerPath.contains("/stickers/")
                    || lowerPath.contains("/emoticon/")
                    || lowerPath.contains("/emoticons/")
                    || lowerPath.contains("/expression/")
                    || lowerPath.contains("/expressions/")
                let isGIF = mediaURL.lastPathComponent.lowercased().hasSuffix(".gif")
                    || mediaURL.lastPathComponent.lowercased().hasSuffix(".gif.enc")
                if isEmojiSticker {
                    Group {
                        if isGIF {
                            AnimatedGIFImageView(url: mediaURL, contentMode: .scaleAspectFit)
                        } else {
                            AsyncThumbnailImage(url: mediaURL, maxPixelSize: 320)
                                .aspectRatio(contentMode: .fit)
                        }
                    }
                    .frame(width: 140, height: 140)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contextMenu {
                        Button {
                            onSaveSingleMedia?(mediaURL, false)
                        } label: {
                            Label("保存到图库", systemImage: "square.and.arrow.down")
                        }
                    }
                } else {
                    Button {
                        onTapImage(mediaURL)
                    } label: {
                        ZStack(alignment: .topTrailing) {
                            AsyncThumbnailImage(url: mediaURL, maxPixelSize: 960)
                                .frame(width: 204, height: 204)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                                        .stroke(isSelectedMedia ? Color.accentColor : Color.black.opacity(0.06), lineWidth: isSelectedMedia ? 3 : 0.5)
                                )
                            if isSelectingMedia {
                                Image(systemName: isSelectedMedia ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 24))
                                    .foregroundColor(isSelectedMedia ? .accentColor : .white)
                                    .background(Circle().fill(isSelectedMedia ? Color.white : Color.black.opacity(0.32)).padding(2))
                                    .padding(8)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .background(
                        Group {
                            if let anchorStore {
                                MediaThumbnailAnchor(
                                    key: mediaFrameKey(localId: message.localId, serverId: message.serverId),
                                    store: anchorStore
                                )
                            }
                        }
                    )
                    .contextMenu {
                        Button {
                            onSaveSingleMedia?(mediaURL, false)
                        } label: {
                            Label("保存到图库", systemImage: "square.and.arrow.down")
                        }
                        Button {
                            onEnterMultiSelect?()
                        } label: {
                            Label("多选", systemImage: "checkmark.circle")
                        }
                    }
                }
            } else {
                placeholderBubble(icon: "photo", text: "图片未找到")
            }

        case .emoji:
            let resolvedEmojiURL = mediaURL ?? RemoteEmojiFetcher.cachedURL(forMessageXML: message.content)
            if let emojiURL = resolvedEmojiURL {
                let lowerName = emojiURL.lastPathComponent.lowercased()
                let isGIF = lowerName.hasSuffix(".gif") || lowerName.hasSuffix(".gif.enc")
                Group {
                    if isGIF {
                        AnimatedGIFImageView(url: emojiURL, contentMode: .scaleAspectFit)
                    } else if mediaURL == nil, let image = UIImage(contentsOfFile: emojiURL.path) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                    } else {
                        AsyncThumbnailImage(url: emojiURL, maxPixelSize: 320)
                            .aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: 140, height: 140)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                placeholderBubble(icon: "face.smiling", text: "表情未找到")
            }

        case .video:
            if let mediaURL {
                Button {
                    onTapVideo(mediaURL)
                } label: {
                    ZStack(alignment: .topTrailing) {
                        VideoThumbnailView(url: mediaURL)
                            .frame(width: 220, height: 150)
                            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .stroke(isSelectedMedia ? Color.accentColor : Color.clear, lineWidth: isSelectedMedia ? 3 : 0)
                            )
                        if isSelectingMedia {
                            Image(systemName: isSelectedMedia ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 24))
                                .foregroundColor(isSelectedMedia ? .accentColor : .white)
                                .background(Circle().fill(isSelectedMedia ? Color.white : Color.black.opacity(0.32)).padding(2))
                                .padding(8)
                        }
                    }
                }
                .buttonStyle(.plain)
                .background(
                    Group {
                        if let anchorStore {
                            MediaThumbnailAnchor(
                                key: mediaFrameKey(localId: message.localId, serverId: message.serverId),
                                store: anchorStore
                            )
                        }
                    }
                )
                .contextMenu {
                    Button {
                        onSaveSingleMedia?(mediaURL, true)
                    } label: {
                        Label("保存到图库", systemImage: "square.and.arrow.down")
                    }
                    Button {
                        onEnterMultiSelect?()
                    } label: {
                        Label("多选", systemImage: "checkmark.circle")
                    }
                }
            } else {
                placeholderBubble(icon: "video.slash", text: "视频未找到")
            }

        case .voice:
            VoiceBubbleWithTranscript(
                mediaURL: mediaURL,
                rawContent: message.content,
                isFromMe: message.isFromMe,
                fontScale: fontScale,
                outgoingColor: outgoingColor,
                incomingColor: incomingColor,
                outgoingTextColor: outgoingTextColor,
                outgoingBorderColor: outgoingBorderColor,
                voiceManager: voiceManager
            )

        default:
            if let mediaURL, Self.isEmojiMedia(url: mediaURL, kind: message.mediaKind) {
                let isGIF = mediaURL.lastPathComponent.lowercased().hasSuffix(".gif")
                    || mediaURL.lastPathComponent.lowercased().hasSuffix(".gif.enc")
                Group {
                    if isGIF {
                        AnimatedGIFImageView(url: mediaURL, contentMode: .scaleAspectFit)
                    } else {
                        AsyncThumbnailImage(url: mediaURL, maxPixelSize: 320)
                            .aspectRatio(contentMode: .fit)
                    }
                }
                .frame(width: 140, height: 140)
                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contextMenu {
                    Button {
                        onSaveSingleMedia?(mediaURL, false)
                    } label: {
                        Label("保存到图库", systemImage: "square.and.arrow.down")
                    }
                }
            } else if let fileInfo = FileAttachmentInfo.parse(message: message, mediaURL: mediaURL) {
                fileCardBubble(fileInfo)
            } else {
            switch SpecialMessageParser.parse(message.content, localType: message.localType) {
            case .location(let loc):
                locationCardBubble(loc)
            case .quote(let quote):
                quoteBubble(quote)
            case .transfer(let transfer):
                transferCardBubble(transfer)
            case .redPacket(let packet):
                redPacketCardBubble(packet)
            case .linkCard(let link):
                linkCardBubble(link)
            case .voip(let call):
                voipCallBubble(call)
            case .cleanText(let cleaned):
                let fgUIColor = UIColor(message.isFromMe ? outgoingTextColor : .primary)
                SelectableBubbleText(
                    text: cleaned.isEmpty ? "[不支持的消息类型]" : WeChatEmojiMapper.replace(in: cleaned),
                    font: .systemFont(ofSize: CGFloat(16 * fontScale)),
                    textColor: fgUIColor
                )
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    message.isFromMe ? outgoingColor : incomingColor,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(message.isFromMe ? outgoingBorderColor : Color.clear, lineWidth: 0.8)
                )
            case .plain:
                let displayText = message.content.isEmpty ? "[不支持的消息类型]" : WeChatEmojiMapper.replace(in: message.content)
                let fgUIColor = UIColor(message.isFromMe ? outgoingTextColor : .primary)
                SelectableBubbleText(
                    text: displayText,
                    font: .systemFont(ofSize: CGFloat(16 * fontScale)),
                    textColor: fgUIColor
                )
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    message.isFromMe ? outgoingColor : incomingColor,
                    in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(message.isFromMe ? outgoingBorderColor : Color.clear, lineWidth: 0.8)
                )
            }
            }
        }
    }

    private static func isEmojiMedia(url: URL, kind: String?) -> Bool {
        let lowerPath = url.path.lowercased()
        let lowerKind = (kind ?? "").lowercased()
        return lowerKind == "wxgf_emoji"
            || lowerKind == "emoji"
            || lowerKind == "sticker"
            || lowerKind == "emoticon"
            || lowerKind == "expression"
            || lowerPath.contains(".wxgf.")
            || lowerPath.contains("/emoji/")
            || lowerPath.contains("/emojis/")
            || lowerPath.contains("/sticker/")
            || lowerPath.contains("/stickers/")
            || lowerPath.contains("/emoticon/")
            || lowerPath.contains("/emoticons/")
            || lowerPath.contains("/expression/")
            || lowerPath.contains("/expressions/")
    }

    private func transferCardBubble(_ transfer: ParsedTransferMessage) -> some View {
        let iconName: String
        let badgeColor: Color
        switch transfer.direction {
        case .received:
            iconName = "arrow.down.left"
            badgeColor = Color(red: 0.98, green: 0.62, blue: 0.14)
        case .sent:
            iconName = "arrow.up.right"
            badgeColor = Color(red: 0.98, green: 0.62, blue: 0.14)
        case .returned:
            iconName = "arrow.uturn.backward"
            badgeColor = Color.secondary
        case .unknown:
            iconName = "arrow.left.arrow.right"
            badgeColor = Color(red: 0.98, green: 0.62, blue: 0.14)
        }
        let fg = message.isFromMe ? outgoingTextColor : .primary
        let subFg = message.isFromMe ? outgoingTextColor.opacity(0.84) : .secondary
        return HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 36, height: 36)
                Image(systemName: iconName)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(transfer.title)
                    .font(.system(size: 14.5 * fontScale, weight: .semibold))
                    .foregroundColor(fg)
                    .lineLimit(1)
                Text(transfer.subtitle)
                    .font(.system(size: 13.5 * fontScale))
                    .foregroundColor(subFg)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            message.isFromMe ? outgoingColor : incomingColor,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(message.isFromMe ? outgoingBorderColor : Color.orange.opacity(0.28), lineWidth: 0.9)
        )
    }

    private func redPacketCardBubble(_ packet: ParsedRedPacketMessage) -> some View {
        let badgeColor = Color(red: 0.88, green: 0.35, blue: 0.28)
        let fg = message.isFromMe ? outgoingTextColor : .primary
        let subFg = message.isFromMe ? outgoingTextColor.opacity(0.84) : .secondary
        return HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(badgeColor)
                    .frame(width: 36, height: 36)
                Text("🧧")
                    .font(.system(size: 17))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(packet.title)
                    .font(.system(size: 14.5 * fontScale, weight: .semibold))
                    .foregroundColor(fg)
                    .lineLimit(1)
                if !packet.subtitle.isEmpty {
                    Text(packet.subtitle)
                        .font(.system(size: 13.5 * fontScale))
                        .foregroundColor(subFg)
                        .lineLimit(2)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            message.isFromMe ? outgoingColor : incomingColor,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(message.isFromMe ? outgoingBorderColor : badgeColor.opacity(0.32), lineWidth: 0.9)
        )
    }

    @ViewBuilder
    private func fileCardBubble(_ info: FileAttachmentInfo) -> some View {
        let subColor = message.isFromMe ? outgoingTextColor.opacity(0.78) : Color.secondary
        let primaryText = message.isFromMe ? outgoingTextColor : Color.primary
        let metaParts = [info.extLabel, info.sizeText].filter { !$0.isEmpty }
        let metaText = metaParts.isEmpty ? "文件" : metaParts.joined(separator: " · ")

        Button {
            if let url = info.fileURL {
                FileAttachmentPreviewHelper.presentPreview(url: url, preferredExtension: info.fileExtension)
            }
        } label: {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(info.badgeColor.opacity(0.16))
                        .frame(width: 44, height: 48)
                    Image(systemName: info.iconName)
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(info.badgeColor)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(info.fileName)
                        .font(.system(size: CGFloat(14.5 * fontScale), weight: .semibold))
                        .foregroundStyle(primaryText)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    HStack(spacing: 6) {
                        Text(info.fileURL != nil ? metaText : "\(metaText) · 资源未导出")
                            .font(.system(size: CGFloat(11.5 * fontScale)))
                            .foregroundStyle(subColor)
                            .lineLimit(1)
                        if info.fileURL != nil {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(subColor)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: 256, alignment: .leading)
            .background(
                message.isFromMe ? outgoingColor : incomingColor,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(message.isFromMe ? outgoingBorderColor : Color.primary.opacity(0.08), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .disabled(info.fileURL == nil)
        .contextMenu {
            if let url = info.fileURL {
                Button {
                    FileAttachmentPreviewHelper.presentPreview(url: url, preferredExtension: info.fileExtension)
                } label: {
                    Label("预览文件", systemImage: "eye")
                }
                Button {
                    FileAttachmentPreviewHelper.presentShare(url: url, preferredExtension: info.fileExtension)
                } label: {
                    Label("用其他应用打开 / 分享", systemImage: "square.and.arrow.up")
                }
            }
            Button {
                UIPasteboard.general.string = info.fileName
            } label: {
                Label("复制文件名", systemImage: "doc.on.doc")
            }
        }
    }

    private func linkCardBubble(_ link: ParsedLinkMessage) -> some View {
        let fg = message.isFromMe ? outgoingTextColor : .primary
        let subFg = message.isFromMe ? outgoingTextColor.opacity(0.82) : .secondary
        return Button {
            UIApplication.shared.open(link.url)
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "safari")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(message.isFromMe ? outgoingTextColor : .accentColor)
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(message.isFromMe ? Color.white.opacity(0.18) : Color.accentColor.opacity(0.12))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(link.title)
                        .font(.system(size: 15 * fontScale, weight: .semibold))
                        .foregroundColor(fg)
                        .multilineTextAlignment(.leading)

                    if !link.details.isEmpty {
                        Text(link.details)
                            .font(.system(size: 12.5 * fontScale))
                            .foregroundColor(subFg)
                            .multilineTextAlignment(.leading)
                    }

                    HStack(spacing: 6) {
                        Text(link.hostLabel)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(subFg)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        HStack(spacing: 2) {
                            Text("Safari 打开")
                            Image(systemName: "arrow.up.right")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(message.isFromMe ? outgoingTextColor.opacity(0.95) : .accentColor)
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: 272, alignment: .leading)
            .background(
                message.isFromMe ? outgoingColor : incomingColor,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(message.isFromMe ? outgoingBorderColor : Color.primary.opacity(0.08), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private func locationCardBubble(_ loc: ParsedLocationMessage) -> some View {
        let fg = message.isFromMe ? outgoingTextColor : .primary
        let subFg = message.isFromMe ? outgoingTextColor.opacity(0.82) : .secondary
        return Button {
            guard let url = loc.appleMapsURL else { return }
            UIApplication.shared.open(url, options: [:]) { success in
                if !success, let webURL = loc.appleMapsWebURL {
                    UIApplication.shared.open(webURL)
                }
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "mappin.and.ellipse")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(message.isFromMe ? outgoingTextColor : .red)
                    .frame(width: 34, height: 34)
                    .background(
                        Circle().fill(message.isFromMe ? Color.white.opacity(0.18) : Color.red.opacity(0.12))
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text(loc.displayTitle)
                        .font(.system(size: 15 * fontScale, weight: .semibold))
                        .foregroundColor(fg)
                        .multilineTextAlignment(.leading)

                    if let address = loc.address, !address.isEmpty, address != loc.displayTitle {
                        Text(address)
                            .font(.system(size: 12.5 * fontScale))
                            .foregroundColor(subFg)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }

                    HStack(spacing: 6) {
                        Text("\(loc.latitudeText), \(loc.longitudeText)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(subFg)
                        if loc.appleMapsURL != nil {
                            Spacer(minLength: 4)
                            HStack(spacing: 2) {
                                Text("苹果地图")
                                Image(systemName: "arrow.up.right")
                            }
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(message.isFromMe ? outgoingTextColor.opacity(0.95) : .accentColor)
                        }
                    }
                    .padding(.top, 2)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: 268, alignment: .leading)
            .background(
                message.isFromMe ? outgoingColor : incomingColor,
                in: RoundedRectangle(cornerRadius: 18, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .stroke(message.isFromMe ? outgoingBorderColor : Color.primary.opacity(0.08), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .disabled(loc.appleMapsURL == nil)
    }

    private func quoteBubble(_ quote: ParsedQuoteMessage) -> some View {
        let fg = message.isFromMe ? outgoingTextColor : .primary
        let subFg = message.isFromMe ? outgoingTextColor.opacity(0.78) : .secondary
        let barColor = message.isFromMe ? outgoingTextColor.opacity(0.55) : Color.secondary.opacity(0.55)
        let quoteBg = message.isFromMe ? Color.white.opacity(0.14) : Color.primary.opacity(0.06)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                onTapQuote?(quote)
            } label: {
                HStack(alignment: .center, spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5)
                        .fill(barColor)
                        .frame(width: 2.5)
                    Text(quote.quotedText)
                        .font(.system(size: 12.5 * fontScale))
                        .foregroundColor(subFg)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(quoteBg, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(onTapQuote == nil)

            if !quote.replyText.isEmpty {
                SelectableBubbleText(
                    text: quote.replyText,
                    font: .systemFont(ofSize: CGFloat(16 * fontScale)),
                    textColor: UIColor(fg)
                )
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            message.isFromMe ? outgoingColor : incomingColor,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(message.isFromMe ? outgoingBorderColor : Color.clear, lineWidth: 0.8)
        )
    }

    private func voipCallBubble(_ call: ParsedVoIPMessage) -> some View {
        let fg = message.isFromMe ? outgoingTextColor : .primary
        return HStack(spacing: 8) {
            Image(systemName: call.isVideo ? "video.fill" : "phone.fill")
                .font(.system(size: 15, weight: .medium))
            Text(call.displayText)
                .font(.system(size: 15 * fontScale))
        }
        .foregroundColor(fg)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            message.isFromMe ? outgoingColor : incomingColor,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(message.isFromMe ? outgoingBorderColor : Color.clear, lineWidth: 0.8)
        )
    }

    private func placeholderBubble(icon: String, text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            Text(text)
        }
        .font(.system(size: 14))
        .foregroundColor(message.isFromMe ? outgoingTextColor.opacity(0.9) : .secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            message.isFromMe ? outgoingColor.opacity(0.75) : incomingColor,
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }
}

struct ParsedLocationMessage {
    let latitude: Double
    let longitude: Double
    let poiName: String?
    let address: String?

    var displayTitle: String {
        if let p = poiName?.trimmingCharacters(in: .whitespacesAndNewlines), !p.isEmpty {
            return p
        }
        if let a = address?.trimmingCharacters(in: .whitespacesAndNewlines), !a.isEmpty {
            return a
        }
        return "位置共享"
    }

    var latitudeText: String { String(format: "%.6f", latitude) }
    var longitudeText: String { String(format: "%.6f", longitude) }

    var appleMapsURL: URL? {
        var comps = URLComponents()
        comps.scheme = "maps"
        comps.queryItems = [
            URLQueryItem(name: "ll", value: "\(latitudeText),\(longitudeText)"),
            URLQueryItem(name: "q", value: displayTitle)
        ]
        return comps.url
    }

    var appleMapsWebURL: URL? {
        var comps = URLComponents(string: "https://maps.apple.com/")
        comps?.queryItems = [
            URLQueryItem(name: "ll", value: "\(latitudeText),\(longitudeText)"),
            URLQueryItem(name: "q", value: displayTitle)
        ]
        return comps?.url
    }
}

struct ParsedVoIPMessage {
    let displayText: String
    let isVideo: Bool
}

struct ParsedQuoteMessage {
    let quotedText: String
    let replyText: String
    var refServerId: String? = nil
    var refCreateTime: Int64? = nil
    var refLocalType: Int? = nil
    var refTimestampHint: Int64? = nil
    var refContentHint: String? = nil
}

enum TransferDirection {
    case received
    case sent
    case returned
    case unknown
}

struct ParsedTransferMessage {
    let direction: TransferDirection
    let amount: String?
    let title: String
    let subtitle: String
}

struct ParsedRedPacketMessage {
    let title: String
    let subtitle: String
}

struct ParsedLinkMessage {
    let title: String
    let details: String
    let url: URL
    let hostLabel: String
}

enum ParsedSpecialMessage {
    case location(ParsedLocationMessage)
    case quote(ParsedQuoteMessage)
    case transfer(ParsedTransferMessage)
    case redPacket(ParsedRedPacketMessage)
    case linkCard(ParsedLinkMessage)
    case voip(ParsedVoIPMessage)
    case cleanText(String)
    case plain
}

enum SpecialMessageParser {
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

    static func searchPreviewText(for raw: String) -> String {
        switch parse(raw) {
        case .quote(let quote):
            let reply = quote.replyText.trimmingCharacters(in: .whitespacesAndNewlines)
            let quoted = quote.quotedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !reply.isEmpty && !quoted.isEmpty {
                return "\(reply)（引用：\(quoted)）"
            }
            return reply.isEmpty ? quoted : reply
        case .transfer(let transfer):
            return "\(transfer.title) · \(transfer.subtitle)"
        case .redPacket(let packet):
            return packet.subtitle.isEmpty ? packet.title : "\(packet.title) · \(packet.subtitle)"
        case .linkCard(let link):
            return link.details.isEmpty ? link.title : "\(link.title) · \(link.details)"
        case .location(let loc):
            return loc.poiName ?? loc.address ?? "[位置]"
        case .voip(let call):
            return call.displayText
        case .cleanText(let cleaned):
            return WeChatEmojiMapper.replace(in: cleaned)
        case .plain:
            let stripped = stripGroupSenderPrefix(raw)
            if stripped.localizedCaseInsensitiveContains("<img") || stripped.localizedCaseInsensitiveContains("_wc_custom_link_") {
                return WeChatEmojiMapper.replace(in: cleanSystemMessage(stripped))
            }
            return WeChatEmojiMapper.replace(in: stripped)
        }
    }

    static func parse(_ raw: String, localType: Int = 0) -> ParsedSpecialMessage {
        let stripped = stripGroupSenderPrefix(raw)
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .plain }

        if trimmed.contains("<") {
            if trimmed.contains("<location ") || trimmed.contains("<location>") {
                let hasReplyAfterMsg: Bool = {
                    guard let msgEnd = trimmed.range(of: "</msg>", options: [.caseInsensitive, .backwards]) else {
                        return false
                    }
                    return !trimmed[msgEnd.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }()
                if !hasReplyAfterMsg, let loc = parseLocation(trimmed) {
                    return .location(loc)
                }
            }
            if trimmed.lowercased().contains("<voipmsg") || trimmed.contains("<VoIPBubbleMsg>") {
                if let call = parseVoIP(trimmed) {
                    return .voip(call)
                }
            }
            if let quote = parseQuoteXML(trimmed) {
                return .quote(quote)
            }
        }

        if let transfer = parseWeChatTransfer(trimmed) {
            return .transfer(transfer)
        }
        if let redPacket = parseWeChatRedPacket(trimmed, localType: localType) {
            return .redPacket(redPacket)
        }

        if let cleaned = stripWeChatTransferOrRedPacketURL(trimmed) {
            return .cleanText(cleaned)
        }

        if let linkCard = parseTextWithLink(trimmed) {
            return .linkCard(linkCard)
        }

        return .plain
    }

    private static func parseWeChatTransfer(_ text: String) -> ParsedTransferMessage? {
        let lower = text.lowercased()
        let hasXMLPay = lower.contains("<wcpayinfo") || lower.contains("<paysubtype>") || lower.contains("<pay_subtype>")
        let isTransferText =
            text.contains("微信转账") ||
            text.contains("收到转账") ||
            text.contains("发出转账") ||
            (text.contains("转账") && (text.contains("如需收钱") || text.contains("升级至最新版本")))

        guard hasXMLPay || isTransferText else { return nil }
        if !hasXMLPay && !text.contains("转账") { return nil }

        var direction: TransferDirection = .unknown
        if let rawSubtype = firstCapture(pattern: "<pay_?subtype>(.*?)</pay_?subtype>", in: text) {
            let cleaned = rawSubtype
                .replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            switch cleaned {
            case "1":
                direction = .sent
            case "3":
                direction = .received
            case "4":
                direction = .returned
            default:
                break
            }
        }

        var amount: String?
        if let feeDesc = firstCapture(pattern: "<feedesc>(.*?)</feedesc>", in: text) {
            let cleaned = feeDesc
                .replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if let num = firstCapture(pattern: "(\\d+(?:\\.\\d{1,2})?)", in: cleaned) {
                amount = num
            }
        }
        if amount == nil {
            amount = firstCapture(pattern: "[￥¥]?\\s*(\\d+(?:\\.\\d{1,2})?)\\s*元", in: text)
                ?? firstCapture(pattern: "[￥¥]\\s*(\\d+(?:\\.\\d{1,2})?)", in: text)
        }

        let actionText: String
        switch direction {
        case .received:
            actionText = "收到转账"
        case .sent:
            actionText = "发出转账"
        case .returned:
            actionText = "转账已退回"
        case .unknown:
            actionText = "收到或发出转账"
        }
        let subtitle: String
        if let amount, !amount.isEmpty {
            subtitle = "\(actionText)￥\(amount)元。"
        } else {
            subtitle = "\(actionText)。"
        }
        return ParsedTransferMessage(
            direction: direction,
            amount: amount,
            title: "转账",
            subtitle: subtitle
        )
    }

    private static func parseWeChatRedPacket(_ text: String, localType: Int) -> ParsedRedPacketMessage? {
        let isRedPacket = localType == 8594229559345 ||
            text.contains("微信红包") ||
            text.contains("收到红包") ||
            text.contains("发出红包")
        guard isRedPacket else { return nil }
        let cleaned = text.replacingOccurrences(
            of: "https?://\\S+",
            with: "",
            options: .regularExpression
        )
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .filter { $0 != "微信红包" && $0 != "[微信红包]" && $0 != "[红包]" }
        let rawSub = lines.joined(separator: " ")
        let subtitle = WeChatEmojiMapper.replace(in: rawSub.isEmpty ? "恭喜发财，大吉大利" : rawSub)
        return ParsedRedPacketMessage(title: "红包", subtitle: subtitle)
    }

    private static func stripWeChatTransferOrRedPacketURL(_ text: String) -> String? {
        let lower = text.lowercased()
        let isTransferOrRedPacket =
            text.contains("微信转账") ||
            text.contains("收到转账") ||
            text.contains("微信红包") ||
            text.contains("收到红包") ||
            text.contains("发出红包") ||
            (text.contains("转账") && (text.contains("如需收钱") || text.contains("升级至最新版本"))) ||
            lower.contains("support.weixin.qq.com/cgi-bin/mmsupport-bin/readtemplate")

        guard isTransferOrRedPacket, lower.contains("http://") || lower.contains("https://") else {
            return nil
        }

        let cleaned = text.replacingOccurrences(
            of: "https?://\\S+",
            with: "",
            options: .regularExpression
        )
        let lines = cleaned
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let result = lines.joined(separator: "\n")
        return result.isEmpty ? nil : result
    }

    private static func parseTextWithLink(_ text: String) -> ParsedLinkMessage? {
        guard text.contains("http://") || text.contains("https://") else { return nil }
        guard let regex = try? NSRegularExpression(pattern: "https?://[^\\s]+") else { return nil }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard let lastMatch = matches.last else { return nil }
        let urlString = ns.substring(with: lastMatch.range)
        guard let url = URL(string: urlString),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }

        let withoutURL = ns.replacingCharacters(in: lastMatch.range, with: "")
        let lines = withoutURL
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else { return nil }

        let title = WeChatEmojiMapper.replace(in: lines[0])
        let host = (url.host ?? urlString).lowercased()
        let rawDetails = lines.count > 1 ? lines.dropFirst().joined(separator: "\n") : ""
        let isCompactShopCard = (host.contains("dianping.com") || host.contains("meituan.com"))
            && rawDetails.count <= 80
            && !rawDetails.contains("#")
        let details = isCompactShopCard ? WeChatEmojiMapper.replace(in: rawDetails) : ""
        return ParsedLinkMessage(title: title, details: details, url: url, hostLabel: url.host ?? urlString)
    }

    private static func parseQuoteXML(_ text: String) -> ParsedQuoteMessage? {
        guard let msgStart = text.range(of: "<msg", options: .caseInsensitive),
              let msgEnd = text.range(of: "</msg>", options: [.caseInsensitive, .backwards]),
              msgEnd.upperBound > msgStart.lowerBound else {
            return nil
        }
        let xmlBlock = String(text[msgStart.lowerBound..<msgEnd.upperBound])
        let lowerXML = xmlBlock.lowercased()
        let rawAfter = String(text[msgEnd.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        var replyText = WeChatEmojiMapper.replace(in: rawAfter)
        let outerWithoutRefer: String = {
            if let re = try? NSRegularExpression(pattern: "<refermsg\\b[^>]*>.*?</refermsg>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
                return re.stringByReplacingMatches(in: xmlBlock, range: NSRange(xmlBlock.startIndex..., in: xmlBlock), withTemplate: "")
            }
            return xmlBlock
        }()
        let outerTitle: String? = {
            guard let t = firstCapture(pattern: "<title\\b[^>]*>(.*?)</title>", in: outerWithoutRefer) else { return nil }
            let cleaned = decodeXMLEntities(t)
                .replacingOccurrences(of: "<![CDATA[", with: "")
                .replacingOccurrences(of: "]]>", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return cleaned.isEmpty ? nil : cleaned
        }()

        var quoted = ""
        var refServerId: String?
        var refCreateTime: Int64?
        var refType: String?
        var refLocalType: Int?
        var refTimestampHint: Int64?
        var refContentHint: String?
        if let referBlock = firstCapture(pattern: "<refermsg\\b[^>]*>(.*?)</refermsg>", in: xmlBlock) {
            if let rawType = firstCapture(pattern: "<type\\b[^>]*>(.*?)</type>", in: referBlock) {
                let cleaned = rawType
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    refType = cleaned
                    switch cleaned {
                    case "3": refLocalType = 3
                    case "43", "62": refLocalType = 43
                    case "34": refLocalType = 34
                    case "47": refLocalType = 47
                    case "48": refLocalType = 48
                    case "49": refLocalType = 49
                    default: break
                    }
                }
            }
            if let rawSvr = firstCapture(pattern: "<svrid\\b[^>]*>(.*?)</svrid>", in: referBlock) {
                let cleaned = rawSvr
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty && cleaned != "0" {
                    refServerId = cleaned
                }
            }
            if let rawCt = firstCapture(pattern: "<createtime\\b[^>]*>(.*?)</createtime>", in: referBlock) {
                let cleaned = rawCt
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if let ct = Int64(cleaned), ct > 0 {
                    refCreateTime = ct
                }
            }
            if let refContent = firstCapture(pattern: "<content\\b[^>]*>(.*?)</content>", in: referBlock) {
                let decoded = decodeXMLEntities(refContent).trimmingCharacters(in: .whitespacesAndNewlines)
                let decodedLower = decoded.lowercased()
                if !decoded.isEmpty && !decoded.hasPrefix("<msg") && !decoded.hasPrefix("<?xml") {
                    quoted = decoded
                } else if decodedLower.contains("<img") {
                    quoted = "[图片]"
                    if refLocalType == nil { refLocalType = 3 }
                } else if decodedLower.contains("<videomsg") {
                    quoted = "[视频]"
                    if refLocalType == nil { refLocalType = 43 }
                } else if decodedLower.contains("<voicemsg") {
                    quoted = "[语音]"
                    if refLocalType == nil { refLocalType = 34 }
                } else if decodedLower.contains("<emoji") {
                    quoted = "[表情]"
                    if refLocalType == nil { refLocalType = 47 }
                    if refContentHint == nil, let emojiTag = firstMatch(pattern: "<emoji\\b[^>]*>", in: decoded) {
                        refContentHint = xmlAttribute("md5", in: emojiTag)
                    }
                } else if decodedLower.contains("<location") {
                    quoted = "[位置]"
                    if refLocalType == nil { refLocalType = 48 }
                    if refContentHint == nil, let loc = parseLocation(decoded) {
                        refContentHint = loc.poiName ?? loc.address
                    }
                } else if decodedLower.contains("<appmsg"),
                          let innerTitle = firstCapture(pattern: "<title\\b[^>]*>(.*?)</title>", in: decoded) {
                    let t = decodeXMLEntities(innerTitle)
                        .replacingOccurrences(of: "<![CDATA[", with: "")
                        .replacingOccurrences(of: "]]>", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    quoted = t.isEmpty ? "[链接]" : t
                    if refLocalType == nil { refLocalType = 49 }
                }
            }
            if quoted.isEmpty, let rType = refType {
                switch rType {
                case "3": quoted = "[图片]"
                case "43", "62": quoted = "[视频]"
                case "34": quoted = "[语音]"
                case "47": quoted = "[表情]"
                case "48": quoted = "[位置]"
                case "49": quoted = "[链接]"
                default: break
                }
            }
        }
        if replyText.isEmpty, let outerTitle {
            replyText = WeChatEmojiMapper.replace(in: outerTitle)
        } else if quoted.isEmpty, let outerTitle {
            quoted = outerTitle
        }
        if refServerId == nil && refCreateTime == nil {
            if lowerXML.contains("<img ") || lowerXML.contains("<img>") {
                if refLocalType == nil { refLocalType = 3 }
                if refTimestampHint == nil { refTimestampHint = extractCDNTimestamp(from: xmlBlock) }
            } else if lowerXML.contains("<videomsg") {
                if refLocalType == nil { refLocalType = 43 }
                if refTimestampHint == nil { refTimestampHint = extractCDNTimestamp(from: xmlBlock) }
            } else if lowerXML.contains("<emoji") {
                if refLocalType == nil { refLocalType = 47 }
                if refContentHint == nil, let emojiTag = firstMatch(pattern: "<emoji\\b[^>]*>", in: xmlBlock) {
                    refContentHint = xmlAttribute("md5", in: emojiTag)
                }
            } else if lowerXML.contains("<location") {
                if refLocalType == nil { refLocalType = 48 }
                if refContentHint == nil, let loc = parseLocation(xmlBlock) {
                    refContentHint = loc.poiName ?? loc.address
                }
            }
        }
        if quoted.isEmpty {
            if lowerXML.contains("<img ") || lowerXML.contains("<img>") {
                quoted = "[图片]"
            } else if lowerXML.contains("<videomsg") {
                quoted = "[视频]"
            } else if lowerXML.contains("<voicemsg") {
                quoted = "[语音]"
            } else if lowerXML.contains("<emoji") {
                quoted = "[表情]"
            } else if lowerXML.contains("<location") {
                quoted = "[位置]"
            } else {
                quoted = "[引用消息]"
            }
        }
        return ParsedQuoteMessage(
            quotedText: WeChatEmojiMapper.replace(in: quoted),
            replyText: replyText,
            refServerId: refServerId,
            refCreateTime: refCreateTime,
            refLocalType: refLocalType,
            refTimestampHint: refTimestampHint,
            refContentHint: refContentHint
        )
    }

    private static func extractCDNTimestamp(from xml: String) -> Int64? {
        let attrNames = ["cdnthumburl", "cdnmidimgurl", "cdnbigimgurl", "cdnvideourl"]
        let minTs: Int64 = 1_350_000_000
        let maxTs: Int64 = 2_100_000_000
        for attr in attrNames {
            if let val = firstCapture(pattern: "\\b\(attr)\\s*=\\s*\"([^\"]*)\"", in: xml),
               let hex = firstCapture(pattern: "0204([0-9a-fA-F]{8})04", in: val),
               let ts = Int64(hex, radix: 16),
               ts >= minTs && ts <= maxTs {
                return ts
            }
        }
        return nil
    }

    private static func parseLocation(_ xml: String) -> ParsedLocationMessage? {
        guard let locTag = firstMatch(pattern: "<location\\b[^>]*>", in: xml),
              let xStr = xmlAttribute("x", in: locTag),
              let yStr = xmlAttribute("y", in: locTag),
              let lat = Double(xStr),
              let lng = Double(yStr) else {
            return nil
        }
        let poiName = xmlAttribute("poiname", in: locTag).map(decodeXMLEntities)
        let label = xmlAttribute("label", in: locTag).map(decodeXMLEntities)
        return ParsedLocationMessage(latitude: lat, longitude: lng, poiName: poiName, address: label)
    }

    private static func parseVoIP(_ xml: String) -> ParsedVoIPMessage? {
        let rawMsg = firstCapture(pattern: "<msg>\\s*<!\\[CDATA\\[(.*?)\\]\\]>\\s*</msg>", in: xml)
            ?? firstCapture(pattern: "<msg>(.*?)</msg>", in: xml)
        let status = rawMsg.map { decodeXMLEntities($0).trimmingCharacters(in: .whitespacesAndNewlines) } ?? ""
        let durationSec = firstCapture(pattern: "<duration>\\s*(\\d+)\\s*</duration>", in: xml).flatMap(Int.init) ?? 0
        let roomType = firstCapture(pattern: "<room_type>\\s*(\\d+)\\s*</room_type>", in: xml).flatMap(Int.init) ?? 1
        // WeChat XML: room_type 0 is typically video, 1 is voice (unless msg explicitly says 视频)
        let isVideo = status.contains("视频") || (roomType == 0 && !status.contains("语音"))

        let finalText: String
        if !status.isEmpty {
            if durationSec > 0 && !status.contains("时长") && !status.contains(":") {
                finalText = "\(status) · \(formatDuration(durationSec))"
            } else {
                finalText = status
            }
        } else if durationSec > 0 {
            finalText = "通话时长 \(formatDuration(durationSec))"
        } else {
            finalText = isVideo ? "视频通话" : "语音通话"
        }
        return ParsedVoIPMessage(displayText: finalText, isVideo: isVideo)
    }

    private static func formatDuration(_ totalSeconds: Int) -> String {
        let h = totalSeconds / 3600
        let m = (totalSeconds % 3600) / 60
        let s = totalSeconds % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%02d:%02d", m, s)
    }

    private static func xmlAttribute(_ name: String, in tag: String) -> String? {
        firstCapture(pattern: "\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*\"([^\"]*)\"", in: tag)
            ?? firstCapture(pattern: "\\b\(NSRegularExpression.escapedPattern(for: name))\\s*=\\s*'([^']*)'", in: tag)
    }

    private static func firstMatch(pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range),
              let r = Range(m.range, in: text) else {
            return nil
        }
        return String(text[r])
    }

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive, .dotMatchesLineSeparators]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let m = re.firstMatch(in: text, range: range),
              m.numberOfRanges >= 2,
              let r = Range(m.range(at: 1), in: text) else {
            return nil
        }
        return String(text[r])
    }

    static func cleanSystemMessage(_ raw: String) -> String {
        guard raw.contains("<") else { return raw }
        var text = raw
        if let imgRegex = try? NSRegularExpression(pattern: "<img\\b[^>]*?/?>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            text = imgRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        if let linkRegex = try? NSRegularExpression(pattern: "<_wc_custom_link_\\b[^>]*>(.*?)</\\s*_wc_custom_link_\\s*>", options: [.caseInsensitive, .dotMatchesLineSeparators]) {
            text = linkRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "$1")
        }
        if let tagRegex = try? NSRegularExpression(pattern: "<[^>]+>", options: [.dotMatchesLineSeparators]) {
            text = tagRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "")
        }
        text = decodeXMLEntities(text)
        if let wsRegex = try? NSRegularExpression(pattern: "\\s+") {
            text = wsRegex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: " ")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeXMLEntities(_ str: String) -> String {
        str
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
    }
}

/// Non-editable UITextView wrapper that automatically selects all text when long-pressed.
struct SelectableBubbleText: UIViewRepresentable {
    let text: String
    let font: UIFont
    let textColor: UIColor

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.isEditable = false
        tv.isSelectable = true
        tv.isScrollEnabled = false
        tv.backgroundColor = .clear
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tv.setContentHuggingPriority(.required, for: .horizontal)
        tv.font = font
        tv.textColor = textColor
        tv.text = text

        let lp = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        lp.minimumPressDuration = 0.35
        lp.cancelsTouchesInView = false
        tv.addGestureRecognizer(lp)
        context.coordinator.textView = tv
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text { uiView.text = text }
        if uiView.font != font { uiView.font = font }
        if uiView.textColor != textColor { uiView.textColor = textColor }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UITextView, context: Context) -> CGSize? {
        let fallbackMaxW = max(120, UIScreen.main.bounds.width - 24 - 56 - 28)
        let maxW: CGFloat
        if let proposed = proposal.width, proposed.isFinite, proposed > 0 {
            maxW = min(proposed, fallbackMaxW)
        } else {
            maxW = fallbackMaxW
        }
        let target = CGSize(width: maxW, height: .greatestFiniteMagnitude)
        let fitted = uiView.sizeThatFits(target)
        return CGSize(width: min(maxW, ceil(fitted.width)), height: ceil(fitted.height))
    }

    final class Coordinator: NSObject {
        weak var textView: UITextView?

        @objc func handleLongPress(_ gesture: UILongPressGestureRecognizer) {
            guard gesture.state == .began, let tv = textView else { return }
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            tv.becomeFirstResponder()
            tv.selectedRange = NSRange(location: 0, length: (tv.text as NSString).length)
        }
    }
}

struct ChatDisplayRow: Equatable {
    let id: String
    let message: ChatMessage
    let showTimestamp: Bool
}

enum ChatTableUpdateKind: Equatable {
    case initialBottom
    case prepended(oldCount: Int)
    case appended
    case jumpTo(id: String)
    case refreshVisible
}

private struct ChatMessageTableView: UIViewRepresentable {
    let rows: [ChatDisplayRow]
    let updateToken: Int
    let updateKind: ChatTableUpdateKind
    let db: DatabaseManager
    let anchorStore: MediaViewAnchorStore
    let voiceManager: VoiceAudioManager
    let highlightedMessageId: String?
    let senderNameMap: [Int64: String]
    let isGroupChat: Bool
    let isSelectingMedia: Bool
    let selectedMediaIds: Set<String>
    let bgColorHex: String
    let textColorHex: String
    let bubbleColorHex: String
    let fontScale: Double
    let hasMoreOlder: Bool
    let hasMoreNewer: Bool
    let isLoading: Bool
    let isLoadingOlder: Bool
    let isLoadingNewer: Bool
    let canTriggerPreload: Bool
    let preloadThreshold: Int
    let onInitialLayoutComplete: () -> Void
    let onLoadOlder: () -> Void
    let onLoadNewer: () -> Void
    let onTapImage: (ChatMessage, URL) -> Void
    let onTapVideo: (ChatMessage, URL) -> Void
    let onSaveSingleMedia: (URL, Bool) -> Void
    let onEnterMultiSelect: (ChatMessage) -> Void
    let onTapQuote: (ChatMessage, ParsedQuoteMessage) -> Void
    let onAddFavorite: (ChatMessage) -> Void
    let onToggleSelect: (ChatMessage) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UITableView {
        let tableView = UITableView(frame: .zero, style: .plain)
        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.allowsSelection = false
        tableView.keyboardDismissMode = .interactive
        tableView.showsVerticalScrollIndicator = true
        tableView.contentInset = UIEdgeInsets(top: 10, left: 0, bottom: 10, right: 0)
        tableView.estimatedRowHeight = 64
        tableView.estimatedSectionHeaderHeight = 0
        tableView.estimatedSectionFooterHeight = 0
        tableView.rowHeight = UITableView.automaticDimension
        tableView.sectionHeaderTopPadding = 0
        tableView.tableHeaderView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 0.01))
        tableView.tableFooterView = UIView(frame: CGRect(x: 0, y: 0, width: 0, height: 0.01))
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: Coordinator.cellId)
        tableView.dataSource = context.coordinator
        tableView.delegate = context.coordinator
        context.coordinator.tableView = tableView
        return tableView
    }

    func updateUIView(_ tableView: UITableView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        guard coordinator.lastAppliedToken != updateToken else { return }
        coordinator.lastAppliedToken = updateToken
        coordinator.applyUpdate(kind: updateKind, newRows: rows, on: tableView)
    }

    final class Coordinator: NSObject, UITableViewDataSource, UITableViewDelegate {
        static let cellId = "ChatMessageCell"

        var parent: ChatMessageTableView
        weak var tableView: UITableView?
        private var lastScrollOffsetY: CGFloat = 0
        private var isSpringResetPending = false
        var rows: [ChatDisplayRow] = []
        var lastAppliedToken: Int = -1
        private var heightCache: [String: CGFloat] = [:]
        private var lastMeasuredWidth: CGFloat = 0
        private var lastFontScale: Double = 1.0
        private var isApplyingUpdate = false

        init(parent: ChatMessageTableView) {
            self.parent = parent
        }

        private func invalidateCacheIfNeeded(for tableView: UITableView) {
            let w = tableView.bounds.width
            if (w > 1 && abs(w - lastMeasuredWidth) > 1.0) || abs(parent.fontScale - lastFontScale) > 0.001 {
                heightCache.removeAll()
                lastMeasuredWidth = w
                lastFontScale = parent.fontScale
            }
        }

        private func cacheKey(for row: ChatDisplayRow) -> String {
            "\(row.id)|\(row.showTimestamp ? 1 : 0)|\(Int((parent.fontScale * 100).rounded()))"
        }

        func applyUpdate(kind: ChatTableUpdateKind, newRows: [ChatDisplayRow], on tableView: UITableView) {
            invalidateCacheIfNeeded(for: tableView)
            isApplyingUpdate = true
            defer { isApplyingUpdate = false }

            switch kind {
            case .initialBottom:
                rows = newRows
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tableView.reloadData()
                tableView.layoutIfNeeded()
                scrollToVeryBottom(tableView)
                CATransaction.commit()
                DispatchQueue.main.async { [weak self, weak tableView] in
                    guard let self, let tv = tableView else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    tv.layoutIfNeeded()
                    self.scrollToVeryBottom(tv)
                    CATransaction.commit()
                    self.parent.onInitialLayoutComplete()
                }

            case .prepended:
                // Pin the topmost visible message to its exact pixel Y offset relative to the viewport.
                let anchorIP = tableView.indexPathsForVisibleRows?.min(by: { $0.row < $1.row })
                let anchorId: String? = anchorIP.flatMap { rows.indices.contains($0.row) ? rows[$0.row].id : nil }
                let anchorOffsetFromTop: CGFloat
                if let ip = anchorIP {
                    anchorOffsetFromTop = tableView.rectForRow(at: ip).minY - tableView.contentOffset.y
                } else {
                    anchorOffsetFromTop = 0
                }

                // Pre-warm accurate heights for newly prepended rows before reloading.
                rows = newRows
                let width = tableView.bounds.width > 1 ? tableView.bounds.width : UIScreen.main.bounds.width
                for row in rows {
                    let key = cacheKey(for: row)
                    if heightCache[key] == nil {
                        heightCache[key] = estimateHeight(for: row, tableWidth: width)
                    }
                }

                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tableView.reloadData()
                tableView.layoutIfNeeded()
                if let anchorId, let newIdx = rows.firstIndex(where: { $0.id == anchorId }) {
                    let newRect = tableView.rectForRow(at: IndexPath(row: newIdx, section: 0))
                    let targetOffsetY = newRect.minY - anchorOffsetFromTop
                    let minOffsetY = -tableView.adjustedContentInset.top
                    let maxOffsetY = max(minOffsetY, tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom)
                    let clampedY = min(max(targetOffsetY, minOffsetY), maxOffsetY)
                    // Direct contentOffset assignment preserves ongoing UIKit scroll deceleration/momentum.
                    tableView.contentOffset = CGPoint(x: tableView.contentOffset.x, y: clampedY)
                }
                CATransaction.commit()

            case .appended:
                rows = newRows
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tableView.reloadData()
                CATransaction.commit()

            case .jumpTo(let targetId):
                rows = newRows
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                tableView.reloadData()
                tableView.layoutIfNeeded()
                if let idx = rows.firstIndex(where: { $0.id == targetId }) {
                    tableView.scrollToRow(at: IndexPath(row: idx, section: 0), at: .middle, animated: false)
                }
                CATransaction.commit()
                DispatchQueue.main.async { [weak self, weak tableView] in
                    guard let self, let tv = tableView else { return }
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    tv.layoutIfNeeded()
                    if let idx = self.rows.firstIndex(where: { $0.id == targetId }) {
                        tv.scrollToRow(at: IndexPath(row: idx, section: 0), at: .middle, animated: false)
                    }
                    CATransaction.commit()
                    self.parent.onInitialLayoutComplete()
                }

            case .refreshVisible:
                rows = newRows
                let visible = tableView.indexPathsForVisibleRows ?? []
                for ip in visible where rows.indices.contains(ip.row) {
                    if let cell = tableView.cellForRow(at: ip) {
                        configure(cell: cell, row: rows[ip.row])
                    }
                }
            }
        }

        private func scrollToVeryBottom(_ tableView: UITableView) {
            guard !rows.isEmpty else { return }
            let lastIP = IndexPath(row: rows.count - 1, section: 0)
            tableView.scrollToRow(at: lastIP, at: .bottom, animated: false)
            let bottomOffsetY = max(
                -tableView.adjustedContentInset.top,
                tableView.contentSize.height - tableView.bounds.height + tableView.adjustedContentInset.bottom
            )
            tableView.contentOffset = CGPoint(x: 0, y: bottomOffsetY)
        }

        // MARK: - UITableViewDataSource

        func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
            rows.count
        }

        func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
            let cell = tableView.dequeueReusableCell(withIdentifier: Self.cellId, for: indexPath)
            cell.backgroundColor = .clear
            cell.contentView.backgroundColor = .clear
            cell.selectionStyle = .none
            if rows.indices.contains(indexPath.row) {
                configure(cell: cell, row: rows[indexPath.row])
            }
            return cell
        }

        private func configure(cell: UITableViewCell, row: ChatDisplayRow) {
            let msg = row.message
            let p = parent
            let resolvedURL = p.db.resolveMediaURL(relativePath: msg.mediaPath)
            let secondaryColor = ThemePalette.secondaryTextColor(for: p.textColorHex, bgHex: p.bgColorHex)

            cell.contentConfiguration = UIHostingConfiguration {
                VStack(spacing: 4) {
                    if row.showTimestamp {
                        TimestampPill(date: msg.date, color: secondaryColor)
                            .padding(.vertical, 6)
                    }

                    if msg.kind == .system {
                        SystemMessageRow(text: msg.content, color: secondaryColor)
                            .padding(.vertical, 4)
                    } else {
                        MessageBubbleRow(
                            message: msg,
                            mediaURL: resolvedURL,
                            anchorStore: p.anchorStore,
                            isHighlighted: p.highlightedMessageId == msg.id,
                            senderName: (p.isGroupChat && !msg.isFromMe) ? p.senderNameMap[msg.realSenderId] : nil,
                            isSelectingMedia: p.isSelectingMedia,
                            isSelectedMedia: p.selectedMediaIds.contains(msg.id),
                            voiceManager: p.voiceManager,
                            onTapImage: { url in p.onTapImage(msg, url) },
                            onTapVideo: { url in p.onTapVideo(msg, url) },
                            onSaveSingleMedia: { url, isVideo in p.onSaveSingleMedia(url, isVideo) },
                            onEnterMultiSelect: { p.onEnterMultiSelect(msg) },
                            onTapQuote: { quote in p.onTapQuote(msg, quote) },
                            onAddFavorite: { p.onAddFavorite(msg) },
                            onToggleSelect: { p.onToggleSelect(msg) }
                        )
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .margins(.horizontal, 12)
            .margins(.vertical, 2)
        }

        // MARK: - Height Caching & Accurate Estimation

        func tableView(_ tableView: UITableView, estimatedHeightForRowAt indexPath: IndexPath) -> CGFloat {
            guard rows.indices.contains(indexPath.row) else { return 64 }
            let row = rows[indexPath.row]
            let key = cacheKey(for: row)
            if let cached = heightCache[key] {
                return cached
            }
            let width = tableView.bounds.width > 1 ? tableView.bounds.width : UIScreen.main.bounds.width
            let est = estimateHeight(for: row, tableWidth: width)
            heightCache[key] = est
            return est
        }

        func tableView(_ tableView: UITableView, willDisplay cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            guard rows.indices.contains(indexPath.row) else { return }
            cell.contentView.transform = .identity
            let h = cell.bounds.height
            if h > 1 {
                heightCache[cacheKey(for: rows[indexPath.row])] = h
            }
        }

        func tableView(_ tableView: UITableView, didEndDisplaying cell: UITableViewCell, forRowAt indexPath: IndexPath) {
            guard rows.indices.contains(indexPath.row) else { return }
            let h = cell.bounds.height
            if h > 1 {
                heightCache[cacheKey(for: rows[indexPath.row])] = h
            }
        }

        // MARK: - Preloading Trigger

        private func applyIMessageSpringLag(on tableView: UITableView, deltaY: CGFloat) {
            guard abs(deltaY) > 0.2 else { return }
            guard let visibleCells = tableView.visibleCells as [UITableViewCell]?, !visibleCells.isEmpty else { return }
            let viewportHeight = max(tableView.bounds.height, 1)
            let midY = tableView.contentOffset.y + viewportHeight * 0.5
            // Clamped impulse keeps motion subtle and avoids layout passes (GPU transform only).
            let clampedDelta = max(-22, min(22, deltaY))
            for cell in visibleCells {
                let distNorm = min(1.5, abs(cell.center.y - midY) / (viewportHeight * 0.5))
                // Nonlinear quadratic curve mimics iMessage springy gap expansion/compression.
                let lagY = -clampedDelta * (0.12 + 0.34 * distNorm * distNorm)
                let current = cell.contentView.transform.ty
                let blended = max(-24, min(24, current * 0.55 + lagY * 0.45))
                cell.contentView.transform = CGAffineTransform(translationX: 0, y: blended)
            }
            isSpringResetPending = true
        }

        private func settleIMessageSpring(on tableView: UITableView) {
            guard isSpringResetPending else { return }
            isSpringResetPending = false
            UIView.animate(
                withDuration: 0.48,
                delay: 0,
                usingSpringWithDamping: 0.70,
                initialSpringVelocity: 0.45,
                options: [.allowUserInteraction, .beginFromCurrentState, .curveEaseOut]
            ) {
                for cell in tableView.visibleCells {
                    cell.contentView.transform = .identity
                }
            }
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate, let tv = tableView {
                settleIMessageSpring(on: tv)
            }
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            if let tv = tableView {
                settleIMessageSpring(on: tv)
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            let currentOffsetY = scrollView.contentOffset.y
            let deltaY = currentOffsetY - lastScrollOffsetY
            lastScrollOffsetY = currentOffsetY
            if !isApplyingUpdate, let tv = tableView, scrollView.isTracking || scrollView.isDecelerating {
                applyIMessageSpringLag(on: tv, deltaY: deltaY)
            }
            guard !isApplyingUpdate, parent.canTriggerPreload, !rows.isEmpty,
                  let tv = tableView,
                  let visible = tv.indexPathsForVisibleRows, !visible.isEmpty else {
                return
            }
            let minRow = visible.map(\.row).min() ?? rows.count
            let maxRow = visible.map(\.row).max() ?? 0
            if minRow <= parent.preloadThreshold && parent.hasMoreOlder && !parent.isLoading && !parent.isLoadingOlder {
                parent.onLoadOlder()
            } else if maxRow >= max(0, rows.count - 1 - parent.preloadThreshold) && parent.hasMoreNewer && !parent.isLoading && !parent.isLoadingNewer {
                parent.onLoadNewer()
            }
        }

        private func estimateHeight(for row: ChatDisplayRow, tableWidth: CGFloat) -> CGFloat {
            let msg = row.message
            var total: CGFloat = 6 // vertical margins + bubble padding
            if row.showTimestamp {
                total += 29
            }

            if msg.kind == .system {
                let cleaned = SpecialMessageParser.cleanSystemMessage(msg.content)
                let text = cleaned.isEmpty ? "系统消息" : cleaned
                let w = max(80, tableWidth - 72)
                let h = measureTextHeight(text, font: .systemFont(ofSize: 12), maxWidth: w)
                return ceil(total + h + 8)
            }

            let fontScale = CGFloat(parent.fontScale)
            let maxBubbleTextWidth = max(120, tableWidth - 24 - 56 - 28)

            switch msg.kind {
            case .image:
                let lowerKind = (msg.mediaKind ?? "").lowercased()
                let lowerPath = (msg.mediaPath ?? "").lowercased()
                let isEmoji = lowerKind == "wxgf_emoji" || lowerKind == "emoji" || lowerKind == "sticker"
                    || lowerPath.contains(".wxgf.") || lowerPath.contains("/emoji/")
                if msg.mediaPath == nil || msg.mediaPath?.isEmpty == true {
                    return ceil(total + 40)
                }
                return ceil(total + (isEmoji ? 140 : 204))
            case .emoji:
                if msg.mediaPath == nil || msg.mediaPath?.isEmpty == true {
                    return ceil(total + 40)
                }
                return ceil(total + 140)
            case .video:
                if msg.mediaPath == nil || msg.mediaPath?.isEmpty == true {
                    return ceil(total + 40)
                }
                return ceil(total + 150)
            case .voice:
                return ceil(total + 22 + 18 * fontScale)
            default:
                if FileAttachmentInfo.parse(message: msg, mediaURL: nil) != nil {
                    return ceil(total + 74)
                }
                let parsed = SpecialMessageParser.parse(msg.content, localType: msg.localType)
                switch parsed {
                case .location:
                    return ceil(total + 74)
                case .transfer:
                    return ceil(total + 62)
                case .redPacket:
                    return ceil(total + 62)
                case .linkCard(let link):
                    let h = measureTextHeight(link.title, font: .systemFont(ofSize: 15 * fontScale, weight: .semibold), maxWidth: 204)
                    let detailsH = link.details.isEmpty ? 0 : measureTextHeight(link.details, font: .systemFont(ofSize: 12.5 * fontScale), maxWidth: 204) + 3
                    return ceil(total + h + detailsH + 42)
                case .quote(let quote):
                    let quotedH = min(38 * fontScale, measureTextHeight(quote.quotedText, font: .systemFont(ofSize: 12.5 * fontScale), maxWidth: maxBubbleTextWidth - 16))
                    let replyH = quote.replyText.isEmpty ? 0 : measureTextHeight(quote.replyText, font: .systemFont(ofSize: 16 * fontScale), maxWidth: maxBubbleTextWidth) + 6
                    return ceil(total + quotedH + 10 + replyH + 20)
                case .voip:
                    return ceil(total + 22 + 18 * fontScale)
                case .cleanText(let cleaned):
                    let text = cleaned.isEmpty ? "[不支持的消息类型]" : WeChatEmojiMapper.replace(in: cleaned)
                    let h = measureTextHeight(text, font: .systemFont(ofSize: 16 * fontScale), maxWidth: maxBubbleTextWidth)
                    return ceil(total + max(20, h) + 20)
                case .plain:
                    let rawPlain = SpecialMessageParser.stripGroupSenderPrefix(msg.content)
                    let text = rawPlain.isEmpty ? "[不支持的消息类型]" : WeChatEmojiMapper.replace(in: rawPlain)
                    let h = measureTextHeight(text, font: .systemFont(ofSize: 16 * fontScale), maxWidth: maxBubbleTextWidth)
                    return ceil(total + max(20, h) + 20)
                }
            }
        }

        private func measureTextHeight(_ text: String, font: UIFont, maxWidth: CGFloat) -> CGFloat {
            let ns = text as NSString
            let rect = ns.boundingRect(
                with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font],
                context: nil
            )
            return ceil(rect.height)
        }
    }
}


enum WeChatEmojiMapper {
    private static let table: [String: String] = [
        "微笑": "🙂", "撇嘴": "😟", "色": "😍", "发呆": "😦", "得意": "😎",
        "流泪": "😭", "害羞": "😊", "闭嘴": "🤐", "睡": "😪", "大哭": "😢",
        "尴尬": "😅", "发怒": "😡", "调皮": "😛", "呲牙": "😁", "惊讶": "😲",
        "难过": "🙁", "酷": "😎", "冷汗": "😰", "抓狂": "😫", "吐": "🤮",
        "偷笑": "🤭", "可爱": "😊", "白眼": "🙄", "翻白眼": "🙄", "傲慢": "😕",
        "饥饿": "😋", "困": "😪", "惊恐": "😨", "流汗": "😓", "憨笑": "😀",
        "悠闲": "🚬", "奋斗": "💪", "咒骂": "🤬", "疑问": "❓", "嘘": "🤫",
        "晕": "😵", "折磨": "😣", "衰": "😢", "骷髅": "💀", "敲打": "🤕",
        "再见": "👋", "擦汗": "😅", "抠鼻": "🤭", "鼓掌": "👏", "糗大了": "😑",
        "坏笑": "😬", "左哼哼": "😤", "右哼哼": "😤", "哈欠": "🥱", "鄙视": "😒",
        "委屈": "🙁", "快哭了": "😥", "阴险": "😏", "亲亲": "😚", "吓": "😱",
        "可怜": "🥺", "菜刀": "🔪", "西瓜": "🍉", "啤酒": "🍺", "篮球": "🏀",
        "乒乓": "🏓", "咖啡": "☕", "饭": "🍚", "猪头": "🐷", "玫瑰": "🌹",
        "凋谢": "🥀", "示爱": "👄", "嘴唇": "👄", "爱心": "❤️", "心碎": "💔",
        "蛋糕": "🎂", "闪电": "⚡", "炸弹": "💣", "刀": "⚔️", "足球": "⚽",
        "瓢虫": "🐞", "便便": "💩", "月亮": "🌙", "太阳": "🌞", "礼物": "🎁",
        "拥抱": "🤗", "强": "👍", "赞": "👍", "弱": "👎", "踩": "👎",
        "握手": "🤝", "胜利": "✌️", "抱拳": "🙏", "勾引": "😏", "拳头": "✊",
        "差劲": "👎", "爱你": "🤟", "no": "🙅", "ok": "👌", "爱情": "💑",
        "飞吻": "😘", "跳跳": "💃", "发抖": "🥶", "怄火": "😠", "转圈": "💫",
        "磕头": "🙇", "回头": "👀", "跳绳": "🤸", "挥手": "👋", "激动": "😆",
        "街舞": "💃", "献吻": "😗", "左太极": "☯️", "右太极": "☯️",
        "笑脸": "😄", "开心": "😄", "生病": "😷", "破涕为笑": "😂", "吐舌": "😝",
        "脸红": "😳", "恐惧": "😱", "失望": "😔", "无语": "😒", "嘿哈": "🤪",
        "捂脸": "🤦", "奸笑": "😏", "机智": "🤓", "皱眉": "🥺", "耶": "✌️",
        "吃瓜": "🍉", "加油": "💪", "加油加油": "💪", "汗": "😓", "天啊": "😲",
        "emm": "😑", "社会社会": "😎", "旺柴": "🐶", "好的": "👌", "打脸": "🤕",
        "哇": "🤩", "裂开": "🤯", "苦涩": "😣", "叹气": "😮‍💨", "让我看看": "👀",
        "666": "6️⃣6️⃣6️⃣", "红包": "🧧", "發": "🀅", "发": "🀅", "福": "福",
        "烟花": "🎆", "爆竹": "🧨", "庆祝": "🎉", "合十": "🙏", "强壮": "💪",
        "鬼魂": "👻", "鸡": "🐥", "企鹅": "🐧", "小狗": "🐶"
    ]

    private static let regex = try? NSRegularExpression(pattern: "\\[([^\\[\\]]{1,8})\\]")

    static func replace(in input: String) -> String {
        guard input.contains("["), let regex = regex else { return input }
        let ns = input as NSString
        let matches = regex.matches(in: input, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return input }
        let mutable = NSMutableString(string: input)
        for match in matches.reversed() {
            let name = ns.substring(with: match.range(at: 1))
            if let emoji = table[name] ?? table[name.lowercased()] {
                mutable.replaceCharacters(in: match.range, with: emoji)
            }
        }
        return mutable as String
    }
}

private struct LiquidGlassCapsuleModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(
                    Capsule()
                        .stroke(Color.primary.opacity(0.12), lineWidth: 0.6)
                )
                .shadow(color: Color.black.opacity(0.12), radius: 10, x: 0, y: 4)
        }
    }
}


// MARK: - 文件消息解析与预览
private struct FileAttachmentInfo {
    let fileName: String
    let sizeText: String
    let fileExtension: String
    let fileURL: URL?

    var extLabel: String {
        fileExtension.isEmpty ? "FILE" : fileExtension.uppercased()
    }

    var iconName: String {
        switch fileExtension.lowercased() {
        case "pdf": return "doc.richtext.fill"
        case "zip", "rar", "7z", "tar", "gz", "bz2": return "doc.zipper"
        case "doc", "docx", "pages", "rtf", "txt", "md": return "doc.text.fill"
        case "xls", "xlsx", "csv", "numbers": return "tablecells.fill"
        case "ppt", "pptx", "key": return "play.rectangle.fill"
        case "mp3", "m4a", "wav", "flac", "aac": return "waveform"
        case "mp4", "mov", "mkv", "avi", "webm": return "film.fill"
        case "jpg", "jpeg", "png", "gif", "heic", "webp": return "photo.fill"
        case "conf", "json", "xml", "yaml", "yml", "ini": return "gearshape.fill"
        default: return "doc.fill"
        }
    }

    var badgeColor: Color {
        switch fileExtension.lowercased() {
        case "pdf": return Color(red: 0.90, green: 0.25, blue: 0.22)
        case "zip", "rar", "7z", "tar", "gz", "bz2": return Color(red: 0.56, green: 0.36, blue: 0.88)
        case "doc", "docx", "pages", "rtf", "txt", "md": return Color(red: 0.20, green: 0.48, blue: 0.92)
        case "xls", "xlsx", "csv", "numbers": return Color(red: 0.13, green: 0.63, blue: 0.36)
        case "ppt", "pptx", "key": return Color(red: 0.94, green: 0.46, blue: 0.14)
        case "mp3", "m4a", "wav", "flac", "aac", "mp4", "mov", "mkv", "avi", "webm": return Color(red: 0.34, green: 0.34, blue: 0.86)
        default: return Color(red: 0.48, green: 0.50, blue: 0.54)
        }
    }

    private static let sizeLineRegex = try? NSRegularExpression(
        pattern: "^(\\d+(?:\\.\\d+)?)\\s*(B|K|KB|M|MB|G|GB)$",
        options: [.caseInsensitive]
    )
    private static let excludedMediaExts: Set<String> = ["wxgf", "jpg", "jpeg", "png", "gif", "webp", "heic", "silk", "amr"]

    static func parse(message: ChatMessage, mediaURL: URL?) -> FileAttachmentInfo? {
        let content = message.content.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.hasPrefix("[聊天记录]") || (content.hasPrefix("<?xml") && content.contains("<type>19</type>")) {
            return nil
        }
        let kind = (message.mediaKind ?? "").lowercased()
        let isExplicitFileMedia = (kind == "file" || message.localType == 25769803825)

        var parsedName = ""
        var parsedSize = ""

        if content.contains("<appmsg") && content.contains("<type>6</type>") {
            parsedName = extractTag("title", from: content)
            parsedSize = extractTag("des", from: content)
            if parsedSize.isEmpty {
                let bytesStr = extractTag("totallen", from: content)
                if let bytes = Int64(bytesStr), bytes > 0 {
                    parsedSize = formatBytes(bytes)
                }
            }
        } else if isExplicitFileMedia {
            let lines = content.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if let first = lines.first, !first.hasPrefix("[") {
                parsedName = first
                if lines.count >= 2 && isSizeLine(lines[1]) {
                    parsedSize = lines[1]
                }
            }
        } else {
            let lines = content.components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            if lines.count == 2,
               !lines[0].contains("://"),
               !lines[0].hasPrefix("["),
               lines[0].contains("."),
               isSizeLine(lines[1]) {
                let ext = (lines[0] as NSString).pathExtension.lowercased()
                if !ext.isEmpty && ext.count <= 10 && !excludedMediaExts.contains(ext) {
                    parsedName = lines[0]
                    parsedSize = lines[1]
                }
            }
        }

        if parsedName.isEmpty, isExplicitFileMedia, let url = mediaURL {
            parsedName = stripEncExtension(url.lastPathComponent)
        }

        guard !parsedName.isEmpty else { return nil }

        if parsedSize.isEmpty, let url = mediaURL,
           let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let fileSize = attrs[.size] as? Int64, fileSize > 0 {
            parsedSize = formatBytes(fileSize)
        }

        var ext = (parsedName as NSString).pathExtension.lowercased()
        if ext.isEmpty, let url = mediaURL {
            let cleanName = stripEncExtension(url.lastPathComponent)
            ext = (cleanName as NSString).pathExtension.lowercased()
        }

        return FileAttachmentInfo(
            fileName: parsedName,
            sizeText: parsedSize,
            fileExtension: ext,
            fileURL: mediaURL
        )
    }

    private static func stripEncExtension(_ name: String) -> String {
        name.lowercased().hasSuffix(".enc") ? String(name.dropLast(4)) : name
    }

    private static func isSizeLine(_ line: String) -> Bool {
        guard let regex = sizeLineRegex else { return false }
        let range = NSRange(location: 0, length: (line as NSString).length)
        return regex.firstMatch(in: line, range: range) != nil
    }

    private static func extractTag(_ tag: String, from xml: String) -> String {
        let pattern = "<\\s*\\Q\(tag)\\E\\s*>\\s*(?:<!\\[CDATA\\[([\\s\\S]*?)\\]\\]>|([^<]*))\\s*<\\s*/\\s*\\Q\(tag)\\E\\s*>"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return "" }
        let ns = xml as NSString
        guard let match = regex.firstMatch(in: xml, range: NSRange(location: 0, length: ns.length)) else { return "" }
        let cdataRange = match.range(at: 1)
        if cdataRange.location != NSNotFound {
            return ns.substring(with: cdataRange).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let textRange = match.range(at: 2)
        if textRange.location != NSNotFound {
            return ns.substring(with: textRange).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return ""
    }

    private static func formatBytes(_ bytes: Int64) -> String {
        let kb = Double(bytes) / 1024.0
        if kb < 1024 { return String(format: "%.0f KB", max(1, kb)) }
        let mb = kb / 1024.0
        if mb < 1024 { return String(format: "%.1f MB", mb) }
        return String(format: "%.2f GB", mb / 1024.0)
    }
}

private final class FileAttachmentPreviewHelper: NSObject, QLPreviewControllerDataSource, QLPreviewControllerDelegate {
    private static var activeHelper: FileAttachmentPreviewHelper?
    private let previewURL: URL

    private init(previewURL: URL) {
        self.previewURL = previewURL
        super.init()
    }

    static func resolvePlayableURL(url: URL, preferredExtension: String) -> URL {
        if url.pathExtension.lowercased() == "enc" {
            let ext = preferredExtension.isEmpty ? "bin" : preferredExtension
            if let decrypted = try? VaultManager.shared.decryptFileToTempURL(url, preferredExtension: ext) {
                return decrypted
            }
        }
        return url
    }

    static func presentPreview(url: URL, preferredExtension: String) {
        guard let presenter = topViewController() else { return }
        let localURL = resolvePlayableURL(url: url, preferredExtension: preferredExtension)
        let helper = FileAttachmentPreviewHelper(previewURL: localURL)
        activeHelper = helper

        let ql = QLPreviewController()
        ql.dataSource = helper
        ql.delegate = helper
        presenter.present(ql, animated: true)
    }

    static func presentShare(url: URL, preferredExtension: String) {
        guard let presenter = topViewController() else { return }
        let localURL = resolvePlayableURL(url: url, preferredExtension: preferredExtension)
        let activity = UIActivityViewController(activityItems: [localURL], applicationActivities: nil)
        if let pop = activity.popoverPresentationController {
            pop.sourceView = presenter.view
            pop.sourceRect = CGRect(x: presenter.view.bounds.midX, y: presenter.view.bounds.midY, width: 1, height: 1)
            pop.permittedArrowDirections = []
        }
        presenter.present(activity, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
        let root = scenes.first?.windows.first(where: { $0.isKeyWindow })?.rootViewController
            ?? scenes.first?.windows.first?.rootViewController
        var current = root
        while let presented = current?.presentedViewController {
            current = presented
        }
        return current
    }

    func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

    func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
        previewURL as NSURL
    }

    func previewControllerDidDismiss(_ controller: QLPreviewController) {
        if Self.activeHelper === self {
            Self.activeHelper = nil
        }
    }
}


// MARK: - Voice Message Bubble with Local Transcript Toggle

private struct VoiceBubbleWithTranscript: View {
    let mediaURL: URL?
    let rawContent: String
    let isFromMe: Bool
    let fontScale: Double
    let outgoingColor: Color
    let incomingColor: Color
    let outgoingTextColor: Color
    let outgoingBorderColor: Color
    @ObservedObject var voiceManager: VoiceAudioManager

    @State private var showTranscript = false
    @State private var localTranscript: String?
    @State private var isTranscribing = false
    @State private var transcriptError: String?

    private var embeddedTranscript: String? {
        let open = "<voicetrans>"
        let close = "</voicetrans>"
        guard let s = rawContent.range(of: open),
              let e = rawContent.range(of: close, range: s.upperBound..<rawContent.endIndex) else {
            return nil
        }
        var val = String(rawContent[s.upperBound..<e.lowerBound])
        if let cs = val.range(of: "<![CDATA["),
           let ce = val.range(of: "]]>", range: cs.upperBound..<val.endIndex) {
            val = String(val[cs.upperBound..<ce.lowerBound])
        }
        let cleaned = val.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    var body: some View {
        VStack(alignment: isFromMe ? .trailing : .leading, spacing: 5) {
            HStack(spacing: 6) {
                if isFromMe {
                    transcriptButton
                }
                if let mediaURL {
                    let isPlaying = voiceManager.playingURL == mediaURL
                    Button {
                        voiceManager.toggle(url: mediaURL)
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isPlaying ? "stop.fill" : "waveform")
                                .font(.system(size: 16, weight: .medium))
                            Text(isPlaying ? "播放中..." : "语音消息")
                                .font(.system(size: 15 * fontScale))
                        }
                        .foregroundColor(isFromMe ? outgoingTextColor : .primary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(isFromMe ? outgoingColor : incomingColor,
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .stroke(isFromMe ? outgoingBorderColor : Color.clear, lineWidth: 0.8)
                        )
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform.slash")
                        Text("语音未找到")
                            .font(.system(size: 13 * fontScale))
                    }
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(incomingColor.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                if !isFromMe {
                    transcriptButton
                }
            }

            if showTranscript {
                let manager = TimeTravelModelManager.shared
                if embeddedTranscript == nil && localTranscript == nil && isTranscribing {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    let text: String = {
                        if let embedded = embeddedTranscript { return embedded }
                        if let local = localTranscript { return local }
                        if let err = transcriptError {
                            return "转写失败：\(err)"
                        }
                        if manager.hasLocalASRModel && !WhisperBridge.isAvailable() {
                            return "已检测到本地语音转写模型「\(manager.downloadedASRFileName)」，但当前安装包尚未链接 whisper.xcframework。请在 Mac 运行 ios/scripts/build_whisper_xcframework.sh 后重新打包。"
                        }
                        if manager.hasLocalASRModel && mediaURL == nil {
                            return "未找到本地语音音频文件，无法执行离线转写。"
                        }
                        let selectedName = manager.selectedASRModel?.name ?? "未选择离线 ASR 模型"
                        return "此条语音无内嵌转写文本，且尚未下载启用本地转写模型。可在「设置 → 时间旅行 → 语音转文字模型（ASR）」下载（当前选中：\(selectedName)）。"
                    }()
                    Text(text)
                        .font(.system(size: 13 * fontScale))
                        .foregroundColor((embeddedTranscript != nil || localTranscript != nil) ? .primary : .secondary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        .frame(maxWidth: 250, alignment: .leading)
                        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
        }
    }

    private var transcriptButton: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                showTranscript.toggle()
            }
            if showTranscript {
                triggerLocalTranscriptionIfNeeded()
            }
        } label: {
            Text(showTranscript ? "收起" : "转文字")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color(.tertiarySystemFill), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func triggerLocalTranscriptionIfNeeded() {
        guard embeddedTranscript == nil, localTranscript == nil, !isTranscribing else { return }
        let manager = TimeTravelModelManager.shared
        guard manager.hasLocalASRModel, WhisperBridge.isAvailable(), let audioURL = mediaURL else { return }
        let modelURL = manager.modelsDirectoryURL.appendingPathComponent(manager.downloadedASRFileName)
        isTranscribing = true
        transcriptError = nil
        Task.detached(priority: .userInitiated) {
            do {
                let playableURL: URL
                if audioURL.pathExtension.lowercased() == "enc" {
                    let innerExt = audioURL.deletingPathExtension().pathExtension.lowercased()
                    playableURL = try VaultManager.shared.decryptFileToTempURL(
                        audioURL,
                        preferredExtension: innerExt.isEmpty ? "wav" : innerExt
                    )
                } else {
                    playableURL = audioURL
                }
                let text = try WhisperBridge.transcribeAudio(
                    atPath: playableURL.path,
                    modelPath: modelURL.path,
                    language: "zh"
                )
                let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
                await MainActor.run {
                    if cleaned.isEmpty {
                        transcriptError = "本地语音模型未识别出有效文字。"
                    } else {
                        localTranscript = cleaned
                    }
                    isTranscribing = false
                }
            } catch {
                await MainActor.run {
                    transcriptError = error.localizedDescription
                    isTranscribing = false
                }
            }
        }
    }
}

// MARK: - 缺失表情包缓存读取与设置页批量下载

enum RemoteEmojiFetcher {
    struct EmojiInfo {
        let md5: String
        let urls: [URL]
    }

    struct BatchResult {
        let total: Int
        let downloaded: Int
        let skipped: Int
        let failed: Int
    }

    private static let cacheDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = base.appendingPathComponent("FoxMemoryRemoteEmojis", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    private static let mobileUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 MicroMessenger/8.0.50"

    static func parseInfo(from xml: String) -> EmojiInfo? {
        guard xml.contains("<emoji") || xml.contains("cdnurl") || xml.contains("thumburl") || xml.contains("externurl") else {
            return nil
        }
        let md5 = firstCapture(pattern: #"md5\s*=\s*["']([0-9a-fA-F]{16,64})["']"#, in: xml)?.lowercased()
        let keys = ["cdnurl", "thumburl", "externurl"]
        var urls: [URL] = []
        var seen: Set<String> = []
        for key in keys {
            guard let raw = firstCapture(pattern: #"\b"# + key + #"\s*=\s*["']([^"']+)["']"#, in: xml) else { continue }
            let unescaped = unescapeHTML(raw).trimmingCharacters(in: .whitespacesAndNewlines)
            guard unescaped.hasPrefix("http://") || unescaped.hasPrefix("https://"),
                  let url = URL(string: unescaped),
                  !seen.contains(unescaped) else { continue }
            seen.insert(unescaped)
            urls.append(url)
        }
        guard !urls.isEmpty else { return nil }
        let cacheKey = md5 ?? stableKeyHex(urls[0].absoluteString)
        return EmojiInfo(md5: cacheKey, urls: urls)
    }

    static func cachedFileURL(for md5: String) -> URL? {
        for ext in ["gif", "png", "webp", "jpg"] {
            let url = cacheDirectory.appendingPathComponent("\(md5).\(ext)")
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return nil
    }

    static func cachedURL(forMessageXML xml: String) -> URL? {
        guard let info = parseInfo(from: xml) else { return nil }
        return cachedFileURL(for: info.md5)
    }

    static func fetchAndCache(info: EmojiInfo) async -> URL? {
        if let existing = cachedFileURL(for: info.md5) {
            return existing
        }
        let session = URLSession.shared
        for url in info.urls {
            var request = URLRequest(url: url, timeoutInterval: 8.0)
            request.setValue(mobileUserAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await session.data(for: request),
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  !data.isEmpty,
                  data.count <= 8 * 1024 * 1024,
                  let ext = sniffImageExtension(data) else {
                continue
            }
            let dest = cacheDirectory.appendingPathComponent("\(info.md5).\(ext)")
            try? data.write(to: dest, options: .atomic)
            return FileManager.default.fileExists(atPath: dest.path) ? dest : nil
        }
        return nil
    }

    static func downloadMissing(
        xmlContents: [String],
        progress: @MainActor @escaping (BatchResult, Int) -> Void
    ) async -> BatchResult {
        var uniqueByMD5: [String: EmojiInfo] = [:]
        for xml in xmlContents {
            if let info = parseInfo(from: xml), uniqueByMD5[info.md5] == nil {
                uniqueByMD5[info.md5] = info
            }
        }
        let items = Array(uniqueByMD5.values)
        var downloaded = 0
        var skipped = 0
        var failed = 0
        let total = items.count
        for (idx, info) in items.enumerated() {
            if Task.isCancelled { break }
            if cachedFileURL(for: info.md5) != nil {
                skipped += 1
            } else if await fetchAndCache(info: info) != nil {
                downloaded += 1
            } else {
                failed += 1
            }
            if idx == total - 1 || (idx + 1) % 5 == 0 {
                let current = BatchResult(total: total, downloaded: downloaded, skipped: skipped, failed: failed)
                await progress(current, idx + 1)
            }
        }
        return BatchResult(total: total, downloaded: downloaded, skipped: skipped, failed: failed)
    }

    private static func sniffImageExtension(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(12))
        guard bytes.count >= 4 else { return nil }
        if bytes.count >= 6 && bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 {
            return "gif"
        }
        if bytes.count >= 8 && bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return "png"
        }
        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return "jpg"
        }
        if bytes.count >= 12
            && bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46
            && bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            return "webp"
        }
        return nil
    }

    private static func unescapeHTML(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
    }

    private static func firstCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        let range = NSRange(text.startIndex..., in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: text) else {
            return nil
        }
        return String(text[captureRange])
    }

    private static func stableKeyHex(_ text: String) -> String {
        let data = Data(text.utf8)
        var h1: UInt64 = 14695981039346656037
        var h2: UInt64 = 1099511628211
        for b in data {
            h1 = (h1 ^ UInt64(b)) &* 1099511628211
            h2 = (h2 &* 1315423911) ^ UInt64(b)
        }
        return String(format: "%016llx%016llx", h1, h2)
    }
}
