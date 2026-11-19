import Foundation
import UIKit
import AsyncDisplayKit
import Display
import PeerInfoVisualMediaPaneNode

/// The tabs' container's supernode (report K §10.2). The media panes walk their supernodes to a
/// `PeerInfoScreenNodeProtocol` for the fast-scrolling tooltip, having counted it as shown; with the container's view
/// added to the page's scroll view directly, the walk found nothing and the one-time tooltip was spent unseen.
///
/// The node sits at the scroll content's origin, so the container keeps its frame in the page's coordinates; it renders
/// nothing and takes no touches of its own, so the page's views under it keep theirs.
final class ProfilePaneHostNode: ASDisplayNode, PeerInfoScreenNodeProtocol {
    /// The tooltip, anchored at the bar's More key.
    var displayFastScrollingTooltip: (() -> Void)?

    override init() {
        super.init()
    }

    func displaySharedMediaFastScrollingTooltip() {
        self.displayFastScrollingTooltip?()
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let result = super.hitTest(point, with: event)
        if result === self.view {
            return nil
        }
        return result
    }
}
