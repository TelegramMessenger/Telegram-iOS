import UIKit

/// `PhysicsScrollEngine`'s content host: its layer repeats on the layers registered as mirrors every model write of its
/// `bounds.origin.y` and every `bounds.origin.y` animation added to or removed from it, which is all of the content's
/// motion: a drag's writes, a `.keyframe` flight and its brake on the render server, a pass's viewport track. A view
/// outside the list then rides the content exactly (`CoreVirtualListView.addContentMotionMirror`), where a follower
/// placed from per-frame callbacks trails a render-server flight by the commit's frame or two.
final class ContentMotionHostView: UIView {
    override class var layerClass: AnyClass {
        return ContentMotionMirroringLayer.self
    }

    /// Whether a touch landing now would catch moving content (`PhysicsScrollEngine.touchWouldCatchMovingContent`).
    var absorbsTouches: (() -> Bool)?

    /// A touch that will catch moving content is the scroll's alone, as on a decelerating `UIScrollView`: it reaches the
    /// host (its pan, which catches, and the recognizers on it and on its ancestors) but no row, whose own recognizers
    /// and controls would otherwise take the stopping tap (the engine's forced `.began` cannot exclude them while an
    /// ancestor's pop recognizer holds the pan; CLAUDE.md, the limbo gotcha's mirror half). Only real touches: a hit test
    /// without an event (a host's own lookup) or for a pointer's hover finds the row as always.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        return self.hitTest(point, with: event, eventType: event?.type)
    }

    /// `hitTest(_:with:)` for an event of `eventType` (tests: a touch event cannot be made).
    func hitTest(_ point: CGPoint, with event: UIEvent?, eventType: UIEvent.EventType?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        if let hit, hit !== self, eventType == .touches, self.absorbsTouches?() == true {
            return self
        }
        return hit
    }

    var mirroringLayer: ContentMotionMirroringLayer? {
        return self.layer as? ContentMotionMirroringLayer
    }
}

final class ContentMotionMirroringLayer: CALayer {
    private static let mirroredKeyPath = "bounds.origin.y"

    private let mirrors = NSHashTable<CALayer>.weakObjects()
    /// The keys of the mirrored animations this layer holds, for a removal that names none (`removeAllAnimations`).
    private var mirroredKeys = Set<String>()

    /// Starts `mirror` where the content is, with the animations it has now; a flight's explicit `beginTime`, in the
    /// mirror's own time, keeps the copy in phase.
    func addMirror(_ mirror: CALayer) {
        self.mirrors.add(mirror)
        Self.write(self.bounds.origin.y, to: mirror)
        for key in self.animationKeys() ?? [] {
            if let animation = self.animation(forKey: key), Self.isMirrored(animation) {
                mirror.add(self.mirrorCopy(of: animation, for: mirror), forKey: key)
            }
        }
    }

    func removeMirror(_ mirror: CALayer) {
        self.mirrors.remove(mirror)
        for key in self.mirroredKeys {
            mirror.removeAnimation(forKey: key)
        }
    }

    override var bounds: CGRect {
        didSet {
            guard self.bounds.origin.y != oldValue.origin.y else {
                return
            }
            for mirror in self.mirrors.allObjects {
                Self.write(self.bounds.origin.y, to: mirror)
            }
        }
    }

    override func add(_ animation: CAAnimation, forKey key: String?) {
        super.add(animation, forKey: key)
        guard let key, Self.isMirrored(animation) else {
            return
        }
        self.mirroredKeys.insert(key)
        for mirror in self.mirrors.allObjects {
            mirror.add(self.mirrorCopy(of: animation, for: mirror), forKey: key)
        }
    }

    override func removeAnimation(forKey key: String) {
        super.removeAnimation(forKey: key)
        guard self.mirroredKeys.remove(key) != nil else {
            return
        }
        for mirror in self.mirrors.allObjects {
            mirror.removeAnimation(forKey: key)
        }
    }

    override func removeAllAnimations() {
        super.removeAllAnimations()
        for key in self.mirroredKeys {
            for mirror in self.mirrors.allObjects {
                mirror.removeAnimation(forKey: key)
            }
        }
        self.mirroredKeys.removeAll()
    }

    /// The animation for `mirror`, without its completion: CoreList's completions are one-shot delegates, and a copy
    /// stopping before the host's (a mirror removed mid-flight) would spend the host's, finalizing the flight early. A
    /// begin time it has (a flight's explicit one, or one a commit resolved) is this layer's time, and the mirror gets it
    /// in its own, which differs under any superlayer's `speed`, `timeOffset` or `beginTime` (`MotionClock`); 0 resolves
    /// at the commit on the mirror's clock, as on this one.
    private func mirrorCopy(of animation: CAAnimation, for mirror: CALayer) -> CAAnimation {
        guard let copy = animation.copy() as? CAAnimation else {
            return animation
        }
        copy.delegate = nil
        if copy.beginTime != 0.0 {
            copy.beginTime = mirror.convertTime(animation.beginTime, from: self)
        }
        return copy
    }

    private static func isMirrored(_ animation: CAAnimation) -> Bool {
        return (animation as? CAPropertyAnimation)?.keyPath == Self.mirroredKeyPath
    }

    /// The origin alone: the mirror keeps its own size. A view-backed mirror takes no implicit animation for it.
    private static func write(_ originY: CGFloat, to mirror: CALayer) {
        var bounds = mirror.bounds
        bounds.origin.y = originY
        mirror.bounds = bounds
    }
}
