import XCTest
import CoreGraphics
import DualRoundVideoModel

/// Deterministic (SplitMix64) so failures are reproducible.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        self.state &+= 0x9E3779B97F4A7C15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

/// The prototype's layout model fuzz test (`Tests/LayoutModel/main.swift`), with its measurements left out. Checks on
/// every 240 Hz frame of random rapid tap sequences: circles never pass through each other, never leave the canvas,
/// the main slot never collapses, the progress ring stays closed, the sticker never jumps, the swap orbit has no
/// kinks, and everything settles exactly into its target.
final class DualRoundVideoLayoutFuzzTests: XCTestCase {
    private final class Checker {
        var violations: [String] = []
        var history: [String] = []
        var prevTime: Double?

        func check(_ a: DualRoundVideoLayoutAnimator, from t0: Double, to t1: Double, prev: inout DualRoundVideoLayout?, label: String) {
            var t = t0
            while t < t1 {
                let l = a.layout(at: t)
                for cam in DualCameraPosition.allCases {
                    let it = l[cam]
                    guard it.alpha > 0.01, it.rotationY == 0 else {
                        continue
                    }
                    let f = it.frame
                    // The frame is the canvas: the circle's square and the margin around it.
                    let m = DualRoundVideoLayout.canvasInset
                    if f.minX < -m - 0.002 || f.minY < -m - 0.002 || f.maxX > 1.0 + m + 0.002 || f.maxY > 1.0 + m + 0.002 {
                        self.violations.append("\(label) t=\(String(format: "%.3f", t)) \(cam) leaves frame \(f)")
                    }
                }
                let biggest = DualCameraPosition.allCases.map { l[$0] }.filter { $0.alpha > 0.01 }.map { $0.scale }.max() ?? 0
                // The swap orbit shrinks both circles to ~0.46 halfway; nothing else may shrink the main slot.
                if biggest < 0.42 {
                    self.violations.append("\(label) t=\(String(format: "%.3f", t)) composition collapsed to \(biggest) after [\(self.history.suffix(2).joined(separator: " -> "))]")
                }
                if let p = prev {
                    let b = l.back, f = l.front
                    let visible = b.alpha > 0.01 && f.alpha > 0.01 && b.rotationY == 0 && f.rotationY == 0
                    let orderChanged = (p.back.zIndex < p.front.zIndex) != (b.zIndex < f.zIndex)
                    if visible && orderChanged {
                        let gap = hypot(b.center.x - f.center.x, b.center.y - f.center.y) - b.radius - f.radius
                        // Allowed: apart (corner pocket, middle of the swap orbit), or exactly coincident (sticker
                        // peel). One 240 Hz frame of the fastest crossing moves sizes by up to ~0.04.
                        let coincident = hypot(b.center.x - f.center.x, b.center.y - f.center.y) < 0.03 && abs(b.scale - f.scale) < 0.04
                        if gap < 0 && !coincident {
                            self.violations.append("\(label) t=\(String(format: "%.3f", t)) layers swapped while overlapping (gap \(gap)) after [\(self.history.suffix(3).joined(separator: " -> "))] back s=\(b.scale) z=\(b.zIndex) front s=\(f.scale) z=\(f.zIndex)")
                        }
                        if coincident {
                            // The picture must not jump: the two blends right before and after must match.
                            let before = p.back.zIndex > p.front.zIndex ? p.back.alpha : p.front.alpha
                            let after = l.back.zIndex > l.front.zIndex ? l.back.alpha : l.front.alpha
                            if abs(before - (1.0 - after)) > 0.1 && abs(before - after) > 0.1 {
                                self.violations.append("\(label) t=\(String(format: "%.3f", t)) cross-dissolve jumps (\(before) -> \(after))")
                            }
                        }
                    }
                    // The progress ring: a closed, unbroken outline inside the frame.
                    let side: CGFloat = 370.0
                    let ring = l.ringOutline(side: side, inset: 5.0, gap: 5.0, fillet: 8.0)
                    var worst: CGFloat = 0.0
                    for i in 1 ..< ring.count {
                        worst = max(worst, hypot(ring[i].x - ring[i - 1].x, ring[i].y - ring[i - 1].y))
                    }
                    let closing = hypot(ring[0].x - ring[ring.count - 1].x, ring[0].y - ring[ring.count - 1].y)
                    if worst > 4.0 || closing > 1.0 {
                        self.violations.append("\(label) t=\(String(format: "%.3f", t)) ring outline broken (step \(worst), closing \(closing))")
                    }
                    let margin = side * DualRoundVideoLayout.canvasInset + 1.0
                    if ring.contains(where: { $0.x < -margin || $0.y < -margin || $0.x > side + margin || $0.y > side + margin }) {
                        self.violations.append("\(label) t=\(String(format: "%.3f", t)) ring leaves frame")
                    }
                }
                // Smoothness: the sticker never jumps (the finger may drive it as it likes).
                if let flip = l.stickerFlip, !label.hasSuffix("drag"), let p = prev?.stickerFlip, p.oldFace == flip.oldFace, let lastT = self.prevTime, t - lastT > 1.0 / 480.0 {
                    let speed = (flip.progress - p.progress) / CGFloat(t - lastT)
                    if abs(speed) > 14.0 {
                        self.violations.append("\(label) t=\(String(format: "%.3f", t)) sticker jumps \(p.progress) -> \(flip.progress) after [\(self.history.suffix(3).joined(separator: " -> "))]")
                    }
                }
                self.prevTime = t
                prev = l
                t += 1.0 / 240.0
            }
        }
    }

    /// Random sequences run. The prototype runs 400 at `-O`; at `-Onone` one sequence costs ~0.18 s of CPU (measured
    /// 2026-12-09), so 150 keep the test under 60 s with every check of every frame kept.
    private static let runCount = 150

    func testRandomTapSequencesHaveNoViolations() {
        var rng = SeededGenerator(state: 42)
        let checker = Checker()

        // The swap's orbit has no kinks: the circles' centres never change speed abruptly.
        do {
            let a = DualRoundVideoLayoutAnimator(state: DualRoundVideoState(mainCamera: .front, isDualEnabled: true))
            _ = a.setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: true), animated: true, at: 10.0)
            var t = 10.0
            var last: [DualCameraPosition: CGPoint] = [:]
            var lastVelocity: [DualCameraPosition: CGPoint] = [:]
            var worst: (value: CGFloat, at: Double) = (0.0, 0.0)
            while t < 11.0 {
                let l = a.layout(at: t)
                for cam in DualCameraPosition.allCases {
                    let c = l[cam].center
                    if let p = last[cam] {
                        let v = CGPoint(x: (c.x - p.x) * 240.0, y: (c.y - p.y) * 240.0)
                        if let pv = lastVelocity[cam], hypot(v.x - pv.x, v.y - pv.y) > worst.value {
                            worst = (hypot(v.x - pv.x, v.y - pv.y), t)
                        }
                        lastVelocity[cam] = v
                    }
                    last[cam] = c
                }
                t += 1.0 / 240.0
            }
            if worst.value > 0.8 {
                checker.violations.append("swap orbit kinks: a circle's velocity jumps \(worst.value) sides/s at \(Int((worst.at - 10.0) * 1000)) ms")
            }
        }

        // Random rapid tapping.
        for run in 0 ..< Self.runCount {
            var state = DualRoundVideoState(mainCamera: .front, isDualEnabled: false)
            let a = DualRoundVideoLayoutAnimator(state: state)
            var now = 100.0
            var prev: DualRoundVideoLayout? = nil
            checker.history = []
            checker.prevTime = nil
            for step in 0 ..< 12 {
                let dt = Double.random(in: 0.04 ... 0.35, using: &rng)
                checker.check(a, from: now, to: now + dt, prev: &prev, label: "run \(run) step \(step)")
                now += dt
                var flipDirection: CGPoint?
                switch Int.random(in: 0 ..< 5, using: &rng) {
                case 0:
                    state.isDualEnabled.toggle()
                case 4:
                    // The finger drags the PiP around (past the corners too) and throws it towards a corner.
                    if a.beginPipDrag(at: now) != nil {
                        for _ in 0 ..< Int.random(in: 2 ... 12, using: &rng) {
                            let dragStep = Double.random(in: 0.008 ... 0.05, using: &rng)
                            checker.check(a, from: now, to: now + dragStep, prev: &prev, label: "run \(run) step \(step) pip drag")
                            now += dragStep
                            a.updatePipDrag(center: CGPoint(x: CGFloat.random(in: -0.1 ... 1.1, using: &rng), y: CGFloat.random(in: -0.1 ... 1.1, using: &rng)), at: now)
                        }
                        let corner = a.endPipDrag(velocity: CGPoint(x: CGFloat.random(in: -6 ... 6, using: &rng), y: CGFloat.random(in: -6 ... 6, using: &rng)), at: now)
                        checker.history.append("pip→\(corner)")
                    }
                case 3:
                    // A swipe on the circle: it turns over by itself (or the circles swap), the way of the swipe.
                    state.mainCamera = state.mainCamera.other
                    let angle = Double.random(in: 0.0 ..< 2.0 * .pi, using: &rng)
                    flipDirection = CGPoint(x: cos(angle), y: sin(angle))
                default:
                    state.mainCamera = state.mainCamera.other
                }
                if let tr = a.setState(state, animated: true, flipDirection: flipDirection, at: now) {
                    checker.history.append("\(tr.kind)@\(Int(dt * 1000))ms")
                }
            }
            checker.check(a, from: now, to: now + 1.5, prev: &prev, label: "run \(run) tail")
            // Must come to rest exactly (otherwise the preview would keep re-rendering sub-pixel changes).
            if a.layout(at: now + 1.6) != a.layout(at: now + 1.7) {
                checker.violations.append("run \(run): layout still changing after it settled")
            }
            // Must settle into the exact target, in the PiP's corner.
            let final = a.layout(at: now + 1.6)
            var target = DualRoundVideoLayout.target(for: state)
            let mirror = a.pipCorner.mirror
            for cam in DualCameraPosition.allCases {
                var item = target[cam]
                item.center = CGPoint(x: 0.5 + (item.center.x - 0.5) * mirror.x, y: 0.5 + (item.center.y - 0.5) * mirror.y)
                if cam == .back {
                    target.back = item
                } else {
                    target.front = item
                }
            }
            for cam in DualCameraPosition.allCases where abs(final[cam].scale - target[cam].scale) > 0.001 || abs(final[cam].center.x - target[cam].center.x) > 0.001 || abs(final[cam].center.y - target[cam].center.y) > 0.001 || final[cam].zIndex != target[cam].zIndex {
                checker.violations.append("run \(run): did not settle to target for \(cam): \(final[cam]) vs \(target[cam])")
            }
        }

        XCTAssertTrue(checker.violations.isEmpty, checker.violations.prefix(12).joined(separator: "\n"))
    }
}
