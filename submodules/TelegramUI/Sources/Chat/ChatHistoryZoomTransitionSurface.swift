import Foundation
import UIKit
import AsyncDisplayKit
import Display

/// Where a chat puts the copy of a message's media that the gallery flies to and from the message
/// (`GalleryTransitionArguments.addToTransitionSurface`): above the history.
///
/// While the gallery closes, the history zooms back in behind it (`ChatControllerImpl.updatePushedTransition`, from 0.94
/// to 1 on a spring that outlasts the flight). The gallery aims the copy at the message's place at full size, so the copy
/// alone would land while the history is still a little small, and the message shown in its place would then creep the
/// last pixel into position. The copy therefore flies inside a surface that zooms with the history (the same running
/// `sublayerTransform` animation), and so ends on the message at every frame of the zoom. Inside it, a counter-zoom from
/// the history's scale at the start back to 1, on the gallery's flight curve, keeps the copy's first frame on the media
/// the gallery shows.
func addChatHistoryTransitionSurfaceView(_ view: UIView, historyView: UIView) {
    guard let superview = historyView.superview else {
        return
    }
    if let surface = ChatHistoryZoomTransitionSurface(historyView: historyView) {
        superview.insertSubview(surface, aboveSubview: historyView)
        surface.contentView.addSubview(view)
    } else {
        superview.insertSubview(view, aboveSubview: historyView)
    }
}

private final class ChatHistoryZoomTransitionSurface: UIView {
    /// The gallery's flight back to the message: `kCAMediaTimingFunctionSpring` over 0.25 s in `ChatImageGalleryItem`
    /// and `UniversalVideoGalleryItem`.
    private static let flightDuration: Double = 0.25

    /// A node's view, as the history's superview is. The gallery hands over node views too (a video flies as its own
    /// player node): AsyncDisplayKit gives such a node to the node whose view it moves into, but under a view with no
    /// node it takes the view straight back out (`_ASDisplayView.didMoveToSuperview`), and the flight ends at once.
    private let contentNode: ASDisplayNode
    let contentView: ContentView

    /// Nil unless the history is zooming back to full size: opening the gallery zooms it out, and a copy flying then
    /// has no message to land on.
    init?(historyView: UIView) {
        let historyLayer = historyView.layer
        let target = historyLayer.sublayerTransform
        let targetScale = sqrt(target.m11 * target.m11 + target.m12 * target.m12 + target.m13 * target.m13)
        guard abs(targetScale - 1.0) < 0.0001 else {
            return nil
        }
        let zoomKeys = (historyLayer.animationKeys() ?? []).filter { $0.hasPrefix("sublayerTransform") }
        if zoomKeys.isEmpty {
            return nil
        }
        let shown = historyLayer.presentation()?.sublayerTransform ?? historyLayer.sublayerTransform
        let startScale = sqrt(shown.m11 * shown.m11 + shown.m12 * shown.m12 + shown.m13 * shown.m13)
        if startScale <= 0.0 || abs(startScale - 1.0) < 0.0001 {
            return nil
        }

        let contentView = ContentView()
        self.contentView = contentView
        self.contentNode = ASDisplayNode(viewBlock: {
            return contentView
        })

        super.init(frame: historyView.frame)

        self.isUserInteractionEnabled = false
        self.contentNode.isUserInteractionEnabled = false
        self.contentNode.frame = self.bounds
        self.addSubview(self.contentNode.view)
        self.contentView.lastSubviewRemoved = { [weak self] in
            DispatchQueue.main.async {
                guard let self, self.contentView.subviews.isEmpty else {
                    return
                }
                self.removeFromSuperview()
            }
        }

        // Both pivot on the centre of the history's frame, as the history's own zoom does.
        for key in zoomKeys {
            if let animation = historyLayer.animation(forKey: key)?.copy() as? CAAnimation {
                // The history's animation reports its own completion.
                animation.delegate = nil
                self.layer.add(animation, forKey: key)
            }
        }
        self.contentNode.layer.animate(
            from: NSValue(caTransform3D: CATransform3DMakeScale(1.0 / startScale, 1.0 / startScale, 1.0)),
            to: NSValue(caTransform3D: CATransform3DIdentity),
            keyPath: "sublayerTransform",
            timingFunction: kCAMediaTimingFunctionSpring,
            duration: ChatHistoryZoomTransitionSurface.flightDuration
        )
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    final class ContentView: UIView {
        var lastSubviewRemoved: (() -> Void)?

        override func willRemoveSubview(_ subview: UIView) {
            super.willRemoveSubview(subview)

            if self.subviews.count <= 1 {
                self.lastSubviewRemoved?()
            }
        }

        /// A view brought to the front of its surface comes to the front of the chat, as it did when the chat held it
        /// directly: the gallery's video flies above the copy of its message, which is in a surface of its own.
        override func bringSubviewToFront(_ view: UIView) {
            super.bringSubviewToFront(view)

            if let surface = self.superview, let container = surface.superview {
                container.bringSubviewToFront(surface)
            }
        }
    }
}
