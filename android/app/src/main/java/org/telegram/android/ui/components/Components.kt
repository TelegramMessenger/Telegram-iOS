package org.telegram.android.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.telegram.android.theme.TelegramText
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIcons

/**
 * `ChatListBadgeNode`: an 18pt-thick capsule, the number in 12pt semibold
 * (13pt when the tab bar draws it, see `TabBarBadge`).
 */
@Composable
fun UnreadBadge(
    count: Int,
    active: Boolean,
    modifier: Modifier = Modifier,
) {
    val palette = TelegramTheme.palette
    val text = if (count > 99) "99+" else count.toString()
    val background = if (active) palette.unreadActiveBackground else palette.unreadInactiveBackground
    val foreground = if (active) palette.unreadActiveText else palette.unreadInactiveText
    Box(
        modifier = modifier
            .height(18.dp)
            .clip(CircleShape)
            .background(background)
            .padding(horizontal = 5.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text = text, style = TelegramText.badge, color = foreground, maxLines = 1)
    }
}

/**
 * The tab bar's own badge, as `TabBarBadgeView` draws it: a 12pt medium white label in a
 * system-red capsule that reaches 2pt above and below the text and 4pt to its sides, and is
 * at least as wide as it is tall.
 */
@Composable
fun TabBarBadge(count: Int, modifier: Modifier = Modifier) {
    val palette = TelegramTheme.palette
    val text = if (count > 99) "99+" else count.toString()
    Box(
        modifier = modifier
            .heightIn(min = 18.dp)
            .clip(CircleShape)
            .background(palette.tabBadgeBackground)
            .padding(vertical = 2.dp, horizontal = 4.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(text = text, style = TelegramText.tabBadge, color = palette.tabBadgeText, maxLines = 1)
    }
}

/** The verified tick, from `Chat List/PeerVerifiedIconBackground`. */
@Composable
fun VerifiedBadge(modifier: Modifier = Modifier, size: Dp = 14.dp) {
    val palette = TelegramTheme.palette
    TelegramIcon(
        spec = TelegramIcons.verified,
        tint = palette.verifiedFill,
        modifier = modifier,
        size = size,
    )
}

/** A peer avatar: the iOS gradient pair for the peer id, the initial in 16/24/28pt semibold. */
@Composable
fun Avatar(
    title: String,
    colors: Pair<Color, Color>,
    diameter: Dp,
    modifier: Modifier = Modifier,
    online: Boolean = false,
) {
    val palette = TelegramTheme.palette
    Box(modifier = modifier.size(diameter)) {
        Box(
            modifier = Modifier
                .size(diameter)
                .clip(CircleShape)
                .background(Brush.linearGradient(listOf(colors.first, colors.second))),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = title.firstOrNull()?.uppercase() ?: "",
                color = Color.White,
                style = TelegramText.chatTitle.copy(fontSize = TelegramText.chatTitle.fontSize * (diameter.value / 40f)),
            )
        }
        if (online) {
            Box(
                modifier = Modifier
                    .align(Alignment.BottomEnd)
                    .size(12.dp)
                    .clip(CircleShape)
                    .background(palette.chatListBackground)
                    .padding(2.dp)
                    .clip(CircleShape)
                    .background(palette.onlineDot)
            )
        }
    }
}

/** An `ItemListSectionHeaderItem`: 13pt, upper-case, the iOS list header colour. */
@Composable
fun SectionHeader(text: String, modifier: Modifier = Modifier) {
    val palette = TelegramTheme.palette
    Text(
        text = text.uppercase(),
        style = TelegramText.listSectionHeader,
        color = palette.listSectionHeader,
        modifier = modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 6.dp),
    )
}

/** `ItemListDisclosureItem`: 16pt leading inset, 17pt title, optional detail and a disclosure arrow. */
@Composable
fun DisclosureRow(
    title: String,
    modifier: Modifier = Modifier,
    detail: String? = null,
    leading: (@Composable () -> Unit)? = null,
    onClick: () -> Unit = {},
) {
    val palette = TelegramTheme.palette
    Row(
        modifier = modifier
            .fillMaxWidth()
            .height(44.dp)
            .clickable(onClick = onClick)
            .padding(start = 16.dp, end = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (leading != null) {
            leading()
            Spacer(Modifier.width(12.dp))
        }
        Text(
            text = title,
            style = TelegramText.listTitle,
            color = palette.listItemPrimary,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (detail != null) {
            Text(text = detail, style = TelegramText.listDetail, color = palette.listItemSecondary)
            Spacer(Modifier.width(6.dp))
        }
        TelegramIcon(
            spec = TelegramIcons.chevron,
            tint = palette.listDisclosureArrow,
            size = 14.dp,
        )
    }
}

/** The 1px separator an `ItemList` row draws, inset to the row's content. */
@Composable
fun ListSeparator(modifier: Modifier = Modifier, startInset: Dp = 16.dp) {
    val palette = TelegramTheme.palette
    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = startInset)
            .height(0.5.dp)
            .background(palette.listItemSeparator)
    )
}

/** The empty space a grouped list keeps above its first block. */
@Composable
fun GroupedGap(height: Dp = 32.dp) {
    Spacer(Modifier.height(height))
}
