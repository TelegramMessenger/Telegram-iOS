import Foundation
import CoreGraphics
import Display

/// A spring for `ProfileMotion`, as the prototype names them (`Motion.swift`): SwiftUI's `Spring(duration:bounce:)`,
/// response = duration and damping ratio = 1 − bounce.
public struct ProfileSpring: Equatable {
    public let duration: Double
    public let bounce: Double

    private init(duration: Double, bounce: Double) {
        self.duration = duration
        self.bounce = bounce
    }

    public static func spring(_ duration: Double, bounce: Double) -> ProfileSpring {
        return ProfileSpring(duration: duration, bounce: bounce)
    }

    /// No bounce: critically damped, never past its target.
    public static func smooth(_ duration: Double) -> ProfileSpring {
        return ProfileSpring(duration: duration, bounce: 0.0)
    }
}

/// Something the clock steps besides the springs (slice 8a: the gifts' orbits): called each step with its interval; it
/// returns whether it still needs frames. `wake()` asks for frames again; `invalidate()` removes it.
public final class ProfileMotionTicker {
    fileprivate let tick: (Double) -> Bool
    fileprivate var isActive = true
    fileprivate weak var motion: ProfileMotion?

    fileprivate init(motion: ProfileMotion, tick: @escaping (Double) -> Bool) {
        self.motion = motion
        self.tick = tick
    }

    public func wake() {
        guard let motion = self.motion else {
            return
        }
        self.isActive = true
        motion.needsFrames?()
    }

    public func invalidate() {
        self.isActive = false
        self.motion?.removeTicker(self)
        self.motion = nil
    }
}

/// The profile's motion clock (F §3.1, spec §4.2 item 5): named channels, each a value moving to its target on a
/// spring, stepped once per frame by `ProfileMotionDriver`. A channel aimed somewhere else keeps its velocity; one within
/// its epsilon of the target, and slow enough, lands on it, stops and reports its completion once.
public final class ProfileMotion {
    public enum Key: Hashable {
        /// The photo's expansion, 0 (the avatar) to 1 (the full-width photo); a spring carries it a little past both.
        case expand
        /// The pull's stretch, in points.
        case stretch
        /// The pull's overscroll past the page's end, in points.
        case overscroll
        /// The page's scroll while a release settles it at rest or hidden (F §3.7), in points.
        case scroll
    }

    private struct Channel {
        var value: CGFloat = 0.0
        var velocity: CGFloat = 0.0
        var target: CGFloat = 0.0
        var spring: ProfileSpring?
        var completion: (() -> Void)?
    }

    /// The longest frame the clock advances by: a hitch does not throw a spring far ahead (`Motion.swift`).
    public static let maximumStep: Double = 0.05

    private let reduceMotion: () -> Bool
    private var channels: [Key: Channel] = [:]
    private var tickers: [ProfileMotionTicker] = []

    /// After every step, once the channels moved.
    public var onFrame: (() -> Void)?
    /// When a channel starts moving: the driver's cue to run its display link.
    var needsFrames: (() -> Void)?

    public init(reduceMotion: @escaping () -> Bool) {
        self.reduceMotion = reduceMotion
    }

    public func value(_ key: Key) -> CGFloat {
        return self.channels[key]?.value ?? 0.0
    }

    public func velocity(_ key: Key) -> CGFloat {
        return self.channels[key]?.velocity ?? 0.0
    }

    /// Where the channel is going, or its value when it is still.
    public func target(_ key: Key) -> CGFloat {
        return self.channels[key]?.target ?? 0.0
    }

    public func isRunning(_ key: Key) -> Bool {
        return self.channels[key]?.spring != nil
    }

    /// The spring a moving channel runs on (nil when it is still): with its value, velocity and target, the channel's
    /// whole path ahead (the header baked on the page's timeline, plan 3). Under Reduce Motion it runs without bounce.
    public func spring(_ key: Key) -> ProfileSpring? {
        return self.channels[key]?.spring
    }

    /// Whether springs run without bounce now (Reduce Motion).
    public var isReducingMotion: Bool {
        return self.reduceMotion()
    }

    public var isRunning: Bool {
        return self.channels.values.contains(where: { $0.spring != nil }) || self.tickers.contains(where: { $0.isActive })
    }

    /// Adds a ticker that needs frames from now on.
    public func addTicker(_ tick: @escaping (Double) -> Bool) -> ProfileMotionTicker {
        let ticker = ProfileMotionTicker(motion: self, tick: tick)
        self.tickers.append(ticker)
        self.needsFrames?()
        return ticker
    }

    fileprivate func removeTicker(_ ticker: ProfileMotionTicker) {
        self.tickers.removeAll(where: { $0 === ticker })
    }

    /// Jumps to `value` and stops; a pending completion is dropped.
    public func set(_ key: Key, _ value: CGFloat) {
        self.channels[key] = Channel(value: value, velocity: 0.0, target: value, spring: nil, completion: nil)
    }

    /// Aims the channel at `target` on `spring`. `velocity` (units per second) replaces the current one when given;
    /// otherwise a moving channel keeps its own. `completion` runs once when the channel comes to rest on this target;
    /// a later `animate` or `set` drops it.
    public func animate(_ key: Key, to target: CGFloat, _ spring: ProfileSpring, velocity: CGFloat? = nil, completion: (() -> Void)? = nil) {
        var channel = self.channels[key] ?? Channel()
        channel.target = target
        channel.spring = spring
        if let velocity {
            channel.velocity = velocity
        }
        channel.completion = completion
        self.channels[key] = channel
        self.needsFrames?()
    }

    /// Advances every moving channel by `dt` seconds (at most `maximumStep`), then the active tickers.
    public func step(_ dt: Double) {
        let dt = CGFloat(min(max(dt, 0.0), ProfileMotion.maximumStep))
        let reduceMotion = self.reduceMotion()
        var completions: [() -> Void] = []
        var channelMoved = false
        for (key, current) in self.channels {
            guard let spring = current.spring else {
                continue
            }
            channelMoved = true
            var channel = current
            let bounce = reduceMotion ? 0.0 : spring.bounce
            let state = NavigationTransitionSpring(duration: CGFloat(spring.duration), bounce: CGFloat(bounce)).advance(value: channel.value, velocity: channel.velocity, target: channel.target, time: dt)
            channel.value = state.value
            channel.velocity = state.velocity
            let epsilon = ProfileMotion.epsilon(key)
            if abs(channel.value - channel.target) < epsilon && abs(channel.velocity) < epsilon * 20.0 {
                channel.value = channel.target
                channel.velocity = 0.0
                channel.spring = nil
                if let completion = channel.completion {
                    completions.append(completion)
                }
                channel.completion = nil
            }
            self.channels[key] = channel
        }
        for ticker in self.tickers where ticker.isActive {
            ticker.isActive = ticker.tick(Double(dt))
        }
        // The page's frame (its header pass) only when a channel moved: a ticker lays out its own (8a review I3).
        if channelMoved {
            self.onFrame?()
        }
        for completion in completions {
            completion()
        }
    }

    /// Points for the stretch, fractions for the expansion (`Motion.swift:203-204`).
    static func epsilon(_ key: Key) -> CGFloat {
        switch key {
        case .stretch, .overscroll, .scroll:
            return 0.05
        case .expand:
            return 0.0005
        }
    }
}
