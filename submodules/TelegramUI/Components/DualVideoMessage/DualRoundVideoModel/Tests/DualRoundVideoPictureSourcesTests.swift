import XCTest
import CoreGraphics
import DualRoundVideoModel

final class DualRoundVideoPictureSourcesTests: XCTestCase {
    private func layout(main: DualCameraPosition, dual: Bool) -> DualRoundVideoLayout {
        return DualRoundVideoLayout.target(for: DualRoundVideoState(mainCamera: main, isDualEnabled: dual))
    }

    private func flipLayout(old: DualCameraPosition, new: DualCameraPosition, progress: CGFloat) -> DualRoundVideoLayout {
        var layout = self.layout(main: old, dual: false)
        layout.stickerFlip = DualRoundVideoStickerFlip(oldFace: old, newFace: new, progress: progress, direction: DualRoundVideoStickerFlip.defaultDirection)
        return layout
    }

    private func weight(_ camera: DualCameraPosition, in layout: DualRoundVideoLayout) -> CGFloat {
        return layout[camera].alpha * layout[camera].scale
    }

    // MARK: The side rule

    func testLeftCameraIsLargerItemOutsideFlip() {
        XCTAssertEqual(self.layout(main: .back, dual: true).leftCamera, .back)
        XCTAssertEqual(self.layout(main: .front, dual: true).leftCamera, .front)

        // Equal alpha × scale: front, whichever the layout calls main.
        var tie = self.layout(main: .back, dual: true)
        tie.front.scale = tie.back.scale
        tie.front.alpha = tie.back.alpha
        XCTAssertEqual(tie.leftCamera, .front)
    }

    func testLeftCameraIsNewFaceDuringFlip() {
        XCTAssertEqual(self.flipLayout(old: .front, new: .back, progress: 0.1).leftCamera, .back)
        XCTAssertEqual(self.flipLayout(old: .back, new: .front, progress: 0.9).leftCamera, .front)
    }

    /// Sessions of random rapid taps, PiP drags and swipes (the fuzz test's generator), sampled at 30 fps as the
    /// recorder's clock camera delivers.
    private func recordedSessions(count: Int) -> [[DualRoundVideoLayout]] {
        var rng = SeededGenerator(state: 7)
        var sessions: [[DualRoundVideoLayout]] = []
        for _ in 0 ..< count {
            var state = DualRoundVideoState(mainCamera: .front, isDualEnabled: false)
            let animator = DualRoundVideoLayoutAnimator(state: state)
            var now = 100.0
            var sampled = now
            var samples: [DualRoundVideoLayout] = []
            let sample = { (until: Double) in
                while sampled <= until {
                    samples.append(animator.layout(at: sampled))
                    sampled += 1.0 / 30.0
                }
            }
            for _ in 0 ..< 12 {
                now += Double.random(in: 0.04 ... 0.35, using: &rng)
                sample(now)
                var flipDirection: CGPoint?
                switch Int.random(in: 0 ..< 5, using: &rng) {
                case 0:
                    state.isDualEnabled.toggle()
                case 4:
                    if animator.beginPipDrag(at: now) != nil {
                        for _ in 0 ..< Int.random(in: 2 ... 12, using: &rng) {
                            now += Double.random(in: 0.008 ... 0.05, using: &rng)
                            sample(now)
                            animator.updatePipDrag(center: CGPoint(x: CGFloat.random(in: -0.1 ... 1.1, using: &rng), y: CGFloat.random(in: -0.1 ... 1.1, using: &rng)), at: now)
                        }
                        _ = animator.endPipDrag(velocity: CGPoint(x: CGFloat.random(in: -6 ... 6, using: &rng), y: CGFloat.random(in: -6 ... 6, using: &rng)), at: now)
                    }
                case 3:
                    state.mainCamera = state.mainCamera.other
                    let angle = Double.random(in: 0.0 ..< 2.0 * .pi, using: &rng)
                    flipDirection = CGPoint(x: cos(angle), y: sin(angle))
                default:
                    state.mainCamera = state.mainCamera.other
                }
                _ = animator.setState(state, animated: true, flipDirection: flipDirection, at: now)
            }
            sample(now + 1.5)
            sessions.append(samples)
        }
        return sessions
    }

    func testSideRuleOverRecordedSessions() {
        var violations: [String] = []
        var trades = 0
        var flipStarts = 0
        for (index, samples) in self.recordedSessions(count: 40).enumerated() {
            for k in 0 ..< samples.count {
                let layout = samples[k]
                let left = layout.leftCamera
                if let flip = layout.stickerFlip {
                    if k == 0 || samples[k - 1].stickerFlip == nil {
                        flipStarts += 1
                        if left != flip.newFace {
                            violations.append("session \(index) frame \(k): a flip's first frame has \(left) left, its new face is \(flip.newFace)")
                        }
                    }
                    continue
                }
                if self.weight(left, in: layout) < self.weight(left.other, in: layout) {
                    violations.append("session \(index) frame \(k): \(left) is left but the smaller item")
                }
                guard k > 0, samples[k - 1].stickerFlip == nil, samples[k - 1].leftCamera != left else {
                    continue
                }
                // A trade outside a flip lands where alpha × scale cross: the gap there is within one frame's change.
                trades += 1
                let previous = samples[k - 1]
                let change = abs(self.weight(.front, in: layout) - self.weight(.front, in: previous)) + abs(self.weight(.back, in: layout) - self.weight(.back, in: previous))
                let gap = abs(self.weight(.front, in: layout) - self.weight(.back, in: layout))
                if gap > change + 1e-9 {
                    violations.append("session \(index) frame \(k): the sides trade \(gap) apart, one frame changes them by \(change)")
                }
            }
        }
        XCTAssertGreaterThan(trades, 10)
        XCTAssertGreaterThan(flipStarts, 10)
        XCTAssertTrue(violations.isEmpty, violations.prefix(12).joined(separator: "\n"))
    }

    // MARK: Picture reach

    func testPictureReach() {
        let heart = DualRoundVideoShape.heart.profile
        XCTAssertNotEqual(heart.extent, CGSize(width: 1.0, height: 1.0), "the heart reaches past the circle")

        var dual = self.layout(main: .front, dual: true)
        dual.shape = heart
        XCTAssertEqual(dual[.back].scale, DualRoundVideoLayout.pipScale, accuracy: 1e-9)
        XCTAssertEqual(dual.pictureReach(of: .back), CGSize(width: 1.0, height: 1.0))
        let main = dual.pictureReach(of: .front)
        XCTAssertEqual(main.width, heart.extent.width, accuracy: 1e-4)
        XCTAssertEqual(main.height, heart.extent.height, accuracy: 1e-4)

        var flip = self.flipLayout(old: .front, new: .back, progress: 0.3)
        flip.shape = heart
        for camera in DualCameraPosition.allCases {
            let reach = flip.pictureReach(of: camera)
            XCTAssertEqual(reach.width, heart.extent.width, accuracy: 1e-9, "\(camera)")
            XCTAssertEqual(reach.height, heart.extent.height, accuracy: 1e-9, "\(camera)")
        }
    }

    // MARK: What is recorded

    /// The file holds a camera's picture only while the layout draws it: one the person did not put on screen is never
    /// recorded.
    func testOnlyACameraOnScreenIsDrawn() {
        let single = self.layout(main: .front, dual: false)
        XCTAssertTrue(single.drawsPicture(of: .front))
        XCTAssertFalse(single.drawsPicture(of: .back), "one camera on screen: the other is not recorded")
        XCTAssertFalse(self.layout(main: .back, dual: false).drawsPicture(of: .front))

        let dual = self.layout(main: .front, dual: true)
        XCTAssertTrue(dual.drawsPicture(of: .front))
        XCTAssertTrue(dual.drawsPicture(of: .back))

        // The silhouette's thresholds: a second camera just starting to come, or all but gone, is not drawn.
        var coming = dual
        coming.back.scale = 0.004
        XCTAssertFalse(coming.drawsPicture(of: .back))
        coming.back.scale = 0.01
        XCTAssertTrue(coming.drawsPicture(of: .back))
        var fading = dual
        fading.back.alpha = 0.004
        XCTAssertFalse(fading.drawsPicture(of: .back))

        // A flip draws both faces, whatever its items say.
        let flip = self.flipLayout(old: .front, new: .back, progress: 0.3)
        XCTAssertTrue(flip.drawsPicture(of: .front))
        XCTAssertTrue(flip.drawsPicture(of: .back))
    }

    // MARK: Picture sources

    /// A frame recorded while the other camera was off screen left its secondary side white: a camera the layout draws
    /// from that side (the second camera coming, a flip's new face starting to show) takes the main side's picture
    /// until a frame holds its own, as the compositor draws a camera that has no picture yet.
    func testACameraTheFrameDidNotRecordTakesTheMainSide() {
        let dual = self.layout(main: .front, dual: true)
        let blank = dual.pictureSources(frameLeft: .front, heldFrameLeft: nil, frameHasSecondary: false)
        XCTAssertEqual(blank[.front], DualRoundVideoPictureSource(frame: .current, side: .main))
        XCTAssertEqual(blank[.back], DualRoundVideoPictureSource(frame: .current, side: .main))
        let held = dual.pictureSources(frameLeft: .front, heldFrameLeft: nil, frameHasSecondary: true)
        XCTAssertEqual(held[.back], DualRoundVideoPictureSource(frame: .current, side: .secondary))

        // A flip whose first refresh shows a frame from before it: the new face was off screen then.
        let flip = self.flipLayout(old: .front, new: .back, progress: 0.05)
        let flipBlank = flip.pictureSources(frameLeft: .front, heldFrameLeft: nil, frameHasSecondary: false)
        XCTAssertEqual(flipBlank[.front], DualRoundVideoPictureSource(frame: .current, side: .main))
        XCTAssertEqual(flipBlank[.back], DualRoundVideoPictureSource(frame: .current, side: .main))
        // The held frame keeps the outgoing face on its main side, which is never blank.
        let flipHeld = flip.pictureSources(frameLeft: .back, heldFrameLeft: .front, frameHasSecondary: false)
        XCTAssertEqual(flipHeld[.front], DualRoundVideoPictureSource(frame: .held, side: .main))
        XCTAssertEqual(flipHeld[.back], DualRoundVideoPictureSource(frame: .current, side: .main))
    }

    func testSourcesFollowFrameNotLayout() {
        // After a swap's midpoint the layout has the back camera left; the frame shown is still an earlier one.
        let layout = self.layout(main: .back, dual: true)
        XCTAssertEqual(layout.leftCamera, .back)
        let sources = layout.pictureSources(frameLeft: .front, heldFrameLeft: .front, frameHasSecondary: true)
        XCTAssertEqual(sources[.front], DualRoundVideoPictureSource(frame: .current, side: .main))
        XCTAssertEqual(sources[.back], DualRoundVideoPictureSource(frame: .current, side: .secondary))
    }

    func testFlipUsesHeldFrameForOldFace() {
        let sources = self.flipLayout(old: .front, new: .back, progress: 0.3).pictureSources(frameLeft: .back, heldFrameLeft: .front, frameHasSecondary: true)
        XCTAssertEqual(sources[.front], DualRoundVideoPictureSource(frame: .held, side: .main))
        XCTAssertEqual(sources[.back], DualRoundVideoPictureSource(frame: .current, side: .main))
    }

    func testFlipWithoutHeldFrameUsesSecondarySide() {
        let sources = self.flipLayout(old: .front, new: .back, progress: 0.3).pictureSources(frameLeft: .back, heldFrameLeft: nil, frameHasSecondary: true)
        XCTAssertEqual(sources[.front], DualRoundVideoPictureSource(frame: .current, side: .secondary))
        XCTAssertEqual(sources[.back], DualRoundVideoPictureSource(frame: .current, side: .main))
    }

    func testFlipIgnoresHeldFrameOfTheOtherCamera() {
        // The frame held is from before an earlier flip (a flip steered, or one right after another): its main side is
        // the incoming camera, not the outgoing one — it is not the outgoing face's picture.
        let sources = self.flipLayout(old: .front, new: .back, progress: 0.3).pictureSources(frameLeft: .back, heldFrameLeft: .back, frameHasSecondary: true)
        XCTAssertEqual(sources[.front], DualRoundVideoPictureSource(frame: .current, side: .secondary))
        XCTAssertEqual(sources[.back], DualRoundVideoPictureSource(frame: .current, side: .main))
    }

    // MARK: The held frame

    private let flips: [ClosedRange<Double>] = [0.95 ... 1.31]

    func testHeldFrameIsLastBeforeFlipStart() {
        var held = DualRoundVideoHeldFrame<String>()
        XCTAssertNil(held.update(clock: 0.9, time: 0.9, frameTime: 0.9, frame: "a", flips: self.flips))
        XCTAssertNil(held.update(clock: 0.933, time: 0.933, frameTime: 0.933, frame: "b", flips: self.flips))
        XCTAssertEqual(held.update(clock: 0.967, time: 0.967, frameTime: 0.967, frame: "c", flips: self.flips), "b")
        XCTAssertEqual(held.update(clock: 1.0, time: 1.0, frameTime: 0.967, frame: "c", flips: self.flips), "b")
        XCTAssertEqual(held.update(clock: 1.3, time: 1.3, frameTime: 1.3, frame: "d", flips: self.flips), "b")
        XCTAssertNil(held.update(clock: 1.4, time: 1.4, frameTime: 1.4, frame: "e", flips: self.flips))
    }

    func testHeldFrameClearsOnBackwardJump() {
        var held = DualRoundVideoHeldFrame<String>()
        _ = held.update(clock: 0.9, time: 0.9, frameTime: 0.9, frame: "a", flips: self.flips)
        XCTAssertEqual(held.update(clock: 1.0, time: 1.0, frameTime: 0.967, frame: "c", flips: self.flips), "a")
        // The loop: back to the start, with no frame yet.
        XCTAssertNil(held.update(clock: 0.2, time: 0.2, frameTime: nil, frame: nil, flips: self.flips))
        // Into the flip with only frames from its start on: nothing to hold.
        XCTAssertNil(held.update(clock: 0.97, time: 0.97, frameTime: 0.967, frame: "c", flips: self.flips))
        // A forward jump past 0.5 s (a seek) forgets too.
        var seeking = DualRoundVideoHeldFrame<String>()
        _ = seeking.update(clock: 0.1, time: 0.1, frameTime: 0.1, frame: "x", flips: self.flips)
        XCTAssertNil(seeking.update(clock: 1.0, time: 1.0, frameTime: 0.99, frame: "y", flips: self.flips))
    }

    func testHeldFrameStaysThroughALateFrame() {
        // The decoder stalls in the flip: the clock goes on while the time drawn falls back to the late frame's own.
        var held = DualRoundVideoHeldFrame<String>()
        _ = held.update(clock: 0.9, time: 0.9, frameTime: 0.9, frame: "a", flips: self.flips)
        XCTAssertEqual(held.update(clock: 1.0, time: 1.0, frameTime: 0.967, frame: "c", flips: self.flips), "a")
        XCTAssertEqual(held.update(clock: 1.12, time: 0.967, frameTime: 0.967, frame: "c", flips: self.flips), "a", "a late frame read as a seek")
        XCTAssertEqual(held.update(clock: 1.15, time: 1.15, frameTime: 1.133, frame: "d", flips: self.flips), "a")
    }

    func testHeldFrameForgetsTheFrameShownBeforeABackwardSeek() {
        // A seek back from 1.6 to 0: until the seek's first frame, the refreshes show the frame from before it (its
        // own time drawn, 1.6, before the next flip) with the clock already at the target.
        let flips: [ClosedRange<Double>] = [0.95 ... 1.31, 2.0 ... 2.36]
        var held = DualRoundVideoHeldFrame<String>()
        XCTAssertNil(held.update(clock: 1.6, time: 1.6, frameTime: 1.6, frame: "before", flips: flips))
        XCTAssertNil(held.update(clock: 0.0, time: 1.6, frameTime: 1.6, frame: "before", flips: flips))
        XCTAssertNil(held.update(clock: 0.033, time: 0.033, frameTime: 0.033, frame: "start", flips: flips))
        XCTAssertNil(held.update(clock: 0.5, time: 0.5, frameTime: 0.5, frame: "middle", flips: flips))
        XCTAssertNil(held.update(clock: 0.9, time: 0.9, frameTime: 0.9, frame: "a", flips: flips))
        XCTAssertEqual(held.update(clock: 1.0, time: 1.0, frameTime: 0.967, frame: "c", flips: flips), "a", "the frame from before the seek held")
    }

    func testHeldFrameForgetsTheFrameShownBeforeASeekIntoAFlip() {
        // A seek from 0.1 into the flip: the frame from before it is no picture of the flip's outgoing face.
        var held = DualRoundVideoHeldFrame<String>()
        XCTAssertNil(held.update(clock: 0.1, time: 0.1, frameTime: 0.1, frame: "before", flips: self.flips))
        XCTAssertNil(held.update(clock: 1.0, time: 0.1, frameTime: 0.1, frame: "before", flips: self.flips))
        XCTAssertNil(held.update(clock: 1.033, time: 1.033, frameTime: 1.0, frame: "in", flips: self.flips), "the frame from before the seek held")
    }
}
