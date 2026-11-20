import XCTest
import CoreGraphics
@testable import ProfileModel

final class ProfilePullTests: XCTestCase {
    func test_pullResistance_prototypesCurve() {
        XCTAssertEqual(profilePullResistance(120.0), 55.0, accuracy: 0.0001)
        XCTAssertEqual(profilePullResistance(600.0), 165.0, accuracy: 0.0001)
        XCTAssertEqual(profilePullDistance(forStretch: profilePullResistance(100.0)), 100.0, accuracy: 0.0001)
    }

    func test_pull_fromRest_downwardStretches() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: 80.0, isExpanded: false).offset, -profilePullResistance(80.0), accuracy: 0.0001)
    }

    func test_pull_crossing120_expandsOnce() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: 121.0, isExpanded: false).toggle, .expand)
        XCTAssertNil(pull.move(translation: 150.0, isExpanded: true).toggle)
    }

    func test_pull_scrolledPage_scrollsThenPulls() {
        var pull = ProfilePull(startOffset: 100.0, maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: 50.0, isExpanded: false).offset, 50.0)   // still scrolling: raw 50
        XCTAssertEqual(pull.move(translation: 150.0, isExpanded: false).offset, -profilePullResistance(50.0), accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: 90.0, isExpanded: false).offset, 10.0)   // back up: scrolls again
    }

    func test_pull_startsMidStretch_continues() {
        var pull = ProfilePull(startOffset: -profilePullResistance(100.0), maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: 0.0, isExpanded: false).offset, -profilePullResistance(100.0), accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: 20.0, isExpanded: false).offset, -55.0, accuracy: 0.0001)
    }

    func test_pull_startsMidStretch_dragUpPastTheTop_scrolls() {
        var pull = ProfilePull(startOffset: -profilePullResistance(100.0), maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: -130.0, isExpanded: false).offset, 30.0, accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: -90.0, isExpanded: false).offset, -profilePullResistance(10.0), accuracy: 0.0001)
    }

    // Past the page's end the page rubber-bands with the top's resistance (UIKit's bounce is off): a page that ends at
    // its collapsed scroll still gives under the finger.
    func test_pull_pastTheEnd_rubberBands() {
        var pull = ProfilePull(startOffset: 100.0, maxOffset: 120.0)
        XCTAssertEqual(pull.move(translation: -50.0, isExpanded: false).offset, 120.0 + profilePullResistance(30.0), accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: -20.0, isExpanded: false).offset, 120.0)
    }

    // A page with tabs ends at the tabs' pin, where today's profile stops dead (its bounce is off there): no rubber band.
    func test_pull_pastThePin_clampsWithTabs() {
        var pull = ProfilePull(startOffset: 100.0, maxOffset: 120.0, rubberBandsAtEnd: false)
        XCTAssertEqual(pull.move(translation: -50.0, isExpanded: false).offset, 120.0)
    }

    // A page left far past its end (content that shrank) starts from a capped overscroll, not from the resistance's
    // asymptote: the drag can bring it back.
    func test_pull_startFarPastTheEnd_isCapped() {
        var pull = ProfilePull(startOffset: 120.0 + 500.0, maxOffset: 120.0)
        let held = pull.move(translation: 0.0, isExpanded: false).offset
        XCTAssertEqual(held, 120.0 + 300.0, accuracy: 0.5)
        XCTAssertLessThan(pull.move(translation: 3000.0, isExpanded: false).offset, held)
    }

    // A touch on an end overscroll still returning carries on from it.
    func test_pull_startsInTheEndOverscroll_continues() {
        var pull = ProfilePull(startOffset: 120.0 + profilePullResistance(100.0), maxOffset: 120.0)
        XCTAssertEqual(pull.move(translation: 0.0, isExpanded: false).offset, 120.0 + profilePullResistance(100.0), accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: 100.0, isExpanded: false).offset, 120.0, accuracy: 0.0001)
    }

    func test_pull_expandsMidScroll_noJump() {
        var pull = ProfilePull(startOffset: 100.0, maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: 221.0, isExpanded: false), ProfilePullStep(offset: -profilePullResistance(121.0), toggle: .expand))
        XCTAssertEqual(pull.move(translation: 230.0, isExpanded: true).offset, -profilePullResistance(130.0), accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: 50.0, isExpanded: true).offset, 0.0)    // expanded: held at the top, no scroll
    }

    // Closed 50 pt above the top, the page scrolls on from its top in the same drag, without a jump (the user's request,
    // 2026-11-11, over the prototype's "never scrolls": open, close and scroll to the tabs in one pan).
    func test_pull_fromPhoto_up50_collapses_thenScrollsOnFromTheTop() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: -51.0, isExpanded: true), ProfilePullStep(offset: 0.0, toggle: .collapse))
        XCTAssertEqual(pull.move(translation: -52.0, isExpanded: false), ProfilePullStep(offset: 1.0, toggle: nil))
        XCTAssertEqual(pull.move(translation: -200.0, isExpanded: false), ProfilePullStep(offset: 149.0, toggle: nil))
    }

    // One pan from rest: down past 120 opens the photo, up past 50 above the top closes it, on up scrolls the page to its
    // end (the tabs' pin), and back down past 120 below the new top opens it again.
    func test_pull_opensClosesAndScrolls_inOnePan() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 400.0, rubberBandsAtEnd: false)
        XCTAssertEqual(pull.move(translation: 121.0, isExpanded: false).toggle, .expand)
        XCTAssertEqual(pull.move(translation: 150.0, isExpanded: true).offset, -profilePullResistance(150.0), accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: -30.0, isExpanded: true), ProfilePullStep(offset: 0.0, toggle: nil))
        XCTAssertEqual(pull.move(translation: -51.0, isExpanded: true), ProfilePullStep(offset: 0.0, toggle: .collapse))
        XCTAssertEqual(pull.move(translation: -251.0, isExpanded: false), ProfilePullStep(offset: 200.0, toggle: nil))
        XCTAssertEqual(pull.move(translation: -600.0, isExpanded: false), ProfilePullStep(offset: 400.0, toggle: nil))
        XCTAssertEqual(pull.move(translation: 60.0, isExpanded: false).offset, -profilePullResistance(111.0), accuracy: 0.0001)
        XCTAssertEqual(pull.move(translation: 71.0, isExpanded: false).toggle, .expand)
    }

    // After a close the release makes no fling toggle, and a scrolled page goes to the snap.
    func test_pull_end_afterACloseAndScroll_snapGoverns() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        _ = pull.move(translation: -51.0, isExpanded: true)
        let step = pull.move(translation: -151.0, isExpanded: false)
        XCTAssertEqual(step.offset, 100.0)
        XCTAssertEqual(pull.end(translation: -151.0, velocity: 3000.0, offset: step.offset, isExpanded: false), ProfilePullEnd(toggle: nil, releasesStretch: true))
    }

    func test_pull_fromPhoto_downwardStretchesThePhoto() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        XCTAssertEqual(pull.move(translation: 60.0, isExpanded: true).offset, -profilePullResistance(60.0), accuracy: 0.0001)
    }

    func test_pull_end_flingDownExpands() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        let step = pull.move(translation: 60.0, isExpanded: false)
        XCTAssertNil(step.toggle)
        // 60 + 0.2 · 1400 = 340 > 320.
        XCTAssertEqual(pull.end(translation: 60.0, velocity: 1400.0, offset: step.offset, isExpanded: false), ProfilePullEnd(toggle: .expand, releasesStretch: true))
    }

    func test_pull_end_flingUpCollapses() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        let step = pull.move(translation: -30.0, isExpanded: true)
        XCTAssertNil(step.toggle)
        // −30 + 0.2 · (−700) = −170 < −160.
        XCTAssertEqual(pull.end(translation: -30.0, velocity: -700.0, offset: step.offset, isExpanded: true).toggle, .collapse)
    }

    func test_pull_end_afterAToggle_noSecond() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        let step = pull.move(translation: 121.0, isExpanded: false)
        XCTAssertEqual(step.toggle, .expand)
        XCTAssertNil(pull.end(translation: 121.0, velocity: 2000.0, offset: step.offset, isExpanded: true).toggle)
    }

    func test_pull_end_scrolledPage_noToggle() {
        var pull = ProfilePull(startOffset: 300.0, maxOffset: 1000.0)
        let step = pull.move(translation: -20.0, isExpanded: false)
        XCTAssertEqual(step.offset, 320.0)
        XCTAssertNil(pull.end(translation: -20.0, velocity: 3000.0, offset: step.offset, isExpanded: false).toggle)
    }

    func test_pull_end_scrolledStart_slowReleaseJustPastTheTop_noToggle() {
        // A 10 pt pull after 300 pt of scrolling: predicted in pull is 22, not translation's 322.
        var pull = ProfilePull(startOffset: 300.0, maxOffset: 1000.0)
        _ = pull.move(translation: 310.0, isExpanded: false)
        XCTAssertNil(pull.end(translation: 310.0, velocity: 60.0, offset: -profilePullResistance(10.0), isExpanded: false).toggle)
    }

    // MARK: - The pull as the engine's drag mapping (plan 2)

    func test_rawInvertsTheShownOffset() {
        let pull = ProfilePull(startOffset: 0.0, maxOffset: 500.0)
        for offset: CGFloat in [-80.0, 0.0, 120.0, 540.0] {
            XCTAssertEqual(pull.offset(forRaw: pull.raw(forOffset: offset), isExpanded: false), offset, accuracy: 1e-9, "offset \(offset)")
        }
    }

    func test_offsetForRawMatchesMove() {
        var pull = ProfilePull(startOffset: 100.0, maxOffset: 500.0)
        for raw: CGFloat in [100.0, 40.0, 0.0, -30.0, -90.0, -110.0, 0.0, 300.0, 520.0, 600.0] {
            let pure = pull.offset(forRaw: raw, isExpanded: false)
            XCTAssertEqual(pull.move(raw: raw, isExpanded: false).offset, pure, accuracy: 1e-9, "raw \(raw)")
        }
    }

    func test_moveTranslationIsMoveRaw() {
        var a = ProfilePull(startOffset: 40.0, maxOffset: 500.0)
        var b = ProfilePull(startOffset: 40.0, maxOffset: 500.0)
        let start = b.raw(forOffset: 40.0)
        for translation: CGFloat in [0.0, 30.0, 90.0, 170.0, 60.0, -200.0] {
            XCTAssertEqual(a.move(translation: translation, isExpanded: false), b.move(raw: start - translation, isExpanded: false))
        }
    }

    func test_endWithRawAndDragVelocityMatchesTheOldForm() {
        let cases: [(start: CGFloat, translation: CGFloat, velocity: CGFloat, expanded: Bool)] = [
            (0.0, 60.0, 1400.0, false), (0.0, -30.0, -700.0, true), (100.0, -20.0, 3000.0, false),
            (300.0, 310.0, 60.0, false), (0.0, 10.0, 100.0, false), (0.0, 200.0, -50.0, true)
        ]
        for c in cases {
            var a = ProfilePull(startOffset: c.start, maxOffset: 1000.0)
            var b = ProfilePull(startOffset: c.start, maxOffset: 1000.0)
            let stepA = a.move(translation: c.translation, isExpanded: c.expanded)
            let start = b.raw(forOffset: c.start)
            _ = b.move(raw: start - c.translation, isExpanded: c.expanded)
            XCTAssertEqual(
                a.end(translation: c.translation, velocity: c.velocity, offset: stepA.offset, isExpanded: c.expanded),
                b.end(raw: start - c.translation, dragVelocity: -c.velocity, offset: stepA.offset, isExpanded: c.expanded))
        }
    }

    // MARK: - The drag where the pull is off (edit mode, a search): the end's overscroll (2026-11-20)

    func test_clampedDrag_heldAtTheTop_scrollsInTheRange() {
        XCTAssertEqual(profileClampedDragOffset(raw: -40.0, maxOffset: 500.0, rubberBandsAtEnd: true), 0.0)
        XCTAssertEqual(profileClampedDragOffset(raw: 0.0, maxOffset: 500.0, rubberBandsAtEnd: true), 0.0)
        XCTAssertEqual(profileClampedDragOffset(raw: 200.0, maxOffset: 500.0, rubberBandsAtEnd: true), 200.0)
        XCTAssertEqual(profileClampedDragOffset(raw: 500.0, maxOffset: 500.0, rubberBandsAtEnd: true), 500.0)
    }

    func test_clampedDrag_pastTheEnd_rubberBandsAsThePullsEnd_whereThePageHasNoPin() {
        // Settings v2 and the edit page: no tabs pinned at the end, so the end overscrolls as a `UIScrollView`'s does,
        // with the pull's own resistance (the drag past the end in view mode).
        XCTAssertEqual(profileClampedDragOffset(raw: 600.0, maxOffset: 500.0, rubberBandsAtEnd: true), 500.0 + profilePullResistance(100.0), accuracy: 1e-9)
        let pull = ProfilePull(startOffset: 0.0, maxOffset: 500.0)
        XCTAssertEqual(profileClampedDragOffset(raw: 640.0, maxOffset: 500.0, rubberBandsAtEnd: true), pull.offset(forRaw: 640.0, isExpanded: false), accuracy: 1e-9)
        // A page too short to scroll overscrolls from its top.
        XCTAssertEqual(profileClampedDragOffset(raw: 60.0, maxOffset: 0.0, rubberBandsAtEnd: true), profilePullResistance(60.0), accuracy: 1e-9)
    }

    func test_clampedDrag_pastTheEnd_heldWhereTabsArePinned() {
        XCTAssertEqual(profileClampedDragOffset(raw: 600.0, maxOffset: 500.0, rubberBandsAtEnd: false), 500.0)
    }

    func test_clampedDragRaw_invertsTheShownOffset() {
        for offset: CGFloat in [0.0, 120.0, 500.0, 540.0, 600.0] {
            let raw = profileClampedDragRaw(offset: offset, maxOffset: 500.0)
            XCTAssertEqual(profileClampedDragOffset(raw: raw, maxOffset: 500.0, rubberBandsAtEnd: true), offset, accuracy: 1e-9, "offset \(offset)")
        }
    }

    func test_clampedDrag_aboveTheTop_rubberBandsInEditMode() {
        // The edit page has no pull: its top overscrolls as a `UIScrollView`'s, with the pull's resistance.
        XCTAssertEqual(profileClampedDragOffset(raw: -100.0, maxOffset: 500.0, rubberBandsAtEnd: true, rubberBandsAtTop: true), -profilePullResistance(100.0), accuracy: 1e-9)
        XCTAssertEqual(profileClampedDragOffset(raw: 200.0, maxOffset: 500.0, rubberBandsAtEnd: true, rubberBandsAtTop: true), 200.0)
        // A short edit page (no scroll) overscrolls at both ends.
        XCTAssertEqual(profileClampedDragOffset(raw: -40.0, maxOffset: 0.0, rubberBandsAtEnd: true, rubberBandsAtTop: true), -profilePullResistance(40.0), accuracy: 1e-9)
        XCTAssertEqual(profileClampedDragOffset(raw: 40.0, maxOffset: 0.0, rubberBandsAtEnd: true, rubberBandsAtTop: true), profilePullResistance(40.0), accuracy: 1e-9)
    }

    func test_clampedDragRaw_invertsATopOverscroll() {
        for offset: CGFloat in [-120.0, -30.0, 0.0, 80.0, 540.0] {
            let raw = profileClampedDragRaw(offset: offset, maxOffset: 500.0, rubberBandsAtTop: true)
            XCTAssertEqual(profileClampedDragOffset(raw: raw, maxOffset: 500.0, rubberBandsAtEnd: true, rubberBandsAtTop: true), offset, accuracy: 1e-9, "offset \(offset)")
        }
    }

    // MARK: - A drag down from the expanded photo opens the gallery (today's `canOpenAvatarByDragging`, 2026-11-20)

    // 32 pt of stretch is 64.4 pt of finger travel (0.55·d/(1 + d/600) = 32).
    func test_pull_fromThePhoto_stretch32_opensTheGalleryOnce() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0, startsExpanded: true)
        XCTAssertFalse(pull.move(translation: 64.0, isExpanded: true).opensGallery)
        let step = pull.move(translation: 65.0, isExpanded: true)
        XCTAssertTrue(step.opensGallery)
        XCTAssertNil(step.toggle)
        XCTAssertEqual(step.offset, -profilePullResistance(65.0), accuracy: 1e-9)
        XCTAssertFalse(pull.move(translation: 90.0, isExpanded: true).opensGallery)
    }

    func test_pull_fromRest_neverOpensTheGallery() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0)
        XCTAssertFalse(pull.move(translation: 100.0, isExpanded: false).opensGallery)
        // The photo opened in this drag: its stretch is not one from the expanded state.
        XCTAssertEqual(pull.move(translation: 121.0, isExpanded: false).toggle, .expand)
        XCTAssertFalse(pull.move(translation: 300.0, isExpanded: true).opensGallery)
    }

    // The page arms the pull only where a gallery can open (photos in the list, a screen to present it).
    func test_pull_fromThePhoto_withoutAGallery_neverOpensIt() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0, startsExpanded: false)
        XCTAssertFalse(pull.move(translation: 100.0, isExpanded: true).opensGallery)
        XCTAssertFalse(pull.move(translation: 300.0, isExpanded: true).opensGallery)
    }

    func test_pull_fromThePhoto_afterItCloses_neverOpensTheGallery() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0, startsExpanded: true)
        XCTAssertEqual(pull.move(translation: -51.0, isExpanded: true).toggle, .collapse)
        XCTAssertEqual(pull.move(translation: 120.0, isExpanded: false).toggle, .expand)
        XCTAssertFalse(pull.move(translation: 300.0, isExpanded: true).opensGallery)
    }

    // Held at the top while the finger goes up, the photo stays open: back down past 32 pt of stretch still opens the
    // gallery.
    func test_pull_fromThePhoto_upThenDown_opensTheGallery() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0, startsExpanded: true)
        XCTAssertEqual(pull.move(translation: -40.0, isExpanded: true), ProfilePullStep(offset: 0.0, toggle: nil))
        XCTAssertTrue(pull.move(translation: 65.0, isExpanded: true).opensGallery)
    }

    // A drag that catches a stretch still returning (the pull that opened the photo, let go 40 pt down) opens the gallery
    // 32 pt of stretch further than where it began, never at its first move.
    func test_pull_fromThePhoto_caughtOnAStretch_opensTheGallery32Further() {
        var pull = ProfilePull(startOffset: -40.0, maxOffset: 1000.0, startsExpanded: true)
        XCTAssertFalse(pull.move(raw: pull.raw(forOffset: -41.0), isExpanded: true).opensGallery)
        XCTAssertFalse(pull.move(raw: pull.raw(forOffset: -71.9), isExpanded: true).opensGallery)
        XCTAssertTrue(pull.move(raw: pull.raw(forOffset: -72.1), isExpanded: true).opensGallery)
    }

    // The gallery is the drag's one action: its release toggles nothing, even flung up.
    func test_pull_end_afterTheGallery_noToggle() {
        var pull = ProfilePull(startOffset: 0.0, maxOffset: 1000.0, startsExpanded: true)
        let step = pull.move(translation: 65.0, isExpanded: true)
        XCTAssertTrue(step.opensGallery)
        XCTAssertNil(pull.end(translation: 65.0, velocity: -3000.0, offset: step.offset, isExpanded: true).toggle)
    }
}
