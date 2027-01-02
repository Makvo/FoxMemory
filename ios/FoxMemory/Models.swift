import Foundation

struct ChatSession: Identifiable, Hashable {
    var id: String { username }
    let username: String
    let title: String
    let tableName: String
    let chatNameId: Int64?
    let lastTimestamp: Int64
    let lastPreview: String
    var messageCount: Int
    var avatarPath: String? = nil
    var storageBytes: Int64 = 0

    var lastDate: Date? {
        guard lastTimestamp > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(lastTimestamp))
    }

    var avatarText: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }
}

enum MessageKind: Int {
    case text = 1
    case image = 3
    case voice = 34
    case video = 43
    case emoji = 47
    case system = 10000
    case unknown = -1

    init(localType: Int) {
        self = MessageKind(rawValue: localType) ?? .unknown
    }
}

struct ChatMessage: Identifiable, Hashable {
    var id: String { "\(localId)-\(serverId)" }
    let localId: Int64
    let serverId: String
    let sortSeq: Int64
    let realSenderId: Int64
    let createTime: Int64
    let localType: Int
    let content: String
    let isFromMe: Bool
    let mediaPath: String?
    let mediaKind: String?

    var kind: MessageKind {
        MessageKind(localType: localType)
    }

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(createTime))
    }
}

struct MediaItem: Identifiable, Hashable {
    var id: String { "\(localId)-\(serverId)" }
    let localId: Int64
    let serverId: String
    let createTime: Int64
    let isVideo: Bool
    let url: URL

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(createTime))
    }
}

struct GlobalSearchHit: Identifiable, Hashable {
    var id: String { "\(session.username)-\(message.id)" }
    let session: ChatSession
    let message: ChatMessage
}

struct SessionSearchResult: Identifiable, Hashable {
    var id: String { session.id }
    let session: ChatSession
    let matchCount: Int
    let latestMatch: ChatMessage?
    let matchedName: Bool
}

struct ContactProfile {
    let username: String
    let nickName: String
    let sessionTitle: String
    let tableName: String
    let totalMessages: Int
    let textCount: Int
    let imageCount: Int
    let videoCount: Int
    let voiceCount: Int
    let firstTimestamp: Int64?
    let lastTimestamp: Int64?

    var displayName: String {
        if !nickName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return nickName
        }
        if !sessionTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return sessionTitle
        }
        return username
    }

    var isGroupChat: Bool {
        username.hasSuffix("@chatroom")
    }

    var firstDate: Date? {
        guard let ts = firstTimestamp, ts > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ts))
    }

    var lastDate: Date? {
        guard let ts = lastTimestamp, ts > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(ts))
    }
}


struct GroupMember: Identifiable, Hashable {
    var id: String { username }
    let username: String
    let displayName: String
    let avatarPath: String?
    let messageCount: Int
    let isMe: Bool

    var avatarText: String {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first else { return "?" }
        return String(first).uppercased()
    }
}

struct LocalAccount: Identifiable, Codable, Hashable {
    let id: String
    var name: String
    var createdAt: TimeInterval

    var isDefault: Bool { id == "default" }
}

enum SessionSortOption: String, CaseIterable, Identifiable {
    case timeDesc = "time_desc"
    case timeAsc = "time_asc"
    case countDesc = "count_desc"
    case countAsc = "count_asc"
    case sizeDesc = "size_desc"
    case sizeAsc = "size_asc"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .timeDesc: return "时间从新到旧"
        case .timeAsc: return "时间从旧到新"
        case .countDesc: return "聊天条目从多到少"
        case .countAsc: return "聊天条目从少到多"
        case .sizeDesc: return "占存储量从大到小"
        case .sizeAsc: return "占存储量从小到大"
        }
    }

    var isStorageSort: Bool {
        self == .sizeDesc || self == .sizeAsc
    }

    static func formatBytes(_ bytes: Int64) -> String {
        if bytes <= 0 { return "0 KB" }
        let kb = Double(bytes) / 1024.0
        if kb < 1024 {
            return String(format: "%.0f KB", max(1, kb))
        }
        let mb = kb / 1024.0
        if mb < 1024 {
            return String(format: "%.1f MB", mb)
        }
        let gb = mb / 1024.0
        return String(format: "%.2f GB", gb)
    }
}

// MARK: - 会话置顶与收藏夹持久化（独立快照存储）

final class PinnedSessionsStore: ObservableObject {
    static let shared = PinnedSessionsStore()
    private let storageKey = "foxmemory.pinnedSessions"

    @Published private(set) var pinnedUsernames: Set<String>

    private init() {
        let saved = UserDefaults.standard.stringArray(forKey: storageKey) ?? []
        self.pinnedUsernames = Set(saved)
    }

    func isPinned(_ username: String) -> Bool {
        pinnedUsernames.contains(username)
    }

    func togglePin(_ username: String) {
        if pinnedUsernames.contains(username) {
            pinnedUsernames.remove(username)
        } else {
            pinnedUsernames.insert(username)
        }
        UserDefaults.standard.set(Array(pinnedUsernames).sorted(), forKey: storageKey)
    }
}

struct FavoriteMessageSnapshot: Codable, Identifiable, Hashable {
    let id: String
    let localId: Int64
    let serverId: String
    let createTime: Int64
    let localType: Int
    let content: String
    let isFromMe: Bool
    let mediaPath: String?
    let mediaKind: String?

    var date: Date {
        Date(timeIntervalSince1970: TimeInterval(createTime))
    }

    var kind: MessageKind {
        MessageKind(localType: localType)
    }

    init(from message: ChatMessage) {
        self.id = message.id
        self.localId = message.localId
        self.serverId = message.serverId
        self.createTime = message.createTime
        self.localType = message.localType
        self.content = message.content
        self.isFromMe = message.isFromMe
        self.mediaPath = message.mediaPath
        self.mediaKind = message.mediaKind
    }
}

struct FavoriteEntry: Codable, Identifiable, Hashable {
    let id: String
    let sessionUsername: String
    let sessionTitle: String
    let savedAt: TimeInterval
    let messages: [FavoriteMessageSnapshot]

    var savedDate: Date {
        Date(timeIntervalSince1970: savedAt)
    }
}

final class FavoritesStore: ObservableObject {
    static let shared = FavoritesStore()

    @Published private(set) var entries: [FavoriteEntry] = []

    private var fileURL: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        return docs.appendingPathComponent("favorites.json")
    }

    private init() {
        load()
    }

    func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([FavoriteEntry].self, from: data) else {
            entries = []
            return
        }
        entries = decoded.sorted { $0.savedAt > $1.savedAt }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    func addMessages(session: ChatSession, messages: [ChatMessage]) {
        guard !messages.isEmpty else { return }
        let ordered = messages.sorted {
            if $0.createTime != $1.createTime { return $0.createTime < $1.createTime }
            return $0.localId < $1.localId
        }
        let snapshots = ordered.map { FavoriteMessageSnapshot(from: $0) }
        let entry = FavoriteEntry(
            id: UUID().uuidString,
            sessionUsername: session.username,
            sessionTitle: session.title,
            savedAt: Date().timeIntervalSince1970,
            messages: snapshots
        )
        entries.insert(entry, at: 0)
        save()
    }

    func removeEntry(id: String) {
        entries.removeAll { $0.id == id }
        save()
    }
}
