import Foundation
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The profile's page (slice 2b). UIKit's bounce is off: below the top the pull owns the offset (the stretch), and so
/// does it above the top for the whole drag, so passing between the two never jumps. While `heldOffsetY` is set every
/// write to the offset keeps it, UIKit's own pan and deceleration writes included, rather than being corrected after
/// the fact.
final class ProfilePageScrollView: UIScrollView {
    /// The offset the page holds, whoever writes: the pull's, then the stretch's or the end overscroll's return. Setting it
    /// writes it at once.
    var heldOffsetY: CGFloat? {
        didSet {
            if let heldOffsetY, super.contentOffset.y != heldOffsetY {
                super.contentOffset = CGPoint(x: super.contentOffset.x, y: heldOffsetY)
            }
        }
    }

    /// Whether a pan that begins now belongs to the photo's pager (`profilePhotoGesture`): the page's own pan then
    /// does not begin.
    var beginsPhotoPan: ((UIPanGestureRecognizer) -> Bool)?

    override var contentOffset: CGPoint {
        get {
            return super.contentOffset
        }
        set {
            if let heldOffsetY = self.heldOffsetY {
                super.contentOffset = CGPoint(x: newValue.x, y: heldOffsetY)
            } else {
                super.contentOffset = newValue
            }
        }
    }

    /// A drag that starts on a control (a topic's pill, a header button) scrolls the page; a switch keeps UIKit's.
    override func touchesShouldCancel(in view: UIView) -> Bool {
        if view is UISwitch || view is UISlider {
            return super.touchesShouldCancel(in: view)
        }
        return true
    }

    override func setContentOffset(_ contentOffset: CGPoint, animated: Bool) {
        if let heldOffsetY = self.heldOffsetY {
            super.setContentOffset(CGPoint(x: contentOffset.x, y: heldOffsetY), animated: animated)
        } else {
            super.setContentOffset(contentOffset, animated: animated)
        }
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === self.panGestureRecognizer, let beginsPhotoPan = self.beginsPhotoPan, beginsPhotoPan(self.panGestureRecognizer) {
            return false
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    /// Whether the page's own settle is moving it. A touch then lands on the page itself, never on a row or a button
    /// sliding under the finger, as with UIKit's deceleration (`ProfilePageTouchRecognizer` stops the settle). Only the
    /// answer changes here: a hit test from anywhere else has no effect.
    var isSettling: (() -> Bool)?
    /// While settling, the view a touch at `point` (in this view's space) lands on instead of this one: the tabs' container,
    /// whose sideways pan then stays in the touch's chain (a swipe between tabs during a settle was swallowed, 2c's
    /// deferred minor) while no row inside it is hit.
    var settlingTouchTarget: ((CGPoint) -> UIView?)?

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches, !self.isHidden, self.isUserInteractionEnabled, self.point(inside: point, with: event), let isSettling = self.isSettling, isSettling() {
            return self.settlingTouchTarget?(point) ?? self
        }
        return super.hitTest(point, with: event)
    }
}

/// Sees each touch on the page as it lands, ahead of the scroll view's delay for its content, and never recognizes, so it
/// neither blocks nor delays another gesture: `onTouchDown` when a touch lands, `onTouchUp` when its last touch lifts or
/// is cancelled, whatever other gesture took the touches meanwhile (a drag's pull has taken over the settle by then).
final class ProfilePageTouchRecognizer: UIGestureRecognizer {
    var onTouchDown: (() -> Void)?
    var onTouchUp: (() -> Void)?

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        self.cancelsTouchesInView = false
        self.delaysTouchesBegan = false
        self.delaysTouchesEnded = false
    }

    override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    /// Never failed by another gesture beginning (the page's pan, the navigation's swipe back): a touch that stopped the
    /// settle always reports its lift, so the page never stays held where the touch stopped it.
    override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        self.onTouchDown?()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        self.touchesLifted(event)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        self.touchesLifted(event)
    }

    private func touchesLifted(_ event: UIEvent) {
        if let touches = event.touches(for: self), touches.contains(where: { $0.phase != .ended && $0.phase != .cancelled }) {
            return
        }
        self.onTouchUp?()
        self.state = .failed
    }
}

/// The page's content host (slice 2b). Its bounds origin carries the expanded photo's shift, which moves its subviews
/// off its own bounds: its hit test returns its subviews' hits without checking its bounds, and never itself, so a
/// shifted card stays tappable to its bottom and empty space falls through to the scroll view.
final class ProfilePageContentView: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.isHidden || !self.isUserInteractionEnabled || self.alpha < 0.01 {
            return nil
        }
        for subview in self.subviews.reversed() {
            if let result = subview.hitTest(self.convert(point, to: subview), with: event) {
                return result
            }
        }
        return nil
    }
}
