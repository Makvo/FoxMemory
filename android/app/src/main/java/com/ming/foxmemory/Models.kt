package com.ming.foxmemory

import java.io.File

enum class MessageKind {
    TEXT, IMAGE, VOICE, VIDEO, EMOJI, SYSTEM, OTHER
}

data class LocalAccount(
    val id: String,
    val name: String,
    val createdAt: Long = System.currentTimeMillis()
) {
    val isDefault: Boolean get() = id == "default"
}

enum class SessionSortOption(val key: String, val label: String) {
    TIME_DESC("time_desc", "时间：从新到旧"),
    TIME_ASC("time_asc", "时间：从旧到新"),
    COUNT_DESC("count_desc", "条目：从多到少"),
    COUNT_ASC("count_asc", "条目：从少到多"),
    SIZE_DESC("size_desc", "存储：从大到小"),
    SIZE_ASC("size_asc", "存储：从小到大");

    val isStorageSort: Boolean
        get() = this == SIZE_DESC || this == SIZE_ASC

    companion object {
        fun fromKey(key: String?): SessionSortOption =
            values().firstOrNull { it.key == key } ?: TIME_DESC

        fun formatBytes(bytes: Long): String {
            if (bytes <= 0L) return "0 B"
            val kb = bytes / 1024.0
            if (kb < 1024.0) return String.format(java.util.Locale.US, "%.0f KB", kb)
            val mb = kb / 1024.0
            if (mb < 1024.0) return String.format(java.util.Locale.US, "%.1f MB", mb)
            val gb = mb / 1024.0
            return String.format(java.util.Locale.US, "%.2f GB", gb)
        }
    }
}

data class ChatSession(
    val username: String,
    val title: String,
    val tableName: String,
    val chatNameId: Long,
    val messageCount: Int,
    val lastTimestamp: Long,
    val lastPreview: String,
    val storageBytes: Long = 0L,
    val avatarPath: String? = null
) {
    val avatarText: String
        get() = title.trim().firstOrNull()?.toString()?.uppercase() ?: "?"
}

data class ChatMessage(
    val localId: Long,
    val serverId: Long,
    val createTime: Long,
    val sortSeq: Long,
    val localType: Long,
    val isFromMe: Boolean,
    val content: String,
    val mediaPath: String? = null,
    val mediaKind: String? = null
) {
    val kind: MessageKind
        get() = when (localType) {
            1L -> MessageKind.TEXT
            3L -> MessageKind.IMAGE
            34L -> MessageKind.VOICE
            43L -> MessageKind.VIDEO
            47L -> MessageKind.EMOJI
            10000L -> MessageKind.SYSTEM
            else -> MessageKind.OTHER
        }

    val isEmojiSticker: Boolean
        get() {
            if (kind == MessageKind.EMOJI) return true
            val k = mediaKind?.lowercase() ?: ""
            if (k in setOf("emoji", "wxgf_emoji", "sticker", "emoticon", "expression")) return true
            val p = mediaPath?.lowercase() ?: ""
            return p.contains(".wxgf.") ||
                p.contains("/emoji/") || p.contains("/emojis/") ||
                p.contains("/sticker/") || p.contains("/stickers/") ||
                p.contains("/emoticon/") || p.contains("/emoticons/") ||
                p.contains("/expression/") || p.contains("/expressions/")
        }

    val id: String get() = "${localId}_${serverId}_${createTime}"
}

data class ContactProfile(
    val username: String,
    val displayName: String,
    val totalMessages: Int,
    val textCount: Int,
    val imageCount: Int,
    val videoCount: Int,
    val voiceCount: Int
)

data class GroupMember(
    val username: String,
    val displayName: String,
    val avatarPath: String? = null,
    val messageCount: Int = 0,
    val isMe: Boolean = false
) {
    val avatarText: String
        get() = displayName.trim().firstOrNull()?.toString()?.uppercase() ?: "?"
}

data class MediaItem(
    val localId: Long,
    val serverId: Long,
    val createTime: Long,
    val isVideo: Boolean,
    val file: File
) {
    val id: String get() = "${localId}_${serverId}_${if (isVideo) "v" else "i"}"
}
