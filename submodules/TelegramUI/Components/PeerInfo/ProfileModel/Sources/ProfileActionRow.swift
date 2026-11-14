import CoreGraphics

/// An action row's height (Add to Contacts, Block, Report…). Today's follow the app's text size, one line of the list
/// font plus 32 pt (`PeerInfoScreenActionItem`); the design's 52 pt holds at the default 17 pt and is the least, and a
/// larger text size adds what its line adds, in whole points.
public func profileActionRowHeight(lineHeight: CGFloat, defaultLineHeight: CGFloat) -> CGFloat {
    return 52.0 + max(0.0, lineHeight.rounded(.up) - defaultLineHeight.rounded(.up))
}
