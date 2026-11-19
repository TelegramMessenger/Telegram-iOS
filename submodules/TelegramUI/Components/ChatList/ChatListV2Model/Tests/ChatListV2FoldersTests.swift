import XCTest
import CoreGraphics
@testable import ChatListV2Model

/// Folders and the pager (reference sections 6.3 and 8; `ChatListControllerImpl.reloadFilters`, `ChatListContainerNode`).
final class ChatListV2FoldersTests: XCTestCase {
    // MARK: - Order

    func testAPremiumAccountKeepsTheServersOrder() {
        XCTAssertEqual(chatListV2FolderOrder(items: [.filter(1), .all, .filter(2)], isPremium: true), [.filter(1), .all, .filter(2)])
    }

    func testANonPremiumAccountHasAllChatsFirst() {
        XCTAssertEqual(chatListV2FolderOrder(items: [.filter(1), .all, .filter(2)], isPremium: false), [.all, .filter(1), .filter(2)])
    }

    func testAnUnknownPremiumStateKeepsTheOrder() {
        XCTAssertEqual(chatListV2FolderOrder(items: [.filter(1), .all], isPremium: nil), [.filter(1), .all])
    }

    func testAllChatsIsAddedFirstWhenMissing() {
        XCTAssertEqual(chatListV2FolderOrder(items: [.filter(1), .filter(2)], isPremium: true), [.all, .filter(1), .filter(2)])
    }

    // MARK: - Selection

    func testTheFirstUpdateSelectsTheServersFirstFolder() {
        XCTAssertEqual(chatListV2ResolvedFolderSelection(selected: nil, previousOrder: [], order: [.all, .filter(1)], first: .filter(1)), .filter(1))
    }

    func testAFolderThatStaysStaysSelected() {
        XCTAssertEqual(chatListV2ResolvedFolderSelection(selected: .filter(2), previousOrder: [.all, .filter(1), .filter(2)], order: [.all, .filter(2)], first: .all), .filter(2))
    }

    func testARemovedFolderSelectsTheNearestFolderBeforeIt() {
        XCTAssertEqual(chatListV2ResolvedFolderSelection(selected: .filter(3), previousOrder: [.all, .filter(1), .filter(2), .filter(3)], order: [.all, .filter(1), .filter(2)], first: .all), .filter(2))
    }

    func testARemovedFolderWithNothingBeforeItSelectsAllChats() {
        XCTAssertEqual(chatListV2ResolvedFolderSelection(selected: .filter(1), previousOrder: [.filter(1), .all], order: [.all], first: .all), .all)
    }

    func testARemovedFolderUnknownBeforeSelectsAllChats() {
        XCTAssertEqual(chatListV2ResolvedFolderSelection(selected: .filter(9), previousOrder: [], order: [.all, .filter(1)], first: .all), .all)
    }

    // MARK: - Pages

    func testThePagesAreTheSelectedFolderAndItsNeighbours() {
        XCTAssertEqual(chatListV2PageIds(order: [.all, .filter(1), .filter(2), .filter(3)], selected: .filter(1)), [.all, .filter(1), .filter(2)])
    }

    func testTheFirstFolderHasOneNeighbour() {
        XCTAssertEqual(chatListV2PageIds(order: [.all, .filter(1), .filter(2)], selected: .all), [.all, .filter(1)])
    }

    func testAnUnknownSelectionHasNoPages() {
        XCTAssertEqual(chatListV2PageIds(order: [.all], selected: .filter(4)), [])
    }

    // MARK: - Directions (CLCN:559-589)

    private func directions(folderCount: Int = 3, storyPosting: Bool = false, call: Bool = false, isRoot: Bool = true, offset: ChatListV2ScrollOffset = .known(54.0), storiesInset: CGFloat = 0.0, moving: Bool = false, firstSelected: Bool = false, editing: Bool = false) -> ChatListV2PagerDirections {
        return chatListV2PagerDirections(folderCount: folderCount, storyPostingAvailable: storyPosting, hasActiveCall: call, isRoot: isRoot, offset: offset, storiesInset: storiesInset, isListMoving: moving, firstFolderSelected: firstSelected, isEditing: editing)
    }

    func testSeveralFoldersSwipeBothWays() {
        XCTAssertEqual(self.directions(), .both)
    }

    func testOneFolderWithoutStoryPostingDoesNotSwipe() {
        XCTAssertEqual(self.directions(folderCount: 1), .none)
    }

    func testOneFolderWithStoryPostingSwipesFromTheLeftEdgeOnly() {
        XCTAssertEqual(self.directions(folderCount: 1, storyPosting: true), .rightFromLeftEdge)
    }

    func testOneFolderDuringACallDoesNotSwipe() {
        XCTAssertEqual(self.directions(folderCount: 1, storyPosting: true, call: true), .none)
    }

    func testAPushedListDoesNotSwipe() {
        XCTAssertEqual(self.directions(isRoot: false), .none)
    }

    func testAListPulledPastTheStripDoesNotSwipe() {
        XCTAssertEqual(self.directions(offset: .known(-97.0), storiesInset: 96.0), .none)
        XCTAssertEqual(self.directions(offset: .known(-96.0), storiesInset: 96.0), .both)
    }

    func testAMovingListOnTheFirstFolderSwipesOnlyTowardsTheNext() {
        XCTAssertEqual(self.directions(moving: true, firstSelected: true), .towardsNext)
    }

    func testAMovingListElsewhereSwipesBothWays() {
        XCTAssertEqual(self.directions(moving: true, firstSelected: false), .both)
    }

    func testAMovingListWithOneFolderDoesNotSwipe() {
        XCTAssertEqual(self.directions(folderCount: 1, storyPosting: true, moving: true), .none)
    }

    func testEditModeDoesNotSwipe() {
        XCTAssertEqual(self.directions(editing: true), .none)
    }

    // MARK: - The story camera (CLCN:617-669)

    private func opensCamera(compact: Bool = true, firstSelected: Bool = true, rightward: Bool = true, storyPosting: Bool = true, call: Bool = false) -> Bool {
        return chatListV2PagerOpensStoryCamera(isCompact: compact, firstFolderSelected: firstSelected, allowsRightward: rightward, storyPostingAvailable: storyPosting, hasActiveCall: call)
    }

    func testTheFirstFolderOpensTheStoryCamera() {
        XCTAssertTrue(self.opensCamera())
    }

    func testTheStoryCameraNeedsEveryCondition() {
        XCTAssertFalse(self.opensCamera(compact: false), "a regular-width screen")
        XCTAssertFalse(self.opensCamera(firstSelected: false), "another folder")
        XCTAssertFalse(self.opensCamera(rightward: false), "a list moving: only towards the next folder")
        XCTAssertFalse(self.opensCamera(storyPosting: false))
        XCTAssertFalse(self.opensCamera(call: true))
    }

    /// The camera takes a rightward drag on the first folder: the pages stay instead of banding.
    func testWithTheStoryCameraTheFirstFolderDoesNotMoveRightward() {
        XCTAssertEqual(chatListV2PagerFraction(translation: 100.0, width: 400.0, selectedIndex: 0, maxIndex: 2, storyCamera: true), 0.0)
        XCTAssertEqual(chatListV2PagerFraction(translation: -100.0, width: 400.0, selectedIndex: 0, maxIndex: 2, storyCamera: true), -0.25)
        XCTAssertGreaterThan(chatListV2PagerFraction(translation: 100.0, width: 400.0, selectedIndex: 0, maxIndex: 2, storyCamera: false), 0.0)
    }

    // MARK: - Drag and release

    func testRubberBandFollowsTheReference() {
        XCTAssertEqual(chatListV2PagerRubberBand(0.0), 0.0, accuracy: 1e-9)
        // (1 - 1/(300·0.4/600 + 1))·600 = 100
        XCTAssertEqual(chatListV2PagerRubberBand(300.0), 100.0, accuracy: 1e-9)
    }

    func testTheDragFollowsTheFingerInsideTheFolders() {
        XCTAssertEqual(chatListV2PagerFraction(translation: -100.0, width: 400.0, selectedIndex: 1, maxIndex: 2), -0.25, accuracy: 1e-9)
    }

    func testPastTheFirstFolderTheDragRubberBands() {
        XCTAssertEqual(chatListV2PagerFraction(translation: 300.0, width: 400.0, selectedIndex: 0, maxIndex: 2), 0.25, accuracy: 1e-9)
    }

    func testPastTheLastFolderTheDragRubberBands() {
        XCTAssertEqual(chatListV2PagerFraction(translation: -300.0, width: 400.0, selectedIndex: 2, maxIndex: 2), -0.25, accuracy: 1e-9)
    }

    func testAFastReleaseGoesTheWayOfTravel() {
        XCTAssertEqual(chatListV2PagerReleaseIndex(translation: -30.0, velocity: -50.0, width: 400.0, selectedIndex: 1, maxIndex: 3), 2)
        XCTAssertEqual(chatListV2PagerReleaseIndex(translation: 30.0, velocity: 50.0, width: 400.0, selectedIndex: 1, maxIndex: 3), 0)
    }

    func testAReleaseAgainstTheTravelStays() {
        XCTAssertEqual(chatListV2PagerReleaseIndex(translation: -150.0, velocity: 50.0, width: 400.0, selectedIndex: 1, maxIndex: 3), 1)
    }

    func testASlowReleasePastHalfTheWidthSwitches() {
        XCTAssertEqual(chatListV2PagerReleaseIndex(translation: -250.0, velocity: 0.0, width: 400.0, selectedIndex: 1, maxIndex: 3), 2)
        XCTAssertEqual(chatListV2PagerReleaseIndex(translation: -150.0, velocity: 0.0, width: 400.0, selectedIndex: 1, maxIndex: 3), 1)
    }

    func testAReleaseStopsAtTheEnds() {
        XCTAssertEqual(chatListV2PagerReleaseIndex(translation: -30.0, velocity: -50.0, width: 400.0, selectedIndex: 3, maxIndex: 3), 3)
        XCTAssertEqual(chatListV2PagerReleaseIndex(translation: 30.0, velocity: 50.0, width: 400.0, selectedIndex: 0, maxIndex: 3), 0)
    }

    // MARK: - Matching a neighbour to the header (CLCN:825-842, `ChatListNavigationOffset`)

    func testAnUnfoldedHeaderPutsTheNeighbourAtTheSameOffset() {
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(20.0), other: .known(54.0)), 20.0)
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(-40.0), other: .known(300.0)), -40.0)
    }

    func testAnUnfoldedHeaderLoadsANeighbourScrolledPastItsTop() {
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(0.0), other: .unknown), 0.0)
    }

    func testAFoldedHeaderFoldsANeighbourAtItsTop() {
        XCTAssertEqual(chatListV2MatchedOffset(current: .known(300.0), other: .known(10.0)), 54.0)
        XCTAssertEqual(chatListV2MatchedOffset(current: .unknown, other: .known(0.0)), 54.0)
    }

    func testAFoldedHeaderLeavesAScrolledNeighbour() {
        XCTAssertNil(chatListV2MatchedOffset(current: .known(300.0), other: .known(120.0)))
        XCTAssertNil(chatListV2MatchedOffset(current: .known(54.0), other: .unknown))
    }

    func testAMatchingNeighbourIsLeft() {
        XCTAssertNil(chatListV2MatchedOffset(current: .known(20.0), other: .known(20.0)))
    }

    func testAnEmptyNeighbourIsLeft() {
        XCTAssertNil(chatListV2MatchedOffset(current: .known(20.0), other: .none))
    }
}
