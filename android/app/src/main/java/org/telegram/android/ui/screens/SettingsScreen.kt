package org.telegram.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import org.telegram.android.strings.Strings
import org.telegram.android.theme.TelegramText
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.ui.components.Avatar
import org.telegram.android.ui.components.DisclosureRow
import org.telegram.android.ui.components.SettingsIcon
import org.telegram.android.ui.components.SettingsIconColors
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIcons

/**
 * `PeerInfoScreen` in its settings mode — the account card on top, then the
 * Shortcuts and Advanced blocks. Blocks sit on the grouped background with a
 * 10pt corner radius (`itemListNeighborsGroupedInsets`).
 */
@Composable
fun SettingsScreen(
    bottomInset: Dp = 0.dp,
    onOpenSavedMessages: () -> Unit,
    onOpenContacts: () -> Unit,
    onOpenCalls: () -> Unit,
) {
    val palette = TelegramTheme.palette
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.navBackground)
            .statusBarsPadding()
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(44.dp),
            contentAlignment = Alignment.Center,
        ) {
            Text(text = Strings.settings, style = TelegramText.navTitle, color = palette.navPrimaryText)
        }
        Column(
            modifier = Modifier
                .fillMaxSize()
                .verticalScroll(rememberScrollState())
                .background(palette.listBlocksBackground)
                .padding(bottom = bottomInset)
        ) {
            AccountHeader()
            Spacer(Modifier.height(32.dp))
            SettingsBlock(
                rows = listOf(
                    SettingsRow(Strings.savedMessages, TelegramIcons.savedMessages, SettingsIconColors.blue) {
                        onOpenSavedMessages()
                    },
                    SettingsRow(Strings.recentCalls, TelegramIcons.phoneTab, SettingsIconColors.green) {
                        onOpenCalls()
                    },
                    SettingsRow(Strings.contacts, TelegramIcons.members, SettingsIconColors.violet) {
                        onOpenContacts()
                    },
                    SettingsRow(Strings.devices, TelegramIcons.devices, SettingsIconColors.orange),
                    SettingsRow(Strings.chatFolders, TelegramIcons.folder, SettingsIconColors.lightBlue),
                )
            )
            Spacer(Modifier.height(32.dp))
            SettingsBlock(
                rows = listOf(
                    SettingsRow(Strings.notificationsAndSounds, TelegramIcons.notifications, SettingsIconColors.red),
                    SettingsRow(Strings.privacyAndSecurity, TelegramIcons.privacy, SettingsIconColors.gray),
                    SettingsRow(Strings.dataAndStorage, TelegramIcons.data, SettingsIconColors.green),
                    SettingsRow(Strings.appearance, TelegramIcons.appearance, SettingsIconColors.lightBlue),
                    SettingsRow(Strings.powerSaving, TelegramIcons.powerSaving, SettingsIconColors.orange, detail = Strings.powerSavingOff),
                    SettingsRow(Strings.language, TelegramIcons.language, SettingsIconColors.purple, detail = "English"),
                )
            )
            Spacer(Modifier.height(32.dp))
            SettingsBlock(
                rows = listOf(
                    SettingsRow(Strings.premium, TelegramIcons.profile, SettingsIconColors.red),
                    SettingsRow(Strings.business, TelegramIcons.folder, SettingsIconColors.purple),
                )
            )
            Spacer(Modifier.height(32.dp))
        }
    }
}

/** The account card: a 66pt avatar, the name in 20pt semibold and the phone in 14pt secondary. */
@Composable
private fun AccountHeader() {
    val palette = TelegramTheme.palette
    val colors = org.telegram.android.data.DemoData
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(palette.listItemBlocksBackground)
            .padding(horizontal = 16.dp, vertical = 16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Avatar(
            title = colors.currentUserName,
            colors = org.telegram.android.theme.avatarGradientColors[5],
            diameter = 66.dp,
        )
        Spacer(Modifier.width(16.dp))
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = org.telegram.android.data.DemoData.currentUserName,
                style = TelegramText.listTitle.copy(fontSize = org.telegram.android.theme.TelegramText.bubbleText.fontSize),
                color = palette.listItemPrimary,
            )
            Text(
                text = org.telegram.android.data.DemoData.currentUserPhone,
                style = TelegramText.listDetail,
                color = palette.listItemSecondary,
            )
        }
        TelegramIcon(spec = TelegramIcons.chevron, tint = palette.listDisclosureArrow, size = 14.dp)
    }
}

private data class SettingsRow(
    val title: String,
    val icon: org.telegram.android.ui.icons.TelegramIconSpec,
    val color: androidx.compose.ui.graphics.Color,
    val detail: String? = null,
    val onClick: (() -> Unit)? = null,
)

@Composable
private fun SettingsBlock(rows: List<SettingsRow>) {
    val palette = TelegramTheme.palette
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(palette.listItemBlocksBackground)
    ) {
        rows.forEachIndexed { index, row ->
            DisclosureRow(
                title = row.title,
                detail = row.detail,
                leading = { SettingsIcon(spec = row.icon, color = row.color) },
                onClick = { row.onClick?.invoke() },
            )
            if (index != rows.lastIndex) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 58.dp)
                        .height(0.5.dp)
                        .background(palette.listItemSeparator)
                )
            }
        }
    }
}
