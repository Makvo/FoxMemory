import SwiftUI
import AppKit

struct ChatDetailView: View {
    let session: ChatSession
    var initialSearchKeyword: String? = nil
    var initialJumpMessage: ChatMessage? = nil
    var onOpenSession: ((ChatSession) -> Void)? = nil

    @EnvironmentObject private var db: DatabaseManager
    @AppStorage("foxmemory.fontScale") private var fontScale: Double = 1.0
    @AppStorage("foxmemory.bgColor") private var bgColorHex: String = "default"
    @AppStorage("foxmemory.bubbleColor") private var bubbleColorHex: String = "#007AFF"
    @AppStorage("foxmemory.textColor") private var textColorHex: String = "auto"

    @State private var messages: [ChatMessage] = []
    @State private var isLoading = true
    @State private var isLoadingOlder = false
    @State private var hasMoreOlder = true
    @State private var showSearch = false
    @State private var showMediaGrid = false
    @State private var showProfile = false
    @State private var highlightedId: String?
    @State private var pendingScrollId: String?
    @State private var groupMembersBySender: [String: GroupMember] = [:]
    @State private var groupSenderNames: [Int64: String] = [:]
    @State private var groupSenderAvatars: [Int64: String] = [:]

    private let pageSize = 80

    private var bgColor: Color {
        ThemePalette.backgroundColor(for: bgColorHex)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Native macOS chat area
            ZStack {
                bgColor.ignoresSafeArea()

                if isLoading && messages.isEmpty {
                    ProgressView("正在加载聊天记录...")
                } else if messages.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 38))
                            .foregroundColor(.secondary)
                        Text("暂无消息")
                            .foregroundColor(.secondary)
                    }
                } else {
                    ScrollViewReader { proxy in
                        ScrollView {
                            LazyVStack(spacing: 8) {
                                if hasMoreOlder {
                                    Button {
                                        loadOlder()
                                    } label: {
                                        if isLoadingOlder {
                                            ProgressView().scaleEffect(0.75)
                                        } else {
                                            Label("加载更早的消息", systemImage: "arrow.up.circle")
                                                .font(.caption)
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(isLoadingOlder)
                                    .padding(.top, 12)
                                }

                                ForEach(Array(messages.enumerated()), id: \.element.id) { idx, msg in
                                    let showTime = shouldShowTimestamp(at: idx)
                                    if showTime {
                                        TimestampPill(timestamp: msg.createTime)
                                    }
                                    if msg.kind == .system {
                                        SystemMessageRow(text: msg.content)
                                            .id(msg.id)
                                    } else {
                                        MessageBubbleRow(
                                            message: msg,
                                            isGroupChat: session.username.hasSuffix("@chatroom"),
                                            fontScale: fontScale,
                                            myBubbleColor: ThemePalette.bubbleColor(for: bubbleColorHex),
                                            myBubbleTextColor: ThemePalette.bubbleTextColor(for: bubbleColorHex),
                                            isHighlighted: highlightedId == msg.id,
                                            senderName: (session.username.hasSuffix("@chatroom") && !msg.isFromMe) ? groupSenderNames[msg.realSenderId] : nil,
                                            senderAvatarPath: (session.username.hasSuffix("@chatroom") && !msg.isFromMe) ? groupSenderAvatars[msg.realSenderId] : nil,
                                            session: session,
                                            onTapMedia: { url, isVideo in
                                                openMedia(url: url, isVideo: isVideo, message: msg)
                                            },
                                            onJumpToQuote: { serverId, createTime, fallback in
                                                jumpToQuote(serverId: serverId, createTime: createTime, fallback: fallback, from: msg)
                                            }
                                        )
                                        .id(msg.id)
                                    }
                                }
                            }
                            .padding(.horizontal, 18)
                            .padding(.vertical, 12)
                        }
                        .onChange(of: pendingScrollId) { targetId in
                            guard let targetId else { return }
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(targetId, anchor: .center)
                            }
                            pendingScrollId = nil
                        }
                    }
                }
            }
        }
        .navigationTitle(session.title)
        .navigationSubtitle(session.messageCount > 0 ? "\(session.messageCount) 条消息" : session.username)
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showSearch = true
                } label: {
                    Label("搜索聊天记录", systemImage: "magnifyingglass")
                }
                .help("在当前会话中搜索 (⌘⇧F)")
                .keyboardShortcut("f", modifiers: [.command, .shift])

                Button {
                    showMediaGrid = true
                } label: {
                    Label("媒体库", systemImage: "photo.on.rectangle")
                }
                .help("查看图片和视频")

                Button {
                    showProfile = true
                } label: {
                    Label(session.username.hasSuffix("@chatroom") ? "群聊信息" : "联系人资料", systemImage: session.username.hasSuffix("@chatroom") ? "person.3" : "info.circle")
                }
                .help(session.username.hasSuffix("@chatroom") ? "查看群成员与群聊信息" : "查看联系人资料")
            }
        }
        .sheet(isPresented: $showSearch) {
            InChatSearchSheet(session: session, initialKeyword: initialSearchKeyword ?? "") { targetMsg in
                showSearch = false
                jumpToMessage(targetMsg)
            }
            .environmentObject(db)
        }
        .sheet(isPresented: $showMediaGrid) {
            SessionMediaGridView(session: session)
                .environmentObject(db)
        }
        .sheet(isPresented: $showProfile) {
            ContactProfileView(
                session: session,
                onOpenSearch: {
                    showProfile = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        showSearch = true
                    }
                },
                onOpenMedia: {
                    showProfile = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        showMediaGrid = true
                    }
                },
                onOpenSession: { target in
                    showProfile = false
                    onOpenSession?(target)
                }
            )
            .environmentObject(db)
        }
        .onAppear {
            loadInitial()
        }
        .onChange(of: session.id) { _ in
            VoiceAudioManager.shared.stop()
            loadInitial()
        }
    }

    private func loadInitial() {
        isLoading = true
        highlightedId = nil
        messages = []
        groupSenderNames = [:]
        groupSenderAvatars = [:]
        hasMoreOlder = true
        if session.username.hasSuffix("@chatroom") {
            db.fetchGroupSenderNames(for: session) { map in
                self.groupSenderNames = map
            }
            db.fetchGroupSenderAvatars(for: session) { map in
                self.groupSenderAvatars = map
            }
        }

        if let target = initialJumpMessage {
            db.fetchMessagesAround(target, for: session, radius: 35) { rows, older, _ in
                self.messages = rows
                self.hasMoreOlder = older
                self.isLoading = false
                self.highlightedId = target.id
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    self.pendingScrollId = target.id
                }
            }
            return
        }

        db.fetchMessages(for: session, limit: pageSize) { rows in
            self.messages = rows
            self.hasMoreOlder = rows.count >= pageSize
            self.isLoading = false
            if let last = rows.last {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    self.pendingScrollId = last.id
                }
            }
            if let kw = initialSearchKeyword, !kw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.showSearch = true
            }
        }
    }

    private func loadOlder() {
        guard !isLoadingOlder, let first = messages.first else { return }
        isLoadingOlder = true
        let anchorId = first.id
        db.fetchMessages(
            for: session,
            limit: pageSize,
            beforeCreateTime: first.createTime,
            beforeLocalId: first.localId
        ) { older in
            self.isLoadingOlder = false
            if older.isEmpty {
                self.hasMoreOlder = false
                return
            }
            self.hasMoreOlder = older.count >= pageSize
            let existingIds = Set(self.messages.map(\.id))
            let filtered = older.filter { !existingIds.contains($0.id) }
            self.messages = filtered + self.messages
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                self.pendingScrollId = anchorId
            }
        }
    }

    private func jumpToMessage(_ target: ChatMessage) {
        if messages.contains(where: { $0.id == target.id }) {
            highlightedId = target.id
            pendingScrollId = target.id
            return
        }
        isLoading = true
        db.fetchMessagesAround(target, for: session, radius: 35) { rows, older, _ in
            self.messages = rows
            self.hasMoreOlder = older
            self.isLoading = false
            self.highlightedId = target.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                self.pendingScrollId = target.id
            }
        }
    }

    private func jumpToQuote(serverId: String?, createTime: Int64?, fallback: String?, from msg: ChatMessage) {
        db.fetchQuotedTarget(
            for: session,
            serverId: serverId,
            createTime: createTime,
            fallbackText: fallback,
            beforeCreateTime: msg.createTime,
            excludeLocalId: msg.localId
        ) { target in
            if let target {
                self.jumpToMessage(target)
            }
        }
    }

    private func openMedia(url: URL, isVideo: Bool, message: ChatMessage) {
        let targetPath = url.standardizedFileURL.path
        let single = MediaItem(localId: message.localId, serverId: message.serverId, createTime: message.createTime, isVideo: isVideo, url: url)
        MediaPreviewWindowController.shared.show(items: [single], initialIndex: 0)
        db.fetchAllMedia(for: session) { all in
            guard !all.isEmpty else { return }
            let matchedIndex =
                all.firstIndex(where: { $0.url.standardizedFileURL.path == targetPath }) ??
                (!message.serverId.isEmpty ? all.firstIndex(where: { $0.serverId == message.serverId }) : nil) ??
                all.firstIndex(where: { $0.localId == message.localId && $0.isVideo == isVideo })
            if let idx = matchedIndex {
                MediaPreviewWindowController.shared.updateItems(all, currentIndex: idx)
            }
        }
    }

    private func shouldShowTimestamp(at idx: Int) -> Bool {
        if idx == 0 { return true }
        let prev = messages[idx - 1].createTime
        let curr = messages[idx].createTime
        return abs(curr - prev) > 300
    }
}

// MARK: - Timestamp & System Message Rows

private struct TimestampPill: View {
    let timestamp: Int64

    private static let formatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    var body: some View {
        Text(Self.formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp))))
            .font(.caption2.weight(.medium))
            .foregroundColor(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 3)
            .foxGlassCapsule()
            .padding(.vertical, 4)
    }
}

private struct SystemMessageRow: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.caption)
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 4)
            .foxGlassRounded(cornerRadius: 8)
            .padding(.vertical, 2)
    }
}

// MARK: - Message Bubble Row

private struct MessageBubbleRow: View {
    let message: ChatMessage
    let isGroupChat: Bool
    let fontScale: Double
    let myBubbleColor: Color
    let myBubbleTextColor: Color
    let isHighlighted: Bool
    var senderName: String? = nil
    var senderAvatarPath: String? = nil
    let session: ChatSession
    let onTapMedia: (URL, Bool) -> Void
    let onJumpToQuote: (String?, Int64?, String?) -> Void

    @EnvironmentObject private var db: DatabaseManager
    @ObservedObject private var audio = VoiceAudioManager.shared

    @AppStorage("foxmemory.bgColor") private var bgColorHex: String = "default"
    @AppStorage("foxmemory.textColor") private var textColorHex: String = "auto"

    private var bubbleBg: Color {
        if message.isFromMe {
            return myBubbleColor
        }
        return Color(nsColor: .controlBackgroundColor)
    }

    private var textFg: Color {
        if message.isFromMe {
            return myBubbleTextColor
        }
        return ThemePalette.primaryTextColor(for: textColorHex, bgHex: bgColorHex)
    }

    private var mediaURL: URL? {
        db.resolveMediaURL(relativePath: message.mediaPath)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            if message.isFromMe {
                Spacer(minLength: 80)
                bubbleContent
            } else {
                AvatarCircle(
                    text: session.avatarText,
                    seed: isGroupChat ? "\(message.realSenderId)" : session.username,
                    size: 32,
                    avatarURL: db.resolveMediaURL(relativePath: isGroupChat ? senderAvatarPath : session.avatarPath)
                )
                VStack(alignment: .leading, spacing: 3) {
                    if isGroupChat, let name = senderName?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
                        Text(name)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .padding(.leading, 2)
                    }
                    bubbleContent
                }
                Spacer(minLength: 80)
            }
        }
        .padding(.vertical, 2)
        .padding(.horizontal, 6)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isHighlighted ? Color.accentColor.opacity(0.18) : Color.clear)
        )
        .contextMenu {
            Button("复制文本") {
                let pb = NSPasteboard.general
                pb.clearContents()
                pb.setString(WeChatEmojiMapper.replace(in: message.content), forType: .string)
            }
            if let url = mediaURL {
                Button("另存媒体文件...") {
                    MediaSaver.saveFile(url: url)
                }
                if !VaultManager.isEncryptedFile(url) {
                    Button("在访达中显示") {
                        MediaSaver.revealInFinder(url: url)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var bubbleContent: some View {
        switch message.kind {
        case .image:
            if let url = mediaURL {
                Button {
                    onTapMedia(url, false)
                } label: {
                    if url.lastPathComponent.lowercased().contains(".gif") {
                        AnimatedGIFImageView(url: url)
                            .frame(maxWidth: 260, maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    } else {
                        AsyncThumbnailImage(url: url, maxPixelSize: 520, contentMode: .fit)
                            .frame(maxWidth: 260, maxHeight: 260)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .buttonStyle(.plain)
            } else {
                fallbackText("[图片未找到]")
            }

        case .video:
            if let url = mediaURL {
                Button {
                    onTapMedia(url, true)
                } label: {
                    VideoThumbnailView(url: url, size: CGSize(width: 240, height: 160))
                }
                .buttonStyle(.plain)
            } else {
                fallbackText("[视频未找到]")
            }

        case .emoji:
            if let url = mediaURL {
                Button {
                    onTapMedia(url, false)
                } label: {
                    if url.lastPathComponent.lowercased().contains(".gif") {
                        AnimatedGIFImageView(url: url)
                            .frame(width: 120, height: 120)
                    } else {
                        AsyncThumbnailImage(url: url, maxPixelSize: 280, contentMode: .fit)
                            .frame(width: 120, height: 120)
                    }
                }
                .buttonStyle(.plain)
            } else {
                fallbackText("[动画表情]")
            }

        case .voice:
            MacVoiceBubbleWithTranscript(
                mediaURL: mediaURL,
                rawContent: message.content,
                isFromMe: message.isFromMe,
                fontScale: fontScale,
                textFg: textFg,
                bubbleBg: bubbleBg,
                audio: audio
            )

        default:
            if message.localType == 25769803825 || (message.mediaKind ?? "").lowercased() == "file" {
                fileCardBubble()
            } else {
                specialCard(SpecialMessageParser.parse(message.content, localType: message.localType))
            }
        }
    }

    private func fallbackText(_ str: String) -> some View {
        Text(str)
            .font(.system(size: 14.5 * fontScale))
            .foregroundColor(textFg)
            .textSelection(.enabled)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(bubbleBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.primary.opacity(message.isFromMe ? 0.0 : 0.08), lineWidth: 0.7)
            )
    }

    @ViewBuilder
    private func fileCardBubble() -> some View {
        let lines = message.content
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let fileName = lines.first ?? mediaURL?.lastPathComponent ?? "[文件]"
        let sizeText = lines.count >= 2 ? lines[1] : ""
        let ext = ((fileName as NSString).pathExtension).lowercased()
        let badgeLabel = ext.isEmpty ? "FILE" : String(ext.prefix(5)).uppercased()
        let cardContent = HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.14))
                    .frame(width: 40, height: 40)
                Text(badgeLabel)
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundColor(.accentColor)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(fileName)
                    .font(.system(size: 13.5 * fontScale, weight: .medium))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                if !sizeText.isEmpty {
                    Text(sizeText)
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(10)
        .frame(minWidth: 210, maxWidth: 300, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 0.7))

        if let url = mediaURL {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                cardContent
            }
            .buttonStyle(.plain)
            .help("点击打开文件")
        } else {
            cardContent
        }
    }

    @ViewBuilder
    private func specialCard(_ parsed: ParsedSpecialMessage) -> some View {
        switch parsed {
        case .quote(let q):
            VStack(alignment: .leading, spacing: 6) {
                Text(WeChatEmojiMapper.replace(in: q.replyText))
                    .font(.system(size: 14.5 * fontScale))
                    .foregroundColor(textFg)
                    .textSelection(.enabled)
                Button {
                    onJumpToQuote(q.refServerId, q.refCreateTime, q.quotedText)
                } label: {
                    HStack(alignment: .top, spacing: 6) {
                        Rectangle()
                            .fill(textFg.opacity(0.45))
                            .frame(width: 2)
                        Text(WeChatEmojiMapper.replace(in: q.quotedText))
                            .font(.caption)
                            .foregroundColor(textFg.opacity(0.75))
                            .lineLimit(3)
                    }
                    .padding(.vertical, 4)
                    .padding(.horizontal, 6)
                    .background(Color.black.opacity(message.isFromMe ? 0.14 : 0.05), in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(bubbleBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))

        case .location(let loc):
            HStack(spacing: 10) {
                Image(systemName: "mappin.circle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text(loc.displayTitle)
                        .font(.system(size: 13.5 * fontScale, weight: .semibold))
                    if let addr = loc.address, !addr.isEmpty {
                        Text(addr)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                    if let mapURL = loc.appleMapsWebURL {
                        Link(destination: mapURL) {
                            Label("在地图中查看", systemImage: "map")
                                .font(.caption2)
                        }
                    }
                }
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 0.7))

        case .transfer(let tr):
            HStack(spacing: 10) {
                Image(systemName: "yensign.circle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.white)
                VStack(alignment: .leading, spacing: 2) {
                    Text((tr.amount?.isEmpty == false ? tr.amount! : tr.title))
                        .font(.system(size: 14 * fontScale, weight: .semibold))
                        .foregroundColor(.white)
                    if !tr.subtitle.isEmpty {
                        Text(tr.subtitle)
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.88))
                    }
                }
            }
            .padding(10)
            .frame(minWidth: 190, alignment: .leading)
            .background(Color.orange, in: RoundedRectangle(cornerRadius: 10))

        case .redPacket(let packet):
            HStack(spacing: 10) {
                ZStack {
                    Circle()
                        .fill(Color(red: 0.88, green: 0.35, blue: 0.28))
                        .frame(width: 30, height: 30)
                    Text("🧧")
                        .font(.system(size: 15))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(packet.title)
                        .font(.system(size: 14 * fontScale, weight: .semibold))
                        .foregroundColor(.primary)
                    if !packet.subtitle.isEmpty {
                        Text(packet.subtitle)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .lineLimit(2)
                    }
                }
            }
            .padding(10)
            .frame(minWidth: 190, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(red: 0.88, green: 0.35, blue: 0.28).opacity(0.32), lineWidth: 0.8))

        case .voip(let v):
            HStack(spacing: 6) {
                Image(systemName: v.isVideo ? "video.fill" : "phone.fill")
                    .font(.caption)
                Text(v.displayText)
                    .font(.system(size: 13.5 * fontScale))
            }
            .foregroundColor(textFg)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(bubbleBg, in: RoundedRectangle(cornerRadius: 12))

        case .linkCard(let l):
            VStack(alignment: .leading, spacing: 4) {
                Text(l.title.isEmpty ? l.hostLabel : l.title)
                    .font(.system(size: 13.5 * fontScale, weight: .semibold))
                    .foregroundColor(.primary)
                    .lineLimit(2)
                if !l.details.isEmpty {
                    Text(l.details)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(2)
                }
                Link(destination: l.url) {
                    Label(l.hostLabel.isEmpty ? "在浏览器打开" : l.hostLabel, systemImage: "safari")
                        .font(.caption2)
                }
            }
            .padding(10)
            .frame(maxWidth: 280, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.primary.opacity(0.08), lineWidth: 0.7))

        case .cleanText(let s):
            fallbackText(WeChatEmojiMapper.replace(in: s))

        case .plain:
            fallbackText(WeChatEmojiMapper.replace(in: message.content))
        }
    }
}

// MARK: - In-Chat Search Sheet

struct InChatSearchSheet: View {
    let session: ChatSession
    @State var initialKeyword: String = ""
    let onSelectMessage: (ChatMessage) -> Void

    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss

    @State private var query: String = ""
    @State private var results: [ChatMessage] = []
    @State private var isSearching = false

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d HH:mm"
        return f
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("在「\(session.title)」中搜索")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            HStack(spacing: 8) {
                TextField("输入关键词（空格分隔多词）", text: $query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { runSearch() }
                Button("搜索") { runSearch() }
                    .buttonStyle(.borderedProminent)
                    .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
            }
            .padding(12)

            Divider()

            if isSearching {
                Spacer()
                ProgressView("正在搜索...")
                Spacer()
            } else if results.isEmpty {
                Spacer()
                Text(query.isEmpty ? "输入关键词以搜索此会话中的文字消息" : "未找到匹配消息")
                    .foregroundColor(.secondary)
                Spacer()
            } else {
                List(results) { msg in
                    Button {
                        onSelectMessage(msg)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(msg.isFromMe ? "我" : session.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundColor(msg.isFromMe ? .accentColor : .primary)
                                Spacer()
                                Text(Self.dateFormatter.string(from: msg.date))
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                            }
                            Text(SpecialMessageParser.searchPreviewText(for: msg.content, localType: msg.localType))
                                .font(.subheadline)
                                .foregroundColor(.primary)
                                .lineLimit(2)
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .frame(width: 560, height: 480)
        .onAppear {
            if !initialKeyword.isEmpty {
                query = initialKeyword
                runSearch()
            }
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        db.fetchMessages(for: session, limit: 200, searchKeyword: q) { rows in
            self.results = rows.reversed()
            self.isSearching = false
        }
    }
}

// MARK: - Contact & Group Profile View (with 5-column collapsible Group Member Grid)

struct ContactProfileView: View {
    let session: ChatSession
    let onOpenSearch: () -> Void
    let onOpenMedia: () -> Void
    var onOpenSession: ((ChatSession) -> Void)? = nil

    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss

    @State private var profile: ContactProfile?
    @State private var groupMembers: [GroupMember] = []
    @State private var isLoadingMembers = false
    @State private var expandAllMembers = false
    @State private var selectedMember: GroupMember?
    @State private var copiedId = false

    private let maxCollapsedMembers = 20 // 4 rows x 5 columns

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy/M/d"
        return f
    }()

    private var isGroup: Bool {
        session.username.hasSuffix("@chatroom")
    }

    private var displayedMembers: [GroupMember] {
        if expandAllMembers || groupMembers.count <= maxCollapsedMembers {
            return groupMembers
        }
        return Array(groupMembers.prefix(maxCollapsedMembers))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isGroup ? "群聊信息" : "联系人资料")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.bar)

            Divider()

            ScrollView {
                VStack(spacing: 18) {
                    // Header
                    VStack(spacing: 8) {
                        AvatarCircle(
                            text: session.avatarText,
                            seed: session.username,
                            size: 68,
                            avatarURL: db.resolveMediaURL(relativePath: session.avatarPath)
                        )
                        Text(profile?.displayName ?? session.title)
                            .font(.title3.weight(.semibold))
                        HStack(spacing: 6) {
                            Text(session.username)
                                .font(.caption.monospaced())
                                .foregroundColor(.secondary)
                            Button {
                                let pb = NSPasteboard.general
                                pb.clearContents()
                                pb.setString(session.username, forType: .string)
                                copiedId = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copiedId = false }
                            } label: {
                                Image(systemName: copiedId ? "checkmark" : "doc.on.doc")
                                    .font(.caption2)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                    .padding(.top, 10)

                    // Group member grid
                    if isGroup {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("群成员（\(groupMembers.count)）")
                                    .font(.subheadline.weight(.semibold))
                                Spacer()
                                if isLoadingMembers {
                                    ProgressView().scaleEffect(0.7)
                                }
                            }

                            if !groupMembers.isEmpty {
                                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 12) {
                                    ForEach(displayedMembers) { member in
                                        Button {
                                            handleMemberTap(member)
                                        } label: {
                                            VStack(spacing: 4) {
                                                AvatarCircle(
                                                    text: member.avatarText,
                                                    seed: member.username,
                                                    size: 44,
                                                    avatarURL: db.resolveMediaURL(relativePath: member.avatarPath)
                                                )
                                                Text(member.displayName)
                                                    .font(.caption2)
                                                    .foregroundColor(.primary)
                                                    .lineLimit(1)
                                            }
                                            .frame(maxWidth: .infinity)
                                        }
                                        .buttonStyle(.plain)
                                        .help("\(member.displayName) · 发言 \(member.messageCount) 条")
                                    }
                                }

                                if groupMembers.count > maxCollapsedMembers {
                                    Button {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            expandAllMembers.toggle()
                                        }
                                    } label: {
                                        HStack(spacing: 4) {
                                            Text(expandAllMembers ? "收起" : "展开全部 \(groupMembers.count) 位成员")
                                            Image(systemName: expandAllMembers ? "chevron.up" : "chevron.down")
                                        }
                                        .font(.caption.weight(.medium))
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 6)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                        .padding(14)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    }

                    // Quick actions
                    HStack(spacing: 12) {
                        Button(action: onOpenSearch) {
                            Label("搜索记录", systemImage: "magnifyingglass")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button(action: onOpenMedia) {
                            Label("查看媒体", systemImage: "photo.on.rectangle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    // Stats
                    if let p = profile {
                        VStack(spacing: 0) {
                            ProfileStatRow(label: "总消息数", value: "\(p.totalMessages) 条")
                            Divider()
                            ProfileStatRow(label: "文字 / 图片 / 视频 / 语音", value: "\(p.textCount) / \(p.imageCount) / \(p.videoCount) / \(p.voiceCount)")
                            if let first = p.firstDate, let last = p.lastDate {
                                Divider()
                                ProfileStatRow(label: "时间跨度", value: "\(Self.dateFormatter.string(from: first)) – \(Self.dateFormatter.string(from: last))")
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
                .padding(18)
            }
        }
        .frame(width: 480, height: isGroup ? 580 : 460)
        .onAppear {
            db.fetchContactProfile(for: session) { p in
                self.profile = p
            }
            if isGroup {
                isLoadingMembers = true
                db.fetchGroupMembers(for: session) { members in
                    self.groupMembers = members
                    self.isLoadingMembers = false
                }
            }
        }
        .sheet(item: $selectedMember) { member in
            MemberProfileView(member: member, groupTitle: session.title)
                .environmentObject(db)
        }
    }

    private func handleMemberTap(_ member: GroupMember) {
        if let target = db.sessions.first(where: { !$0.username.hasSuffix("@chatroom") && $0.username == member.username }) {
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                onOpenSession?(target)
            }
        } else {
            selectedMember = member
        }
    }
}

private struct ProfileStatRow: View {
    let label: String
    let value: String
    var body: some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)
            Spacer()
            Text(value)
                .font(.caption.weight(.medium).monospacedDigit())
        }
        .padding(.vertical, 8)
    }
}

private struct MemberProfileView: View {
    let member: GroupMember
    let groupTitle: String
    @EnvironmentObject private var db: DatabaseManager
    @Environment(\.dismiss) private var dismiss
    @State private var copied = false

    var body: some View {
        VStack(spacing: 14) {
            AvatarCircle(
                text: member.avatarText,
                seed: member.username,
                size: 72,
                avatarURL: db.resolveMediaURL(relativePath: member.avatarPath)
            )
            HStack(spacing: 6) {
                Text(member.displayName)
                    .font(.title3.weight(.semibold))
                Text(member.isMe ? "本人" : "非好友")
                    .font(.caption2.weight(.medium))
                    .foregroundColor(member.isMe ? .accentColor : .secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background((member.isMe ? Color.accentColor : Color.secondary).opacity(0.14), in: Capsule())
            }

            VStack(spacing: 0) {
                HStack {
                    Text("微信 ID")
                        .font(.caption)
                        .foregroundColor(.secondary)
                    Spacer()
                    Text(member.username)
                        .font(.caption.monospaced())
                    Button {
                        let pb = NSPasteboard.general
                        pb.clearContents()
                        pb.setString(member.username, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.borderless)
                }
                .padding(.vertical, 8)
                Divider()
                ProfileStatRow(label: "群内发言", value: "\(member.messageCount) 条")
                Divider()
                ProfileStatRow(label: "来源群聊", value: groupTitle)
            }
            .padding(.horizontal, 12)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))

            Button("关闭") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .padding(.top, 4)
        }
        .padding(22)
        .frame(width: 360)
    }
}


private struct MacVoiceBubbleWithTranscript: View {
    let mediaURL: URL?
    let rawContent: String
    let isFromMe: Bool
    let fontScale: Double
    let textFg: Color
    let bubbleBg: Color
    @ObservedObject var audio: VoiceAudioManager

    @State private var showTranscript = false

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
        VStack(alignment: isFromMe ? .trailing : .leading, spacing: 4) {
            HStack(spacing: 6) {
                if isFromMe { transcriptBtn }
                let playing = mediaURL.map { audio.playingPath == $0.path && audio.isPlaying } ?? false
                Button {
                    if let url = mediaURL { audio.toggle(url: url) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: playing ? "waveform" : "play.fill")
                            .font(.system(size: 13))
                        Text(mediaURL != nil ? (playing ? "播放中..." : "语音消息") : "语音文件未找到")
                            .font(.system(size: 14 * fontScale))
                    }
                    .foregroundColor(textFg)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(bubbleBg, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .disabled(mediaURL == nil)
                if !isFromMe { transcriptBtn }
            }
            if showTranscript {
                let activeASR = TimeTravelModelManager.shared.selectedASRModel?.name ?? "未选择离线 ASR 模型"
                let text = embeddedTranscript ?? "暂无微信内嵌转写文本。可在「设置 → 时间旅行 → 语音转文字模型（ASR）」配置本地转写模型（当前：\(activeASR)）。"
                Text(text)
                    .font(.system(size: 12.5 * fontScale))
                    .foregroundColor(embeddedTranscript != nil ? .primary : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: 280, alignment: .leading)
                    .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
    }

    private var transcriptBtn: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                showTranscript.toggle()
            }
        } label: {
            Text(showTranscript ? "收起" : "转文字")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
