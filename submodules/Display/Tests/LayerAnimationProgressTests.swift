import XCTest
import UIKit
import Display

/// `layerAnimationTimeFraction(reachingProgress:timingFunction:duration:)`: when an animation built by
/// `CALayer.animate(..., timingFunction:duration:)` has covered a given part of its travel.
///
/// The context menu hands a dismissed message from its overlay copy (drawn above the chat's header and top panels) to
/// the chat-side one (drawn under them) once the message has come half of the way back. Choosing "Select" dismisses
/// it on the chat's 0.4 s `.spring` transition, which covers most of its travel early: timed at half the DURATION, the
/// handoff came when the message was already back in its slot, drawn over the header and the pinned panel.
final class LayerAnimationProgressTests: XCTestCase {
    func testEaseInEaseOutReachesHalfItsTravelAtHalfItsDuration() {
        let fraction = layerAnimationTimeFraction(reachingProgress: 0.5, timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.2)
        XCTAssertEqual(fraction, 0.5, accuracy: 0.01)
    }

    func testLinearReachesEachProgressAtTheSameFractionOfItsDuration() {
        for progress: CGFloat in [0.1, 0.5, 0.9] {
            let fraction = layerAnimationTimeFraction(reachingProgress: progress, timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: 0.3)
            XCTAssertEqual(fraction, Double(progress), accuracy: 0.01)
        }
    }

    // The chat's interface-state transition, `.animated(duration: 0.4, curve: .spring)`, runs on the
    // (0.38, 0.7, 0.125, 1.0) bezier: half of its travel at 21% of its duration, 93% of it at half its duration.
    func testChatSpringTransitionReachesHalfItsTravelEarly() {
        let fraction = layerAnimationTimeFraction(reachingProgress: 0.5, timingFunction: ContainedViewLayoutTransitionCurve.spring.timingFunction, duration: 0.4)
        XCTAssertEqual(fraction, 0.21, accuracy: 0.01)
    }

    // A real spring (`.spring` at 0.5 s is a `CASpringAnimation`) also front-loads its travel, and later progress
    // comes later.
    func testSpringAnimationReachesHalfItsTravelBeforeHalfItsDuration() {
        let timingFunction = ContainedViewLayoutTransitionCurve.spring.timingFunction
        let half = layerAnimationTimeFraction(reachingProgress: 0.5, timingFunction: timingFunction, duration: 0.5)
        let quarter = layerAnimationTimeFraction(reachingProgress: 0.25, timingFunction: timingFunction, duration: 0.5)
        let most = layerAnimationTimeFraction(reachingProgress: 0.9, timingFunction: timingFunction, duration: 0.5)
        XCTAssertGreaterThan(half, 0.0)
        XCTAssertLessThan(half, 0.5)
        XCTAssertLessThan(quarter, half)
        XCTAssertLessThan(half, most)
    }
}
