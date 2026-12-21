import Foundation

/// The unread counters' kinds as the world names them (its files keep off Postbox).
enum TruthCounterKind {
    case mention
    case reaction
    case pollVote
}

/// One message as the server has it now.
struct TruthMessage: Equatable {
    let id: Int32
    let chat: TruthPeer
    /// The author: nil for a broadcast channel's post; `TruthWorld.accountId` for the account's own messages.
    let fromUserId: Int64?
    let outgoing: Bool
    let date: Int32
    var text: String
    /// When it was last edited, nil if never: the server's `edit_date`.
    var editDate: Int32? = nil
    /// The thread it replies in (a megagroup's comment thread, M5b): the thread's top message.
    var replyToTop: Int32? = nil
    /// Pinned (the server's `pinned`, the app's `.pinned` tag; M5b).
    var pinned: Bool = false
    /// The forum topic it is in (M5c): its root's id, for a forum message outside the General topic that is not the
    /// root itself (`reply_to` with `forum_topic`).
    var topic: Int32? = nil
    /// A forum topic's root (M5c): `messageActionTopicCreate`, whose id is the topic's.
    var createsTopic: Bool = false
    /// A saved message's dialog (M5c): the user it was saved from (`saved_peer_id`).
    var savedPeer: Int64? = nil
    /// Stickers and custom emoji (decision 6): the custom emoji documents its text carries (`messageEntityCustomEmoji`,
    /// one per character from the first), in a world with stickers only (`TruthWorld.customEmoji(in:id:)`).
    var customEmoji: [Int64] = []
    /// Stories (decision 5): the story its media is (`messageMediaStory`), in a world with stories only
    /// (`TruthWorld.storyReference(in:id:)`).
    var story: TruthStoryKey? = nil
    /// Stories (decision 5): the story it replies to (`messageReplyStoryHeader`), in a private chat with a story peer, in
    /// a world with stories only (`TruthWorld.storyReply(in:id:)`; owner, 2026-11-05: "Add, judge both (Recommended)").
    var replyStory: TruthStoryKey? = nil
    /// Unread counters (`TruthShape.counters`): a mention of the account (`mentioned`, flags.4), unseen until a read of
    /// its contents (`media_unread`, flags.5).
    var mentioned: Bool = false
    var mentionUnseen: Bool = false
    /// Unread counters: one of the account's messages reacted to by a member (one 👍, a recent reaction), unseen until a
    /// read of its contents (the recent reaction's `unread`).
    var reactor: Int64? = nil
    var reactionUnseen: Bool = false
    /// Unread counters: one of the account's polls (`messageMediaPoll`), with a member's vote unseen until a read of its
    /// contents (the results' `has_unread_votes`).
    var poll: Bool = false
    var pollVotesUnseen: Bool = false
}

/// A story (decision 5): its owner, a user, and its id.
struct TruthStoryKey: Hashable, CustomStringConvertible {
    let peer: Int64
    let id: Int32

    var description: String {
        return "\(self.peer)/\(self.id)"
    }
}

/// A story as the server keeps it (decision 5): live, deleted by its owner, or expired. `getStoriesByID` answers only a
/// live one.
struct TruthStory: Equatable {
    let id: Int32
    let date: Int32
    var deleted: Bool = false
    var expired: Bool = false

    var live: Bool {
        return !self.deleted && !self.expired
    }
}

/// A forum's topic (M5c). The General topic (id 1) is made by the forum's first message outside any topic and never
/// removed; any other is made by its root (`TruthMessage.createsTopic`), whose id it takes, and deleted with all its
/// messages. `maxId`, the highest id it ever held, only rises: the topic's read ids, so nothing in it is unread. The
/// forum lists a topic while it holds a message, by its newest (its top).
struct TruthTopic: Equatable {
    let id: Int32
    let date: Int32
    /// Who made it: its root's author, General's first message's.
    let author: Int64
    let closed: Bool
    let hidden: Bool
    let pinned: Bool
    var maxId: Int32
    /// The account's read mark in the topic (M6a): answered only in a world with read states (`TruthShape.readStates`);
    /// otherwise the topic answers `maxId`, everything read.
    var read: Int32 = 0

    var title: String {
        return self.id == 1 ? "General" : "T\(self.id)"
    }
}

/// What one log entry did.
enum TruthEvent {
    case newMessage(TruthMessage)
    case edit(TruthMessage)
    case delete(chat: TruthPeer, ids: [Int32])
    /// A read (M6a): the account's inbox mark, or (outbox) the other side's read of the account's messages, moved to
    /// `maxId`. In the account's log for a private chat or basic group; a channel's is pushed, never logged (pts 0).
    case read(chat: TruthPeer, outbox: Bool, maxId: Int32)
    /// A forum topic's inbox mark moved elsewhere (M6a): pushed, never logged (pts 0).
    case readTopic(forum: TruthPeer, topic: Int32, maxId: Int32)
    /// The outbox (M6b): chats moved between the root list and the archive (by the app's `folders.editPeerFolders` or
    /// elsewhere), an entry of the account's pts (`updateFolderPeers`); the root list's pinned chats set elsewhere, in
    /// order (`updatePinnedDialogs`, pushed, never logged: pts 0); a chat's draft set elsewhere, empty when cleared
    /// (`updateDraftMessage`, pushed, never logged).
    case folder(peers: [TruthFolderPeer])
    case pinnedOrder([TruthPeer])
    case draft(chat: TruthPeer, text: String)
    /// Chat folders (decision 4): a folder set or deleted elsewhere (`updateDialogFilter`), their order set elsewhere
    /// (`updateDialogFilterOrder`), or "the folders changed" (`updateDialogFilters`), pushed, never logged (pts 0).
    case chatFolders(TruthChatFoldersPush)
    /// Stickers and custom emoji (decision 6): installed sets changed elsewhere (`updateStickerSets`, the app then asks
    /// for them all) or reordered elsewhere (`updateStickerSetsOrder`), pushed, never logged (pts 0).
    case stickerSets(TruthStickerSetsPush)
    /// Stories (decision 5): a story posted or deleted by its owner (`updateStory`, with the item or `storyItemDeleted`),
    /// pushed, never logged (pts 0).
    case story(TruthStoryKey, deleted: Bool)
    /// Pinned saved chats (decision 7): the saved chats' pinned order set elsewhere (`updatePinnedSavedDialogs`, the
    /// saved peers' user ids in order), pushed, never logged (pts 0).
    case savedPinnedOrder([Int64])
    /// Unread counters: a read of contents elsewhere (`ids` seen: their mentions and reactions), in the account's log for a
    /// private chat or basic group (`updateReadMessagesContents`); a channel's is pushed, never logged (pts 0,
    /// `updateChannelReadMessagesContents`, with the forum topic it read in).
    case readContents(chat: TruthPeer, topic: Int32?, ids: [Int32])
    /// Unread counters: a member's reaction to one of the account's messages, unseen (`updateMessageReactions`, pushed,
    /// never logged).
    case reaction(chat: TruthPeer, id: Int32)
    /// Unread counters: a member's vote on the account's poll, with no pts (`updateMessagePoll`).
    case pollVote(chat: TruthPeer, id: Int32)
    /// The refresh machine's entries (launch sync time, Part 4a): the attach-menu bots or the app configuration changed on
    /// the server, signalled (`updateAttachMenuBots`, `updateConfig`), pushed, never logged (pts 0).
    case refresh(TruthRefreshEntry)
}

/// The refresh machine's entries the truth server keeps a version of (launch sync time, Part 4a; `TruthShape.refresh`):
/// each answer carries its version as its hash. The transcription models are not asked in tests.
enum TruthRefreshEntry: String, CaseIterable {
    case availableReactions
    case attachMenuBots
    case appConfiguration
    case recentInlineBots

    /// Whether a change is signalled to the running app by a push of its own (`updateAttachMenuBots`, `updateConfig`).
    var pushes: Bool {
        return self == .attachMenuBots || self == .appConfiguration
    }
}

/// The installed sets' kinds (decision 6): stickers, or custom emoji. Masks are never installed.
enum TruthStickerKind: String {
    case stickers
    case emoji
}

/// A sticker or custom-emoji set of the world's catalog (decision 6): its id (access hash 1), its two documents
/// (`id * 100 + 1`, `id * 100 + 2`), its hash (it never changes).
struct TruthStickerSet: Equatable {
    let id: Int64
    let kind: TruthStickerKind

    var documents: [Int64] {
        return [self.id * 100 + 1, self.id * 100 + 2]
    }

    var hash: Int32 {
        return Int32(truncatingIfNeeded: self.id)
    }
}

/// A sticker sets' push (decision 6).
enum TruthStickerSetsPush: Equatable {
    case changed(TruthStickerKind)
    case order(TruthStickerKind, [Int64])
}

/// A chat folder (dialog filter, decision 4) as the server keeps it: its chats (`included` without the pinned ones,
/// which `pinned` names in order, as `dialogFilter` carries them), the chats it leaves out, and its flags (the peer
/// categories, bits 0-4, and the exclusions, bits 11-13, as `dialogFilter#aa472651` has them).
struct TruthChatFolder: Equatable, CustomStringConvertible {
    let id: Int32
    var title: String
    var included: [TruthPeer]
    var excluded: [TruthPeer]
    var pinned: [TruthPeer]
    var flags: Int32

    var description: String {
        return "F\(self.id)(\(self.title) +\(self.included) -\(self.excluded) pinned \(self.pinned) flags \(self.flags))"
    }
}

/// A chat folders' push (decision 4).
enum TruthChatFoldersPush: Equatable {
    case folder(id: Int32, TruthChatFolder?)
    case order([Int32])
    case changed
}

/// One entry of the account's log (private chats and basic groups) or of one channel's. `pts` is the pts after the
/// entry, so an entry covers `pts - ptsCount + 1 ... pts`.
struct TruthLogEntry {
    let pts: Int32
    let ptsCount: Int32
    let event: TruthEvent
}

/// The server's truth for one account: three private chats, a basic group, a broadcast channel and a megagroup, every
/// message they hold now, and the logs that say how they got there. Ids follow Telegram: private chats and basic
/// groups take theirs from one account-wide counter and share the account's pts; each channel has its own counter and
/// pts. A new message, an edit and a deletion are one log entry each; a deletion's `ptsCount` is its id count.
/// The chats a world has and how much history each starts with.
struct TruthShape {
    var users: [Int64]
    var basicGroups: [Int64]
    var broadcastChannels: [Int64]
    var megagroups: [Int64]
    /// Who writes in the groups and megagroups besides the account.
    var groupMembers: [Int64]
    /// Chats that start with `quietMessages` messages each, stored before every other chat's, so they are the oldest
    /// in the chat list.
    var quietChats: [TruthPeer]
    var quietMessages: ClosedRange<Int>
    /// Chats that start with this many messages instead of the world's `initialMessagesPerChat`.
    var longChats: [TruthPeer: ClosedRange<Int>]
    /// Forum megagroups (M5c), apart from `megagroups` (the sessions' other steps never act in them): topics, each with
    /// its messages, and the General topic. Each starts with General's first message and a few topics and messages, from
    /// a stream of its own after every other chat's.
    var forums: [Int64] = []
    /// Whether the account's saved messages are a chat (M5c, `.selfUser`): messages the account saved from the first
    /// three users, each user's a saved dialog.
    var savedMessages: Bool = false
    /// Whether the server keeps each chat's and forum topic's read marks (M6a, `TruthWorld.readMarks`): dialogs and
    /// topics answer them, and the app's reads and reads elsewhere move them. Without, everything is read, as before.
    var readStates: Bool = false
    /// Whether the server keeps the outbox's copies (M6b): the archive and the root list's pinned chats change by the
    /// app's requests and elsewhere, each chat has a draft, and the app's deletions apply (`TruthWorld.drafts`,
    /// `editFolders`, `reorderPinned`, `deleteFromApp`). Without, nothing the sessions draw changes them, as before.
    var outbox: Bool = false
    /// Monoforums (the truth-server plan's decision 8; owner, 2026-11-03: "All of them", "Approve as written
    /// (Recommended)"): channels with the monoforum flag (`flags2.17`), as their admin sees them. Each user who writes in
    /// one is a saved dialog of it (`saved_peer_id`), and the account answers there from another device. They start with
    /// a few messages and draw their steps from streams of their own (`TruthWorld.startMonoforums`,
    /// `withTruthMonoforumSteps`), so a shape without them is the one it always was.
    var monoforums: [Int64] = []
    /// Chat folders (the truth-server plan's decision 4; owner, 2026-11-03: "All of them", "Approve as written
    /// (Recommended)"): the server keeps the account's folders (`TruthWorld.chatFolders`), which change by the app's
    /// requests and elsewhere. They start with one to three folders of the account's first chats and draw their steps
    /// from streams of their own (`TruthWorld.startChatFolders`, `withTruthChatFolderSteps`), so a shape without them is
    /// the one it always was.
    var folders: Bool = false
    /// A dormant channel (phase C4h; `TRUTH_DORMANT=1`): broadcast channel 307, whose few messages are the world's oldest,
    /// so beyond the first dialogs page of the large world. The outbox's pin steps and the folders draw it too
    /// (`quietChannel`). Meant to have the pinned chats' or the folders' sync list a channel without a state, it does not
    /// on the core path: the channel machine resets the channel within the first second of a session (it is owed a reset),
    /// so it has a state by the time either lists it; `HiddenGapTests` pin that path instead. It reshapes the large world's
    /// sessions (one more chat, every date moved), and seed 26 of it found a core-path reactions counter drift, which is
    /// why it stays. A shape without it is the one it always was.
    var dormantChannel: Bool = false
    /// Stickers and custom emoji (the truth-server plan's decision 6; owner, 2026-11-03: "All of them", "Approve as
    /// written (Recommended)"): the server keeps the account's installed sticker and custom-emoji sets, in order
    /// (`TruthWorld.installedStickerSets`), which change by the app's requests and elsewhere, and about one message in four
    /// carries a custom emoji (`TruthMessage.customEmoji`). They start from a stream of their own and draw their steps from
    /// streams of their own (`TruthWorld.startStickerSets`, `withTruthStickerSteps`); the emoji a message carries is a hash
    /// of the seed, its chat and id, so it draws nothing. A shape without them is the one it always was.
    var stickers: Bool = false
    /// Stories (the truth-server plan's decision 5; owner, 2026-11-03: "All of them", "Approve as written (Recommended)"):
    /// the first three users post stories (`TruthWorld.stories`), which are deleted and expire elsewhere, and about one
    /// message in five is a story's media (`TruthMessage.story`). They start from a stream of their own and draw their
    /// steps from streams of their own (`TruthWorld.startStories`, `withTruthStorySteps`); the story a message carries is a
    /// hash of the seed, its chat and id, so it draws nothing. A shape without them is the one it always was.
    var stories: Bool = false
    /// With stories, messages that reply to a story too (`TruthMessage.replyStory`; owner, 2026-11-05: "Add, judge both
    /// (Recommended)"), on in the long runs and the flips unless `TRUTH_STORY_REPLIES=0`.
    var storyReplies: Bool = false
    /// Drafts made elsewhere judged (the truth-server plan's decision 9; owner, 2026-11-03: "Approve as written
    /// (Recommended)"): dialogs carry each chat's draft with its date (`TruthWorld.draftDates`), and the oracle holds the
    /// app to a draft made elsewhere once it was told it (`TruthWorld.deliveredDrafts`). Needs the outbox's drafts
    /// (`outbox`). A shape without it is the one it always was.
    var drafts: Bool = false
    /// The account's differences carry what was made elsewhere with no pts in the window they cover (owner, 2026-11-03,
    /// on Q5: "Yes, difference carries them"): drafts (`updateDraftMessage`), the root list's pinned order
    /// (`updatePinnedDialogs`), channels' and topics' reads. Each such event moves the clock on by a second and is kept
    /// with its date (`TruthWorld.sideLog`); a difference asked from a date carries those after it. Off, the world is the
    /// one it always was.
    var differenceCarries: Bool = false
    /// The account's saved chats pinned with an order (the truth-server plan's decision 7; owner, 2026-11-03: "Fix the
    /// loop, both paths (Recommended)"): `messages.getPinnedSavedDialogs`, the pinned flags of a saved chats page,
    /// `messages.toggleSavedDialogPin` and `messages.reorderPinnedSavedDialogs` answered from `TruthWorld.savedPinned`,
    /// pins made elsewhere pushed (`updatePinnedSavedDialogs`). Needs the saved messages (`savedMessages`). A shape
    /// without it is the one it always was.
    var pinnedSaved: Bool = false
    /// Unread mentions and reactions (the unread counters' plan 2a, `truthCountersOn`): mentions of the account in its
    /// groups, megagroups and forum topics, reactions to its messages, both seen by reads of contents elsewhere (of some
    /// ids or all), with the server's counts in dialogs and topics. Never set by the model differential's shapes. A shape
    /// without it is the one it always was.
    var counters: Bool = false
    /// The refresh machine's entries (launch sync time, Part 4a, `truthRefreshOn`): the server keeps a version of the
    /// available reactions, the attach-menu bots, the app configuration and the recent inline bots
    /// (`TruthWorld.refreshVersions`), which change elsewhere, signalled by a push or not (`withTruthRefreshSteps`); on the
    /// core path the app runs its refresh machine and the oracle holds each stored copy to the version its last trigger
    /// owed (`TruthSessionDriver.judgeRefresh`). A shape without it is the one it always was.
    var refresh: Bool = false

    /// The six chats of `makeTruthSession`: three private chats, a basic group, a broadcast channel and a megagroup.
    static let small = TruthShape(users: [201, 202, 203], basicGroups: [801], broadcastChannels: [301], megagroups: [302], groupMembers: [201, 202, 203], quietChats: [], quietMessages: 1 ... 3, longChats: [:])

    /// An account of a realistic size: the six chats of `small`, 120 quiet private chats (users 204…323), a quiet basic
    /// group (802), broadcast channel (303) and megagroup (304), so 129 chats, more than a dialogs page of 100; and a
    /// long private chat (201) and channel (301) of 300…400 messages, more than a history page of 100.
    static let large: TruthShape = {
        let quietUsers = Array(Int64(204) ... 323)
        return TruthShape(users: [201, 202, 203] + quietUsers, basicGroups: [801, 802], broadcastChannels: [301, 303], megagroups: [302, 304], groupMembers: [201, 202, 203], quietChats: quietUsers.map { TruthPeer.user($0) } + [.chat(802), .channel(303), .channel(304)], quietMessages: 1 ... 3, longChats: [.user(201): 300 ... 400, .channel(301): 300 ... 400])
    }()

    /// The shape with topic lists (M5c): a forum (305) and the account's saved messages. Its other chats start as the
    /// shape's do.
    var withTopicLists: TruthShape {
        var shape = self
        shape.forums = [305]
        shape.savedMessages = true
        return shape
    }

    /// The shape with a monoforum (306; decision 8). Its other chats start as the shape's do.
    var withMonoforums: TruthShape {
        var shape = self
        shape.monoforums = [306]
        return shape
    }

    static let dormantChannelId: Int64 = 307

    /// The shape with the dormant channel (phase C4h), its oldest chat; its other chats start as the shape's do.
    var withDormantChannel: TruthShape {
        var shape = self
        shape.dormantChannel = true
        shape.broadcastChannels.append(TruthShape.dormantChannelId)
        shape.quietChats.append(.channel(TruthShape.dormantChannelId))
        return shape
    }

    /// The shape with chat folders (decision 4). Its chats start as the shape's do.
    var withFolders: TruthShape {
        var shape = self
        shape.folders = true
        return shape
    }

    /// The shape with stickers and custom emoji (decision 6). Its chats start as the shape's do, their messages now and
    /// then with a custom emoji.
    var withStickers: TruthShape {
        var shape = self
        shape.stickers = true
        return shape
    }

    /// The shape with stories (decision 5). Its chats start as the shape's do, their messages now and then a story.
    var withStories: TruthShape {
        var shape = self
        shape.stories = true
        return shape
    }

    /// The shape with drafts made elsewhere judged (decision 9): the outbox's drafts, carried by dialogs.
    var withDrafts: TruthShape {
        var shape = self
        shape.outbox = true
        shape.drafts = true
        return shape
    }

    /// The shape with pinned saved chats (decision 7): the saved messages, their dialogs pinned with an order.
    var withPinnedSaved: TruthShape {
        var shape = self
        shape.savedMessages = true
        shape.pinnedSaved = true
        return shape
    }

    /// The shape whose differences carry what was made elsewhere with no pts (the owner's Q5 answer).
    var withDifferenceCarries: TruthShape {
        var shape = self
        shape.differenceCarries = true
        return shape
    }

    /// The shape with stories and messages that reply to them (decision 5).
    var withStoryReplies: TruthShape {
        var shape = self.withStories
        shape.storyReplies = true
        return shape
    }

    /// The users who post stories (decision 5): the account's first three.
    var storyPeers: [Int64] {
        return Array(self.users.prefix(3))
    }

    /// The chats folders hold (decision 4): the account's first three private chats, its first basic group, broadcast
    /// channel and megagroup, and the dormant channel when the shape has it (`quietChannel`); a folder pins only the
    /// private chats and the basic group (`folderPinnableChats`).
    var folderChats: [TruthPeer] {
        return self.folderPinnableChats + (self.broadcastChannels.prefix(1) + self.megagroups.prefix(1)).map { TruthPeer.channel($0) } + (self.quietChannel.map { [$0] } ?? [])
    }

    /// The dormant channel (`withDormantChannel`), none without it.
    var quietChannel: TruthPeer? {
        return self.dormantChannel ? .channel(TruthShape.dormantChannelId) : nil
    }

    var folderPinnableChats: [TruthPeer] {
        return self.users.prefix(3).map { TruthPeer.user($0) } + self.basicGroups.prefix(1).map { TruthPeer.chat($0) }
    }

    /// The shape with the refresh machine's entries (launch sync time, Part 4a). Its chats start as the shape's do, every
    /// entry at version 1.
    var withRefresh: TruthShape {
        var shape = self
        shape.refresh = true
        return shape
    }

    /// The shape with unread mentions and reactions. Its chats start as the shape's do, nothing unseen.
    var withCounters: TruthShape {
        var shape = self
        shape.counters = true
        return shape
    }

    /// The shape with read states (M6a). Its chats start as the shape's do, everything read.
    var withReadStates: TruthShape {
        var shape = self
        shape.readStates = true
        return shape
    }

    /// The shape with the outbox's server copies (M6b). Its chats start as the shape's do, no draft.
    var withOutbox: TruthShape {
        var shape = self
        shape.outbox = true
        return shape
    }

    /// The users the account saves messages from (`TruthWorld.saveMessage`).
    var savedPeers: [Int64] {
        return Array(self.users.prefix(3))
    }
}

final class TruthWorld {
    static let accountId: Int64 = 1000
    let shape: TruthShape
    var users: [Int64] {
        return self.shape.users
    }
    var basicGroups: [Int64] {
        return self.shape.basicGroups
    }
    var broadcastChannels: [Int64] {
        return self.shape.broadcastChannels
    }
    var megagroups: [Int64] {
        return self.shape.megagroups
    }
    var channels: [Int64] {
        return self.shape.broadcastChannels + self.shape.megagroups + self.shape.forums + self.shape.monoforums
    }
    var forums: [Int64] {
        return self.shape.forums
    }
    /// The topic lists a session can view (M5c): each forum's and the saved messages' (`.selfUser`); each monoforum's
    /// (decision 8).
    var topicLists: [TruthPeer] {
        return self.shape.forums.map { TruthPeer.channel($0) } + (self.shape.savedMessages ? [.selfUser] : []) + self.shape.monoforums.map { TruthPeer.channel($0) }
    }

    func isMonoforum(_ chat: TruthPeer) -> Bool {
        if case let .channel(id) = chat {
            return self.shape.monoforums.contains(id)
        }
        return false
    }

    /// Whether the chat's topic list is a list of saved dialogs, one per peer (the saved messages, a monoforum).
    func listsSavedDialogs(_ chat: TruthPeer) -> Bool {
        return chat == .selfUser || self.isMonoforum(chat)
    }

    func isForum(_ chat: TruthPeer) -> Bool {
        if case let .channel(id) = chat {
            return self.shape.forums.contains(id)
        }
        return false
    }

    /// Who writes in each chat besides the account (a broadcast channel's posts have no author).
    func members(of chat: TruthPeer) -> [Int64] {
        switch chat {
        case let .user(id):
            return [id]
        case .chat, .channel:
            return self.shape.groupMembers
        case .selfUser:
            return []
        }
    }

    func isBroadcast(_ chat: TruthPeer) -> Bool {
        if case let .channel(id) = chat {
            return self.shape.broadcastChannels.contains(id)
        }
        return false
    }

    private(set) var pts: Int32 = 1
    let qts: Int32 = 0
    /// 1, and with `TruthShape.differenceCarries` one more for each event made elsewhere with no pts: its push carries it,
    /// so the app's date and seq move with it as with a real server's sequenced updates, and a lost one is a seq gap the
    /// app fills by a difference (`noteSide`).
    private(set) var seq: Int32 = 1
    private(set) var date: Int32
    /// Every message and edit advances `date` by one, so no two tops share a date; a test that needs a tie (two
    /// messages in one second, as on the real server) holds it.
    var holdsClock = false
    private(set) var channelPts: [Int64: Int32] = [:]
    /// The channel pts the app has been sent so far: by pushes, channel differences and dialogs. A `getDifference`
    /// carries `updateChannelTooLong` for every channel past it. Written by the driver and the answers.
    var deliveredChannelPts: [Int64: Int32] = [:]
    /// Channels the account has left (or was removed from) for now (M3): their getChannelDifference and getPeerDialogs
    /// answer CHANNEL_PRIVATE, their posts are not pushed, and a getDifference names none of them too long. The channel
    /// itself goes on; rejoining makes it the account's again.
    var leftChannels = Set<Int64>()

    private var nextAccountMessageId: Int32 = 1
    private var nextChannelMessageId: [Int64: Int32] = [:]
    private var messagesByChat: [TruthPeer: [Int32: TruthMessage]] = [:]
    private(set) var accountLog: [TruthLogEntry] = []
    private(set) var channelLogs: [Int64: [TruthLogEntry]] = [:]
    /// A cleared private chat or basic group keeps its old top message in the chat list as a
    /// `messageActionHistoryClear` service message with the old id and date (Simulator A, 2026-10-24); it is no message of the
    /// history. Dropped when the chat gets a new message.
    private(set) var clearedTop: [TruthPeer: (id: Int32, date: Int32)] = [:]
    /// Every id that was a cleared chat's top, current or not. The app may keep the service message the chat list
    /// gave it (a reset stores a dialog's top above its hole, where no fill confirms it); whether the server still
    /// has it is not known, so the oracle judges none of these.
    private(set) var historyClearIds: [TruthPeer: Set<Int32>] = [:]

    /// `seed` interleaves the initial messages across the chats, so private-chat ids are not contiguous per chat. A
    /// shape's quiet chats get theirs first, one chat after another; with none (`small`) the draws are the ones every
    /// seed has made since the first run.
    init(seed: UInt64, initialMessagesPerChat: ClosedRange<Int>, baseDate: Int32, shape: TruthShape = .small) {
        self.shape = shape
        self.stickerSeed = seed ^ 0x571c4e
        self.storySeed = seed ^ 0x5701ee
        self.storyReplySeed = seed ^ 0x5701ef
        self.date = baseDate
        for channelId in self.channels {
            self.channelPts[channelId] = 1
            self.nextChannelMessageId[channelId] = 1
            self.channelLogs[channelId] = []
        }
        let baseChats = shape.users.map { TruthPeer.user($0) } + shape.basicGroups.map { TruthPeer.chat($0) } + (shape.broadcastChannels + shape.megagroups).map { TruthPeer.channel($0) }
        self.allChats = baseChats + shape.forums.map { TruthPeer.channel($0) } + (shape.savedMessages ? [.selfUser] : []) + shape.monoforums.map { TruthPeer.channel($0) }
        for chat in self.chats() {
            self.messagesByChat[chat] = [:]
        }
        // Before any message, which may be one of them (decision 5); a stream of its own.
        self.startStories(seed: seed)
        if shape.dormantChannel {
            // The dormant channel's messages before every other's (the world's oldest), from a stream of their own.
            var dormantRandom = TruthRandom(seed: seed ^ 0xd0c3a7)
            let count = shape.quietMessages.lowerBound + Int(dormantRandom.next() % UInt64(shape.quietMessages.count))
            for _ in 0 ..< count {
                self.receive(in: .channel(TruthShape.dormantChannelId), from: nil, text: "initial")
            }
        }
        var random = TruthRandom(seed: seed ^ 0x5eed)
        for chat in shape.quietChats where !(shape.dormantChannel && chat == .channel(TruthShape.dormantChannelId)) {
            let count = shape.quietMessages.lowerBound + Int(random.next() % UInt64(shape.quietMessages.count))
            for _ in 0 ..< count {
                self.receive(in: chat, from: nil, text: "initial")
            }
        }
        let quiet = Set(shape.quietChats)
        var remaining: [TruthPeer: Int] = [:]
        for chat in baseChats where !quiet.contains(chat) {
            let range = shape.longChats[chat] ?? initialMessagesPerChat
            remaining[chat] = range.lowerBound + Int(random.next() % UInt64(range.count))
        }
        while let chat = baseChats.filter({ (remaining[$0] ?? 0) > 0 }).randomElement(using: &random) {
            remaining[chat]! -= 1
            if random.next() % 3 == 0 && !self.isBroadcast(chat) {
                self.sendFromOtherDevice(in: chat, text: "initial")
            } else {
                self.receive(in: chat, from: nil, text: "initial")
            }
        }
        self.startTopicLists(seed: seed)
        self.startMonoforums(seed: seed)
        self.startChatFolders(seed: seed)
        self.startStickerSets(seed: seed)
        if shape.readStates {
            self.markAllRead()
        }
        for channelId in self.channels {
            self.deliveredChannelPts[channelId] = self.channelPts[channelId]
        }
    }

    /// Each forum's and the saved messages' first messages (M5c), from a stream of their own after every other chat's: a
    /// General message (so no topic takes id 1), two to four topics, three to eight messages in them or in General; two
    /// to six saved messages.
    private func startTopicLists(seed: UInt64) {
        guard !self.shape.forums.isEmpty || self.shape.savedMessages else {
            return
        }
        var random = TruthRandom(seed: seed ^ 0x70b1c5)
        for forumId in self.shape.forums {
            let forum = TruthPeer.channel(forumId)
            self.receiveInTopic(forum, topic: nil, from: nil)
            for _ in 0 ..< 2 + Int(random.next() % 3) {
                self.createTopic(forum, closed: random.next() % 4 == 0, hidden: random.next() % 6 == 0, pinned: random.next() % 4 == 0, from: nil)
            }
            for _ in 0 ..< 3 + Int(random.next() % 6) {
                let topics = self.topics(forum).map { $0.id }.filter { $0 != 1 }
                let pick = Int(random.next() % UInt64(topics.count + 1))
                self.receiveInTopic(forum, topic: pick < topics.count ? topics[pick] : nil, from: nil)
            }
        }
        if self.shape.savedMessages {
            let peers = self.shape.savedPeers
            for _ in 0 ..< 2 + Int(random.next() % 5) {
                self.saveMessage(savedPeer: peers[Int(random.next() % UInt64(peers.count))])
            }
        }
    }

    /// Each monoforum's first messages (decision 8), from a stream of its own after every other chat's: two to six, each
    /// a user's (one of the first three) or, one time in four, the account's answer in a dialog that has a message.
    private func startMonoforums(seed: UInt64) {
        guard !self.shape.monoforums.isEmpty else {
            return
        }
        var random = TruthRandom(seed: seed ^ 0x3070f0)
        let peers = self.shape.savedPeers
        for monoforumId in self.shape.monoforums {
            let monoforum = TruthPeer.channel(monoforumId)
            for _ in 0 ..< 2 + Int(random.next() % 5) {
                let peer = peers[Int(random.next() % UInt64(peers.count))]
                if random.next() % 4 != 0 || self.answerInMonoforum(monoforum, to: peer) == nil {
                    self.receiveInMonoforum(monoforum, from: peer)
                }
            }
        }
    }

    // MARK: - Read state (M6a)

    /// Each chat's read marks: the account's inbox mark, the other side's read of the account's messages (outbox), and
    /// whether the chat is marked unread. Only in a world with read states.
    struct ReadMarks: Equatable {
        var inbox: Int32 = 0
        var outbox: Int32 = 0
        var markedUnread = false
    }
    private(set) var readMarks: [TruthPeer: ReadMarks] = [:]
    /// The highest marks the app has been told for sure (M6a), by a difference or a dialog: what its stored marks must be
    /// at or past once it has converged. Written by the answers. A read's push is not counted (one that arrives during
    /// an account pts gap is dropped, the open Q5), nor is a topic's read in a topic answer (a fill stores a topic only
    /// when none is stored): no topic read reaches the app for sure, so none is held against it.
    var deliveredReads: [TruthPeer: ReadMarks] = [:]

    // MARK: - What a difference carries with no pts (the owner's Q5 answer)

    /// The events made elsewhere with no pts, each with the date it moved the clock to, oldest first; only with
    /// `TruthShape.differenceCarries`. A difference asked from a date carries those after it (`sideEvents(after:)`).
    private(set) var sideLog: [(date: Int32, event: TruthEvent)] = []

    /// `entry`, an event made elsewhere with no pts, kept for the differences after the clock moves on; as it was without
    /// `TruthShape.differenceCarries`.
    private func noteSide(_ entry: TruthLogEntry) -> TruthLogEntry {
        if self.shape.differenceCarries {
            self.date += 1
            self.seq += 1
            self.sideLog.append((self.date, entry.event))
        } else {
            // Unsequenced, a counter event's push may never reach the app (a push fault, or the app's gap wait).
            switch entry.event {
            case let .reaction(chat, _), let .pollVote(chat, _), let .readContents(chat, _, _):
                self.counterEventClock += 1
                self.counterUntoldEvent[chat] = self.counterEventClock
            default:
                break
            }
        }
        return entry
    }

    /// Unread counters, the judgment before the final confirmation (`TruthSession.judgeCountersBeforeConfirmation`): the
    /// clock of counter events made elsewhere that the app may not be told (no pts, and without `differenceCarries` no
    /// difference carries them), each chat's last such event, and the clock when an answer last told the app the chat's
    /// counts (a dialog of it, `truthDialogs`).
    private var counterEventClock = 0
    private var counterUntoldEvent: [TruthPeer: Int] = [:]
    private var counterToldAt: [TruthPeer: Int] = [:]

    func noteCounterTold(_ chat: TruthPeer) {
        self.counterToldAt[chat] = self.counterEventClock
    }

    /// Whether the app may not have been told `chat`'s counts: a counter event it may have missed since an answer last
    /// told them.
    func counterUntold(_ chat: TruthPeer) -> Bool {
        guard let event = self.counterUntoldEvent[chat] else {
            return false
        }
        return event > (self.counterToldAt[chat] ?? 0)
    }

    /// The events made elsewhere with no pts dated after `date`, each with its own date.
    func sideEvents(after date: Int32) -> [(date: Int32, event: TruthEvent)] {
        return self.sideLog.filter { $0.date > date }
    }

    /// The root list's pinned order the last difference carried (`truthDifference`), for the session's told signal.
    var carriedPinnedOrder: [TruthPeer]?

    // MARK: - The refresh machine's entries (launch sync time, Part 4a)

    /// Each entry's version on the server (`TruthShape.refresh`), 1 at the start, one more for each change elsewhere: the
    /// hash its answer carries (`truthAnswer`), so an ask with the stored hash is answered not modified until it changes.
    private(set) var refreshVersions: [TruthRefreshEntry: Int32] = Dictionary(uniqueKeysWithValues: TruthRefreshEntry.allCases.map { ($0, 1) })
    /// The `pts_total_limit` the session's app configuration carries (`TruthSessionDriver`'s seed of it, version 1): every
    /// configuration the server answers carries it too, or a new one would drop the session's limit.
    var appConfigurationPtsTotalLimit: Int32?

    func refreshVersion(_ entry: TruthRefreshEntry) -> Int32 {
        return self.refreshVersions[entry] ?? 1
    }

    /// The entry changed elsewhere: its version goes up; when `signalled` and the entry has a push
    /// (`TruthRefreshEntry.pushes`), the push's entry (pts 0, never logged).
    func changeRefresh(_ entry: TruthRefreshEntry, signalled: Bool) -> TruthLogEntry? {
        self.refreshVersions[entry] = self.refreshVersion(entry) + 1
        if signalled && entry.pushes {
            return TruthLogEntry(pts: 0, ptsCount: 0, event: .refresh(entry))
        }
        return nil
    }

    // MARK: - Pinned saved chats (decision 7)

    /// The saved chats pinned, their saved peers' user ids in order (`TruthShape.pinnedSaved`).
    private(set) var savedPinned: [Int64] = []
    /// The changes of `savedPinned` the app did not make (pinned, unpinned or reordered elsewhere, or a pinned dialog
    /// emptied), each one more; the told signal records the count it told (`savedPinnedToldVersion`).
    private(set) var savedPinnedVersion = 0
    /// The `savedPinnedVersion` the app was told for sure: a `messages.getPinnedSavedDialogs` answer or a saved chats
    /// page's first, or with `TruthShape.differenceCarries` a delivered push or a difference carrying the order.
    var savedPinnedToldVersion = 0
    /// The saved chats' pinned order the last difference carried, for the session's told signal.
    var carriedSavedPinnedOrder: [Int64]?
    /// Each saved peer whose pinned dialog was emptied (and so unpinned), with `savedPinnedVersion` after it: a later word
    /// on its pin than any change recorded before it.
    private(set) var savedPinnedDrops: [Int64: Int] = [:]

    /// Whether the app was told the saved chats' pinned order as it is now.
    var savedPinnedTold: Bool {
        return self.savedPinnedToldVersion == self.savedPinnedVersion
    }

    /// `messages.reorderPinnedSavedDialogs` with `force`: the pinned saved chats become `order`'s saved peers that have a
    /// saved dialog, in order, each once.
    func reorderSavedPinned(_ order: [Int64]) {
        let saved = Set(self.savedTops(.selfUser).map { $0.peer })
        var result: [Int64] = []
        for peer in order where saved.contains(peer) && !result.contains(peer) {
            result.append(peer)
        }
        self.savedPinned = result
    }

    /// `messages.toggleSavedDialogPin`: `peer`'s saved dialog pinned first, or unpinned.
    func toggleSavedPinned(_ peer: Int64, pinned: Bool) {
        var order = self.savedPinned.filter { $0 != peer }
        if pinned {
            order.insert(peer, at: 0)
        }
        self.reorderSavedPinned(order)
    }

    /// The saved chats' pinned order set elsewhere (another device pins, unpins or reorders): `updatePinnedSavedDialogs`,
    /// pushed, never logged. Nil when the order would not change.
    func savedPinnedElsewhere(_ order: [Int64]) -> TruthLogEntry? {
        let before = self.savedPinned
        self.reorderSavedPinned(order)
        if self.savedPinned == before {
            return nil
        }
        self.savedPinnedVersion += 1
        return self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .savedPinnedOrder(self.savedPinned)))
    }

    func marks(_ chat: TruthPeer) -> ReadMarks {
        return self.readMarks[chat] ?? ReadMarks()
    }

    /// The chat's incoming messages above `mark`: what is unread there.
    func unreadAbove(_ chat: TruthPeer, _ mark: Int32) -> Int32 {
        return Int32(self.existing(chat).filter { !$0.outgoing && $0.id > mark }.count)
    }

    /// The topic's incoming messages above its read mark.
    func topicUnread(_ forum: TruthPeer, _ topic: TruthTopic) -> Int32 {
        return Int32(self.topicMessages(forum, topic.id).filter { !$0.outgoing && $0.id > topic.read }.count)
    }

    /// Everything read: each chat's marks at its newest message (0 with none), each topic's at the highest id it held.
    private func markAllRead() {
        for chat in self.chats() {
            let top = self.existing(chat).last?.id ?? 0
            self.readMarks[chat] = ReadMarks(inbox: top, outbox: top, markedUnread: false)
        }
        for forumId in self.shape.forums {
            for index in (self.topicsByForum[forumId] ?? []).indices {
                self.topicsByForum[forumId]![index].read = self.topicsByForum[forumId]![index].maxId
            }
        }
    }

    /// Records that the app was told the chat's marks (at or past `inbox` / `outbox`).
    func noteDeliveredRead(_ chat: TruthPeer, inbox: Int32? = nil, outbox: Int32? = nil) {
        var delivered = self.deliveredReads[chat] ?? ReadMarks()
        if let inbox {
            delivered.inbox = max(delivered.inbox, inbox)
        }
        if let outbox {
            delivered.outbox = max(delivered.outbox, outbox)
        }
        self.deliveredReads[chat] = delivered
    }

    private func appendRead(chat: TruthPeer, outbox: Bool, maxId: Int32) -> TruthLogEntry {
        self.pts += 1
        let entry = TruthLogEntry(pts: self.pts, ptsCount: 1, event: .read(chat: chat, outbox: outbox, maxId: maxId))
        self.accountLog.append(entry)
        return entry
    }

    /// `messages.readHistory`: a private chat's or basic group's inbox mark rises to `maxId`, one entry of the
    /// account's pts when it moved; the chat is no longer marked unread. The answer's pts and count; a channel or an
    /// unknown chat moves nothing.
    func readHistory(_ chat: TruthPeer, maxId: Int32) -> (pts: Int32, ptsCount: Int32) {
        guard !chat.isChannel, var marks = self.readMarks[chat] else {
            return (self.pts, 0)
        }
        marks.markedUnread = false
        let moved = maxId > marks.inbox
        if moved {
            marks.inbox = maxId
        }
        self.readMarks[chat] = marks
        if moved {
            let entry = self.appendRead(chat: chat, outbox: false, maxId: maxId)
            return (entry.pts, 1)
        }
        return (self.pts, 0)
    }

    /// A forum's read up to `maxId` reads its topics too, as the server counts unread messages per message: each topic's
    /// mark rises to its newest message at or below it (nothing for another channel).
    private func readTopics(_ channelId: Int64, upTo maxId: Int32) {
        let forum = TruthPeer.channel(channelId)
        guard self.isForum(forum) else {
            return
        }
        for index in (self.topicsByForum[channelId] ?? []).indices {
            let topic = self.topicsByForum[channelId]![index]
            if let below = self.topicMessages(forum, topic.id).filter({ $0.id <= maxId }).last?.id {
                self.topicsByForum[channelId]![index].read = max(topic.read, below)
            }
        }
    }

    /// `channels.readHistory`: the channel's inbox mark rises, no pts; no longer marked unread; a forum's topics are read
    /// up to it.
    func readChannelHistory(_ channelId: Int64, maxId: Int32) {
        let chat = TruthPeer.channel(channelId)
        guard var marks = self.readMarks[chat] else {
            return
        }
        marks.inbox = max(marks.inbox, maxId)
        marks.markedUnread = false
        self.readMarks[chat] = marks
        self.readTopics(channelId, upTo: maxId)
    }

    /// `messages.markDialogUnread`.
    func markUnread(_ chat: TruthPeer, _ unread: Bool) {
        if self.readMarks[chat] != nil {
            self.readMarks[chat]!.markedUnread = unread
        }
    }

    /// `messages.readDiscussion` of a forum topic, or a read of it elsewhere: its mark rises; false when it did not move
    /// (another peer or topic, or a mark not above it).
    @discardableResult
    func readTopic(_ forum: TruthPeer, topic: Int32, maxId: Int32) -> Bool {
        guard self.isForum(forum), case let .channel(forumId) = forum, let index = self.topicsByForum[forumId]?.firstIndex(where: { $0.id == topic }) else {
            return false
        }
        let moved = self.topicsByForum[forumId]![index].read < maxId
        self.topicsByForum[forumId]![index].read = max(self.topicsByForum[forumId]![index].read, maxId)
        return moved
    }

    /// A read elsewhere: another device of the account reads the chat up to `maxId`, or (outbox) the other side reads
    /// the account's messages. A private chat's or basic group's is an entry of the account's pts, a channel's one with
    /// no pts (pushed, never logged). Nil when the mark would not move.
    func readElsewhere(_ chat: TruthPeer, outbox: Bool, maxId: Int32) -> TruthLogEntry? {
        guard var marks = self.readMarks[chat], maxId > (outbox ? marks.outbox : marks.inbox) else {
            return nil
        }
        if outbox {
            marks.outbox = maxId
        } else {
            marks.inbox = maxId
        }
        self.readMarks[chat] = marks
        if case let .channel(channelId) = chat {
            if !outbox {
                self.readTopics(channelId, upTo: maxId)
            }
            return self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .read(chat: chat, outbox: outbox, maxId: maxId)))
        }
        return self.appendRead(chat: chat, outbox: outbox, maxId: maxId)
    }

    /// A forum topic read elsewhere (`updateReadChannelDiscussionInbox`, never logged); nil when it would not move.
    func readTopicElsewhere(_ forum: TruthPeer, topic: Int32, maxId: Int32) -> TruthLogEntry? {
        guard self.readTopic(forum, topic: topic, maxId: maxId) else {
            return nil
        }
        return self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .readTopic(forum: forum, topic: topic, maxId: maxId)))
    }

    // MARK: - The outbox (M6b)

    /// Each chat's draft as the server keeps it (M6b): set by the app's `messages.saveDraft` and elsewhere, an empty text
    /// clears it. Only in a world with the outbox (`TruthShape.outbox`).
    private(set) var drafts: [TruthPeer: String] = [:]
    /// When each chat's draft was set (decision 9: a dialog carries it with its date).
    private(set) var draftDates: [TruthPeer: Int32] = [:]
    /// Each chat's draft changes so far, here or elsewhere (decision 9): a told signal records the count it told.
    private(set) var draftVersions: [TruthPeer: Int] = [:]
    /// The draft change of each chat the app was told for sure (decision 9): a dialog carrying the draft, a difference
    /// carrying it, or with `TruthShape.differenceCarries` its delivered push (one dropped in the account's gap wait is
    /// carried by the difference after it, the owner's Q5 answer).
    private(set) var deliveredDraftVersions: [TruthPeer: Int] = [:]

    /// The app was told `chat`'s draft `text`: recorded when it is the draft the server holds now.
    func noteDeliveredDraft(_ chat: TruthPeer, text: String) {
        if (self.drafts[chat] ?? "") == text {
            self.deliveredDraftVersions[chat] = self.draftVersions[chat] ?? 0
        }
    }

    /// Whether the app was told `chat`'s draft as the server holds it now.
    func draftTold(_ chat: TruthPeer) -> Bool {
        return self.deliveredDraftVersions[chat] == (self.draftVersions[chat] ?? 0)
    }

    /// `folders.editPeerFolders`: each named chat goes to its folder (1 the archive, which unpins it, anything else the
    /// root list); one
    /// entry of the account's pts for the chats that moved, none when none did (a chat the world does not have moves
    /// nothing). The entry, nil when nothing moved.
    func editFolders(_ peers: [TruthFolderPeer]) -> TruthLogEntry? {
        var moved: [TruthFolderPeer] = []
        for item in peers where self.allChats.contains(item.peer) {
            let archive = item.folderId == 1
            if self.archived.contains(item.peer) != archive {
                if archive {
                    // Archiving a chat unpins it from the root list, as the server does.
                    self.archived.insert(item.peer)
                    self.pinned.removeAll(where: { $0 == item.peer })
                } else {
                    self.archived.remove(item.peer)
                }
                moved.append(TruthFolderPeer(peer: item.peer, folderId: archive ? 1 : 0))
            }
        }
        guard !moved.isEmpty else {
            return nil
        }
        self.pts += 1
        let entry = TruthLogEntry(pts: self.pts, ptsCount: 1, event: .folder(peers: moved))
        self.accountLog.append(entry)
        return entry
    }

    /// `messages.reorderPinnedDialogs` of the root list with `force`: its pinned chats become `order`'s chats the world
    /// has, in order, each once. An archived chat is not in the root list and is left out (archiving one unpins it, and
    /// no chat is pinned and archived at once), as when an order queued before another device archived it arrives.
    func reorderPinned(_ order: [TruthPeer]) {
        var result: [TruthPeer] = []
        for chat in order where self.allChats.contains(chat) && !self.archived.contains(chat) && !result.contains(chat) {
            result.append(chat)
        }
        self.pinned = result
    }

    /// The root list's pinned chats set elsewhere (another device pins, unpins or reorders): `updatePinnedDialogs`,
    /// pushed, never logged. Nil when the order would not change.
    func pinnedElsewhere(_ order: [TruthPeer]) -> TruthLogEntry? {
        let before = self.pinned
        self.reorderPinned(order)
        if self.pinned == before {
            return nil
        }
        return self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .pinnedOrder(self.pinned)))
    }

    /// The clock moves on by one second (the sessions' draft steps, M6b): a draft made after another is dated after it, as
    /// on the real server and device, where one second apart is the usual case. Not one of the model's mutations.
    func tickClock() {
        self.date += 1
    }

    /// `messages.saveDraft` of a chat: its draft becomes `text` (empty clears it).
    func saveDraft(_ chat: TruthPeer, text: String) {
        if text.isEmpty {
            self.drafts[chat] = nil
        } else {
            self.drafts[chat] = text
        }
        self.draftDates[chat] = self.date
        self.draftVersions[chat, default: 0] += 1
    }

    /// A chat's draft set elsewhere (`updateDraftMessage`, pushed, never logged); nil when it would not change.
    func draftElsewhere(_ chat: TruthPeer, text: String) -> TruthLogEntry? {
        guard self.allChats.contains(chat), (self.drafts[chat] ?? "") != text else {
            return nil
        }
        let entry = self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .draft(chat: chat, text: text)))
        self.saveDraft(chat, text: text)
        return entry
    }

    /// `messages.deleteMessages` (account-wide ids): the ids the world still has, each once, one entry per chat, in the
    /// chats' order; the answer's pts (the last entry's) and count (every id deleted), the account's pts and 0 when none was.
    func deleteFromApp(_ ids: [Int32]) -> (pts: Int32, ptsCount: Int32) {
        var count: Int32 = 0
        let unique = Array(Set(ids)).sorted()
        for chat in self.chats() where !chat.isChannel {
            let existing = unique.filter { self.messagesByChat[chat]?[$0] != nil }
            if !existing.isEmpty {
                count += self.delete(chat, existing).ptsCount
            }
        }
        return (self.pts, count)
    }

    /// `channels.deleteMessages`: the ids the channel still has, one entry of its pts; the channel's pts and the count.
    func deleteFromApp(channelId: Int64, _ ids: [Int32]) -> (pts: Int32, ptsCount: Int32) {
        let chat = TruthPeer.channel(channelId)
        let existing = Array(Set(ids)).sorted().filter { self.messagesByChat[chat]?[$0] != nil }
        if existing.isEmpty || self.channelPts[channelId] == nil {
            return (self.channelPts[channelId] ?? 0, 0)
        }
        let entry = self.delete(chat, existing)
        return (entry.pts, entry.ptsCount)
    }

    /// `messages.deleteHistory` of a private chat or basic group, as the app's clear sends it: every message up to
    /// `maxId` deleted, one entry of the account's pts; a chat left empty keeps its old top as a history-cleared service
    /// message, and `maxId` (the app's own service message of the clear) is not judged. The pts and count (nothing
    /// deleted: the account's pts and 0).
    func clearHistoryFromApp(_ chat: TruthPeer, maxId: Int32) -> (pts: Int32, ptsCount: Int32) {
        guard !chat.isChannel, self.messagesByChat[chat] != nil else {
            return (self.pts, 0)
        }
        self.historyClearIds[chat, default: []].insert(maxId)
        let all = self.existing(chat)
        let deleted = all.filter { $0.id <= maxId }
        guard let top = deleted.last else {
            return (self.pts, 0)
        }
        let entry = self.delete(chat, deleted.map { $0.id })
        if deleted.count == all.count {
            self.clearedTop[chat] = (top.id, top.date)
            self.historyClearIds[chat, default: []].insert(top.id)
        }
        return (entry.pts, entry.ptsCount)
    }

    // MARK: - Forums and saved messages (M5c)

    /// Each forum's topics, in the order they were made.
    private var topicsByForum: [Int64: [TruthTopic]] = [:]
    /// Counts topic deletions and saved dialogs emptied, so a session can tell which came before a topic list's sweep.
    private(set) var topicListEventCount = 0
    /// Each forum's deleted topics and the saved dialogs emptied (keyed `.selfUser`, or the monoforum's), with
    /// `topicListEventCount` at their deletion. A saved dialog saved to (written in) again is no longer deleted.
    private(set) var deletedTopics: [TruthPeer: [Int64: Int]] = [:]

    func topics(_ forum: TruthPeer) -> [TruthTopic] {
        guard case let .channel(forumId) = forum else {
            return []
        }
        return self.topicsByForum[forumId] ?? []
    }

    /// The topic a forum message is in: a root's own, its `topic`, or General (1).
    func topicId(of message: TruthMessage) -> Int32 {
        return message.createsTopic ? message.id : (message.topic ?? 1)
    }

    /// The topic's messages, ascending ids.
    func topicMessages(_ forum: TruthPeer, _ topic: Int32) -> [TruthMessage] {
        return self.existing(forum).filter { self.topicId(of: $0) == topic }
    }

    /// The topic and its top while the forum lists it (it holds a message).
    func listedTopic(_ forum: TruthPeer, _ topic: Int32) -> (topic: TruthTopic, top: TruthMessage)? {
        guard let value = self.topics(forum).first(where: { $0.id == topic }), let top = self.topicMessages(forum, topic).last else {
            return nil
        }
        return (value, top)
    }

    /// The forum's listed topics, newest top first (by the top's date, then its id, then the topic).
    func rankedTopics(_ forum: TruthPeer) -> [(topic: TruthTopic, top: TruthMessage)] {
        return self.topics(forum).compactMap { self.listedTopic(forum, $0.id) }.sorted(by: { lhs, rhs in
            return (lhs.top.date, lhs.top.id, lhs.topic.id) > (rhs.top.date, rhs.top.id, rhs.topic.id)
        })
    }

    /// The saved dialogs of `chat`, newest top first: the account's saved messages' (each user saved from and the newest
    /// message saved from them) or a monoforum's (each user who wrote there and the dialog's newest message).
    func savedTops(_ chat: TruthPeer = .selfUser) -> [(peer: Int64, top: TruthMessage)] {
        var tops: [Int64: TruthMessage] = [:]
        for message in self.existing(chat) {
            if let peer = message.savedPeer {
                tops[peer] = message
            }
        }
        return tops.map { (peer: $0.key, top: $0.value) }.sorted(by: { ($0.top.date, $0.top.id) > ($1.top.date, $1.top.id) })
    }

    /// A topic made by its root, a member's service message (nil when `forum` is no forum).
    @discardableResult
    func createTopic(_ forum: TruthPeer, closed: Bool, hidden: Bool, pinned: Bool, from userId: Int64?) -> TruthLogEntry? {
        guard self.isForum(forum), case let .channel(forumId) = forum else {
            return nil
        }
        let author = userId ?? self.members(of: forum)[Int(self.date) % self.members(of: forum).count]
        let entry = self.addMessage(in: forum, fromUserId: author, outgoing: false, text: "topic", createsTopic: true)
        if case let .newMessage(message) = entry.event {
            self.topicsByForum[forumId, default: []].append(TruthTopic(id: message.id, date: message.date, author: author, closed: closed, hidden: hidden, pinned: pinned, maxId: message.id))
        }
        return entry
    }

    /// A member's message in the topic (nil: General, made by its first message); nil when the forum has no such topic.
    /// The topic's `maxId` rises to it.
    @discardableResult
    func receiveInTopic(_ forum: TruthPeer, topic: Int32?, from userId: Int64?, mentioned: Bool = false) -> TruthLogEntry? {
        guard self.isForum(forum), case let .channel(forumId) = forum else {
            return nil
        }
        if let topic, !self.topics(forum).contains(where: { $0.id == topic }) {
            return nil
        }
        let author = userId ?? self.members(of: forum)[Int(self.date) % self.members(of: forum).count]
        let entry = self.addMessage(in: forum, fromUserId: author, outgoing: false, text: "in topic", topic: topic, mentioned: mentioned)
        if case let .newMessage(message) = entry.event {
            let target = topic ?? 1
            if let index = self.topicsByForum[forumId, default: []].firstIndex(where: { $0.id == target }) {
                self.topicsByForum[forumId]![index].maxId = max(self.topicsByForum[forumId]![index].maxId, message.id)
            } else {
                self.topicsByForum[forumId, default: []].append(TruthTopic(id: 1, date: message.date, author: author, closed: false, hidden: false, pinned: false, maxId: message.id))
            }
        }
        return entry
    }

    /// Deletes a topic other than General with all its messages, as one deletion; nil for General or a topic the forum
    /// does not have.
    @discardableResult
    func deleteTopic(_ forum: TruthPeer, _ topic: Int32) -> TruthLogEntry? {
        guard case let .channel(forumId) = forum, topic != 1, self.topics(forum).contains(where: { $0.id == topic }) else {
            return nil
        }
        let ids = self.topicMessages(forum, topic).map { $0.id }
        guard !ids.isEmpty else {
            return nil
        }
        let entry = self.delete(forum, ids)
        self.topicsByForum[forumId]!.removeAll(where: { $0.id == topic })
        self.topicListEventCount += 1
        self.deletedTopics[forum, default: [:]][Int64(topic)] = self.topicListEventCount
        return entry
    }

    /// The account's message in its saved messages, saved from `savedPeer`; nil without saved messages.
    @discardableResult
    func saveMessage(savedPeer: Int64) -> TruthLogEntry? {
        guard self.shape.savedMessages else {
            return nil
        }
        self.deletedTopics[.selfUser]?[savedPeer] = nil
        return self.addMessage(in: .selfUser, fromUserId: TruthWorld.accountId, outgoing: true, text: "saved", savedPeer: savedPeer)
    }

    /// A user's message in the monoforum, in their dialog (decision 8); nil when `chat` is no monoforum. A dialog emptied
    /// before is no longer deleted.
    @discardableResult
    func receiveInMonoforum(_ chat: TruthPeer, from userId: Int64) -> TruthLogEntry? {
        guard self.isMonoforum(chat) else {
            return nil
        }
        self.deletedTopics[chat]?[userId] = nil
        return self.addMessage(in: chat, fromUserId: userId, outgoing: false, text: "monoforum", savedPeer: userId)
    }

    /// The account's answer in the user's monoforum dialog, from another device; nil when `chat` is no monoforum or the
    /// dialog has no message.
    @discardableResult
    func answerInMonoforum(_ chat: TruthPeer, to userId: Int64) -> TruthLogEntry? {
        guard self.isMonoforum(chat), self.savedTops(chat).contains(where: { $0.peer == userId }) else {
            return nil
        }
        return self.addMessage(in: chat, fromUserId: TruthWorld.accountId, outgoing: true, text: "answer", savedPeer: userId)
    }

    // MARK: - Stories' storage (decision 5)

    /// The seed of the stories messages carry (`storyReference(in:id:)`), and of those they reply to (`storyReply(in:id:)`).
    let storySeed: UInt64
    let storyReplySeed: UInt64
    /// Each story peer's stories, in the order posted (ids from 1).
    private(set) var stories: [Int64: [TruthStory]] = [:]

    /// One to three stories for each story peer (decision 5), from a stream of their own.
    private func startStories(seed: UInt64) {
        guard self.shape.stories else {
            return
        }
        var random = TruthRandom(seed: seed ^ 0x5701e0)
        for peer in self.shape.storyPeers {
            for _ in 0 ..< 1 + Int(random.next() % 3) {
                let _ = self.postStory(peer)
            }
        }
    }

    func story(_ key: TruthStoryKey) -> TruthStory? {
        return self.stories[key.peer]?.first(where: { $0.id == key.id })
    }

    /// Posts a story of `peer`; its key.
    func postStory(_ peer: Int64) -> TruthStoryKey {
        let id = Int32((self.stories[peer]?.count ?? 0) + 1)
        self.stories[peer, default: []].append(TruthStory(id: id, date: self.date))
        return TruthStoryKey(peer: peer, id: id)
    }

    /// Deletes or expires a live story; false when it is not live.
    @discardableResult
    func endStory(_ key: TruthStoryKey, deleted: Bool) -> Bool {
        guard let index = self.stories[key.peer]?.firstIndex(where: { $0.id == key.id }), self.stories[key.peer]![index].live else {
            return false
        }
        if deleted {
            self.stories[key.peer]![index].deleted = true
        } else {
            self.stories[key.peer]![index].expired = true
        }
        return true
    }

    // MARK: - Stickers' storage (decision 6)

    /// The seed of the custom emoji messages carry (`customEmoji(in:id:)`).
    let stickerSeed: UInt64
    /// The installed sticker sets and custom-emoji sets, in the server's order.
    private(set) var installedStickers: [Int64] = []
    private(set) var installedEmoji: [Int64] = []

    func setInstalled(_ kind: TruthStickerKind, _ ids: [Int64]) {
        switch kind {
        case .stickers:
            self.installedStickers = ids
        case .emoji:
            self.installedEmoji = ids
        }
    }

    /// Two to four sticker sets and one to three custom-emoji sets installed (decision 6), from a stream of their own after
    /// every other, in a drawn order.
    private func startStickerSets(seed: UInt64) {
        guard self.shape.stickers else {
            return
        }
        var random = TruthRandom(seed: seed ^ 0x571c40)
        for (kind, range) in [(TruthStickerKind.stickers, 2 ... 4), (.emoji, 1 ... 3)] {
            var candidates = TruthWorld.stickerCatalog.filter { $0.kind == kind }.map { $0.id }
            var installed: [Int64] = []
            for _ in 0 ..< range.lowerBound + Int(random.next() % UInt64(range.count)) {
                installed.append(candidates.remove(at: Int(random.next() % UInt64(candidates.count))))
            }
            self.setInstalled(kind, installed)
        }
    }

    // MARK: - Chat folders (decision 4)

    /// The account's folders, in order.
    private(set) var chatFolders: [TruthChatFolder] = []
    /// The id the next folder made elsewhere takes (the app's own start at 200, `TruthSessionDriver`).
    private var nextChatFolderId: Int32 = 2

    /// One to three folders (decision 4), from a stream of their own after every other: each with one to three of the
    /// folder chats, now and then one left out and one pinned, and a peer category or an exclusion now and then.
    private func startChatFolders(seed: UInt64) {
        guard self.shape.folders else {
            return
        }
        var random = TruthRandom(seed: seed ^ 0xf01de0)
        for _ in 0 ..< 1 + Int(random.next() % 3) {
            let folder = TruthWorld.drawChatFolder(id: self.nextChatFolderId, title: "F\(self.nextChatFolderId)", shape: self.shape, random: &random)
            self.nextChatFolderId += 1
            self.chatFolders.append(folder)
        }
    }

    /// A folder of one to three of the shape's folder chats: one in three pins its first pinnable chat, one in four leaves a
    /// chat out, one in four has a peer category or an exclusion.
    static func drawChatFolder(id: Int32, title: String, shape: TruthShape, random: inout TruthRandom) -> TruthChatFolder {
        let chats = shape.folderChats
        var included: [TruthPeer] = []
        for _ in 0 ..< 1 + Int(random.next() % 3) {
            let chat = chats[Int(random.next() % UInt64(chats.count))]
            if !included.contains(chat) {
                included.append(chat)
            }
        }
        var pinned: [TruthPeer] = []
        if random.next() % 3 == 0, let chat = included.first(where: { shape.folderPinnableChats.contains($0) }) {
            pinned = [chat]
            included.removeAll(where: { $0 == chat })
        }
        var excluded: [TruthPeer] = []
        if random.next() % 4 == 0, let chat = chats.first(where: { !included.contains($0) && !pinned.contains($0) }) {
            excluded = [chat]
        }
        let flagChoices: [Int32] = [1 << 0, 1 << 2, 1 << 11, 1 << 13]
        let flags: Int32 = random.next() % 4 == 0 ? flagChoices[Int(random.next() % UInt64(flagChoices.count))] : 0
        return TruthChatFolder(id: id, title: title, included: included, excluded: excluded, pinned: pinned, flags: flags)
    }

    /// `messages.updateDialogFilter`: the folder is set (a new one goes last) or, with nil, deleted. The chats the world
    /// does not have are left out, as the server drops peers it cannot resolve.
    func setChatFolder(id: Int32, _ folder: TruthChatFolder?) {
        if var folder {
            folder.included = folder.included.filter { self.allChats.contains($0) }
            folder.excluded = folder.excluded.filter { self.allChats.contains($0) }
            folder.pinned = folder.pinned.filter { self.allChats.contains($0) }
            if let index = self.chatFolders.firstIndex(where: { $0.id == id }) {
                self.chatFolders[index] = folder
            } else {
                self.chatFolders.append(folder)
            }
        } else {
            self.chatFolders.removeAll(where: { $0.id == id })
        }
    }

    /// `messages.updateDialogFiltersOrder`: the folders `order` names go first, in its order; the others keep theirs after
    /// them.
    func reorderChatFolders(_ order: [Int32]) {
        var result: [TruthChatFolder] = []
        for id in order {
            if let folder = self.chatFolders.first(where: { $0.id == id }), !result.contains(where: { $0.id == id }) {
                result.append(folder)
            }
        }
        result.append(contentsOf: self.chatFolders.filter { folder in !result.contains(where: { $0.id == folder.id }) })
        self.chatFolders = result
    }

    /// A folder made, changed or deleted elsewhere (decision 4): `updateDialogFilter`, or with `asChanged`
    /// `updateDialogFilters` (the app then asks for them all); pushed, never logged. Nil when nothing would change.
    func chatFolderElsewhere(id: Int32, _ folder: TruthChatFolder?, asChanged: Bool) -> TruthLogEntry? {
        let before = self.chatFolders
        self.setChatFolder(id: id, folder)
        if self.chatFolders == before {
            return nil
        }
        let push: TruthChatFoldersPush = asChanged ? .changed : .folder(id: id, self.chatFolders.first(where: { $0.id == id }))
        return TruthLogEntry(pts: 0, ptsCount: 0, event: .chatFolders(push))
    }

    /// A new folder made elsewhere: the next id, a folder drawn from `random`.
    func newChatFolderElsewhere(random: inout TruthRandom, asChanged: Bool) -> TruthLogEntry? {
        let id = self.nextChatFolderId
        self.nextChatFolderId += 1
        return self.chatFolderElsewhere(id: id, TruthWorld.drawChatFolder(id: id, title: "F\(id)", shape: self.shape, random: &random), asChanged: asChanged)
    }

    /// The folders reordered elsewhere (`updateDialogFilterOrder`, every folder's id); nil when the order would not change.
    func chatFolderOrderElsewhere(_ order: [Int32]) -> TruthLogEntry? {
        let before = self.chatFolders.map { $0.id }
        self.reorderChatFolders(order)
        let after = self.chatFolders.map { $0.id }
        if after == before {
            return nil
        }
        return TruthLogEntry(pts: 0, ptsCount: 0, event: .chatFolders(.order(after)))
    }

    private var allChats: [TruthPeer] = []

    /// Each megagroup's comment thread (M5b): its top message, the oldest message after the first that replies to nothing
    /// when the first reply was drawn.
    private(set) var threadTops: [TruthPeer: Int32] = [:]

    /// A reply in the megagroup's thread; nil for any other chat, and for one with no message to reply to yet.
    @discardableResult
    func receiveInThread(_ chat: TruthPeer) -> TruthLogEntry? {
        guard chat.isChannel, !self.isBroadcast(chat) else {
            return nil
        }
        // Never message 1: thread id 1 is a forum's General topic, which the app gives to messages that reply to nothing.
        guard let top = self.threadTops[chat] ?? self.existing(chat).first(where: { $0.replyToTop == nil && $0.id > 1 })?.id else {
            return nil
        }
        self.threadTops[chat] = top
        let author = self.members(of: chat)[Int(self.date) % self.members(of: chat).count]
        return self.addMessage(in: chat, fromUserId: author, outgoing: false, text: "reply", replyToTop: top)
    }

    /// A pinned message (a pinned post in a broadcast channel).
    @discardableResult
    func receivePinned(_ chat: TruthPeer) -> TruthLogEntry {
        let author: Int64? = self.isBroadcast(chat) ? nil : self.members(of: chat)[Int(self.date) % self.members(of: chat).count]
        return self.addMessage(in: chat, fromUserId: author, outgoing: false, text: "pinned", pinned: true)
    }

    /// The replies in the thread whose top is `top`, ascending ids.
    func replies(_ chat: TruthPeer, top: Int32) -> [TruthMessage] {
        return self.existing(chat).filter { $0.replyToTop == top }
    }

    /// The archive (folder 1, M4): chats the server lists only there, muted, so a new message leaves them there. Empty
    /// unless `arrangeChatList` drew some.
    var archived = Set<TruthPeer>()
    /// The root list's pinned chats, in order: listed first on the root list's first page and by `getPinnedDialogs`.
    var pinned: [TruthPeer] = []

    /// Draws up to two archived chats and up to two pinned ones (never both), from a stream of their own, so the
    /// world's messages are the ones every seed has drawn.
    func arrangeChatList(seed: UInt64) {
        var random = TruthRandom(seed: seed ^ 0xa4c1)
        var candidates = self.chats()
        for _ in 0 ..< Int(random.next() % 3) where !candidates.isEmpty {
            self.archived.insert(candidates.remove(at: Int(random.next() % UInt64(candidates.count))))
        }
        for _ in 0 ..< Int(random.next() % 3) where !candidates.isEmpty {
            self.pinned.append(candidates.remove(at: Int(random.next() % UInt64(candidates.count))))
        }
    }

    func chats() -> [TruthPeer] {
        return self.allChats
    }

    /// The chat's messages, ascending ids.
    func existing(_ chat: TruthPeer) -> [TruthMessage] {
        return (self.messagesByChat[chat] ?? [:]).values.sorted(by: { $0.id < $1.id })
    }

    func message(_ chat: TruthPeer, _ id: Int32) -> TruthMessage? {
        return self.messagesByChat[chat]?[id]
    }

    /// The private-chat or basic-group message with account-wide id `id`, if it exists.
    func accountMessage(_ id: Int32) -> TruthMessage? {
        for chat in self.chats() where !chat.isChannel {
            if let message = self.messagesByChat[chat]?[id] {
                return message
            }
        }
        return nil
    }

    /// A message from `userId` (a member, or a random one when nil); a post in a broadcast channel.
    @discardableResult
    func receive(in chat: TruthPeer, from userId: Int64?, text: String) -> TruthLogEntry {
        let author: Int64?
        if self.isBroadcast(chat) {
            author = nil
        } else {
            author = userId ?? self.members(of: chat)[Int(self.date) % self.members(of: chat).count]
        }
        return self.addMessage(in: chat, fromUserId: author, outgoing: false, text: text)
    }

    /// The account's own message, sent from another device. A broadcast channel takes a post instead.
    @discardableResult
    func sendFromOtherDevice(in chat: TruthPeer, text: String) -> TruthLogEntry {
        if self.isBroadcast(chat) {
            return self.receive(in: chat, from: nil, text: text)
        }
        return self.addMessage(in: chat, fromUserId: TruthWorld.accountId, outgoing: true, text: text)
    }

    @discardableResult
    func edit(_ chat: TruthPeer, _ id: Int32, text: String) -> TruthLogEntry {
        guard var message = self.messagesByChat[chat]?[id] else {
            preconditionFailure("truth world: edit of \(chat) \(id), which does not exist")
        }
        self.date += 1
        message.text = text
        message.editDate = self.date
        self.messagesByChat[chat]![id] = message
        return self.append(TruthEvent.edit(message), chat: chat, ptsCount: 1)
    }

    @discardableResult
    func delete(_ chat: TruthPeer, _ ids: [Int32]) -> TruthLogEntry {
        precondition(!ids.isEmpty)
        let listsSaved = self.listsSavedDialogs(chat)
        let savedBefore = listsSaved ? Set(self.savedTops(chat).map { $0.peer }) : []
        defer {
            if listsSaved {
                for peer in savedBefore.subtracting(self.savedTops(chat).map { $0.peer }) {
                    self.topicListEventCount += 1
                    self.deletedTopics[chat, default: [:]][peer] = self.topicListEventCount
                    // An emptied saved dialog is no longer pinned (decision 7), with nothing pushed: untold.
                    if chat == .selfUser, self.savedPinned.contains(peer) {
                        self.savedPinned.removeAll(where: { $0 == peer })
                        self.savedPinnedVersion += 1
                        self.savedPinnedDrops[peer] = self.savedPinnedVersion
                    }
                }
            }
        }
        for id in ids {
            precondition(self.messagesByChat[chat]?[id] != nil, "truth world: delete of \(chat) \(id), which does not exist")
            self.messagesByChat[chat]![id] = nil
        }
        return self.append(TruthEvent.delete(chat: chat, ids: ids), chat: chat, ptsCount: Int32(ids.count))
    }

    /// Deletes every message of a private chat or basic group; the chat list keeps the old top as a history-cleared
    /// service message (`clearedTop`). Nil when the chat holds nothing.
    @discardableResult
    func clearHistory(_ chat: TruthPeer) -> TruthLogEntry? {
        precondition(!chat.isChannel, "truth world: channels are not cleared")
        let all = self.existing(chat)
        guard let top = all.last else {
            return nil
        }
        let entry = self.delete(chat, all.map { $0.id })
        self.clearedTop[chat] = (top.id, top.date)
        self.historyClearIds[chat, default: []].insert(top.id)
        return entry
    }

    /// The entries of the account's log after `pts`, oldest first.
    func accountLog(after pts: Int32) -> [TruthLogEntry] {
        return self.accountLog.filter { $0.pts > pts }
    }

    func channelLog(_ channelId: Int64, after pts: Int32) -> [TruthLogEntry] {
        return (self.channelLogs[channelId] ?? []).filter { $0.pts > pts }
    }

    private func addMessage(in chat: TruthPeer, fromUserId: Int64?, outgoing: Bool, text: String, replyToTop: Int32? = nil, pinned: Bool = false, topic: Int32? = nil, createsTopic: Bool = false, savedPeer: Int64? = nil, mentioned: Bool = false, poll: Bool = false) -> TruthLogEntry {
        if !self.holdsClock {
            self.date += 1
        }
        let id: Int32
        if case let .channel(channelId) = chat {
            id = self.nextChannelMessageId[channelId]!
            self.nextChannelMessageId[channelId] = id + 1
        } else {
            id = self.nextAccountMessageId
            self.nextAccountMessageId += 1
        }
        // A topic's root is a service message, which has no text.
        var message = TruthMessage(id: id, chat: chat, fromUserId: fromUserId, outgoing: outgoing, date: self.date, text: createsTopic ? "" : "\(text) \(chat) \(id)", replyToTop: replyToTop, pinned: pinned, topic: topic, createsTopic: createsTopic, savedPeer: savedPeer)
        message.mentioned = mentioned
        message.mentionUnseen = mentioned
        message.poll = poll
        if !createsTopic {
            message.customEmoji = self.customEmoji(in: chat, id: id)
            message.story = self.storyReference(in: chat, id: id)
            if message.story == nil && replyToTop == nil && topic == nil {
                message.replyStory = self.storyReply(in: chat, id: id)
            }
        }
        self.messagesByChat[chat]![id] = message
        self.clearedTop[chat] = nil
        return self.append(TruthEvent.newMessage(message), chat: chat, ptsCount: 1)
    }

    private func append(_ event: TruthEvent, chat: TruthPeer, ptsCount: Int32) -> TruthLogEntry {
        if case let .channel(channelId) = chat {
            let pts = self.channelPts[channelId]! + ptsCount
            self.channelPts[channelId] = pts
            let entry = TruthLogEntry(pts: pts, ptsCount: ptsCount, event: event)
            self.channelLogs[channelId]!.append(entry)
            return entry
        } else {
            self.pts += ptsCount
            let entry = TruthLogEntry(pts: self.pts, ptsCount: ptsCount, event: event)
            self.accountLog.append(entry)
            return entry
        }
    }
}

extension TruthPeer {
    var isChannel: Bool {
        if case .channel = self {
            return true
        }
        return false
    }
}

// MARK: - Stories (decision 5)

extension TruthWorld {
    /// The story a new message is (decision 5): in a world with stories, one message in five is the media of one of the
    /// story peers' stories, live or not, a hash of the seed, its chat and id (no stream draws).
    func storyReference(in chat: TruthPeer, id: Int32) -> TruthStoryKey? {
        guard self.shape.stories else {
            return nil
        }
        let keys = self.shape.storyPeers.flatMap { peer in (self.stories[peer] ?? []).map { TruthStoryKey(peer: peer, id: $0.id) } }
        guard !keys.isEmpty else {
            return nil
        }
        let chatKey: UInt64
        switch chat {
        case let .user(id):
            chatKey = UInt64(bitPattern: id)
        case let .chat(id):
            chatKey = UInt64(bitPattern: id) | (1 << 40)
        case let .channel(id):
            chatKey = UInt64(bitPattern: id) | (2 << 40)
        case .selfUser:
            chatKey = 3 << 40
        }
        var random = TruthRandom(seed: self.storySeed ^ (chatKey &* 0x100000001b3) ^ (UInt64(UInt32(bitPattern: id)) &* 0x9e3779b1))
        guard random.next() % 5 == 0 else {
            return nil
        }
        return keys[Int(random.next() % UInt64(keys.count))]
    }

    /// The story a new message replies to (decision 5): in a private chat with a story peer, one message in six replies
    /// to one of that user's stories, live or not, a hash of the seed, the user and the id (no stream draws).
    func storyReply(in chat: TruthPeer, id: Int32) -> TruthStoryKey? {
        guard self.shape.stories, self.shape.storyReplies, case let .user(userId) = chat, self.shape.storyPeers.contains(userId), let stories = self.stories[userId], !stories.isEmpty else {
            return nil
        }
        var random = TruthRandom(seed: self.storyReplySeed ^ (UInt64(bitPattern: userId) &* 0x100000001b3) ^ (UInt64(UInt32(bitPattern: id)) &* 0x9e3779b1))
        guard random.next() % 6 == 0 else {
            return nil
        }
        return TruthStoryKey(peer: userId, id: stories[Int(random.next() % UInt64(stories.count))].id)
    }

    /// A story posted elsewhere by one of the story peers (`updateStory`, pushed, never logged).
    func storyPostedElsewhere(random: inout TruthRandom) -> TruthLogEntry? {
        let peers = self.shape.storyPeers
        guard !peers.isEmpty else {
            return nil
        }
        let key = self.postStory(peers[Int(random.next() % UInt64(peers.count))])
        return TruthLogEntry(pts: 0, ptsCount: 0, event: .story(key, deleted: false))
    }

    /// A live story deleted (`updateStory` with `storyItemDeleted`, pushed, never logged) or expired (nothing pushed:
    /// the server tells no expiry) elsewhere; nil when no story is live. The key ended, and its push when deleted.
    func storyEndedElsewhere(deleted: Bool, random: inout TruthRandom) -> (key: TruthStoryKey, entry: TruthLogEntry?)? {
        let live = self.shape.storyPeers.flatMap { peer in (self.stories[peer] ?? []).filter { $0.live }.map { TruthStoryKey(peer: peer, id: $0.id) } }
        guard !live.isEmpty else {
            return nil
        }
        let key = live[Int(random.next() % UInt64(live.count))]
        self.endStory(key, deleted: deleted)
        return (key, deleted ? TruthLogEntry(pts: 0, ptsCount: 0, event: .story(key, deleted: true)) : nil)
    }
}

/// SplitMix64: the sessions' only source of randomness, so a seed replays a session exactly.
// MARK: - Stickers and custom emoji (decision 6)

extension TruthWorld {
    /// The catalog (decision 6): six sticker sets (7001…7006) and four custom-emoji sets (7101…7104).
    static let stickerCatalog: [TruthStickerSet] = (Int64(7001) ... 7006).map { TruthStickerSet(id: $0, kind: .stickers) } + (Int64(7101) ... 7104).map { TruthStickerSet(id: $0, kind: .emoji) }

    static func stickerSet(_ id: Int64) -> TruthStickerSet? {
        return TruthWorld.stickerCatalog.first(where: { $0.id == id })
    }

    /// The catalog's set a document is in.
    static func stickerSet(ofDocument document: Int64) -> TruthStickerSet? {
        return TruthWorld.stickerSet(document / 100).flatMap { $0.documents.contains(document) ? $0 : nil }
    }

    /// The installed sets of `kind`, in the server's order.
    func installedStickerSets(_ kind: TruthStickerKind) -> [Int64] {
        return kind == .stickers ? self.installedStickers : self.installedEmoji
    }

    /// The custom emoji a new message carries (decision 6): in a world with stickers, one message in four carries one of
    /// the catalog's custom-emoji documents, a hash of the seed, its chat and id (no stream draws).
    func customEmoji(in chat: TruthPeer, id: Int32) -> [Int64] {
        guard self.shape.stickers else {
            return []
        }
        let chatKey: UInt64
        switch chat {
        case let .user(id):
            chatKey = UInt64(bitPattern: id)
        case let .chat(id):
            chatKey = UInt64(bitPattern: id) | (1 << 40)
        case let .channel(id):
            chatKey = UInt64(bitPattern: id) | (2 << 40)
        case .selfUser:
            chatKey = 3 << 40
        }
        var random = TruthRandom(seed: self.stickerSeed ^ (chatKey &* 0x100000001b3) ^ (UInt64(UInt32(bitPattern: id)) &* 0x9e3779b1))
        guard random.next() % 4 == 0 else {
            return []
        }
        let documents = TruthWorld.stickerCatalog.filter { $0.kind == .emoji }.flatMap { $0.documents }
        return [documents[Int(random.next() % UInt64(documents.count))]]
    }

    /// Installs `id` first (`messages.installStickerSet`, or `toggleStickerSets` with `unarchive`); false when installed
    /// already or not in the catalog.
    @discardableResult
    func installStickerSet(_ id: Int64) -> Bool {
        guard let set = TruthWorld.stickerSet(id), !self.installedStickerSets(set.kind).contains(id) else {
            return false
        }
        self.setInstalled(set.kind, [id] + self.installedStickerSets(set.kind))
        return true
    }

    /// Uninstalls (or archives) `id` (`messages.uninstallStickerSet`, `toggleStickerSets`); false when not installed.
    @discardableResult
    func uninstallStickerSet(_ id: Int64) -> Bool {
        guard let set = TruthWorld.stickerSet(id), self.installedStickerSets(set.kind).contains(id) else {
            return false
        }
        self.setInstalled(set.kind, self.installedStickerSets(set.kind).filter { $0 != id })
        return true
    }

    /// `messages.reorderStickerSets`: the installed sets `order` names go first, in its order; the others keep theirs
    /// after them.
    func reorderStickerSets(_ kind: TruthStickerKind, _ order: [Int64]) {
        let installed = self.installedStickerSets(kind)
        var result: [Int64] = []
        for id in order where installed.contains(id) && !result.contains(id) {
            result.append(id)
        }
        result.append(contentsOf: installed.filter { !result.contains($0) })
        self.setInstalled(kind, result)
    }

    /// A set installed or uninstalled elsewhere (decision 6): `updateStickerSets`, pushed, never logged; nil when nothing
    /// would change (nothing left to install, or nothing installed).
    func stickerSetsChangedElsewhere(_ kind: TruthStickerKind, install: Bool, random: inout TruthRandom) -> (entry: TruthLogEntry, id: Int64)? {
        let installed = self.installedStickerSets(kind)
        let candidates = install ? TruthWorld.stickerCatalog.filter { $0.kind == kind && !installed.contains($0.id) }.map { $0.id } : installed
        guard !candidates.isEmpty else {
            return nil
        }
        let id = candidates[Int(random.next() % UInt64(candidates.count))]
        if install {
            self.installStickerSet(id)
        } else {
            self.uninstallStickerSet(id)
        }
        return (TruthLogEntry(pts: 0, ptsCount: 0, event: .stickerSets(.changed(kind))), id)
    }

    /// The installed sets reordered elsewhere (decision 6), the last moved first: `updateStickerSetsOrder`, pushed, never
    /// logged; nil with fewer than two.
    func stickerSetsReorderedElsewhere(_ kind: TruthStickerKind) -> TruthLogEntry? {
        var order = self.installedStickerSets(kind)
        guard order.count >= 2 else {
            return nil
        }
        order.insert(order.removeLast(), at: 0)
        self.setInstalled(kind, order)
        return TruthLogEntry(pts: 0, ptsCount: 0, event: .stickerSets(.order(kind, order)))
    }
}

struct TruthRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed
    }

    mutating func next() -> UInt64 {
        self.state &+= 0x9e3779b97f4a7c15
        var z = self.state
        z = (z ^ (z >> 30)) &* 0xbf58476d1ce4e5b9
        z = (z ^ (z >> 27)) &* 0x94d049bb133111eb
        return z ^ (z >> 31)
    }
}

// MARK: - Unread counters (plan 2a)

extension TruthWorld {
    /// A member's mention of the account, unseen: in a basic group or megagroup, or in a forum's topic (`topic`, nil for
    /// General). Nil in a chat where nobody else writes or with no such topic.
    @discardableResult
    func receiveMention(_ chat: TruthPeer, topic: Int32? = nil) -> TruthLogEntry? {
        guard self.shape.counters, self.allChats.contains(chat) else {
            return nil
        }
        if self.isForum(chat) {
            return self.receiveInTopic(chat, topic: topic, from: nil, mentioned: true)
        }
        switch chat {
        case .chat, .channel:
            guard !self.isBroadcast(chat), !self.members(of: chat).isEmpty else {
                return nil
            }
            let author = self.members(of: chat)[Int(self.date) % self.members(of: chat).count]
            return self.addMessage(in: chat, fromUserId: author, outgoing: false, text: "mention", mentioned: true)
        default:
            return nil
        }
    }

    /// A member's reaction to the newest of the account's messages in `chat` with no reaction yet, unseen; nil without
    /// one (a broadcast channel has none: its posts are nobody's).
    @discardableResult
    func reactElsewhere(_ chat: TruthPeer) -> TruthLogEntry? {
        guard self.shape.counters, !self.isBroadcast(chat), let target = self.existing(chat).last(where: { $0.outgoing && $0.reactor == nil && !$0.createsTopic }) else {
            return nil
        }
        let reactor: Int64
        if case let .user(userId) = chat {
            reactor = userId
        } else if let member = self.members(of: chat).first {
            reactor = member
        } else {
            return nil
        }
        var message = target
        message.reactor = reactor
        message.reactionUnseen = true
        self.messagesByChat[chat]![target.id] = message
        return self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .reaction(chat: chat, id: target.id)))
    }

    /// A member's vote on the newest of the account's polls in `chat` whose vote is seen, unseen; with no such poll, the
    /// account's poll, sent from another device (the next vote goes to it). Nil in a broadcast channel (its posts are
    /// nobody's), a forum, or a group nobody else writes in.
    @discardableResult
    func voteElsewhere(_ chat: TruthPeer) -> TruthLogEntry? {
        guard self.shape.counters, self.allChats.contains(chat), !self.isBroadcast(chat), !self.isForum(chat) else {
            return nil
        }
        switch chat {
        case .user:
            break
        case .chat, .channel:
            if self.members(of: chat).isEmpty {
                return nil
            }
        default:
            return nil
        }
        guard let target = self.existing(chat).last(where: { $0.outgoing && $0.poll && !$0.pollVotesUnseen }) else {
            return self.addMessage(in: chat, fromUserId: TruthWorld.accountId, outgoing: true, text: "poll", poll: true)
        }
        var message = target
        message.pollVotesUnseen = true
        self.messagesByChat[chat]![target.id] = message
        return self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .pollVote(chat: chat, id: target.id)))
    }

    /// A read of `ids`' contents elsewhere (another device of the account opens them): each one's unseen mention,
    /// reaction and poll vote seen. A private chat's or basic group's is an entry of the account's pts, a channel's one with no pts,
    /// with the forum topic of the first id. Nil when none of them was unseen.
    @discardableResult
    func readContentsElsewhere(_ chat: TruthPeer, ids: [Int32]) -> TruthLogEntry? {
        var read: [Int32] = []
        for id in ids.sorted() {
            guard var message = self.messagesByChat[chat]?[id], message.mentionUnseen || message.reactionUnseen || message.pollVotesUnseen else {
                continue
            }
            message.mentionUnseen = false
            message.reactionUnseen = false
            message.pollVotesUnseen = false
            self.messagesByChat[chat]![id] = message
            read.append(id)
        }
        guard let first = read.first, let message = self.messagesByChat[chat]?[first] else {
            return nil
        }
        if chat.isChannel {
            let topic: Int32? = self.isForum(chat) ? self.topicId(of: message) : nil
            return self.noteSide(TruthLogEntry(pts: 0, ptsCount: 0, event: .readContents(chat: chat, topic: topic, ids: read)))
        }
        self.pts += 1
        let entry = TruthLogEntry(pts: self.pts, ptsCount: 1, event: .readContents(chat: chat, topic: nil, ids: read))
        self.accountLog.append(entry)
        return entry
    }

    /// "Read all" elsewhere (another device reads every mention and reaction of the chat, or of one forum topic): the
    /// server's read of contents of each unseen id, as one update (the owner). Nil with nothing unseen.
    @discardableResult
    func readAllContentsElsewhere(_ chat: TruthPeer, topic: Int32? = nil) -> TruthLogEntry? {
        let messages = topic.map { self.topicMessages(chat, $0) } ?? self.existing(chat)
        return self.readContentsElsewhere(chat, ids: messages.filter { $0.mentionUnseen || $0.reactionUnseen || $0.pollVotesUnseen }.map { $0.id })
    }

    /// The app's read of contents of messages of the account's pts (`messages.readMessageContents`: private chats and
    /// basic groups): each one's unseen mention, reaction and vote seen, one entry of the account's pts per chat that
    /// read any; the account's pts with no count when none did.
    func readContentsFromApp(_ ids: [Int32]) -> (pts: Int32, ptsCount: Int32) {
        var count: Int32 = 0
        for chat in self.allChats where !chat.isChannel {
            let chatIds = ids.filter { self.messagesByChat[chat]?[$0] != nil }
            if !chatIds.isEmpty, self.readContentsElsewhere(chat, ids: chatIds) != nil {
                count += 1
            }
        }
        return (self.pts, count)
    }

    /// The app's read of contents of a channel's messages (`channels.readMessageContents`): each one's unseen mention,
    /// reaction and vote seen, with no pts.
    func readContentsFromApp(channelId: Int64, _ ids: [Int32]) {
        let chat = TruthPeer.channel(channelId)
        for id in ids {
            guard var message = self.messagesByChat[chat]?[id] else {
                continue
            }
            message.mentionUnseen = false
            message.reactionUnseen = false
            message.pollVotesUnseen = false
            self.messagesByChat[chat]![id] = message
        }
    }

    /// The app's read-all of `kind` of a chat or a forum topic (`messages.readMentions`, `readReactions`,
    /// `readPollVotes`): a channel's sees that kind of its messages with its pts and count 0; a private chat's or basic
    /// group's is a read of contents of those messages, an entry of the account's pts (all three of theirs seen, as
    /// the app takes the entry), the pts with no count when nothing was unseen.
    func readAllFromApp(_ chat: TruthPeer, topic: Int32?, kind: TruthCounterKind) -> (pts: Int32, ptsCount: Int32) {
        let messages = topic.map { self.topicMessages(chat, $0) } ?? self.existing(chat)
        let ids = messages.filter { kind == .mention ? $0.mentionUnseen : (kind == .reaction ? $0.reactionUnseen : $0.pollVotesUnseen) }.map { $0.id }
        if case let .channel(channelId) = chat {
            for id in ids {
                guard var message = self.messagesByChat[chat]?[id] else {
                    continue
                }
                if kind == .mention {
                    message.mentionUnseen = false
                } else if kind == .reaction {
                    message.reactionUnseen = false
                } else {
                    message.pollVotesUnseen = false
                }
                self.messagesByChat[chat]![id] = message
            }
            return (self.channelPts[channelId] ?? 0, 0)
        }
        if let entry = self.readContentsElsewhere(chat, ids: ids) {
            return (entry.pts, entry.ptsCount)
        }
        return (self.pts, 0)
    }

    /// What the answers record as told the app (reads, drafts, channel pts), kept around a final confirmation whose
    /// answers the app writes only the counters of.
    func toldSnapshot() -> (reads: [TruthPeer: ReadMarks], drafts: [TruthPeer: Int], channelPts: [Int64: Int32]) {
        return (self.deliveredReads, self.deliveredDraftVersions, self.deliveredChannelPts)
    }

    func restoreTold(_ told: (reads: [TruthPeer: ReadMarks], drafts: [TruthPeer: Int], channelPts: [Int64: Int32])) {
        self.deliveredReads = told.reads
        self.deliveredDraftVersions = told.drafts
        self.deliveredChannelPts = told.channelPts
    }

    /// The server's unread counts of a chat (every topic's included) or a forum topic: its messages' unseen mentions,
    /// reactions and poll votes; 0 in a world without counters.
    func counterCounts(_ chat: TruthPeer, topic: Int32? = nil) -> (mentions: Int32, reactions: Int32, pollVotes: Int32) {
        guard self.shape.counters else {
            return (0, 0, 0)
        }
        let messages = topic.map { self.topicMessages(chat, $0) } ?? self.existing(chat)
        return (Int32(messages.filter { $0.mentionUnseen }.count), Int32(messages.filter { $0.reactionUnseen }.count), Int32(messages.filter { $0.pollVotesUnseen }.count))
    }
}
