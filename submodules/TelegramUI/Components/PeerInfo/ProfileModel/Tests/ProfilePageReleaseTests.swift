import XCTest
import CoreGraphics
@testable import ProfileModel

/// The page's release on the engine: today's `scrollViewWillEndDragging` and the pan's `.ended` as one rule.
final class ProfilePageReleaseTests: XCTestCase {
    private func release(offset: CGFloat, velocity: CGFloat = 0.0, projectedRest: CGFloat? = nil, maxOffset: CGFloat = 900.0,
                         isHeld: Bool = true, isPhotoExpanded: Bool = false, snaps: Bool = true,
                         pinnedOffset: CGFloat? = nil, scrollsPastEnd: Bool = false) -> ProfilePageRelease {
        return profilePageRelease(offset: offset, velocity: velocity, projectedRest: projectedRest ?? offset, maxOffset: maxOffset,
                                  isHeld: isHeld, isPhotoExpanded: isPhotoExpanded, snaps: snaps,
                                  collapsedScroll: 140.0, hiddenScroll: 265.0, pinnedOffset: pinnedOffset,
                                  scrollsPastEnd: scrollsPastEnd)
    }

    // The scroll chain (plan 4): past the pin is the pinned tab's content, one combined offset with the page's.

    func test_aChainedReleasePastTheEndIsATabsScroll() {
        XCTAssertEqual(release(offset: 700.0, velocity: 2000.0, projectedRest: 1500.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true), .free, "not the end's overscroll")
        XCTAssertEqual(release(offset: 700.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true), .free, "at rest in the tab")
    }

    func test_aChainedReleaseComingBackShortOfThePinLandsOnIt() {
        XCTAssertEqual(release(offset: 700.0, velocity: -900.0, projectedRest: 530.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true), .decelerate(551.0))
    }

    func test_aChainedReleaseComingBackIntoThePageSnapsAsAtThePin() {
        let fromTheTab = release(offset: 700.0, velocity: -3000.0, projectedRest: 200.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true)
        let fromThePin = release(offset: 551.0, velocity: -3000.0, projectedRest: 200.0, maxOffset: 551.0, pinnedOffset: 551.0)
        XCTAssertEqual(fromTheTab, fromThePin)
        XCTAssertNotEqual(fromTheTab, .free)
    }

    func test_aChainedFlingFromThePageWhoseRestIsInTheTabCarriesOn() {
        // The device's fling up from the hidden stop: the page's own rule landed it on the pin, the chain's carries on.
        XCTAssertEqual(release(offset: 400.0, velocity: 1500.0, projectedRest: 1100.0, maxOffset: 551.0, pinnedOffset: 551.0), .decelerate(551.0), "unchained: onto the pin")
        XCTAssertEqual(release(offset: 400.0, velocity: 1500.0, projectedRest: 1100.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true), .free)
        XCTAssertEqual(release(offset: 200.0, velocity: 3000.0, projectedRest: 900.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true), .free, "from below the hidden stop too")
        XCTAssertEqual(release(offset: 551.0, velocity: 1500.0, projectedRest: 900.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true), .free, "from the pin")
    }

    func test_aChainedReleaseThatRestsInThePageIsThePagesRule() {
        let chained = release(offset: 400.0, velocity: 300.0, projectedRest: 540.0, maxOffset: 551.0, pinnedOffset: 551.0, scrollsPastEnd: true)
        let unchained = release(offset: 400.0, velocity: 300.0, projectedRest: 540.0, maxOffset: 551.0, pinnedOffset: 551.0)
        XCTAssertEqual(chained, unchained)
        XCTAssertEqual(chained, .decelerate(551.0))
    }

    func test_aHeldStretchReturnsToTop() {
        XCTAssertEqual(release(offset: -40.0), .returnToTop)
    }

    func test_aHeldEndOverscrollReturnsToTheEnd() {
        XCTAssertEqual(release(offset: 560.0, maxOffset: 500.0), .returnToEnd(500.0))
    }

    func test_anExpandedPhotoStops() {
        XCTAssertEqual(release(offset: 0.0, isPhotoExpanded: true), .stop)
    }

    func test_belowTheHiddenStopSettles() {
        XCTAssertEqual(release(offset: 50.0), .settle(0.0))
        XCTAssertEqual(release(offset: 200.0), .settle(265.0))
    }

    func test_aboveTheHiddenStopDecelerates() {
        XCTAssertEqual(release(offset: 300.0, velocity: -1500.0, projectedRest: 120.0), .decelerate(265.0))
    }

    func test_nearThePinDeceleratesToIt() {
        XCTAssertEqual(release(offset: 400.0, velocity: 600.0, projectedRest: 530.0, maxOffset: 551.0, pinnedOffset: 551.0), .decelerate(551.0))
    }

    func test_aFreeGlide() {
        XCTAssertEqual(release(offset: 300.0, velocity: 800.0, projectedRest: 450.0, maxOffset: 551.0, pinnedOffset: 551.0), .free)
    }

    func test_withoutSnapsItIsFree() {
        XCTAssertEqual(release(offset: 100.0, isHeld: false, snaps: false), .free)
    }

    func test_aNotHeldReleaseInsideThePageSnaps() {
        XCTAssertEqual(release(offset: 50.0, isHeld: false), .settle(0.0))
    }
}
