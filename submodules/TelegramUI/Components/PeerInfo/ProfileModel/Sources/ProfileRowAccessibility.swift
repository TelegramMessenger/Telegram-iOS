/// What a card row offers VoiceOver beside its label and value. The row is one element, which hides what sits inside
/// it, so its tappable trailing icon (the QR code, a gift) and the bio's "more" are custom actions, as is its menu
/// (today's `Common_More`). Today exposes the icon and "more" as elements of their own.
public enum ProfileRowAccessibilityAction: Equatable {
    /// The bio's or the note's "more".
    case expand
    /// The trailing icon's tap.
    case icon
    /// The row's long-press menu.
    case menu
}

/// Whether a bio's or a note's row shows "more" (and offers it to VoiceOver): only while collapsed and hiding something —
/// cut to its first lines (`collapsedLength < fullLength`) or truncated by the layout. A short bio carries a collapse
/// but hides nothing.
public func profileRowShowsMore(isExpanded: Bool, isTruncated: Bool, collapsedLength: Int, fullLength: Int) -> Bool {
    if isExpanded {
        return false
    }
    return isTruncated || collapsedLength < fullLength
}

/// The row's custom actions, in order: "more", the icon, the menu.
public func profileRowAccessibilityActions(hasTappableIcon: Bool, isCollapsed: Bool, hasMenu: Bool) -> [ProfileRowAccessibilityAction] {
    var actions: [ProfileRowAccessibilityAction] = []
    if isCollapsed {
        actions.append(.expand)
    }
    if hasTappableIcon {
        actions.append(.icon)
    }
    if hasMenu {
        actions.append(.menu)
    }
    return actions
}
