import Foundation
import UIKit
import Display

/// Where a profile's Gifts list puts its empty state (the duck with "No Matching Gifts", or an empty collection's text
/// and button) and what it clips it to.
public struct PeerInfoGiftsEmptyStateLayout: Equatable {
    /// The clipping view's frame, in the list's coordinates (its bounds keep the same origin).
    public let clipFrame: CGRect
    /// The top of the empty state's content.
    public let contentMinY: CGFloat
    /// Whether the content fits between the content top and the bottom panel: it fades out when it does not.
    public let isVisible: Bool
}

/// The empty state of a list of `size` whose content starts at `contentTopInset`, `visibleHeight` of it on screen above
/// a `bottomInset` panel: `contentHeight` of content centered in what is visible below the content top.
///
/// The clip starts at the content top. A profile's Gifts pane reaches up under the tabs and the navigation bar, and once
/// the profile scrolls back far enough the content no longer fits and sits above the content top while it fades out:
/// a fast scroll put the duck over the tabs and the profile's fields (bugs.telegram.org/c/67815).
public func peerInfoGiftsEmptyStateLayout(size: CGSize, contentTopInset: CGFloat, visibleHeight: CGFloat, bottomInset: CGFloat, contentHeight: CGFloat) -> PeerInfoGiftsEmptyStateLayout {
    let contentMinY = contentTopInset + floorToScreenPixels((visibleHeight - contentTopInset - bottomInset - contentHeight) / 2.0)
    let clipFrame = CGRect(x: 0.0, y: contentTopInset, width: size.width, height: max(0.0, size.height - contentTopInset))
    return PeerInfoGiftsEmptyStateLayout(clipFrame: clipFrame, contentMinY: contentMinY, isVisible: contentMinY >= contentTopInset)
}
