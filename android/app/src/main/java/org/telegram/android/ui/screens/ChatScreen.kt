package org.telegram.android.ui.screens

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import org.telegram.android.data.ChatItem
import org.telegram.android.data.ChatKind
import org.telegram.android.data.Message
import org.telegram.android.strings.Strings
import org.telegram.android.ui.components.MessageBubbleShape
import org.telegram.android.theme.TelegramText
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.theme.avatarGradientColors
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIcons

/**
 * `ChatController` — wallpaper, message list, input panel.
 *
 * Bubble metrics from ChatMessageItemCommon.swift (compact constants):
 *  - text bubble insets 6/11/6/11, minimum bubble 40x35
 *  - bubble corner radius 16pt, 8pt for the merged (auxiliary) corners
 *  - bubble edge inset 3pt on both sides of the screen
 *  - vertical spacing between messages 2pt
 */
@Composable
fun ChatScreen(
    chat: ChatItem,
    onBack: () -> Unit,
    onProfile: () -> Unit,
) {
    val palette = TelegramTheme.palette
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.chatWallpaper)
    ) {
        ChatNavigationBar(chat = chat, onBack = onBack, onProfile = onProfile)
        Box(modifier = Modifier.weight(1f)) {
            Canvas(modifier = Modifier.fillMaxSize()) {
                // `SoftwareGradientBackground.generatePreview` positions, 0...1 of the view.
                val positions = listOf(
                    Offset(0.80f, 0.10f), Offset(0.60f, 0.20f), Offset(0.35f, 0.25f), Offset(0.25f, 0.60f),
                    Offset(0.20f, 0.90f), Offset(0.40f, 0.80f), Offset(0.65f, 0.75f), Offset(0.75f, 0.40f),
                )
                // Four builtin wallpaper colours, spread across the swirl like iOS does.
                val colors = if (palette.isDark) {
                    listOf(Color(0xFF598BF6), Color(0xFF7A5EEF), Color(0xFFD67CFF), Color(0xFFF38B58))
                } else {
                    listOf(Color(0xFFDBDDBB), Color(0xFF6BA587), Color(0xFFD5D88D), Color(0xFF88B884))
                }
                drawRect(brush = Brush.linearGradient(colors, start = Offset.Zero, end = Offset(size.width, size.height)))
                colors.forEachIndexed { index, color ->
                    val p = positions[index % positions.size]
                    drawCircle(
                        brush = Brush.radialGradient(
                            colors = listOf(color.copy(alpha = 0.75f), Color.Transparent),
                            center = Offset(p.x * size.width, p.y * size.height),
                            radius = size.maxDimension * 0.55f,
                        ),
                        radius = size.maxDimension * 0.55f,
                        center = Offset(p.x * size.width, p.y * size.height),
                    )
                }
            }
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                item { ServiceChip(Strings.today) }
                itemsIndexed(chat.messages, key = { _, m -> m.id }) { index, message ->
                    MessageRow(
                        message = message,
                        isGroup = chat.kind == ChatKind.Group,
                        merge = mergeKind(chat.messages, index),
                    )
                }
            }
        }
        ChatInputPanel(chat = chat)
    }
}

@Composable
private fun ChatNavigationBar(chat: ChatItem, onBack: () -> Unit, onProfile: () -> Unit) {
    val palette = TelegramTheme.palette
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(palette.navBackground)
            .statusBarsPadding()
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(44.dp)
        ) {
            Row(
                modifier = Modifier
                    .fillMaxSize()
                    .padding(start = 8.dp, end = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    modifier = Modifier.clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = onBack,
                    ),
                ) {
                    TelegramIcon(spec = TelegramIcons.back, tint = palette.accent, size = 22.dp)
                    Text(text = "Chats", style = TelegramText.navButton, color = palette.accent)
                }
                Spacer(Modifier.weight(1f))
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    modifier = Modifier.clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = onProfile,
                    ),
                ) {
                    Text(text = chat.title, style = TelegramText.navTitle, color = palette.navPrimaryText, maxLines = 1)
                    Text(
                        text = if (chat.online) Strings.online else if (chat.typing) Strings.typing else "",
                        style = TelegramText.badge,
                        color = palette.accent,
                        maxLines = 1,
                    )
                }
                Spacer(Modifier.weight(1f))
                TelegramIcon(spec = TelegramIcons.phone, tint = palette.accent, size = 22.dp)
            }
        }
    }
}

/** A service message: the date chip in a 13pt caption on the black 20% plate. */
@Composable
private fun ServiceChip(text: String) {
    val palette = TelegramTheme.palette
    Box(modifier = Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Text(
            text = text,
            style = TelegramText.serviceText,
            color = palette.serviceText,
            modifier = Modifier
                .clip(RoundedCornerShape(10.dp))
                .background(palette.serviceBackground)
                .padding(horizontal = 8.dp, vertical = 3.dp),
        )
    }
}

/**
 * Which neighbours a message's bubble merges with — `MessageBubbleImageNeighbors`.
 * Consecutive messages from the same side merge, as iOS groups them.
 */
private enum class Merge { None, Above, Below, Both }

private fun mergeKind(messages: List<Message>, index: Int): Merge {
    val message = messages[index]
    if (message.isService) {
        return Merge.None
    }
    val previous = messages.getOrNull(index - 1)
    val next = messages.getOrNull(index + 1)
    val above = previous != null && !previous.isService && previous.incoming == message.incoming
    val below = next != null && !next.isService && next.incoming == message.incoming
    return when {
        above && below -> Merge.Both
        above -> Merge.Above
        below -> Merge.Below
        else -> Merge.None
    }
}

/** One bubble, with the tail corner on the side the message is on. */
@Composable
private fun MessageRow(message: Message, isGroup: Boolean, merge: Merge = Merge.None) {
    if (message.isService) {
        ServiceChip(message.text)
        return
    }
    val palette = TelegramTheme.palette
    val incoming = message.incoming
    val bubbleColor = if (incoming) palette.incomingBubble else palette.outgoingBubble
    val primary = if (incoming) palette.incomingPrimaryText else palette.outgoingPrimaryText
    val secondary = if (incoming) palette.incomingSecondaryText else palette.outgoingSecondaryText

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 3.dp),
        horizontalArrangement = if (incoming) Arrangement.Start else Arrangement.End,
        verticalAlignment = Alignment.Bottom,
    ) {
        Box(
            modifier = Modifier
                // `maximumWidthFill`: the compact layout keeps 36pt of the screen beside a bubble.
                .widthIn(max = 300.dp)
                .clip(
                    when (merge) {
                        Merge.None -> MessageBubbleShape.single(incoming)
                        Merge.Above -> MessageBubbleShape.hasAbove(incoming)
                        Merge.Below -> MessageBubbleShape.hasBelow(incoming)
                        Merge.Both -> MessageBubbleShape.hasBoth(incoming)
                    }
                )
                // The outgoing fill is a gradient on iOS dark and a solid colour on day,
                // which is why the theme carries the stops rather than a single colour.
                .background(
                    if (incoming) Brush.verticalGradient(listOf(bubbleColor, bubbleColor))
                    else Brush.verticalGradient(palette.outgoingBubbleFill)
                )
                // `ChatMessageItemLayoutConstants.compact`: text insets 6/11/6/11, and the
                // tail's 6pt column sits outside them (`contentInsets.left = 6`).
                .padding(
                    start = 11.dp + if (incoming) MessageBubbleShape.TAIL_WIDTH else 0.dp,
                    end = 11.dp + if (incoming) 0.dp else MessageBubbleShape.TAIL_WIDTH,
                    top = 6.dp,
                    bottom = 6.dp,
                )
        ) {
            Column {
                if (isGroup && incoming && message.authorName != null) {
                    Text(
                        text = message.authorName,
                        style = TelegramText.bubbleAuthor,
                        color = avatarGradientColors[message.authorColorIndex % avatarGradientColors.size].first,
                    )
                }
                Row(verticalAlignment = Alignment.Bottom) {
                    Text(
                        text = message.text,
                        style = TelegramText.bubbleText,
                        color = primary,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Spacer(Modifier.width(6.dp))
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Text(text = message.timestamp, style = TelegramText.bubbleDate, color = secondary)
                        if (!incoming) {
                            Spacer(Modifier.width(3.dp))
                            if (message.outgoingFailed) {
                                TelegramIcon(spec = TelegramIcons.info, tint = palette.badgeBackground, size = 12.dp)
                            } else {
                                TelegramIcon(
                                    spec = TelegramIcons.check,
                                    tint = if (message.outgoingRead) palette.outgoingCheck else secondary,
                                    size = 12.dp,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** `ChatInputPanel`: 8pt paddings, a 36pt field and two 30pt controls. */
@Composable
private fun ChatInputPanel(chat: ChatItem) {
    val palette = TelegramTheme.palette
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(palette.inputPanelBackground)
            .navigationBarsPadding()
            .imePadding()
    ) {
        Box(modifier = Modifier.fillMaxWidth().height(0.5.dp).background(palette.inputPanelSeparator))
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 8.dp, vertical = 6.dp),
            verticalAlignment = Alignment.Bottom,
        ) {
            TelegramIcon(spec = TelegramIcons.emoji, tint = palette.inputControl, size = 26.dp)
            Spacer(Modifier.width(8.dp))
            Box(
                modifier = Modifier
                    .weight(1f)
                    .height(36.dp)
                    .clip(RoundedCornerShape(18.dp))
                    .background(palette.inputFill)
                    .padding(horizontal = 10.dp),
                contentAlignment = Alignment.CenterStart,
            ) {
                Text(text = Strings.message, style = TelegramText.inputText, color = palette.inputPlaceholder)
            }
            Spacer(Modifier.width(8.dp))
            TelegramIcon(spec = TelegramIcons.mic, tint = palette.inputControl, size = 26.dp)
        }
    }
}
