import Foundation
import UIKit
import CoreList

/// Where the profile header's per-frame pass writes (plan 3). `.apply` writes the views at once (a drag, a layout, a
/// `.stepped` frame); `.record` stores the layer values at one vertex of a timeline being baked (`MotionRecording`) and
/// writes nothing; `.events` writes nothing either and runs only the pass's events (flags, latches, the deferred
/// per-tick items) at a tick of a baked motion. Layer values are what the views' setters write: `center` is the layer's
/// `position`, `alpha` its `opacity`, an affine `transform` its 3D `transform`.
final class ProfileMotionWriter {
    enum Mode {
        case apply
        case record(MotionRecording, vertex: Int)
        case events
    }

    let mode: Mode

    init(_ mode: Mode) {
        self.mode = mode
    }

    var isRecording: Bool {
        if case .record = self.mode {
            return true
        }
        return false
    }

    var isApplying: Bool {
        if case .apply = self.mode {
            return true
        }
        return false
    }

    func center(_ view: UIView, _ value: CGPoint) {
        switch self.mode {
        case .apply:
            view.center = value
        case let .record(recording, vertex):
            recording.record(view.layer, keyPath: "position", .point(value), at: vertex)
        case .events:
            break
        }
    }

    func bounds(_ view: UIView, _ value: CGRect) {
        switch self.mode {
        case .apply:
            view.bounds = value
        case let .record(recording, vertex):
            recording.record(view.layer, keyPath: "bounds", .rect(value), at: vertex)
        case .events:
            break
        }
    }

    /// A frame of a view with an identity transform: its `position` (at its anchor point) and its `bounds` size.
    func frame(_ view: UIView, _ value: CGRect) {
        switch self.mode {
        case .apply:
            view.frame = value
        case let .record(recording, vertex):
            let anchor = view.layer.anchorPoint
            recording.record(view.layer, keyPath: "position", .point(CGPoint(x: value.minX + value.width * anchor.x, y: value.minY + value.height * anchor.y)), at: vertex)
            recording.record(view.layer, keyPath: "bounds", .rect(CGRect(origin: view.bounds.origin, size: value.size)), at: vertex)
        case .events:
            break
        }
    }

    func transform(_ view: UIView, _ value: CGAffineTransform) {
        switch self.mode {
        case .apply:
            view.transform = value
        case let .record(recording, vertex):
            recording.record(view.layer, keyPath: "transform", .transform(CATransform3DMakeAffineTransform(value)), at: vertex)
        case .events:
            break
        }
    }

    func alpha(_ view: UIView, _ value: CGFloat) {
        switch self.mode {
        case .apply:
            view.alpha = value
        case let .record(recording, vertex):
            recording.record(view.layer, keyPath: "opacity", .scalar(value), at: vertex)
        case .events:
            break
        }
    }

    func hidden(_ view: UIView, _ value: Bool) {
        switch self.mode {
        case .apply:
            view.isHidden = value
        case let .record(recording, vertex):
            recording.record(view.layer, keyPath: "hidden", .scalar(value ? 1.0 : 0.0), at: vertex)
        case .events:
            break
        }
    }

    func opacity(_ layer: CALayer, _ value: Float) {
        switch self.mode {
        case .apply:
            layer.opacity = value
        case let .record(recording, vertex):
            recording.record(layer, keyPath: "opacity", .scalar(CGFloat(value)), at: vertex)
        case .events:
            break
        }
    }

    func hidden(_ layer: CALayer, _ value: Bool) {
        switch self.mode {
        case .apply:
            layer.isHidden = value
        case let .record(recording, vertex):
            recording.record(layer, keyPath: "hidden", .scalar(value ? 1.0 : 0.0), at: vertex)
        case .events:
            break
        }
    }

    func path(_ layer: CAShapeLayer, _ value: CGPath) {
        switch self.mode {
        case .apply:
            layer.path = value
        case let .record(recording, vertex):
            recording.record(layer, keyPath: "path", .path(value), at: vertex)
        case .events:
            break
        }
    }

    func colors(_ layer: CAGradientLayer, _ value: [CGColor]) {
        switch self.mode {
        case .apply:
            layer.colors = value
        case let .record(recording, vertex):
            recording.record(layer, keyPath: "colors", .colors(value), at: vertex)
        case .events:
            break
        }
    }

    /// The view's bounds origin y, its size and x kept (a content shift).
    func boundsOriginY(_ view: UIView, _ value: CGFloat) {
        let bounds = view.bounds
        let target = CGRect(x: bounds.minX, y: value, width: bounds.width, height: bounds.height)
        switch self.mode {
        case .apply:
            view.bounds = target
        case let .record(recording, vertex):
            recording.record(view.layer, keyPath: "bounds", .rect(target), at: vertex)
        case .events:
            break
        }
    }

    /// Not a layer value (a flag, a latch, a deferred per-tick item): runs in `.apply` and `.events`, never while
    /// recording (an event is evaluated at the tick's state, at its crossing).
    func event(_ body: () -> Void) {
        if !self.isRecording {
            body()
        }
    }
}
