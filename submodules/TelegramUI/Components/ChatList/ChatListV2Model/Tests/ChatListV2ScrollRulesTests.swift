import XCTest
import ChatListV2Model

final class ChatListV2ScrollRulesTests: XCTestCase {
    func test_referenceOffset() {
        XCTAssertEqual(chatListV2ReferenceOffset(insetEdgeOffset: 54, firstRowLoaded: true, hasRows: true, storiesInset: 0), .known(54))
        XCTAssertEqual(chatListV2ReferenceOffset(insetEdgeOffset: 10, firstRowLoaded: true, hasRows: true, storiesInset: 96), .known(-86))
        XCTAssertEqual(chatListV2ReferenceOffset(insetEdgeOffset: 900, firstRowLoaded: false, hasRows: true, storiesInset: 0), .unknown)
        XCTAssertEqual(chatListV2ReferenceOffset(insetEdgeOffset: 0, firstRowLoaded: false, hasRows: false, storiesInset: 0), ChatListV2ScrollOffset.none)
    }

    func test_headerInput_clampsAndSnapsNearZero() {
        XCTAssertEqual(chatListV2HeaderInput(.known(120)), 54)
        XCTAssertEqual(chatListV2HeaderInput(.known(0.05)), 0)
        XCTAssertEqual(chatListV2HeaderInput(.known(-30)), -30)
        XCTAssertEqual(chatListV2HeaderInput(.unknown), 54)
        XCTAssertEqual(chatListV2HeaderInput(ChatListV2ScrollOffset.none), 54)
    }

    func test_releaseStops_slowInsideFoldOrStrip() {
        XCTAssertTrue(chatListV2ReleaseStops(offset: .known(20), velocityPointsPerMs: 0.5, storiesInset: 0))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(20), velocityPointsPerMs: -0.9, storiesInset: 0))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(54), velocityPointsPerMs: 0, storiesInset: 0))
        XCTAssertTrue(chatListV2ReleaseStops(offset: .known(-40), velocityPointsPerMs: 0, storiesInset: 96))
        XCTAssertFalse(chatListV2ReleaseStops(offset: .known(-40), velocityPointsPerMs: 0, storiesInset: 0))
    }

    func test_snapTarget() {
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(26), storiesInset: 0, storiesUnlocked: false), 0)
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(27), storiesInset: 0, storiesUnlocked: false), 54)
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(-50), storiesInset: 96, storiesUnlocked: true), -96)
        XCTAssertEqual(chatListV2SnapTarget(offset: .known(-50), storiesInset: 96, storiesUnlocked: false), 0)
        XCTAssertNil(chatListV2SnapTarget(offset: .known(54), storiesInset: 0, storiesUnlocked: false))
        XCTAssertNil(chatListV2SnapTarget(offset: .known(0), storiesInset: 0, storiesUnlocked: false))
        XCTAssertNil(chatListV2SnapTarget(offset: .unknown, storiesInset: 0, storiesUnlocked: false))
    }

    func test_storiesPull_turnsOnPastMinusOneWhileTracking_offPastFour() {
        var pull = ChatListV2StoriesPull()
        pull.offsetChanged(.known(-0.5), isTracking: true, storiesShown: true)
        XCTAssertEqual(pull.inset, 0)
        pull.offsetChanged(.known(-2), isTracking: true, storiesShown: true)
        XCTAssertEqual(pull.inset, 96)
        XCTAssertTrue(pull.startedAtTop)
        pull.offsetChanged(.known(3), isTracking: false, storiesShown: true)
        XCTAssertEqual(pull.inset, 96)
        pull.offsetChanged(.known(4.5), isTracking: false, storiesShown: true)
        XCTAssertEqual(pull.inset, 0)
        XCTAssertFalse(pull.startedAtTop)
    }

    func test_storiesPull_needsStoriesAndTracking() {
        var pull = ChatListV2StoriesPull()
        pull.offsetChanged(.known(-20), isTracking: true, storiesShown: false)
        XCTAssertEqual(pull.inset, 0)
        pull.offsetChanged(.known(-20), isTracking: false, storiesShown: true)
        XCTAssertEqual(pull.inset, 0)
    }

    func test_storiesPull_unknownTurnsOff_dragBeganKeepsOnlyWhenStartedAtTop() {
        var pull = ChatListV2StoriesPull()
        pull.offsetChanged(.known(-2), isTracking: true, storiesShown: true)
        pull.dragBegan(storiesShown: true)
        XCTAssertEqual(pull.inset, 96)
        pull.offsetChanged(.unknown, isTracking: false, storiesShown: true)
        XCTAssertEqual(pull.inset, 0)
        pull.dragBegan(storiesShown: true)
        XCTAssertEqual(pull.inset, 0)
    }

    func test_allowsAvatarsExpansion() {
        XCTAssertTrue(chatListV2AllowsAvatarsExpansion(startedAtTop: true, storiesUnlocked: false))
        XCTAssertTrue(chatListV2AllowsAvatarsExpansion(startedAtTop: false, storiesUnlocked: true))
        XCTAssertFalse(chatListV2AllowsAvatarsExpansion(startedAtTop: false, storiesUnlocked: false))
    }

    func test_restPin() {
        XCTAssertEqual(chatListV2RestPin(offset: .known(54), isMoving: false), 54)
        XCTAssertEqual(chatListV2RestPin(offset: .known(20), isMoving: false), 20)
        // CoreList pins at its min edge itself.
        XCTAssertNil(chatListV2RestPin(offset: .known(0), isMoving: false))
        XCTAssertNil(chatListV2RestPin(offset: .known(300), isMoving: false))
        XCTAssertNil(chatListV2RestPin(offset: .unknown, isMoving: false))
    }

    func test_restPin_neverWhileMoving() {
        XCTAssertNil(chatListV2RestPin(offset: .known(54), isMoving: true))
    }

    func test_kinks() {
        XCTAssertEqual(ChatListV2HeaderMetrics.kinks(allowsAvatarsExpansion: false), [54, 0])
        XCTAssertEqual(ChatListV2HeaderMetrics.kinks(allowsAvatarsExpansion: true), [54, 0, -61, -65, -96])
    }

    /// `scrollToStories` (CLCN:1986-2002): the strip opens as a pull from the top would, when there are stories.
    func test_storiesPull_expandsProgrammatically() {
        var pull = ChatListV2StoriesPull()
        pull.expand(storiesShown: true)
        XCTAssertEqual(pull.inset, ChatListV2HeaderMetrics.storiesHeight)
        XCTAssertTrue(pull.startedAtTop)
    }

    func test_storiesPull_doesNotExpandWithoutStories() {
        var pull = ChatListV2StoriesPull()
        pull.expand(storiesShown: false)
        XCTAssertEqual(pull.inset, 0.0)
        XCTAssertFalse(pull.startedAtTop)
    }

    /// Stories vanish with the strip open (CLC:2092-2094, `scrollToTopIfStoriesAreExpanded` CLCN:2666-2671): the list
    /// goes to its top and the pull's inset is removed.
    func test_storiesPull_storiesVanishWithTheStripOpen_scrollsToTopAndDropsTheInset() {
        var pull = ChatListV2StoriesPull()
        pull.expand(storiesShown: true)
        XCTAssertTrue(pull.storiesVanished(offset: .known(-96.0)))
        XCTAssertEqual(pull.inset, 0.0)
        // The pull ends: the next drag starts as a fresh one (the old list recomputes `startedScrollingAtUpperBound` at
        // every drag's start, CLN:3288-3297), so a pull from the top turns the inset on again once stories are back.
        XCTAssertFalse(pull.startedAtTop)
    }

    /// With the list at or below its top (the strip folded) nothing moves and the inset stays as it was.
    func test_storiesPull_storiesVanishWithTheStripFolded_doesNothing() {
        var pull = ChatListV2StoriesPull()
        pull.expand(storiesShown: true)
        XCTAssertFalse(pull.storiesVanished(offset: .known(0.0)))
        XCTAssertFalse(pull.storiesVanished(offset: .known(54.0)))
        XCTAssertFalse(pull.storiesVanished(offset: .unknown))
        XCTAssertFalse(pull.storiesVanished(offset: .none))
        XCTAssertEqual(pull.inset, ChatListV2HeaderMetrics.storiesHeight)
    }
}
