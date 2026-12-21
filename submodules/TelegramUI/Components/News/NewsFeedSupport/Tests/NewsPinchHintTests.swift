import XCTest
import QuartzCore
@testable import NewsFeedSupport

/// For you's pinch hint (2026-12-05): the designer's motion spec as a table, the loop built from it, where the row goes
/// and when it shows.
final class NewsPinchHintTests: XCTestCase {
    private typealias Spec = NewsPinchHintSpec

    private func element(_ name: String) -> Spec.Element {
        return Spec.elements.first(where: { $0.name == name })!
    }

    private func track(_ tracks: NewsPinchHintTracks, _ keyPath: String) -> NewsPinchHintTrack {
        return tracks.first(where: { $0.keyPath == keyPath })!.track
    }

    // MARK: The spec's table

    // The page's DET table, in its order: the compact list's first row, its hairline, the middle row that becomes the
    // post, the second hairline, the last row.
    // The hint's separator is inset as the posts' around it: the content column in Expanded, the row inset in
    // Compact, both to the 16 pt right inset.
    func testTheSeparatorIsInsetAsThePostsOfItsMode() {
        let expanded = NewsPinchHintDirection.pinchIn.separatorFrame(width: 402.0, height: 146.0, pixel: 1.0 / 3.0)
        XCTAssertEqual(expanded.minX, NewsExpandedPostMetrics.contentX(leftInset: 0.0))
        XCTAssertEqual(expanded.minX, 54.0)
        XCTAssertEqual(expanded.maxX, 386.0)
        XCTAssertEqual(expanded.maxY, 146.0, accuracy: 0.001)
        let compact = NewsPinchHintDirection.pinchOut.separatorFrame(width: 402.0, height: 146.0, pixel: 1.0 / 3.0)
        XCTAssertEqual(compact.minX, 16.0)
        XCTAssertEqual(compact.maxX, 386.0)
    }

    func testTheTableIsThePagesDetailedVariant() {
        XCTAssertEqual(Spec.elements.map(\.name), ["r1av", "r1nm", "r1l1", "r1l2", "r1th", "sp1", "hav", "hnm", "hl1", "hl2", "hl3", "hth", "sp2", "r3av", "r3nm", "r3l1", "r3l2"])
        XCTAssertEqual(self.element("hth").compact, Spec.Frame(128.0, 38.0, 22.0, 22.0, 5.0, 1.0))
        XCTAssertEqual(self.element("hth").expanded, Spec.Frame(30.0, 47.0, 100.0, 41.0, 7.0, 1.0))
        XCTAssertEqual(self.element("hav").expanded, Spec.Frame(10.0, 8.0, 14.0, 14.0, 7.0, 1.0))
        XCTAssertEqual(self.element("hl3").compact, Spec.Frame(10.0, 54.0, 60.0, 3.5, 1.75, 0.0))
        XCTAssertEqual(self.element("sp1").expanded, Spec.Frame(10.0, -25.0, 140.0, 0.6, 0.3, 0.0))
        XCTAssertEqual(self.element("sp2").expanded, Spec.Frame(10.0, 123.0, 140.0, 0.6, 0.3, 0.0))
        XCTAssertEqual(Spec.stageSize, CGSize(width: 160.0, height: 96.0))
        XCTAssertEqual(Spec.cycleDuration, 3.5, accuracy: 1e-9)
    }

    // The outer rows leave an expanded post 60 pt up and down, transparent; every other element stays visible but hl3.
    func testTheOuterRowsSlideOutAndFade() {
        for element in Spec.elements where element.name.hasPrefix("r1") || element.name.hasPrefix("r3") {
            let dy: CGFloat = element.name.hasPrefix("r1") ? -60.0 : 60.0
            XCTAssertEqual(element.expanded, Spec.Frame(element.compact.x, element.compact.y + dy, element.compact.width, element.compact.height, element.compact.cornerRadius, 0.0), element.name)
            XCTAssertEqual(element.compact.opacity, 1.0, element.name)
        }
    }

    // Every corner radius is at most half its element's height in both states, so the CSS radius (which would clamp)
    // and Core Animation's draw alike, and a linear blend between the states stays within it.
    func testNoCornerRadiusExceedsHalfTheHeight() {
        for element in Spec.elements {
            for frame in [element.compact, element.expanded] {
                XCTAssertLessThanOrEqual(frame.cornerRadius, min(frame.width, frame.height) * 0.5 + 1e-9, element.name)
            }
        }
    }

    // The fingertips on the 31° line through (80, 48): the pinch in starts at ±52 and ends at ±12. The In clip measured B
    // at (124.58, 21.22) before the move and (90.30, 41.82) after it, A at (35.44, 74.78) and (69.70, 54.18).
    func testTheFingertipsAgreeWithTheClip() {
        let pinchIn = NewsPinchHintTimeline(direction: .pinchIn)
        let measured: [(index: Int, atEnd: Bool, x: CGFloat, y: CGFloat)] = [(1, false, 124.58, 21.22), (1, true, 90.30, 41.82), (0, false, 35.44, 74.78), (0, true, 69.70, 54.18)]
        for (index, atEnd, x, y) in measured {
            let point = pinchIn.fingertip(index, atEnd: atEnd)
            XCTAssertEqual(point.x, x, accuracy: 0.05)
            XCTAssertEqual(point.y, y, accuracy: 0.05)
        }
        // The pinch out is the same line the other way.
        let pinchOut = NewsPinchHintTimeline(direction: .pinchOut)
        XCTAssertEqual(pinchOut.fingertip(1, atEnd: false), pinchIn.fingertip(1, atEnd: true))
        XCTAssertEqual(pinchOut.fingertip(0, atEnd: true), pinchIn.fingertip(0, atEnd: false))
    }

    // A trail points from its start point along its fingertip's motion.
    func testTheTrailsPointAlongTheMotion() {
        for direction in [NewsPinchHintDirection.pinchIn, .pinchOut] {
            let timeline = NewsPinchHintTimeline(direction: direction)
            for index in 0 ..< 2 {
                let start = timeline.fingertip(index, atEnd: false)
                let end = timeline.fingertip(index, atEnd: true)
                let angle = timeline.trailAngle(index)
                let length = hypot(end.x - start.x, end.y - start.y)
                XCTAssertEqual(start.x + cos(angle) * length, end.x, accuracy: 1e-6)
                XCTAssertEqual(start.y + sin(angle) * length, end.y, accuracy: 1e-6)
            }
        }
    }

    // MARK: The loop

    // The move's curve reproduces the In clip: the fingertips' progress (radius 52 → 12) measured at 60 fps from the
    // move's start, within 0.01.
    func testTheMoveMatchesTheClip() {
        let measured: [(time: Double, progress: Double)] = [(0.087, 0.030), (0.153, 0.120), (0.187, 0.207), (0.220, 0.320), (0.253, 0.453), (0.287, 0.574), (0.320, 0.672), (0.353, 0.749), (0.420, 0.856), (0.487, 0.924), (0.587, 0.978)]
        let timeline = NewsPinchHintTimeline(direction: .pinchIn)
        let x = self.track(timeline.dotTracks(1), "position.x")
        let start = timeline.fingertip(1, atEnd: false).x
        let end = timeline.fingertip(1, atEnd: true).x
        for (time, progress) in measured {
            let value = x.value(at: timeline.moveStart + time)
            XCTAssertEqual(Double((value - start) / (end - start)), progress, accuracy: 0.01, "\(time)")
        }
    }

    // Every element holds its start until the move, is at its end when the move ends and through the hold, and is back at
    // its start after the reset, for both directions.
    func testElementsMorphOnceAndReset() {
        for direction in [NewsPinchHintDirection.pinchIn, .pinchOut] {
            let timeline = NewsPinchHintTimeline(direction: direction)
            for element in Spec.elements {
                let tracks = timeline.elementTracks(element)
                let start = timeline.startFrame(element)
                let end = timeline.endFrame(element)
                for (keyPath, startValue, endValue) in [("position.x", start.x, end.x), ("position.y", start.y, end.y), ("bounds.size.width", start.width, end.width), ("bounds.size.height", start.height, end.height), ("cornerRadius", start.cornerRadius, end.cornerRadius), ("opacity", start.opacity, end.opacity)] {
                    let track = self.track(tracks, keyPath)
                    XCTAssertEqual(track.value(at: 0.0), startValue, accuracy: 1e-9)
                    XCTAssertEqual(track.value(at: 0.38), startValue, accuracy: 1e-9)
                    XCTAssertEqual(track.value(at: 1.10), endValue, accuracy: 1e-9)
                    XCTAssertEqual(track.value(at: 2.70), endValue, accuracy: 1e-9)
                    XCTAssertEqual(track.value(at: 2.95), startValue, accuracy: 1e-9)
                    XCTAssertEqual(track.value(at: 3.5), startValue, accuracy: 1e-9)
                }
            }
        }
        // Halfway through the move's time the morph's curve is past halfway (0.45, 0, 0.2, 1).
        let hth = self.track(NewsPinchHintTimeline(direction: .pinchOut).elementTracks(self.element("hth")), "bounds.size.width")
        XCTAssertEqual(Double(hth.value(at: 0.38 + 0.36)), 22.0 + 78.0 * Spec.morph.value(at: 0.5), accuracy: 1e-6)
    }

    // The phases: down 0.38, move 0.72, up 0.3, hold 1.3, fade 0.2, rest 0.6.
    func testThePhases() {
        let timeline = NewsPinchHintTimeline(direction: .pinchOut)
        XCTAssertEqual(timeline.moveStart, 0.38, accuracy: 1e-9)
        XCTAssertEqual(timeline.moveEnd, 1.10, accuracy: 1e-9)
        XCTAssertEqual(timeline.fadeStart, 2.70, accuracy: 1e-9)
        XCTAssertEqual(timeline.restStart, 2.90, accuracy: 1e-9)

        // The fingertips appear over 0.2 s from touch down and lift over 0.2 s from the move's end, on CSS's ease.
        let dot = timeline.dotTracks(0)
        let opacity = self.track(dot, "opacity")
        let scale = self.track(dot, "transform.scale")
        XCTAssertEqual(opacity.value(at: 0.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(Double(opacity.value(at: 0.1)), NewsCubicBezier.ease.value(at: 0.5), accuracy: 1e-9)
        XCTAssertEqual(opacity.value(at: 0.2), 1.0, accuracy: 1e-6)
        XCTAssertEqual(opacity.value(at: 1.1), 1.0, accuracy: 1e-6)
        XCTAssertEqual(opacity.value(at: 1.3), 0.0, accuracy: 1e-6)
        XCTAssertEqual(scale.value(at: 0.0), 0.55, accuracy: 1e-6)
        XCTAssertEqual(scale.value(at: 0.2), 1.0, accuracy: 1e-6)
        XCTAssertEqual(scale.value(at: 1.3), 0.55, accuracy: 1e-6)

        // The trails fade in over 0.22 s from the move's start and out over 0.22 s from its end; they grow from 20 to 60.
        let trail = timeline.trailTracks()
        XCTAssertEqual(self.track(trail, "opacity").value(at: 0.38), 0.0, accuracy: 1e-6)
        XCTAssertEqual(self.track(trail, "opacity").value(at: 0.60), 1.0, accuracy: 1e-6)
        XCTAssertEqual(self.track(trail, "opacity").value(at: 1.10), 1.0, accuracy: 1e-6)
        XCTAssertEqual(self.track(trail, "opacity").value(at: 1.32), 0.0, accuracy: 1e-6)
        XCTAssertEqual(self.track(trail, "bounds.size.width").value(at: 0.38), 20.0, accuracy: 1e-6)
        XCTAssertEqual(self.track(trail, "bounds.size.width").value(at: 1.10), 60.0, accuracy: 1e-6)

        // The schematic fades out from 2.7 to 2.9 and back in to 3.1.
        let content = self.track(timeline.contentTracks(), "opacity")
        XCTAssertEqual(content.value(at: 2.7), 1.0, accuracy: 1e-6)
        XCTAssertEqual(content.value(at: 2.9), 0.0, accuracy: 1e-6)
        XCTAssertEqual(content.value(at: 3.1), 1.0, accuracy: 1e-6)
        XCTAssertEqual(content.value(at: 3.5), 1.0, accuracy: 1e-6)
    }

    // The ripples follow their 0.46 s ease-out from touch down and stop where the touch phase ends (0.38 s).
    func testTheRipplesAreCutAtTheMove() {
        let ripple = NewsPinchHintTimeline(direction: .pinchIn).rippleTracks()
        let opacity = self.track(ripple, "opacity")
        let scale = self.track(ripple, "transform.scale")
        for time in [0.0, 0.05, 0.1, 0.2, 0.3, 0.37] {
            let progress = NewsCubicBezier.easeOut.value(at: time / 0.46)
            XCTAssertEqual(Double(opacity.value(at: time)), 1.0 - progress, accuracy: 1e-4, "\(time)")
            XCTAssertEqual(Double(scale.value(at: time)), 0.3 + 0.7 * progress, accuracy: 1e-4, "\(time)")
        }
        XCTAssertEqual(opacity.value(at: 0.5), 0.0, accuracy: 1e-6)
        XCTAssertEqual(opacity.value(at: 3.0), 0.0, accuracy: 1e-6)
    }

    // A curve's prefix is the same motion, renormalised.
    func testABezierPrefixFollowsItsCurve() {
        for curve in [NewsCubicBezier.easeOut, .ease, Spec.morph] {
            for cut in [0.3, 0.826, 0.95] {
                let prefix = curve.prefix(untilX: cut)
                let atCut = curve.value(at: cut)
                for fraction in stride(from: 0.0, through: 1.0, by: 0.1) {
                    XCTAssertEqual(prefix.value(at: fraction) * atCut, curve.value(at: fraction * cut), accuracy: 1e-4)
                }
            }
        }
    }

    // The loops Core Animation plays: one repeating group per layer over the whole cycle, key times rising within it, a
    // curve per segment; a layer with nothing moving gets none.
    func testTheLoopsAreWellFormed() {
        let timeline = NewsPinchHintTimeline(direction: .pinchIn)
        var tracks: [NewsPinchHintTracks] = Spec.elements.map { timeline.elementTracks($0) }
        tracks.append(timeline.dotTracks(0))
        tracks.append(timeline.trailTracks())
        tracks.append(timeline.rippleTracks())
        tracks.append(timeline.contentTracks())
        for layerTracks in tracks {
            guard let group = NewsPinchHintTimeline.makeLoop(layerTracks, beginTime: 10.0) else {
                XCTFail()
                continue
            }
            XCTAssertEqual(group.duration, 3.5, accuracy: 1e-9)
            XCTAssertEqual(group.repeatCount, .infinity)
            XCTAssertEqual(group.beginTime, 10.0)
            XCTAssertFalse(group.isRemovedOnCompletion)
            for case let animation as CAKeyframeAnimation in group.animations ?? [] {
                let keyTimes = (animation.keyTimes ?? []).map(\.doubleValue)
                XCTAssertEqual(keyTimes.first, 0.0)
                XCTAssertEqual(keyTimes.last ?? 0.0, 1.0, accuracy: 1e-9)
                XCTAssertEqual(keyTimes, keyTimes.sorted())
                XCTAssertEqual(animation.values?.count, keyTimes.count)
                XCTAssertEqual(animation.timingFunctions?.count, keyTimes.count - 1)
                XCTAssertEqual(animation.duration, 3.5, accuracy: 1e-9)
            }
        }
        // r1av's x never changes: no animation of it.
        XCTAssertNil(self.track(timeline.elementTracks(self.element("r1av")), "position.x").makeAnimation(keyPath: "position.x"))
        XCTAssertNil(NewsPinchHintTimeline.makeLoop([("opacity", NewsPinchHintTrack.constant(1.0))], beginTime: 0.0))
    }

    // Reduce Motion's still is the end state with the fingertips down at their end points and the trails at full length;
    // the start state, which shows until a loop's first cycle, has them hidden.
    func testTheStills() {
        let timeline = NewsPinchHintTimeline(direction: .pinchOut)
        let end = timeline.still(atEnd: true)
        XCTAssertEqual(end.elements, Spec.elements.map(\.expanded))
        XCTAssertEqual(end.dots, [timeline.fingertip(0, atEnd: true), timeline.fingertip(1, atEnd: true)])
        XCTAssertEqual(end.dotOpacity, 1.0)
        XCTAssertEqual(end.dotScale, 1.0)
        XCTAssertEqual(end.trailLength, 60.0)
        XCTAssertEqual(end.trailOpacity, 1.0)
        XCTAssertEqual(end.rippleOpacity, 0.0)
        let start = timeline.still(atEnd: false)
        XCTAssertEqual(start.elements, Spec.elements.map(\.compact))
        XCTAssertEqual(start.dotOpacity, 0.0)
        XCTAssertEqual(start.trailOpacity, 0.0)
        XCTAssertEqual(start.rippleOpacity, 0.0)
        // The pinch in's still is the compact list.
        XCTAssertEqual(NewsPinchHintTimeline(direction: .pinchIn).still(atEnd: true).elements, Spec.elements.map(\.compact))
    }

    // The colours are the page's light and dark pairs.
    func testThePalettes() {
        XCTAssertEqual(Spec.palette(isDark: false).stage, 0xe6f2ff)
        XCTAssertEqual(Spec.palette(isDark: true).stage, 0x1a2b3e)
        XCTAssertEqual(Spec.palette(isDark: false).color(.media), 0xb8daff)
        XCTAssertEqual(Spec.palette(isDark: true).color(.avatar), 0x115aa5)
        XCTAssertEqual(Spec.palette(isDark: true).accent, 0x0a84ff)
    }

    // MARK: Where the row goes

    // After the first post in Expanded and the second in Compact; only posts count (the interests block does not), and a
    // feed with fewer posts has no hint.
    func testThePlacementCountsPostsOnly() {
        XCTAssertEqual(newsPinchHintRowIndex(isPost: [true, true, true], direction: .pinchIn), 1)
        XCTAssertEqual(newsPinchHintRowIndex(isPost: [true, true, true], direction: .pinchOut), 2)
        XCTAssertEqual(newsPinchHintRowIndex(isPost: [true, false, true, true], direction: .pinchOut), 3)
        XCTAssertEqual(newsPinchHintRowIndex(isPost: [false, true, true], direction: .pinchIn), 2)
        XCTAssertEqual(newsPinchHintRowIndex(isPost: [true, true], direction: .pinchOut), 2)
        XCTAssertNil(newsPinchHintRowIndex(isPost: [true, false], direction: .pinchOut))
        XCTAssertNil(newsPinchHintRowIndex(isPost: [], direction: .pinchIn))
    }

    // MARK: When it shows

    // Nothing before both notices are read.
    func testNothingShowsBeforeTheNoticesAreRead() {
        XCTAssertFalse(NewsPinchHintState().isShown)
        XCTAssertFalse(NewsPinchHintState(pinched: false).isShown)
        XCTAssertFalse(NewsPinchHintState(visits: 0).isShown)
        XCTAssertTrue(NewsPinchHintState(pinched: false, visits: 0).isShown)
    }

    // A visit counts once, the first time the row is seen on it; the third stays until its visit ends, and then the hint
    // is gone.
    func testThreeVisits() {
        var state = NewsPinchHintState(pinched: false, visits: 0)
        for visit in 1 ... 3 {
            XCTAssertTrue(state.isShown)
            XCTAssertEqual(state.seen(), visit)
            XCTAssertNil(state.seen())
            XCTAssertTrue(state.isShown)
            // The stored count read back changes nothing on this visit.
            state.visits = visit
            XCTAssertTrue(state.isShown)
            state.endVisit()
        }
        XCTAssertFalse(state.isShown)
        XCTAssertNil(state.seen())
        // A visit on which the row was never seen does not count.
        var unseen = NewsPinchHintState(pinched: false, visits: 2)
        unseen.endVisit()
        XCTAssertTrue(unseen.isShown)
    }

    // A pinch ends it at once, the third visit's too, and is stored once.
    func testAPinchEndsIt() {
        var state = NewsPinchHintState(pinched: false, visits: 2)
        XCTAssertEqual(state.seen(), 3)
        XCTAssertTrue(state.didPinch())
        XCTAssertFalse(state.isShown)
        XCTAssertFalse(state.didPinch())
        // A pinch before the notices are read counts too.
        var early = NewsPinchHintState()
        XCTAssertTrue(early.didPinch())
        early.visits = 0
        XCTAssertFalse(early.isShown)
    }

    // The debug override shows the hint whatever the notices say, through a pinch, and stores nothing.
    func testTheDebugOverride() {
        var state = NewsPinchHintState(pinched: true, visits: 7, isForced: true)
        XCTAssertTrue(state.isShown)
        XCTAssertNil(state.seen())
        XCTAssertFalse(state.didPinch())
        XCTAssertTrue(NewsPinchHintState(isForced: true).isShown)
    }
}
