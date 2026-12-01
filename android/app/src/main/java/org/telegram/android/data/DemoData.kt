package org.telegram.android.data

import androidx.compose.ui.graphics.Color
import org.telegram.android.theme.avatarGradientColors

/** Who a chat is with — decides the avatar and the row's title colour, as on iOS. */
enum class ChatKind { Private, Group, Channel, SavedMessages, Secret, Bot }

/** One message, mirrored after `EngineMessage` fields the bubble layout reads. */
data class Message(
    val id: Long,
    val text: String,
    val incoming: Boolean,
    val timestamp: String,
    val authorName: String? = null,
    val authorColorIndex: Int = 0,
    val outgoingRead: Boolean = false,
    val outgoingFailed: Boolean = false,
    val isService: Boolean = false,
    val isPinned: Boolean = false,
)

/** A chat list row: title, preview and the counters the row draws. */
data class ChatItem(
    val id: Long,
    val title: String,
    val preview: String,
    val date: String,
    val kind: ChatKind,
    val unreadCount: Int = 0,
    val muted: Boolean = false,
    val pinned: Boolean = false,
    val verified: Boolean = false,
    val draft: String? = null,
    val authorName: String? = null,
    val online: Boolean = false,
    val typing: Boolean = false,
    val accentColorIndex: Int = 0,
    val messages: List<Message> = emptyList(),
) {
    /** `calculateAvatarColors`: the peer id picks the gradient pair. */
    val avatarColors: Pair<Color, Color>
        get() = avatarGradientColors[(id % avatarGradientColors.size).toInt()]
}

data class CallItem(
    val id: Long,
    val title: String,
    val date: String,
    val outgoing: Boolean,
    val missed: Boolean,
    val video: Boolean,
)

/** Demo content so the ported UI can be inspected screen by screen. */
object DemoData {
    val chats: List<ChatItem> = listOf(
        ChatItem(
            id = 1,
            title = "Saved Messages",
            preview = "Note to self: port the design 1:1",
            date = "10:42",
            kind = ChatKind.SavedMessages,
            messages = listOf(
                Message(1, "Note to self: port the design 1:1", false, "10:42", outgoingRead = true),
                Message(2, "Corners, colours and insets come from PresentationTheme", true, "10:43"),
            ),
        ),
        ChatItem(
            id = 2,
            title = "Telegram",
            preview = "New update available",
            date = "10:31",
            kind = ChatKind.Channel,
            unreadCount = 2,
            verified = true,
            messages = listOf(
                Message(1, "Telegram", true, "10:31", authorName = "Telegram"),
                Message(2, "New update available", true, "10:31"),
            ),
        ),
        ChatItem(
            id = 3,
            title = "Anna Petrova",
            preview = "typing…",
            date = "09:58",
            kind = ChatKind.Private,
            unreadCount = 5,
            pinned = true,
            online = true,
            typing = true,
            messages = listOf(
                Message(1, "Привет! Ты уже посмотрел новый дизайн?", true, "09:51"),
                Message(2, "Да, выглядит точно как на iOS", false, "09:57", outgoingRead = true),
                Message(3, "Отлично, тогда продолжаем 🚀", true, "09:58"),
            ),
        ),
        ChatItem(
            id = 4,
            title = "iOS Devs",
            preview = "Mike: The bubble corners are 16pt",
            date = "09:12",
            kind = ChatKind.Group,
            unreadCount = 128,
            muted = true,
            messages = listOf(
                Message(1, "The bubble corners are 16pt", true, "09:12", authorName = "Mike", authorColorIndex = 2),
                Message(2, "And the auxiliary radius is 8pt", true, "09:13", authorName = "Kate", authorColorIndex = 4),
                Message(3, "Got it, thanks", false, "09:14", outgoingRead = true),
            ),
        ),
        ChatItem(
            id = 5,
            title = "Draft chat",
            preview = "Draft",
            date = "Yesterday",
            kind = ChatKind.Private,
            draft = "Draft: I will send the mockups",
            messages = emptyList(),
        ),
        ChatItem(
            id = 6,
            title = "Secret chat",
            preview = "Photo",
            date = "Yesterday",
            kind = ChatKind.Secret,
            messages = emptyList(),
        ),
        ChatItem(
            id = 7,
            title = "Design Team",
            preview = "You: shipped the theme",
            date = "Mon",
            kind = ChatKind.Group,
            messages = emptyList(),
        ),
        ChatItem(
            id = 8,
            title = "Pavel",
            preview = "See you tomorrow",
            date = "Mon",
            kind = ChatKind.Private,
            messages = emptyList(),
        ),
        ChatItem(
            id = 9,
            title = "Telegram Tips",
            preview = "You can pin up to 5 chats",
            date = "Sun",
            kind = ChatKind.Channel,
            verified = true,
            messages = emptyList(),
        ),
        ChatItem(
            id = 10,
            title = "News",
            preview = "3 new articles",
            date = "Sun",
            kind = ChatKind.Channel,
            unreadCount = 3,
            messages = emptyList(),
        ),
    )

    val calls: List<CallItem> = listOf(
        CallItem(1, "Anna Petrova", "10:12", outgoing = true, missed = false, video = false),
        CallItem(2, "iOS Devs", "09:40", outgoing = false, missed = true, video = true),
        CallItem(3, "Pavel", "Yesterday", outgoing = false, missed = false, video = false),
        CallItem(4, "Design Team", "Yesterday", outgoing = true, missed = true, video = false),
        CallItem(5, "Mike", "Mon", outgoing = true, missed = false, video = true),
    )

    const val currentUserName = "You"
    const val currentUserPhone = "+1 555 0100"
}
