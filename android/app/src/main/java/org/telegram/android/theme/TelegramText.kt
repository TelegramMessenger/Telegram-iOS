package org.telegram.android.theme

import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.sp

/**
 * Font sizes copied from the iOS sources:
 * - ChatListItem.swift: title semibold(17 * 16/17), text regular(15), date regular(14)
 * - ItemListDisclosureItem.swift: title regular(itemListBaseFontSize = 17), detail regular(15)
 * - TabBarNode.swift: tab title medium(10), badge regular(13)
 * - NavigationBar: title semibold(17)
 */
object TelegramText {
    val navTitle = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Default)
    val navButton = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val navButtonBold = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Default)

    val chatTitle = TextStyle(fontSize = 16.sp, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Default)
    val chatMessage = TextStyle(fontSize = 15.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val chatDate = TextStyle(fontSize = 14.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val badge = TextStyle(fontSize = 12.sp, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Default)
    val tabTitle = TextStyle(fontSize = 10.sp, fontWeight = FontWeight.Medium, fontFamily = FontFamily.Default)
    /**
     * `TabBarBadgeView`: a 12pt medium white label in a capsule that reaches 2pt above and
     * below it and 4pt to its sides (the legacy `TabBarNode` badge is 13pt regular).
     */
    val tabBadge = TextStyle(fontSize = 12.sp, fontWeight = FontWeight.Medium, fontFamily = FontFamily.Default)

    val listTitle = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val listDetail = TextStyle(fontSize = 15.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val listSectionHeader = TextStyle(fontSize = 13.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)

    val bubbleText = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val bubbleDate = TextStyle(fontSize = 11.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val bubbleAuthor = TextStyle(fontSize = 15.sp, fontWeight = FontWeight.SemiBold, fontFamily = FontFamily.Default)
    val serviceText = TextStyle(fontSize = 13.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val inputText = TextStyle(fontSize = 17.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
    val subtitle = TextStyle(fontSize = 14.sp, fontWeight = FontWeight.Regular, fontFamily = FontFamily.Default)
}
