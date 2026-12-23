import Foundation
import UIKit

/// A pinch-to-zoom of a 1:1 call's full-screen video, the way a group call zooms its expanded video
/// (`PinchSourceContainerNode`, `PinchController`): the scale follows the pinch from 1 up to 10, the point under the
/// fingers stays under them while they move, and the video springs back once they lift.
///
/// Unlike a group call's video, which the pinch lifts out into an overlay over the whole screen, this one zooms in place,
/// clipped by its container. So the pan is clamped: on an axis that the zoomed video fills it never uncovers the
/// container, and on one it does not fill (a letterboxed video's) it stays centered.
public struct PrivateCallVideoZoom: Equatable {
    public static let maxScale: CGFloat = 10.0

    public let scale: CGFloat
    /// How far the video's center is moved from the container's.
    public let offset: CGPoint

    /// - Parameters:
    ///   - gestureScale: the pinch's scale (`UIPinchGestureRecognizer.scale`).
    ///   - pinchLocation: where the pinch began, in the container's bounds.
    ///   - translation: how far the fingers moved since (`PrivateCallVideoPinch.translation`).
    ///   - contentSize: the video's size on screen, centered in the container.
    public init(gestureScale: CGFloat, pinchLocation: CGPoint, translation: CGPoint, containerSize: CGSize, contentSize: CGSize) {
        let scale = max(1.0, min(PrivateCallVideoZoom.maxScale, gestureScale))
        let pinchOffset = CGPoint(x: pinchLocation.x - containerSize.width * 0.5, y: pinchLocation.y - containerSize.height * 0.5)
        let limit = CGPoint(
            x: max(0.0, (contentSize.width * scale - containerSize.width) * 0.5),
            y: max(0.0, (contentSize.height * scale - containerSize.height) * 0.5)
        )
        self.scale = scale
        self.offset = CGPoint(
            x: max(-limit.x, min(limit.x, translation.x - pinchOffset.x * (scale - 1.0))),
            y: max(-limit.y, min(limit.y, translation.y - pinchOffset.y * (scale - 1.0)))
        )
    }

    /// The zoom as a transform about the container's center (a `sublayerTransform`).
    public var transform: CATransform3D {
        if self.scale == 1.0 && self.offset == CGPoint() {
            return CATransform3DIdentity
        }
        var transform = CATransform3DMakeTranslation(self.offset.x, self.offset.y, 0.0)
        transform = CATransform3DScale(transform, self.scale, self.scale, 1.0)
        return transform
    }
}

/// Where a pinch began and how far its fingers moved since. The centroid of the touches jumps when a finger lifts or
/// comes down again; the translation does not (as in `PinchSourceGesture`).
public struct PrivateCallVideoPinch: Equatable {
    public let pinchLocation: CGPoint
    public private(set) var translation: CGPoint = CGPoint()
    private var initialLocation: CGPoint
    private var numberOfTouches: Int

    public init(location: CGPoint, numberOfTouches: Int) {
        self.pinchLocation = location
        self.initialLocation = location
        self.numberOfTouches = numberOfTouches
    }

    public mutating func update(location: CGPoint, numberOfTouches: Int) {
        if numberOfTouches != self.numberOfTouches {
            self.numberOfTouches = numberOfTouches
            self.initialLocation = CGPoint(x: location.x - self.translation.x, y: location.y - self.translation.y)
        }
        self.translation = CGPoint(x: location.x - self.initialLocation.x, y: location.y - self.initialLocation.y)
    }
}
