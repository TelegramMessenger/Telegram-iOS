package org.telegram.android.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import org.telegram.android.strings.Strings
import org.telegram.android.theme.TelegramText
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.ui.components.Avatar
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIcons

/** `ContactsController` — the alphabetical section header and 44pt contact rows. */
@Composable
fun ContactsScreen(onBack: () -> Unit) {
    val palette = TelegramTheme.palette
    val contacts = listOf(
        "Alice Smith", "Anna Petrova", "Ben Carter", "Chris Doyle",
        "Daria Ivanova", "Elena Sokolova", "Ivan Petrov", "Kate Miller",
        "Mike Brown", "Pavel Orlov", "Sofia Rossi", "Tom White",
    )
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(palette.listPlainBackground)
            .statusBarsPadding()
    ) {
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(44.dp)
                .background(palette.navBackground)
        ) {
            Row(
                modifier = Modifier.fillMaxSize().padding(horizontal = 8.dp),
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
                    Text(text = Strings.settings, style = TelegramText.navButton, color = palette.accent)
                }
                Spacer(Modifier.weight(1f))
                Text(text = Strings.contacts, style = TelegramText.navTitle, color = palette.navPrimaryText)
                Spacer(Modifier.weight(1f))
                Spacer(Modifier.width(76.dp))
            }
        }
        LazyColumn(modifier = Modifier.fillMaxSize()) {
            item {
                Text(
                    text = "A",
                    style = TelegramText.listSectionHeader,
                    color = palette.listSectionHeader,
                    modifier = Modifier.padding(start = 16.dp, top = 16.dp, bottom = 6.dp),
                )
            }
            items(contacts) { name ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(64.dp)
                        .padding(horizontal = 16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Avatar(
                        title = name,
                        colors = org.telegram.android.theme.avatarGradientColors[
                            (name.hashCode().let { if (it < 0) -it else it } % 7)
                        ],
                        diameter = 40.dp,
                    )
                    Spacer(Modifier.width(12.dp))
                    Text(text = name, style = TelegramText.listTitle, color = palette.listItemPrimary)
                }
            }
        }
    }
}
