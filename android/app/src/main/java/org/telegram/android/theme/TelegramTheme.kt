package org.telegram.android.theme

import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.ReadOnlyComposable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color

/**
 * Unified Telegram palette mirroring iOS PresentationTheme.
 * Light  = DefaultDayPresentationTheme
 * Dark   = DefaultDarkPresentationTheme
 *
 * Every value here is copied verbatim from the iOS sources. The design must not change.
 */
@Immutable
data class TelegramPalette(
    val isDark: Boolean,

    // Root navigation / tab bar
    val accent: Color,
    val navBackground: Color,
    val navOpaqueBackground: Color,
    val navSeparator: Color,
    val navPrimaryText: Color,
    val navSecondaryText: Color,
    val navControl: Color,
    val badgeBackground: Color,
    val badgeText: Color,
    val tabBackground: Color,
    val tabIcon: Color,
    val tabSelectedIcon: Color,
    val tabText: Color,
    val tabSelectedText: Color,
    val tabSeparator: Color,
    val tabBadgeBackground: Color,
    val tabBadgeText: Color,
    val tabBarGlassFill: Color,
    val tabBarGlassStroke: Color,
    val tabBarSelectionFill: Color,

    // Search
    val searchBackground: Color,
    val searchInputFill: Color,
    val searchInputText: Color,
    val searchPlaceholder: Color,
    val searchIcon: Color,

    // Lists
    val listBlocksBackground: Color,
    val listPlainBackground: Color,
    val listItemPrimary: Color,
    val listItemSecondary: Color,
    val listItemAccent: Color,
    val listItemDestructive: Color,
    val listItemBlocksBackground: Color,
    val listItemHighlighted: Color,
    val listItemSeparator: Color,
    val listDisclosureArrow: Color,
    val listSectionHeader: Color,

    // Chat list
    val chatListBackground: Color,
    val chatListItemSeparator: Color,
    val chatListPinnedBackground: Color,
    val chatListTitle: Color,
    val chatListSecretTitle: Color,
    val chatListDate: Color,
    val chatListMessage: Color,
    val chatListDraft: Color,
    val chatListCheckmark: Color,
    val chatListMute: Color,
    val unreadActiveBackground: Color,
    val unreadActiveText: Color,
    val unreadInactiveBackground: Color,
    val unreadInactiveText: Color,
    val verifiedFill: Color,
    val verifiedForeground: Color,
    val secretIcon: Color,
    val onlineDot: Color,

    // Chat bubbles
    val incomingBubble: Color,
    val incomingBubbleHighlighted: Color,
    val incomingPrimaryText: Color,
    val incomingSecondaryText: Color,
    val incomingLink: Color,
    val incomingAccent: Color,
    val outgoingBubble: Color,
    val outgoingBubbleTop: Color,
    val outgoingBubbleBottom: Color,
    /** Every stop of the outgoing fill; one element means a solid colour, as on iOS day. */
    val outgoingBubbleFill: List<Color>,
    val outgoingPrimaryText: Color,
    val outgoingSecondaryText: Color,
    val outgoingLink: Color,
    val outgoingAccent: Color,
    val outgoingControl: Color,
    val outgoingCheck: Color,
    val serviceBackground: Color,
    val serviceText: Color,
    val chatWallpaper: Color,

    // Input panel
    val inputPanelBackground: Color,
    val inputPanelSeparator: Color,
    val inputFill: Color,
    val inputStroke: Color,
    val inputPlaceholder: Color,
    val inputText: Color,
    val inputControl: Color,
    val inputControlDisabled: Color,
    val actionControlFill: Color,
    val actionControlForeground: Color,
    val panelControlDestructive: Color,
)

/** Gradient pairs used by peer avatars, from `AvatarNode.gradientColors`. */
val avatarGradientColors: List<Pair<Color, Color>> = listOf(
    Color(0xFFFF516A) to Color(0xFFFF885E),
    Color(0xFFFFA85C) to Color(0xFFFFCD6A),
    Color(0xFF665FFF) to Color(0xFF82B1FF),
    Color(0xFF54CB68) to Color(0xFFA0DE7E),
    Color(0xFF4ACCCD) to Color(0xFF00FCFD),
    Color(0xFF2A9EF1) to Color(0xFF72D5FD),
    Color(0xFFD669ED) to Color(0xFFE0A2F3),
)

/** Builtin wallpaper gradients (`defaultBuiltinWallpaperGradientColors` / dark variant). */
val dayWallpaperGradient: List<Color> = listOf(
    Color(0xFFDBDDBB),
    Color(0xFF6BA587),
    Color(0xFFD5D88D),
    Color(0xFF88B884),
)

val darkWallpaperGradient: List<Color> = listOf(
    Color(0xFF598BF6),
    Color(0xFF7A5EEF),
    Color(0xFFD67CFF),
    Color(0xFFF38B58),
)

val LightPalette = TelegramPalette(
    isDark = false,
    accent = TelegramColors.Day.accent,
    navBackground = TelegramColors.Day.navBlurredBackground,
    navOpaqueBackground = TelegramColors.Day.navOpaqueBackground,
    navSeparator = TelegramColors.Day.navSeparator,
    navPrimaryText = TelegramColors.Day.navPrimaryText,
    navSecondaryText = TelegramColors.Day.navSecondaryText,
    navControl = TelegramColors.Day.navControl,
    badgeBackground = TelegramColors.Day.badgeBackground,
    badgeText = TelegramColors.Day.badgeText,
    // The capsule floats over the content and is itself the blur; it is not the
    // navigation bar's opaque/blurred fill.
    tabBackground = Color.Transparent,
    tabIcon = TelegramColors.Day.tabIcon,
    tabSelectedIcon = TelegramColors.Day.tabSelectedIcon,
    tabText = TelegramColors.Day.tabText,
    tabSelectedText = TelegramColors.Day.tabSelectedText,
    tabSeparator = TelegramColors.Day.tabSeparator,
    tabBadgeBackground = TelegramColors.Day.tabBadgeBackground,
    tabBadgeText = TelegramColors.Day.tabBadgeText,
    tabBarGlassFill = TelegramColors.Day.tabBarGlassFill,
    tabBarGlassStroke = TelegramColors.Day.tabBarGlassStroke,
    tabBarSelectionFill = TelegramColors.Day.tabBarSelectionFill,
    searchBackground = TelegramColors.Day.searchBackground,
    searchInputFill = TelegramColors.Day.searchInputFill,
    searchInputText = TelegramColors.Day.searchInputText,
    searchPlaceholder = TelegramColors.Day.searchPlaceholder,
    searchIcon = TelegramColors.Day.searchIcon,
    listBlocksBackground = TelegramColors.Day.listBlocksBackground,
    listPlainBackground = TelegramColors.Day.listPlainBackground,
    listItemPrimary = TelegramColors.Day.listItemPrimary,
    listItemSecondary = TelegramColors.Day.listItemSecondary,
    listItemAccent = TelegramColors.Day.listItemAccent,
    listItemDestructive = TelegramColors.Day.listItemDestructive,
    listItemBlocksBackground = TelegramColors.Day.listItemBlocksBackground,
    listItemHighlighted = TelegramColors.Day.listItemHighlightedBackground,
    listItemSeparator = TelegramColors.Day.listItemSeparator,
    listDisclosureArrow = TelegramColors.Day.listDisclosureArrow,
    listSectionHeader = TelegramColors.Day.listSectionHeader,
    chatListBackground = TelegramColors.Day.chatListBackground,
    chatListItemSeparator = TelegramColors.Day.chatListItemSeparator,
    chatListPinnedBackground = TelegramColors.Day.chatListPinnedBackground,
    chatListTitle = TelegramColors.Day.chatListTitle,
    chatListSecretTitle = TelegramColors.Day.chatListSecretTitle,
    chatListDate = TelegramColors.Day.chatListDate,
    chatListMessage = TelegramColors.Day.chatListMessage,
    chatListDraft = TelegramColors.Day.chatListDraft,
    chatListCheckmark = TelegramColors.Day.chatListCheckmark,
    chatListMute = TelegramColors.Day.chatListMute,
    unreadActiveBackground = TelegramColors.Day.unreadActiveBackground,
    unreadActiveText = TelegramColors.Day.unreadActiveText,
    unreadInactiveBackground = TelegramColors.Day.unreadInactiveBackground,
    unreadInactiveText = TelegramColors.Day.unreadInactiveText,
    verifiedFill = TelegramColors.Day.verifiedFill,
    verifiedForeground = TelegramColors.Day.verifiedForeground,
    secretIcon = TelegramColors.Day.secretIcon,
    onlineDot = TelegramColors.Day.onlineDot,
    incomingBubble = TelegramColors.Day.incomingBubble,
    incomingBubbleHighlighted = TelegramColors.Day.incomingBubbleHighlighted,
    incomingPrimaryText = TelegramColors.Day.incomingPrimaryText,
    incomingSecondaryText = TelegramColors.Day.incomingSecondaryText,
    incomingLink = TelegramColors.Day.incomingLink,
    incomingAccent = TelegramColors.Day.incomingAccent,
    outgoingBubble = TelegramColors.Day.outgoingBubble,
    outgoingBubbleTop = TelegramColors.Day.outgoingBubble,
    outgoingBubbleBottom = TelegramColors.Day.outgoingBubble,
    outgoingBubbleFill = listOf(TelegramColors.Day.outgoingBubble),
    outgoingPrimaryText = TelegramColors.Day.outgoingPrimaryText,
    outgoingSecondaryText = TelegramColors.Day.outgoingSecondaryText,
    outgoingLink = TelegramColors.Day.outgoingLink,
    outgoingAccent = TelegramColors.Day.outgoingAccent,
    outgoingControl = TelegramColors.Day.outgoingControl,
    outgoingCheck = TelegramColors.Day.outgoingCheck,
    serviceBackground = TelegramColors.Day.serviceBackground,
    serviceText = TelegramColors.Day.serviceText,
    chatWallpaper = TelegramColors.Day.chatWallpaper,
    inputPanelBackground = TelegramColors.Day.navBlurredBackground,
    inputPanelSeparator = Color(0xFFBEC2C6),
    inputFill = Color(0xFFFFFFFF).copy(alpha = 0.8f),
    inputStroke = Color(0xFF000000).copy(alpha = 0.1f),
    inputPlaceholder = Color(0xFF000000).copy(alpha = 0.4f),
    inputText = Color(0xFF000000),
    inputControl = Color(0xFF000000).copy(alpha = 0.5f),
    inputControlDisabled = Color(0xFF727B87).copy(alpha = 0.5f),
    actionControlFill = TelegramColors.Day.accent,
    actionControlForeground = Color(0xFFFFFFFF),
    panelControlDestructive = Color(0xFFFF3B30),
)

val DarkPalette = TelegramPalette(
    isDark = true,
    accent = TelegramColors.Dark.accent,
    navBackground = TelegramColors.Dark.navBlurredBackground,
    navOpaqueBackground = TelegramColors.Dark.navOpaqueBackground,
    navSeparator = TelegramColors.Dark.navSeparator,
    navPrimaryText = TelegramColors.Dark.navPrimaryText,
    navSecondaryText = TelegramColors.Dark.navSecondaryText,
    navControl = TelegramColors.Dark.navControl,
    badgeBackground = TelegramColors.Dark.badgeBackground,
    badgeText = TelegramColors.Dark.badgeText,
    tabBackground = Color.Transparent,
    tabIcon = TelegramColors.Dark.tabIcon,
    tabSelectedIcon = TelegramColors.Dark.tabSelectedIcon,
    tabText = TelegramColors.Dark.tabText,
    tabSelectedText = TelegramColors.Dark.tabSelectedText,
    tabSeparator = TelegramColors.Dark.tabSeparator,
    tabBadgeBackground = TelegramColors.Dark.tabBadgeBackground,
    tabBadgeText = TelegramColors.Dark.tabBadgeText,
    tabBarGlassFill = TelegramColors.Dark.tabBarGlassFill,
    tabBarGlassStroke = TelegramColors.Dark.tabBarGlassStroke,
    tabBarSelectionFill = TelegramColors.Dark.tabBarSelectionFill,
    searchBackground = TelegramColors.Dark.searchBackground,
    searchInputFill = TelegramColors.Dark.searchInputFill,
    searchInputText = TelegramColors.Dark.searchInputText,
    searchPlaceholder = TelegramColors.Dark.searchPlaceholder,
    searchIcon = TelegramColors.Dark.searchIcon,
    listBlocksBackground = TelegramColors.Dark.listBlocksBackground,
    listPlainBackground = TelegramColors.Dark.listPlainBackground,
    listItemPrimary = TelegramColors.Dark.listItemPrimary,
    listItemSecondary = TelegramColors.Dark.listItemSecondary,
    listItemAccent = TelegramColors.Dark.listItemAccent,
    listItemDestructive = TelegramColors.Dark.listItemDestructive,
    listItemBlocksBackground = TelegramColors.Dark.listItemBlocksBackground,
    listItemHighlighted = TelegramColors.Dark.listItemHighlightedBackground,
    listItemSeparator = TelegramColors.Dark.listItemSeparator,
    listDisclosureArrow = TelegramColors.Dark.listDisclosureArrow,
    listSectionHeader = TelegramColors.Dark.listSectionHeader,
    chatListBackground = TelegramColors.Dark.chatListBackground,
    chatListItemSeparator = TelegramColors.Dark.chatListItemSeparator,
    chatListPinnedBackground = TelegramColors.Dark.chatListPinnedBackground,
    chatListTitle = TelegramColors.Dark.chatListTitle,
    chatListSecretTitle = TelegramColors.Dark.chatListSecretTitle,
    chatListDate = TelegramColors.Dark.chatListDate,
    chatListMessage = TelegramColors.Dark.chatListMessage,
    chatListDraft = TelegramColors.Dark.chatListDraft,
    chatListCheckmark = TelegramColors.Dark.chatListCheckmark,
    chatListMute = TelegramColors.Dark.chatListMute,
    unreadActiveBackground = TelegramColors.Dark.unreadActiveBackground,
    unreadActiveText = TelegramColors.Dark.unreadActiveText,
    unreadInactiveBackground = TelegramColors.Dark.unreadInactiveBackground,
    unreadInactiveText = TelegramColors.Dark.unreadInactiveText,
    verifiedFill = TelegramColors.Dark.verifiedFill,
    verifiedForeground = TelegramColors.Dark.verifiedForeground,
    secretIcon = TelegramColors.Dark.secretIcon,
    onlineDot = TelegramColors.Dark.onlineDot,
    incomingBubble = TelegramColors.Dark.incomingBubble,
    incomingBubbleHighlighted = TelegramColors.Dark.incomingBubbleHighlighted,
    incomingPrimaryText = TelegramColors.Dark.incomingPrimaryText,
    incomingSecondaryText = TelegramColors.Dark.incomingSecondaryText,
    incomingLink = TelegramColors.Dark.incomingLink,
    incomingAccent = TelegramColors.Dark.incomingAccent,
    outgoingBubble = TelegramColors.Dark.outgoingBubbleBottom,
    outgoingBubbleTop = TelegramColors.Dark.outgoingBubbleTop,
    outgoingBubbleBottom = TelegramColors.Dark.outgoingBubbleBottom,
    outgoingBubbleFill = TelegramColors.Dark.outgoingBubbleFill,
    outgoingPrimaryText = TelegramColors.Dark.outgoingPrimaryText,
    outgoingSecondaryText = TelegramColors.Dark.outgoingSecondaryText,
    outgoingLink = TelegramColors.Dark.outgoingLink,
    outgoingAccent = TelegramColors.Dark.outgoingAccent,
    outgoingControl = TelegramColors.Dark.outgoingControl,
    outgoingCheck = TelegramColors.Dark.outgoingCheck,
    serviceBackground = TelegramColors.Dark.serviceBackground,
    serviceText = TelegramColors.Dark.serviceText,
    chatWallpaper = TelegramColors.Dark.chatWallpaper,
    inputPanelBackground = TelegramColors.Dark.navBlurredBackground,
    inputPanelSeparator = Color(0xFF545458).copy(alpha = 0.55f),
    inputFill = Color(0xFF1C1C1D),
    inputStroke = Color(0xFFFFFFFF).copy(alpha = 0.1f),
    inputPlaceholder = Color(0xFFFFFFFF).copy(alpha = 0.48f),
    inputText = Color(0xFFFFFFFF),
    inputControl = Color(0xFFFFFFFF).copy(alpha = 0.5f),
    inputControlDisabled = Color(0xFF808080).copy(alpha = 0.5f),
    actionControlFill = Color(0xFFFFFFFF),
    actionControlForeground = Color(0xFF000000),
    panelControlDestructive = Color(0xFFFF3B30),
)

val LocalTelegramPalette = staticCompositionLocalOf { LightPalette }

object TelegramTheme {
    val palette: TelegramPalette
        @Composable
        @ReadOnlyComposable
        get() = LocalTelegramPalette.current
}

@Composable
fun TelegramAppTheme(
    darkTheme: Boolean = isSystemInDarkTheme(),
    content: @Composable () -> Unit,
) {
    val palette = if (darkTheme) DarkPalette else LightPalette
    CompositionLocalProvider(LocalTelegramPalette provides palette) {
        content()
    }
}
