import XCTest
import Postbox
import TelegramCore
import PeerInfoPaneNode

/// How a profile is entered (`PeerInfoControllerMode` as a v2 entry), which pane it opens on, and when the chat's
/// expansion may land on it. Every profile opens the v2 screen (slice 10).
final class ProfileEntryTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(2))
    private let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(3))

    private var messageId: EngineMessage.Id {
        return EngineMessage.Id(peerId: self.channelId, namespace: Namespaces.Message.Cloud, id: 10)
    }

    private func mediaTarget(_ kind: PeerInfoSwitchToMediaTarget.Kind) -> PeerInfoSwitchToMediaTarget {
        return PeerInfoSwitchToMediaTarget(kind: kind, messageIndex: EngineMessage.Index(id: self.messageId, timestamp: 100))
    }

    private var allPanes: [PeerInfoPaneKey] {
        return [.stories, .gifts, .media, .savedMessages, .files, .music, .voice, .links, .gifs, .groupsInCommon]
    }

    func test_secretChat_keepsGenericAndMedia_mapsTheRestToGeneric() {
        let media = ProfileEntry.media(self.mediaTarget(.photoVideo))
        XCTAssertEqual(profileEntry(media, for: .secretChat), media)
        XCTAssertEqual(profileEntry(.generic, for: .secretChat), .generic)
        XCTAssertEqual(profileEntry(.group(sourceMessageId: self.messageId), for: .secretChat), .generic)
        XCTAssertEqual(profileEntry(.gifts, for: .secretChat), .generic)
        // A user keeps its entry.
        XCTAssertEqual(profileEntry(.gifts, for: .user), .gifts)
    }

    /// Today's legacy-group branch in `peerInfoControllerImpl` (removed in slice 10) passed only the media target, so every other entry opens
    /// it as `.generic`.
    func test_legacyGroup_keepsGenericAndMedia_mapsTheRestToGeneric() {
        let media = ProfileEntry.media(self.mediaTarget(.file))
        XCTAssertEqual(profileEntry(media, for: .legacyGroup), media)
        XCTAssertEqual(profileEntry(.generic, for: .legacyGroup), .generic)
        XCTAssertEqual(profileEntry(.group(sourceMessageId: self.messageId), for: .legacyGroup), .generic)
        XCTAssertEqual(profileEntry(.storyAlbum(id: 3), for: .legacyGroup), .generic)
    }

    /// A supergroup keeps the source message (its avatar and peer reports read it) and a story album (its Stories tab).
    func test_group_keepsItsEntries() {
        XCTAssertEqual(profileEntry(.group(sourceMessageId: self.messageId), for: .group), .group(sourceMessageId: self.messageId))
        XCTAssertEqual(profileEntry(.storyAlbum(id: 3), for: .group), .storyAlbum(id: 3))
    }

    // MARK: Initial pane

    func test_initialPane_mapsEachEntry() {
        let panes = self.allPanes
        XCTAssertEqual(profileInitialPaneKey(entry: .gifts, availablePanes: panes), .gifts)
        XCTAssertEqual(profileInitialPaneKey(entry: .giftCollection(id: 5), availablePanes: panes), .gifts)
        XCTAssertEqual(profileInitialPaneKey(entry: .groupsInCommon, availablePanes: panes), .groupsInCommon)
        XCTAssertEqual(profileInitialPaneKey(entry: .storyAlbum(id: 7), availablePanes: panes), .stories)
        XCTAssertEqual(profileInitialPaneKey(entry: .media(self.mediaTarget(.photoVideo)), availablePanes: panes), .media)
        XCTAssertEqual(profileInitialPaneKey(entry: .media(self.mediaTarget(.file)), availablePanes: panes), .files)
        for entry: ProfileEntry in [.generic, .calls(messages: []), .group(sourceMessageId: self.messageId), .reaction(messageId: self.messageId), .monoforum(channelId: self.channelId)] {
            XCTAssertNil(profileInitialPaneKey(entry: entry, availablePanes: panes), "\(entry)")
        }
    }

    func test_initialPane_absentFromAvailablePanes_isNil() {
        // Today's container waits forever for a pending pane that never appears; v2 never asks for one.
        XCTAssertNil(profileInitialPaneKey(entry: .groupsInCommon, availablePanes: [.media]))
        XCTAssertNil(profileInitialPaneKey(entry: .gifts, availablePanes: []))
        XCTAssertNil(profileInitialPaneKey(entry: .storyAlbum(id: 7), availablePanes: [.media, .files]))
        XCTAssertNil(profileInitialPaneKey(entry: .media(self.mediaTarget(.file)), availablePanes: [.media]))
    }

    // MARK: Expansion

    func test_expansion_push_onlyNearTheTop() {
        // An open that pinned its tabs before the push is a plain push, as today's 8 pt limit makes it.
        XCTAssertTrue(profileExpansionAllowed(isOpenedFromChat: true, isPush: true, scrollOffset: 0.0, isSearching: false))
        XCTAssertTrue(profileExpansionAllowed(isOpenedFromChat: true, isPush: true, scrollOffset: 8.0, isSearching: false))
        XCTAssertFalse(profileExpansionAllowed(isOpenedFromChat: true, isPush: true, scrollOffset: 9.0, isSearching: false))
    }

    func test_expansion_pop_anyOffset() {
        XCTAssertTrue(profileExpansionAllowed(isOpenedFromChat: true, isPush: false, scrollOffset: 0.0, isSearching: false))
        XCTAssertTrue(profileExpansionAllowed(isOpenedFromChat: true, isPush: false, scrollOffset: 600.0, isSearching: false))
    }

    func test_expansion_needsOpenedFromChat() {
        XCTAssertFalse(profileExpansionAllowed(isOpenedFromChat: false, isPush: true, scrollOffset: 0.0, isSearching: false))
        XCTAssertFalse(profileExpansionAllowed(isOpenedFromChat: false, isPush: false, scrollOffset: 0.0, isSearching: false))
    }

    func test_expansion_refusedWhileSearching() {
        // Search owns the screen (Review Focus 4): neither the open nor the close expands.
        XCTAssertFalse(profileExpansionAllowed(isOpenedFromChat: true, isPush: true, scrollOffset: 0.0, isSearching: true))
        XCTAssertFalse(profileExpansionAllowed(isOpenedFromChat: true, isPush: false, scrollOffset: 0.0, isSearching: true))
        XCTAssertFalse(profileExpansionAllowed(isOpenedFromChat: true, isPush: false, scrollOffset: 600.0, isSearching: true))
    }

    // MARK: Search

    func test_searchTag_perPane() {
        // Today's `activateSearch`: links search link previews, music its songs, every other tab files.
        XCTAssertEqual(profileSearchTag(.links), .webPage)
        XCTAssertEqual(profileSearchTag(.music), .music)
        for key: PeerInfoPaneKey in [.files, .media, .voice, .gifs, .savedMessages] {
            XCTAssertEqual(profileSearchTag(key), .file, "\(key)")
        }
    }

    // MARK: Forum topics (slice 5d)

    private var thread: ChatReplyThreadMessage {
        return ChatReplyThreadMessage(peerId: self.messageId.peerId, threadId: 5, channelMessageId: nil, isChannelPost: false, isForumPost: true, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 0, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
    }

    /// A forum's topic opens on v2 with its thread.
    func test_entry_forumTopicKeptForGroup() {
        XCTAssertEqual(profileEntry(.forumTopic(self.thread), for: .group), .forumTopic(self.thread))
    }

    /// A legacy group has no topics: today's branch ignores the mode, so it opens as `.generic`.
    func test_entry_forumTopicDroppedForLegacyGroup() {
        XCTAssertEqual(profileEntry(.forumTopic(self.thread), for: .legacyGroup), .generic)
    }

    /// My Profile's entries open v2 for the account (slice 7b, O §1.2): `.myProfile`, `.myProfileGifts`, an album or a
    /// collection on the account, a gift upgrade's toast; Gifts is the initial tab of `.myProfileGifts`.
    func test_entry_account_myProfile() {
        for entry: ProfileEntry in [.myProfile, .myProfileGifts, .storyAlbum(id: 3), .giftCollection(id: 4), .upgradableGifts] {
            XCTAssertEqual(profileEntry(entry, for: .accountPeer), entry, "\(entry)")
        }
        XCTAssertEqual(profileInitialPaneKey(entry: .myProfileGifts, availablePanes: [.stories, .gifts]), .gifts)
        XCTAssertNil(profileInitialPaneKey(entry: .myProfile, availablePanes: [.stories, .gifts]))
        XCTAssertTrue(profileEntryIsMyProfile(.myProfile))
        XCTAssertTrue(profileEntryIsMyProfile(.storyAlbum(id: 3)))
        XCTAssertFalse(profileEntryIsMyProfile(.generic))
        XCTAssertFalse(profileEntryIsMyProfile(.media(self.mediaTarget(.file))))
    }

    /// My Profile's entries on another peer open that peer's own profile: today's shows it as My Profile, wired to the
    /// account's settings (O §11 #1), a bug not ported.
    func test_entry_myProfileOnOtherPeer_generic() {
        for kind: ProfileV2Kind in [.user, .bot, .group, .channel] {
            XCTAssertEqual(profileEntry(.myProfile, for: kind), .generic, "\(kind)")
        }
        XCTAssertEqual(profileEntry(.myProfileGifts, for: .user), .gifts)
    }

    /// Saved Messages (generic opens, its title, "Show in media", a gift sheet's `.gifts` on the account) and a Saved
    /// sub-chat (`.forumTopic` on the account) open v2 (slice 7a). On Saved Messages, `.gifts` finds no Gifts tab and opens
    /// on the first (today's waits for it forever, O §11 #2).
    func test_entry_account_savedMessagesEntries() {
        let media = self.mediaTarget(.photoVideo)
        for entry: ProfileEntry in [.generic, .media(media), .gifts, .forumTopic(self.thread)] {
            XCTAssertEqual(profileEntry(entry, for: .accountPeer), entry, "\(entry)")
        }
        XCTAssertNil(profileInitialPaneKey(entry: .gifts, availablePanes: [.savedMessagesChats, .media]))
    }

    /// The side list's entry hides Saved Messages' Chats tab (`hidesSavedMessagesChats`): kept for the account only; every
    /// other kind opens it as `.generic`, as today's channel branch ignores it.
    func test_entry_chatSideList_accountOnly() {
        XCTAssertEqual(profileEntry(.chatSideList, for: .accountPeer), .chatSideList)
        for kind: ProfileV2Kind in [.user, .bot, .group, .channel, .monoforum, .legacyGroup, .secretChat] {
            XCTAssertEqual(profileEntry(.chatSideList, for: kind), .generic, "\(kind)")
        }
        XCTAssertNil(profileInitialPaneKey(entry: .chatSideList, availablePanes: [.media]))
    }

    /// A topic on a user, a bot or a channel (no caller opens one: a bot's thread opens its profile generic) opens that
    /// peer's own profile (slice 10: nothing falls back to today's screen).
    func test_entry_forumTopicOnOtherKinds_generic() {
        for kind in [ProfileV2Kind.user, .bot, .ownBot, .channel, .monoforum] {
            XCTAssertEqual(profileEntry(.forumTopic(self.thread), for: kind), .generic, "\(kind)")
        }
    }

    // MARK: Channels (slice 6a)

    /// The joined-channel bubble's More opens Similar Channels (today's `switchToRecommendedChannels`).
    func test_entry_channel_recommendedChannelsPane() {
        XCTAssertEqual(profileEntry(.recommendedChannels, for: .channel), .recommendedChannels)
        XCTAssertEqual(profileInitialPaneKey(entry: .recommendedChannels, availablePanes: [.stories, .media, .similarChannels]), .similarChannels)
        XCTAssertNil(profileInitialPaneKey(entry: .recommendedChannels, availablePanes: [.stories, .media]))
    }

    /// A gift upgrade's toast opens Gifts (today's `switchToGiftsTarget = .upgradable`).
    func test_entry_channel_upgradableGiftsPane() {
        XCTAssertEqual(profileEntry(.upgradableGifts, for: .channel), .upgradableGifts)
        XCTAssertEqual(profileInitialPaneKey(entry: .upgradableGifts, availablePanes: [.stories, .gifts]), .gifts)
    }

    /// A gift upgrade's toast on another user opens their own profile on Gifts with the upgradable filter (slice 7b):
    /// today's shows them as My Profile (O §11 #1, not ported); 6a's ruling M6 kept it on today's screen until then.
    func test_entry_upgradableGifts_user() {
        XCTAssertEqual(profileEntry(.upgradableGifts, for: .user), .upgradableGifts)
        XCTAssertEqual(profileEntry(.upgradableGifts, for: .bot), .upgradableGifts)
        // A monoforum has no Gifts of its own (unreachable): its page, generic.
        XCTAssertEqual(profileEntry(.upgradableGifts, for: .monoforum), .generic)
        // A secret chat and a legacy group honour only `.generic` (unreachable: a gift's owner is a user or a channel).
        XCTAssertEqual(profileEntry(.upgradableGifts, for: .secretChat), .generic)
        XCTAssertEqual(profileEntry(.upgradableGifts, for: .legacyGroup), .generic)
    }

    /// A gift collection's link opens Gifts on the collection (ruled: today's channel branch drops the mode).
    func test_entry_channel_giftCollectionPane() {
        XCTAssertEqual(profileEntry(.giftCollection(id: 4), for: .channel), .giftCollection(id: 4))
        XCTAssertEqual(profileInitialPaneKey(entry: .giftCollection(id: 4), availablePanes: [.gifts]), .gifts)
    }
}
