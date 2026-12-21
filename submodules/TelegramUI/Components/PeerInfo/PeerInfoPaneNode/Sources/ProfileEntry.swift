import Foundation
import CoreGraphics
import TelegramCore

/// How a v2 profile is entered: `PeerInfoControllerMode` (AccountContext) as the cases a user's profile honours. The
/// seam in `SharedAccountContext` maps the mode; everything that decides from it is here, tested.
public enum ProfileEntry: Equatable {
    case generic
    /// From Recent Calls: the calls with this user, shown as a card.
    case calls(messages: [EngineMessage])
    /// From a message in a group: the source message refreshes the user's cached data and is passed to block and report.
    case group(sourceMessageId: EngineMessage.Id)
    /// From a reaction: Delete Reaction and Ban and Report replace the block and report rows.
    case reaction(messageId: EngineMessage.Id)
    case gifts
    case groupsInCommon
    /// From a channel's direct-messages thread: the shared media is the thread's.
    case monoforum(channelId: EnginePeer.Id)
    case storyAlbum(id: Int64)
    case giftCollection(id: Int64)
    case media(PeerInfoSwitchToMediaTarget)
    /// A forum's topic (slice 5d): the profile opens on the thread (today's `chatLocation = .replyThread`).
    case forumTopic(ChatReplyThreadMessage)
    /// A channel's Similar Channels (slice 6a, today's `switchToRecommendedChannels`).
    case recommendedChannels
    /// A gift upgrade's toast (slice 6a): a channel's Gifts. Today's channel data applies no filter for it; a user's is
    /// today's My Profile and stays there.
    case upgradableGifts
    /// My Profile (slice 7b): the account's own profile with its rows and Edit (today's `isMyProfile`).
    case myProfile
    /// My Profile on its Gifts tab.
    case myProfileGifts
    /// The chat side list's header (slice 7a): Saved Messages without its Chats tab (today's `hidesSavedMessagesChats`);
    /// every other kind opens it as `.generic`.
    case chatSideList
}

/// The entry a kind honours: a secret chat and a legacy group honour only `.generic` and `.media` (today's branches for
/// them in today's `peerInfoControllerImpl`, removed in slice 10, passed only the media target), so the rest open them as `.generic`.
public func profileEntry(_ entry: ProfileEntry, for kind: ProfileV2Kind) -> ProfileEntry {
    if case .chatSideList = entry {
        return kind == .accountPeer ? entry : .generic
    }
    // The account: Saved Messages and its sub-chats (slice 7a), My Profile (slice 7b).
    if kind == .accountPeer {
        return entry
    }
    // My Profile's entries on another peer: its own profile. Today's shows it as My Profile, wired to the account's
    // settings (O §11 #1), a bug not ported.
    if case .myProfile = entry {
        return .generic
    }
    if case .myProfileGifts = entry {
        return profileEntry(.gifts, for: kind)
    }
    // A topic is a forum group's (slice 5d). On any other kind (no caller opens one: a bot's thread opens its profile
    // generic) the peer's own profile (slice 10).
    if case .forumTopic = entry {
        return kind == .group ? entry : .generic
    }
    // A gift upgrade's toast: a channel's or a user's Gifts with the upgradable filter (today's shows a user as My Profile,
    // O §11 #1, not ported; slice 7b).
    if case .upgradableGifts = entry {
        switch kind {
        case .channel, .group, .user, .bot, .ownBot:
            return entry
        default:
            // A secret chat and a legacy group honour only `.generic`; a monoforum has no Gifts of its own (unreachable).
            return .generic
        }
    }
    switch kind {
    case .secretChat, .legacyGroup:
        break
    default:
        return entry
    }
    switch entry {
    case .generic, .media:
        return entry
    default:
        return .generic
    }
}

/// The pane a profile opens on, as today's `loadDisplayNode` picks it, but only one that is available: today's container
/// waits for a pending pane that never appears, and the screen never becomes ready.
public func profileInitialPaneKey(entry: ProfileEntry, availablePanes: [PeerInfoPaneKey]) -> PeerInfoPaneKey? {
    let key: PeerInfoPaneKey?
    switch entry {
    case .gifts, .giftCollection, .upgradableGifts, .myProfileGifts:
        key = .gifts
    case .recommendedChannels:
        key = .similarChannels
    case .groupsInCommon:
        key = .groupsInCommon
    case .storyAlbum:
        key = .stories
    case let .media(target):
        switch target.kind {
        case .photoVideo:
            key = .media
        case .file:
            key = .files
        }
    case .generic, .calls, .group, .reaction, .monoforum, .forumTopic, .chatSideList, .myProfile:
        key = nil
    }
    guard let key, availablePanes.contains(key) else {
        return nil
    }
    return key
}

/// Whether the chat's expansion lands on (or leaves from) the page. Opening keeps today's limit
/// (`peerInfoExpansionAllowed`'s 8 pt), so an open that pinned its tabs first is a plain push; closing is allowed from any
/// scroll position (slice 1a, recorded on Simulator B). Never while the in-profile search is open: it owns the screen, as today.
public func profileExpansionAllowed(isOpenedFromChat: Bool, isPush: Bool, scrollOffset: CGFloat, isSearching: Bool) -> Bool {
    guard isOpenedFromChat, !isSearching else {
        return false
    }
    if isPush {
        return scrollOffset <= 8.0
    }
    return true
}

/// Whether an entry on the account opens My Profile (slice 7b; today's `isMyProfile`, O §1.2): My Profile and its Gifts,
/// an album or a collection on the account, a gift upgrade's toast. The account's other entries are Saved Messages'.
public func profileEntryIsMyProfile(_ entry: ProfileEntry) -> Bool {
    switch entry {
    case .myProfile, .myProfileGifts, .storyAlbum, .giftCollection, .upgradableGifts:
        return true
    default:
        return false
    }
}
