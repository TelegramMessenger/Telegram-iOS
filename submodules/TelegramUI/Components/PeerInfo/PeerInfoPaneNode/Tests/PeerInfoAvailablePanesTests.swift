import XCTest
import PeerInfoPaneNode

/// The profile's tabs, all or nothing (the user's decision, 2026-11-12): until every kind of shared media is known, no
/// tabs at all; then all of them at once. Today's `peerInfoAvailableMediaPanes` rule, for today's screen and v2.
final class PeerInfoAvailablePanesTests: XCTestCase {
    func test_availablePanes_allOrNothing() {
        // Any kind still loading before the first full load: no tabs at all, not the ones already known.
        XCTAssertNil(peerInfoAvailablePanes([(.media, .present), (.files, .loading), (.links, .empty)], loadedOnce: false))
        // Every kind known: all its tabs at once, in order.
        XCTAssertEqual(peerInfoAvailablePanes([(.media, .present), (.files, .empty), (.links, .present)], loadedOnce: false), [.media, .links])
    }

    func test_availablePanes_afterTheFirstFullLoad_keepsShowing() {
        XCTAssertEqual(peerInfoAvailablePanes([(.media, .present), (.files, .loading)], loadedOnce: true), [.media])
    }

    /// A story list never cached (the user's decision, 2026-11-12: "If a profile's story list has never been cached,
    /// then don't wait"): v2 reads it as no stories, today's screen keeps waiting for it.
    func test_storiesKnown_uncached_waitsOnlyWhenAsked() {
        XCTAssertNil(peerInfoStoriesKnown(nil, waitsForUncachedStories: true))
        XCTAssertEqual(peerInfoStoriesKnown(nil, waitsForUncachedStories: false), false)
    }

    func test_storiesKnown_cached_isTheCachedValue() {
        XCTAssertEqual(peerInfoStoriesKnown(true, waitsForUncachedStories: false), true)
        XCTAssertEqual(peerInfoStoriesKnown(false, waitsForUncachedStories: true), false)
    }

    /// The story list's state before its local read (`isCacheRead` false) is not "never cached": v2, which reads an
    /// uncached list as no stories, skips it until the read, so Posts from the cache is in the first data.
    func test_storyListState_beforeTheLocalRead_skippedOnlyWhenNotWaiting() {
        XCTAssertFalse(peerInfoUsesStoryListState(isCacheRead: false, waitsForUncachedStories: false))
        // Today's screen reads it as unknown, as before.
        XCTAssertTrue(peerInfoUsesStoryListState(isCacheRead: false, waitsForUncachedStories: true))
    }

    /// Every state after the read is used, whatever it found and whatever loads after it: a subscriber that attaches late
    /// sees only the latest state (a miss refreshing from the server, say) and must not wait for the server.
    func test_storyListState_afterTheLocalRead_isUsed() {
        XCTAssertTrue(peerInfoUsesStoryListState(isCacheRead: true, waitsForUncachedStories: false))
        XCTAssertTrue(peerInfoUsesStoryListState(isCacheRead: true, waitsForUncachedStories: true))
    }

    /// A story album's entry whose first data had no Posts (an uncached story list) waits for Posts to open by itself and
    /// then pins to it, as the initial pin does when the first data has Posts.
    func test_latePostsPin_onlyForAnAlbumEntryWithoutPostsAtFirst() {
        XCTAssertTrue(profileAwaitsLatePostsPin(entry: .storyAlbum(id: 1), initialPaneKey: nil))
        // The first data had Posts: the initial pin pins it.
        XCTAssertFalse(profileAwaitsLatePostsPin(entry: .storyAlbum(id: 1), initialPaneKey: .stories))
        for entry: ProfileEntry in [.generic, .gifts, .groupsInCommon, .giftCollection(id: 1)] {
            XCTAssertFalse(profileAwaitsLatePostsPin(entry: entry, initialPaneKey: nil), "\(entry)")
        }
    }

    /// While the page waits: Posts becoming the open tab pins it, also as the first tab to open (no tab-change report then).
    func test_latePostsPinStep_intoPostsPins() {
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: nil, currentPaneKey: .stories, reportedByTheTabs: false), .pin)
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: .media, currentPaneKey: .stories, reportedByTheTabs: true), .pin)
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: .media, currentPaneKey: .stories, reportedByTheTabs: false), .pin)
    }

    /// The first tab to open keeps the wait (the page opens at rest on it); a change between other tabs is the user's.
    func test_latePostsPinStep_otherChanges() {
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: nil, currentPaneKey: .media, reportedByTheTabs: false), .keepWaiting)
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: .media, currentPaneKey: .files, reportedByTheTabs: true), .stopWaiting)
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: .media, currentPaneKey: .files, reportedByTheTabs: false), .stopWaiting)
    }

    /// An unchanged tab never pins. The tabs report one only for a swipe in progress, the user's: the wait ends; any other
    /// report of it (a status update) changes nothing.
    func test_latePostsPinStep_unchangedTabNeverPins() {
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: .media, currentPaneKey: .media, reportedByTheTabs: true), .stopWaiting)
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: .media, currentPaneKey: .media, reportedByTheTabs: false), .keepWaiting)
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: .stories, currentPaneKey: .stories, reportedByTheTabs: true), .stopWaiting)
        XCTAssertEqual(profileLatePostsPinStep(previousPaneKey: nil, currentPaneKey: nil, reportedByTheTabs: false), .keepWaiting)
    }

    /// Posts appearing while another tab is open: today's screen opens it; v2 keeps the open tab (the user's decision of
    /// 2026-11-12), except for a profile opened on a story album, until the user switches tabs.
    func test_storiesAppearing_selectsOnlyWhereAsked() {
        XCTAssertTrue(peerInfoSelectsAppearingStories(.select, userSwitchedTabs: false))
        XCTAssertTrue(peerInfoSelectsAppearingStories(.select, userSwitchedTabs: true))
        XCTAssertFalse(peerInfoSelectsAppearingStories(.keepOpenTab, userSwitchedTabs: false))
        XCTAssertTrue(peerInfoSelectsAppearingStories(.selectUntilUserSwitchesTabs, userSwitchedTabs: false))
        XCTAssertFalse(peerInfoSelectsAppearingStories(.selectUntilUserSwitchesTabs, userSwitchedTabs: true))
    }

    func test_profileStoriesAppearing_onlyAStoryAlbumEntrySelectsPosts() {
        XCTAssertEqual(profileStoriesAppearing(entry: .storyAlbum(id: 1)), .selectUntilUserSwitchesTabs)
        for entry: ProfileEntry in [.generic, .gifts, .groupsInCommon, .giftCollection(id: 1)] {
            XCTAssertEqual(profileStoriesAppearing(entry: entry), .keepOpenTab, "\(entry)")
        }
    }

    /// A coloured profile's colour reaches every tab but the chat panes, which keep their own background (the user's
    /// decision, 2026-11-12: "except saved messages/polls").
    func test_paneUsesProfileColor_exceptTheChatPanes() {
        for key: PeerInfoPaneKey in [.stories, .media, .files, .music, .voice, .links, .gifs, .groupsInCommon, .similarBots, .similarChannels, .gifts, .botPreview, .members, .storyArchive] {
            XCTAssertTrue(profilePaneUsesProfileColor(key), "\(key)")
        }
        for key: PeerInfoPaneKey in [.savedMessages, .savedMessagesChats, .polls] {
            XCTAssertFalse(profilePaneUsesProfileColor(key), "\(key)")
        }
    }
}
