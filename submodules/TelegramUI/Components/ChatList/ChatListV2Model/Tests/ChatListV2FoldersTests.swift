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

    // MARK: - Where the list is a tab and the tab bar takes swipes

    private func tabListDirections(folderCount: Int = 3, storyPosting: Bool = true, isRoot: Bool = true, offset: ChatListV2ScrollOffset = .known(54.0), storiesInset: CGFloat = 0.0, moving: Bool = false, firstSelected: Bool = false, lastSelected: Bool = false, editing: Bool = false) -> ChatListV2PagerDirections {
        return chatListV2PagerDirections(folderCount: folderCount, storyPostingAvailable: storyPosting, hasActiveCall: false, isRoot: isRoot, offset: offset, storiesInset: storiesInset, isListMoving: moving, firstFolderSelected: firstSelected, isEditing: editing, lastFolderSelected: lastSelected, leavesOutwardSwipesToTabs: true)
    }

    /// A tab's first and last folder leave the swipe away from the other folders to the tab bar, the middle ones keep
    /// both, moving or not.
    func testATabsOuterFoldersSwipeOnlyTowardsTheOtherFolders() {
        XCTAssertEqual(self.tabListDirections(firstSelected: true), .towardsNext)
        XCTAssertEqual(self.tabListDirections(lastSelected: true), .towardsPrevious)
        XCTAssertEqual(self.tabListDirections(), .both)
        XCTAssertEqual(self.tabListDirections(moving: true, firstSelected: true), .towardsNext)
        XCTAssertEqual(self.tabListDirections(moving: true), .both)
    }

    /// With one folder every swipe is the tab bar's: the story camera's swipe from the left edge gives way.
    func testATabWithOneFolderLeavesEverySwipeToTheTabs() {
        XCTAssertEqual(self.tabListDirections(folderCount: 1, firstSelected: true, lastSelected: true), .none)
        XCTAssertEqual(self.directions(folderCount: 1, storyPosting: true), .rightFromLeftEdge, "a list that is no tab keeps the camera")
    }

    /// At a tab's first folder the pager has no rightward direction, so its drag cannot open the story camera.
    func testATabsFirstFolderDoesNotOpenTheStoryCamera() {
        let directions = self.tabListDirections(firstSelected: true)
        XCTAssertNotEqual(directions, .both)
        XCTAssertNotEqual(directions, .towardsPrevious)
        XCTAssertNotEqual(directions, .rightFromLeftEdge)
        XCTAssertFalse(chatListV2PagerOpensStoryCamera(isCompact: true, firstFolderSelected: true, allowsRightward: false, storyPostingAvailable: true, hasActiveCall: false))
    }

    func testATabListKeepsThePagersOwnRefusals() {
        XCTAssertEqual(self.tabListDirections(isRoot: false), .none)
        XCTAssertEqual(self.tabListDirections(editing: true), .none)
        XCTAssertEqual(self.tabListDirections(offset: .known(-97.0), storiesInset: 96.0), .none)
        XCTAssertEqual(self.tabListDirections(offset: .known(-96.0), storiesInset: 96.0), .both)
    }

    private func tabSwipe(folderCount: Int = 3, isRoot: Bool = true, offset: ChatListV2ScrollOffset = .known(54.0), storiesInset: CGFloat = 0.0, firstSelected: Bool = false, lastSelected: Bool = false, editing: Bool = false, pagerMoving: Bool = false) -> ChatListV2PagerDirections {
        return chatListV2TabSwipeDirections(folderCount: folderCount, isRoot: isRoot, offset: offset, storiesInset: storiesInset, firstFolderSelected: firstSelected, lastFolderSelected: lastSelected, isEditing: editing, isPagerMoving: pagerMoving)
    }

    func testWithoutFoldersTheTabsSwipeBothWays() {
        XCTAssertEqual(self.tabSwipe(folderCount: 1, firstSelected: true, lastSelected: true), .both)
    }

    func testTheTabsSwipeOnlyAwayFromTheOtherFolders() {
        XCTAssertEqual(self.tabSwipe(firstSelected: true), .towardsPrevious)
        XCTAssertEqual(self.tabSwipe(lastSelected: true), .towardsNext)
        XCTAssertEqual(self.tabSwipe(), .none, "a folder in the middle")
    }

    func testTheTabsDoNotSwipeOffThePlainRootList() {
        XCTAssertEqual(self.tabSwipe(folderCount: 1, isRoot: false), .none)
        XCTAssertEqual(self.tabSwipe(folderCount: 1, editing: true), .none)
        XCTAssertEqual(self.tabSwipe(folderCount: 1, pagerMoving: true), .none)
        XCTAssertEqual(self.tabSwipe(folderCount: 1, offset: .known(-97.0), storiesInset: 96.0), .none)
        XCTAssertEqual(self.tabSwipe(folderCount: 1, offset: .known(-96.0), storiesInset: 96.0), .both)
    }

    /// Every swipe is one recognizer's: where a tab's pager swipes a way, the tabs do not, and the other way round.
    func testThePagerAndTheTabsNeverShareADirection() {
        let cases: [(folderCount: Int, first: Bool, last: Bool)] = [(1, true, true), (3, true, false), (3, false, false), (3, false, true), (2, true, false), (2, false, true)]
        for item in cases {
            for moving in [false, true] {
                let pager = self.tabListDirections(folderCount: item.folderCount, moving: moving, firstSelected: item.first, lastSelected: item.last)
                let tabs = self.tabSwipe(folderCount: item.folderCount, firstSelected: item.first, lastSelected: item.last)
                for direction in [ChatListV2PagerDirections.towardsNext, .towardsPrevious] {
                    let pagerTakes = pager == .both || pager == direction
                    let tabsTake = tabs == .both || tabs == direction
                    XCTAssertTrue(pagerTakes != tabsTake, "folders \(item.folderCount), first \(item.first), last \(item.last), moving \(moving), \(direction)")
                }
            }
        }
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
