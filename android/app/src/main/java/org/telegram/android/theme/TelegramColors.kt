package org.telegram.android.theme

import androidx.compose.ui.graphics.Color

/**
 * 1:1 port of Telegram iOS PresentationTheme colors.
 *
 * Source of truth (iOS):
 * - submodules/TelegramPresentationData/Sources/DefaultDayPresentationTheme.swift
 * - submodules/TelegramPresentationData/Sources/DefaultDarkPresentationTheme.swift
 *
 * Do not "improve" these values — they must stay identical to iOS.
 * Light accent: 0x0088FF (defaultDayAccentColor).
 */
object TelegramColors {

    // MARK: - Day (Light)

    object Day {
        val accent = Color(0xFF0088FF)
        val startButton = Color(0xFF2CA5E0)

        // Root navigation bar / tab bar
        val navBlurredBackground = Color(0xFFF2F2F2).copy(alpha = 0.9f)
        val navOpaqueBackground = Color(0xFFF7F7F7)
        val navSeparator = Color(0xFFC8C7CC)
        val navPrimaryText = Color(0xFF000000)
        val navSecondaryText = Color(0xFF787878)
        val navControl = Color(0xFF7E8791)
        val badgeBackground = Color(0xFFFF3B30)
        val badgeText = Color(0xFFFFFFFF)

        // Tab bar
        val tabIcon = Color(0xFF959595)
        val tabSelectedIcon = accent
        val tabText = Color(0xFF000000).copy(alpha = 0.8f)
        val tabSelectedText = accent
        val tabSeparator = Color(0xFFB2B2B2)

        // The floating capsule the tab bar sits in (`GlassBackgroundView`, untinted):
        // UIColor(white: 1, alpha: 0.7) over the blur on day, 89% white over it at night.
        // `TabBarBadgeView`: UIKit's systemRed, resolved for day and night.
        val tabBadgeBackground = Color(0xFFFF383C)
        val tabBadgeText = Color(0xFFFFFFFF)
        val tabBarGlassFill = Color(0xFFFFFFFF).copy(alpha = 0.7f)
        val tabBarGlassStroke = Color(0xFFFFFFFF).copy(alpha = 0.6f)
        val tabBarSelectionFill = Color(0xFF000000).copy(alpha = 0.075f)

        // Search bar
        val searchBackground = Color(0xFFFFFFFF)
        val searchInputFill = Color(0xFF000000).copy(alpha = 0.06f)
        val searchInputText = Color(0xFF000000)
        val searchPlaceholder = Color(0xFF8E8E93)
        val searchIcon = Color(0xFF8E8E93)

        // List (Settings / Contacts)
        val listBlocksBackground = Color(0xFFEFEFF4)
        val listPlainBackground = Color(0xFFFFFFFF)
        val listItemPrimary = Color(0xFF000000)
        val listItemSecondary = Color(0xFF8E8E93)
        val listItemAccent = accent
        val listItemDestructive = Color(0xFFFF3B30)
        val listItemBlocksBackground = Color(0xFFFFFFFF)
        val listItemHighlightedBackground = Color(0xFFE5E5EA)
        val listItemSeparator = Color(0xFFC8C7CC)
        val listDisclosureArrow = Color(0xFFBAB9BE)
        val listSectionHeader = Color(0xFF6D6D72)

        // Chat list
        val chatListBackground = Color(0xFFFFFFFF)
        val chatListItemBackground = Color(0xFFFFFFFF)
        val chatListPinnedBackground = Color(0xFFF7F7F7)
        val chatListItemSeparator = Color(0xFFC8C7CC)
        val chatListItemHighlighted = Color(0xFFE5E5EA)
        val chatListTitle = Color(0xFF000000)
        val chatListSecretTitle = Color(0xFF00B12C)
        val chatListDate = Color(0xFF8E8E93)
        val chatListAuthor = Color(0xFF000000)
        val chatListMessage = Color(0xFF8E8E93)
        val chatListMessageHighlighted = Color(0xFF000000)
        val chatListDraft = Color(0xFFDD4B39)
        val chatListCheckmark = accent
        val chatListPending = Color(0xFF8E8E93)
        val chatListFailedFill = Color(0xFFFF3B30)
        val chatListMute = Color(0xFFA7A7AD)
        val unreadActiveBackground = accent
        val unreadActiveText = Color(0xFFFFFFFF)
        val unreadInactiveBackground = Color(0xFFB6B6BB)
        val unreadInactiveText = Color(0xFFFFFFFF)
        val verifiedFill = accent
        val verifiedForeground = Color(0xFFFFFFFF)
        val secretIcon = Color(0xFF00B12C)
        val onlineDot = Color(0xFF4CC91F)

        // Chat messages
        val incomingBubble = Color(0xFFFFFFFF)
        val incomingBubbleHighlighted = Color(0xFFD9F4FF)
        val incomingPrimaryText = Color(0xFF000000)
        val incomingSecondaryText = Color(0xFF77828C)
        val incomingLink = Color(0xFF004BAD)
        val incomingAccent = accent

        val outgoingBubble = Color(0xFFE1FFC7)
        val outgoingBubbleHighlighted = Color(0xFFBAFF93)
        val outgoingPrimaryText = Color(0xFF000000)
        val outgoingSecondaryText = Color(0xFF008C09).copy(alpha = 0.8f)
        val outgoingLink = Color(0xFF004BAD)
        val outgoingAccent = Color(0xFF00A700)
        val outgoingControl = Color(0xFF3FC33B)
        val outgoingCheck = Color(0xFF3FC33B)

        val serviceBackground = Color(0xFF000000).copy(alpha = 0.2f)
        val serviceText = Color(0xFFFFFFFF)
        val chatWallpaper = Color(0xFF0E1621) // default builtin wallpaper base; replaced by gradient in UI
        val inputBarBackground = Color(0xFFFFFFFF)
        val inputFieldFill = Color(0xFF000000).copy(alpha = 0.06f)
    }

    // MARK: - Dark (Night)

    object Dark {
        val accent = Color(0xFFFFFFFF)

        val navBlurredBackground = Color(0xFF1D1D1D).copy(alpha = 0.9f)
        val navOpaqueBackground = Color(0xFF1D1D1D)
        val navSeparator = Color(0xFF545458).copy(alpha = 0.55f)
        val navPrimaryText = Color(0xFFFFFFFF)
        val navSecondaryText = Color(0xFFFFFFFF).copy(alpha = 0.5f)
        val navControl = Color(0xFF767676)
        val badgeBackground = Color(0xFFFFFFFF)
        val badgeText = Color(0xFF000000)

        val tabIcon = Color(0xFFFFFFFF)
        val tabSelectedIcon = Color(0xFFFFFFFF)
        val tabText = Color(0xFFFFFFFF)
        val tabSelectedText = Color(0xFFFFFFFF)
        val tabSeparator = Color(0xFF545458).copy(alpha = 0.55f)

        val tabBadgeBackground = Color(0xFFFF4245)
        val tabBadgeText = Color(0xFFFFFFFF)
        val tabBarGlassFill = Color(0xFFE3E3E3).copy(alpha = 0.85f)
        val tabBarGlassStroke = Color(0xFFFFFFFF).copy(alpha = 0.3f)
        val tabBarSelectionFill = Color(0xFFFFFFFF).copy(alpha = 0.1f)

        val searchBackground = Color(0xFF1C1C1D)
        val searchInputFill = Color(0xFFFFFFFF).copy(alpha = 0.1f)
        val searchInputText = Color(0xFFFFFFFF)
        val searchPlaceholder = Color(0xFF8F8F8F)
        val searchIcon = Color(0xFF8F8F8F)

        val listBlocksBackground = Color(0xFF000000)
        val listPlainBackground = Color(0xFF000000)
        val listItemPrimary = Color(0xFFFFFFFF)
        val listItemSecondary = Color(0xFF98989E)
        val listItemAccent = Color(0xFFFFFFFF)
        val listItemDestructive = Color(0xFFEB5545)
        val listItemBlocksBackground = Color(0xFF1C1C1D)
        val listItemHighlightedBackground = Color(0xFF313135)
        val listItemSeparator = Color(0xFF545458).copy(alpha = 0.55f)
        val listDisclosureArrow = Color(0xFFFFFFFF).copy(alpha = 0.28f)
        val listSectionHeader = Color(0xFF8D8E93)

        val chatListBackground = Color(0xFF000000)
        val chatListItemBackground = Color(0xFF000000)
        val chatListPinnedBackground = Color(0xFF1C1C1D)
        val chatListItemSeparator = Color(0xFF545458).copy(alpha = 0.55f)
        val chatListItemHighlighted = Color(0xFF121212)
        val chatListTitle = Color(0xFFFFFFFF)
        val chatListSecretTitle = Color(0xFF00B12C)
        val chatListDate = Color(0xFF8D8E93)
        val chatListAuthor = Color(0xFFFFFFFF)
        val chatListMessage = Color(0xFF8D8E93)
        val chatListMessageHighlighted = Color(0xFFFFFFFF)
        val chatListDraft = Color(0xFFDD4B39)
        val chatListCheckmark = Color(0xFFFFFFFF)
        val chatListPending = Color(0xFFFFFFFF)
        val chatListFailedFill = Color(0xFFEB5545)
        val chatListMute = Color(0xFF8D8E93)
        val unreadActiveBackground = Color(0xFFFFFFFF)
        val unreadActiveText = Color(0xFF000000)
        val unreadInactiveBackground = Color(0xFF666666)
        val unreadInactiveText = Color(0xFF000000)
        val verifiedFill = Color(0xFFFFFFFF)
        val verifiedForeground = Color(0xFF000000)
        val secretIcon = Color(0xFF00B12C)
        val onlineDot = Color(0xFF4CC91F)

        val incomingBubble = Color(0xFF1D1D1D).copy(alpha = 0.9f)
        val incomingBubbleHighlighted = Color(0xFFFFFFFF).copy(alpha = 0.35f)
        val incomingPrimaryText = Color(0xFFFFFFFF)
        val incomingSecondaryText = Color(0xFFFFFFFF).copy(alpha = 0.5f)
        val incomingLink = Color(0xFFFFFFFF)
        val incomingAccent = Color(0xFFFFFFFF)

        // Dark outgoing bubble is a gradient 0x61BCF9 -> 0x0088FF in iOS.
        /**
         * `theme.chat.message.outgoing.bubble.fill` on iOS dark is a two-stop gradient, not a
         * solid fill; these are its stops, in order.
         */
        val outgoingBubbleFill = listOf(Color(0xFF61BCF9), Color(0xFF0088FF))
        val outgoingBubbleTop = Color(0xFF61BCF9)
        val outgoingBubbleBottom = Color(0xFF0088FF)
        val outgoingPrimaryText = Color(0xFFFFFFFF)
        val outgoingSecondaryText = Color(0xFFFFFFFF).copy(alpha = 0.5f)
        val outgoingLink = Color(0xFFFFFFFF)
        val outgoingAccent = Color(0xFFFFFFFF)
        val outgoingControl = Color(0xFFFFFFFF)
        val outgoingCheck = Color(0xFFFFFFFF)

        val serviceBackground = Color(0xFF000000).copy(alpha = 0.2f)
        val serviceText = Color(0xFFFFFFFF)
        val chatWallpaper = Color(0xFF000000)
        val inputBarBackground = Color(0xFF1C1C1D)
        val inputFieldFill = Color(0xFFFFFFFF).copy(alpha = 0.1f)
    }
}
