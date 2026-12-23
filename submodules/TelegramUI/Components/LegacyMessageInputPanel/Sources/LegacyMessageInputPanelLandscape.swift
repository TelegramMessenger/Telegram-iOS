import Foundation
import UIKit
import Display

/// Whether the caption panel parks itself below a full-screen container (`updateContainerLayoutSize`, the media editors)
/// instead of laying out in it: in a phone's landscape, where the editors put their tools in a side column and show no
/// caption. A regular-width landscape (iPhone Duo unfolded) is laid out like an iPad's, with the caption above the
/// bottom row, as the chat media editor does (`chatMediaEditorToolbarSide`), so the panel stays (#172).
public func legacyMessageInputPanelIsParkedOffScreen(containerSize: CGSize, isPad: Bool) -> Bool {
    if isPad || containerSize.width <= containerSize.height {
        return false
    }
    return !layoutMetricsForWindowSize(size: containerSize, orientation: nil).isTablet
}
