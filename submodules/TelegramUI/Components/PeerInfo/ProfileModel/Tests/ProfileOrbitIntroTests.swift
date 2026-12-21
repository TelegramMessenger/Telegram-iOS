import XCTest
import CoreGraphics
@testable import ProfileModel

/// The gifts spring in with the profile's open, baked on the render server, and the live orbit takes over as the open
/// looks landed (ProfileScreen/CLAUDE.md, "Gifts on open").
final class ProfileOrbitIntroTests: XCTestCase {
    /// A tap push: the spring from its start, the hand-off when the page is within a point of its place (UIKit's
    /// critically damped spring, response 0.3, on a 402 pt screen).
    func test_aPushSpringsFromItsStartAndHandsOffAtItsLook() {
        let timing = ProfileGiftIntroTiming(openStart: 10.0, open: .push(width: 402.0), reduceMotion: false)
        XCTAssertEqual(timing.springStart ?? -1.0, 10.0, accuracy: 1e-9)
        XCTAssertEqual(timing.handOff, 10.39, accuracy: 0.02)
    }

    /// The chat-title expansion (0.44 s, bounce 0.28): the spring from the pattern's fade (the open spring's progress
    /// 0.6), the hand-off once the page stays within a point of its place.
    func test_anExpansionSpringsFromThePatternFade() {
        let timing = ProfileGiftIntroTiming(openStart: 10.0, open: .expansion(dampingRatio: 0.72, response: 0.44, height: 874.0), reduceMotion: false)
        let fade = profileSpringTime(toReach: 0.6, dampingRatio: 0.72, response: 0.44)
        XCTAssertGreaterThan(fade, 0.08)
        XCTAssertLessThan(fade, 0.16)
        XCTAssertEqual(timing.springStart ?? -1.0, 10.0 + fade, accuracy: 1e-9)
        XCTAssertGreaterThan(timing.handOff, timing.springStart ?? 0.0)
        // After the hand-off the page stays within a point: the oscillator's distance from 1, times the height.
        let omega = 2.0 * Double.pi / 0.44
        let zeta = 0.72
        let omegaD = omega * (1.0 - zeta * zeta).squareRoot()
        var t = timing.handOff - 10.0
        while t < 3.0 {
            let x = exp(-zeta * omega * t) * (cos(omegaD * t) + zeta * omega / omegaD * sin(omegaD * t))
            XCTAssertLessThan(abs(x) * 874.0, 1.0, "at \(t)")
            t += 0.001
        }
    }

    func test_reduceMotionHasNoBakedSpring() {
        let timing = ProfileGiftIntroTiming(openStart: 10.0, open: .push(width: 402.0), reduceMotion: true)
        XCTAssertNil(timing.springStart)
        XCTAssertEqual(timing.handOff, 10.39, accuracy: 0.02)
    }

    /// Coming back to the profile (another appearance) keeps it live.
    func test_phases() {
        var intro = ProfileOrbitIntro()
        XCTAssertEqual(intro.phase, .held)
        intro.springStart = 5.0
        XCTAssertEqual(intro.phase, .baked(springStart: 5.0, handOff: 0.0))
        intro.land()
        XCTAssertEqual(intro.phase, .live)
        intro.springStart = 9.0
        XCTAssertEqual(intro.phase, .live)
    }

    /// Gifts that arrive only after the hand-off (from the network) spring in live when they arrive.
    func test_giftsAfterTheHandOffSpringLive() {
        var intro = ProfileOrbitIntro()
        intro.land()
        XCTAssertEqual(intro.phase, .live)
    }

    func test_aCriticallyDampedLandingIsUnchanged() {
        XCTAssertEqual(profileSpringLandingTime(dampingRatio: 1.0, response: 0.3, distance: 402.0, tolerance: 1.0), 0.39, accuracy: 0.02)
        XCTAssertEqual(profileSpringLandingTime(dampingRatio: 1.0, response: 0.3, distance: 0.5, tolerance: 1.0), 0.0)
    }

    /// The final review: gifts known mid-open (from the network) were baked on the open's origin and appeared at 80–126%
    /// in one frame. A drop baked within the on-time window keeps the open's origin; a later one springs from its bake.
    func test_aCachedPushsBakeKeepsTheOpensOrigin() {
        XCTAssertEqual(profileGiftBakeOrigin(springStart: 100.0, bakeTime: 100.09), 100.0)
    }

    /// The expansion's spring starts at the pattern's fade, after its bake: the bake is on time.
    func test_anExpansionsBakeBeforeItsSpringKeepsTheOpensOrigin() {
        XCTAssertEqual(profileGiftBakeOrigin(springStart: 100.2, bakeTime: 100.03), 100.2)
    }

    func test_aMidOpenBakeSpringsFromItself() {
        XCTAssertEqual(profileGiftBakeOrigin(springStart: 100.0, bakeTime: 100.3), 100.3)
        XCTAssertGreaterThanOrEqual(profileGiftOnTimeBakeWindow, 0.11)
        XCTAssertLessThanOrEqual(profileGiftOnTimeBakeWindow, 0.13)
    }

    /// The deferred M4: only the chat-title expansion's loan replaces a push's intro (the push's viewWillAppear runs first,
    /// in the same turn); a second appearance before landing (a cancelled swipe back) keeps the running intro.
    func test_onlyTheExpansionsLoanReplacesAPushsIntro() {
        var intro = ProfileOrbitIntro()
        XCTAssertTrue(intro.start(.push, springStart: 1.0, handOff: 0.0, isDisappearing: false))
        XCTAssertFalse(intro.start(.push, springStart: 2.0, handOff: 0.0, isDisappearing: false))
        XCTAssertEqual(intro.springStart, 1.0)
        XCTAssertTrue(intro.start(.expansion, springStart: 1.2, handOff: 0.0, isDisappearing: false))
        XCTAssertEqual(intro.springStart, 1.2)
        XCTAssertFalse(intro.start(.expansion, springStart: 3.0, handOff: 0.0, isDisappearing: false))
        XCTAssertFalse(intro.start(.push, springStart: 3.0, handOff: 0.0, isDisappearing: false))
        XCTAssertEqual(intro.springStart, 1.2)
    }

    /// An expansion's close lends the page too: nothing starts while the profile disappears, nor after it landed.
    func test_noIntroStartsWhileTheProfileDisappearsOrAfterItLanded() {
        var intro = ProfileOrbitIntro()
        XCTAssertTrue(intro.start(.push, springStart: 1.0, handOff: 0.0, isDisappearing: false))
        XCTAssertFalse(intro.start(.expansion, springStart: 2.0, handOff: 0.0, isDisappearing: true))
        XCTAssertEqual(intro.springStart, 1.0)
        intro.land()
        XCTAssertFalse(intro.start(.expansion, springStart: 4.0, handOff: 0.0, isDisappearing: false))
        XCTAssertEqual(intro.phase, .live)
    }

    /// The deferred M3: the hand-off's timer waits while a swipe back holds the push; viewDidAppear lands it then.
    func test_theTimerWaitsWhileTheProfileDisappears() {
        var intro = ProfileOrbitIntro()
        XCTAssertTrue(intro.start(.push, springStart: 1.0, handOff: 0.0, isDisappearing: false))
        XCTAssertFalse(intro.landOnTimer(isDisappearing: true))
        XCTAssertEqual(intro.phase, .baked(springStart: 1.0, handOff: 0.0))
        XCTAssertTrue(intro.landOnTimer(isDisappearing: false))
        XCTAssertEqual(intro.phase, .live)
    }

    /// The chat-title expansion's intro lands at the page's return, after the return's layout, never on its timer: the
    /// timer fired about 0.1 s before the return, whose layout then held the live orbit ~100 ms on Simulator B (the drops froze,
    /// then jumped), while the bake on the render server would have gone on through it (2026-11-18).
    func test_anExpansionsIntroWaitsForThePagesReturn() {
        var intro = ProfileOrbitIntro()
        XCTAssertTrue(intro.start(.expansion, springStart: 1.0, handOff: 1.7, isDisappearing: false))
        XCTAssertFalse(intro.landOnTimer(isDisappearing: false))
        XCTAssertEqual(intro.phase, .baked(springStart: 1.0, handOff: 1.7))
        XCTAssertTrue(intro.landsOnReturn)
        intro.land()
        XCTAssertEqual(intro.phase, .live)
    }

    /// A push's intro lands on its timer; only the expansion's waits for a return.
    func test_aPushsIntroLandsOnItsTimer() {
        var intro = ProfileOrbitIntro()
        XCTAssertTrue(intro.start(.push, springStart: 1.0, handOff: 1.4, isDisappearing: false))
        XCTAssertFalse(intro.landsOnReturn)
        XCTAssertTrue(intro.landOnTimer(isDisappearing: false))
        XCTAssertEqual(intro.phase, .live)
    }

    /// The expansion's loan replaces the push's intro started in the same turn: then it waits for the return too.
    func test_anExpansionReplacingAPushWaitsForThePagesReturn() {
        var intro = ProfileOrbitIntro()
        XCTAssertTrue(intro.start(.push, springStart: 1.0, handOff: 1.4, isDisappearing: false))
        XCTAssertTrue(intro.start(.expansion, springStart: 1.1, handOff: 1.8, isDisappearing: false))
        XCTAssertTrue(intro.landsOnReturn)
        XCTAssertFalse(intro.landOnTimer(isDisappearing: false))
    }

    /// The deferred M2: the live orbit's frames reach the screen a frame after they are computed, the render server's
    /// keyframes it replaces had no such delay; the hand-off hands it the spring a frame ahead.
    func test_theHandOffHandsTheSpringAFrameAhead() {
        XCTAssertEqual(profileGiftHandOffSpringTime(now: 10.4, origin: 10.0, frameInterval: 1.0 / 120.0), 0.4 + 1.0 / 120.0, accuracy: 1e-9)
    }

    /// The open's bake runs the drops' motion to the expected hand-off and past it (the gifts' baked motion, 2026-11-18).
    func test_theBakedPhaseCarriesTheHandOff() {
        var intro = ProfileOrbitIntro()
        XCTAssertTrue(intro.start(.push, springStart: 10.0, handOff: 10.39, isDisappearing: false))
        XCTAssertEqual(intro.phase, .baked(springStart: 10.0, handOff: 10.39))
    }

    /// Half a second past the expected hand-off, so a hand-off the main thread delays finds the drops still moving.
    func test_theOpensBakeRunsHalfASecondPastTheHandOff() {
        XCTAssertEqual(profileGiftOpenBakeEnd(handOff: 10.39), 10.89, accuracy: 1e-9)
    }
}
