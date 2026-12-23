import Foundation
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The gifts' gesture (slice 8a, F §4.2-§4.3): a touch on a drop takes it at once (touch-down, the touches below are
/// cancelled, so the avatar's tap does not fire); elsewhere in the gifts' area a horizontal drag spins the rings, a vertical
/// one fails at once to the page's scroll. The left edge is the navigation's swipe-back.
final class ProfileGiftOrbitsGestureRecognizer: UIGestureRecognizer {
    /// A drop under the point (the view's coordinates).
    var canGrab: ((CGPoint) -> Bool)?
    /// The point lies where a horizontal drag spins the rings.
    var isInSpinArea: ((CGPoint) -> Bool)?

    private(set) var startPoint = CGPoint()
    private(set) var translation = CGSize()
    /// Points per second over the last tenth of a second.
    private(set) var velocity = CGSize()
    private var samples: [(point: CGPoint, time: Double)] = []
    /// The finger the gesture follows; other fingers are ignored (8a review I4).
    private weak var trackedTouch: UITouch?

    /// The swipe-back's edge (its recognizer's own 16 pt: no dead band between them).
    static let edgeWidth: CGFloat = 16.0
    /// The movement that decides between a spin and the page's scroll.
    static let decisionDistance: CGFloat = 8.0

    override init(target: Any?, action: Selector?) {
        super.init(target: target, action: action)
        self.cancelsTouchesInView = true
        self.delaysTouchesBegan = false
        self.delaysTouchesEnded = false
    }

    override func reset() {
        super.reset()
        self.startPoint = CGPoint()
        self.translation = CGSize()
        self.velocity = CGSize()
        self.samples = []
        self.trackedTouch = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesBegan(touches, with: event)
        if self.trackedTouch != nil {
            // A second finger: the gesture keeps following the first.
            for touch in touches {
                self.ignore(touch, for: event)
            }
            return
        }
        guard self.state == .possible, let touch = touches.first else {
            return
        }
        for other in touches where other !== touch {
            self.ignore(other, for: event)
        }
        self.trackedTouch = touch
        let point = touch.location(in: self.view)
        self.startPoint = point
        self.samples = [(point, touch.timestamp)]
        if point.x < ProfileGiftOrbitsGestureRecognizer.edgeWidth {
            self.state = .failed
        } else if self.canGrab?(point) == true {
            self.state = .began
        } else if self.isInSpinArea?(point) != true {
            self.state = .failed
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesMoved(touches, with: event)
        guard let touch = self.trackedTouch, touches.contains(touch) else {
            return
        }
        let point = touch.location(in: self.view)
        self.record(point, time: touch.timestamp)
        self.translation = CGSize(width: point.x - self.startPoint.x, height: point.y - self.startPoint.y)
        switch self.state {
        case .possible:
            if hypot(self.translation.width, self.translation.height) >= ProfileGiftOrbitsGestureRecognizer.decisionDistance {
                self.state = abs(self.translation.width) > abs(self.translation.height) ? .began : .failed
            }
        case .began, .changed:
            self.state = .changed
        default:
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesEnded(touches, with: event)
        guard let touch = self.trackedTouch, touches.contains(touch) else {
            return
        }
        do {
            let point = touch.location(in: self.view)
            self.record(point, time: touch.timestamp)
            self.translation = CGSize(width: point.x - self.startPoint.x, height: point.y - self.startPoint.y)
        }
        switch self.state {
        case .began, .changed:
            self.state = .ended
        default:
            self.state = .failed
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        super.touchesCancelled(touches, with: event)
        guard let touch = self.trackedTouch, touches.contains(touch) else {
            return
        }
        switch self.state {
        case .began, .changed:
            self.state = .cancelled
        default:
            self.state = .failed
        }
    }

    private func record(_ point: CGPoint, time: Double) {
        self.samples.append((point, time))
        self.samples.removeAll(where: { time - $0.time > 0.1 })
        if let first = self.samples.first, let last = self.samples.last, last.time - first.time > 0.001 {
            let dt = CGFloat(last.time - first.time)
            self.velocity = CGSize(width: (last.point.x - first.point.x) / dt, height: (last.point.y - first.point.y) / dt)
        } else {
            self.velocity = CGSize()
        }
    }
}
