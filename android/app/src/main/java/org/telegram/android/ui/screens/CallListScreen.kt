package org.telegram.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.telegram.android.data.CallItem
import org.telegram.android.strings.Strings
import org.telegram.android.theme.TelegramText
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.ui.components.Avatar
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIcons

/**
 * `CallListController` — the Recent Calls section on the grouped background.
 * Rows are 60pt tall with a 40pt avatar, as `CallListItemNode` lays them out.
 */
@Composable
fun CallListScreen(
    calls: List<CallItem>,
    bottomInset: Dp = 0.dp,
    onBack: () -> Unit,
    onNewCall: () -> Unit,
) {
    val palette = TelegramTheme.palette
    androidx.compose.foundation.layout.Column(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.listBlocksBackground)
            .statusBarsPadding()
    ) {
        // Navigation bar: New Call on the right, Calls in the middle.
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
                Spacer(Modifier.width(1.dp))
                Text(text = Strings.calls, style = TelegramText.navTitle, color = palette.navPrimaryText)
                Text(
                    text = "New Call",
                    style = TelegramText.navButton,
                    color = palette.listItemAccent,
                    modifier = Modifier.clickable(
                        interactionSource = remember { MutableInteractionSource() },
                        indication = null,
                        onClick = onNewCall,
                    ),
                )
            }
        }
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(bottom = bottomInset),
        ) {
            item {
                Text(
                    text = Strings.recentCallsHeader,
                    style = TelegramText.listSectionHeader,
                    color = palette.listSectionHeader,
                    modifier = Modifier.padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 6.dp),
                )
            }
            items(calls, key = { it.id }) { call ->
                CallRow(call = call)
            }
        }
    }
}

@Composable
private fun CallRow(call: CallItem) {
    val palette = TelegramTheme.palette
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(60.dp)
            .padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(
            title = call.title,
            colors = org.telegram.android.theme.avatarGradientColors[(call.id % 7).toInt()],
            diameter = 40.dp,
        )
        Spacer(Modifier.width(12.dp))
        androidx.compose.foundation.layout.Column(modifier = Modifier.weight(1f)) {
            Text(
                text = call.title,
                style = TelegramText.listTitle,
                color = if (call.missed) palette.listItemDestructive else palette.listItemPrimary,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = (if (call.outgoing) "Outgoing" else "Incoming") + " · " + call.date,
                style = TelegramText.listDetail,
                color = palette.listItemSecondary,
                maxLines = 1,
            )
        }
        TelegramIcon(
            spec = if (call.video) TelegramIcons.tabCalls else TelegramIcons.phone,
            tint = if (call.missed) palette.listItemDestructive else palette.accent,
            size = 20.dp,
        )
    }
}
