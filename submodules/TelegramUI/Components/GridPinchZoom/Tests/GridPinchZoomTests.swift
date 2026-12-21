import XCTest
import QuartzCore
@testable import GridPinchZoom

final class GridPinchZoomTests: XCTestCase {
    private let columns = [3, 5, 8]

    private func anchor() -> GridZoomAnchor {
        return GridZoomAnchor(key: 0, pointInView: CGPoint(x: 100.0, y: 100.0), relativePosition: CGPoint(x: 0.5, y: 0.5))
    }

    func testScaleOneIsStart() {
        var state = GridPinchState(startColumns: 5, anchor: self.anchor(), columns: self.columns)
        let result = state.update(scale: 1.0)
        XCTAssertEqual(result.from, 5)
        XCTAssertEqual(result.to, 5)
        XCTAssertEqual(result.progress, 0.0, accuracy: 1e-6)
    }

    func testPinchOutReachesThreeThenClamps() {
        var state = GridPinchState(startColumns: 5, anchor: self.anchor(), columns: self.columns)
        var result = state.update(scale: 5.0 / 3.0)
        XCTAssertEqual(result.from, 5)
        XCTAssertEqual(result.to, 3)
        XCTAssertEqual(result.progress, 1.0, accuracy: 1e-6)
        result = state.update(scale: 5.0 / 3.0 * 1.2)
        XCTAssertEqual(result.from, 5)
        XCTAssertEqual(result.to, 3)
        XCTAssertEqual(result.progress, 1.0, accuracy: 1e-6)
        XCTAssertLessThan(state.overshoot, 0.0)
    }

    func testPinchInPassesTwoLevels() {
        var state = GridPinchState(startColumns: 3, anchor: self.anchor(), columns: self.columns)
        var result = state.update(scale: 3.0 / 8.0)
        XCTAssertEqual(result.from, 5)
        XCTAssertEqual(result.to, 8)
        XCTAssertEqual(result.progress, 1.0, accuracy: 1e-6)
        result = state.update(scale: 3.0 / 6.5)
        XCTAssertEqual(result.from, 5)
        XCTAssertEqual(result.to, 8)
        XCTAssertEqual(result.progress, (log(6.5) - log(5.0)) / (log(8.0) - log(5.0)), accuracy: 1e-6)
    }

    func testSettleNearestAndVelocityBias() {
        var state = GridPinchState(startColumns: 5, anchor: self.anchor(), columns: self.columns)
        // progress 0.4 of 5 -> 3
        _ = state.update(scale: exp(0.4 * (log(5.0) - log(3.0))))
        XCTAssertEqual(state.current.progress, 0.4, accuracy: 1e-6)
        XCTAssertEqual(state.settle(velocity: 0.0), 5)
        XCTAssertEqual(state.settle(velocity: 0.6), 3)
        XCTAssertEqual(state.settle(velocity: -0.6), 5)
    }

    func testOvershootIsRubberBanded() {
        var state = GridPinchState(startColumns: 5, anchor: self.anchor(), columns: self.columns)
        let excess: CGFloat = 0.1
        _ = state.update(scale: 5.0 / 3.0 * exp(excess))
        let expected = (1.0 - 1.0 / (excess * 0.55 / 0.12 + 1.0)) * 0.12
        XCTAssertEqual(state.overshoot, -expected, accuracy: 1e-6)
        _ = state.update(scale: 1.0)
        XCTAssertEqual(state.overshoot, 0.0)
        var dense = GridPinchState(startColumns: 5, anchor: self.anchor(), columns: self.columns)
        _ = dense.update(scale: 5.0 / 8.0 / exp(excess))
        XCTAssertEqual(dense.overshoot, expected, accuracy: 1e-6)
    }

    func testProgressVelocityFollowsScaleVelocity() {
        var state = GridPinchState(startColumns: 5, anchor: self.anchor(), columns: self.columns)
        let scale: CGFloat = 1.3
        _ = state.update(scale: scale)
        let current = state.current
        let v: CGFloat = 0.8
        let span = GridPinchState.position(of: current.to) - GridPinchState.position(of: current.from)
        XCTAssertEqual(state.progressVelocity(scaleVelocity: v), -v / scale / span, accuracy: 1e-9)
    }

    func testTargetOffsetKeepsAnchorUnderPoint() {
        let frame = CGRect(x: 10.0, y: 1000.0, width: 80.0, height: 80.0)
        let point = CGPoint(x: 50.0, y: 300.0)
        let relative = GridZoomMath.relativePosition(of: CGPoint(x: 30.0, y: 1020.0), in: frame)
        XCTAssertEqual(relative.x, 0.25, accuracy: 1e-6)
        XCTAssertEqual(relative.y, 0.25, accuracy: 1e-6)
        let offset = GridZoomMath.targetOffset(anchorFrame: frame, pointInView: point, relativePosition: relative, contentHeight: 5000.0, viewportHeight: 800.0)
        XCTAssertEqual(frame.minY + relative.y * frame.height - offset, point.y, accuracy: 1e-6)
    }

    func testTargetOffsetClampsAtEdges() {
        let top = GridZoomMath.targetOffset(anchorFrame: CGRect(x: 0.0, y: 0.0, width: 80.0, height: 80.0), pointInView: CGPoint(x: 10.0, y: 700.0), relativePosition: CGPoint(x: 0.5, y: 0.5), contentHeight: 5000.0, viewportHeight: 800.0)
        XCTAssertEqual(top, 0.0)
        let bottom = GridZoomMath.targetOffset(anchorFrame: CGRect(x: 0.0, y: 4920.0, width: 80.0, height: 80.0), pointInView: CGPoint(x: 10.0, y: 10.0), relativePosition: CGPoint(x: 0.5, y: 0.5), contentHeight: 5000.0, viewportHeight: 800.0)
        XCTAssertEqual(bottom, 4200.0, accuracy: 1e-6)
    }

    func testOpacitiesDenseStaysOpaqueUntilLastQuarter() {
        var o = GridZoomTransition.opacities(progress: 0.5, incomingIsDense: true)
        XCTAssertEqual(o.outgoing, 0.5, accuracy: 1e-6)
        XCTAssertEqual(o.incoming, 1.0, accuracy: 1e-6)
        for step in 0 ... 15 {
            let p = 0.25 + CGFloat(step) * 0.05
            XCTAssertEqual(GridZoomTransition.opacities(progress: p, incomingIsDense: true).incoming, 1.0, accuracy: 1e-6)
            XCTAssertEqual(GridZoomTransition.opacities(progress: 1.0 - p, incomingIsDense: false).outgoing, 1.0, accuracy: 1e-6)
        }
        o = GridZoomTransition.opacities(progress: 0.0, incomingIsDense: true)
        XCTAssertEqual(o.outgoing, 1.0, accuracy: 1e-6)
        XCTAssertEqual(o.incoming, 0.0, accuracy: 1e-6)
        o = GridZoomTransition.opacities(progress: 1.0, incomingIsDense: true)
        XCTAssertEqual(o.outgoing, 0.0, accuracy: 1e-6)
        XCTAssertEqual(o.incoming, 1.0, accuracy: 1e-6)
        o = GridZoomTransition.opacities(progress: 0.5, incomingIsDense: false)
        XCTAssertEqual(o.outgoing, 1.0, accuracy: 1e-6)
        XCTAssertEqual(o.incoming, 0.5, accuracy: 1e-6)
        // Mirrored roles: the same pairs, the incoming one being the sparse one.
        o = GridZoomTransition.opacities(progress: 0.0, incomingIsDense: false)
        XCTAssertEqual(o.outgoing, 1.0, accuracy: 1e-6)
        XCTAssertEqual(o.incoming, 0.0, accuracy: 1e-6)
        o = GridZoomTransition.opacities(progress: 1.0, incomingIsDense: false)
        XCTAssertEqual(o.outgoing, 0.0, accuracy: 1e-6)
        XCTAssertEqual(o.incoming, 1.0, accuracy: 1e-6)
    }

    func testTransformKeepsAnchorFixed() {
        let p = CGPoint(x: 120.0, y: 340.0)
        let c = CGPoint(x: 200.0, y: 400.0)
        let s: CGFloat = 1.7
        let t = GridZoomMath.transform(scaleX: s, scaleY: s, about: p, layerPosition: c)
        let relative = CGPoint(x: p.x - c.x, y: p.y - c.y)
        let mapped = CGPoint(x: t.m11 * relative.x + t.m41, y: t.m22 * relative.y + t.m42)
        XCTAssertEqual(mapped.x, relative.x, accuracy: 1e-9)
        XCTAssertEqual(mapped.y, relative.y, accuracy: 1e-9)
    }

    func testInterruptKeepsPresentedProgress() {
        let outgoing = CALayer()
        let incoming = CALayer()
        let transition = GridZoomTransition(sourceColumns: 5, targetColumns: 3, outgoing: outgoing, outgoingLocalAnchor: CGPoint(x: 50.0, y: 50.0), incoming: incoming, incomingLocalAnchor: CGPoint(x: 50.0, y: 50.0), anchorPoint: CGPoint(x: 100.0, y: 100.0), viewportSize: CGSize(width: 400.0, height: 800.0), scale: 5.0 / 3.0)
        transition.apply(progress: 0.3)
        transition.animate(to: 1.0, velocity: 0.0, completion: {})
        // A layer outside a window has no presentation layer: presentedProgress falls back to the model progress.
        let p = transition.presentedProgress
        transition.interrupt()
        XCTAssertEqual(transition.progress, p, accuracy: 1e-9)
        for layer in [outgoing, incoming] {
            XCTAssertNil(layer.animation(forKey: "gridZoom.transform"))
            XCTAssertNil(layer.animation(forKey: "gridZoom.opacity"))
        }
    }
    // MARK: Fade curves

    func testStandardFadeIsTheDenseUnderSparseCurve() {
        // The default argument and `.standard` give exactly today's curve, sampled across the range.
        for step in 0 ... 20 {
            let p = CGFloat(step) / 20.0
            for incomingIsDense in [true, false] {
                let implicit = GridZoomTransition.opacities(progress: p, incomingIsDense: incomingIsDense)
                let explicit = GridZoomTransition.opacities(progress: p, incomingIsDense: incomingIsDense, fade: .denseUnderSparse(start: 0.75))
                XCTAssertEqual(implicit.outgoing, explicit.outgoing)
                XCTAssertEqual(implicit.incoming, explicit.incoming)
                let clamped = p
                let sparse = incomingIsDense ? 1.0 - clamped : clamped
                let excess = max(0.0, sparse - 0.75) / 0.25
                let dense = 1.0 - excess * excess
                XCTAssertEqual(implicit.outgoing, Float(incomingIsDense ? sparse : dense), accuracy: 1e-6)
                XCTAssertEqual(implicit.incoming, Float(incomingIsDense ? dense : sparse), accuracy: 1e-6)
            }
        }
        XCTAssertEqual(GridZoomFade.standard, .denseUnderSparse(start: GridZoomTransition.denseFadeStart))
    }

    func testWindowFadeValuesInBothDirections() {
        let fade = GridZoomFade.window(lower: 0.45, upper: 0.55)
        for incomingIsDense in [true, false] {
            var o = GridZoomTransition.opacities(progress: 0.0, incomingIsDense: incomingIsDense, fade: fade)
            XCTAssertEqual(o.outgoing, 1.0, accuracy: 1e-6)
            XCTAssertEqual(o.incoming, 0.0, accuracy: 1e-6)
            o = GridZoomTransition.opacities(progress: 0.44, incomingIsDense: incomingIsDense, fade: fade)
            XCTAssertEqual(o.outgoing, 1.0, accuracy: 1e-6)
            XCTAssertEqual(o.incoming, 0.0, accuracy: 1e-6)
            o = GridZoomTransition.opacities(progress: 0.5, incomingIsDense: incomingIsDense, fade: fade)
            XCTAssertEqual(o.outgoing, 0.5, accuracy: 1e-6)
            XCTAssertEqual(o.incoming, 0.5, accuracy: 1e-6)
            o = GridZoomTransition.opacities(progress: 0.56, incomingIsDense: incomingIsDense, fade: fade)
            XCTAssertEqual(o.outgoing, 0.0, accuracy: 1e-6)
            XCTAssertEqual(o.incoming, 1.0, accuracy: 1e-6)
            o = GridZoomTransition.opacities(progress: 1.0, incomingIsDense: incomingIsDense, fade: fade)
            XCTAssertEqual(o.outgoing, 0.0, accuracy: 1e-6)
            XCTAssertEqual(o.incoming, 1.0, accuracy: 1e-6)
            // Extrapolated progress (overshoot past a level) stays clamped.
            o = GridZoomTransition.opacities(progress: -0.2, incomingIsDense: incomingIsDense, fade: fade)
            XCTAssertEqual(o.outgoing, 1.0, accuracy: 1e-6)
            o = GridZoomTransition.opacities(progress: 1.2, incomingIsDense: incomingIsDense, fade: fade)
            XCTAssertEqual(o.incoming, 1.0, accuracy: 1e-6)
        }
    }

    func testWindowFadeNeverDipsAndIsMonotonic() {
        let fade = GridZoomFade.window(lower: 0.45, upper: 0.55)
        var previousIncoming: Float = -1.0
        for step in 0 ... 1000 {
            let p = 0.4 + 0.2 * CGFloat(step) / 1000.0
            let o = GridZoomTransition.opacities(progress: p, incomingIsDense: step % 2 == 0, fade: fade)
            XCTAssertGreaterThanOrEqual(o.outgoing + o.incoming, 1.0 - 1e-6)
            XCTAssertGreaterThanOrEqual(o.incoming, previousIncoming)
            previousIncoming = o.incoming
        }
    }

    func testWindowSettleSamplesTheWindowFinely() {
        // A critically damped settle from 0.3 to 1 (the panel's spring: stiffness 300, mass 1).
        let omega = sqrt(CGFloat(300.0))
        let settling = CGFloat(CASpringAnimation(keyPath: "opacity").settlingDuration)
        let fade = GridZoomFade.window(lower: 0.45, upper: 0.55)
        for (from, to, velocity) in [(CGFloat(0.3), CGFloat(1.0), CGFloat(0.0)), (0.5, 0.0, 0.0), (0.46, 1.0, 20.0)] {
            let samples = GridZoomTransition.windowKeyframeSamples(from: from, to: to, settling: settling, omega: omega, velocity: velocity, fade: fade, evenCount: 24)
            XCTAssertEqual(samples.first?.fraction, 0.0)
            XCTAssertEqual(samples.last?.fraction, 1.0)
            for index in 1 ..< samples.count {
                XCTAssertGreaterThan(samples[index].fraction, samples[index - 1].fraction)
            }
            let inWindow = samples.filter { $0.progress >= 0.45 && $0.progress <= 0.55 }
            XCTAssertGreaterThanOrEqual(inWindow.count, 4, "from \(from) to \(to)")
            // No two consecutive keyframes step the incoming opacity by more than a quarter through the window.
            for index in 1 ..< samples.count {
                let a = GridZoomTransition.opacities(progress: samples[index - 1].progress, incomingIsDense: true, fade: fade).incoming
                let b = GridZoomTransition.opacities(progress: samples[index].progress, incomingIsDense: true, fade: fade).incoming
                XCTAssertLessThanOrEqual(abs(b - a), 0.25, "from \(from) to \(to) at \(index)")
            }
        }
    }

    func testWindowTransitionAppliesTheWindow() {
        let outgoing = CALayer()
        let incoming = CALayer()
        let transition = GridZoomTransition(sourceColumns: 5, targetColumns: 8, outgoing: outgoing, outgoingLocalAnchor: CGPoint(x: 50.0, y: 50.0), incoming: incoming, incomingLocalAnchor: CGPoint(x: 50.0, y: 50.0), anchorPoint: CGPoint(x: 100.0, y: 100.0), viewportSize: CGSize(width: 400.0, height: 800.0), scale: 5.0 / 8.0, fade: .window(lower: 0.45, upper: 0.55))
        transition.apply(progress: 0.3)
        XCTAssertEqual(outgoing.opacity, 1.0, accuracy: 1e-6)
        XCTAssertEqual(incoming.opacity, 0.0, accuracy: 1e-6)
        transition.apply(progress: 0.7)
        XCTAssertEqual(outgoing.opacity, 0.0, accuracy: 1e-6)
        XCTAssertEqual(incoming.opacity, 1.0, accuracy: 1e-6)
        transition.animate(to: 0.0, velocity: 0.0, completion: {})
        let animation = incoming.animation(forKey: "gridZoom.opacity") as? CAKeyframeAnimation
        XCTAssertNotNil(animation)
        XCTAssertGreaterThan(animation?.values?.count ?? 0, 25)
    }
}
