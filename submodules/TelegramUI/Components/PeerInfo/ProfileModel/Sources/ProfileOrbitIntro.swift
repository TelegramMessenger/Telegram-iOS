import Foundation
import CoreGraphics

/// Where the profile's gifts are in their intro (ProfileScreen/CLAUDE.md, "Gifts on open"):
/// - `held`: no open is running (or Reduce Motion): their drops are made ready, hidden;
/// - `baked`: the open runs; each drop draws one static frame and orbits and springs in as render-server keyframes
///   from `springStart` (CA time) past the expected `handOff` (`profileGiftOpenBakeEnd`), with no per-frame main-thread
///   work;
/// - `live`: the open looks landed; the live orbit took over at the spring's exact value and velocity, and gifts that
///   arrive later spring in live.
public struct ProfileOrbitIntro: Equatable {
    public enum Phase: Equatable {
        case held
        case baked(springStart: Double, handOff: Double)
        case live
    }

    /// The open an intro runs with.
    public enum Opening: Equatable {
        case push
        /// The chat-title expansion, whose loan comes right after the push's `viewWillAppear`.
        case expansion
    }

    /// The baked spring's origin on the render server's clock (`CACurrentMediaTime`); nil: none.
    public var springStart: Double?
    /// When the open is expected to look landed (`ProfileGiftIntroTiming.handOff`, CA time).
    public var handOff: Double = 0.0
    public private(set) var opening: Opening?
    public private(set) var hasLanded: Bool

    public init() {
        self.springStart = nil
        self.opening = nil
        self.hasLanded = false
    }

    /// An open starts the intro, its spring from `springStart` (nil under Reduce Motion); false: the running intro
    /// stays. Only the chat-title expansion's loan replaces a push's (the push's `viewWillAppear` runs first, in the
    /// same turn); a second appearance before landing (a cancelled swipe back) keeps the running intro, and nothing
    /// starts while the profile disappears (an expansion's close lends the page too) or once it landed.
    public mutating func start(_ opening: Opening, springStart: Double?, handOff: Double, isDisappearing: Bool) -> Bool {
        if self.hasLanded || isDisappearing {
            return false
        }
        if let running = self.opening, !(running == .push && opening == .expansion) {
            return false
        }
        self.opening = opening
        self.springStart = springStart
        self.handOff = handOff
        return true
    }

    /// The chat-title expansion's intro lands when the page is returned, in the turn after the return's layout, not on its
    /// timer nor at `viewDidAppear` while the page is lent: the timer fired about 0.1 s before the return, whose layout
    /// then held the live orbit (~100 ms on Simulator B, debug: the drops froze and jumped), while the bake on the render server
    /// goes on through it.
    public var landsOnReturn: Bool {
        return self.opening == .expansion
    }

    /// The open's hand-off timer: it lands a push's intro, unless a swipe back holds the profile (it is disappearing),
    /// when `viewDidAppear` lands it if the profile stays; an expansion's waits for the page's return (`landsOnReturn`).
    /// True when it landed.
    public mutating func landOnTimer(isDisappearing: Bool) -> Bool {
        if isDisappearing || self.landsOnReturn {
            return false
        }
        self.land()
        return true
    }

    public var phase: Phase {
        if self.hasLanded {
            return .live
        }
        if let springStart = self.springStart {
            return .baked(springStart: springStart, handOff: self.handOff)
        }
        return .held
    }

    /// The open looks landed: the live orbit takes over. Idempotent: a later appearance finds it live.
    public mutating func land() {
        self.hasLanded = true
    }
}

/// How long after the open's spring origin a drop's bake may end and still spring from that origin, starting partway in
/// (the spec's "drops whose draw is late start already partway in": on Simulator B the gifts are known 26–73 ms into the open and
/// the first draws take 10–33 ms). At 0.12 s the spring is at about 68%.
public let profileGiftOnTimeBakeWindow: Double = 0.12

/// The origin of a drop's baked spring-in. On time (`bakeTime` within `profileGiftOnTimeBakeWindow` of the open's
/// `springStart`, or before it, as the expansion's bake is): the open's origin, every such drop springing together.
/// Later (its gift known mid-open, from the network): its own bake, from nothing, so that it never appears at full
/// size in one frame (final review, 2026-11-17).
public func profileGiftBakeOrigin(springStart: Double, bakeTime: Double) -> Double {
    return bakeTime - springStart <= profileGiftOnTimeBakeWindow ? springStart : bakeTime
}

/// How long the open's bake runs past the expected hand-off: a hand-off the main thread delays finds the drops still
/// moving, not frozen at the bake's last frame.
public let profileGiftOpenBakeMargin: Double = 0.5

/// Where the open's bake of the drops' motion ends (CA time).
public func profileGiftOpenBakeEnd(handOff: Double) -> Double {
    return handOff + profileGiftOpenBakeMargin
}

/// The spring's time the hand-off gives the live orbit for a drop sprung from `origin`: a frame past `now`. The live
/// orbit's frames reach the screen a frame after they are computed, while the render server's keyframes it replaces had
/// no such delay (the final review's M2).
public func profileGiftHandOffSpringTime(now: Double, origin: Double, frameInterval: Double) -> Double {
    return now + frameInterval - origin
}

/// When the profile's gifts spring in and when the live orbit takes over, from the open's start (CA time).
public struct ProfileGiftIntroTiming: Equatable {
    public enum Open: Equatable {
        /// A tap push across `width` points: UIKit's critically damped spring, response 0.3
        /// (`NavigationTransitionSpring.noninteractive`).
        case push(width: CGFloat)
        /// The chat-title expansion on its open spring, over the screen's `height`.
        case expansion(dampingRatio: CGFloat, response: CGFloat, height: CGFloat)
    }

    /// The baked spring's origin: the push's start, or the pattern's fade on the expansion (the containers fade in
    /// with the pattern, from the open spring's progress 0.6). Nil under Reduce Motion: no baked spring.
    public let springStart: Double?
    /// When the open looks landed: its page within a point of its place, staying there.
    public let handOff: Double

    public init(openStart: Double, open: Open, reduceMotion: Bool) {
        let start: Double
        switch open {
        case let .push(width):
            start = openStart
            self.handOff = openStart + profileSpringLandingTime(dampingRatio: 1.0, response: 0.3, distance: width, tolerance: 1.0)
        case let .expansion(dampingRatio, response, height):
            start = openStart + profileSpringTime(toReach: 0.6, dampingRatio: dampingRatio, response: response)
            self.handOff = openStart + profileSpringLandingTime(dampingRatio: dampingRatio, response: response, distance: height, tolerance: 1.0)
        }
        self.springStart = reduceMotion ? nil : start
    }
}

/// A spring from 0 at rest toward 1 (`dampingRatio`, `response` as `NavigationTransitionSpring`), its distance from 1
/// `t` seconds in (signed).
private func profileSpringOffset(dampingRatio: Double, response: Double, at t: Double) -> Double {
    let omega0 = 2.0 * Double.pi / response
    if dampingRatio >= 1.0 {
        return (1.0 + omega0 * t) * exp(-omega0 * t)
    }
    let a = dampingRatio * omega0
    let wd = omega0 * (1.0 - dampingRatio * dampingRatio).squareRoot()
    return exp(-a * t) * (cos(wd * t) + a / wd * sin(wd * t))
}

/// When a spring of `dampingRatio` and `response` seconds, carrying a screen `distance` points to its place, comes
/// within `tolerance` points of it for good: there the move looks landed. A tap push runs such a spring (UIKit's,
/// critically damped, response 0.3) and completes only at rest, about 0.56 s, its last 0.17 s moving less than a point
/// (on Simulator B the gifts sprang 0.3 s after it looked done); the chat-title expansion overshoots and settles later still.
public func profileSpringLandingTime(dampingRatio: CGFloat, response: CGFloat, distance: CGFloat, tolerance: CGFloat) -> Double {
    guard distance > tolerance, tolerance > 0.0, response > 0.0 else {
        return 0.0
    }
    let target = Double(tolerance / distance)
    let zeta = Double(dampingRatio)
    let r = Double(response)
    if zeta >= 1.0 {
        // (1 + u)·e^(−u) falls from 1 at u = 0: bisect for where it reaches `target`.
        var low = 0.0
        var high = 60.0
        for _ in 0 ..< 60 {
            let u = (low + high) * 0.5
            if (1.0 + u) * exp(-u) > target {
                low = u
            } else {
                high = u
            }
        }
        return high * r / (2.0 * Double.pi)
    }
    // Underdamped: past its envelope's crossing the offset stays under `target`; the last time it reached it, found
    // stepping back from there, is when it looks landed.
    let omega0 = 2.0 * Double.pi / r
    let a = zeta * omega0
    let wd = omega0 * (1.0 - zeta * zeta).squareRoot()
    let amplitude = (1.0 + (a / wd) * (a / wd)).squareRoot()
    var t = max(0.0, log(amplitude / target) / a)
    let step = 0.0005
    while t > 0.0 && abs(profileSpringOffset(dampingRatio: zeta, response: r, at: t)) < target {
        t -= step
    }
    return max(0.0, t + step)
}

/// The first time a spring from 0 at rest toward 1 (`dampingRatio`, `response` seconds) reaches `fraction`.
public func profileSpringTime(toReach fraction: CGFloat, dampingRatio: CGFloat, response: CGFloat) -> Double {
    let step = 0.0005
    var t = 0.0
    while t < 5.0 {
        if 1.0 - profileSpringOffset(dampingRatio: Double(dampingRatio), response: Double(response), at: t) >= Double(fraction) {
            return t
        }
        t += step
    }
    return t
}
