package org.telegram.android.ui.navigation

import androidx.compose.animation.core.animateDpAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.asPaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBars
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import org.telegram.android.strings.Strings
import org.telegram.android.theme.TelegramText
import org.telegram.android.theme.TelegramTheme
import org.telegram.android.ui.components.TabBarBadge
import org.telegram.android.ui.icons.TelegramIcon
import org.telegram.android.ui.icons.TelegramIconSpec
import org.telegram.android.ui.icons.TelegramIcons

/**
 * The root tabs in `addRootControllers`' order: the calls tab (when enabled, which is the
 * default), then the chat list, then the settings/account tab. The chat list is selected.
 */
enum class Tab(val title: String, val icon: TelegramIconSpec) {
    Calls(Strings.calls, TelegramIcons.tabCalls),
    Chats(Strings.chats, TelegramIcons.tabChats),
    Settings(Strings.settings, TelegramIcons.tabSettings),
}

/** The icon is drawn at the asset's own 30pt canvas (`Chat List/Tabs/Icon*.imageset`). */
private val TAB_ICON_SIZE = 30.dp

/**
 * The bottom inset the floating bar needs: its distance from the bottom edge plus its
 * thickness. Content that scrolls behind it adds this as bottom padding.
 */
@Composable
fun tabBarBottomInset(): androidx.compose.ui.unit.Dp {
    val safeBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding().value
    return (TabBarLayout.floatingBottomInset(safeBottom) + TabBarLayout.SYSTEM_BAR_THICKNESS).dp
}

/**
 * The root tab bar: iOS 27's floating capsule (`TabBarComponent` + `GlassBackgroundView`).
 *
 * From `TabBarContollerNode.swift`, `TabBarComponent.swift` and `TabBarItemsLayout.swift`:
 *  - the capsule is 62pt thick with half that as its corner radius, floating at least 21pt
 *    above the bottom edge and 21pt in from the sides, and higher by however far the safe
 *    area reaches past the home affordance (`bottomSafeInset - 13`)
 *  - up to three items sit 32pt apart and the bar hugs them, centred; a fourth item makes it
 *    fill its available width (`TabBarLayout.system`, checked against UIKit's frames)
 *  - an item's icon is centred 20pt below its top, its title 7pt above the item's bottom in
 *    10pt medium (semibold when selected)
 *  - an unselected item is black on day and white at night, whatever the theme's tint
 *  - the selection is a capsule around the selected item, animated between items
 *  - the badge hangs 5pt into the icon's right edge, 2pt below the item's top
 */
@Composable
fun TelegramTabBar(
    selected: Tab,
    badges: Map<Tab, Int> = emptyMap(),
    modifier: Modifier = Modifier,
    onSelect: (Tab) -> Unit,
) {
    val palette = TelegramTheme.palette
    val tabs = Tab.entries
    val scale = LocalDensity.current.density
    val measurer = rememberTextMeasurer()

    // Every item's title width at the unselected font, which is what UIKit's layout fits.
    val titleWidths = remember(palette) {
        tabs.map { tab ->
            measurer.measure(
                text = tab.title,
                style = TelegramText.tabTitle.copy(fontWeight = FontWeight.Medium),
                maxLines = 1,
            ).size.width / scale
        }
    }
    // With no search button the bar may be as long as it likes; without a fourth item it
    // hugs its three items anyway (274pt for Chats / Calls / Settings).
    val layout = remember(titleWidths, scale) {
        TabBarLayout.system(
            fittedItemWidths = titleWidths,
            availableLength = Float.MAX_VALUE,
            hasAccessory = false,
            scale = scale,
        )
    }

    val safeBottom = WindowInsets.navigationBars.asPaddingValues().calculateBottomPadding().value
    val bottomInset = TabBarLayout.floatingBottomInset(safeBottom).dp
    val cornerRadius = (TabBarLayout.SYSTEM_BAR_THICKNESS * 0.5f).dp
    val selectedIndex = tabs.indexOf(selected)
    val selectedFrame = layout.itemFrames.getOrNull(selectedIndex)

    // The selection capsule is the selected item's frame, and slides between items.
    val pillX by animateDpAsState(
        targetValue = (selectedFrame?.x ?: 0f).dp,
        label = "tabPillX",
    )
    val pillWidth by animateDpAsState(
        targetValue = (selectedFrame?.width ?: 0f).dp,
        label = "tabPillWidth",
    )

    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = TabBarLayout.MINIMUM_PLATTER_INSET.dp, end = TabBarLayout.MINIMUM_PLATTER_INSET.dp, bottom = bottomInset),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .width(layout.width.dp)
                .height(TabBarLayout.SYSTEM_BAR_THICKNESS.dp)
                .clip(RoundedCornerShape(cornerRadius))
                .background(palette.tabBarGlassFill)
                .border(
                    width = 0.5.dp,
                    color = palette.tabBarGlassStroke,
                    shape = RoundedCornerShape(cornerRadius),
                ),
        ) {
            if (pillWidth > 0.dp) {
                Box(
                    modifier = Modifier
                        .offset(x = pillX, y = TabBarLayout.INNER_INSET.dp)
                        .width(pillWidth)
                        .height(TabBarLayout.SYSTEM_ITEM_THICKNESS.dp)
                        .clip(CircleShape)
                        .background(palette.tabBarSelectionFill),
                )
            }
            tabs.forEachIndexed { index, tab ->
                val frame = layout.itemFrames.getOrNull(index) ?: return@forEachIndexed
                TabBarItem(
                    tab = tab,
                    isSelected = index == selectedIndex,
                    badge = badges[tab] ?: 0,
                    width = frame.width.dp,
                    height = frame.height.dp,
                    modifier = Modifier.offset(x = frame.x.dp, y = frame.y.dp),
                    onClick = { onSelect(tab) },
                )
            }
        }
    }
}

@Composable
private fun TabBarItem(
    tab: Tab,
    isSelected: Boolean,
    badge: Int,
    width: androidx.compose.ui.unit.Dp,
    height: androidx.compose.ui.unit.Dp,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val palette = TelegramTheme.palette
    // `tabBarUnselectedItemColor`: UIKit's labelColor, black on day and white at night.
    val unselected = if (palette.isDark) Color.White else Color.Black
    val tint = if (isSelected) palette.tabSelectedIcon else unselected
    val titleColor = if (isSelected) palette.tabSelectedText else palette.tabText

    Box(
        modifier = modifier
            .width(width)
            .height(height)
            .clickable(
                interactionSource = remember { MutableInteractionSource() },
                indication = null,
                onClick = onClick,
            ),
        contentAlignment = Alignment.TopCenter,
    ) {
        // The icon is centred 20pt below the item's top: a 30pt icon starts 5pt down.
        Box(
            modifier = Modifier
                .offset(y = TabBarLayout.SYSTEM_ICON_CENTER_Y.dp - TAB_ICON_SIZE / 2)
                .width(TAB_ICON_SIZE)
                .height(TAB_ICON_SIZE),
        ) {
            TelegramIcon(
                spec = tab.icon,
                tint = tint,
                size = TAB_ICON_SIZE,
                modifier = Modifier.align(Alignment.Center),
            )
            if (badge > 0) {
                // 5pt into the icon's right edge, 2pt below the item's top.
                TabBarBadge(
                    count = badge,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = -5.dp, y = 2.dp - (TabBarLayout.SYSTEM_ICON_CENTER_Y.dp - TAB_ICON_SIZE / 2)),
                )
            }
        }
        Text(
            text = tab.title,
            style = TelegramText.tabTitle.copy(
                fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
            ),
            color = titleColor,
            maxLines = 1,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .offset(y = -TabBarLayout.SYSTEM_TITLE_BOTTOM_INSET.dp),
        )
    }
}
