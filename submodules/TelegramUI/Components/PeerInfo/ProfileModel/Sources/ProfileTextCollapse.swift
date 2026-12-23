/// Today's bio and note collapse (`PeerInfoScreenLabeledValueItem`): a collapsed text shows 3 lines, or all 4 when it
/// is exactly 4 lines long; expanded, every line (0). `measuredLineCount` is the full text's line count at the row's
/// width.
public func profileCollapsedMaximumLines(measuredLineCount: Int, isExpanded: Bool) -> Int {
    if isExpanded {
        return 0
    }
    return measuredLineCount == 4 ? 4 : 3
}

/// The calls card's title date: its earliest call's (today's `ItemListCallListItem`).
public func profileCallsTitleTimestamp(_ entries: [ProfileCallEntry]) -> Int32? {
    return entries.map(\.timestamp).min()
}
