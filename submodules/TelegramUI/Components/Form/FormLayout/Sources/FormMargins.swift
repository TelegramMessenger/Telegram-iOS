import Foundation
import CoreGraphics

/// The form list's base side margin, `ItemListControllerNode`'s width cap: 16 on a phone, growing so the cards stay at
/// most 674 wide on wide screens, none under 320. The screen widens it further for safe insets and reserved corners
/// (`ContainerViewLayout.listSideMargins(base:)`).
public func formListBaseMargin(width: CGFloat) -> CGFloat {
    if width >= 320.0 {
        return max(16.0, floor((width - 674.0) / 2.0))
    } else {
        return 0.0
    }
}
