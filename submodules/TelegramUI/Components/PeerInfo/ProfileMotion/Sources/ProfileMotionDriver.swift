import Foundation
import UIKit
import Display

/// Steps a `ProfileMotion` on the shared display link while any of its channels moves, with the frames' real intervals
/// (slowed by Slow Animations, as every Core Animation animation Display makes). The link exists only while something
/// moves.
public final class ProfileMotionDriver {
    private let motion: ProfileMotion
    private var link: SharedDisplayLinkDriver.Link?
    private var lastTime: Double?

    public init(motion: ProfileMotion) {
        self.motion = motion
        motion.needsFrames = { [weak self] in
            self?.wake()
        }
    }

    deinit {
        self.link?.invalidate()
    }

    /// Runs the link if a channel moves. `ProfileMotion.animate` calls it.
    public func wake() {
        if self.link != nil || !self.motion.isRunning {
            return
        }
        // The first frame advances nothing: the motion starts on screen where it starts.
        self.lastTime = nil
        self.link = SharedDisplayLinkDriver.shared.add(framesPerSecond: .max, { [weak self] _ in
            self?.frame(at: SharedDisplayLinkDriver.shared.lastTargetTimestamp ?? CACurrentMediaTime())
        })
    }

    /// The step between two display link frames, from their target timestamps (final review I5): the frames' own
    /// interval, not the time the callbacks happened to run. The first frame advances nothing.
    static func frameInterval(previousTarget: Double?, target: Double) -> Double {
        guard let previousTarget else {
            return 0.0
        }
        return max(0.0, target - previousTarget)
    }

    private func frame(at time: Double) {
        let dt = ProfileMotionDriver.frameInterval(previousTarget: self.lastTime, target: time)
        self.lastTime = time
        let factor = UIView.animationDurationFactor()
        self.motion.step(factor > 0.0 ? dt / factor : dt)
        if !self.motion.isRunning {
            self.link?.invalidate()
            self.link = nil
            self.lastTime = nil
        }
    }
}
