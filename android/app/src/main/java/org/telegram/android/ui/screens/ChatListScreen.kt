package org.telegram.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.telegram.android.data.ChatItem
import org.telegram.android.data.ChatKind
import org.telegram.android.strings.Strings
import org.telegram.android.theme.TelegramText
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.ui.components.Avatar
import org.telegram.android.ui.components.UnreadBadge
import org.telegram.android.ui.components.VerifiedBadge
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIcons

/**
 * `ChatListController` + `ChatListNode`.
 *
 * Metrics from ChatListItem.swift:
 *  - row height 76pt (8*2 + 1 - 21 + title 18 + 3 * text line + corrections)
 *  - avatar diameter 60pt, its left edge 16pt from the screen edge
 *  - title 16pt semibold, preview 15pt regular, date 14pt regular
 *  - separator starts at the content edge (16 + 60 + 24 = 100) and ends 16pt before the right inset
 */
@Composable
fun ChatListScreen(
    chats: List<ChatItem>,
    bottomInset: Dp = 0.dp,
    onOpenChat: (ChatItem) -> Unit,
    onCompose: () -> Unit,
    onEdit: () -> Unit,
) {
    val palette = TelegramTheme.palette
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.chatListBackground)
            .statusBarsPadding()
    ) {
        ChatListNavigationBar(onCompose = onCompose, onEdit = onEdit)
        ChatListSearchField()
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            // The rows scroll behind the floating tab bar, so its space is padding, not a gap.
            contentPadding = PaddingValues(bottom = bottomInset),
        ) {
            items(chats, key = { it.id }) { chat ->
                ChatListRow(chat = chat, onClick = { onOpenChat(chat) })
            }
        }
    }
}

/** The chat list's navigation bar: Edit on the left, the title in the middle, Compose on the right. */
@Composable
private fun ChatListNavigationBar(onCompose: () -> Unit, onEdit: () -> Unit) {
    val palette = TelegramTheme.palette
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .height(44.dp)
            .background(palette.navBackground)
    ) {
        Row(
            modifier = Modifier
                .fillMaxSize()
                .padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = Strings.edit,
                style = TelegramText.navButton,
                color = palette.listItemAccent,
                modifier = Modifier.clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = onEdit,
                ),
            )
            Text(text = Strings.chats, style = TelegramText.navTitle, color = palette.navPrimaryText)
            TelegramIcon(
                spec = TelegramIcons.compose,
                tint = palette.accent,
                size = 24.dp,
                modifier = Modifier.clickable(
                    interactionSource = remember { MutableInteractionSource() },
                    indication = null,
                    onClick = onCompose,
                ),
            )
        }
    }
}

/** `NavigationBarSearchContentNode` with the modern field style: 36pt tall, 10.5pt radius. */
@Composable
private fun ChatListSearchField() {
    val palette = TelegramTheme.palette
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(palette.navBackground)
            .padding(start = 12.dp, end = 12.dp, top = 0.dp, bottom = 8.dp)
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(36.dp)
                .clip(RoundedCornerShape(10.5.dp))
                .background(palette.searchInputFill),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.Center,
        ) {
            TelegramIcon(spec = TelegramIcons.search, tint = palette.searchIcon, size = 15.dp)
            Spacer(Modifier.width(5.dp))
            Text(text = Strings.search, style = TelegramText.listTitle, color = palette.searchPlaceholder)
        }
    }
}

/** One `ChatListItem`: avatar, title (+ verified / muted), preview, date and unread badge. */
@Composable
fun ChatListRow(chat: ChatItem, onClick: () -> Unit) {
    val palette = TelegramTheme.palette
    val background = if (chat.pinned) palette.chatListPinnedBackground else palette.chatListBackground
    Box(modifier = Modifier.fillMaxWidth().background(background)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(76.dp)
                .clickable(onClick = onClick),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Spacer(Modifier.width(16.dp))
            Avatar(
                title = chat.title,
                colors = chat.avatarColors,
                diameter = 60.dp,
                online = chat.online,
            )
            Spacer(Modifier.width(24.dp))
            Column(modifier = Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        text = chat.title,
                        style = TelegramText.chatTitle,
                        color = if (chat.kind == ChatKind.Secret) palette.chatListSecretTitle else palette.chatListTitle,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (chat.verified) {
                        Spacer(Modifier.width(3.dp))
                        VerifiedBadge()
                    }
                    if (chat.muted) {
                        Spacer(Modifier.width(3.dp))
                        TelegramIcon(spec = TelegramIcons.mute, tint = palette.chatListMute, size = 14.dp)
                    }
                    Spacer(Modifier.weight(1f))
                    Text(text = chat.date, style = TelegramText.chatDate, color = palette.chatListDate)
                }
                Spacer(Modifier.height(1.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    val previewText = when {
                        chat.draft != null -> chat.draft
                        chat.typing -> Strings.typing
                        else -> chat.preview
                    }
                    Text(
                        text = previewText,
                        style = TelegramText.chatMessage,
                        color = when {
                            chat.draft != null -> palette.chatListDraft
                            chat.typing -> palette.accent
                            else -> palette.chatListMessage
                        },
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Spacer(Modifier.width(6.dp))
                    if (chat.unreadCount > 0) {
                        UnreadBadge(count = chat.unreadCount, active = !chat.muted)
                    } else if (chat.pinned) {
                        TelegramIcon(spec = TelegramIcons.pin, tint = palette.chatListMute, size = 14.dp)
                    }
                }
            }
            Spacer(Modifier.width(16.dp))
        }
        // The separator begins at the content edge: 16 + 60 + 24 = 100pt.
        Box(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .padding(start = 100.dp, end = 16.dp)
                .fillMaxWidth()
                .height(0.5.dp)
                .background(palette.chatListItemSeparator)
        )
    }
}
