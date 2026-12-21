import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import TelegramApi
@testable import TelegramCore

/// One step of a session. The app runs from the start until `goOffline` (it is killed: no pushes, no requests);
/// `goOnline` relaunches it. A world event while the app runs queues its push for the next `deliverPushes`.
/// Unread counters (`TruthShape.counters`) changed elsewhere: a member mentions the account (in a forum, in one of its
/// topics), reacts to one of its messages, or another device reads some of a chat's unseen contents or all of them (in
/// a forum, of one topic: a read of contents names one).
enum TruthCounterChange: Equatable {
    case mention(TruthPeer)
    case reaction(TruthPeer)
    /// A member's vote on the account's poll (`TruthWorld.voteElsewhere`; the first one sends the poll).
    case pollVote(TruthPeer)
    case readSome(TruthPeer)
    case readAll(TruthPeer)
}

/// Unread counters read here (plan 2b): one stored unseen message of the chat (a mention through
/// `markMentionsSeenInteractively`, a reaction or vote through `_internal_markReactionsOrPollVotesAsSeenInteractively`),
/// or all of a chat's (a forum's: of one listed topic, or of the whole chat) mentions, reactions and votes.
enum TruthCounterLocalRead: Equatable {
    case readOne(TruthPeer)
    case readAll(TruthPeer)
}

enum TruthStep: CustomStringConvertible {
    case receive(TruthPeer)
    case sendFromOtherDevice(TruthPeer)
    case edit(TruthPeer)
    case delete(TruthPeer, count: Int)
    case clearHistory(TruthPeer)
    case goOffline
    case goOnline
    case deliverPushes
    /// A chat's history view at the bottom opens and stays open across steps, or closes (the no-hidden-gap design's R6:
    /// `judgeHiddenGaps` judges what it shows). A kill closes every view, as the UI's go with the app.
    case openView(TruthPeer)
    case closeView(TruthPeer)
    /// A megagroup's comment thread opens as the app opens one (`.external(.thread)` over `ReplyThreadHoleTracker`'s
    /// holes, which it fills) and stays open across steps, or closes; `judgeHiddenGaps` judges what it shows.
    case openThreadView(TruthPeer)
    case closeThreadView(TruthPeer)
    case restartApp
    case openChat(TruthPeer)
    /// The chat opened at a random message the app has not loaded (a reply or a search result): an around-anchor fill.
    case openChatAt(TruthPeer)
    /// The chat scrolled up past what it has loaded: a fill of the hole below its newest loaded message, downward.
    case scrollOlder(TruthPeer)
    /// The next `deliverPushes` leaves out its first push, sends it twice, or sends its first two swapped.
    case dropNextPush
    case duplicateNextPush
    case swapNextTwoPushes
    /// The next request with this name fails so, once; its retry is answered as usual.
    case failNext(String, code: Int32, text: String)
    /// A fill of the chat's newest hole starts and its `getHistory` (or, if it confirms, its `messages.getMessages`)
    /// is held, answered from the world as it was when the request arrived, at `releaseHeld`: the stale answer the
    /// record of recent deletions exists for.
    case holdNextFill(TruthPeer)
    case holdNextConfirmation(TruthPeer)
    case releaseHeld
    /// The notification extension wakes: a manager and a Postbox of its own poll the difference until done
    /// (`standalonePollDifference`), a second writer of the stored state. It runs on the target's path, or, in a session
    /// that flips implementations, on the other one when `otherPath` (`TruthFlipTests`).
    case extensionPoll(otherPath: Bool)
    /// A view of the channel opens or closes (M3): on the core path the channel machine polls a watched channel (after
    /// 1 s, then per answer's timeout); nothing on the old path, whose views poll through `AccountViewTracker`.
    case watchChannel(Int64)
    case unwatchChannel(Int64)
    /// The account leaves the channel (or is removed), or joins it again (`TruthWorld.leftChannels`).
    case leaveChannel(Int64)
    case rejoinChannel(Int64)
    /// The chat list scrolled (M4): up to `count` fills of the root list's or the archive's holes, the highest first;
    /// on the core path through the chat-list machine (`showChatListHoles`), as `ManagedChatListHoles` hands them.
    case scrollChatList(count: Int)
    case openArchive(count: Int)
    /// The preloader fills the chat's newest hole (M5): count 60 through the download session; on the core path
    /// through the history machine's preload source (`showPreloadHoles`), as `ChatHistoryPreloadManager` hands it.
    case preloadChat(TruthPeer)
    /// Threads and tags (M5b): a reply in a megagroup's comment thread, a pinned message, the thread opened (the opener's
    /// fill), the pinned list opened (the shared-media list's fill).
    case receiveInThread(TruthPeer)
    case receivePinned(TruthPeer)
    /// A kill between a commit and its follow-up (M7b): the pushes are delivered while the next reply-target request
    /// (`inputMessageReplyTo`) is held, and the app is killed with it unanswered. On the core path the follow-up is
    /// persisted (A4) and asked again at the next launch; on the old path the batch had not committed.
    case killDuringFollowUp
    /// A kill once the server has applied the root list's `messages.reorderPinnedDialogs` (its answer computed and held,
    /// so the world holds the order) and before the app hears it, so its pinned-chats entry is still queued (core flip seed
    /// 108, M7b). Drawn by no session; a test puts it where it wants it. Nothing happens when no reorder goes out within
    /// 5 s.
    case killAfterPinnedReorder
    case openThread(TruthPeer)
    case openPinned(TruthPeer)
    /// Topic lists (M5c): a forum's topic made, a member's message in one of its topics (or General), a topic deleted
    /// with its messages, a message other than a root deleted; a message saved from a user, a saved message or a whole
    /// saved dialog deleted; a topic list (a forum's, or the saved messages' as `.selfUser`) opened until it is complete
    /// and closed again (`managedForumTopicListHoles` fills it as the app's does).
    case createTopic(TruthPeer)
    case receiveInTopic(TruthPeer)
    case deleteTopic(TruthPeer)
    case deleteInTopic(TruthPeer)
    case saveMessage
    case deleteSaved(wholeDialog: Bool)
    case openTopicList(TruthPeer)
    /// Monoforums (decision 8): a user's message in the monoforum (one of the first three users), the account's answer in
    /// a dialog from another device, a message or a whole dialog deleted. Their lists open with `openTopicList`.
    case receiveInMonoforum(TruthPeer)
    case answerInMonoforum(TruthPeer)
    case deleteInMonoforum(TruthPeer, wholeDialog: Bool)
    /// Read state (M6a): the app reads a chat up to a stored message (its newest, or another), through the app's own
    /// read (`_internal_applyMaxReadIndexInteractively`), so the read-state manager pushes it; another device reads the
    /// chat, or the other side reads the account's messages (outbox), its update pushed unless lost; another device
    /// reads a forum topic.
    case readLocally(TruthPeer)
    case readElsewhere(TruthPeer, outbox: Bool, lost: Bool)
    case readTopicElsewhere(TruthPeer, lost: Bool)
    /// The outbox (M6b): the app's own changes through its engine paths, which queue the operation-log entries the loops
    /// (old path) or the outbox machine (core path) send: a chat pinned or unpinned in the root list, the pinned chats
    /// reordered, a chat archived or unarchived, a draft set or cleared, messages deleted, a chat's history cleared;
    /// and the same made on another device, its update pushed unless lost (an archive move is in the account's pts).
    case pinLocally(TruthPeer)
    case reorderPinnedLocally
    case archiveLocally(TruthPeer)
    case draftLocally(TruthPeer)
    case deleteLocally(TruthPeer, count: Int)
    case clearLocally(TruthPeer)
    case pinElsewhere(TruthPeer, lost: Bool)
    case archiveElsewhere(TruthPeer, lost: Bool)
    case draftElsewhere(TruthPeer, lost: Bool)
    /// Unread counters (`TruthShape.counters`): a change made elsewhere, its push lost when asked (a mention's message is
    /// in the log anyway; a reaction or a channel's read of contents has no pts).
    case counterElsewhere(TruthCounterChange, lost: Bool)
    case counterLocally(TruthCounterLocalRead)
    /// A jump to the chat's next unseen message of a kind (unread counters plan 3, D11), as its button makes it: in a
    /// forum, of one of its listed topics or of the whole chat. It fills the key's lowest hole first with the server's
    /// unread page (through the counters machine on the core path).
    case jumpToUnseen(TruthPeer, MessageCounterKind)
    /// The server tells the running app `updatesTooLong` (M7): a catch-up chain, as after a long sleep of the
    /// connection; the pushes still queued are delivered at the next `deliverPushes`.
    case serverTooLong
    /// Chat folders (decision 4): the app changes its folders as the folder editor does
    /// (`_internal_updateChatListFiltersInteractively`), or another device does, its update pushed unless lost.
    case chatFolderLocally(TruthChatFolderChange)
    case chatFolderElsewhere(TruthChatFolderChange, lost: Bool)
    /// Stickers and custom emoji (decision 6): installed sets changed by the app (installed, uninstalled, archived,
    /// reordered: the last moved first), or elsewhere (installed, uninstalled, reordered; the push lost or not).
    case stickersLocally(TruthStickerChange, TruthStickerKind)
    case stickersElsewhere(TruthStickerChange, TruthStickerKind, lost: Bool)
    /// Stories (decision 5): a story posted, deleted (its push lost or not) or expired (nothing pushed) by its owner.
    case storyElsewhere(TruthStoryChange, lost: Bool)
    /// Pinned saved chats (decision 7): another device pins or unpins a saved chat (first), or reorders them (the last
    /// moved first), its push lost or not; the app does the same (`_internal_setSavedChatsPinnedThreads`, as the saved
    /// chats list's pin action and drag).
    case savedPinElsewhere(Int64, lost: Bool)
    case savedReorderElsewhere(lost: Bool)
    case savedPinLocally(Int64)
    case savedReorderLocally
    /// The refresh machine's entries (launch sync time, Part 4a; `TruthShape.refresh`): an entry changes on the server,
    /// signalled to the running core-path app by its push (`updateAttachMenuBots`, `updateConfig`; the attach-menu bots and
    /// the app configuration only) or not. A dropped push of one is a lost session: the server's session reset follows.
    case refreshChange(TruthRefreshEntry, signalled: Bool)

    var description: String {
        switch self {
        case let .receive(chat):
            return "receive(\(chat))"
        case let .sendFromOtherDevice(chat):
            return "sendFromOtherDevice(\(chat))"
        case let .edit(chat):
            return "edit(\(chat))"
        case let .delete(chat, count):
            return "delete(\(chat), \(count))"
        case let .clearHistory(chat):
            return "clearHistory(\(chat))"
        case .goOffline:
            return "goOffline"
        case .goOnline:
            return "goOnline"
        case .deliverPushes:
            return "deliverPushes"
        case let .openView(chat):
            return "openView(\(chat))"
        case let .closeView(chat):
            return "closeView(\(chat))"
        case let .openThreadView(chat):
            return "openThreadView(\(chat))"
        case let .closeThreadView(chat):
            return "closeThreadView(\(chat))"
        case .restartApp:
            return "restartApp"
        case let .openChat(chat):
            return "openChat(\(chat))"
        case let .openChatAt(chat):
            return "openChatAt(\(chat))"
        case let .scrollOlder(chat):
            return "scrollOlder(\(chat))"
        case .dropNextPush:
            return "dropNextPush"
        case .duplicateNextPush:
            return "duplicateNextPush"
        case .swapNextTwoPushes:
            return "swapNextTwoPushes"
        case let .failNext(name, code, text):
            return "failNext(\(name), \(code) \(text))"
        case let .holdNextFill(chat):
            return "holdNextFill(\(chat))"
        case let .holdNextConfirmation(chat):
            return "holdNextConfirmation(\(chat))"
        case .releaseHeld:
            return "releaseHeld"
        case let .extensionPoll(otherPath):
            return otherPath ? "extensionPoll(other path)" : "extensionPoll"
        case let .watchChannel(id):
            return "watchChannel(\(id))"
        case let .unwatchChannel(id):
            return "unwatchChannel(\(id))"
        case let .leaveChannel(id):
            return "leaveChannel(\(id))"
        case let .rejoinChannel(id):
            return "rejoinChannel(\(id))"
        case let .scrollChatList(count):
            return "scrollChatList(\(count))"
        case let .openArchive(count):
            return "openArchive(\(count))"
        case let .preloadChat(chat):
            return "preloadChat(\(chat))"
        case let .receiveInThread(chat):
            return "receiveInThread(\(chat))"
        case let .receivePinned(chat):
            return "receivePinned(\(chat))"
        case let .openThread(chat):
            return "openThread(\(chat))"
        case let .openPinned(chat):
            return "openPinned(\(chat))"
        case let .createTopic(chat):
            return "createTopic(\(chat))"
        case let .receiveInTopic(chat):
            return "receiveInTopic(\(chat))"
        case let .deleteTopic(chat):
            return "deleteTopic(\(chat))"
        case let .deleteInTopic(chat):
            return "deleteInTopic(\(chat))"
        case .saveMessage:
            return "saveMessage"
        case let .deleteSaved(wholeDialog):
            return wholeDialog ? "deleteSavedDialog" : "deleteSaved"
        case let .openTopicList(chat):
            return "openTopicList(\(chat))"
        case let .receiveInMonoforum(chat):
            return "receiveInMonoforum(\(chat))"
        case let .answerInMonoforum(chat):
            return "answerInMonoforum(\(chat))"
        case let .deleteInMonoforum(chat, wholeDialog):
            return wholeDialog ? "deleteMonoforumDialog(\(chat))" : "deleteInMonoforum(\(chat))"
        case let .readLocally(chat):
            return "readLocally(\(chat))"
        case let .readElsewhere(chat, outbox, lost):
            return "readElsewhere(\(chat)\(outbox ? ", outbox" : "")\(lost ? ", lost" : ""))"
        case let .readTopicElsewhere(chat, lost):
            return "readTopicElsewhere(\(chat)\(lost ? ", lost" : ""))"
        case let .pinLocally(chat):
            return "pinLocally(\(chat))"
        case .reorderPinnedLocally:
            return "reorderPinnedLocally"
        case let .archiveLocally(chat):
            return "archiveLocally(\(chat))"
        case let .draftLocally(chat):
            return "draftLocally(\(chat))"
        case let .deleteLocally(chat, count):
            return "deleteLocally(\(chat), \(count))"
        case let .clearLocally(chat):
            return "clearLocally(\(chat))"
        case let .pinElsewhere(chat, lost):
            return "pinElsewhere(\(chat)\(lost ? ", lost" : ""))"
        case let .archiveElsewhere(chat, lost):
            return "archiveElsewhere(\(chat)\(lost ? ", lost" : ""))"
        case let .draftElsewhere(chat, lost):
            return "draftElsewhere(\(chat)\(lost ? ", lost" : ""))"
        case let .counterElsewhere(change, lost):
            return "counterElsewhere(\(change)\(lost ? ", lost" : ""))"
        case let .counterLocally(read):
            return "counterLocally(\(read))"
        case let .jumpToUnseen(chat, kind):
            return "jumpToUnseen(\(chat), \(truthCounterKindName(kind)))"
        case .serverTooLong:
            return "serverTooLong"
        case let .chatFolderLocally(change):
            return "chatFolderLocally(\(change.rawValue))"
        case let .chatFolderElsewhere(change, lost):
            return "chatFolderElsewhere(\(change.rawValue)\(lost ? ", lost" : ""))"
        case let .stickersLocally(change, kind):
            return "stickersLocally(\(change.rawValue), \(kind.rawValue))"
        case let .stickersElsewhere(change, kind, lost):
            return "stickersElsewhere(\(change.rawValue), \(kind.rawValue)\(lost ? ", lost" : ""))"
        case let .storyElsewhere(change, lost):
            return "storyElsewhere(\(change.rawValue)\(lost ? ", lost" : ""))"
        case let .savedPinElsewhere(peer, lost):
            return "savedPinElsewhere(\(peer)\(lost ? ", lost" : ""))"
        case let .savedReorderElsewhere(lost):
            return "savedReorderElsewhere\(lost ? "(lost)" : "")"
        case let .savedPinLocally(peer):
            return "savedPinLocally(\(peer))"
        case .savedReorderLocally:
            return "savedReorderLocally"
        case .killDuringFollowUp:
            return "killDuringFollowUp"
        case .killAfterPinnedReorder:
            return "killAfterPinnedReorder"
        case let .refreshChange(entry, signalled):
            return "refreshChange(\(entry.rawValue)\(signalled ? ", signalled" : ""))"
        }
    }
}

/// A random session for `seed`, and the `pts_total_limit` the server sends with it (10…40). 20-60 steps, events
/// weighted towards new messages; in one session of three, an offline stretch long enough for a reset; a fault in
/// at most one step of five; a held request released within 6 steps; no chat opened while one is held. For `.small`
/// the draws are the ones every seed has made since the first run. For a shape with quiet chats, three steps of ten
/// act in a quiet chat, and a few of the new messages open or scroll one of its long chats instead. With
/// `extensionPolls` (`TRUTH_EXTENSION=1` in the test environment) the notification extension polls before one step in
/// five, drawn from a stream of its own, so the session's other steps are the ones the seed always made.
///
/// With `channelSteps` (on unless `TRUTH_CHANNEL_STEPS=0`; M3) the channels' own steps join before one step in six,
/// from another stream of their own: a view watching or leaving a channel, the account leaving and rejoining one, a
/// getPeerDialogs or getChannelDifference failure.
///
/// With `chatListSteps` (on unless `TRUTH_CHAT_LIST=0`; M4) the chat list's steps join before one step in eight, from a
/// stream of their own: the root list scrolled, the archive opened, a getPinnedDialogs failure.
///
/// With `topicListSteps` (on unless `TRUTH_TOPIC_LIST=0`; M5c) and a shape with topic lists (`TruthShape.withTopicLists`)
/// the topic lists' steps join before one step in five, from a stream of their own (`withTruthTopicListSteps`). A shape
/// without forums or saved messages draws none, so its sessions are the ones they always were.
func makeTruthSession(seed: UInt64, shape: TruthShape = .small, extensionPolls: Bool = ProcessInfo.processInfo.environment["TRUTH_EXTENSION"] == "1", channelSteps: Bool = ProcessInfo.processInfo.environment["TRUTH_CHANNEL_STEPS"] != "0", chatListSteps: Bool = truthChatListOn, historySteps: Bool = ProcessInfo.processInfo.environment["TRUTH_HISTORY_STEPS"] != "0", threadSteps: Bool = truthThreadStepsOn, topicListSteps: Bool = truthTopicListOn, readStateSteps: Bool = truthReadStateOn, outboxSteps: Bool = truthOutboxOn, monoforumSteps: Bool = truthMonoforumsOn, folderSteps: Bool = truthFoldersOn, stickerSteps: Bool = truthStickersOn, storySteps: Bool = truthStoriesOn, draftSteps: Bool = truthDraftsOn, pinnedSavedSteps: Bool = truthPinnedSavedOn, counterSteps: Bool = truthCountersOn, viewSteps: Bool = truthHiddenGapOn, refreshSteps: Bool = truthRefreshOn) -> (steps: [TruthStep], ptsTotalLimit: Int32) {
    var session = makeTruthSessionSteps(seed: seed, shape: shape)
    if historySteps {
        session.steps = withTruthHistorySteps(session.steps, seed: seed, shape: shape)
    }
    if threadSteps {
        session.steps = withTruthThreadSteps(session.steps, seed: seed, shape: shape)
    }
    if channelSteps {
        session.steps = withTruthChannelSteps(session.steps, seed: seed, shape: shape)
    }
    if chatListSteps {
        session.steps = withTruthChatListSteps(session.steps, seed: seed)
    }
    if topicListSteps {
        session.steps = withTruthTopicListSteps(session.steps, seed: seed, shape: shape)
    }
    if readStateSteps {
        session.steps = withTruthReadStateSteps(session.steps, seed: seed, shape: shape)
    }
    if outboxSteps {
        session.steps = withTruthOutboxSteps(session.steps, seed: seed, shape: shape)
    }
    if truthCatchUpOn {
        session.steps = withTruthCatchUpSteps(session.steps, seed: seed)
    }
    if truthFollowUpKillsOn {
        session.steps = withTruthFollowUpKillSteps(session.steps, seed: seed)
    }
    if extensionPolls {
        var random = TruthRandom(seed: seed ^ 0xe87e)
        var steps: [TruthStep] = []
        for step in session.steps {
            if random.next() % 5 == 0 {
                steps.append(.extensionPoll(otherPath: random.next() % 2 == 1))
            }
            steps.append(step)
        }
        session.steps = steps
    }
    // Monoforums (decision 8) last, so every other stream draws over the steps it always did.
    if monoforumSteps {
        session.steps = withTruthMonoforumSteps(session.steps, seed: seed, shape: shape)
    }
    // Chat folders (decision 4) after them, so every other stream, the monoforums' included, draws over the steps it
    // always did.
    if folderSteps {
        session.steps = withTruthChatFolderSteps(session.steps, seed: seed, shape: shape)
    }
    // Stickers (decision 6) after them, so every other stream, the folders' included, draws over the steps it always did.
    if stickerSteps {
        session.steps = withTruthStickerSteps(session.steps, seed: seed, shape: shape)
    }
    // Stories (decision 5) after them, so every other stream, the stickers' included, draws over the steps it always did.
    if storySteps {
        session.steps = withTruthStorySteps(session.steps, seed: seed, shape: shape)
    }
    // Drafts made elsewhere (decision 9) after them, so every other stream, the stories' included, draws over the steps
    // it always did.
    if draftSteps {
        session.steps = withTruthDraftSteps(session.steps, seed: seed, shape: shape)
    }
    // Pinned saved chats (decision 7) after them, so every other stream, the drafts' included, draws over the steps it
    // always did.
    if pinnedSavedSteps {
        session.steps = withTruthPinnedSavedSteps(session.steps, seed: seed, shape: shape)
    }
    // Unread counters (plan 2a) last, so every other stream, the pinned saved chats' included, draws over the steps it
    // always did.
    if counterSteps {
        session.steps = withTruthCounterSteps(session.steps, seed: seed, shape: shape)
    }
    // Open views (the no-hidden-gap design) after them, only while hidden gaps are judged, and the comment threads' views
    // after those.
    if viewSteps {
        session.steps = withTruthViewSteps(session.steps, seed: seed, shape: shape)
        session.steps = withTruthThreadViewSteps(session.steps, seed: seed, shape: shape)
    }
    // The refresh machine's entries (launch sync time, Part 4a) last of all, so every other stream draws over the steps it
    // always did.
    if refreshSteps {
        session.steps = withTruthRefreshSteps(session.steps, seed: seed, shape: shape)
    }
    return session
}

/// Whether sessions get the refresh machine's entries (launch sync time, Part 4a): the long runs' worlds take
/// `TruthShape.withRefresh` and their sessions draw its steps only with `TRUTH_REFRESH=1` (off by default, so every seed
/// keeps the session it had). The core-path app then runs its refresh machine; the old path's sessions run none of the
/// loops, so there a change only moves the server's version.
let truthRefreshOn: Bool = ProcessInfo.processInfo.environment["TRUTH_REFRESH"] == "1"

/// `steps` with the refresh machine's entries' changes drawn from a stream of their own, in a shape with them: before one
/// step in six, an entry's change on the server, signalled three times in four when the entry has a push. A shape
/// without them draws none.
private func withTruthRefreshSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.refresh else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x2ef2e5)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let entries = TruthRefreshEntry.allCases
    var result: [TruthStep] = []
    for step in steps {
        if draw(6) == 0 {
            let entry = entries[draw(entries.count)]
            let signalled = entry.pushes && draw(4) != 0
            result.append(.refreshChange(entry, signalled: signalled))
        }
        result.append(step)
    }
    return result
}

/// Comment threads' views (rule 31 for `.external(.thread)` views), before one step in ten, from a stream of their own: a
/// megagroup's thread view opens, or one open closes.
private func withTruthThreadViewSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    let megagroups = shape.megagroups.map { TruthPeer.channel($0) }
    guard !megagroups.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x7e3d1)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var result: [TruthStep] = []
    for step in steps {
        if draw(10) == 0 {
            let chat = megagroups[draw(megagroups.count)]
            result.append(draw(3) == 0 ? .closeThreadView(chat) : .openThreadView(chat))
        }
        result.append(step)
    }
    return result
}

/// Open views' steps (the no-hidden-gap design's R6), before one step in eight, from a stream of their own: a chat's
/// view at the bottom opens, or one open closes.
private func withTruthViewSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    let chats: [TruthPeer] = shape.users.prefix(2).map { TruthPeer.user($0) } + shape.basicGroups.prefix(1).map { TruthPeer.chat($0) } + (shape.broadcastChannels.prefix(1) + shape.megagroups.prefix(1)).map { TruthPeer.channel($0) }
    guard !chats.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x51e3a)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var result: [TruthStep] = []
    for step in steps {
        if draw(8) == 0 {
            let chat = chats[draw(chats.count)]
            result.append(draw(3) == 0 ? .closeView(chat) : .openView(chat))
        }
        result.append(step)
    }
    return result
}

/// A chat's history view at the bottom kept open across steps (`TruthStep.openView`), made again on `.FillHole` keeping
/// what it showed, as `ChatHistoryListNode`'s `applyHole` does (`keptMessageIds`).
final class TruthOpenView {
    private let postbox: Postbox
    private let peerId: PeerId
    private let lock = NSLock()
    private var disposable: Disposable?
    private var shown: [Int32] = []
    private var emitted = false
    private var remakes = false

    init(postbox: Postbox, peerId: PeerId) {
        self.postbox = postbox
        self.peerId = peerId
        self.start(kept: Set())
    }

    private func start(kept: Set<MessageId>) {
        let previous = self.disposable
        self.disposable = self.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: self.peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [], keepingMessageIdsUnderHoles: kept).start(next: { [weak self] value in
            self?.update(value.0, value.1)
        })
        previous?.dispose()
    }

    private func update(_ view: MessageHistoryView, _ type: ViewUpdateType) {
        let shown = view.entries.filter { $0.message.id.namespace == Namespaces.Message.Cloud }.map { $0.message.id.id }
        self.lock.lock()
        self.shown = shown
        self.emitted = true
        if case .FillHole = type {
            self.remakes = true
        }
        if ProcessInfo.processInfo.environment["TRUTH_VIEW_TRACE"] == "1" {
            let others = view.entries.filter { $0.message.id.namespace != Namespaces.Message.Cloud }.map { "\($0.message.id.namespace):\($0.message.id.id)" }
            self.trace.append("\(type) \(shown.sorted())\(others.isEmpty ? "" : " +\(others)")\(view.isLoading ? " loading" : "")")
        }
        self.lock.unlock()
    }

    private var trace: [String] = []

    /// `TRUTH_VIEW_TRACE=1`: the view's emissions since the last call.
    func takeTrace() -> [String] {
        self.lock.lock()
        defer {
            self.trace = []
            self.lock.unlock()
        }
        return self.trace
    }

    /// What the view shows, ascending (nil before its first emission); after a hole's update the view is made again,
    /// keeping it, as the chat does.
    func shownIds() -> [Int32]? {
        self.lock.lock()
        let (shown, emitted, remakes) = (self.shown, self.emitted, self.remakes)
        self.remakes = false
        self.lock.unlock()
        if remakes {
            if ProcessInfo.processInfo.environment["TRUTH_VIEW_TRACE"] == "1" {
                self.lock.lock()
                self.trace.append("remake kept \(shown.sorted())")
                self.lock.unlock()
            }
            self.start(kept: Set(shown.map { MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: $0) }))
        }
        return emitted ? shown.sorted() : nil
    }

    func close() {
        self.disposable?.dispose()
        self.disposable = nil
    }
}

/// A megagroup's comment thread open as the app opens one (`.external(.thread)`: its holes and their fills are
/// `ReplyThreadHoleTracker`'s, the code `ReplyThreadHistoryContext` runs), at its bottom and kept open across steps
/// (`TruthStep.openThreadView`); made again on `.FillHole` keeping what it showed, as the chat does.
final class TruthThreadView {
    private let postbox: Postbox
    private let peerId: PeerId
    private let threadId: Int64
    private let queue = Queue()
    private var tracker: ReplyThreadHoleTracker?
    private let holes = Promise<IndexSet>()
    private let lock = NSLock()
    private var disposable: Disposable?
    private var shown: [Int32] = []
    private var emitted = false
    private var remakes = false

    /// `maxMessageId`: the thread's newest comment when it opens, as `getDiscussionMessage` names it.
    init(postbox: Postbox, network: Network, stateManager: AccountStateManager, peerId: PeerId, threadId: Int64, maxMessageId: MessageId?) {
        self.postbox = postbox
        self.peerId = peerId
        self.threadId = threadId
        let holes = self.holes
        self.queue.sync {
            self.tracker = ReplyThreadHoleTracker(queue: self.queue, postbox: postbox, network: network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: stateManager, pendingReferences: nil, peerId: peerId, threadId: threadId, maxMessage: maxMessageId, initialFilledHoles: IndexSet(), updated: { value in
                holes.set(.single(value))
            })
        }
        self.start(kept: Set())
    }

    private func start(kept: Set<MessageId>) {
        let previous = self.disposable
        let (peerId, threadId) = (self.peerId, self.threadId)
        let input = self.holes.get() |> map { indices in
            return MessageHistoryViewExternalInput(content: .thread(peerId: peerId, id: threadId, holes: [Namespaces.Message.Cloud: indices]), maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil)
        }
        self.disposable = self.postbox.aroundMessageHistoryViewForLocation(.thread(peerId: peerId, threadId: threadId, data: input), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 50, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [], keepingMessageIdsUnderHoles: kept).start(next: { [weak self] value in
            self?.update(value.0, value.1)
        })
        previous?.dispose()
    }

    private func update(_ view: MessageHistoryView, _ type: ViewUpdateType) {
        let shown = view.entries.filter { $0.message.id.namespace == Namespaces.Message.Cloud }.map { $0.message.id.id }
        self.lock.lock()
        self.shown = shown
        self.emitted = true
        if case .FillHole = type {
            self.remakes = true
        }
        self.lock.unlock()
    }

    /// The comments the view shows, ascending, the thread's root left out (nil before its first emission); after a hole's
    /// update the view is made again, keeping them, as the chat does.
    func shownIds() -> [Int32]? {
        self.lock.lock()
        let (shown, emitted, remakes) = (self.shown, self.emitted, self.remakes)
        self.remakes = false
        self.lock.unlock()
        if remakes {
            self.start(kept: Set(shown.map { MessageId(peerId: self.peerId, namespace: Namespaces.Message.Cloud, id: $0) }))
        }
        return emitted ? shown.filter { Int64($0) != self.threadId }.sorted() : nil
    }

    func close() {
        self.disposable?.dispose()
        self.disposable = nil
        self.queue.sync {
            self.tracker?.dispose()
            self.tracker = nil
        }
    }
}

/// Whether sessions get unread counters (the unread counters' plan 2a): the long runs' worlds take
/// `TruthShape.withCounters` and their sessions draw its steps, on both paths' targets, unless `TRUTH_COUNTERS=0`.
let truthCountersOn: Bool = ProcessInfo.processInfo.environment["TRUTH_COUNTERS"] != "0"

/// The unread counters' steps, before one step in five, from a stream of their own: mentions in the basic group, the
/// megagroup and the forums; reactions to the account's messages and reads of contents in two private chats and those;
/// each push lost one time in four; reads here and jumps to the next unseen message (plan 3).

/// A counter kind's name in a step's description.
func truthCounterKindName(_ kind: MessageCounterKind) -> String {
    if kind == .mention {
        return "mention"
    } else if kind == .reaction {
        return "reaction"
    } else {
        return "pollVote"
    }
}

private func withTruthCounterSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.counters else {
        return steps
    }
    let groups: [TruthPeer] = shape.basicGroups.prefix(1).map { TruthPeer.chat($0) } + (shape.megagroups.prefix(1) + shape.forums).map { TruthPeer.channel($0) }
    let chats: [TruthPeer] = shape.users.prefix(2).map { TruthPeer.user($0) } + groups
    guard !groups.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0xc0c4e)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var result: [TruthStep] = []
    for step in steps {
        if draw(5) == 0 {
            let lost = draw(4) == 0
            switch draw(16) {
            case 0 ..< 4:
                result.append(.counterElsewhere(.mention(groups[draw(groups.count)]), lost: lost))
            case 4 ..< 6:
                result.append(.counterElsewhere(.reaction(chats[draw(chats.count)]), lost: lost))
            case 6 ..< 8:
                result.append(.counterElsewhere(.pollVote(chats[draw(chats.count)]), lost: lost))
            case 8 ..< 10:
                result.append(.counterElsewhere(.readSome(chats[draw(chats.count)]), lost: lost))
            case 10 ..< 12:
                result.append(.counterElsewhere(.readAll(chats[draw(chats.count)]), lost: lost))
            case 12:
                result.append(.counterLocally(.readOne(chats[draw(chats.count)])))
            case 13:
                result.append(.counterLocally(.readAll(chats[draw(chats.count)])))
            default:
                let kinds: [MessageCounterKind] = [.mention, .reaction, .pollVote]
                let chat = chats[draw(chats.count)]
                result.append(.jumpToUnseen(chat, kinds[draw(kinds.count)]))
            }
        }
        result.append(step)
    }
    return result
}

/// Whether sessions draw the server's `updatesTooLong` (M7's catch-ups), on both paths' targets, unless
/// `TRUTH_CATCH_UP=0`.
let truthCatchUpOn: Bool = ProcessInfo.processInfo.environment["TRUTH_CATCH_UP"] != "0"

/// `steps` with the server's `updatesTooLong` drawn from a stream of their own: before one step in twenty.
private func withTruthCatchUpSteps(_ steps: [TruthStep], seed: UInt64) -> [TruthStep] {
    var random = TruthRandom(seed: seed ^ 0x7001)
    var result: [TruthStep] = []
    for step in steps {
        if random.next() % 20 == 0 {
            result.append(.serverTooLong)
        }
        result.append(step)
    }
    return result
}

/// Whether sessions draw kills between a commit and its follow-up (M7b), on both paths' targets, unless
/// `TRUTH_FOLLOW_UP_KILLS=0`.
let truthFollowUpKillsOn: Bool = ProcessInfo.processInfo.environment["TRUTH_FOLLOW_UP_KILLS"] != "0"

/// `steps` with `killDuringFollowUp` drawn from a stream of their own: before one step in twenty-five, never while a
/// fill's request is held.
private func withTruthFollowUpKillSteps(_ steps: [TruthStep], seed: UInt64) -> [TruthStep] {
    var random = TruthRandom(seed: seed ^ 0xf011)
    var held = false
    var result: [TruthStep] = []
    for step in steps {
        if !held && random.next() % 25 == 0 {
            result.append(.killDuringFollowUp)
        }
        switch step {
        case .holdNextFill, .holdNextConfirmation:
            held = true
        case .releaseHeld:
            held = false
        default:
            break
        }
        result.append(step)
    }
    return result
}

/// Whether sessions arrange the chat list (an archive, pinned chats: `TruthWorld.arrangeChatList`) and draw its steps
/// (M4): on both paths' targets, unless `TRUTH_CHAT_LIST=0`. On the old path a page writes its channels' pts (C7, which
/// the core path's chat list removes); its store holes the history below each top it writes (R2), so a post the page
/// raised the pts past is a hole to fill, not a missing message.
let truthChatListOn: Bool = ProcessInfo.processInfo.environment["TRUTH_CHAT_LIST"] != "0"

/// Whether the driver judges G after every step (`judgeHiddenGaps`, the no-hidden-gap design): on unless
/// `TRUTH_HIDDEN_GAP=0`.
let truthHiddenGapOn: Bool = ProcessInfo.processInfo.environment["TRUTH_HIDDEN_GAP"] != "0"

/// `steps` with the history's own steps (M5) drawn from a stream of their own: before one step in eight, the preloader
/// fills a chat's newest hole, never while a fill's request is held.
private func withTruthHistorySteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    let chats: [TruthPeer] = shape.users.map { TruthPeer.user($0) } + shape.basicGroups.map { TruthPeer.chat($0) } + (shape.broadcastChannels + shape.megagroups).map { TruthPeer.channel($0) }
    guard !chats.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x415e)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var held = false
    var result: [TruthStep] = []
    for step in steps {
        if !held && draw(8) == 0 {
            result.append(.preloadChat(chats[draw(chats.count)]))
        }
        switch step {
        case .holdNextFill, .holdNextConfirmation:
            held = true
        case .releaseHeld:
            held = false
        default:
            break
        }
        result.append(step)
    }
    return result
}

/// Whether sessions draw the threads' and tags' steps (M5b), on both paths' targets, unless `TRUTH_THREAD_STEPS=0`.
let truthThreadStepsOn: Bool = ProcessInfo.processInfo.environment["TRUTH_THREAD_STEPS"] != "0"

/// `steps` with the threads' and tags' own steps (M5b) drawn from a stream of their own: before one step in seven, a
/// reply in a megagroup's thread, a pinned message in a channel, the thread opened or the pinned list opened; never while
/// a fill's request is held.
private func withTruthThreadSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    let megagroups = shape.megagroups.map { TruthPeer.channel($0) }
    let channels = (shape.broadcastChannels + shape.megagroups).map { TruthPeer.channel($0) }
    guard !megagroups.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x7e4d)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var held = false
    var result: [TruthStep] = []
    for step in steps {
        if draw(7) == 0 {
            switch draw(4) {
            case 0:
                result.append(.receiveInThread(megagroups[draw(megagroups.count)]))
            case 1:
                result.append(.receivePinned(channels[draw(channels.count)]))
            case 2:
                if !held {
                    result.append(.openThread(megagroups[draw(megagroups.count)]))
                }
            default:
                if !held {
                    result.append(.openPinned(channels[draw(channels.count)]))
                }
            }
        }
        switch step {
        case .holdNextFill, .holdNextConfirmation:
            held = true
        case .releaseHeld:
            held = false
        default:
            break
        }
        result.append(step)
    }
    return result
}

/// Whether sessions get topic lists (M5c): the long runs' and the flips' worlds take `TruthShape.withTopicLists` and their
/// sessions draw its steps, on both paths' targets, unless `TRUTH_TOPIC_LIST=0`.
let truthTopicListOn: Bool = ProcessInfo.processInfo.environment["TRUTH_TOPIC_LIST"] != "0"

/// Whether sessions get monoforums (decision 8 of the truth-server plan): the long runs' and the flips' worlds take
/// `TruthShape.withMonoforums` and their sessions draw its steps, on both paths' targets, only with `TRUTH_MONOFORUMS=1`
/// (off by default, decision 1, so today's runs stay as they are).
let truthMonoforumsOn: Bool = ProcessInfo.processInfo.environment["TRUTH_MONOFORUMS"] == "1"

/// Whether sessions get chat folders (decision 4 of the truth-server plan): the long runs' and the flips' worlds take
/// `TruthShape.withFolders` and their sessions draw its steps, on both paths' targets, only with `TRUTH_FOLDERS=1` (off
/// by default, decision 1).
let truthFoldersOn: Bool = ProcessInfo.processInfo.environment["TRUTH_FOLDERS"] == "1"

/// Whether sessions get stickers and custom emoji (decision 6 of the truth-server plan): the long runs' and the flips'
/// worlds take `TruthShape.withStickers` and their sessions draw its steps, on both paths' targets, only with
/// `TRUTH_STICKERS=1` (off by default, decision 1).
let truthStickersOn: Bool = ProcessInfo.processInfo.environment["TRUTH_STICKERS"] == "1"

/// Whether sessions get stories (decision 5 of the truth-server plan): the long runs' and the flips' worlds take
/// `TruthShape.withStories` and their sessions draw its steps, on both paths' targets, only with `TRUTH_STORIES=1` (off
/// by default, decision 1).
let truthStoriesOn: Bool = ProcessInfo.processInfo.environment["TRUTH_STORIES"] == "1"
/// With stories on, whether messages reply to stories too (`TruthShape.withStoryReplies`), unless `TRUTH_STORY_REPLIES=0`.
let truthStoryRepliesOn: Bool = ProcessInfo.processInfo.environment["TRUTH_STORY_REPLIES"] != "0"

/// Whether sessions get drafts made elsewhere judged (decision 9 of the truth-server plan): the long runs' and the flips'
/// worlds take `TruthShape.withDrafts` and their sessions draw its steps, on both paths' targets, only with
/// `TRUTH_DRAFTS=1` (off by default, decision 1).
let truthDraftsOn: Bool = ProcessInfo.processInfo.environment["TRUTH_DRAFTS"] == "1"
/// Whether the account's differences carry what was made elsewhere with no pts (`TruthShape.withDifferenceCarries`, the
/// owner's Q5 answer: "Yes, difference carries them"), in the long runs and the flips unless
/// `TRUTH_DIFFERENCE_CARRIES=0` (owner, 2026-11-05: "Default on, after fixes (Recommended)").
let truthDifferenceCarriesOn: Bool = ProcessInfo.processInfo.environment["TRUTH_DIFFERENCE_CARRIES"] != "0"

/// Whether sessions get pinned saved chats (decision 7): the long runs' and the flips' worlds take
/// `TruthShape.withPinnedSaved` and their sessions draw its steps, on both paths' targets, only with
/// `TRUTH_PINNED_SAVED=1` (off by default, decision 1).
let truthPinnedSavedOn: Bool = ProcessInfo.processInfo.environment["TRUTH_PINNED_SAVED"] == "1"

/// `steps` with the pinned saved chats' own steps (decision 7) drawn from a stream of their own (`seed ^ 0x5a7ed`), in a
/// shape with them: before one step in six, a saved chat pinned or unpinned elsewhere (its push lost one time in four),
/// the saved chats reordered elsewhere, the same done here, or a pinned saved request failing once, transiently three
/// times in four, definitely otherwise. A shape without them draws none.
private func withTruthPinnedSavedSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.pinnedSaved, !shape.savedPeers.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x5a7ed)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let peers = shape.savedPeers
    let requests: [(name: String, definite: String)] = [("messages.getPinnedSavedDialogs", "PEER_ID_INVALID"), ("messages.reorderPinnedSavedDialogs", "PINNED_DIALOGS_TOO_MUCH")]
    var result: [TruthStep] = []
    for step in steps {
        if draw(6) == 0 {
            switch draw(10) {
            case 0 ..< 3:
                result.append(.savedPinElsewhere(peers[draw(peers.count)], lost: draw(4) == 0))
            case 3:
                result.append(.savedReorderElsewhere(lost: draw(4) == 0))
            case 4 ..< 7:
                result.append(.savedPinLocally(peers[draw(peers.count)]))
            case 7:
                result.append(.savedReorderLocally)
            default:
                let request = requests[draw(requests.count)]
                if draw(4) == 0 {
                    result.append(.failNext(request.name, code: 400, text: request.definite))
                } else {
                    result.append(.failNext(request.name, code: 500, text: "INTERNAL_SERVER_ERROR"))
                }
            }
        }
        result.append(step)
    }
    return result
}

/// `steps` with the drafts' own steps (decision 9) drawn from a stream of their own, in a shape with drafts: before one
/// step in six, a draft set or cleared elsewhere (its push lost one time in four), a draft set locally, or a
/// `messages.saveDraft` failing once, transiently three times in four, definitely otherwise. A shape without drafts draws
/// none.
private func withTruthDraftSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.drafts else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0xd4af7)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    // The outbox's chats (`withTruthOutboxSteps`).
    let chats: [TruthPeer] = shape.users.prefix(3).map { TruthPeer.user($0) } + shape.basicGroups.prefix(1).map { TruthPeer.chat($0) } + (shape.broadcastChannels.prefix(1) + shape.megagroups.prefix(1)).map { TruthPeer.channel($0) }
    var result: [TruthStep] = []
    for step in steps {
        if draw(6) == 0 {
            let chat = chats[draw(chats.count)]
            switch draw(10) {
            case 0 ..< 5:
                result.append(.draftElsewhere(chat, lost: draw(4) == 0))
            case 5 ..< 8:
                result.append(.draftLocally(chat))
            default:
                if draw(4) == 0 {
                    result.append(.failNext("messages.saveDraft", code: 400, text: "PEER_ID_INVALID"))
                } else {
                    result.append(.failNext("messages.saveDraft", code: 500, text: "INTERNAL_SERVER_ERROR"))
                }
            }
        }
        result.append(step)
    }
    return result
}

/// What a story step does (decision 5): a story posted, deleted, or expired by its owner.
enum TruthStoryChange: String {
    case post
    case delete
    case expire
}

/// The stories' requests (decision 5), each failed transiently (500) or definitely (400) by its steps.
let truthStoryRequests: [(name: String, definite: String)] = [
    ("stories.getStoriesByID", "PEER_ID_INVALID"), ("stories.getPeerStories", "PEER_ID_INVALID"),
    ("stories.getPeerMaxIDs", "PEER_ID_INVALID")
]

/// `steps` with the stories' own steps (decision 5) drawn from a stream of their own, in a shape with stories: before one
/// step in six, a story posted, deleted (its push lost one time in four) or expired elsewhere, or a story request failing
/// once, transiently three times in four, definitely otherwise. A shape without stories draws none.
private func withTruthStorySteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.stories else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x5701e)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var result: [TruthStep] = []
    for step in steps {
        if draw(6) == 0 {
            switch draw(10) {
            case 0 ..< 3:
                result.append(.storyElsewhere(.post, lost: draw(4) == 0))
            case 3 ..< 6:
                result.append(.storyElsewhere(.delete, lost: draw(4) == 0))
            case 6 ..< 8:
                result.append(.storyElsewhere(.expire, lost: false))
            default:
                let request = truthStoryRequests[draw(truthStoryRequests.count)]
                if draw(4) == 0 {
                    result.append(.failNext(request.name, code: 400, text: request.definite))
                } else {
                    result.append(.failNext(request.name, code: 500, text: "INTERNAL_SERVER_ERROR"))
                }
            }
        }
        result.append(step)
    }
    return result
}

/// What a sticker step changes (decision 6): a set installed, uninstalled, archived (the app's only), the installed sets
/// reordered (the last moved first).
enum TruthStickerChange: String {
    case install
    case remove
    case archive
    case reorder
}

/// The installed sets' requests (decision 6), each failed transiently (500) or definitely (400) by its steps.
let truthStickerRequests: [(name: String, definite: String)] = [
    ("messages.getAllStickers", "STICKERS_INVALID"), ("messages.getEmojiStickers", "STICKERS_INVALID"),
    ("messages.getStickerSet", "STICKERSET_INVALID"), ("messages.installStickerSet", "STICKERSET_INVALID"),
    ("messages.uninstallStickerSet", "STICKERSET_INVALID"), ("messages.toggleStickerSets", "STICKERSET_INVALID"),
    ("messages.reorderStickerSets", "STICKERSET_INVALID"), ("messages.getCustomEmojiDocuments", "DOCUMENT_INVALID")
]

/// `steps` with the stickers' own steps (decision 6) drawn from a stream of their own, in a shape with stickers: before
/// one step in five, a change made locally, one made elsewhere (its push lost one time in four), or a sticker request
/// failing once, transiently three times in four, definitely otherwise. A shape without stickers draws none.
private func withTruthStickerSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.stickers else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x571c4)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let local: [TruthStickerChange] = [.install, .install, .remove, .archive, .reorder]
    let elsewhere: [TruthStickerChange] = [.install, .install, .remove, .reorder]
    var result: [TruthStep] = []
    for step in steps {
        if draw(5) == 0 {
            let kind: TruthStickerKind = draw(2) == 0 ? .stickers : .emoji
            switch draw(14) {
            case 0 ..< 6:
                result.append(.stickersLocally(local[draw(local.count)], kind))
            case 6 ..< 12:
                result.append(.stickersElsewhere(elsewhere[draw(elsewhere.count)], kind, lost: draw(4) == 0))
            default:
                let request = truthStickerRequests[draw(truthStickerRequests.count)]
                if draw(4) == 0 {
                    result.append(.failNext(request.name, code: 400, text: request.definite))
                } else {
                    result.append(.failNext(request.name, code: 500, text: "INTERNAL_SERVER_ERROR"))
                }
            }
        }
        result.append(step)
    }
    return result
}

/// What a chat folder step changes (decision 4): a folder made, a chat added to or taken out of one (or, elsewhere, it
/// renamed), a chat pinned in one, one deleted, the folders reordered (the last first); `changed` is an edit elsewhere
/// pushed as `updateDialogFilters`, which tells the app to ask for them all.
enum TruthChatFolderChange: String {
    case create
    case edit
    case pin
    case delete
    case reorder
    case changed
}

/// The chat folders' requests (decision 4), each failed transiently (500) or definitely (400) by its steps.
let truthChatFolderRequests: [(name: String, definite: String)] = [
    ("messages.getDialogFilters", "FILTER_ID_INVALID"), ("messages.updateDialogFilter", "FILTER_INCLUDE_EMPTY"),
    ("messages.updateDialogFiltersOrder", "FILTER_ID_INVALID")
]

/// `steps` with the chat folders' own steps (decision 4) drawn from a stream of their own, in a shape with folders:
/// before one step in five, a change made locally, the same made elsewhere (its push lost one time in four), or a folder
/// request failing once, transiently three times in four, definitely otherwise. A shape without folders draws none.
private func withTruthChatFolderSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.folders else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0xf01de)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let local: [TruthChatFolderChange] = [.create, .edit, .edit, .pin, .delete, .reorder]
    let elsewhere: [TruthChatFolderChange] = [.create, .edit, .edit, .pin, .delete, .reorder, .changed]
    var result: [TruthStep] = []
    for step in steps {
        if draw(5) == 0 {
            switch draw(14) {
            case 0 ..< 6:
                result.append(.chatFolderLocally(local[draw(local.count)]))
            case 6 ..< 12:
                result.append(.chatFolderElsewhere(elsewhere[draw(elsewhere.count)], lost: draw(4) == 0))
            default:
                let request = truthChatFolderRequests[draw(truthChatFolderRequests.count)]
                if draw(4) == 0 {
                    result.append(.failNext(request.name, code: 400, text: request.definite))
                } else {
                    result.append(.failNext(request.name, code: 500, text: "INTERNAL_SERVER_ERROR"))
                }
            }
        }
        result.append(step)
    }
    return result
}

/// `steps` with the monoforums' own steps (decision 8) drawn from a stream of their own, in a shape with monoforums:
/// before one step in five, a user's message, the account's answer, a message or a whole dialog deleted, the
/// monoforum's list opened (never while a fill's request is held), or a saved-dialogs request's failure. A shape
/// without monoforums draws none.
private func withTruthMonoforumSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    let monoforums = shape.monoforums.map { TruthPeer.channel($0) }
    guard !monoforums.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x3070f)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let failing = ["messages.getSavedDialogs", "messages.getSavedDialogsByID"]
    var held = false
    var result: [TruthStep] = []
    for step in steps {
        if draw(5) == 0 {
            let monoforum = monoforums[draw(monoforums.count)]
            switch draw(10) {
            case 0 ..< 4:
                result.append(.receiveInMonoforum(monoforum))
            case 4, 5:
                result.append(.answerInMonoforum(monoforum))
            case 6:
                result.append(.deleteInMonoforum(monoforum, wholeDialog: false))
            case 7:
                result.append(.deleteInMonoforum(monoforum, wholeDialog: true))
            case 8:
                if !held {
                    result.append(.openTopicList(monoforum))
                }
            default:
                result.append(.failNext(failing[draw(failing.count)], code: 500, text: "INTERNAL_SERVER_ERROR"))
            }
        }
        switch step {
        case .holdNextFill, .holdNextConfirmation:
            held = true
        case .releaseHeld:
            held = false
        default:
            break
        }
        result.append(step)
    }
    return result
}

/// Whether sessions get read state (M6a): the long runs' and the flips' worlds take `TruthShape.withReadStates` and their
/// sessions draw its steps, on both paths' targets, unless `TRUTH_READ_STATE=0`.
let truthReadStateOn: Bool = ProcessInfo.processInfo.environment["TRUTH_READ_STATE"] != "0"

/// `steps` with the read state's own steps (M6a) drawn from a stream of their own, in a shape with read states: before
/// one step in four, the app reads a chat, a chat is read elsewhere (an outbox read one time in four, the push lost one
/// time in four), a forum topic is read elsewhere, or a read request fails once. A shape without read states draws none.
private func withTruthReadStateSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.readStates else {
        return steps
    }
    let chats: [TruthPeer] = shape.users.prefix(3).map { TruthPeer.user($0) } + shape.basicGroups.prefix(1).map { TruthPeer.chat($0) } + (shape.broadcastChannels.prefix(1) + shape.megagroups.prefix(1) + shape.forums).map { TruthPeer.channel($0) }
    let forums = shape.forums.map { TruthPeer.channel($0) }
    var random = TruthRandom(seed: seed ^ 0x2ead)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let failing = ["messages.readHistory", "channels.readHistory", "messages.getPeerDialogs", "messages.readDiscussion"]
    var result: [TruthStep] = []
    for step in steps {
        if draw(4) == 0 {
            let chat = chats[draw(chats.count)]
            switch draw(10) {
            case 0 ..< 4:
                result.append(.readLocally(chat))
            case 4 ..< 8:
                result.append(.readElsewhere(chat, outbox: draw(4) == 0, lost: draw(4) == 0))
            case 8:
                if !forums.isEmpty {
                    result.append(.readTopicElsewhere(forums[draw(forums.count)], lost: draw(4) == 0))
                }
            default:
                result.append(.failNext(failing[draw(failing.count)], code: 500, text: "INTERNAL_SERVER_ERROR"))
            }
        }
        result.append(step)
    }
    return result
}

/// Whether sessions get the outbox (M6b): the long runs' and the flips' worlds take `TruthShape.withOutbox` and their
/// sessions draw its steps, on both paths' targets, unless `TRUTH_OUTBOX=0`.
let truthOutboxOn: Bool = ProcessInfo.processInfo.environment["TRUTH_OUTBOX"] != "0"

/// The outbox's requests (M6b), each failed transiently (500) or definitely (400) by its steps.
let truthOutboxRequests: [(name: String, definite: String)] = [
    ("messages.getPinnedDialogs", "FOLDER_ID_INVALID"), ("messages.reorderPinnedDialogs", "PINNED_DIALOGS_TOO_MUCH"),
    ("folders.editPeerFolders", "FOLDER_ID_INVALID"), ("messages.saveDraft", "PEER_ID_INVALID"),
    ("messages.deleteMessages", "MESSAGE_DELETE_FORBIDDEN"), ("channels.deleteMessages", "MESSAGE_DELETE_FORBIDDEN"),
    ("messages.deleteHistory", "PEER_ID_INVALID")
]

/// `steps` with the outbox's own steps (M6b) drawn from a stream of their own, in a shape with the outbox: before one
/// step in four, a local change (pin, reorder, archive, draft, delete, clear), the same made elsewhere (its push lost one
/// time in four), or an outbox request failing once, transiently three times in four, definitely otherwise. A shape
/// without the outbox draws none. Archive moves and clears are of private chats and basic groups only (a channel's
/// chat-list page writes its pts on the old path, C7).
private func withTruthOutboxSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    guard shape.outbox else {
        return steps
    }
    let accountChats: [TruthPeer] = shape.users.prefix(3).map { TruthPeer.user($0) } + shape.basicGroups.prefix(1).map { TruthPeer.chat($0) }
    // The dormant channel too (`TruthShape.quietChannel`, phase C4h), when the shape has it; a shape without it draws as
    // it always did.
    let chats: [TruthPeer] = accountChats + (shape.broadcastChannels.prefix(1) + shape.megagroups.prefix(1)).map { TruthPeer.channel($0) } + (shape.quietChannel.map { [$0] } ?? [])
    var random = TruthRandom(seed: seed ^ 0x0b0c5)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var result: [TruthStep] = []
    for step in steps {
        if draw(4) == 0 {
            let chat = chats[draw(chats.count)]
            let accountChat = accountChats[draw(accountChats.count)]
            switch draw(20) {
            case 0 ..< 3:
                result.append(.pinLocally(chat))
            case 3:
                result.append(.reorderPinnedLocally)
            case 4, 5:
                result.append(.archiveLocally(accountChat))
            case 6 ..< 9:
                result.append(.draftLocally(chat))
            case 9, 10:
                result.append(.deleteLocally(chat, count: 1 + draw(2)))
            case 11:
                result.append(.clearLocally(accountChat))
            case 12, 13:
                result.append(.pinElsewhere(chat, lost: draw(4) == 0))
            case 14:
                result.append(.archiveElsewhere(accountChat, lost: draw(4) == 0))
            case 15, 16:
                result.append(.draftElsewhere(chat, lost: draw(4) == 0))
            default:
                let request = truthOutboxRequests[draw(truthOutboxRequests.count)]
                if draw(4) == 0 {
                    result.append(.failNext(request.name, code: 400, text: request.definite))
                } else {
                    result.append(.failNext(request.name, code: 500, text: "INTERNAL_SERVER_ERROR"))
                }
            }
        }
        result.append(step)
    }
    return result
}

/// `steps` with the topic lists' own steps (M5c) drawn from a stream of their own: before one step in five, a forum's
/// topic made, a message in a topic, a topic deleted, a message in one deleted; a message saved, a saved message or
/// dialog deleted; a topic list opened (never while a fill's request is held); a topic request's failure.
private func withTruthTopicListSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    let forums = shape.forums.map { TruthPeer.channel($0) }
    let lists = forums + (shape.savedMessages ? [TruthPeer.selfUser] : [])
    guard !lists.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0x70b1)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let failing = (forums.isEmpty ? [] : ["messages.getForumTopics", "messages.getForumTopicsByID"]) + (shape.savedMessages ? ["messages.getSavedDialogs"] : [])
    var held = false
    var result: [TruthStep] = []
    for step in steps {
        if draw(5) == 0 {
            let list = lists[draw(lists.count)]
            let roll = draw(12)
            switch roll {
            case 0 ..< 7:
                switch (list, roll) {
                case (.selfUser, 0 ..< 4):
                    result.append(.saveMessage)
                case (.selfUser, 4 ..< 6):
                    result.append(.deleteSaved(wholeDialog: false))
                case (.selfUser, _):
                    result.append(.deleteSaved(wholeDialog: true))
                case (_, 0 ..< 2):
                    result.append(.createTopic(list))
                case (_, 2 ..< 5):
                    result.append(.receiveInTopic(list))
                case (_, 5):
                    result.append(.deleteInTopic(list))
                default:
                    result.append(.deleteTopic(list))
                }
            case 7 ..< 11:
                if !held {
                    result.append(.openTopicList(list))
                }
            default:
                result.append(.failNext(failing[draw(failing.count)], code: 500, text: "INTERNAL_SERVER_ERROR"))
            }
        }
        switch step {
        case .holdNextFill, .holdNextConfirmation:
            held = true
        case .releaseHeld:
            held = false
        default:
            break
        }
        result.append(step)
    }
    return result
}

/// `steps` with the chat list's own steps drawn from a stream of their own (`makeTruthSession`).
private func withTruthChatListSteps(_ steps: [TruthStep], seed: UInt64) -> [TruthStep] {
    var random = TruthRandom(seed: seed ^ 0xc1a5)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var result: [TruthStep] = []
    for step in steps {
        if draw(8) == 0 {
            switch draw(3) {
            case 0:
                result.append(.scrollChatList(count: 1 + draw(3)))
            case 1:
                result.append(.openArchive(count: 1 + draw(3)))
            default:
                result.append(.failNext("messages.getPinnedDialogs", code: 500, text: "INTERNAL_SERVER_ERROR"))
            }
        }
        result.append(step)
    }
    return result
}

/// `steps` with the channels' own steps drawn from a stream of their own (`makeTruthSession`).
private func withTruthChannelSteps(_ steps: [TruthStep], seed: UInt64, shape: TruthShape) -> [TruthStep] {
    let channels = shape.broadcastChannels + shape.megagroups
    guard !channels.isEmpty else {
        return steps
    }
    var random = TruthRandom(seed: seed ^ 0xc4a7)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    var result: [TruthStep] = []
    for step in steps {
        if draw(6) == 0 {
            let channel = channels[draw(channels.count)]
            switch draw(6) {
            case 0, 1:
                result.append(.watchChannel(channel))
            case 2:
                result.append(.unwatchChannel(channel))
            case 3:
                result.append(.leaveChannel(channel))
            case 4:
                result.append(.rejoinChannel(channel))
            default:
                result.append(draw(2) == 0 ? .failNext("messages.getPeerDialogs", code: 500, text: "INTERNAL_SERVER_ERROR") : .failNext("updates.getChannelDifference", code: 400, text: "CHANNEL_PRIVATE"))
            }
        }
        result.append(step)
    }
    return result
}

private func makeTruthSessionSteps(seed: UInt64, shape: TruthShape) -> (steps: [TruthStep], ptsTotalLimit: Int32) {
    var random = TruthRandom(seed: seed)
    func draw(_ count: Int) -> Int {
        return Int(random.next() % UInt64(count))
    }
    let quiet = Set(shape.quietChats)
    let allChats: [TruthPeer] = shape.users.map { TruthPeer.user($0) } + shape.basicGroups.map { TruthPeer.chat($0) } + (shape.broadcastChannels + shape.megagroups).map { TruthPeer.channel($0) }
    let chats = allChats.filter { !quiet.contains($0) }
    let quietChats = shape.quietChats
    let longChats = shape.longChats.keys.sorted(by: { $0.description < $1.description })
    let regularChats = chats.filter { !$0.isChannel }
    func pickChat() -> TruthPeer {
        if !quietChats.isEmpty && draw(10) < 3 {
            return quietChats[draw(quietChats.count)]
        }
        return chats[draw(chats.count)]
    }
    let failingRequests = ["updates.getDifference", "updates.getChannelDifference", "messages.getHistory", "messages.getMessages", "messages.getDialogs"]
    let length = 20 + draw(41)
    let ptsTotalLimit = Int32(10 + draw(31))
    let longOfflineAt: Int? = draw(3) == 0 ? draw(length) : nil
    var steps: [TruthStep] = []
    var online = true
    var heldSince: Int?
    for index in 0 ..< length {
        if index == longOfflineAt {
            if heldSince != nil {
                steps.append(.releaseHeld)
                heldSince = nil
            }
            if online {
                steps.append(.goOffline)
            }
            for _ in 0 ..< Int(ptsTotalLimit) + 5 {
                steps.append(.receive(regularChats[draw(regularChats.count)]))
            }
            steps.append(.goOnline)
            online = true
            continue
        }
        if let since = heldSince, index - since >= 6 {
            steps.append(.releaseHeld)
            heldSince = nil
            continue
        }
        let chat = pickChat()
        let roll = draw(100)
        switch roll {
        case 0 ..< 33:
            if !longChats.isEmpty && online && heldSince == nil && roll < 8 {
                let longChat = longChats[draw(longChats.count)]
                steps.append(roll < 4 ? .openChatAt(longChat) : .scrollOlder(longChat))
            } else {
                steps.append(.receive(chat))
            }
        case 33 ..< 40:
            steps.append(.sendFromOtherDevice(chat))
        case 40 ..< 47:
            steps.append(.edit(chat))
        case 47 ..< 54:
            steps.append(.delete(chat, count: 1 + draw(3)))
        case 54 ..< 57:
            steps.append(.clearHistory(regularChats[draw(regularChats.count)]))
        case 57 ..< 66:
            steps.append(.deliverPushes)
        case 66 ..< 72:
            steps.append(online && heldSince == nil ? .openChat(chat) : .receive(chat))
        case 72 ..< 77:
            if heldSince != nil {
                steps.append(.releaseHeld)
                heldSince = nil
            }
            steps.append(online ? .goOffline : .goOnline)
            online.toggle()
        case 77 ..< 80:
            if heldSince != nil {
                steps.append(.releaseHeld)
                heldSince = nil
            }
            steps.append(.restartApp)
            online = true
        case 80 ..< 83:
            steps.append(.dropNextPush)
        case 83 ..< 86:
            steps.append(.duplicateNextPush)
        case 86 ..< 88:
            steps.append(.swapNextTwoPushes)
        case 88 ..< 92:
            steps.append(.failNext(failingRequests[draw(failingRequests.count)], code: 500, text: "INTERNAL_SERVER_ERROR"))
        case 92 ..< 96:
            if online && heldSince == nil {
                steps.append(.holdNextFill(chat))
                heldSince = index
            } else {
                steps.append(.receive(chat))
            }
        default:
            if online && heldSince == nil {
                steps.append(.holdNextConfirmation(regularChats[draw(regularChats.count)]))
                heldSince = index
            } else {
                steps.append(.receive(chat))
            }
        }
    }
    if heldSince != nil {
        steps.append(.releaseHeld)
    }
    if online {
        steps.append(.deliverPushes)
    }
    return (steps, ptsTotalLimit)
}

/// A change of the outbox's kinds (M6b), made by the app (`local`) or elsewhere, at the driver's `outboxClock`.
struct TruthOutboxChange {
    enum Kind {
        /// A chat pinned or unpinned; a local one with whether the queued entry's base held it (the merge's reference).
        case pin(TruthPeer, Bool, baseHeld: Bool?)
        case reorder([TruthPeer])
        case archive(TruthPeer, Bool)
        case draft(TruthPeer, String)
        case delete(TruthPeer, [Int32])
        case clear(TruthPeer, maxId: Int32)

        /// What a newer change of the same key supersedes: a chat's pinning, folder or draft; nil for the rest (a
        /// deletion is never superseded, a reorder is judged by the whole order).
        var key: String? {
            switch self {
            case let .pin(chat, _, _):
                return "pin \(chat)"
            case let .archive(chat, _):
                return "archive \(chat)"
            case let .draft(chat, _):
                return "draft \(chat)"
            case .reorder, .delete, .clear:
                return nil
            }
        }
    }

    let kind: Kind
    let clock: Int
    let local: Bool
}

/// A chat folder change (decision 4), made by the app (`local`) or elsewhere, at the driver's `folderClock`: the folder
/// it leaves (`folder`, nil when deleted) or, for a reorder, the order it set.
struct TruthChatFolderEdit {
    enum Kind {
        case folder(id: Int32, TruthChatFolder?)
        case order([Int32])
    }

    let kind: Kind
    let clock: Int
    let local: Bool
    /// A local change of a folder: the app's stored base copy of it (`remoteFilters`) right after the change, nil when
    /// the base had none; not recorded otherwise.
    var baseCopy: TruthChatFolder?? = .none
}

/// An installed-sets change (decision 6), made by the app (`local`) or elsewhere, at the driver's `stickerClock`: a set
/// installed or not, or a kind's order.
struct TruthStickerEdit {
    enum Kind {
        case membership(id: Int64, installed: Bool)
        case order(TruthStickerKind, [Int64])
    }

    let kind: Kind
    let clock: Int
    let local: Bool
    /// A local install or uninstall: whether the pending sync's base held the set right after the change (nil when no
    /// sync was pending). A change back to the base is a net change of none (owner, 2026-11-05: "Net change wins
    /// (Recommended)").
    var baseHad: Bool? = nil
}

/// What the oracle found wrong with one session.
struct TruthDiscrepancy: CustomStringConvertible, Equatable {
    enum Kind: String {
        /// The server has it; the app does not, with every chat filled to no holes.
        case missing
        /// The app has it; the server does not.
        case ghost
        /// A channel ghost below the channel's `invalidatedPts`: the app's history validation, which the harness does
        /// not run, would check it when the chat is shown.
        case validationPending
        /// The texts differ.
        case stale
        /// After a step (`judgeHiddenGaps`, the no-hidden-gap design's G): a message the server has, below the app's
        /// newest stored message of its space (the main history, an opened thread, the opened pinned list) and outside
        /// that space's holes, is not stored: the chat would show its neighbours side by side.
        case hiddenGap
        /// The server lists the chat; the app's chat list does not.
        case unlisted
        /// The app lists the chat with another top message: `ids` is the app's top, then the server's.
        case wrongTop
        /// The app lists a chat the server does not (no message, no cleared top).
        case extraListed
        /// A request the truth server did not answer (held for good).
        case unanswered
        /// The app did not come to rest, or a chat still had holes after 50 fills.
        case noConvergence
        /// The app lists the chat in the other list (the root list or the archive) than the server (M4).
        case wrongFolder
        /// The app's pinned chats of the root list are not the server's, in its order (M4); `note` has both.
        case wrongPinned
        /// A topic list (M5c; a forum's, or the saved messages' as `.selfUser`): a topic the server lists that the app's
        /// does not (`ids`: the topic); the app's lists it with another top (`ids`: the topic, the app's top, the
        /// server's); the app's lists a topic the server deleted before a sweep of the list from the top that completed
        /// (core path); a stored topic's read id went down (core path; `ids`: the topic, before, after).
        case topicUnlisted
        case topicWrongTop
        case topicDeletedListed
        case topicReadLowered
        /// Read state (M6a), once the app's reads have drained: the app's mark is above the server's (`ids`: the app's,
        /// the server's; a local read lost); below a read it was told (`ids`: the app's, the told one); a stored mark
        /// went down (`ids`: before, after).
        case readLost
        case readNotApplied
        case readLowered
        /// The outbox (M6b), once the operation logs have drained: a local change the server does not have, though it
        /// is the newest change of its kind and no definite answer refused it (`note` names it). A change made elsewhere is
        /// judged where the app is told it for sure: a folder by `wrongFolder` (in the account's pts), the pinned order by
        /// `wrongPinned` after a `getPinnedDialogs` answer; a draft's push is not (Q5).
        case changeLost
        /// Drafts made elsewhere (decision 9, `TruthShape.drafts`): a chat's newest draft change is another device's, the
        /// app was told it for sure (`TruthWorld.draftTold`: a dialog carrying it, a difference carrying it, or with
        /// `TruthShape.differenceCarries` its delivered push), and the app's draft is not the server's.
        case draftWrong
        /// The reference follow-ups (M7b, A10), on the core path's target outside a session that flips paths: once no
        /// follow-up is left and before any fill, a stored message whose reply target the server holds, with the target
        /// not stored (`ids`: the source, then the target). A target the server deleted is not flagged.
        case unresolvedReference
        /// Chat folders (decision 4), once the folders' operation log has drained: the app's folders are not the
        /// server's, in its order, though the app was told them (a `getDialogFilters` answer after the newest change made
        /// elsewhere, and no definite answer refused a folder request since; `note` has both); the newest change of a
        /// folder, or the newest reorder, made here or elsewhere, is not the server's (`note` names it), unless a definite
        /// answer refused a folder request after it was made locally.
        case wrongChatFolders
        case chatFolderLost
        /// Stickers and custom emoji (decision 6), once the installed sets' operation logs have drained: a kind's installed
        /// sets are not the server's, in its order, though the app was told them (a `getAllStickers` or `getEmojiStickers`
        /// answer after the newest change made elsewhere, no definite answer refusing a sticker request since; `note` has
        /// both); the newest change of a set, or the newest local reorder, is not the server's though no change came after it
        /// and no definite answer refused a sticker request after it (`note` names it); a stored message's custom emoji
        /// without its document stored (`ids`: the message; no definite answer refused `getCustomEmojiDocuments`).
        case wrongStickerSets
        case stickerChangeLost
        case customEmojiUnresolved
        /// Stories (decision 5): a stored message's story (its media) with nothing stored for it, neither the item nor
        /// "missing", though no definite answer refused its `getStoriesByID` (`ids`: the message; `note` the story); what
        /// is stored for it (an item, or missing) is not what the newest `getStoriesByID` answer for it said, though the
        /// story has not changed on the server since (`note` both).
        case storyUnresolved
        case storyWrong
        /// Pinned saved chats (decision 7), once their operation log has drained: the app's pinned saved chats are not
        /// the server's, in its order, though the app was told them (`TruthWorld.savedPinnedTold`: a
        /// `getPinnedSavedDialogs` answer after the newest change made elsewhere, or with `differenceCarries` a delivered
        /// push or a difference carrying the order) and no definite answer refused a pinned saved request since; a saved
        /// chat's newest pin or unpin is not the server's: made here, though no definite answer refused a pinned saved
        /// request after it (the M6 outbox rule); made elsewhere, always (the app writes the server only with its own
        /// changes; `note` names it).
        case wrongPinnedSaved
        case savedPinChangeLost
        /// Unread counters (`TruthShape.counters`), after a final confirmation of every chat's and forum topic's keys: a
        /// confirmed count that is not the server's (`ids`: the app's, the server's; `note` the key); a key still
        /// unconfirmed, or none where the server counts some (`ids`: the app's count if any, the server's).
        case counterWrong
        /// Before that confirmation (`judgeCountersBeforeConfirmation`): a confirmed count that is not the server's, on a
        /// chat the judgment does not excuse (`ids`: the app's count, the server's; `note` the key and each side's ids).
        case counterDrifted
        case counterUnconfirmed
        /// A key whose stats break the index's invariants (`ids`: count, known members, lowest, members listed).
        case counterInvariant
        /// A key whose known members outside its holes are not the world's unseen messages there (`ids`: the ids on
        /// one side only).
        case counterMembersWrong
        /// The refresh machine's entries (launch sync time, Part 4a, core path), with the app at rest: an entry's stored
        /// copy is older than the version its last trigger owed (`ids`: stored, owed; `note` the entry, the server's
        /// version and where it was judged). A trigger owes the server's version as the app gets it: every launch (all
        /// entries), a delivered session reset (the attach-menu bots), a delivered push of the entry.
        case refreshStale
    }

    let kind: Kind
    let chat: TruthPeer?
    let ids: [Int32]
    let note: String

    var description: String {
        let chat = self.chat.map { " \($0)" } ?? ""
        let ids = self.ids.isEmpty ? "" : " \(self.ids)"
        let note = self.note.isEmpty ? "" : " (\(self.note))"
        return "\(self.kind.rawValue)\(chat)\(ids)\(note)"
    }
}

extension TruthPeer {
    var peerId: PeerId {
        switch self {
        case let .user(id):
            return StateSyncFixture.userPeerId(id)
        case let .chat(id):
            return PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(id))
        case let .channel(id):
            return StateSyncFixture.channelPeerId(id)
        case .selfUser:
            return StateSyncFixture.accountPeerId
        }
    }
}

/// Runs one session: a fresh Postbox, scripted server and network, the truth server answering every request it
/// knows from `world`, and the real `AccountStateManager`. Steps run to rest one after another, so a seed replays.
final class TruthSessionDriver {
    static let requestNames: [String] = [
        "updates.getState", "updates.getDifference", "updates.getChannelDifference", "messages.getHistory",
        "messages.getMessages", "channels.getMessages", "messages.getDialogs", "messages.getPinnedDialogs",
        "messages.getPeerDialogs", "messages.getReplies", "messages.search", "messages.getForumTopics",
        "messages.getForumTopicsByID", "messages.getSavedDialogs", "messages.getSavedDialogsByID", "messages.readHistory",
        "channels.readHistory", "messages.markDialogUnread", "messages.readDiscussion", "messages.reorderPinnedDialogs",
        "folders.editPeerFolders", "messages.saveDraft", "messages.deleteMessages", "channels.deleteMessages",
        "messages.deleteHistory", "messages.getDialogFilters", "messages.updateDialogFilter",
        "messages.updateDialogFiltersOrder", "messages.getSuggestedDialogFilters", "messages.getPinnedSavedDialogs",
        "messages.toggleSavedDialogPin", "messages.reorderPinnedSavedDialogs", "messages.getAllStickers",
        "messages.getEmojiStickers", "messages.getMaskStickers", "messages.getStickerSet", "messages.installStickerSet",
        "messages.uninstallStickerSet", "messages.toggleStickerSets", "messages.reorderStickerSets",
        "messages.getCustomEmojiDocuments", "stories.getStoriesByID", "stories.getPeerStories", "stories.getPeerMaxIDs",
        "messages.readMessageContents", "channels.readMessageContents", "messages.readMentions", "messages.readReactions",
        "messages.readPollVotes", "messages.getUnreadMentions", "messages.getUnreadReactions", "messages.getUnreadPollVotes",
        "messages.getAvailableReactions", "messages.getAttachMenuBots", "help.getAppConfig", "contacts.getTopPeers"
    ]

    let world: TruthWorld
    let limits: TruthLimits
    let fixture: StateSyncFixture
    let server: ScriptedServer
    private(set) var network: Network!
    private let lock = NSLock()
    private var random: TruthRandom
    /// Internal for the timeline (`TruthTimeline.swift`), as the members below marked so.
    var isRunning = false
    private var pendingPushes: [(updates: Api.Updates, channelId: Int64?, pts: Int32, event: TruthEvent?)] = []
    private enum PushFault {
        case drop
        case duplicate
        case swap
    }
    private var pushFaults: [PushFault] = []
    /// Guarded by `lock`: one-shot failures per request name, the name whose next request is held, and the held
    /// request's answer (computed when it arrived).
    private var failures: [String: [(code: Int32, text: String)]] = [:]
    private var holdNext: String?
    private var heldAnswer: (name: String, answer: ScriptedAnswer)?
    /// The fill a hold step started, recorded until `releaseHeld`.
    /// The held fill: it emits when it ended (the old path's fill, or the history machine's commit of its entry).
    private var heldFill: SignalRecorder<Bool>?
    private(set) var problems: [TruthDiscrepancy] = []
    /// Whether `run` judges G after every step (`judgeHiddenGaps`), and the gaps reported so far (each once).
    let judgesHiddenGaps: Bool
    /// The chats' history views the session keeps open (`openView`), judged by `judgeHiddenGaps`.
    private var openViews: [TruthPeer: TruthOpenView] = [:]
    /// The megagroups' comment threads the session keeps open (`openThreadView`), judged by `judgeHiddenGaps`.
    private var openThreadViews: [TruthPeer: TruthThreadView] = [:]
    private var reportedHiddenGaps = Set<String>()
    private(set) var log: [String] = []
    /// The session's seed, for lines printed outside its report.
    let seed: UInt64
    /// How long a fill the driver makes may take, in seconds; tests shorten it.
    var fillTimeout: Double = 30.0
    /// The threads and pinned lists the session opened (M5b), judged by `compare`.
    private var openedThreads = Set<TruthPeer>()
    private var openedPinned = Set<TruthPeer>()
    /// When each chat's pinned-list fill last ended on the core path, this launch: the history machine pauses the entry
    /// 20 s after (`pauseMillis`, as `ManagedMessageHistoryHoles`), so a reopen within that does not wait for a fill.
    private var pinnedFillEnded: [TruthPeer: Date] = [:]
    /// Whether `validateChannels` ran: until it has, a channel post below `invalidatedPts` is validation pending.
    private(set) var validationRan = false
    /// Each launch after the first builds the manager on the other path than the launch before (the Lean sync core
    /// spec's flip between launches, `TruthFlipTests`); the first follows the target (`LEAN_SYNC_CORE`).
    let flipsImplementation: Bool
    /// When set, each launch builds its manager on the next of these paths, in turn (`TruthFlipTests`' three paths over
    /// one Postbox); the session flips paths (`flipsImplementation`).
    let flipVariants: [LeanSyncCoreVariant]?
    /// The path the last launch built its manager on.
    private(set) var launchVariant: LeanSyncCoreVariant = StateSyncFixture.variant
    /// The launches so far, `converge()`'s relaunch included.
    var launchCount = 0
    /// The notification extension's polls so far, and those that moved the stored state.
    private(set) var extensionPolls = 0
    private(set) var extensionWrites = 0
    /// The channels a view watches in the running app (`watchChannel`), forgotten when it is killed.
    private var watchedChannels = Set<Int64>()
    /// Topic lists (M5c): the running app's `managedForumTopicListHoles`, which fills (or, on the core path, shows the
    /// topic lists' machine) the holes of the topic-list views open, and its `managedForumThreadInfoRetries`; the draws of the topic steps' targets, a stream of
    /// their own; for each list, `TruthWorld.topicListEventCount` when its latest sweep from the top that completed
    /// started; and each forum topic's stored read id as last seen (`sampleTopicReads`).
    private var topicListHoles: Disposable?
    private var topicRandom: TruthRandom
    /// Read state (M6a): the read steps' draws, a stream of their own, and each chat's stored marks as last sampled.
    private var readRandom: TruthRandom
    /// Unread counters: the draws of their steps' targets, a stream of their own.
    private var counterRandom: TruthRandom
    /// Unread counters: the final confirmation's registry, held while it runs (released, it cancels its requests).
    private var counterConfirmations: MessageCounterConfirmations?
    private var storedReadMarks: [TruthPeer: (inbox: Int32, outbox: Int32)] = [:]
    private var completedTopSweep: [TruthPeer: Int] = [:]
    /// The outbox (M6b): its steps' draws, a stream of their own; every change made locally or elsewhere, by
    /// `outboxClock` (guarded by `lock`, as is the rest); each definite failure an outbox request was answered with, at
    /// the clock when it was; whether the newest pinned order made elsewhere may not have reached the app (no
    /// `getPinnedDialogs` answer since it, or a stale order pushed after one).
    private var outboxRandom: TruthRandom
    /// Chat folders (decision 4): the draws of their steps' targets, a stream of their own; every change made locally or
    /// elsewhere, by `folderClock`; the clocks of the definite answers a folder request got; whether the newest change
    /// made elsewhere may not have reached the app (no `getDialogFilters` answer since it, or a stale push after one);
    /// whether a definite answer refused a folder request since the last `getDialogFilters` answer; the next id of a
    /// folder the app makes.
    private var folderRandom: TruthRandom
    private var folderClock = 0
    private var folderEdits: [TruthChatFolderEdit] = []
    private var folderRejections: [Int] = []
    private var foldersUntold = false
    private var foldersRefusedSinceAnswer = false
    private var nextLocalFolderId: Int32 = 200
    /// A test's hook into a local folder change, run just before the change is written: another writer of the folders
    /// (the sync's store at its answer) landing there.
    var beforeLocalFolderWrite: (() -> Void)?
    /// Called with a request's name as it arrives, before the world answers it (differential test 2's other writer).
    var beforeAnswering: ((String) -> Void)?
    /// Monoforums (decision 8): the draws of their steps' targets, a stream of their own.
    private var monoforumRandom: TruthRandom
    /// Stickers and custom emoji (decision 6): the draws of their steps' targets, a stream of their own; every change made
    /// locally or elsewhere, by `stickerClock`; the clocks of the definite answers a sticker request got; per kind, whether
    /// the newest change made elsewhere may not have reached the app (no answer of its kind since it) and whether a
    /// definite answer refused a sticker request since that kind's last answer; whether one refused a custom emoji's
    /// documents.
    private var stickerRandom: TruthRandom
    private var stickerClock = 0
    private var stickerEdits: [TruthStickerEdit] = []
    private var stickerRejections: [Int] = []
    private var stickersUntold: [TruthStickerKind: Bool] = [:]
    private var stickersRefusedSinceAnswer: [TruthStickerKind: Bool] = [:]
    private var customEmojiRefused = false
    /// Stories (decision 5): the draws of their steps' targets, a stream of their own; per story, what the newest
    /// `getStoriesByID` answer for it said (live or not) and whether the story changed on the server since; the stories a
    /// definite answer refused.
    private var storyRandom: TruthRandom
    private var storyVerdicts: [TruthStoryKey: (live: Bool, changedSince: Bool)] = [:]
    private var storiesRefused = Set<TruthStoryKey>()
    private var outboxClock = 0
    private var outboxChanges: [TruthOutboxChange] = []
    private var outboxRejections: [(clock: Int, request: TruthRequest)] = []
    /// Pinned saved chats (decision 7): each saved peer's newest pin or unpin, its clock (the outbox's) and whether the
    /// app made it; and the clock at which the app was last told the server's order.
    private var savedPinChanges: [Int64: (pinned: Bool, clock: Int, local: Bool, version: Int, baseHeld: Bool?)] = [:]
    private var savedPinnedToldClock = 0
    /// Every local pin or unpin of each saved peer, oldest first, and every clock at which the app was told the server's
    /// order: an elsewhere change lost to the app's earlier change of the same chat, unsent then, is the app's change
    /// winning.
    private var savedPinLocalHistory: [Int64: [(pinned: Bool, clock: Int)]] = [:]
    private var savedPinnedToldClocks: [Int] = []
    private var pinnedUntold = false
    private var storedTopicReads: [TruthPeer: [Int64: Int32]] = [:]
    /// Whether the oracle holds the app to what only the core path promises of topic lists (M5c): removing the topics
    /// the server deleted (L-6) and never lowering a stored read id (L-5). Not in a session that flips paths.
    private var judgesCoreTopicLists: Bool {
        return StateSyncFixture.useLeanSyncCore && !self.flipsImplementation
    }
    /// The next reply-target request is held (`killDuringFollowUp`), its answer never given.
    private var holdNextFollowUp = false
    /// The refresh machine's entries (launch sync time, Part 4a, `TruthShape.refresh`, core path): the version each entry's
    /// latest trigger owed (`judgeRefresh`); whether a refresh push was dropped in the delivery under way (its session
    /// reset follows the delivery); the stale copies reported so far (each once).
    private var refreshOwed: [TruthRefreshEntry: Int32] = [:]
    private var refreshPushDropped = false
    private var reportedRefresh = Set<String>()
    /// What the session's refresh line counts (`refreshSummary`): the changes, the refresh pushes delivered and dropped,
    /// the session resets the running app got (a dropped refresh push's, `serverTooLong`'s).
    private var refreshCounts = (changes: 0, delivered: 0, dropped: 0, resets: 0)
    /// The step `run` is performing (its log entry), for the refresh judgment's note.
    private var currentStep = ""
    /// The reply-target requests the server refused with a definite answer (a channel the account had left): their
    /// sources, by chat. A definite answer ends a follow-up (the standing rule), so `compareReferences` does not count
    /// them.
    private var refusedReferences: [TruthPeer: Set<Int32>] = [:]

    private func noteRefusedReferences(_ decoded: TruthRequest, code: Int32) {
        guard code >= 400 && code < 500 else {
            return
        }
        switch decoded {
        case let .channelsGetMessagesReplyTo(channelId, ids):
            self.refusedReferences[.channel(channelId), default: Set()].formUnion(ids)
        default:
            break
        }
    }

    /// `ptsTotalLimit` goes to the app configuration (`pts_total_limit`), as the server would send it. `jitter`
    /// delivers every answer and push 0…50 ms late (`ScriptedServer.deliveryDelay`), drawn from the seed, so pushes land
    /// while requests are in flight and answers overtake each other, as over a real network. `flipsImplementation`
    /// alternates the path at every launch. `chatList` arranges the world's archive and pinned chats first
    /// (`TruthWorld.arrangeChatList`; by default as `truthChatListOn`, never in a session that flips paths).
    /// `latency` (the timeline's) delivers every answer and push that many seconds late, the same for each.
    /// `freshLogin` (the timeline's) seeds nothing and does not launch: the store is empty, as before authorization.
    init(world: TruthWorld, limits: TruthLimits = TruthLimits(), ptsTotalLimit: Int32?, seed: UInt64, jitter: Bool = false, flipsImplementation: Bool = false, flipVariants: [LeanSyncCoreVariant]? = nil, chatList: Bool? = nil, latency: Double? = nil, freshLogin: Bool = false, judgesHiddenGaps: Bool = truthHiddenGapOn) throws {
        self.seed = seed
        self.judgesHiddenGaps = judgesHiddenGaps
        StateSyncFixture.counterLog.clear()
        let flipsImplementation = flipsImplementation || flipVariants != nil
        if chatList ?? (truthChatListOn && !flipsImplementation) {
            world.arrangeChatList(seed: seed)
        }
        self.world = world
        self.limits = limits
        self.flipsImplementation = flipsImplementation
        self.flipVariants = flipVariants
        self.random = TruthRandom(seed: seed ^ 0xd41fe7)
        self.topicRandom = TruthRandom(seed: seed ^ 0x70b1c)
        self.readRandom = TruthRandom(seed: seed ^ 0x2eadc)
        self.counterRandom = TruthRandom(seed: seed ^ 0xc0c4f)
        self.outboxRandom = TruthRandom(seed: seed ^ 0x0b0c5c)
        self.monoforumRandom = TruthRandom(seed: seed ^ 0x3070f1)
        self.folderRandom = TruthRandom(seed: seed ^ 0xf01de1)
        self.stickerRandom = TruthRandom(seed: seed ^ 0x571c41)
        self.storyRandom = TruthRandom(seed: seed ^ 0x5701e1)
        self.fixture = try StateSyncFixture(name: "truth")
        self.server = ScriptedServer()
        if jitter {
            let delays = Atomic<TruthRandom>(value: TruthRandom(seed: seed ^ 0x717e))
            self.server.deliveryDelay = { _ in
                var drawn: UInt64 = 0
                let _ = delays.modify { random in
                    var random = random
                    drawn = random.next()
                    return random
                }
                return Double(drawn % 51) / 1000.0
            }
        } else if let latency {
            self.server.deliveryDelay = { _ in latency }
        }
        self.network = Network.makeForTesting(engine: self.server, basePath: self.fixture.basePath + "/network", encryptionProvider: UnusedEncryptionProvider())
        self.network.shouldKeepConnection.set(.single(true))
        if let ptsTotalLimit {
            self.fixture.seedAppConfiguration(["pts_total_limit": Int(ptsTotalLimit)])
            // The configuration seeded is the server's version 1: every one the server answers carries the same limit.
            world.appConfigurationPtsTotalLimit = ptsTotalLimit
        }
        self.installAnswers()
        if !freshLogin {
            self.seedAppInStepWithTheWorld()
        }
    }

    /// Releases the session. False when the Postbox outlived it, which the caller reports.
    func close() -> Bool {
        self.closeViews()
        self.topicListHoles?.dispose()
        self.topicListHoles = nil
        self.server.dropHeld()
        self.network = nil
        return self.fixture.close()
    }

    func withWorld<T>(_ f: () -> T) -> T {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return f()
    }

    private func installAnswers() {
        for name in TruthSessionDriver.requestNames {
            self.server.always(name, self.answerHandler(name, onWorker: false))
            // The preloader's fills (`preloadChat`) ask through the download session, and so does what follows each
            // of them: the follow-up fetching what its messages reference (`historyFillStore`: reply targets by
            // `channels.getMessages`, forum topics, stories). Answered for every name: a follow-up whose request went
            // unanswered never ended and kept the session's Postbox (old-path seed 213 of 151-225).
            self.server.alwaysWorker(name, self.answerHandler(name, onWorker: true))
        }
    }

    /// The world's answer to a request named `name`: a queued failure, the world's error, or its answer. The download
    /// session's requests are never held (`ScriptedServer.alwaysWorker` does not support it): one the world cannot
    /// answer fails there with a definite error, and `holdNext` is left for the main connection's fill.
    private func answerHandler(_ name: String, onWorker: Bool) -> ScriptedServer.Handler {
        return { [weak self] request in
            guard let self else {
                return onWorker ? .error(code: 400, text: "TRUTH_SESSION_CLOSED") : .hold
            }
            self.beforeAnswering?(name)
            let decoded = decodeTruthRequest(name: name, payload: request.payload)
            return self.withWorld { () -> ScriptedAnswer in
                if var queued = self.failures[name], !queued.isEmpty {
                    let failure = queued.removeFirst()
                    self.failures[name] = queued
                    self.noteRefusedReferences(decoded, code: failure.code)
                    if failure.code == 400, case let .getStoriesByID(.user(userId), ids) = decoded {
                        // Stories (decision 5): a definite answer ends the fetch of the stories it named.
                        self.storiesRefused.formUnion(ids.map { TruthStoryKey(peer: userId, id: $0) })
                    }
                    if failure.code == 400 {
                        // The outbox (M6b): a definite answer ends the entry it was asked for, by design.
                        self.outboxRejections.append((self.outboxClock, decoded))
                        // Chat folders (decision 4): a definite answer ends the folders' sync, which keeps its change
                        // alone until the next.
                        if truthChatFolderRequests.contains(where: { $0.name == name }) {
                            self.folderRejections.append(self.folderClock)
                            self.foldersRefusedSinceAnswer = true
                        }
                        // Stickers (decision 6): a definite answer ends the installed sets' sync, or the custom emoji's
                        // fetch, for good.
                        if truthStickerRequests.contains(where: { $0.name == name }) {
                            if name == "messages.getCustomEmojiDocuments" {
                                self.customEmojiRefused = true
                            } else {
                                self.stickerRejections.append(self.stickerClock)
                                self.stickersRefusedSinceAnswer[.stickers] = true
                                self.stickersRefusedSinceAnswer[.emoji] = true
                            }
                        }
                    }
                    return .error(code: failure.code, text: failure.text)
                }
                if let error = truthError(decoded, world: self.world) {
                    self.noteRefusedReferences(decoded, code: error.code)
                    return .error(code: error.code, text: error.text)
                }
                guard let value = truthAnswer(decoded, world: self.world, limits: self.limits) else {
                    return onWorker ? .error(code: 400, text: "TRUTH_UNANSWERED") : .hold
                }
                if case .getPinnedDialogs(0) = decoded {
                    // The app was told the root list's pinned chats as they are now (M6b).
                    self.pinnedUntold = false
                }
                if case .getPinnedSavedDialogs = decoded, self.world.shape.pinnedSaved {
                    // The app was told the saved chats' pinned order as it is now (decision 7).
                    self.world.savedPinnedToldVersion = self.world.savedPinnedVersion
                    self.savedPinnedToldClock = self.outboxClock
                    self.savedPinnedToldClocks.append(self.outboxClock)
                }
                if case .getDifference = decoded, let carried = self.world.carriedSavedPinnedOrder {
                    // A difference carrying the saved chats' pinned order as it is now tells it (the owner's Q5 answer).
                    self.world.carriedSavedPinnedOrder = nil
                    if carried == self.world.savedPinned {
                        self.world.savedPinnedToldVersion = self.world.savedPinnedVersion
                        self.savedPinnedToldClock = self.outboxClock
                    }
                }
                if case .getDifference = decoded, let carried = self.world.carriedPinnedOrder {
                    // A difference carrying the pinned order as it is now tells it (the owner's Q5 answer); one carrying an
                    // older order (made elsewhere before the app's own reorder, which logs no event) makes it untold
                    // again, as a stale push does.
                    self.world.carriedPinnedOrder = nil
                    if carried == self.world.pinned {
                        self.pinnedUntold = false
                    } else {
                        self.pinnedUntold = true
                    }
                }
                if case .getDialogFilters = decoded {
                    // The app was told the folders as they are now (decision 4).
                    self.foldersUntold = false
                    self.foldersRefusedSinceAnswer = false
                }
                // The app was told a kind's installed sets as they are now (decision 6).
                if case .getAllStickers = decoded {
                    self.stickersUntold[.stickers] = false
                    self.stickersRefusedSinceAnswer[.stickers] = false
                }
                if case .getEmojiStickers = decoded {
                    self.stickersUntold[.emoji] = false
                    self.stickersRefusedSinceAnswer[.emoji] = false
                }
                // What the app was told of each story it asked for (decision 5).
                if case let .getStoriesByID(.user(userId), ids) = decoded {
                    for id in ids {
                        let key = TruthStoryKey(peer: userId, id: id)
                        self.storyVerdicts[key] = (self.world.story(key)?.live ?? false, false)
                    }
                }
                if !onWorker && self.holdNextFollowUp {
                    switch decoded {
                    case .getMessagesReplyTo, .channelsGetMessagesReplyTo:
                        self.holdNextFollowUp = false
                        return .hold
                    default:
                        break
                    }
                }
                if !onWorker && self.holdNext == name {
                    self.holdNext = nil
                    self.heldAnswer = (name, .result(value))
                    return .hold
                }
                return .result(value)
            }
        }
    }

    /// The app as a fresh login leaves it: in step with the world (the account and channel pts), every chat stored with
    /// its peer and chat-list inclusion, and a hole over each chat's whole history.
    private func seedAppInStepWithTheWorld() {
        let world = self.world
        self.fixture.seedAccount(state: AuthorizedAccountState.State(pts: world.pts, qts: world.qts, date: world.date, seq: world.seq))
        var peers: [Peer] = world.users.map { StateSyncFixture.makeUser(id: StateSyncFixture.userPeerId($0), accessHash: 1, firstName: "U\($0)") }
        if world.shape.savedMessages {
            // The saved messages' topic list asks for the account's own peer (`_internal_requestMessageHistoryThreads`).
            peers.append(StateSyncFixture.makeUser(id: StateSyncFixture.accountPeerId, accessHash: 1, firstName: "Me"))
        }
        for groupId in world.basicGroups {
            peers.append(TelegramGroup(id: TruthPeer.chat(groupId).peerId, title: "G\(groupId)", photo: [], participantCount: world.shape.groupMembers.count + 1, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0))
        }
        self.fixture.seedPeers(peers)
        for channelId in world.channels {
            var channel = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(channelId), accessHash: 1, title: "C\(channelId)", isBroadcast: world.broadcastChannels.contains(channelId))
            if world.forums.contains(channelId) {
                channel = channel.withUpdatedFlags([.isForum])
            } else if world.isMonoforum(.channel(channelId)) {
                channel = channel.withUpdatedFlags([.isMonoforum])
            }
            self.fixture.seedChannel(channel, state: ChannelState(pts: world.channelPts[channelId]!, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        }
        for chat in world.chats() {
            self.fixture.seedChat(peerId: chat.peerId, groupId: world.archived.contains(chat) ? Namespaces.PeerGroup.archive : .root)
        }
        self.fixture.transaction { transaction -> Void in
            for chat in world.chats() {
                transaction.addHole(peerId: chat.peerId, threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
            }
        }
        self.launch()
    }

    // MARK: - Running

    func run(_ steps: [TruthStep]) {
        for step in steps {
            // The step and the number of requests before it, to place it among the report's requests.
            self.log.append("\(step.description) @\(self.server.requests.count)")
            self.currentStep = self.log.last ?? ""
            self.perform(step)
            self.sampleTopicReads(after: step.description)
            self.sampleReadMarks(after: step.description)
            self.sampleChatFolders()
            self.sampleStickerSets()
            self.samplePinnedSaved()
            self.traceCounters(after: step.description)
            if self.judgesHiddenGaps {
                self.judgeHiddenGaps(after: step.description)
            }
            self.traceViews(after: step.description)
        }
    }

    /// `TRUTH_VIEW_TRACE=1` (an investigation aid for `hiddenGap`'s views): after every step, each open view's emissions
    /// during it and its chat's stored ids, main holes and anchor.
    private func traceViews(after step: String) {
        guard ProcessInfo.processInfo.environment["TRUTH_VIEW_TRACE"] == "1" else {
            return
        }
        for (chat, view) in self.openViews.sorted(by: { $0.key.peerId.toInt64() < $1.key.peerId.toInt64() }) {
            let emissions = view.takeTrace()
            let peerId = chat.peerId
            let store = self.fixture.transaction { transaction -> String in
                var stored: [Int32] = []
                transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                    stored.append(message.id.id)
                    return true
                })
                let holes = transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud).rangeView.map { "\($0.lowerBound)-\($0.upperBound - 1)" }
                let anchor = transaction.getMessageHistoryAnchor(peerId: peerId, namespace: Namespaces.Message.Cloud).map { "\($0)" } ?? "nil"
                return "stored \(stored.sorted()) holes \(holes) anchor \(anchor)"
            } ?? "?"
            print("TRUTH-TRACE view \(chat) after \(step): \(store); emitted \(emissions)")
        }
    }

    /// G (the no-hidden-gap design), after a step: in every space judged, no server message is missing below the app's
    /// newest stored message of the space, outside the space's holes. The spaces are every chat's main history and the
    /// threads and pinned lists the session opened (`compareThreadsAndTags`'s): an unopened thread's holes are not read,
    /// since the first read initializes them. Excused: the app's own deletions and clears (pending or refused: the server
    /// still has those messages) and channels the account left. Each gap is reported once, at the step that made it.
    func judgeHiddenGaps(after what: String) {
        let localDeletions = self.withWorld { self.outboxLocalDeletions() }
        let excused: (TruthPeer, Int32) -> Bool = { chat, id in
            return localDeletions[chat].map { $0.ids.contains(id) || id <= $0.upTo } ?? false
        }
        let left = self.withWorld { self.world.leftChannels }
        for chat in self.world.chats() {
            if case let .channel(channelId) = chat, left.contains(channelId) {
                continue
            }
            let peerId = chat.peerId
            let (stored, holes) = self.fixture.transaction { transaction -> (Set<Int32>, IndexSet) in
                var stored = Set<Int32>()
                transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                    stored.insert(message.id.id)
                    return true
                })
                return (stored, transaction.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud))
            } ?? (Set(), IndexSet())
            let truth = self.withWorld { self.world.existing(chat).map { $0.id } }
            self.reportHiddenGaps(chat, space: "main", truth: truth, stored: stored, inHole: { holes.contains(Int($0)) }, excused: excused, after: what)
        }
        for chat in self.openedThreads.sorted(by: { $0.peerId.toInt64() < $1.peerId.toInt64() }) {
            guard let top = self.withWorld({ self.world.threadTops[chat] }) else {
                continue
            }
            let peerId = chat.peerId
            let (stored, holes) = self.fixture.transaction { transaction -> (Set<Int32>, IndexSet) in
                let messages = transaction.getMessagesWithThreadId(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: Int64(top), from: MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud), includeFrom: false, to: MessageIndex.upperBound(peerId: peerId, namespace: Namespaces.Message.Cloud), limit: 10000)
                return (Set(messages.map { $0.id.id }), transaction.getThreadIndexHoles(peerId: peerId, threadId: Int64(top), namespace: Namespaces.Message.Cloud))
            } ?? (Set(), IndexSet())
            let truth = self.withWorld { self.world.replies(chat, top: top).map { $0.id } }
            self.reportHiddenGaps(chat, space: "thread \(top)", truth: truth, stored: stored, inHole: { holes.contains(Int($0)) }, excused: excused, after: what)
        }
        for chat in self.openedPinned.sorted(by: { $0.peerId.toInt64() < $1.peerId.toInt64() }) {
            let peerId = chat.peerId
            let truth = self.withWorld { self.world.existing(chat).filter { $0.pinned }.map { $0.id } }
            let (stored, inHole) = self.fixture.transaction { transaction -> (Set<Int32>, Set<Int32>) in
                var stored = Set<Int32>()
                transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                    if message.tags.contains(.pinned) {
                        stored.insert(message.id.id)
                    }
                    return true
                })
                var inHole = Set<Int32>()
                for id in truth where transaction.getHole(containing: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id))[.tag(.pinned)] != nil {
                    inHole.insert(id)
                }
                return (stored, inHole)
            } ?? (Set(), Set())
            self.reportHiddenGaps(chat, space: "pinned", truth: truth, stored: stored, inHole: { inHole.contains($0) }, excused: excused, after: what)
        }
        // What every open view shows: two ids side by side with a server id between them not shown. The transactions
        // above ran after every view update of the step, which Postbox emits on its queue as each transaction ends.
        for chat in self.openViews.keys.sorted(by: { $0.peerId.toInt64() < $1.peerId.toInt64() }) {
            guard let shown = self.openViews[chat]?.shownIds(), shown.count > 1 else {
                continue
            }
            let truth = self.withWorld { self.world.existing(chat).map { $0.id } }
            let shownSet = Set(shown)
            let gaps = truth.filter { id in
                guard !shownSet.contains(id), !excused(chat, id), let below = shown.last(where: { $0 < id }), shown.contains(where: { $0 > id }) else {
                    return false
                }
                return below < id
            }.filter { id in
                return self.reportedHiddenGaps.insert("\(chat) view \(id)").inserted
            }.sorted()
            if !gaps.isEmpty {
                self.problems.append(TruthDiscrepancy(kind: .hiddenGap, chat: chat, ids: gaps, note: "after \(what); view"))
            }
        }
        // What every open comment thread's view shows, by the thread's comments on the server.
        for chat in self.openThreadViews.keys.sorted(by: { $0.peerId.toInt64() < $1.peerId.toInt64() }) {
            guard let shown = self.openThreadViews[chat]?.shownIds(), shown.count > 1, let top = self.withWorld({ self.world.threadTops[chat] }) else {
                continue
            }
            let truth = self.withWorld { self.world.replies(chat, top: top).map { $0.id } }
            let shownSet = Set(shown)
            let gaps = truth.filter { id in
                guard !shownSet.contains(id), !excused(chat, id), shown.contains(where: { $0 < id }), shown.contains(where: { $0 > id }) else {
                    return false
                }
                return true
            }.filter { id in
                return self.reportedHiddenGaps.insert("\(chat) thread view \(id)").inserted
            }.sorted()
            if !gaps.isEmpty {
                self.problems.append(TruthDiscrepancy(kind: .hiddenGap, chat: chat, ids: gaps, note: "after \(what); thread \(top) view"))
            }
        }
    }

    private func closeViews() {
        for view in self.openViews.values {
            view.close()
        }
        self.openViews = [:]
        for view in self.openThreadViews.values {
            view.close()
        }
        self.openThreadViews = [:]
    }

    /// The server ids of a space below its newest stored id, not stored, outside its holes and not excused, reported once.
    private func reportHiddenGaps(_ chat: TruthPeer, space: String, truth: [Int32], stored: Set<Int32>, inHole: (Int32) -> Bool, excused: (TruthPeer, Int32) -> Bool, after what: String) {
        guard let newest = stored.max() else {
            return
        }
        let gaps = truth.filter { id in
            return id < newest && !stored.contains(id) && !inHole(id) && !excused(chat, id)
        }.filter { id in
            return self.reportedHiddenGaps.insert("\(chat) \(space) \(id)").inserted
        }.sorted()
        if !gaps.isEmpty {
            self.problems.append(TruthDiscrepancy(kind: .hiddenGap, chat: chat, ids: gaps, note: "after \(what); \(space)"))
        }
    }

    /// `TRUTH_COUNTER_TRACE=1` (an investigation aid for `counterDrifted`): after every step, each reaction and poll-vote
    /// key whose app state or server count changed since the last line: the app's count, confirmed bit, members and holes,
    /// and the server's unseen ids.
    private var lastCounterTrace: [MessageCounterKey: String] = [:]
    private func traceCounters(after step: String) {
        guard self.world.shape.counters, ProcessInfo.processInfo.environment["TRUTH_COUNTER_TRACE"] == "1" else {
            return
        }
        for item in self.counterKeys() where item.key.kind != .mention {
            let app = self.fixture.transaction { transaction -> String in
                guard let stats = transaction.getMessageCounterStats(item.key) else {
                    return "none"
                }
                let members = transaction.getMessageCounterMembers(item.key, from: Int32.min, limit: 0)
                let holes = transaction.getMessageCounterHoles(item.key).map { "\($0.lowerBound)-\($0.upperBound)" }
                return "count=\(stats.count) conf=\(stats.confirmed) mem=\(members) holes=\(holes) v=\(transaction.getMessageCounterVersion(item.key) ?? -1)"
            } ?? "?"
            let server = self.withWorld { () -> [Int32] in
                let messages = item.topic.map { self.world.topicMessages(item.chat, $0) } ?? self.world.existing(item.chat)
                return messages.filter { item.key.kind == .reaction ? $0.reactionUnseen : $0.pollVotesUnseen }.map { $0.id }
            }
            let line = "app \(app) top \(self.storedMessageIds(item.chat).last ?? 0) | server \(server)"
            if self.lastCounterTrace[item.key] != line {
                self.lastCounterTrace[item.key] = line
                print("TRUTH-TRACE \(item.chat) \(item.key.kind == .reaction ? "reactions" : "votes") after \(step): \(line)")
            }
        }
    }

    /// Pinned saved chats (decision 7): the report's line of the app's pinned saved chats, the queued entry's base (none
    /// without one) and the server's, whenever one of them changed since the last line.
    private var lastPinnedSavedSample = ""
    private func samplePinnedSaved() {
        guard self.world.shape.pinnedSaved else {
            return
        }
        let base = self.pinnedSavedBase()
        let sample = "saved pinned: app \(self.appSavedPinned()) base \(base.map { "\($0)" } ?? "none") server \(self.withWorld { self.world.savedPinned })"
        if sample != self.lastPinnedSavedSample {
            self.lastPinnedSavedSample = sample
            self.log.append(sample)
        }
    }

    /// The queued pinned saved chats entry's base, as user ids; nil without an entry.
    private func pinnedSavedBase() -> [Int64]? {
        return (self.fixture.transaction { transaction -> [Int64]? in
            var result: [Int64]?
            transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizePinnedSavedChats, { entry in
                if let operation = entry.contents as? SynchronizePinnedChatsOperation {
                    result = operation.previousItemIds.compactMap { item -> Int64? in
                        if case let .peer(peerId) = item {
                            return peerId.id._internalGetInt64Value()
                        }
                        return nil
                    }
                }
                return true
            })
            return result
        }) ?? nil
    }

    /// Chat folders (decision 4): the report's line of the app's folder ids, its stored base's (`remoteFilters`, nil
    /// before the first sync) and the server's, whenever one of them changed since the last line, to trace a folder's
    /// way.
    private var lastChatFoldersSample = ""
    private func sampleChatFolders() {
        guard self.world.shape.folders else {
            return
        }
        let (app, base) = (self.fixture.transaction { transaction -> ([Int32], [Int32]?) in
            let state = _internal_currentChatListFiltersState(transaction: transaction)
            return (state.filters.map { $0.id }, state.remoteFilters?.map { $0.id })
        }) ?? ([], nil)
        let server = self.withWorld { self.world.chatFolders.map { $0.id } }
        let sample = "folders: app \(app) base \(base.map { "\($0)" } ?? "nil") server \(server)"
        if sample != self.lastChatFoldersSample {
            self.lastChatFoldersSample = sample
            self.log.append("\(sample) @\(self.server.requests.count)")
        }
    }

    private func perform(_ step: TruthStep) {
        switch step {
        case let .receive(chat):
            self.worldEvent { $0.receive(in: chat, from: nil, text: "m") }
        case let .sendFromOtherDevice(chat):
            self.worldEvent { $0.sendFromOtherDevice(in: chat, text: "out") }
        case let .edit(chat):
            self.worldEvent { world in
                let existing = world.existing(chat)
                guard !existing.isEmpty else {
                    return nil
                }
                let target = existing[Int(self.random.next() % UInt64(existing.count))]
                return world.edit(chat, target.id, text: "edited \(world.pts)")
            }
        case let .delete(chat, count):
            self.worldEvent { world in
                var existing = world.existing(chat)
                guard !existing.isEmpty else {
                    return nil
                }
                var ids: [Int32] = []
                while ids.count < count && !existing.isEmpty {
                    ids.append(existing.remove(at: Int(self.random.next() % UInt64(existing.count))).id)
                }
                return world.delete(chat, ids.sorted())
            }
        case let .clearHistory(chat):
            self.worldEvent { $0.clearHistory(chat) }
        case .killDuringFollowUp:
            if self.isRunning, let stateManager = self.fixture.stateManager, !stateManager.usesLeanSyncCore {
                // The old path resolves inside its commits: there is no follow-up to be killed in; a plain kill.
                self.kill()
            } else if self.isRunning {
                self.withWorld {
                    self.holdNextFollowUp = true
                }
                self.deliverPushes()
                // Until the follow-up is held or the app is at rest without one (owner, 2026-11-04: "End polls at rest
                // (Recommended)"): a fixed 2 s wait was most of a core session's time, as most pushes have no
                // follow-up. A held follow-up holds no commit on the core path, so the rest comes to rest beside it.
                self.settle(after: "killDuringFollowUp's wait")
                self.withWorld {
                    self.holdNextFollowUp = false
                }
                let held = self.server.heldNames
                if held.isEmpty {
                    self.kill()
                } else {
                    // The rest comes to rest first (the follow-up holds no commit on the core path); the app is then
                    // killed with the request in flight. The request is refused afterwards, so that what the dead
                    // manager left running ends (it holds the session's Postbox otherwise); the follow-up was persisted
                    // before it went out.
                    self.settle(after: "killDuringFollowUp")
                    self.server.dropUpdateSinks()
                    self.topicListHoles?.dispose()
                    self.topicListHoles = nil
                    self.fixture.releaseStateManager()
                    self.pendingPushes = []
                    self.watchedChannels = []
                    self.isRunning = false
                    for name in held {
                        let _ = self.server.release(name, with: .error(code: 400, text: "TRUTH_APP_KILLED"))
                    }
                }
            }
        case .killAfterPinnedReorder:
            if self.isRunning {
                let name = "messages.reorderPinnedDialogs"
                self.withWorld {
                    self.holdNext = name
                }
                let deadline = Date().addingTimeInterval(5.0)
                while Date() < deadline && !self.server.heldNames.contains(name) {
                    Thread.sleep(forTimeInterval: 0.005)
                }
                let held = self.withWorld { () -> (name: String, answer: ScriptedAnswer)? in
                    if self.holdNext == name {
                        self.holdNext = nil
                    }
                    let held = self.heldAnswer
                    self.heldAnswer = nil
                    return held
                }
                if let held {
                    // Killed with the answer unheard: no settle (the held request would hold it). The answer is refused
                    // afterwards, so that what the dead manager left running ends; the world keeps the order it applied.
                    self.server.dropUpdateSinks()
                    self.topicListHoles?.dispose()
                    self.topicListHoles = nil
                    self.fixture.releaseStateManager()
                    self.pendingPushes = []
                    self.watchedChannels = []
                    self.isRunning = false
                    let _ = self.server.release(held.name, with: .error(code: 400, text: "TRUTH_APP_KILLED"))
                }
            }
        case .serverTooLong:
            if self.isRunning {
                // A `.reset` group: on the core path it makes the push-signalled refresh entries due.
                self.oweRefreshAtSessionReset()
                self.server.push(.updatesTooLong)
                self.settle(after: "serverTooLong")
                self.judgeRefresh(after: "serverTooLong")
            }
        case .goOffline:
            if self.isRunning {
                self.kill()
            }
        case .goOnline:
            if !self.isRunning {
                self.launch()
            }
        case .deliverPushes:
            self.deliverPushes()
        case let .openView(chat):
            if self.isRunning && self.openViews[chat] == nil {
                self.openViews[chat] = TruthOpenView(postbox: self.fixture.postbox, peerId: chat.peerId)
            }
        case let .closeView(chat):
            self.openViews.removeValue(forKey: chat)?.close()
        case let .openThreadView(chat):
            if self.isRunning, self.openThreadViews[chat] == nil, let stateManager = self.fixture.stateManager, let top = self.withWorld({ self.world.threadTops[chat] }) {
                let peerId = chat.peerId
                let newest = self.withWorld { self.world.replies(chat, top: top).map { $0.id }.max() }
                self.openThreadViews[chat] = TruthThreadView(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager, peerId: peerId, threadId: Int64(top), maxMessageId: newest.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) })
                // The view's fills initialize the thread's holes, so the thread's space is judged too.
                self.openedThreads.insert(chat)
            }
        case let .closeThreadView(chat):
            self.openThreadViews.removeValue(forKey: chat)?.close()
        case .restartApp:
            if self.isRunning {
                self.kill()
            }
            self.launch()
        case let .openChat(chat):
            if self.isRunning {
                self.open(chat)
            }
        case let .openChatAt(chat):
            if self.isRunning {
                self.openAtRandomMessage(chat)
            }
        case let .scrollOlder(chat):
            if self.isRunning {
                self.scrollOlder(chat)
            }
        case .dropNextPush:
            self.pushFaults.append(.drop)
        case .duplicateNextPush:
            self.pushFaults.append(.duplicate)
        case .swapNextTwoPushes:
            self.pushFaults.append(.swap)
        case let .failNext(name, code, text):
            self.withWorld {
                self.failures[name, default: []].append((code, text))
            }
        case let .holdNextFill(chat):
            self.startHeldFill(chat, holding: "messages.getHistory")
        case let .holdNextConfirmation(chat):
            self.startHeldFill(chat, holding: "messages.getMessages")
        case .releaseHeld:
            self.releaseHeld()
        case let .extensionPoll(otherPath):
            let variant: LeanSyncCoreVariant
            if let flipVariants = self.flipVariants, let index = flipVariants.firstIndex(of: self.launchVariant) {
                variant = otherPath ? flipVariants[(index + 1) % flipVariants.count] : self.launchVariant
            } else {
                let onCore = self.flipsImplementation && otherPath ? !StateSyncFixture.useLeanSyncCore : StateSyncFixture.useLeanSyncCore
                variant = onCore ? StateSyncFixture.coreVariant : .old
            }
            self.extensionPoll(variant: variant)
        case let .watchChannel(channelId):
            if self.isRunning, let stateManager = self.fixture.stateManager, stateManager.usesLeanSyncCore, !self.watchedChannels.contains(channelId) {
                self.watchedChannels.insert(channelId)
                stateManager.channelWatched(TruthPeer.channel(channelId).peerId)
            }
        case let .unwatchChannel(channelId):
            if self.isRunning, let stateManager = self.fixture.stateManager, self.watchedChannels.remove(channelId) != nil {
                stateManager.channelUnwatched(TruthPeer.channel(channelId).peerId)
            }
        case let .leaveChannel(channelId):
            self.withWorld {
                let _ = self.world.leftChannels.insert(channelId)
            }
        case let .rejoinChannel(channelId):
            self.withWorld {
                let _ = self.world.leftChannels.remove(channelId)
            }
        case let .scrollChatList(count):
            if self.isRunning {
                self.fillChatListHoles(limit: count)
            }
        case let .openArchive(count):
            if self.isRunning {
                self.fillChatListHoles(limit: count, groupId: Namespaces.PeerGroup.archive)
            }
        case let .preloadChat(chat):
            if self.isRunning && self.heldFill == nil {
                self.preload(chat)
            }
        case let .receiveInThread(chat):
            self.worldEvent { $0.receiveInThread(chat) }
        case let .receivePinned(chat):
            self.worldEvent { $0.receivePinned(chat) }
        case let .openThread(chat):
            if self.isRunning && self.heldFill == nil {
                self.openThread(chat)
            }
        case let .openPinned(chat):
            if self.isRunning && self.heldFill == nil {
                self.openPinned(chat)
            }
        case let .createTopic(forum):
            let flags = (self.topicRandom.next(), self.topicRandom.next(), self.topicRandom.next())
            self.worldEvent { $0.createTopic(forum, closed: flags.0 % 4 == 0, hidden: flags.1 % 6 == 0, pinned: flags.2 % 4 == 0, from: nil) }
        case let .receiveInTopic(forum):
            self.worldEvent { world in
                let topics = world.topics(forum).map { $0.id }.filter { $0 != 1 }
                let pick = Int(self.topicRandom.next() % UInt64(topics.count + 1))
                return world.receiveInTopic(forum, topic: pick < topics.count ? topics[pick] : nil, from: nil)
            }
        case let .deleteTopic(forum):
            self.worldEvent { world in
                let topics = world.topics(forum).map { $0.id }.filter { $0 != 1 }
                guard !topics.isEmpty else {
                    return nil
                }
                return world.deleteTopic(forum, topics[Int(self.topicRandom.next() % UInt64(topics.count))])
            }
        case let .deleteInTopic(forum):
            self.worldEvent { world in
                let candidates = world.existing(forum).filter { !$0.createsTopic }
                guard !candidates.isEmpty else {
                    return nil
                }
                return world.delete(forum, [candidates[Int(self.topicRandom.next() % UInt64(candidates.count))].id])
            }
        case .saveMessage:
            self.worldEvent { world in
                let peers = world.shape.savedPeers
                return world.saveMessage(savedPeer: peers[Int(self.topicRandom.next() % UInt64(peers.count))])
            }
        case let .deleteSaved(wholeDialog):
            self.worldEvent { world in
                let saved = world.existing(.selfUser)
                guard !saved.isEmpty else {
                    return nil
                }
                let target = saved[Int(self.topicRandom.next() % UInt64(saved.count))]
                let ids = wholeDialog ? saved.filter { $0.savedPeer == target.savedPeer }.map { $0.id } : [target.id]
                return world.delete(.selfUser, ids)
            }
        case let .openTopicList(list):
            if self.isRunning && self.heldFill == nil {
                self.openTopicList(list)
            }
        case let .receiveInMonoforum(monoforum):
            self.worldEvent { world in
                let peers = world.shape.savedPeers
                return world.receiveInMonoforum(monoforum, from: peers[Int(self.monoforumRandom.next() % UInt64(peers.count))])
            }
        case let .answerInMonoforum(monoforum):
            self.worldEvent { world in
                let dialogs = world.savedTops(monoforum)
                guard !dialogs.isEmpty else {
                    return nil
                }
                return world.answerInMonoforum(monoforum, to: dialogs[Int(self.monoforumRandom.next() % UInt64(dialogs.count))].peer)
            }
        case let .deleteInMonoforum(monoforum, wholeDialog):
            self.worldEvent { world in
                let messages = world.existing(monoforum)
                guard !messages.isEmpty else {
                    return nil
                }
                let target = messages[Int(self.monoforumRandom.next() % UInt64(messages.count))]
                let ids = wholeDialog ? messages.filter { $0.savedPeer == target.savedPeer }.map { $0.id } : [target.id]
                return world.delete(monoforum, ids)
            }
        case let .readLocally(chat):
            if self.isRunning {
                self.readLocally(chat)
            }
        case let .readElsewhere(chat, outbox, lost):
            self.worldEvent(lost: lost) { world in
                let mark = outbox ? world.marks(chat).outbox : world.marks(chat).inbox
                let candidates = world.existing(chat).filter { $0.outgoing == outbox && $0.id > mark }
                guard !candidates.isEmpty else {
                    return nil
                }
                return world.readElsewhere(chat, outbox: outbox, maxId: candidates[Int(self.readRandom.next() % UInt64(candidates.count))].id)
            }
        case let .readTopicElsewhere(forum, lost):
            self.worldEvent(lost: lost) { world in
                let candidates = world.topics(forum).flatMap { topic in
                    world.topicMessages(forum, topic.id).filter { $0.id > topic.read }.map { (topic.id, $0.id) }
                }
                guard !candidates.isEmpty else {
                    return nil
                }
                let pick = candidates[Int(self.readRandom.next() % UInt64(candidates.count))]
                return world.readTopicElsewhere(forum, topic: pick.0, maxId: pick.1)
            }
        case let .pinLocally(chat):
            if self.isRunning {
                self.pinLocally(chat)
            }
        case .reorderPinnedLocally:
            if self.isRunning {
                self.reorderPinnedLocally()
            }
        case let .archiveLocally(chat):
            if self.isRunning {
                self.archiveLocally(chat)
            }
        case let .draftLocally(chat):
            if self.isRunning {
                self.draftLocally(chat)
            }
        case let .deleteLocally(chat, count):
            if self.isRunning {
                self.deleteLocally(chat, count: count)
            }
        case let .clearLocally(chat):
            if self.isRunning {
                self.clearLocally(chat)
            }
        case let .pinElsewhere(chat, lost):
            self.worldEvent(lost: lost) { world in
                // Another device pins the chat first, or unpins it; an archived chat is not pinned there.
                var order = world.pinned
                if let index = order.firstIndex(of: chat) {
                    order.remove(at: index)
                } else if !world.archived.contains(chat) {
                    order.insert(chat, at: 0)
                }
                guard let entry = world.pinnedElsewhere(order) else {
                    return nil
                }
                self.noteOutboxChange(.pin(chat, world.pinned.contains(chat), baseHeld: nil), local: false)
                self.pinnedUntold = true
                return entry
            }
        case let .archiveElsewhere(chat, lost):
            self.worldEvent(lost: lost) { world in
                // A pinned chat is not archived there.
                guard !world.pinned.contains(chat) else {
                    return nil
                }
                let archive = !world.archived.contains(chat)
                guard let entry = world.editFolders([TruthFolderPeer(peer: chat, folderId: archive ? 1 : 0)]) else {
                    return nil
                }
                self.noteOutboxChange(.archive(chat, archive), local: false)
                return entry
            }
        case let .chatFolderLocally(change):
            if self.isRunning {
                self.chatFolderLocally(change)
            }
        case let .chatFolderElsewhere(change, lost):
            self.chatFolderElsewhere(change, lost: lost)
        case let .stickersLocally(change, kind):
            if self.isRunning {
                self.stickersLocally(change, kind)
            }
        case let .stickersElsewhere(change, kind, lost):
            self.stickersElsewhere(change, kind, lost: lost)
        case let .storyElsewhere(change, lost):
            self.storyElsewhere(change, lost: lost)
        case let .savedPinElsewhere(peer, lost):
            self.worldEvent(lost: lost) { world in
                // Another device pins the saved chat first, or unpins it; only a saved chat the server lists.
                guard world.savedTops(.selfUser).contains(where: { $0.peer == peer }) else {
                    return nil
                }
                var order = world.savedPinned
                let pin = !order.contains(peer)
                if pin {
                    order.insert(peer, at: 0)
                } else {
                    order.removeAll(where: { $0 == peer })
                }
                guard let entry = world.savedPinnedElsewhere(order) else {
                    return nil
                }
                self.outboxClock += 1
                self.savedPinChanges[peer] = (pin, self.outboxClock, false, world.savedPinnedVersion, nil)
                return entry
            }
        case let .savedReorderElsewhere(lost):
            self.worldEvent(lost: lost) { world in
                var order = world.savedPinned
                guard order.count >= 2 else {
                    return nil
                }
                order.insert(order.removeLast(), at: 0)
                return world.savedPinnedElsewhere(order)
            }
        case let .savedPinLocally(peer):
            if self.isRunning {
                self.savedPinLocally(peer)
            }
        case .savedReorderLocally:
            if self.isRunning {
                self.savedReorderLocally()
            }
        case let .counterElsewhere(change, lost):
            self.worldEvent(lost: lost) { world in
                return self.counterChange(change, world: world)
            }
        case let .counterLocally(read):
            if self.isRunning {
                self.counterLocally(read)
            }
        case let .refreshChange(entry, signalled):
            // Pushed only to a core-path app running its refresh machine; on the old path the session runs none of the
            // loops, so the change only moves the server's version.
            let pushes = signalled && self.refreshRuns
            self.refreshCounts.changes += 1
            self.worldEvent { world in
                return world.changeRefresh(entry, signalled: pushes)
            }
        case let .jumpToUnseen(chat, kind):
            if self.isRunning {
                self.jumpToUnseen(chat, kind: kind)
            }
        case let .draftElsewhere(chat, lost):
            let clear = self.outboxRandom.next() % 4 == 0
            self.worldEvent(lost: lost) { world in
                let text = clear ? "" : "elsewhere \(self.outboxClock + 1)"
                world.tickClock()
                guard let entry = world.draftElsewhere(chat, text: text) else {
                    return nil
                }
                self.noteOutboxChange(.draft(chat, text), local: false)
                return entry
            }
        }
    }

    // MARK: - The outbox (M6b)

    /// Records a change of the outbox's kinds, made locally or elsewhere, at the next clock. The caller holds `lock`.
    private func noteOutboxChange(_ kind: TruthOutboxChange.Kind, local: Bool, clock: Int? = nil) {
        let at: Int
        if let clock {
            at = clock
        } else {
            self.outboxClock += 1
            at = self.outboxClock
        }
        self.outboxChanges.append(TruthOutboxChange(kind: kind, clock: at, local: local))
    }

    /// The clock a local change will be recorded at, taken before the app makes it: a loop may send (and a definite answer
    /// refuse) its entry before the step records it.
    private func reserveOutboxClock() -> Int {
        return self.withWorld { () -> Int in
            self.outboxClock += 1
            return self.outboxClock
        }
    }

    /// Whether the queued pinned-chats entry of the root list holds `peerId` in its base (the server's list the three-way
    /// merge reads the local changes against); nil without an entry.
    private func pinnedBaseHolds(_ peerId: PeerId) -> Bool? {
        let global = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(0))
        return self.fixture.transaction { transaction -> Bool? in
            var result: Bool?
            transaction.operationLogEnumerateEntries(peerId: global, tag: OperationLogTags.SynchronizePinnedChats, { entry in
                if let operation = entry.contents as? SynchronizePinnedChatsOperation {
                    result = operation.previousItemIds.contains(.peer(peerId))
                }
                return true
            })
            return result
        } ?? nil
    }

    /// The app's root-list pinned chats, in order.
    private func appPinned() -> [PeerId] {
        return (self.fixture.transaction { transaction -> [PeerId] in
            return transaction.getPinnedItemIds(groupId: .root).compactMap { item -> PeerId? in
                if case let .peer(peerId) = item {
                    return peerId
                }
                return nil
            }
        }) ?? []
    }

    /// Whether the app lists `chat` in the archive.
    private func appArchived(_ chat: TruthPeer) -> Bool {
        let peerId = chat.peerId
        return (self.fixture.transaction { transaction -> Bool in
            if case let .ifHasMessagesOrOneOf(groupId, _, _) = transaction.getPeerChatListInclusion(peerId) {
                return groupId == Namespaces.PeerGroup.archive
            }
            return false
        }) ?? false
    }

    /// The app's draft of `chat`'s text, empty without one.
    private func appDraft(_ chat: TruthPeer) -> String {
        let peerId = chat.peerId
        return (self.fixture.transaction { transaction -> String in
            guard let data = transaction.getPeerChatInterfaceState(peerId)?.data else {
                return ""
            }
            return (try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data))?.synchronizeableInputState?.text ?? ""
        }) ?? ""
    }

    /// The app pins `chat` in the root list, or unpins it (`_internal_toggleItemPinned`, as the chat list's pin action);
    /// an archived chat is not pinned. The pin limit may refuse it: nothing changes then.
    private func pinLocally(_ chat: TruthPeer) {
        let peerId = chat.peerId
        // A chat the app lists in neither list (`notIncluded`: after a reset, an archived chat until the archive is
        // filled) is not on screen to pin; pinning it would put it in the root list, and the archive's next page takes it
        // back, unpinned.
        let included = (self.fixture.transaction { transaction -> Bool in
            if case .notIncluded = transaction.getPeerChatListInclusion(peerId) {
                return false
            }
            return true
        }) ?? false
        guard !self.appArchived(chat), included || self.appPinned().contains(peerId) else {
            return
        }
        let before = self.appPinned().contains(peerId)
        let clock = self.reserveOutboxClock()
        if !self.waitForEnd(_internal_toggleItemPinned(postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, location: .group(.root), itemId: .peer(peerId))) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "the local pin did not end in \(self.fillTimeout) s"))
            return
        }
        let pinned = self.appPinned().contains(peerId)
        self.log.append("app pinned \(self.appPinned().map { $0.id._internalGetInt64Value() })")
        if pinned == before {
            // The pin limit refused it: nothing changed.
            return
        }
        let baseHeld = self.pinnedBaseHolds(peerId)
        self.withWorld {
            self.noteOutboxChange(.pin(chat, pinned, baseHeld: baseHeld), local: true, clock: clock)
        }
        self.settle(after: "pin \(chat) locally")
    }

    /// The app reorders its pinned chats (`_internal_reorderPinnedItemIds`, as a drag in the chat list): the last moves
    /// first. Nothing with fewer than two.
    private func reorderPinnedLocally() {
        var pinned = self.appPinned()
        guard pinned.count >= 2 else {
            return
        }
        pinned.insert(pinned.removeLast(), at: 0)
        let order = pinned.map { PinnedItemId.peer($0) }
        let clock = self.reserveOutboxClock()
        self.fixture.transaction { transaction -> Void in
            let _ = _internal_reorderPinnedItemIds(transaction: transaction, location: .group(.root), itemIds: order)
        }
        self.withWorld {
            let chats = self.world.chats()
            self.noteOutboxChange(.reorder(pinned.compactMap { peerId in chats.first(where: { $0.peerId == peerId }) }), local: true, clock: clock)
        }
        self.log.append("app pinned \(self.appPinned().map { $0.id._internalGetInt64Value() }) at \(clock)")
        self.settle(after: "reorder pinned locally")
    }

    /// The app moves `chat` to the archive, or back to the root list (`_internal_updatePeerGroupIdInteractively`, as the
    /// chat list's archive action); a pinned chat is not archived.
    private func archiveLocally(_ chat: TruthPeer) {
        let peerId = chat.peerId
        guard !self.appPinned().contains(peerId) else {
            return
        }
        let archive = !self.appArchived(chat)
        let clock = self.reserveOutboxClock()
        self.fixture.transaction { transaction -> Void in
            _internal_updatePeerGroupIdInteractively(transaction: transaction, peerId: peerId, groupId: archive ? Namespaces.PeerGroup.archive : .root)
        }
        // A chat outside the chat list (`notIncluded`, a cleared basic group) is not moved: nothing changed.
        guard self.appArchived(chat) == archive else {
            return
        }
        self.withWorld {
            self.noteOutboxChange(.archive(chat, archive), local: true, clock: clock)
        }
        self.settle(after: "archive \(chat) locally")
    }

    /// The app sets `chat`'s draft, or clears one it has one time in four, as the input panel's draft is kept
    /// (`TelegramEngine.Peers.setOpaqueChatInterfaceState`: the entry queued when the draft changed, then the state
    /// stored).
    private func draftLocally(_ chat: TruthPeer) {
        let peerId = chat.peerId
        let clear = self.outboxRandom.next() % 4 == 0 && !self.appDraft(chat).isEmpty
        let (text, date) = self.withWorld { () -> (String, Int32) in
            self.world.tickClock()
            return (clear ? "" : "local \(self.outboxClock + 1)", self.world.date)
        }
        guard self.appDraft(chat) != text else {
            return
        }
        let clock = self.reserveOutboxClock()
        let inputState: SynchronizeableChatInputState? = text.isEmpty ? nil : SynchronizeableChatInputState(replySubject: nil, text: text, entities: [], timestamp: date, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
        self.fixture.transaction { transaction -> Void in
            addSynchronizeChatInputStateOperation(transaction: transaction, peerId: peerId, threadId: nil)
            // A clear keeps its time, as `setOpaqueChatInterfaceState` keeps it (finding C'), by the world's clock.
            _internal_updateChatInputState(transaction: transaction, peerId: peerId, threadId: nil, inputState: inputState, clearedAt: text.isEmpty ? date : nil)
        }
        self.withWorld {
            self.noteOutboxChange(.draft(chat, text), local: true, clock: clock)
        }
        self.settle(after: "draft \(chat) locally")
    }

    /// The ids of `chat`'s stored messages, ascending.
    private func storedMessageIds(_ chat: TruthPeer) -> [Int32] {
        return self.storedIds(chat).sorted()
    }

    /// The app deletes up to `count` of `chat`'s stored messages for everyone (`deleteMessagesInteractively`, as
    /// `TelegramEngine.Messages.deleteMessagesInteractively` does for cloud messages).
    private func deleteLocally(_ chat: TruthPeer, count: Int) {
        guard let stateManager = self.fixture.stateManager else {
            return
        }
        var stored = self.storedMessageIds(chat)
        var ids: [Int32] = []
        while ids.count < count && !stored.isEmpty {
            ids.append(stored.remove(at: Int(self.outboxRandom.next() % UInt64(stored.count))))
        }
        guard !ids.isEmpty else {
            return
        }
        let peerId = chat.peerId
        let messageIds = ids.sorted().map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) }
        let clock = self.reserveOutboxClock()
        self.fixture.transaction { transaction -> Void in
            deleteMessagesInteractively(transaction: transaction, stateManager: stateManager, postbox: self.fixture.postbox, messageIds: messageIds, type: .forEveryone, removeIfPossiblyDelivered: true)
        }
        self.withWorld {
            self.noteOutboxChange(.delete(chat, ids.sorted()), local: true, clock: clock)
        }
        self.settle(after: "delete in \(chat) locally")
    }

    /// The app clears `chat`'s history for itself (`_internal_clearHistoryInteractively`), up to its newest stored
    /// message. Nothing when it stores none.
    private func clearLocally(_ chat: TruthPeer) {
        guard let top = self.storedMessageIds(chat).last else {
            return
        }
        let clock = self.reserveOutboxClock()
        if !self.waitForEnd(_internal_clearHistoryInteractively(postbox: self.fixture.postbox, peerId: chat.peerId, threadId: nil, type: .forLocalPeer)) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "the local clear did not end in \(self.fillTimeout) s"))
            return
        }
        self.withWorld {
            self.noteOutboxChange(.clear(chat, maxId: top), local: true, clock: clock)
        }
        self.settle(after: "clear \(chat) locally")
    }

    /// The operation-log tags the outbox's steps queue (M6b), and the log peers they key: the root list's pinned chats
    /// (folder 0), the grouped peers (one global log), each chat's drafts and deletions.
    private func outboxLogsDrained() -> Bool {
        let chats = self.world.chats().map { $0.peerId }
        return (self.fixture.transaction { transaction -> Bool in
            var empty = true
            let global = PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(0))
            for tag in [OperationLogTags.SynchronizePinnedChats, OperationLogTags.SynchronizeGroupedPeers] {
                transaction.operationLogEnumerateEntries(peerId: global, tag: tag, { _ in
                    empty = false
                    return false
                })
            }
            for peerId in chats {
                for tag in [OperationLogTags.SynchronizeChatInputStates, OperationLogTags.CloudChatRemoveMessages] {
                    transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { _ in
                        empty = false
                        return false
                    })
                }
            }
            return empty
        }) ?? false
    }

    /// Whether no chat has a deletion of its messages queued (`OperationLogTags.CloudChatRemoveMessages`).
    private func deletionsDrained() -> Bool {
        let chats = self.world.chats().map { $0.peerId }
        return (self.fixture.transaction { transaction -> Bool in
            var empty = true
            for peerId in chats {
                transaction.operationLogEnumerateEntries(peerId: peerId, tag: OperationLogTags.CloudChatRemoveMessages, { _ in
                    empty = false
                    return false
                })
            }
            return empty
        }) ?? false
    }

    // MARK: - Stickers and custom emoji (decision 6)

    static func stickerNamespace(_ kind: TruthStickerKind) -> ItemCollectionId.Namespace {
        return kind == .stickers ? Namespaces.ItemCollection.CloudStickerPacks : Namespaces.ItemCollection.CloudEmojiPacks
    }

    /// The app's installed sets of `kind`, in its order.
    private func appStickerSets(_ kind: TruthStickerKind) -> [Int64] {
        return (self.fixture.transaction { transaction -> [Int64] in
            return transaction.getItemCollectionsInfos(namespace: TruthSessionDriver.stickerNamespace(kind)).map { $0.0.id }
        }) ?? []
    }

    /// The report's line of each kind's installed sets, the app's and the server's, whenever one changed.
    private var lastStickerSetsSample = ""
    private func sampleStickerSets() {
        guard self.world.shape.stickers else {
            return
        }
        let server = self.withWorld { (self.world.installedStickerSets(.stickers), self.world.installedStickerSets(.emoji)) }
        let sample = "sticker sets: app \(self.appStickerSets(.stickers)) \(self.appStickerSets(.emoji)) server \(server.0) \(server.1)"
        if sample != self.lastStickerSetsSample {
            self.lastStickerSetsSample = sample
            self.log.append("\(sample) @\(self.server.requests.count)")
        }
    }

    private func drawSticker(_ count: Int) -> Int {
        return Int(self.stickerRandom.next() % UInt64(count))
    }

    /// The app changes its installed sets as its sticker settings do: a catalog set installed
    /// (`_internal_addStickerPackInteractively`, with no items: the sync fetches them), one uninstalled or archived
    /// (`_internal_removeStickerPacksInteractively`), or the sets reordered, the last moved first, as
    /// `TelegramEngine.Stickers.reorderStickerPacks` writes it; each queues the kind's sync. Nothing when there is nothing
    /// to change.
    /// `id` names the set (tests); otherwise the step draws it.
    func stickersLocally(_ change: TruthStickerChange, _ kind: TruthStickerKind, id fixedId: Int64? = nil) {
        let namespace = TruthSessionDriver.stickerNamespace(kind)
        let installed = self.appStickerSets(kind)
        self.log.append("pending \(kind.rawValue) sync bases before the change: \(self.pendingStickerBases(kind))")
        // The change's clock is taken before the change, as the folders' is: its sync may go out, and be refused, before
        // the call below returns (the core outbox sends at once), and a refusal at the clock before it was not after it
        // (core 188, old 24, old 99, core 198).
        let clock = self.withWorld { () -> Int in
            self.stickerClock += 1
            return self.stickerClock
        }
        var edit: TruthStickerEdit.Kind?
        switch change {
        case .install:
            let candidates = TruthWorld.stickerCatalog.filter { $0.kind == kind && !installed.contains($0.id) && (fixedId == nil || $0.id == fixedId) }
            guard !candidates.isEmpty else {
                return
            }
            let set = fixedId != nil ? candidates[0] : candidates[self.drawSticker(candidates.count)]
            let info = StickerPackCollectionInfo(apiSet: TruthApi.stickerSet(set), namespace: namespace)
            let _ = self.waitForEnd(_internal_addStickerPackInteractively(postbox: self.fixture.postbox, info: info, items: [], noDelay: false) |> map { _ in Void() })
            edit = .membership(id: set.id, installed: true)
        case .remove, .archive:
            guard !installed.isEmpty, fixedId == nil || installed.contains(fixedId!) else {
                return
            }
            let id = fixedId ?? installed[self.drawSticker(installed.count)]
            let _ = self.waitForEnd(_internal_removeStickerPacksInteractively(postbox: self.fixture.postbox, ids: [ItemCollectionId(namespace: namespace, id: id)], option: change == .archive ? .archive : .delete) |> map { _ in Void() })
            edit = .membership(id: id, installed: false)
        case .reorder:
            guard installed.count >= 2 else {
                return
            }
            self.fixture.transaction { transaction -> Void in
                var infos = transaction.getItemCollectionsInfos(namespace: namespace)
                infos.insert(infos.removeLast(), at: 0)
                addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace, content: .sync, noDelay: false)
                transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
            }
            edit = .order(kind, self.appStickerSets(kind))
        }
        guard let edit else {
            return
        }
        var baseHad: Bool?
        if case let .membership(id, _) = edit, let base = self.pendingStickerBases(kind).first {
            baseHad = base.contains(id)
        }
        self.withWorld {
            self.stickerEdits.append(TruthStickerEdit(kind: edit, clock: clock, local: true, baseHad: baseHad))
        }
        self.log.append("app sticker sets \(kind.rawValue) \(self.appStickerSets(kind)) at \(clock)")
        self.settle(after: "stickers locally")
    }

    /// Another device changes the installed sets (decision 6): a catalog set installed or one uninstalled
    /// (`updateStickerSets`), or the sets reordered, the last moved first (`updateStickerSetsOrder`). Pushed unless
    /// `lost`. Archiving elsewhere reads as uninstalling here.
    /// `id` names the set (tests); otherwise the step draws it.
    func stickersElsewhere(_ change: TruthStickerChange, _ kind: TruthStickerKind, lost: Bool, id fixedId: Int64? = nil) {
        self.worldEvent(lost: lost) { world in
            var entry: TruthLogEntry?
            var edit: TruthStickerEdit.Kind?
            switch change {
            case .install, .remove, .archive:
                if let fixedId {
                    let changed = change == .install ? world.installStickerSet(fixedId) : world.uninstallStickerSet(fixedId)
                    if changed {
                        entry = TruthLogEntry(pts: 0, ptsCount: 0, event: .stickerSets(.changed(kind)))
                        edit = .membership(id: fixedId, installed: change == .install)
                    }
                } else if let changed = world.stickerSetsChangedElsewhere(kind, install: change == .install, random: &self.stickerRandom) {
                    entry = changed.entry
                    edit = .membership(id: changed.id, installed: change == .install)
                }
            case .reorder:
                entry = world.stickerSetsReorderedElsewhere(kind)
                edit = .order(kind, world.installedStickerSets(kind))
            }
            guard let entry, let edit else {
                return nil
            }
            self.stickerClock += 1
            self.stickerEdits.append(TruthStickerEdit(kind: edit, clock: self.stickerClock, local: false))
            self.stickersUntold[kind] = true
            return entry
        }
    }

    /// A story's owner posts, deletes or lets expire one of its stories (decision 5): posted and deleted are pushed
    /// (`updateStory`) unless `lost`; an expiry is never pushed. The story's newest answer is then out of date.
    /// Old 262's shape, for its test: a live story a stored message is gets a post push built now and held back; the story
    /// is then deleted elsewhere (its push lost); the resolver asks and is answered missing; then the late post push is
    /// delivered. The story's key.
    func lateStoryPushScenario() -> TruthStoryKey {
        let key = (self.fixture.transaction { transaction -> TruthStoryKey? in
            for chat in self.world.chats() {
                var found: TruthStoryKey?
                transaction.withAllMessages(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, { message in
                    for media in message.media {
                        if let story = media as? TelegramMediaStory {
                            let key = TruthStoryKey(peer: story.storyId.peerId.id._internalGetInt64Value(), id: story.storyId.id)
                            if self.world.story(key)?.live ?? false {
                                found = key
                                return false
                            }
                        }
                    }
                    return true
                })
                if let found {
                    return found
                }
            }
            return nil
        } ?? nil)!
        self.worldEvent { _ in
            return TruthLogEntry(pts: 0, ptsCount: 0, event: .story(key, deleted: false))
        }
        self.worldEvent(lost: true) { world in
            world.endStory(key, deleted: true)
            return TruthLogEntry(pts: 0, ptsCount: 0, event: .story(key, deleted: true))
        }
        let storyId = StoryId(peerId: TruthPeer.user(key.peer).peerId, id: key.id)
        self.fixture.transaction { transaction -> Void in
            transaction.setStory(id: storyId, value: CodableEntry(data: Data()))
        }
        let _ = self.waitForEnd(resolveStories(postbox: self.fixture.postbox, source: .network(self.network), accountPeerId: StateSyncFixture.accountPeerId, storyIds: Set([storyId]), additionalPeers: AccumulatedPeers(peers: []), result: ()))
        self.deliverPushes()
        self.settle(after: "late story push")
        return key
    }

    func storyElsewhere(_ change: TruthStoryChange, lost: Bool) {
        self.worldEvent(lost: lost) { world in
            switch change {
            case .post:
                return world.storyPostedElsewhere(random: &self.storyRandom)
            case .delete, .expire:
                guard let ended = world.storyEndedElsewhere(deleted: change == .delete, random: &self.storyRandom) else {
                    return nil
                }
                if let verdict = self.storyVerdicts[ended.key] {
                    self.storyVerdicts[ended.key] = (verdict.live, true)
                }
                return ended.entry
            }
        }
    }

    /// The stored base (`previousPacks`) of each pending sync of `kind`, for the report.
    private func pendingStickerBases(_ kind: TruthStickerKind) -> [[Int64]] {
        let tag = kind == .stickers ? OperationLogTags.SynchronizeInstalledStickerPacks : OperationLogTags.SynchronizeInstalledEmoji
        return (self.fixture.transaction { transaction -> [[Int64]] in
            var bases: [[Int64]] = []
            transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { entry in
                if let operation = entry.contents as? SynchronizeInstalledStickerPacksOperation {
                    bases.append(operation.previousPacks.map { $0.id })
                }
                return true
            })
            return bases
        }) ?? []
    }

    /// Whether the installed sets' syncs have nothing left (their operation logs empty).
    private func stickerLogsDrained() -> Bool {
        return (self.fixture.transaction { transaction -> Bool in
            var empty = true
            for tag in [OperationLogTags.SynchronizeInstalledStickerPacks, OperationLogTags.SynchronizeInstalledMasks, OperationLogTags.SynchronizeInstalledEmoji] {
                transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: tag, { _ in
                    empty = false
                    return false
                })
            }
            return empty
        }) ?? false
    }

    /// Waits until the installed sets' syncs have drained (decision 6), as an app left alone would.
    func waitForStickerSets() {
        let _ = self.waitUntil {
            self.server.flush()
            return self.stickerLogsDrained()
        }
        self.settle(after: "sticker sets")
    }

    /// The installed sets and custom emoji against the server's (decision 6), once the syncs have drained. When the app
    /// was told a kind's sets (an answer of its kind after the newest change made elsewhere, no definite answer refusing a
    /// sticker request since), they are the server's, in order. Whether told or not, the newest change of each set is the
    /// server's when nothing came after it, and so is the newest local reorder (the order of its sets the server still
    /// has), unless a definite answer refused a sticker request after it. Every custom emoji of a stored message has its
    /// document stored, unless a definite answer refused a custom emoji's documents.
    private func compareStickers() -> [TruthDiscrepancy] {
        guard self.world.shape.stickers else {
            return []
        }
        var found: [TruthDiscrepancy] = []
        let (edits, rejections, untold, refused, emojiRefused) = self.withWorld { (self.stickerEdits, self.stickerRejections, self.stickersUntold, self.stickersRefusedSinceAnswer, self.customEmojiRefused) }
        for kind in [TruthStickerKind.stickers, .emoji] {
            let app = self.appStickerSets(kind)
            let server = self.withWorld { self.world.installedStickerSets(kind) }
            if !(untold[kind] ?? false) && !(refused[kind] ?? false) && app != server {
                found.append(TruthDiscrepancy(kind: .wrongStickerSets, chat: nil, ids: [], note: "\(kind.rawValue): app \(app), server \(server)"))
            }
            let refusedAfter: (Int) -> Bool = { clock in rejections.contains(where: { $0 >= clock }) }
            // Each set's newest change, made here, with nothing after it.
            let ids = Set(edits.compactMap { edit -> Int64? in
                if case let .membership(id, _) = edit.kind, TruthWorld.stickerSet(id)?.kind == kind {
                    return id
                }
                return nil
            })
            for id in ids.sorted() {
                guard let newest = edits.last(where: { if case let .membership(editId, _) = $0.kind { return editId == id } else { return false } }), newest.local, !refusedAfter(newest.clock), case let .membership(_, installed) = newest.kind else {
                    continue
                }
                // A change back to the base before it was sent is a net change of none: the other side's stands (owner,
                // 2026-11-05: "Net change wins (Recommended)"; core 99).
                if newest.baseHad == installed {
                    continue
                }
                if server.contains(id) != installed {
                    found.append(TruthDiscrepancy(kind: .stickerChangeLost, chat: nil, ids: [], note: "\(kind.rawValue): set \(id) \(installed ? "installed" : "uninstalled") here at \(newest.clock), server \(server)"))
                }
            }
            // The newest reorder of the kind, made here, no reorder elsewhere after it: the order of its sets that no
            // install or uninstall (either side) touched since, which put a set first or took it away (old 238).
            if let newest = edits.last(where: { if case let .order(editKind, _) = $0.kind { return editKind == kind } else { return false } }), newest.local, !refusedAfter(newest.clock), case let .order(_, order) = newest.kind {
                let touchedAfter = Set(edits.compactMap { edit -> Int64? in
                    if edit.clock > newest.clock, case let .membership(id, _) = edit.kind {
                        return id
                    }
                    return nil
                })
                let kept = order.filter { server.contains($0) && !touchedAfter.contains($0) }
                let serverOrder = server.filter { kept.contains($0) }
                if kept != serverOrder {
                    found.append(TruthDiscrepancy(kind: .stickerChangeLost, chat: nil, ids: [], note: "\(kind.rawValue): reordered here at \(newest.clock) to \(order), server \(server)"))
                }
            }
        }
        if !emojiRefused {
            for chat in self.world.chats() {
                let missing = self.fixture.transaction { transaction -> [Int32] in
                    var result: [Int32] = []
                    transaction.withAllMessages(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, { message in
                        var fileIds = Set<Int64>()
                        for attribute in message.attributes {
                            if let attribute = attribute as? TextEntitiesMessageAttribute {
                                for entity in attribute.entities {
                                    if case let .CustomEmoji(_, fileId) = entity.type {
                                        fileIds.insert(fileId)
                                    }
                                }
                            }
                        }
                        if !fileIds.isEmpty && !transaction.filterStoredMediaIds(namespace: Namespaces.Media.CloudFile, ids: fileIds).isEmpty {
                            result.append(message.id.id)
                        }
                        return true
                    })
                    return result
                } ?? []
                if !missing.isEmpty {
                    found.append(TruthDiscrepancy(kind: .customEmojiUnresolved, chat: chat, ids: missing.sorted(), note: ""))
                }
            }
        }
        return found
    }

    // MARK: - Stories (decision 5)

    /// A stored message's story (its media), at rest: something is stored for it (the item, or "missing") unless a
    /// definite answer refused its `getStoriesByID`; and what is stored is what the newest answer for it said, if the
    /// story has not changed on the server since (decision 5; A10 for stories).
    private func compareStories() -> [TruthDiscrepancy] {
        guard self.world.shape.stories else {
            return []
        }
        var found: [TruthDiscrepancy] = []
        let (verdicts, refused) = self.withWorld { (self.storyVerdicts, self.storiesRefused) }
        for chat in self.world.chats() {
            let stored = self.fixture.transaction { transaction -> [(message: Int32, key: TruthStoryKey, stored: Bool?)] in
                var result: [(message: Int32, key: TruthStoryKey, stored: Bool?)] = []
                transaction.withAllMessages(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, { message in
                    // A story's media, and a reply to a story (owner, 2026-11-05: "Add, judge both (Recommended)").
                    var storyIds = message.media.compactMap { ($0 as? TelegramMediaStory)?.storyId }
                    storyIds.append(contentsOf: message.attributes.compactMap { ($0 as? ReplyStoryAttribute)?.storyId })
                    for storyId in storyIds {
                        let key = TruthStoryKey(peer: storyId.peerId.id._internalGetInt64Value(), id: storyId.id)
                        // nil: nothing stored; true: the item; false: stored as missing.
                        let entry = transaction.getStory(id: storyId)
                        var isItem: Bool?
                        if let entry {
                            if case .item = entry.get(Stories.StoredItem.self) {
                                isItem = true
                            } else {
                                isItem = false
                            }
                        }
                        result.append((message.id.id, key, isItem))
                    }
                    return true
                })
                return result
            } ?? []
            var unresolved: [Int32] = []
            var notes: [String] = []
            for (message, key, isItem) in stored {
                guard let isItem else {
                    if !refused.contains(key) {
                        unresolved.append(message)
                        notes.append("\(key)")
                    }
                    continue
                }
                if let verdict = verdicts[key], !verdict.changedSince, verdict.live != isItem {
                    found.append(TruthDiscrepancy(kind: .storyWrong, chat: chat, ids: [message], note: "story \(key): stored \(isItem ? "item" : "missing"), answered \(verdict.live ? "live" : "missing")"))
                }
            }
            if !unresolved.isEmpty {
                found.append(TruthDiscrepancy(kind: .storyUnresolved, chat: chat, ids: unresolved, note: "stories \(notes)"))
            }
        }
        return found
    }

    /// The stories wait at converge timed out (an unresolved story while the app is left alone, about one seed in ten on
    /// both paths; 2026-11-06): for each unresolved story, every request that named it, from the session's start (sent
    /// and answered in seconds from the wait's start, "-" unanswered), and whether an answer told it or refused it.
    private func noteUnresolvedStories(since mark: (at: Double, requests: Int)) {
        let (verdicts, refused) = self.withWorld { (self.storyVerdicts, self.storiesRefused) }
        // Printed as well: the seed usually passes, and a passing seed's log is not printed.
        let note: (String) -> Void = { line in
            self.log.append(line)
            print("TRUTH stories wait seed=\(self.seed): \(line)")
        }
        let requests = self.server.requests
        let format: (Double) -> String = { String(format: "%.1f", $0) }
        for found in self.compareStories() where found.kind == .storyUnresolved {
            note("unresolved stories \(found.chat.map { "\($0)" } ?? "-") messages \(found.ids): \(found.note)")
        }
        var keys = Set<TruthStoryKey>()
        for found in self.compareStories() where found.kind == .storyUnresolved {
            for chat in self.world.chats() where chat == found.chat {
                let stored = self.fixture.transaction { transaction -> [TruthStoryKey] in
                    var result: [TruthStoryKey] = []
                    for id in found.ids {
                        guard let message = transaction.getMessage(MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: id)) else {
                            continue
                        }
                        var storyIds = message.media.compactMap { ($0 as? TelegramMediaStory)?.storyId }
                        storyIds.append(contentsOf: message.attributes.compactMap { ($0 as? ReplyStoryAttribute)?.storyId })
                        result.append(contentsOf: storyIds.map { TruthStoryKey(peer: $0.peerId.id._internalGetInt64Value(), id: $0.id) })
                    }
                    return result
                } ?? []
                keys.formUnion(stored)
            }
        }
        for key in keys.sorted(by: { ($0.peer, $0.id) < ($1.peer, $1.id) }) {
            var asked: [String] = []
            for request in requests where request.name == "stories.getStoriesByID" {
                if case let .getStoriesByID(.user(userId), ids) = decodeTruthRequest(name: request.name, payload: request.payload), userId == key.peer, ids.contains(key.id) {
                    asked.append("#\(request.index) +\(format(request.sentAt - mark.at))/\(request.answeredAt.map { format($0 - mark.at) } ?? "-")")
                }
            }
            let verdict = verdicts[key].map { "told \($0.live ? "live" : "missing")" } ?? "never told"
            note("story \(key): \(verdict), \(refused.contains(key) ? "refused" : "not refused"), live on the server \(self.withWorld { self.world.story(key)?.live ?? false }), asked \(asked.isEmpty ? "never" : asked.joined(separator: ", "))")
        }
        // What the session sent around the wait, the stories' requests included.
        let around = requests.dropFirst(max(0, mark.requests - 4)).suffix(20).map { "#\($0.index) \($0.name) +\(format($0.sentAt - mark.at))/\($0.answeredAt.map { format($0 - mark.at) } ?? "-")" }
        note("requests around the stories wait: \(around.joined(separator: ", "))")
    }

    // MARK: - Chat folders (decision 4)

    /// The app's folders (`ChatListFiltersState.filters`) as the server keeps folders: each chat folder's chats without
    /// its pinned ones, its pinned ones in order, the chats it leaves out, its flags (`TruthChatFolder`).
    private func appChatFolders() -> [TruthChatFolder] {
        return (self.fixture.transaction { transaction -> [TruthChatFolder] in
            return _internal_currentChatListFilters(transaction: transaction).compactMap(TruthSessionDriver.truthChatFolder)
        }) ?? []
    }

    static func truthPeer(_ peerId: PeerId) -> TruthPeer? {
        let id = peerId.id._internalGetInt64Value()
        switch peerId.namespace {
        case Namespaces.Peer.CloudUser:
            return .user(id)
        case Namespaces.Peer.CloudGroup:
            return .chat(id)
        case Namespaces.Peer.CloudChannel:
            return .channel(id)
        default:
            return nil
        }
    }

    static func truthChatFolder(_ filter: ChatListFilter) -> TruthChatFolder? {
        guard case let .filter(id, title, _, data) = filter else {
            return nil
        }
        var flags = data.categories.apiFlags
        if data.excludeMuted {
            flags |= 1 << 11
        }
        if data.excludeRead {
            flags |= 1 << 12
        }
        if data.excludeArchived {
            flags |= 1 << 13
        }
        let pinned = data.includePeers.pinnedPeers
        return TruthChatFolder(id: id, title: title.text, included: data.includePeers.peers.filter { !pinned.contains($0) }.compactMap(TruthSessionDriver.truthPeer), excluded: data.excludePeers.compactMap(TruthSessionDriver.truthPeer), pinned: pinned.compactMap(TruthSessionDriver.truthPeer), flags: flags)
    }

    /// A world folder as the app makes one in the folder editor (no emoticon, colour or title entities).
    static func chatListFilter(_ folder: TruthChatFolder) -> ChatListFilter {
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: ChatListFilterPeerCategories(apiFlags: folder.flags), excludeMuted: folder.flags & (1 << 11) != 0, excludeRead: folder.flags & (1 << 12) != 0, excludeArchived: folder.flags & (1 << 13) != 0, includePeers: ChatListFilterIncludePeers(rawPeers: folder.included.map { $0.peerId }, rawPinnedPeers: folder.pinned.map { $0.peerId }), excludePeers: folder.excluded.map { $0.peerId }, color: nil)
        return .filter(id: folder.id, title: ChatFolderTitle(text: folder.title, entities: [], enableAnimations: true), emoticon: nil, data: data)
    }

    private func drawFolder(_ count: Int) -> Int {
        return Int(self.folderRandom.next() % UInt64(count))
    }

    /// The app changes its folders as the folder editor does (`_internal_updateChatListFiltersInteractively`, which queues
    /// the folders' sync): a folder made (ids from 200), a folder chat added or taken out (never its last), a pinnable chat
    /// pinned or unpinned, a folder deleted, the last folder moved first. Nothing when there is no folder to change.
    private func chatFolderLocally(_ change: TruthChatFolderChange) {
        let shape = self.world.shape
        self.beforeLocalFolderWrite?()
        // The change is made in its write's own transaction, onto the folders as they are then, as the app's folder edits
        // are (`updateChatListFiltersInteractively` hands them the current folders). Made from a read of its own and
        // written over whatever was there, it undid a folder the sync's answer stored in between (seed 70 under load: a
        // folder made elsewhere then read by the next sync as deleted here, and deleted on the server). The app's folders
        // and the stored base are read in the same transaction: the folders' sync answers on the server's queue, and a
        // read of its own could come after the sync applied the server's copy (a folder deleted elsewhere gone again),
        // logging and recording that instead of the change made here.
        var touched: Int32?
        var applied = false
        let (app, base) = (self.fixture.transaction { transaction -> ([TruthChatFolder], [TruthChatFolder]) in
            _internal_updateChatListFiltersInteractively(transaction: transaction, { current in
                guard let made = self.localFolderChange(change, of: current, shape: shape) else {
                    return current
                }
                applied = true
                touched = made.touched
                return made.filters
            })
            let app = _internal_currentChatListFilters(transaction: transaction).compactMap(TruthSessionDriver.truthChatFolder)
            let base = (_internal_currentChatListFiltersState(transaction: transaction).remoteFilters ?? []).compactMap(TruthSessionDriver.truthChatFolder)
            return (app, base)
        }) ?? ([], [])
        guard applied else {
            return
        }
        let clock = self.withWorld { () -> Int in
            self.folderClock += 1
            return self.folderClock
        }
        self.withWorld {
            if let touched {
                self.folderEdits.append(TruthChatFolderEdit(kind: .folder(id: touched, app.first(where: { $0.id == touched })), clock: clock, local: true, baseCopy: .some(base.first(where: { $0.id == touched }))))
            } else {
                self.folderEdits.append(TruthChatFolderEdit(kind: .order(app.map { $0.id }), clock: clock, local: true))
            }
        }
        self.log.append("app chat folders \(app) at \(clock)")
        self.settle(after: "chat folder locally")
    }

    /// The app's change `change` to its folders as they are (`filters`): a folder made (`L<id>`), a chat added or taken
    /// out (never its last), a pinnable chat pinned or unpinned, a folder deleted, the last folder moved first; the
    /// folders after it and the folder it touched (nil for a reorder), or nil when it changes nothing.
    private func localFolderChange(_ change: TruthChatFolderChange, of current: [ChatListFilter], shape: TruthShape) -> (filters: [ChatListFilter], touched: Int32?)? {
        var filters = current
        let folderIndices = filters.indices.filter { if case .filter = filters[$0] { return true } else { return false } }
        var touched: Int32?
        switch change {
        case .create:
            let id = self.nextLocalFolderId
            self.nextLocalFolderId += 1
            filters.append(TruthSessionDriver.chatListFilter(TruthWorld.drawChatFolder(id: id, title: "L\(id)", shape: shape, random: &self.folderRandom)))
            touched = id
        case .edit, .changed, .pin:
            guard !folderIndices.isEmpty else {
                return nil
            }
            let index = folderIndices[self.drawFolder(folderIndices.count)]
            guard case let .filter(id, title, emoticon, data) = filters[index] else {
                return nil
            }
            var updated = data
            if change == .pin {
                let chat = shape.folderPinnableChats[self.drawFolder(shape.folderPinnableChats.count)].peerId
                if updated.includePeers.pinnedPeers.contains(chat) {
                    updated.includePeers.removePinnedPeer(chat)
                } else {
                    let _ = updated.includePeers.addPinnedPeer(chat)
                    updated.excludePeers.removeAll(where: { $0 == chat })
                }
            } else {
                let chat = shape.folderChats[self.drawFolder(shape.folderChats.count)].peerId
                if updated.includePeers.peers.contains(chat) {
                    if updated.includePeers.peers.count > 1 {
                        let _ = updated.includePeers.removePeer(chat)
                    }
                } else {
                    let _ = updated.addIncludePeer(peerId: chat)
                }
            }
            if updated == data {
                return nil
            }
            filters[index] = .filter(id: id, title: title, emoticon: emoticon, data: updated)
            touched = id
        case .delete:
            guard !folderIndices.isEmpty else {
                return nil
            }
            let index = folderIndices[self.drawFolder(folderIndices.count)]
            touched = filters[index].id
            filters.remove(at: index)
        case .reorder:
            guard filters.count >= 2 else {
                return nil
            }
            filters.insert(filters.removeLast(), at: 0)
        }
        return (filters, touched)
    }

    /// Another device changes the folders (decision 4): a folder made, a chat added or taken out (never its last) or it
    /// renamed (one time in three), a pinnable chat pinned or unpinned, a folder deleted, the last folder moved first;
    /// `changed` is an edit pushed as `updateDialogFilters`. Pushed unless `lost`.
    private func chatFolderElsewhere(_ change: TruthChatFolderChange, lost: Bool) {
        self.worldEvent(lost: lost) { world in
            let shape = world.shape
            let folders = world.chatFolders
            var entry: TruthLogEntry?
            var edit: TruthChatFolderEdit.Kind?
            switch change {
            case .create:
                entry = world.newChatFolderElsewhere(random: &self.folderRandom, asChanged: false)
                if let id = world.chatFolders.last?.id {
                    edit = .folder(id: id, world.chatFolders.last)
                }
            case .edit, .changed, .pin:
                guard !folders.isEmpty else {
                    return nil
                }
                var folder = folders[self.drawFolder(folders.count)]
                if change == .pin {
                    let chat = shape.folderPinnableChats[self.drawFolder(shape.folderPinnableChats.count)]
                    if let index = folder.pinned.firstIndex(of: chat) {
                        folder.pinned.remove(at: index)
                        folder.included.insert(chat, at: 0)
                    } else {
                        folder.pinned.insert(chat, at: 0)
                        folder.included.removeAll(where: { $0 == chat })
                        folder.excluded.removeAll(where: { $0 == chat })
                    }
                } else if self.drawFolder(3) == 0 {
                    folder.title = "R\(self.folderClock + 1)"
                } else {
                    let chat = shape.folderChats[self.drawFolder(shape.folderChats.count)]
                    if let index = folder.included.firstIndex(of: chat) {
                        if folder.included.count + folder.pinned.count > 1 {
                            folder.included.remove(at: index)
                        }
                    } else if !folder.pinned.contains(chat) {
                        folder.included.insert(chat, at: 0)
                        folder.excluded.removeAll(where: { $0 == chat })
                    }
                }
                entry = world.chatFolderElsewhere(id: folder.id, folder, asChanged: change == .changed)
                edit = .folder(id: folder.id, world.chatFolders.first(where: { $0.id == folder.id }))
            case .delete:
                guard !folders.isEmpty else {
                    return nil
                }
                let id = folders[self.drawFolder(folders.count)].id
                entry = world.chatFolderElsewhere(id: id, nil, asChanged: false)
                edit = .folder(id: id, nil)
            case .reorder:
                var order = folders.map { $0.id }
                guard order.count >= 2 else {
                    return nil
                }
                order.insert(order.removeLast(), at: 0)
                entry = world.chatFolderOrderElsewhere(order)
                edit = .order(world.chatFolders.map { $0.id })
            }
            guard let entry, let edit else {
                return nil
            }
            self.folderClock += 1
            self.folderEdits.append(TruthChatFolderEdit(kind: edit, clock: self.folderClock, local: false))
            self.foldersUntold = true
            return entry
        }
    }

    /// Waits until the folders' sync has drained (decision 4), as an app left alone would: a test's steps then start from
    /// an app that was told the server's folders (on the core path the outbox machine sends after a delay).
    func waitForChatFolders() {
        let _ = self.waitUntil {
            self.server.flush()
            return self.chatFolderLogDrained()
        }
        self.settle(after: "chat folders")
    }

    /// Whether the folders' sync has nothing left (its operation log empty).
    private func chatFolderLogDrained() -> Bool {
        return (self.fixture.transaction { transaction -> Bool in
            var empty = true
            transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, { _ in
                empty = false
                return false
            })
            return empty
        }) ?? false
    }

    /// The folders against the server's (decision 4), once their sync has drained. When the app was told them (a
    /// `getDialogFilters` answer after the newest change made elsewhere, no stale push after it, no definite answer
    /// refusing a folder request since), they are the server's, in order. Whether told or not, the newest change of each
    /// folder, and the newest reorder, is the server's: made here, unless a definite answer refused a folder request after
    /// it; made elsewhere, always (the app writes the server only with its own changes); a change lost to the other
    /// side's earlier deletion of the folder excepted (deletion wins), a change elsewhere lost to the app's unsent change
    /// of the same folder (the app's folder wins), a reorder elsewhere lost to the app's unsent reorder (the app's order
    /// wins), and a local change that returned the folder to the stored base's copy (the net change wins).
    private func compareChatFolders() -> [TruthDiscrepancy] {
        guard self.world.shape.folders else {
            return []
        }
        var found: [TruthDiscrepancy] = []
        let app = self.appChatFolders()
        let (server, edits, rejections, judged) = self.withWorld { () -> ([TruthChatFolder], [TruthChatFolderEdit], [Int], Bool) in
            return (self.world.chatFolders, self.folderEdits, self.folderRejections, !self.foldersUntold && !self.foldersRefusedSinceAnswer)
        }
        if judged && app != server {
            found.append(TruthDiscrepancy(kind: .wrongChatFolders, chat: nil, ids: [], note: "app \(app), server \(server)"))
        }
        let refused: (TruthChatFolderEdit) -> Bool = { edit in
            return edit.local && rejections.contains(where: { $0 >= edit.clock })
        }
        var newest: [Int32: TruthChatFolderEdit] = [:]
        var newestOrder: TruthChatFolderEdit?
        for edit in edits {
            switch edit.kind {
            case let .folder(id, _):
                newest[id] = edit
            case .order:
                newestOrder = edit
            }
        }
        for (id, edit) in newest.sorted(by: { $0.value.clock < $1.value.clock }) where !refused(edit) {
            guard case let .folder(_, folder) = edit.kind else {
                continue
            }
            let held = server.first(where: { $0.id == id })
            // A deletion wins over a concurrent change (owner, 2026-11-04: "Deletion wins (Recommended)", as the root
            // list's pinned merge, M6b): a change of a folder the other side had deleted before it is lost to the
            // deletion. The changing side still had the folder, so it had not been told of the deletion: here, the
            // sync finds it gone from the server and drops it (`remotelyRemoved`); elsewhere, the app's deletion
            // reaches the server after it.
            if held == nil, folder != nil, edits.contains(where: { other in
                if other.clock < edit.clock, other.local != edit.local, case .folder(id, nil) = other.kind {
                    return true
                }
                return false
            }) {
                continue
            }
            // The app's folder wins (owner, 2026-11-04: "App's folder wins (Recommended)"): a change elsewhere lost to
            // the app's unsent change of the same folder, whose whole copy the app's sync sent after it, is no loss: the
            // server holds the app's last copy made before the change elsewhere.
            if !edit.local, folder != nil, let held, let lastLocal = edits.last(where: { other in
                if other.clock < edit.clock, other.local, case .folder(id, _) = other.kind {
                    return true
                }
                return false
            }), case let .folder(_, localFolder) = lastLocal.kind, localFolder == held {
                continue
            }
            // The net change wins (owner, 2026-11-04: "Net change wins (Recommended)"): a local change that returned the
            // folder to the stored base's copy before it was sent is no change of the app's (a three-way merge cannot tell
            // a change and its undo from none), and the server's copy, changed elsewhere, stands (core seed 70).
            if edit.local, folder != nil, case let .some(baseCopy) = edit.baseCopy, baseCopy == folder {
                continue
            }
            if held != folder {
                found.append(TruthDiscrepancy(kind: .chatFolderLost, chat: nil, ids: [id], note: "\(folder.map { "\($0)" } ?? "deleted") \(edit.local ? "locally" : "elsewhere") at \(edit.clock), the server's \(held.map { "\($0)" } ?? "none")"))
            }
        }
        if let edit = newestOrder, !refused(edit), case let .order(fullOrder) = edit.kind {
            // A folder the app deleted and still does not have is the app's to delete (deletion wins, over a change of it
            // elsewhere too), wherever an order puts it meanwhile (old seed 66: a refused deletion, sent again by the next
            // sync).
            let appIds = Set(app.map { $0.id })
            let deletedHere = Set(edits.compactMap { change -> Int32? in
                if change.local, case let .folder(id, nil) = change.kind, !appIds.contains(id) {
                    return id
                }
                return nil
            })
            let ids = server.map { $0.id }.filter { !deletedHere.contains($0) }
            let order = fullOrder.filter { !deletedHere.contains($0) }
            let holds: ([Int32]) -> Bool = { order in
                return ids.filter({ order.contains($0) }) == order.filter({ ids.contains($0) })
            }
            // The app's order wins (owner, 2026-11-04: "App's order wins (Recommended)"): a reorder elsewhere lost to the
            // app's unsent reorder, sent after it, is no loss: the server holds the app's last order made before it.
            let appOrderWins = !edit.local && !holds(order) && edits.last(where: { other in
                if other.clock < edit.clock, other.local, case .order = other.kind {
                    return true
                }
                return false
            }).map { other -> Bool in
                if case let .order(localOrder) = other.kind {
                    return holds(localOrder.filter { !deletedHere.contains($0) })
                }
                return false
            } == true
            if !holds(order) && !appOrderWins {
                found.append(TruthDiscrepancy(kind: .chatFolderLost, chat: nil, ids: [], note: "folders reordered \(edit.local ? "locally" : "elsewhere") to \(order) at \(edit.clock), the server's \(ids)"))
            }
        }
        return found
    }

    /// Whether a definite answer refused a request that could carry `change` after it was made (M6b).
    private func outboxRejected(_ change: TruthOutboxChange) -> Bool {
        return self.outboxRejections.contains { rejection in
            guard rejection.clock >= change.clock else {
                return false
            }
            switch (change.kind, rejection.request) {
            case (.pin, .getPinnedDialogs), (.pin, .reorderPinnedDialogs), (.reorder, .getPinnedDialogs), (.reorder, .reorderPinnedDialogs):
                return true
            case let (.archive(chat, _), .editPeerFolders(peers)):
                return peers.contains(where: { $0.peer == chat })
            case let (.draft(chat, _), .saveDraft(peer, _)):
                return peer == chat
            case let (.delete(chat, ids), .deleteMessages(rejected, _)):
                return !chat.isChannel && !Set(ids).isDisjoint(with: rejected)
            case let (.delete(chat, ids), .channelsDeleteMessages(channelId, rejected)):
                return chat == .channel(channelId) && !Set(ids).isDisjoint(with: rejected)
            case let (.clear(chat, _), .deleteHistory(peer, _, _, _)):
                return peer == chat
            default:
                return false
            }
        }
    }

    /// Every deletion and clear the app made (pending, sent or refused), each chat's ids and the highest id a clear
    /// reaches: while one is pending or once refused, the server still has the messages the app deleted.
    private func outboxLocalDeletions() -> [TruthPeer: (ids: Set<Int32>, upTo: Int32)] {
        var result: [TruthPeer: (ids: Set<Int32>, upTo: Int32)] = [:]
        for change in self.outboxChanges where change.local {
            switch change.kind {
            case let .delete(chat, ids):
                result[chat, default: ([], 0)].ids.formUnion(ids)
            case let .clear(chat, maxId):
                result[chat, default: ([], 0)].upTo = max(result[chat]?.upTo ?? 0, maxId)
            default:
                break
            }
        }
        return result
    }

    /// The messages a definitely refused deletion or clear leaves on the server (M6b) though the app deleted them: not
    /// missing. Each chat's ids, and the highest id a refused clear reaches.
    private func outboxRefusedDeletions() -> [TruthPeer: (ids: Set<Int32>, upTo: Int32)] {
        var result: [TruthPeer: (ids: Set<Int32>, upTo: Int32)] = [:]
        for change in self.outboxChanges where change.local && self.outboxRejected(change) {
            switch change.kind {
            case let .delete(chat, ids):
                result[chat, default: ([], 0)].ids.formUnion(ids)
            case let .clear(chat, maxId):
                result[chat, default: ([], 0)].upTo = max(result[chat]?.upTo ?? 0, maxId)
            default:
                break
            }
        }
        return result
    }

    /// The outbox against the server (M6b), once the operation logs have drained. No local change lost: the newest change
    /// of each kind and key (a chat's pinning, folder, draft) that the app made is the server's, unless a definite answer
    /// refused it; every message the app deleted is gone from the server, unless refused. A change made elsewhere that is
    /// the newest of its kind and the app was told (a chat's draft pushed in order; the pinned order in `compareChatList`,
    /// a folder in its `wrongFolder`) is the app's.
    private func compareOutbox() -> [TruthDiscrepancy] {
        guard self.world.shape.outbox else {
            return []
        }
        let (changes, server) = self.withWorld { () -> ([TruthOutboxChange], (pinned: [TruthPeer], archived: Set<TruthPeer>, drafts: [TruthPeer: String])) in
            return (self.outboxChanges, (self.world.pinned, self.world.archived, self.world.drafts))
        }
        var found: [TruthDiscrepancy] = []
        var lastByKey: [String: TruthOutboxChange] = [:]
        for change in changes {
            if let key = change.kind.key {
                lastByKey[key] = change
            }
        }
        for (_, change) in lastByKey.sorted(by: { $0.value.clock < $1.value.clock }) {
            switch change.kind {
            case let .pin(chat, pinned, baseHeld):
                // The three-way merge (the tag's rule) reads a local change against the queued entry's base: a pin the
                // base already held, an unpin of a chat it did not, is no change of the app's, and the server's own state
                // of the chat stands (old small seed 29: pinned and unpinned locally, pinned elsewhere meanwhile).
                if baseHeld == pinned {
                    break
                }
                // Archiving a chat later (here or elsewhere) unpins it: the pin is superseded.
                let archivedLater = changes.contains { later in
                    if later.clock > change.clock, case .archive(chat, true) = later.kind {
                        return true
                    }
                    return false
                }
                // A chat the server ends with in the archive is not pinned in the root list: a local pin made before the app
                // was told of an archive made elsewhere (core small 239, 271: archived elsewhere at one clock, pinned
                // locally at the next) is superseded by it, as a later archive's is; the folder is the archive check's.
                let archivedAtEnd = pinned && server.archived.contains(chat)
                if change.local && !archivedLater && !archivedAtEnd && !self.withWorld({ self.outboxRejected(change) }) && server.pinned.contains(chat) != pinned {
                    found.append(TruthDiscrepancy(kind: .changeLost, chat: chat, ids: [], note: "\(pinned ? "pinned" : "unpinned") locally at \(change.clock), the server's pinned chats \(server.pinned)"))
                }
            case let .archive(chat, archived):
                if change.local && !self.withWorld({ self.outboxRejected(change) }) && server.archived.contains(chat) != archived {
                    found.append(TruthDiscrepancy(kind: .changeLost, chat: chat, ids: [], note: "\(archived ? "archived" : "unarchived") locally at \(change.clock)"))
                }
            case let .draft(chat, text):
                // A draft made elsewhere reaches the app only by its push, which is not told for sure (the open Q5): only
                // a local one is judged.
                let serverText = server.drafts[chat] ?? ""
                if change.local && !self.withWorld({ self.outboxRejected(change) }) && serverText != text {
                    found.append(TruthDiscrepancy(kind: .changeLost, chat: chat, ids: [], note: "draft \"\(text)\" set locally at \(change.clock), the server's \"\(serverText)\""))
                }
                // Drafts made elsewhere (decision 9): the newest change is another device's and the app was told it.
                if !change.local && self.world.shape.drafts && self.withWorld({ self.world.draftTold(chat) }) {
                    let appText = self.appDraft(chat)
                    if appText != serverText {
                        found.append(TruthDiscrepancy(kind: .draftWrong, chat: chat, ids: [], note: "draft \"\(serverText)\" set elsewhere at \(change.clock) and told, the app's \"\(appText)\""))
                    }
                }
            default:
                break
            }
        }
        // A local reorder that is the newest pinned change of all (no pin, unpin or reorder after it, here or elsewhere)
        // is the server's order as the pinned tag's three-way merge makes it (`mergedPinnedItemIds`): the reordered chats
        // keep their local order, and the server keeps the chats it pinned meanwhile (appended after them, another
        // device's pins the app may not have been told). A reordered chat may be missing from the server's list only when
        // the merge or a later change removes it: unpinned elsewhere as its newest pin change before the reorder (the
        // merge's remote removal, which the app may not have been told), archived later here or elsewhere (archiving
        // unpins), or archived on the server at the end (an archived chat is not pinned in the root list; its folder is
        // the archive check's).
        if let last = changes.last(where: { change in
            switch change.kind {
            case .pin, .reorder:
                return true
            default:
                return false
            }
        }), last.local, case let .reorder(order) = last.kind, !self.withWorld({ self.outboxRejected(last) }) {
            let mayBeRemoved: (TruthPeer) -> Bool = { chat in
                if server.archived.contains(chat) {
                    return true
                }
                let archivedLater = changes.contains { later in
                    if later.clock > last.clock, case .archive(chat, true) = later.kind {
                        return true
                    }
                    return false
                }
                if archivedLater {
                    return true
                }
                let newestPin = changes.last { earlier in
                    if earlier.clock < last.clock, case .pin(chat, _, _) = earlier.kind {
                        return true
                    }
                    return false
                }
                if let newestPin, !newestPin.local, case .pin(_, false, _) = newestPin.kind {
                    return true
                }
                return false
            }
            let expected = order.filter { server.pinned.contains($0) || !mayBeRemoved($0) }
            if server.pinned.filter({ order.contains($0) }) != expected {
                found.append(TruthDiscrepancy(kind: .changeLost, chat: nil, ids: [], note: "pinned reordered locally to \(order) at \(last.clock), the server's \(server.pinned)"))
            }
        }
        for change in changes where change.local {
            switch change.kind {
            case let .delete(chat, ids):
                let left = self.withWorld { ids.filter { self.world.message(chat, $0) != nil } }
                if !left.isEmpty && !self.withWorld({ self.outboxRejected(change) }) {
                    found.append(TruthDiscrepancy(kind: .changeLost, chat: chat, ids: left, note: "deleted locally at \(change.clock)"))
                }
            case let .clear(chat, maxId):
                let left = self.withWorld { self.world.existing(chat).filter { $0.id <= maxId }.map { $0.id } }
                if !left.isEmpty && !self.withWorld({ self.outboxRejected(change) }) {
                    found.append(TruthDiscrepancy(kind: .changeLost, chat: chat, ids: left, note: "cleared locally up to \(maxId) at \(change.clock)"))
                }
            default:
                break
            }
        }
        return found
    }

    // MARK: - Read state (M6a)

    /// The app reads `chat` up to a stored message, its newest two times in three: the app's own read
    /// (`_internal_applyMaxReadIndexInteractively`), which moves the local mark and queues the push the read-state manager
    /// sends; then the app settles. Nothing when the chat has no stored message.
    private func readLocally(_ chat: TruthPeer) {
        guard let stateManager = self.fixture.stateManager else {
            return
        }
        let peerId = chat.peerId
        let indices = self.fixture.transaction { transaction -> [MessageIndex] in
            var result: [MessageIndex] = []
            transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                result.append(message.index)
                return true
            })
            return result.sorted()
        } ?? []
        guard let newest = indices.last else {
            return
        }
        let index = self.readRandom.next() % 3 == 0 ? indices[Int(self.readRandom.next() % UInt64(indices.count))] : newest
        if !self.waitForEnd(_internal_applyMaxReadIndexInteractively(postbox: self.fixture.postbox, stateManager: stateManager, index: index)) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [index.id.id], note: "the local read did not end in \(self.fillTimeout) s"))
            return
        }
        self.settle(after: "read \(chat) locally")
    }

    /// The app's stored read marks of `chat` (the cloud namespace's incoming and outgoing), nil without a read state.
    private func appReadMarks(_ chat: TruthPeer) -> (inbox: Int32, outbox: Int32)? {
        let peerId = chat.peerId
        return self.fixture.transaction { transaction -> (Int32, Int32)? in
            guard let state = transaction.getCombinedPeerReadState(peerId)?.states.first(where: { $0.0 == Namespaces.Message.Cloud })?.1 else {
                return nil
            }
            if case let .idBased(maxIncomingReadId, maxOutgoingReadId, _, _, _) = state {
                return (maxIncomingReadId, maxOutgoingReadId)
            }
            return nil
        } ?? nil
    }

    /// Records each chat's stored read marks and reports one that went down since the last sample (both paths: Part 0's
    /// R-2/R-3 keep a local mark ahead of the server's on the old path too). A mark that went down over no message the
    /// server has that it reads (incoming for the inbox, outgoing for the outbox) is not reported: a server read state
    /// with nothing unread above its lower mark replaces the local one by design (`localReadMarkIsAheadOfServer` is false
    /// there, both paths; seed 4 of the core path: a read up to the account's own messages, killed before its push).
    private func sampleReadMarks(after what: String) {
        guard self.world.shape.readStates else {
            return
        }
        for chat in self.world.chats() {
            guard let marks = self.appReadMarks(chat) else {
                continue
            }
            if let last = self.storedReadMarks[chat] {
                let (unreadAgain, unseenAgain) = self.withWorld { () -> (Bool, Bool) in
                    let existing = self.world.existing(chat)
                    return (existing.contains { !$0.outgoing && $0.id > marks.inbox && $0.id <= last.inbox }, existing.contains { $0.outgoing && $0.id > marks.outbox && $0.id <= last.outbox })
                }
                if marks.inbox < last.inbox && unreadAgain {
                    self.problems.append(TruthDiscrepancy(kind: .readLowered, chat: chat, ids: [last.inbox, marks.inbox], note: "inbox, after \(what)"))
                }
                if marks.outbox < last.outbox && unseenAgain {
                    self.problems.append(TruthDiscrepancy(kind: .readLowered, chat: chat, ids: [last.outbox, marks.outbox], note: "outbox, after \(what)"))
                }
                self.storedReadMarks[chat] = (max(last.inbox, marks.inbox), max(last.outbox, marks.outbox))
            } else {
                self.storedReadMarks[chat] = marks
            }
        }
    }

    /// Whether the app has no read to push or validate left: no chat's read-state operation stored, no thread read
    /// queued.
    private func readStatesDrained() -> Bool {
        let peerIds = self.world.chats().map { $0.peerId }
        return (self.fixture.transaction { transaction -> Bool in
            for peerId in peerIds where transaction.getIncomingReadStateSynchronizationOperation(peerId) != nil {
                return false
            }
            let threads = transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []
            return threads.isEmpty
        }) ?? false
    }

    /// Each chat's read marks against the server's (M6a), once the app's reads have drained: the app's inbox mark is at
    /// or below the server's over the messages the server has (no local read lost), and at or past every read the app was told for sure (a difference, a
    /// dialog: `TruthWorld.deliveredReads`), as is its outbox mark; each forum topic's stored read mark at or below the
    /// server's over the topic's messages the server has.
    private func compareReadStates() -> [TruthDiscrepancy] {
        guard self.world.shape.readStates else {
            return []
        }
        var found: [TruthDiscrepancy] = []
        for chat in self.world.chats() {
            guard let app = self.appReadMarks(chat) else {
                continue
            }
            let (server, delivered, unreadBetween) = self.withWorld { () -> (TruthWorld.ReadMarks, TruthWorld.ReadMarks, Bool) in
                let server = self.world.marks(chat)
                return (server, self.world.deliveredReads[chat] ?? TruthWorld.ReadMarks(), self.world.existing(chat).contains { !$0.outgoing && $0.id > server.inbox && $0.id <= app.inbox })
            }
            // A local read above the server's mark is lost only over a message the server still has unread there: one of
            // messages since deleted or cleared reads nothing (flip seed 7: a read, then the chat's history cleared, the
            // push's validation finding no top message and ending).
            if app.inbox > server.inbox && unreadBetween {
                found.append(TruthDiscrepancy(kind: .readLost, chat: chat, ids: [app.inbox, server.inbox], note: "the app's inbox mark, the server's"))
            }
            if app.inbox < delivered.inbox {
                found.append(TruthDiscrepancy(kind: .readNotApplied, chat: chat, ids: [app.inbox, delivered.inbox], note: "inbox: the app's mark, the one it was told"))
            }
            if app.outbox < delivered.outbox {
                found.append(TruthDiscrepancy(kind: .readNotApplied, chat: chat, ids: [app.outbox, delivered.outbox], note: "outbox: the app's mark, the one it was told"))
            }
        }
        for forum in self.world.forums.map({ TruthPeer.channel($0) }) {
            let peerId = forum.peerId
            let stored = self.fixture.transaction { transaction -> [Int64: Int32] in
                var result: [Int64: Int32] = [:]
                for item in transaction.getMessageHistoryThreadIndex(peerId: peerId, limit: Int(Int32.max)) {
                    if let data = item.info.data.get(MessageHistoryThreadData.self) {
                        result[item.threadId] = data.maxIncomingReadId
                    }
                }
                return result
            } ?? [:]
            let (topics, messages) = self.withWorld { (self.world.topics(forum), self.world.existing(forum).map { (message: $0, topic: self.world.topicId(of: $0)) }) }
            for (threadId, read) in stored.sorted(by: { $0.key < $1.key }) {
                let topic = Int32(clamping: threadId)
                // As a chat's: a topic's local read above the server's is lost only over an incoming message of the topic
                // the server still has unread there. A mark over messages since deleted reads nothing (owner, flip seed 7:
                // "this case loses nothing either way, so we should just prefer correctness"; truth seeds core and old
                // small 243, old small 206: the app read a topic up to a message the server had already deleted, the
                // push then reading the server's topic only up to its last message left).
                if let server = topics.first(where: { $0.id == topic }), read > server.read, messages.contains(where: { $0.topic == topic && !$0.message.outgoing && $0.message.id > server.read && $0.message.id <= read }) {
                    found.append(TruthDiscrepancy(kind: .readLost, chat: forum, ids: [topic, read, server.read], note: "topic: its id, the app's mark, the server's"))
                }
            }
        }
        return found
    }

    // MARK: - Topic lists (M5c)

    /// The list's stored boundary (`StoredPeerThreadCombinedState.validIndexBoundary`): nil from the top, message 1
    /// complete.
    private func topicListBoundary(_ list: TruthPeer) -> StoredPeerThreadCombinedState.Index? {
        let peerId = list.peerId
        return self.fixture.transaction { transaction in
            return transaction.getPeerThreadCombinedState(peerId: peerId)?.validIndexBoundary
        } ?? nil
    }

    /// The list's view opened, as a forum's topic list or the saved messages' list holds it, until its boundary is
    /// complete (the running `managedForumTopicListHoles` fills its hole, page after page; on the core path through the
    /// topic lists' machine), then closed; the app settles. A sweep that started from the top (no boundary) and completed
    /// is recorded for `compareTopicLists`. Nothing when the list is complete already.
    private func openTopicList(_ list: TruthPeer) {
        let before = self.topicListBoundary(list)
        if before?.messageId == 1 {
            return
        }
        let startedAt = self.withWorld { self.world.topicListEventCount }
        // A monoforum's list is a saved-messages index, as the app's (`TelegramEngineMessages`) opens it.
        let key: PostboxViewKey = self.world.listsSavedDialogs(list) ? .savedMessagesIndex(peerId: list.peerId) : .messageHistoryThreadIndex(id: list.peerId, summaryComponents: ChatListEntrySummaryComponents())
        let view = self.fixture.postbox.combinedView(keys: [key]).start()
        let completed = self.waitUntil {
            self.server.flush()
            return self.topicListBoundary(list)?.messageId == 1
        }
        view.dispose()
        if !completed {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: list, ids: [], note: "the topic list stayed incomplete for \(self.fillTimeout) s, boundary \(String(describing: self.topicListBoundary(list)))"))
            return
        }
        if before == nil {
            self.completedTopSweep[list] = max(self.completedTopSweep[list] ?? 0, startedAt)
        }
        self.settle(after: "open topic list \(list)")
    }

    /// Records each forum topic's stored read id, and reports one that went down since the last sample (only on the core
    /// path, `judgesCoreTopicLists`).
    private func sampleTopicReads(after what: String) {
        guard self.judgesCoreTopicLists, !self.world.forums.isEmpty else {
            return
        }
        for forum in self.world.forums.map({ TruthPeer.channel($0) }) {
            let peerId = forum.peerId
            let reads = self.fixture.transaction { transaction -> [Int64: Int32] in
                var result: [Int64: Int32] = [:]
                for item in transaction.getMessageHistoryThreadIndex(peerId: peerId, limit: Int(Int32.max)) {
                    if let data = item.info.data.get(MessageHistoryThreadData.self) {
                        result[item.threadId] = data.maxIncomingReadId
                    }
                }
                return result
            } ?? [:]
            for (threadId, read) in reads {
                if let last = self.storedTopicReads[forum]?[threadId], read < last {
                    self.problems.append(TruthDiscrepancy(kind: .topicReadLowered, chat: forum, ids: [Int32(clamping: threadId), last, read], note: "after \(what)"))
                }
                self.storedTopicReads[forum, default: [:]][threadId] = max(read, self.storedTopicReads[forum]?[threadId] ?? read)
            }
        }
    }

    /// The megagroup's thread opened (M5b): the opener's fill of its newest replies, through the machine on the core path
    /// (`fillOpenerHole`, occupied when the thread has replies) and `fetchMessageHistoryHole` on the old path; then the
    /// app settles. `compare` judges the thread at the end (`compareThreadsAndTags`).
    private func openThread(_ chat: TruthPeer) {
        guard let top = self.withWorld({ self.world.threadTops[chat] }) else {
            return
        }
        let peerId = chat.peerId
        let direction: MessageHistoryViewRelativeHoleDirection = .range(start: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1), end: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1))
        let fill: Signal<Void, NoError>
        if let stateManager = self.fixture.stateManager, stateManager.usesLeanSyncCore {
            let occupied = self.withWorld { !self.world.replies(chat, top: top).isEmpty }
            let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: Int64(top))), direction: direction, space: .everywhere, count: 40, userId: nil)
            fill = stateManager.fillOpenerHole(entry, occupied: occupied) |> map { _ in Void() }
        } else {
            fill = fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: peerId, threadId: Int64(top)), namespace: Namespaces.Message.Cloud, direction: direction, space: .everywhere, count: 40) |> map { _ in Void() }
        }
        if !self.waitForEnd(fill) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "the thread's fill produced nothing in \(self.fillTimeout) s"))
            return
        }
        self.settle(after: "open thread \(chat)")
        self.openedThreads.insert(chat)
    }

    /// The channel's pinned list opened (M5b): the shared-media list's fill of the newest pinned messages, through the
    /// machine on the core path (`fillSparseHole`) and `fetchMessageHistoryHole` on the old path; then the app settles.
    /// `compare` judges the list at the end (`compareThreadsAndTags`).
    private func openPinned(_ chat: TruthPeer) {
        let peerId = chat.peerId
        let direction: MessageHistoryViewRelativeHoleDirection = .range(start: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32.max - 1), end: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1))
        let fill: Signal<Void, NoError>
        if let stateManager = self.fixture.stateManager, stateManager.usesLeanSyncCore {
            if let ended = self.pinnedFillEnded[chat], Date().timeIntervalSince(ended) < 20.0 {
                // The entry is paused: the list shows what is stored, as a real view does, and the driver does not sit
                // out the pause (owner, 2026-11-04: "Don't wait a paused open (Recommended)"; it was about half of a core
                // session's time). The old path's driver fetches directly, never paused. `compare` judges the list
                // outside the tag's holes, which a skipped fill leaves.
                self.log.append("open pinned \(chat): paused, shows what is stored")
                self.settle(after: "open pinned \(chat)")
                self.openedPinned.insert(chat)
                return
            }
            let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: direction, space: .tag(.pinned), count: 100, userId: nil)
            fill = stateManager.fillSparseHole(entry) |> map { _ in Void() }
        } else {
            fill = fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: peerId, threadId: nil), namespace: Namespaces.Message.Cloud, direction: direction, space: .tag(.pinned), count: 100) |> map { _ in Void() }
        }
        if !self.waitForEnd(fill) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "the pinned list's fill produced nothing in \(self.fillTimeout) s"))
            return
        }
        if self.fixture.stateManager?.usesLeanSyncCore == true {
            self.pinnedFillEnded[chat] = Date()
        }
        self.settle(after: "open pinned \(chat)")
        self.openedPinned.insert(chat)
    }

    /// The notification extension wakes for a push (`NotificationService`): a manager of its own, on a Postbox of its own
    /// over the app's database (another process: its records of recent deletions and edits are not the app's) and the
    /// same server, never `reset()` (no update sink, no queue), polls the difference again until it answers done, within
    /// a 10 s budget, then goes away. The app is not told: it finds the state moved at its next commit (rejected, then
    /// a poll) or read.
    private func extensionPoll(variant: LeanSyncCoreVariant) {
        let onCore = variant != .old
        self.extensionPolls += 1
        let before = self.fixture.accountState()?.state
        var ended = false
        self.fixture.withAnotherProcessesPostbox { postbox in
            let manager = AccountStateManager(
                accountPeerId: StateSyncFixture.accountPeerId,
                accountManager: self.fixture.accountManager,
                postbox: postbox,
                network: self.network,
                callSessionManager: nil,
                shouldKeepOnlinePresence: .single(false),
                peerInputActivityManager: nil,
                auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(),
                ignoresShortSentMessages: true,
                gapWaitTimeout: StateSyncFixture.gapWaitTimeout,
                syncCoreVariant: variant
            )
            enum ControlError {
                case restart
            }
            let mark = self.stallMark()
            let done = DispatchSemaphore(value: 0)
            let poll = (manager.standalonePollDifference()
            |> castError(ControlError.self)
            |> mapToSignal { result -> Signal<Never, ControlError> in
                return result ? .complete() : .fail(.restart)
            }
            |> restartIfError).start(completed: {
                done.signal()
            })
            ended = done.wait(timeout: .now() + 10.0) == .success
            if !ended {
                self.noteStall("extension poll", since: mark)
            }
            self.noteWait("extension", since: mark)
            poll.dispose()
        }
        let after = self.fixture.accountState()?.state
        if after != before {
            self.extensionWrites += 1
        }
        self.log.append("extension (\(onCore ? "core" : "old path")): \(ended ? "done" : "budget ran out"), pts \(before?.pts ?? -1) -> \(after?.pts ?? -1)")
        // Nothing the extension asks for is ever held here (holds are a fill's requests), so its poll always gets its
        // answers: one that does not end within the budget waits on its own core (the M2b review's I2), which the
        // store alone would not show.
        if !ended {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "the notification extension's poll (\(onCore ? "core" : "old path")) did not end within its 10 s budget"))
        }
    }

    /// Starts a fill of `chat`'s newest hole whose next `name` request is held, and returns once that request is held
    /// or the fill ended without sending it (nothing to confirm, say).
    private func startHeldFill(_ chat: TruthPeer, holding name: String) {
        guard self.isRunning, self.heldFill == nil, let direction = self.newestHoleDirection(chat) else {
            return
        }
        self.withWorld {
            self.holdNext = name
        }
        let recorder = self.fixture.observe(self.historyFill(chat, direction: direction, count: 100, preload: false) |> map { _ in true })
        self.heldFill = recorder
        let deadline = Date().addingTimeInterval(10.0)
        while Date() < deadline && !self.server.heldNames.contains(name) && recorder.values.isEmpty {
            Thread.sleep(forTimeInterval: 0.005)
        }
        self.withWorld {
            if self.holdNext == name {
                self.holdNext = nil
            }
        }
    }

    /// Answers the held request with what it was answered when it arrived and waits for its fill to end.
    private func releaseHeld() {
        guard let recorder = self.heldFill else {
            return
        }
        let held = self.withWorld { () -> (name: String, answer: ScriptedAnswer)? in
            let held = self.heldAnswer
            self.heldAnswer = nil
            return held
        }
        if let held {
            let _ = self.server.release(held.name, with: held.answer)
        }
        let _ = recorder.wait(timeout: 30.0, until: { !$0.isEmpty })
        self.heldFill = nil
        self.fixture.stateManager?.showHistoryHoles(Set(), pendingReferences: nil)
        self.settle(after: "releaseHeld")
    }

    /// Applies a world event; while the app runs, its push waits for `deliverPushes`.
    /// `lost`: the event's push is never sent (a missed update, M6a's reads elsewhere).
    func worldEvent(lost: Bool = false, _ f: (TruthWorld) -> TruthLogEntry?) {
        var made: TruthEvent?
        let pushed: (Api.Updates, Int64?, Int32, TruthEvent)? = self.withWorld {
            guard let entry = f(self.world) else {
                return nil
            }
            made = entry.event
            // A channel the account has left is not pushed its posts (they are in the channel's log for its rejoin).
            if let channelId = entry.channelId, self.world.leftChannels.contains(channelId) {
                return nil
            }
            if lost {
                return nil
            }
            return (truthPush(entry, world: self.world), entry.channelId, entry.pts, entry.event)
        }
        if let pushed, self.isRunning {
            self.pendingPushes.append((pushed.0, pushed.1, pushed.2, pushed.3))
        }
        if let made {
            self.noteUnattributedCounterEvent(made)
            self.noteCounterEventOverPendingCopy(made)
        }
    }

    /// A counter event (a reaction, a vote, a read of contents) about a message whose own push (its new message or edit,
    /// made before the event) is still undelivered: a difference can carry the event to the app first, and the message's
    /// older copy stored after it takes back what the event told (a stale push, as the Lean world excuses it). The
    /// counters judgment skips the chat (`reorderedCounterChats`).
    private func noteCounterEventOverPendingCopy(_ event: TruthEvent) {
        let chat: TruthPeer
        let ids: [Int32]
        switch event {
        case let .reaction(reacted, id), let .pollVote(reacted, id):
            chat = reacted
            ids = [id]
        case let .readContents(read, _, readIds):
            chat = read
            ids = readIds
        default:
            return
        }
        let pendingCopy = self.pendingPushes.contains { push in
            switch push.event {
            case let .newMessage(message)?, let .edit(message)?:
                return message.chat == chat && ids.contains(message.id)
            default:
                return false
            }
        }
        if pendingCopy {
            self.reorderedCounterChats.insert(chat)
        }
    }

    /// The counters judgment's excuse for the owner's ruling ("Keep dropping; excuse it", 2026-11-13): a delete or a read
    /// of contents by global id (a private chat's or basic group's) of a message the app has not stored names no chat,
    /// so the app cannot take it out of its keys; the chat is not judged before the final confirmation.
    private var unattributedCounterChats = Set<TruthPeer>()
    /// The chats of pushes a swap fault reordered (`deliverPushes`), which the counters judgment skips.
    private var reorderedCounterChats = Set<TruthPeer>()
    private func noteUnattributedCounterEvent(_ event: TruthEvent) {
        let chat: TruthPeer
        let ids: [Int32]
        switch event {
        case let .delete(deleted, deletedIds):
            chat = deleted
            ids = deletedIds
        case let .readContents(read, _, readIds):
            chat = read
            ids = readIds
        default:
            return
        }
        if chat.isChannel {
            return
        }
        let stored = Set(self.storedMessageIds(chat))
        if ids.contains(where: { !stored.contains($0) }) {
            self.unattributedCounterChats.insert(chat)
        }
    }

    private func deliverPushes() {
        guard self.isRunning else {
            return
        }
        let pushes = self.pendingPushes
        self.pendingPushes = []
        var faults = self.pushFaults
        self.pushFaults = []
        let send: ((updates: Api.Updates, channelId: Int64?, pts: Int32, event: TruthEvent?)) -> Void = { push in
            if let channelId = push.channelId {
                self.withWorld {
                    self.world.deliveredChannelPts[channelId] = max(self.world.deliveredChannelPts[channelId] ?? 0, push.pts)
                }
            }
            // A read's push is not a read the app is told for sure (M6a): one arriving while the app waits out an account
            // pts gap is dropped (the open Q5, both paths), and a channel's or topic's read is in no difference. The marks
            // the oracle holds the app to are the differences' and the dialogs' (`TruthWorld.deliveredReads`).
            // The outbox's pinned order and drafts made elsewhere (M6b) have no pts, and their push is not a change the app
            // is told for sure either (one arriving while the app waits out an account pts gap is dropped, the open Q5,
            // as a read's push): only a `getPinnedDialogs` answer tells the pinned order. A stale order pushed after the
            // answer makes it untold again.
            if case let .pinnedOrder(order)? = push.event {
                self.withWorld {
                    if order != self.world.pinned {
                        self.pinnedUntold = true
                    } else if self.world.shape.differenceCarries {
                        // Sequenced, a delivered push is told for sure: one dropped in the account's gap wait leaves a seq
                        // gap whose difference carries it (the owner's Q5 answer).
                        self.pinnedUntold = false
                    }
                }
            }
            if case let .savedPinnedOrder(order)? = push.event, self.world.shape.differenceCarries {
                // Pinned saved chats (decision 7): a delivered sequenced push of the order as it is now tells it.
                self.withWorld {
                    if order == self.world.savedPinned {
                        self.world.savedPinnedToldVersion = self.world.savedPinnedVersion
                        self.savedPinnedToldClock = self.outboxClock
                    }
                }
            }
            if self.world.shape.differenceCarries {
                // Drafts and channels' reads likewise (decision 9 with the owner's Q5 answer).
                self.withWorld {
                    switch push.event {
                    case let .draft(chat, text)?:
                        self.world.noteDeliveredDraft(chat, text: text)
                    case let .read(chat, outbox, maxId)? where chat.isChannel:
                        self.world.noteDeliveredRead(chat, inbox: outbox ? nil : maxId, outbox: outbox ? maxId : nil)
                    default:
                        break
                    }
                }
            }
            // Stories (decision 5): a story's own post push, delivered after an answer said it was missing (its delete
            // push lost), is a later word the app cannot order against the answer, as a story has no version (old 262;
            // owner, 2026-11-05: "Drop from list (Recommended)", the late push excused): the answer is no longer the
            // newest the app was told.
            if case let .story(key, deleted: false)? = push.event {
                self.withWorld {
                    if let verdict = self.storyVerdicts[key], !verdict.live {
                        self.storyVerdicts[key] = (verdict.live, true)
                    }
                }
            }
            // Chat folders (decision 4): a push is not a change the app is told for sure either (Q5); a stale one, pushed
            // after a `getDialogFilters` answer, makes the folders untold again.
            if case let .chatFolders(folders)? = push.event {
                self.withWorld {
                    switch folders {
                    case let .folder(id, folder):
                        if self.world.chatFolders.first(where: { $0.id == id }) != folder {
                            self.foldersUntold = true
                        }
                    case let .order(order):
                        if self.world.chatFolders.map({ $0.id }) != order {
                            self.foldersUntold = true
                        }
                    case .changed:
                        break
                    }
                }
            }
            // The refresh machine's entries (launch sync time, Part 4a): a delivered push makes its entry due, owing the
            // server's version as it is now.
            if case let .refresh(entry)? = push.event {
                self.refreshCounts.delivered += 1
                self.oweRefresh(entry)
            }
            self.server.push(push.updates)
        }
        var index = 0
        while index < pushes.count {
            let fault = faults.isEmpty ? nil : faults.removeFirst()
            switch fault {
            case .drop:
                if case .refresh? = pushes[index].event {
                    // A pts-less push lost is a lost session: the server's session reset follows the delivery.
                    self.refreshPushDropped = true
                    self.refreshCounts.dropped += 1
                }
                index += 1
            case .duplicate:
                send(pushes[index])
                send(pushes[index])
                index += 1
            case .swap where index + 1 < pushes.count:
                send(pushes[index + 1])
                send(pushes[index])
                // The later push applied first, the earlier one's content is older than its id's latest event (a new
                // message's copy from before a reaction): the counters judgment skips both chats, as the Lean world
                // excuses a stale push.
                for event in [pushes[index].event, pushes[index + 1].event] {
                    if let chat = truthEventChat(event) {
                        self.reorderedCounterChats.insert(chat)
                    }
                }
                index += 2
            default:
                send(pushes[index])
                index += 1
            }
        }
        if self.refreshPushDropped {
            // The requests the server still holds stay valid in the new session, as an engine lists its pending ones. The
            // reset reaches the core's host whatever the account machine does with the pushes, so what it owes is never
            // excused.
            self.refreshPushDropped = false
            self.oweRefreshAtSessionReset()
            self.server.pushSessionReset(pending: self.server.heldNames)
        }
        self.settle(after: "deliverPushes")
        self.judgeRefresh(after: "deliverPushes")
    }

    // MARK: - The refresh machine's entries (launch sync time, Part 4a)

    /// Whether the running app runs the refresh machine the session scripts: a core-path app in a shape with the entries
    /// (`launch()` hands it the executors' environment).
    private var refreshRuns: Bool {
        return self.isRunning && self.world.shape.refresh && self.fixture.stateManager?.usesLeanSyncCore == true
    }

    /// A trigger of `entry` the running app gets: it owes the server's version now.
    private func oweRefresh(_ entry: TruthRefreshEntry) {
        guard self.refreshRuns else {
            return
        }
        self.withWorld {
            self.refreshOwed[entry] = self.world.refreshVersion(entry)
        }
    }

    /// A session reset (or `updatesTooLong`) the running app gets: the push-signalled entry (the attach-menu bots) is due.
    /// The app configuration has no reset trigger: a lost `updateConfig` owes nothing until the next launch.
    private func oweRefreshAtSessionReset() {
        if self.refreshRuns {
            self.refreshCounts.resets += 1
        }
        self.oweRefresh(.attachMenuBots)
    }

    /// The session's refresh line (a shape with the refresh entries only): what `refreshCounts` counts and the refresh
    /// requests the app sent, so a run shows how often each trigger came.
    var refreshSummary: String? {
        guard self.world.shape.refresh else {
            return nil
        }
        let names = ["messages.getAvailableReactions", "messages.getAttachMenuBots", "help.getAppConfig", "contacts.getTopPeers"]
        let requests = self.server.requestNames.filter { names.contains($0) }.count
        let counts = self.refreshCounts
        return "changes=\(counts.changes) delivered=\(counts.delivered) dropped=\(counts.dropped) resets=\(counts.resets) requests=\(requests)"
    }

    /// Each entry's stored copy's version: the available reactions' and the app configuration's hash, the cached
    /// attach-menu bots' hash (the item cache entry `cachedAttachMenuBots` reads); 0 for none. The recent inline bots keep
    /// no version.
    func storedRefreshVersions() -> [TruthRefreshEntry: Int64] {
        return self.fixture.transaction { transaction -> [TruthRefreshEntry: Int64] in
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: 0)
            let bots = transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.attachMenuBots, key: key))?.get(AttachMenuBots.self)
            return [
                .availableReactions: Int64(_internal_cachedAvailableReactions(transaction: transaction)?.hash ?? 0),
                .attachMenuBots: bots?.hash ?? 0,
                .appConfiguration: Int64(currentAppConfiguration(transaction: transaction).hash)
            ]
        } ?? [:]
    }

    /// The refresh judgment, with the running app at rest: each entry's stored copy is at least the version its latest
    /// trigger owed (`refreshOwed`). A refresh still on its way is waited for, at most 15 s: past the priority machine's
    /// 10 s cap (`SyncCoreHost.priorityCapMillis`), which bounds how long a catch-up holds it, and while a request is held
    /// the settle does not wait for the core's work. Each stale copy is reported once.
    ///
    /// A refresh push delivered while the account waits out a pts gap is dropped with its group (Q5), but the host reads
    /// the refresh triggers from every group it receives before that (`syncCoreRefreshTriggers`): no delivered push is
    /// excused.
    func judgeRefresh(after what: String) {
        guard self.refreshRuns else {
            return
        }
        let owed = self.withWorld { self.refreshOwed }
        let judged: [TruthRefreshEntry] = [.availableReactions, .attachMenuBots, .appConfiguration]
        let behind = { (stored: [TruthRefreshEntry: Int64], owed: [TruthRefreshEntry: Int32]) -> [TruthRefreshEntry] in
            return judged.filter { entry in
                guard let version = owed[entry] else {
                    return false
                }
                return (stored[entry] ?? 0) < Int64(version)
            }
        }
        var stored = self.storedRefreshVersions()
        let deadline = Date().addingTimeInterval(15.0)
        while !behind(stored, owed).isEmpty && Date() < deadline {
            usleep(10_000)
            self.server.flush()
            stored = self.storedRefreshVersions()
        }
        for entry in behind(stored, owed) {
            let version = owed[entry] ?? 0
            let key = "\(entry.rawValue) \(version)"
            if self.reportedRefresh.insert(key).inserted {
                let server = self.withWorld { self.world.refreshVersion(entry) }
                self.problems.append(TruthDiscrepancy(kind: .refreshStale, chat: nil, ids: [Int32(truncatingIfNeeded: stored[entry] ?? 0), version], note: "\(entry.rawValue) after \(what) in \(self.currentStep): stored \(stored[entry] ?? 0), owed \(version), server \(server)"))
            }
        }
    }

    /// The app is killed: its manager goes, and with it its update sink, so nothing reaches it until `launch`. A held
    /// request is answered first (a fill in flight is not left behind).
    func kill() {
        self.closeViews()
        self.releaseHeld()
        self.settle(after: "kill")
        self.judgeRefresh(after: "kill")
        self.refreshPushDropped = false
        self.server.dropUpdateSinks()
        self.topicListHoles?.dispose()
        self.topicListHoles = nil
        self.fixture.releaseStateManager()
        self.pendingPushes = []
        self.watchedChannels = []
        self.isRunning = false
    }

    /// The app starts: a new manager, `reset()` (the launch getDifference), to rest; then the chat list on screen fills
    /// its first hole.
    private func launch() {
        let variant: LeanSyncCoreVariant
        if let flipVariants = self.flipVariants {
            variant = flipVariants[self.launchCount % flipVariants.count]
        } else {
            let flipped = self.flipsImplementation && self.launchCount % 2 == 1
            let onCore = flipped ? !StateSyncFixture.useLeanSyncCore : StateSyncFixture.useLeanSyncCore
            variant = onCore ? StateSyncFixture.coreVariant : .old
        }
        self.launchCount += 1
        self.launchVariant = variant
        let stateManager = self.fixture.makeStateManager(network: self.network, variant: variant)
        // A new core: no entry is paused.
        self.pinnedFillEnded = [:]
        if self.world.shape.refresh && stateManager.usesLeanSyncCore {
            // As `AccountTaskManager` hands it over in the main app (launch sync time, Part 4a): the refresh machine's
            // executors, transcription models off as in every test (`updateConfig` reaches the refresh machine where the host
            // receives it). The launch makes every entry due: it owes each the server's version now.
            stateManager.setRefreshEnvironment(SyncCoreRefreshEnvironment(appConfigurationConfirmed: nil, transcriptionModelsEnabled: false, entries: refreshPartFourAEntries))
            self.withWorld {
                for entry in TruthRefreshEntry.allCases {
                    self.refreshOwed[entry] = self.world.refreshVersion(entry)
                }
            }
        }
        stateManager.reset()
        if !self.world.topicLists.isEmpty || self.world.shape.readStates || self.world.shape.outbox || self.world.shape.folders || self.world.shape.stickers || self.world.shape.counters {
            let services = DisposableSet()
            if !self.world.topicLists.isEmpty {
                // As `managedServiceViews` runs them: the topic lists' holes, and the retries of thread infos a push, a
                // fill or a page could not get.
                services.add(managedForumTopicListHoles(network: self.network, postbox: self.fixture.postbox, accountPeerId: StateSyncFixture.accountPeerId, stateManager: stateManager).start())
                if !stateManager.usesLeanSyncCore {
                    // On the core path the reference follow-ups' machine fetches them (M7b, A8).
                    services.add(managedForumThreadInfoRetries(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network).start())
                }
            }
            if self.world.shape.readStates {
                // As `AccountTaskManager` runs them (M6a): the read-state manager (on the core path it feeds the core's
                // read-state machine) and the thread reads' pushes.
                services.add(managedSynchronizePeerReadStates(network: self.network, postbox: self.fixture.postbox, stateManager: stateManager).start())
                services.add(managedThreadReadPushes(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
            }
            if self.world.shape.outbox {
                // As `AccountTaskManager` (pinned chats, grouped peers) and `Account` in the main app (drafts, deletions)
                // run them (M6b): on the core path each feeds the outbox machine.
                services.add(managedSynchronizePinnedChatsOperations(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: stateManager, tag: OperationLogTags.SynchronizePinnedChats).start())
                services.add(managedSynchronizeGroupedPeersOperations(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
                services.add(managedSynchronizeChatInputStateOperations(postbox: self.fixture.postbox, network: self.network, messageMediaPreuploadManager: MessageMediaPreuploadManager(), auxiliaryMethods: StateSyncFixture.makeAuxiliaryMethods(), stateManager: stateManager).start())
                services.add(managedCloudChatRemoveMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
            }
            if self.world.shape.pinnedSaved {
                // As `AccountTaskManager` runs it (decision 7): the pinned saved chats' sync; on the core path its entries
                // feed the outbox machine (`.pinnedSavedChats`).
                services.add(managedSynchronizePinnedChatsOperations(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: stateManager, tag: OperationLogTags.SynchronizePinnedSavedChats).start())
            }
            if self.world.shape.stickers {
                // As `AccountTaskManager` runs them (decision 6): each kind's installed sets' sync (masks too, never
                // installed), each asked at launch as `manageStickerPacks` queues it; on the core path their entries feed
                // the outbox machine.
                self.fixture.transaction { transaction -> Void in
                    for namespace in [SynchronizeInstalledStickerPacksOperationNamespace.stickers, .masks, .emoji] {
                        addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace, content: .sync, noDelay: false)
                    }
                }
                for namespace in [SynchronizeInstalledStickerPacksOperationNamespace.stickers, .masks, .emoji] {
                    services.add(managedSynchronizeInstalledStickerPacksOperations(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager, namespace: namespace).start())
                }
            }
            if self.world.shape.counters {
                // As `AccountTaskManager` runs them (plan 2b): the reads of contents made here and the read-alls.
                services.add(managedConsumePersonalMessagesActions(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
                services.add(managedReadReactionOrPollVoteActions(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
                services.add(managedSynchronizeMarkAllUnseenPersonalMessagesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
                services.add(managedSynchronizeMarkAllUnseenReactionsOperations(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
                services.add(managedSynchronizeMarkAllUnseenPollVotesOperations(postbox: self.fixture.postbox, network: self.network, stateManager: stateManager).start())
            }
            if self.world.shape.folders {
                // As `AccountTaskManager` runs it (decision 4): the folders' sync, asked once at launch; on the core path its
                // entries feed the outbox machine (`.chatListFilters`).
                services.add(managedChatListFilters(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: stateManager).start())
            }
            self.topicListHoles = services
        }
        self.isRunning = true
        self.settle(after: "launch")
        self.fillChatListHoles(limit: 1)
    }

    /// Fills a chat list's holes (the root list's, or the archive's) from the newest, as the chat list fills them while
    /// it is shown and scrolled (`ManagedChatListHoles`): at most `limit` fills. On the old path a fill is
    /// `fetchChatListHole`; on the core path the hole is shown to the chat-list machine (`showChatListHoles`) until the
    /// store no longer has it, then no longer shown (M4). False when a hole is left; a fill that produces nothing in
    /// `fillTimeout` seconds is no convergence.
    @discardableResult
    func fillChatListHoles(limit: Int, groupId: PeerGroupId = .root) -> Bool {
        for _ in 0 ..< limit {
            let hole = self.fixture.transaction { transaction -> ChatListHole? in
                return transaction.allChatListHoles(groupId: groupId).max(by: { $0.index < $1.index })
            } ?? nil
            guard let hole else {
                return true
            }
            let filled: Bool
            if let stateManager = self.fixture.stateManager, stateManager.usesLeanSyncCore {
                stateManager.showChatListHoles([ChatListHolesEntry(groupId: groupId, hole: hole)])
                filled = self.waitUntil {
                    return !((self.fixture.transaction { transaction -> Bool in
                        return transaction.allChatListHoles(groupId: groupId).contains(hole)
                    }) ?? true)
                }
                stateManager.showChatListHoles([])
            } else {
                filled = self.waitForEnd(fetchChatListHole(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, groupId: groupId, hole: hole))
            }
            if !filled {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "a chat-list fill of \(groupId) \(hole.index) produced nothing in \(self.fillTimeout) s"))
                return false
            }
            self.settle(after: "chat list fill")
        }
        return (self.fixture.transaction { transaction -> Bool in
            return transaction.allChatListHoles(groupId: groupId).isEmpty
        }) ?? false
    }

    /// Polls `condition` every 10 ms, at most `fillTimeout` seconds; false when it never held.
    private func waitUntil(_ condition: () -> Bool) -> Bool {
        let mark = self.stallMark()
        let deadline = Date().addingTimeInterval(self.fillTimeout)
        while !condition() {
            if Date() > deadline {
                self.noteStall("waitUntil", since: mark)
                self.noteWait("until", since: mark)
                return false
            }
            usleep(10_000)
        }
        self.noteWait("until", since: mark)
        return true
    }

    /// Where a wait started: the server's clock and its request count (`noteStall`).
    func stallMark() -> (at: Double, requests: Int) {
        return (self.server.now, self.server.requests.count)
    }

    /// The longest wait of each kind in this session, in seconds (`TRUTH waits`: how close the session came to its
    /// timeouts, which a passing seed would not otherwise show).
    private(set) var longestWaits: [String: Double] = [:]

    func noteWait(_ kind: String, since mark: (at: Double, requests: Int)) {
        let waited = self.server.now - mark.at
        if waited > (self.longestWaits[kind] ?? 0) {
            self.longestWaits[kind] = waited
        }
    }

    var waitsSummary: String {
        return self.longestWaits.keys.sorted().map { "\($0)=\(String(format: "%.2f", self.longestWaits[$0] ?? 0))" }.joined(separator: " ")
    }

    /// The timing failures (the owner, 2026-11-06: "Let's resolve ... Timing failures"): what a wait that timed out
    /// saw, in the session's log: how long a trivial Postbox transaction takes now (a queue blocked by another
    /// transaction, against a Mac that is only slow), the requests sent since the wait began (sent and answered, in
    /// seconds from its start; "-" unanswered) and the load average.
    func noteStall(_ what: String, since mark: (at: Double, requests: Int)) {
        let probeStart = self.server.now
        let probed = DispatchSemaphore(value: 0)
        let probe = self.fixture.postbox.transaction { _ -> Void in
        }.start(completed: {
            probed.signal()
        })
        let probeEnded = probed.wait(timeout: .now() + 10.0) == .success
        probe.dispose()
        let probeTime = self.server.now - probeStart
        let format: (Double) -> String = { String(format: "%.1f", $0) }
        let requests = self.server.requests.dropFirst(mark.requests).suffix(16).map { request -> String in
            return "#\(request.index) \(request.name) +\(format(request.sentAt - mark.at))/\(request.answeredAt.map { format($0 - mark.at) } ?? "-")"
        }
        var load: [Double] = [0, 0, 0]
        getloadavg(&load, 3)
        self.log.append("stall (\(what), \(format(self.server.now - mark.at)) s): postbox probe \(probeEnded ? format(probeTime) + " s" : "blocked > 10 s"), load \(load.map(format).joined(separator: "/")), requests since: \(requests.isEmpty ? "none" : requests.joined(separator: ", "))")
    }

    /// Waits for `signal`'s first value or its end, at most `fillTimeout` seconds; false when it timed out. Not
    /// `fixture.wait`, which fails the test outright: a stall is reported with the session's seed.
    func waitForEnd<T>(_ signal: Signal<T, NoError>) -> Bool {
        let mark = self.stallMark()
        let ended = DispatchSemaphore(value: 0)
        let disposable = (signal |> take(1)).start(next: { _ in
            ended.signal()
        }, completed: {
            ended.signal()
        })
        let timedOut = ended.wait(timeout: .now() + self.fillTimeout) == .timedOut
        if timedOut {
            self.noteStall("waitForEnd", since: mark)
        }
        self.noteWait("end", since: mark)
        disposable.dispose()
        return !timedOut
    }

    /// Opens `chat` at a random message the app has not loaded, as a reply or a search result opens it: the view asks
    /// an around-anchor fill (`.aroundId`). Nothing when every message is loaded.
    private func openAtRandomMessage(_ chat: TruthPeer) {
        let holes = self.fixture.holes(peerId: chat.peerId)
        let candidates = self.withWorld { self.world.existing(chat).map { $0.id } }.filter { holes.contains(Int($0)) }
        guard !candidates.isEmpty else {
            return
        }
        let target = candidates[Int(self.random.next() % UInt64(candidates.count))]
        self.fill(chat, direction: .aroundId(MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: target)))
        self.settle(after: "open \(chat) at \(target)")
    }

    /// Scrolls `chat` up past its loaded messages: a fill of the highest hole below a loaded message, downward to 1,
    /// as a view asks for the hole below its anchor. Nothing when no hole is below a loaded message.
    private func scrollOlder(_ chat: TruthPeer) {
        let holes = self.fixture.holes(peerId: chat.peerId)
        guard let newestLoaded = self.storedIds(chat).max(), let hole = holes.rangeView.last(where: { $0.upperBound - 1 < Int(newestLoaded) }) else {
            return
        }
        let start = MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: Int32(hole.upperBound - 1))
        self.fill(chat, direction: .range(start: start, end: MessageId(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, id: 1)))
        self.settle(after: "scroll \(chat) older")
    }

    /// The ids of `chat`'s stored messages.
    private func storedIds(_ chat: TruthPeer) -> [Int32] {
        let peerId = chat.peerId
        return self.fixture.transaction { transaction -> [Int32] in
            var result: [Int32] = []
            transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                result.append(message.id.id)
                return true
            })
            return result
        } ?? []
    }

    /// What opening a chat starts: a channel's first poll, and one fill of the chat's newest hole.
    private func open(_ chat: TruthPeer) {
        if case let .channel(channelId) = chat {
            self.pollChannel(channelId)
        }
        self.fillNewestHole(chat)
        self.settle(after: "open \(chat)")
    }

    /// One poll of an open channel, to rest: `pollChannelOnce` on the old path; on the core path the open itself
    /// (`channelOpened`: a sighting and a poll by the channel machine, which continues a partial difference itself).
    /// `converging`: a failed request's retry waits on the channel machine's backoff timer, so the settle waits for
    /// timers too; only `converge` asks it, whose relaunched app has no view watching a channel (a watched channel
    /// always has a timer).
    private func pollChannel(_ channelId: Int64, converging: Bool = false) {
        guard let stateManager = self.fixture.stateManager else {
            return
        }
        if stateManager.usesLeanSyncCore {
            stateManager.channelOpened(TruthPeer.channel(channelId).peerId)
            self.settle(after: "open channel\(channelId)", includingChannelTimers: converging)
            return
        }
        let _ = self.fixture.wait(pollChannelOnce(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network, peerId: TruthPeer.channel(channelId).peerId, stateManager: stateManager, delayCompletion: false), timeout: 30.0)
        self.settle(after: "poll channel\(channelId)")
    }

    /// Fills the newest hole of `chat` once, as a view at the newest end asks. False when the chat had none, and when
    /// the fill timed out (`fill`).
    @discardableResult
    private func fillNewestHole(_ chat: TruthPeer) -> Bool {
        guard let direction = self.newestHoleDirection(chat) else {
            return false
        }
        return self.fill(chat, direction: direction)
    }

    /// One history fill of `chat` in `direction`, to its end. False when it produced nothing in `fillTimeout` seconds:
    /// that is the session's finding, no convergence for the chat, and filling the chat again would wait out the same
    /// stall.
    @discardableResult
    private func fill(_ chat: TruthPeer, direction: MessageHistoryViewRelativeHoleDirection) -> Bool {
        let ended = self.waitForEnd(self.historyFill(chat, direction: direction, count: 100, preload: false))
        self.fixture.stateManager?.showHistoryHoles(Set(), pendingReferences: nil)
        if !ended {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "a fill of \(direction) produced nothing in \(self.fillTimeout) s"))
            return false
        }
        return true
    }

    /// One history fill of `chat` in `direction`, which emits when it ends. On the old path `fetchMessageHistoryHole`
    /// (a view's: the network session, count 100; the preloader's: the download session, count 60). On the core path the
    /// hole is shown to the history machine (`showHistoryHoles`, or `showPreloadHoles`) and the signal ends at its fill's
    /// commit (M5); the caller hides it again.
    private func historyFill(_ chat: TruthPeer, direction: MessageHistoryViewRelativeHoleDirection, count: Int, preload: Bool) -> Signal<Void, NoError> {
        if let stateManager = self.fixture.stateManager, stateManager.usesLeanSyncCore {
            let entry = MessageHistoryHolesViewEntry(hole: .peer(MessageHistoryViewPeerHole(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, threadId: nil)), direction: direction, space: .everywhere, count: count, userId: nil)
            return Signal { subscriber in
                let disposable = stateManager.historyFillEnded(entry).start(next: { _ in
                    subscriber.putNext(Void())
                    subscriber.putCompletion()
                })
                if preload {
                    stateManager.showPreloadHoles([entry])
                } else {
                    stateManager.showHistoryHoles([entry], pendingReferences: nil)
                }
                return disposable
            }
        }
        if preload {
            let network: Network = self.network
            let postbox: Postbox = self.fixture.postbox
            return network.download(datacenterId: network.datacenterId, isMedia: false, tag: nil)
            |> take(1)
            |> mapToSignal { download -> Signal<Void, NoError> in
                return fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .download(download), postbox: postbox, peerInput: .direct(peerId: chat.peerId, threadId: nil), namespace: Namespaces.Message.Cloud, direction: direction, space: .everywhere, count: count)
                |> map { _ in Void() }
            }
        }
        return fetchMessageHistoryHole(accountPeerId: StateSyncFixture.accountPeerId, source: .network(self.network), postbox: self.fixture.postbox, peerInput: .direct(peerId: chat.peerId, threadId: nil), namespace: Namespaces.Message.Cloud, direction: direction, space: .everywhere, count: count)
        |> map { _ in Void() }
    }

    /// The preloader fills `chat`'s newest hole (`preloadChat`), then the app settles.
    private func preload(_ chat: TruthPeer) {
        guard let direction = self.newestHoleDirection(chat) else {
            return
        }
        let ended = self.waitForEnd(self.historyFill(chat, direction: direction, count: 60, preload: true))
        self.fixture.stateManager?.showPreloadHoles([])
        if !ended {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "a preload fill of \(direction) produced nothing in \(self.fillTimeout) s"))
            return
        }
        self.settle(after: "preload \(chat)")
    }

    /// What a view at the newest end asks for the chat's newest hole: from its top down to 1, as
    /// `MessageHistoryViewState` asks for a hole below its anchor (`endId: 1`). A range that ends inside the history
    /// would lose its end id to the request's exclusive `min_id`/`max_id`; no view asks one.
    func newestHoleDirection(_ chat: TruthPeer) -> MessageHistoryViewRelativeHoleDirection? {
        let peerId = chat.peerId
        guard let newest = self.fixture.holes(peerId: peerId).rangeView.last else {
            return nil
        }
        let start = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(newest.upperBound - 1))
        let end = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 1)
        return .range(start: start, end: end)
    }

    /// Waits until the app has nothing left to do: the operation queue drained and no request sent while it drained.
    func settle(after what: String, includingChannelTimers: Bool = false) {
        guard let stateManager = self.fixture.stateManager else {
            self.server.flush()
            return
        }
        for _ in 0 ..< 50 {
            let before = self.server.requests.count
            self.server.flush()
            if stateManager.usesLeanSyncCore {
                // The channel machine works beside the operation queue: its requests and commits too, unless one of
                // its requests is held (it ends at `releaseHeld`).
                let settled = DispatchSemaphore(value: 0)
                let disposable = stateManager.channelWorkSettled(includingTimers: includingChannelTimers).start(next: { _ in
                    settled.signal()
                })
                let deadline = Date().addingTimeInterval(30.0)
                while settled.wait(timeout: .now() + 0.01) == .timedOut {
                    if !self.server.heldNames.isEmpty || Date() > deadline {
                        break
                    }
                }
                disposable.dispose()
                self.server.flush()
            }
            if self.fixture.wait(stateManager.addCustomOperation(Signal<Void, NoError>.single(Void())), timeout: 30.0) == nil {
                print("TRUTH settle stalled after \(what): held \(self.server.heldNames), last requests \(self.server.requestNames.suffix(8)), core \(stateManager.usesLeanSyncCore)")
            }
            self.server.flush()
            if self.server.requests.count == before {
                return
            }
        }
        self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "the app did not come to rest after \(what)"))
    }

    // MARK: - The oracle

    /// Brings the app to rest as a user who opens every chat would: running and relaunched once (a launch
    /// getDifference), every channel polled, every chat filled to no holes.
    func converge() {
        self.releaseHeld()
        // The account is in every channel again, as the oracle's server holds them all.
        self.withWorld {
            self.world.leftChannels.removeAll()
        }
        if self.isRunning {
            self.deliverPushes()
            self.kill()
        }
        self.launch()
        // An open channel keeps polling (`keepPollingChannel`): a DEBUG build asks for 2 entries at a time, and the
        // rest of a difference that is not final comes with the next poll. Polled here until the app's channel pts is
        // the server's.
        for channelId in self.world.channels {
            let peerId = TruthPeer.channel(channelId).peerId
            var polls = 0
            while (self.fixture.channelState(peerId)?.pts ?? 0) < (self.withWorld { self.world.channelPts[channelId] ?? 0 }) {
                if polls >= 50 {
                    self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: .channel(channelId), ids: [], note: "channel pts \(self.fixture.channelState(peerId)?.pts ?? 0) behind the server's after 50 polls"))
                    break
                }
                self.pollChannel(channelId, converging: true)
                polls += 1
            }
        }
        // The reference follow-ups (M7b, A10): once none is left, and before any fill, every stored message's reply target
        // the server holds is stored. On the core path's target outside a session that flips paths (the old path keeps
        // a history fill's follow-up in memory, D7, which the owner left to the core path).
        // The app's own queued deletions are waited for too: a target the user deleted while offline is gone from the
        // app at once and from the server only when its delete arrives (seed 54 of 1-250).
        if StateSyncFixture.useLeanSyncCore && !self.flipsImplementation {
            if !self.waitUntil({ self.server.flush(); return self.followUpsDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "follow-ups still stored after \(self.fillTimeout) s"))
            }
            if !self.waitUntil({ self.server.flush(); return self.deletionsDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "deletions still queued after \(self.fillTimeout) s"))
            }
            self.settle(after: "follow-ups")
            self.problems.append(contentsOf: self.compareReferences())
        }
        // The chat list scrolled to its end: a reset lists one page of dialogs, and the rest come with its holes' fills;
        // then the archive, opened and scrolled to its end.
        if !self.fillChatListHoles(limit: 20) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "chat-list holes left after 20 fills"))
        }
        if !self.fillChatListHoles(limit: 20, groupId: Namespaces.PeerGroup.archive) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "archive holes left after 20 fills"))
        }
        for chat in self.world.chats() {
            var fills = 0
            while self.fillNewestHole(chat) {
                self.settle(after: "fill \(chat)")
                fills += 1
                if fills >= 50 {
                    self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "holes left after 50 fills: \(self.fixture.holes(peerId: chat.peerId))"))
                    break
                }
            }
        }
        // Stories (decision 5): the fills just stored messages whose stories are follow-ups of their own on the core path,
        // asked again after a failure with the refs machine's backoff, which a settle does not wait for: waited for to the
        // end, as a user who stays in the app would (`compareStories`; the smoke's core seed 3, two 500s in a row).
        if self.world.shape.stories && StateSyncFixture.useLeanSyncCore && !self.flipsImplementation {
            if !self.waitUntil({ self.server.flush(); return self.followUpsDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "story follow-ups still stored after \(self.fillTimeout) s"))
            }
            self.settle(after: "story follow-ups")
        }
        // On either path a story's request may be waiting out a transient failure's backoff (the old path's resolver asks
        // again after `readStateRetryDelay`, which no settle sees): waited for, at most `fillTimeout` seconds, until every
        // stored message's story has something stored; one still unresolved then is judged (`compareStories`; old seed
        // 120, its retry answered right after the comparison).
        if self.world.shape.stories {
            let storiesMark = self.stallMark()
            let resolved = self.waitUntil({ self.server.flush(); return !self.compareStories().contains(where: { $0.kind == .storyUnresolved }) })
            if !resolved {
                self.noteUnresolvedStories(since: storiesMark)
            }
            self.settle(after: "story requests")
        }
        // The forum thread infos whose request failed are asked again in the background with the account's backoff
        // (`managedForumThreadInfoRetries`, up to 5 s between attempts) until answered: waited for, as a user who stays
        // in the app would (seed 174: three failures in a row, the last one's retry due after the comparison).
        if !self.world.topicLists.isEmpty {
            let drained = self.waitUntil {
                self.server.flush()
                return (self.fixture.transaction { transaction -> Bool in
                    return transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items.isEmpty ?? true
                }) ?? false
            }
            if !drained {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "forum thread infos still pending after \(self.fillTimeout) s"))
            }
            self.settle(after: "forum thread infos")
        }
        // Every topic list opened until it is complete (M5c): one complete already stays so.
        for list in self.world.topicLists {
            self.openTopicList(list)
        }
        // The app's reads drained (M6a): every read-state operation and queued thread read done, the managers backing off
        // a failed request with the account's curve (up to 5 s).
        if self.world.shape.readStates {
            if !self.waitUntil({ self.server.flush(); return self.readStatesDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "read-state operations still stored after \(self.fillTimeout) s"))
            }
            self.settle(after: "read states")
        }
        // The outbox drained (M6b): every operation log its steps queue empty, on both paths (a definite answer drops
        // its entry too, logged), the loops and the machine waiting out their delays (2 s) and backoffs (up to 5 s).
        if self.world.shape.outbox {
            if !self.waitUntil({ self.server.flush(); return self.outboxLogsDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "outbox entries still stored after \(self.fillTimeout) s"))
            }
            self.settle(after: "outbox")
        }
        // The folders' sync drained (decision 4): its operation log empty, on both paths, the machine and the request's
        // retries waiting out their backoffs (up to 5 s).
        if self.world.shape.folders {
            if !self.waitUntil({ self.server.flush(); return self.chatFolderLogDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "chat folder entries still stored after \(self.fillTimeout) s"))
            }
            self.settle(after: "chat folders")
        }
        // The pinned saved chats' sync drained (decision 7): its operation log empty, on both paths.
        if self.world.shape.pinnedSaved {
            if !self.waitUntil({ self.server.flush(); return self.pinnedSavedLogDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "pinned saved chat entries still stored after \(self.fillTimeout) s"))
            }
            self.settle(after: "pinned saved chats")
        }
        // The installed sets' syncs drained (decision 6): their operation logs empty, on both paths.
        if self.world.shape.stickers {
            if !self.waitUntil({ self.server.flush(); return self.stickerLogsDrained() }) {
                self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "installed sticker set entries still stored after \(self.fillTimeout) s"))
            }
            self.settle(after: "sticker sets")
            // The custom emoji's follow-ups (core path, M7b's refs kind 4) of what the fills above stored: the check of a
            // stored message's custom emoji (`compareStickers`) judges after they have drained, as the reply targets'
            // check does before the fills (a check before them read a follow-up still in flight as unresolved).
            if self.fixture.stateManager?.usesLeanSyncCore == true {
                if !self.waitUntil({ self.server.flush(); return self.followUpsDrained() }) {
                    self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "follow-ups still stored after the fills after \(self.fillTimeout) s"))
                }
                self.settle(after: "follow-ups after the fills")
            }
        }
        self.validateChannels()
        // Unread counters: judged as they are (the confirmation resets a drifted key), then every chat's and forum
        // topic's keys confirmed, as when they come on screen.
        if self.world.shape.counters {
            // Every request the app has sent answered first: a change of its own the server has not taken yet (a clear
            // still unanswered) would read as a drift.
            self.server.flush()
            self.settle(after: "the counters judgment's flush")
            self.problems.append(contentsOf: self.judgeCountersBeforeConfirmation())
            self.confirmCounters()
        }
        let unanswered = Set(self.server.unscripted.map { $0.name })
        for name in unanswered.sorted() {
            self.problems.append(TruthDiscrepancy(kind: .unanswered, chat: nil, ids: [], note: name))
        }
    }

    /// Runs the app's revalidation of each channel's stored posts, as an open chat runs it: `AccountViewTracker` feeds
    /// every history view of a channel, with the channel state as additional data, to `HistoryViewStateValidationContexts`
    /// on its queue, which asks the server about the posts below `invalidatedPts` and updates or deletes them. Each view
    /// holds 200 posts, the first the newest, each next one around the newest post still invalid, until no post in the
    /// channel is below `invalidatedPts`: at most 20 views of 2 s, past which the channel did not converge. Afterwards
    /// `compare` judges a post below `invalidatedPts` as it judges any other.
    func validateChannels() {
        let queue = Queue(name: "TruthSession.validation")
        // On the core path the contexts hand their batches to the history machine (M5b, `showHistoryValidations`).
        let contexts = HistoryViewStateValidationContexts(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, stateManager: self.fixture.stateManager)
        for (index, channelId) in self.world.channels.enumerated() {
            let peerId = TruthPeer.channel(channelId).peerId
            if self.invalidChannelPostIds(peerId).isEmpty {
                continue
            }
            let location = ChatLocationInput.peer(peerId: peerId, threadId: nil)
            let viewId = Int32(index + 1)
            // The chat opens at its newest posts; older ones are validated as it is scrolled to them: each next view is
            // anchored at the newest post still invalid.
            var anchor: HistoryViewInputAnchor = .upperBound
            var rounds = 0
            while true {
                let viewIds = Atomic<Set<Int32>>(value: Set())
                let disposable = self.fixture.postbox.aroundMessageHistoryViewForLocation(location, anchor: anchor, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 200, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: [], additionalData: [.peerChatState(peerId)]).start(next: { view, _, _ in
                    let _ = viewIds.swap(Set(view.entries.map { $0.message.id.id }))
                    queue.async {
                        contexts.updateView(id: viewId, view: view, location: location)
                    }
                })
                let deadline = Date().addingTimeInterval(2.0)
                while Date() < deadline {
                    self.server.flush()
                    let inView = viewIds.with { $0 }
                    if !inView.isEmpty && Set(self.invalidChannelPostIds(peerId)).isDisjoint(with: inView) {
                        break
                    }
                    Thread.sleep(forTimeInterval: 0.01)
                }
                disposable.dispose()
                queue.sync {
                    contexts.updateView(id: viewId, view: nil, location: location)
                }
                let invalid = self.invalidChannelPostIds(peerId)
                guard let newestInvalid = invalid.last else {
                    break
                }
                rounds += 1
                if rounds >= 20 {
                    self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: .channel(channelId), ids: invalid, note: "posts below invalidatedPts after 20 validation rounds"))
                    break
                }
                anchor = .message(MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: newestInvalid))
            }
        }
        self.validationRan = true
    }

    /// The posts of the channel `peerId` that its revalidation would ask about: below the channel's `invalidatedPts`
    /// (`HistoryState.isMessageValid`), none when it has none.
    private func invalidChannelPostIds(_ peerId: PeerId) -> [Int32] {
        guard let invalidatedPts = self.fixture.channelState(peerId)?.invalidatedPts else {
            return []
        }
        return self.fixture.transaction { transaction -> [Int32] in
            var result: [Int32] = []
            transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                let pts = message.attributes.compactMap({ $0 as? ChannelMessageStateVersionAttribute }).first?.pts
                if (pts ?? 0) < invalidatedPts {
                    result.append(message.id.id)
                }
                return true
            })
            return result.sorted()
        } ?? []
    }

    /// What a failing session prints, on one line so other threads' log lines cannot split it: its seed, what was
    /// found, its steps and every request with its arguments.
    func report(seed: UInt64, found: [TruthDiscrepancy], detailed: Bool = false) -> String {
        var parts = ["TRUTH failure seed=\(seed): \(found)", "steps: \(self.log.joined(separator: " | "))"]
        if self.world.shape.outbox {
            // The outbox's changes by clock (M6b), the definite refusals and the server's copies: what `compareOutbox`
            // judged.
            let outbox = self.withWorld { () -> String in
                let changes = self.outboxChanges.map { "\($0.clock)\($0.local ? "" : " elsewhere") \($0.kind)" }.joined(separator: " | ")
                let rejections = self.outboxRejections.map { "\($0.clock) \($0.request)" }.joined(separator: " | ")
                return "outbox: \(changes); refused: [\(rejections)]; server pinned \(self.world.pinned), archived \(self.world.archived.sorted(by: { $0.description < $1.description }))"
            }
            parts.append(outbox)
        }
        for request in self.server.requests {
            parts.append("#\(request.index) \(request.arguments)")
        }
        if detailed {
            // Each chat the oracle reported: the world's messages and logs, and what the app stores.
            for chat in Set(found.compactMap { $0.chat }).sorted(by: { $0.description < $1.description }) {
                let world = self.withWorld { () -> String in
                    let messages = self.world.existing(chat).map { "\($0.id)" }.joined(separator: ",")
                    let log: [TruthLogEntry]
                    if case let .channel(channelId) = chat {
                        log = self.world.channelLogs[channelId] ?? []
                    } else {
                        log = self.world.accountLog.filter { entry in
                            switch entry.event {
                            case let .newMessage(message), let .edit(message):
                                return message.chat == chat
                            case let .delete(deleted, _):
                                return deleted == chat
                            case let .read(read, _, _):
                                return read == chat
                            case let .readTopic(forum, _, _):
                                return forum == chat
                            case let .folder(peers):
                                return peers.contains(where: { $0.peer == chat })
                            case let .pinnedOrder(order):
                                return order.contains(chat)
                            case let .draft(drafted, _):
                                return drafted == chat
                            case let .readContents(read, _, _):
                                return read == chat
                            case let .reaction(reacted, _):
                                return reacted == chat
                            case let .pollVote(voted, _):
                                return voted == chat
                            case .chatFolders, .stickerSets, .story, .savedPinnedOrder, .refresh:
                                return false
                            }
                        }
                    }
                    let entries = log.map { entry -> String in
                        switch entry.event {
                        case let .newMessage(message):
                            return "pts \(entry.pts) new \(message.id)"
                        case let .edit(message):
                            return "pts \(entry.pts) edit \(message.id)"
                        case let .delete(_, ids):
                            return "pts \(entry.pts) delete \(ids)"
                        case let .read(_, outbox, maxId):
                            return "pts \(entry.pts) read \(outbox ? "outbox" : "inbox") \(maxId)"
                        case let .readTopic(_, topic, maxId):
                            return "read topic \(topic) \(maxId)"
                        case let .folder(peers):
                            return "pts \(entry.pts) folders \(peers.map { "\($0.peer):\($0.folderId)" })"
                        case let .pinnedOrder(order):
                            return "pinned \(order)"
                        case let .draft(_, text):
                            return "draft \"\(text)\""
                        case let .chatFolders(push):
                            return "chat folders \(push)"
                        case let .stickerSets(push):
                            return "sticker sets \(push)"
                        case let .story(key, deleted):
                            return "story \(key)\(deleted ? " deleted" : "")"
                        case let .savedPinnedOrder(order):
                            return "saved pinned \(order)"
                        case let .readContents(_, topic, ids):
                            return "pts \(entry.pts) read contents \(ids)\(topic.map { " in topic \($0)" } ?? "")"
                        case let .reaction(_, id):
                            return "reaction \(id)"
                        case let .pollVote(_, id):
                            return "poll vote \(id)"
                        case let .refresh(entry):
                            return "refresh \(entry.rawValue)"
                        }
                    }
                    return "world \(chat): messages [\(messages)] cleared top \(self.world.clearedTop[chat].map { "\($0.id)" } ?? "none") log: \(entries.joined(separator: "; "))"
                }
                parts.append(world)
                let stored = self.fixture.transaction { transaction -> String in
                    var ids: [Int32] = []
                    transaction.withAllMessages(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, { message in
                        ids.append(message.id.id)
                        return true
                    })
                    return ids.sorted().map { "\($0)" }.joined(separator: ",")
                } ?? "?"
                parts.append("app \(chat): stored [\(stored)] holes \(self.fixture.holes(peerId: chat.peerId))")
            }
        }
        return parts.joined(separator: detailed ? "\n" : " ‖ ")
    }

    /// Every chat of the app against the world: missing, ghost (or validation-pending), stale. A cleared chat's
    /// tops (`TruthWorld.historyClearIds`, the history-cleared service messages the chat list shows) are not judged:
    /// whether the server also has them in history is not known (Simulator A showed one in the chat list only).
    private func followUpsDrained() -> Bool {
        return (self.fixture.transaction { transaction -> Bool in
            return transaction.getPreferencesEntry(key: PreferencesKeys.pendingSyncReferences)?.get(PendingSyncReferences.self)?.items.isEmpty ?? true
        }) ?? false
    }

    /// Every stored message whose reply target the server holds has its target stored (A10). A forum message's reply to
    /// its own topic's root is not a reply target (`pendingReplyTargets`). A target the app deleted, or cleared, with a
    /// definite answer refusing it is not judged, as in `compare`'s missing messages (M6b): the app keeps its own delete,
    /// and a fetch of the target declines it as a recent deletion (truth seeds 315 and 747 of 251-1000, the core path).
    func compareReferences() -> [TruthDiscrepancy] {
        var found: [TruthDiscrepancy] = []
        let refusedDeletions = self.withWorld { self.outboxRefusedDeletions() }
        for chat in self.world.chats() {
            let peerId = chat.peerId
            let replies = self.fixture.transaction { transaction -> [(Int32, Int32)] in
                var result: [(Int32, Int32)] = []
                let isForum = transaction.getPeer(peerId)?.isForumOrMonoForum ?? false
                transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                    for attribute in message.attributes {
                        if let attribute = attribute as? ReplyMessageAttribute, attribute.messageId.peerId == peerId, attribute.messageId.namespace == Namespaces.Message.Cloud {
                            if isForum, let threadId = message.threadId, Int64(attribute.messageId.id) == threadId {
                                continue
                            }
                            if transaction.getMessage(attribute.messageId) == nil {
                                result.append((message.id.id, attribute.messageId.id))
                            }
                        }
                    }
                    return true
                })
                return result
            } ?? []
            for (source, target) in replies {
                let refused = refusedDeletions[chat].map { $0.ids.contains(target) || target <= $0.upTo } ?? false
                let held = !refused && self.withWorld { self.world.message(chat, target) != nil && self.world.message(chat, source) != nil && !(self.refusedReferences[chat]?.contains(source) ?? false) }
                if held {
                    let storedIds = self.fixture.transaction { transaction -> [Int32] in
                        var ids: [Int32] = []
                        transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                            ids.append(message.id.id)
                            return true
                        })
                        return ids
                    } ?? []
                    found.append(TruthDiscrepancy(kind: .unresolvedReference, chat: chat, ids: [source, target], note: "stored \(storedIds.sorted())"))
                }
            }
        }
        return found
    }

    func compare() -> [TruthDiscrepancy] {
        self.judgeRefresh(after: "the comparison")
        var result = self.problems
        let refusedDeletions = self.withWorld { self.outboxRefusedDeletions() }
        for chat in self.world.chats() {
            let peerId = chat.peerId
            let stored = self.fixture.transaction { transaction -> [Int32: (text: String, pts: Int32?)] in
                var result: [Int32: (text: String, pts: Int32?)] = [:]
                transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                    let pts = message.attributes.compactMap({ $0 as? ChannelMessageStateVersionAttribute }).first?.pts
                    result[message.id.id] = (message.text, pts)
                    return true
                })
                return result
            } ?? [:]
            let truth = self.withWorld { Dictionary(uniqueKeysWithValues: self.world.existing(chat).map { ($0.id, $0.text) }) }
            // A deletion or clear the app made that a definite answer refused leaves the message on the server (M6b).
            let refused = refusedDeletions[chat]
            let missing = truth.keys.filter { id in stored[id] == nil && !(refused.map { $0.ids.contains(id) || id <= $0.upTo } ?? false) }.sorted()
            if !missing.isEmpty {
                result.append(TruthDiscrepancy(kind: .missing, chat: chat, ids: missing, note: ""))
            }
            let invalidatedPts = (self.fixture.channelState(peerId)?.invalidatedPts)
            var ghosts: [Int32] = []
            var pending: [Int32] = []
            let historyClearIds = self.withWorld { self.world.historyClearIds[chat] ?? [] }
            for (id, value) in stored where truth[id] == nil && !historyClearIds.contains(id) {
                if !self.validationRan, let invalidatedPts, (value.pts ?? 0) < invalidatedPts {
                    pending.append(id)
                } else {
                    ghosts.append(id)
                }
            }
            if !ghosts.isEmpty {
                result.append(TruthDiscrepancy(kind: .ghost, chat: chat, ids: ghosts.sorted(), note: ""))
            }
            var stale: [Int32] = []
            for id in truth.keys.sorted() {
                guard let value = stored[id], value.text != truth[id] else {
                    continue
                }
                // A refused clear leaves the app's history-cleared service message on a message the server keeps (M6b).
                if let refused, id <= refused.upTo {
                    continue
                }
                if !self.validationRan, let invalidatedPts, (value.pts ?? 0) < invalidatedPts {
                    pending.append(id)
                } else {
                    stale.append(id)
                }
            }
            if !pending.isEmpty {
                result.append(TruthDiscrepancy(kind: .validationPending, chat: chat, ids: pending.sorted(), note: ""))
            }
            if !stale.isEmpty {
                result.append(TruthDiscrepancy(kind: .stale, chat: chat, ids: stale, note: ""))
            }
        }
        result.append(contentsOf: self.compareChatList())
        result.append(contentsOf: self.compareThreadsAndTags())
        result.append(contentsOf: self.compareTopicLists())
        result.append(contentsOf: self.compareReadStates())
        result.append(contentsOf: self.compareOutbox())
        result.append(contentsOf: self.compareChatFolders())
        result.append(contentsOf: self.compareStickers())
        result.append(contentsOf: self.compareStories())
        result.append(contentsOf: self.comparePinnedSaved())
        result.append(contentsOf: self.compareCounters())
        return result
    }

    // MARK: - Unread counters (plan 2a)

    /// A counter change made elsewhere: its target drawn from the session's counter stream.
    private func counterChange(_ change: TruthCounterChange, world: TruthWorld) -> TruthLogEntry? {
        switch change {
        case let .mention(chat):
            if world.isForum(chat) {
                let topics = world.topics(chat).map { $0.id }
                guard !topics.isEmpty else {
                    return nil
                }
                let topic = topics[Int(self.counterRandom.next() % UInt64(topics.count))]
                return world.receiveMention(chat, topic: topic == 1 ? nil : topic)
            }
            return world.receiveMention(chat)
        case let .reaction(chat):
            return world.reactElsewhere(chat)
        case let .pollVote(chat):
            return world.voteElsewhere(chat)
        case let .readSome(chat), let .readAll(chat):
            var unseen = world.existing(chat).filter { $0.mentionUnseen || $0.reactionUnseen || $0.pollVotesUnseen }
            guard let pick = unseen.isEmpty ? nil : unseen[Int(self.counterRandom.next() % UInt64(unseen.count))] else {
                return nil
            }
            if world.isForum(chat) {
                unseen = unseen.filter { world.topicId(of: $0) == world.topicId(of: pick) }
            }
            if case .readSome = change {
                let start = Int(self.counterRandom.next() % UInt64(unseen.count))
                let count = 1 + Int(self.counterRandom.next() % UInt64(unseen.count - start))
                unseen = Array(unseen[start ..< start + count])
            }
            return world.readContentsElsewhere(chat, ids: unseen.map { $0.id })
        }
    }

    /// A read here (plan 2b), as the chat makes it: one stored unseen message (by its attributes, `messageCounterKinds`),
    /// or a read-all of the chat or of one of its listed topics.
    private func counterLocally(_ read: TruthCounterLocalRead) {
        switch read {
        case let .readOne(chat):
            let candidates = self.fixture.transaction { transaction -> [(id: MessageId, kind: MessageCounterKind)] in
                var result: [(id: MessageId, kind: MessageCounterKind)] = []
                transaction.withAllMessages(peerId: chat.peerId, namespace: Namespaces.Message.Cloud, { message in
                    let kinds = messageCounterKinds(id: message.id, attributes: message.attributes, media: message.media)
                    for kind in MessageCounterKind.all where kinds.contains(kind) {
                        result.append((message.id, kind))
                    }
                    return true
                })
                return result
            } ?? []
            guard !candidates.isEmpty else {
                return
            }
            let pick = candidates[Int(self.counterRandom.next() % UInt64(candidates.count))]
            if pick.kind == .mention {
                self.fixture.transaction { transaction -> Void in
                    markMentionsSeenInteractively(transaction: transaction, ids: [pick.id])
                }
            } else {
                let _ = self.fixture.wait(_internal_markReactionsOrPollVotesAsSeenInteractively(postbox: self.fixture.postbox, messageId: pick.id))
            }
        case let .readAll(chat):
            var threadId: Int64?
            let topics = self.withWorld { self.world.isForum(chat) ? self.world.topics(chat).filter { self.world.listedTopic(chat, $0.id) != nil }.map { $0.id } : [] }
            if !topics.isEmpty {
                let pick = Int(self.counterRandom.next() % UInt64(topics.count + 1))
                if pick < topics.count {
                    threadId = Int64(topics[pick])
                }
            }
            self.fixture.transaction { transaction -> Void in
                let _ = markAllMentionsSeenInteractively(transaction: transaction, peerId: chat.peerId, threadId: threadId)
                let _ = markAllReactionsAndPollVotesSeenInteractively(transaction: transaction, peerId: chat.peerId, threadId: threadId)
            }
        }
    }

    /// The keys the comparison judges: every chat's (but Saved Messages and monoforums) and every listed forum topic's, of
    /// the kinds the world has (mentions, reactions), each with its chat and topic.
    private func counterKeys() -> [(chat: TruthPeer, topic: Int32?, key: MessageCounterKey)] {
        return self.withWorld {
            var result: [(chat: TruthPeer, topic: Int32?, key: MessageCounterKey)] = []
            for chat in self.world.chats() where chat != .selfUser && !self.world.shape.monoforums.contains(where: { TruthPeer.channel($0) == chat }) {
                for kind in [MessageCounterKind.mention, MessageCounterKind.reaction, MessageCounterKind.pollVote] {
                    result.append((chat, nil, MessageCounterKey(peerId: chat.peerId, threadId: nil, kind: kind)))
                }
                if self.world.isForum(chat) {
                    for topic in self.world.topics(chat) where self.world.listedTopic(chat, topic.id) != nil {
                        for kind in [MessageCounterKind.mention, MessageCounterKind.reaction, MessageCounterKind.pollVote] {
                            result.append((chat, topic.id, MessageCounterKey(peerId: chat.peerId, threadId: Int64(topic.id), kind: kind)))
                        }
                    }
                }
            }
            return result
        }
    }

    private func serverCount(_ chat: TruthPeer, topic: Int32?, kind: MessageCounterKind) -> Int32 {
        let counts = self.withWorld { self.world.counterCounts(chat, topic: topic) }
        if kind == .mention {
            return counts.mentions
        } else if kind == .reaction {
            return counts.reactions
        } else {
            return counts.pollVotes
        }
    }

    private func counterStats(_ key: MessageCounterKey) -> MessageCounterStats? {
        return self.fixture.transaction { transaction -> MessageCounterStats? in
            return transaction.getMessageCounterStats(key)
        } ?? nil
    }

    /// A jump to the next unseen message of `kind` in `chat` (or, in a forum, in one of its listed topics), as
    /// `_internal_nextUnseenMessage` answers the chat's button: the key's lowest hole filled first (the core path's
    /// counters machine, the old path's executor), waited for to its answer. A jump still loading after `fillTimeout`
    /// is the session's finding.
    private func jumpToUnseen(_ chat: TruthPeer, kind: MessageCounterKind) {
        var threadId: Int64?
        let topics = self.withWorld { self.world.isForum(chat) ? self.world.topics(chat).filter { self.world.listedTopic(chat, $0.id) != nil }.map { $0.id } : [] }
        if !topics.isEmpty {
            let pick = Int(self.counterRandom.next() % UInt64(topics.count + 1))
            if pick < topics.count {
                threadId = Int64(topics[pick])
            }
        }
        let key = MessageCounterKey(peerId: chat.peerId, threadId: threadId, kind: kind)
        let jump = _internal_nextUnseenMessage(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, key: key, stateManager: self.fixture.stateManager)
        |> filter { next -> Bool in
            if case .loading = next {
                return false
            }
            return true
        }
        if !self.waitForEnd(jump) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: chat, ids: [], note: "a jump to the next unseen \(truthCounterKindName(kind))\(threadId.map { " of topic \($0)" } ?? "") still loading after \(self.fillTimeout) s"))
        }
        self.settle(after: "jump in \(chat)")
    }

    /// The final confirmation: every judged key asked once (`MessageCounterConfirmations`, as when it comes on screen),
    /// waited for until it was asked and each is confirmed (or, with no messages, has nothing to count). Its dialog
    /// answers record reads, drafts and channel pts as told the app, which writes only the counters from them: the
    /// world's record of what it told is kept as it was before.
    private func confirmCounters() {
        let keys = self.counterKeys()
        let told = self.withWorld { self.world.toldSnapshot() }
        let queue = Queue(name: "TruthSession.counters")
        // On the core path the counters machine asks them (`showMessageCounters`, as the view tracker routes them); on the
        // old path the registry.
        let stateManager = self.fixture.stateManager
        let usesCore = stateManager?.usesLeanSyncCore ?? false
        let mark = self.server.requests.count
        if usesCore {
            stateManager?.showMessageCounters(context: 0, keys: Set(keys.map { $0.key }))
        } else {
            let confirmations = MessageCounterConfirmations(queue: queue, postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId)
            self.counterConfirmations = confirmations
            confirmations.update(context: 0, keys: Set(keys.map { $0.key }))
        }
        // Keys coming on screen are asked together once none has come for a moment: until that ask (of chats, of
        // topics, in batches) has gone out, a key confirmed before still holds its count from before.
        let done = self.waitUntil {
            self.server.flush()
            if !keys.isEmpty && self.server.requests.count == mark {
                return false
            }
            return keys.allSatisfy { item in
                if let stats = self.counterStats(item.key) {
                    return stats.confirmed
                }
                return self.serverCount(item.chat, topic: item.topic, kind: item.key.kind) == 0
            }
        }
        if !done {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "counter keys still unconfirmed after \(self.fillTimeout) s"))
        }
        // Held (shown) until every answer is written: released, it cancels its requests.
        self.settle(after: "counter confirmation asks")
        queue.sync {}
        let _ = self.fixture.transaction { _ -> Void in }
        self.counterConfirmations = nil
        if usesCore {
            stateManager?.showMessageCounters(context: 0, keys: [])
        }
        self.withWorld {
            self.world.restoreTold(told)
        }
        self.settle(after: "counter confirmations")
    }

    /// Every confirmed key of a chat whose counts the app was told for sure, judged before the final confirmation: its
    /// count is the server's. A key not confirmed is left to the confirmation. Not judged, as the Lean counters world
    /// exempts them: a chat with a counter event's push still on its way (in flight), and one with a change of its own the
    /// server has not taken yet (a deletion or clear, a read of contents, a read-all still in its operation log: the app
    /// is ahead of the server, as with a local read pending).
    private func judgeCountersBeforeConfirmation() -> [TruthDiscrepancy] {
        var found: [TruthDiscrepancy] = []
        var inFlight = Set<TruthPeer>()
        for push in self.pendingPushes {
            switch push.event {
            case let .reaction(chat, _)?, let .pollVote(chat, _)?, let .readContents(chat, _, _)?:
                inFlight.insert(chat)
            default:
                break
            }
        }
        let pendingTags: [PeerOperationLogTag] = [OperationLogTags.CloudChatRemoveMessages, OperationLogTags.SynchronizeConsumeMessageContents, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages, OperationLogTags.SynchronizeMarkAllUnseenReactions, OperationLogTags.SynchronizeMarkAllUnseenPollVotes]
        let pendingHere: (TruthPeer) -> Bool = { chat in
            return (self.fixture.transaction { transaction -> Bool in
                var pending = false
                for tag in pendingTags {
                    transaction.operationLogEnumerateEntries(peerId: chat.peerId, tag: tag, { _ in
                        pending = true
                        return false
                    })
                }
                return pending
            }) ?? false
        }
        // A deletion or clear of the app's the server refused definitely: the app keeps it (the outbox's rule, M6b), so its
        // keys count without what the server still has.
        let refused = Set(self.withWorld { self.outboxRefusedDeletions() }.keys)
        for item in self.counterKeys() {
            guard let stats = self.counterStats(item.key), stats.confirmed else {
                continue
            }
            // A chat whose delete or read by global id the app could not attribute is not excused: the app forgets every key
            // that could count such an id (confirmed means exact), so a key still confirmed must be exact.
            if self.withWorld({ self.world.counterUntold(item.chat) }) || inFlight.contains(item.chat) || pendingHere(item.chat) || refused.contains(item.chat) || self.reorderedCounterChats.contains(item.chat) {
                continue
            }
            let server = self.serverCount(item.chat, topic: item.topic, kind: item.key.kind)
            if stats.count != server {
                let what = "\(item.key.kind == .mention ? "mentions" : (item.key.kind == .reaction ? "reactions" : "poll votes"))\(item.topic.map { " of topic \($0)" } ?? "")"
                // Each side's ids, for the classification: the app's known members and holes, the server's unseen ids.
                let (members, holes) = self.fixture.transaction { transaction -> ([Int32], [ClosedRange<Int32>]) in
                    return (transaction.getMessageCounterMembers(item.key, from: Int32.min, limit: 0), transaction.getMessageCounterHoles(item.key))
                } ?? ([], [])
                let unseen = self.withWorld { () -> [Int32] in
                    let messages = item.topic.map { self.world.topicMessages(item.chat, $0) } ?? self.world.existing(item.chat)
                    return messages.filter { item.key.kind == .mention ? $0.mentionUnseen : (item.key.kind == .reaction ? $0.reactionUnseen : $0.pollVotesUnseen) }.map { $0.id }
                }
                found.append(TruthDiscrepancy(kind: .counterDrifted, chat: item.chat, ids: [stats.count, server], note: "\(what): app \(members) holes \(holes.map { "\($0.lowerBound)-\($0.upperBound)" }), server \(unseen)"))
            }
        }
        return found
    }

    private func compareCounters() -> [TruthDiscrepancy] {
        guard self.world.shape.counters else {
            return []
        }
        var found: [TruthDiscrepancy] = []
        for item in self.counterKeys() {
            let server = self.serverCount(item.chat, topic: item.topic, kind: item.key.kind)
            let what = "\(item.key.kind == .mention ? "mentions" : (item.key.kind == .reaction ? "reactions" : "poll votes"))\(item.topic.map { " of topic \($0)" } ?? "")"
            if let stats = self.counterStats(item.key) {
                if !stats.confirmed {
                    // Why it was left unconfirmed: its holes and members, and the last counter lines logged for its chat
                    // (its forgets, the confirmations' definite errors), through the logger's tap.
                    let (holes, members) = self.fixture.transaction { transaction -> ([ClosedRange<Int32>], [Int32]) in
                        return (transaction.getMessageCounterHoles(item.key), transaction.getMessageCounterMembers(item.key, from: Int32.min, limit: 0))
                    } ?? ([], [])
                    let logged = StateSyncFixture.counterLog.lines(containing: "\(item.key.peerId)", limit: 6)
                    found.append(TruthDiscrepancy(kind: .counterUnconfirmed, chat: item.chat, ids: [stats.count, server], note: "\(what): app \(members) holes \(holes.map { "\($0.lowerBound)-\($0.upperBound)" }); logged \(logged)"))
                } else if stats.count != server {
                    found.append(TruthDiscrepancy(kind: .counterWrong, chat: item.chat, ids: [stats.count, server], note: what))
                }
                let (holes, members) = self.fixture.transaction { transaction -> ([ClosedRange<Int32>], [Int32]) in
                    return (transaction.getMessageCounterHoles(item.key), transaction.getMessageCounterMembers(item.key, from: Int32.min, limit: 0))
                } ?? ([], [])
                // The key's invariants: count >= known members, no hole => equal, `lowest` the lowest member.
                if stats.count < stats.knownMembers || (holes.isEmpty && stats.count != stats.knownMembers) || stats.lowest != members.min() || Int32(members.count) != stats.knownMembers {
                    found.append(TruthDiscrepancy(kind: .counterInvariant, chat: item.chat, ids: [stats.count, stats.knownMembers, stats.lowest ?? 0, Int32(members.count)], note: "\(what): holes \(holes)"))
                }
                // Its known members outside its holes are the world's unseen messages there.
                let outside: (Int32) -> Bool = { id in !holes.contains(where: { $0.contains(id) }) }
                let unseen = self.withWorld { () -> Set<Int32> in
                    let messages = item.topic.map { self.world.topicMessages(item.chat, $0) } ?? self.world.existing(item.chat)
                    return Set(messages.filter { item.key.kind == .mention ? $0.mentionUnseen : (item.key.kind == .reaction ? $0.reactionUnseen : $0.pollVotesUnseen) }.map { $0.id })
                }
                let known = Set(members.filter(outside))
                let expected = Set(unseen.filter(outside))
                if known != expected {
                    found.append(TruthDiscrepancy(kind: .counterMembersWrong, chat: item.chat, ids: Array(known.symmetricDifference(expected)).sorted(), note: "\(what): app \(known.sorted()), server \(expected.sorted())"))
                }
            } else if server > 0 {
                found.append(TruthDiscrepancy(kind: .counterUnconfirmed, chat: item.chat, ids: [server], note: "\(what): no count"))
            }
        }
        return found
    }

    // MARK: - Pinned saved chats (decision 7)

    /// The app's pinned saved chats, their saved peers' user ids in order.
    private func appSavedPinned() -> [Int64] {
        return (self.fixture.transaction { transaction -> [Int64] in
            return transaction.getPeerPinnedThreads(peerId: StateSyncFixture.accountPeerId).map { PeerId($0).id._internalGetInt64Value() }
        }) ?? []
    }

    /// The app sets its pinned saved chats to `order` as the saved chats list does (`_internal_setSavedChatsPinnedThreads`:
    /// the sync's entry queued, then the direct call), and the session waits for the call to end (a failed one is the
    /// sync's to send again).
    private func setSavedPinnedLocally(_ order: [Int64]) {
        let threadIds = order.map { TruthPeer.user($0).peerId.toInt64() }
        let signal = _internal_setSavedChatsPinnedThreads(postbox: self.fixture.postbox, network: self.network, accountPeerId: StateSyncFixture.accountPeerId, threadIds: threadIds)
        |> `catch` { _ -> Signal<Never, NoError> in
            return .complete()
        }
        if !self.waitForEnd(signal) {
            self.problems.append(TruthDiscrepancy(kind: .noConvergence, chat: nil, ids: [], note: "the local pinned saved change did not end in \(self.fillTimeout) s"))
        }
    }

    /// The app pins a saved chat first, or unpins it; only a saved chat the server lists (one on screen to pin).
    private func savedPinLocally(_ peer: Int64) {
        guard self.withWorld({ self.world.savedTops(.selfUser).contains(where: { $0.peer == peer }) }) else {
            return
        }
        var order = self.appSavedPinned()
        let pin = !order.contains(peer)
        if pin {
            order.insert(peer, at: 0)
        } else {
            order.removeAll(where: { $0 == peer })
        }
        let clock = self.reserveOutboxClock()
        self.setSavedPinnedLocally(order)
        // Whether the queued entry's base holds the chat (nil without an entry): a change back to the base before it is
        // sent is a net change of none, and the server's stands.
        let baseHeld = self.pinnedSavedBase().map { $0.contains(peer) }
        self.withWorld {
            self.savedPinChanges[peer] = (pin, clock, true, self.world.savedPinnedVersion, baseHeld)
            self.savedPinLocalHistory[peer, default: []].append((pin, clock))
        }
        self.log.append("app saved pinned \(self.appSavedPinned()) at \(clock)")
        self.settle(after: "saved pin \(peer) locally")
    }

    /// The app reorders its pinned saved chats: the last moves first. Nothing with fewer than two.
    private func savedReorderLocally() {
        var order = self.appSavedPinned()
        guard order.count >= 2 else {
            return
        }
        order.insert(order.removeLast(), at: 0)
        let _ = self.reserveOutboxClock()
        self.setSavedPinnedLocally(order)
        self.log.append("app saved pinned \(self.appSavedPinned())")
        self.settle(after: "saved reorder locally")
    }

    /// Whether the pinned saved chats' sync has nothing left (its operation log empty).
    private func pinnedSavedLogDrained() -> Bool {
        return (self.fixture.transaction { transaction -> Bool in
            var empty = true
            transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizePinnedSavedChats, { _ in
                empty = false
                return false
            })
            return empty
        }) ?? false
    }

    /// The pinned saved chats against the server's (decision 7), once their sync has drained: when the app was told the
    /// order (and no definite answer refused a pinned saved request since), it is the server's; whether told or not, a
    /// saved chat's newest pin or unpin, made here, is the server's unless a definite answer refused a pinned saved
    /// request after it, or the server no longer lists the chat (an emptied dialog is unpinned).
    private func comparePinnedSaved() -> [TruthDiscrepancy] {
        guard self.world.shape.pinnedSaved else {
            return []
        }
        let appPinned = self.appSavedPinned()
        return self.withWorld { () -> [TruthDiscrepancy] in
            var found: [TruthDiscrepancy] = []
            // Only the saved chats the server lists: the app keeps an emptied dialog's id among its pinned threads, and the
            // server takes none of them in an order.
            let listed = Set(self.world.savedTops(.selfUser).map { $0.peer })
            let app = appPinned.filter { listed.contains($0) }
            let refused: (Int) -> Bool = { after in
                return self.outboxRejections.contains { rejection in
                    guard rejection.clock >= after else {
                        return false
                    }
                    switch rejection.request {
                    case .getPinnedSavedDialogs, .reorderPinnedSavedDialogs, .toggleSavedDialogPin:
                        return true
                    default:
                        return false
                    }
                }
            }
            if self.world.savedPinnedTold && !refused(self.savedPinnedToldClock) && app != self.world.savedPinned {
                found.append(TruthDiscrepancy(kind: .wrongPinnedSaved, chat: .selfUser, ids: [], note: "app \(app), server \(self.world.savedPinned)"))
            }
            for (peer, change) in self.savedPinChanges.sorted(by: { $0.key < $1.key }) where listed.contains(peer) {
                guard self.world.savedPinned.contains(peer) != change.pinned else {
                    continue
                }
                // The dialog emptied since (and so unpinned) is a later word on its pin.
                if let dropped = self.world.savedPinnedDrops[peer], dropped > change.version {
                    continue
                }
                if change.local {
                    // A change back to the queued entry's base before it was sent is a net change of none: the server's
                    // stands (as for folders and stickers; a recommended option taken under the owner's standing
                    // instruction of 2026-11-05).
                    if !refused(change.clock) && change.baseHeld != change.pinned {
                        found.append(TruthDiscrepancy(kind: .savedPinChangeLost, chat: .selfUser, ids: [], note: "saved chat \(peer) \(change.pinned ? "pinned" : "unpinned") locally at \(change.clock), the server's \(self.world.savedPinned)"))
                    }
                } else {
                    // Made elsewhere and the newest change of the chat: the app writes the server only with its own changes,
                    // so it stands, unless the app's earlier change of the same chat, unsent when it was made (no order told
                    // between), won (the app's change wins, as for folders and stickers; a recommended option taken under the
                    // owner's standing instruction of 2026-11-05).
                    let serverPinned = self.world.savedPinned.contains(peer)
                    let appWon = (self.savedPinLocalHistory[peer] ?? []).contains { local in
                        local.clock < change.clock && local.pinned == serverPinned && !self.savedPinnedToldClocks.contains(where: { $0 > local.clock && $0 < change.clock })
                    }
                    if appWon {
                        continue
                    }
                    found.append(TruthDiscrepancy(kind: .savedPinChangeLost, chat: .selfUser, ids: [], note: "saved chat \(peer) \(change.pinned ? "pinned" : "unpinned") elsewhere at \(change.clock), the server's \(self.world.savedPinned)"))
                }
            }
            return found
        }
    }

    /// Each topic list against the server's (M5c), once the app has converged and every list was swept to completion:
    /// every topic the server lists (a forum's topic with a message, a saved dialog) is in the app's list by its top. On
    /// the core path's target alone (`judgesCoreTopicLists`), the app lists no topic the server deleted before the
    /// start of a sweep of the list from the top that completed: the old path never removes one (M5c's L-6).
    private func compareTopicLists() -> [TruthDiscrepancy] {
        var found: [TruthDiscrepancy] = []
        for list in self.world.topicLists {
            let peerId = list.peerId
            let stored = self.fixture.transaction { transaction -> [Int64: Int32] in
                var result: [Int64: Int32] = [:]
                for item in transaction.getMessageHistoryThreadIndex(peerId: peerId, limit: Int(Int32.max)) {
                    result[item.threadId] = item.index.id.id
                }
                return result
            } ?? [:]
            let (server, deleted) = self.withWorld { () -> ([Int64: Int32], [Int64: Int]) in
                var server: [Int64: Int32] = [:]
                if self.world.listsSavedDialogs(list) {
                    for dialog in self.world.savedTops(list) {
                        server[TruthPeer.user(dialog.peer).peerId.toInt64()] = dialog.top.id
                    }
                    var deleted: [Int64: Int] = [:]
                    for (peer, at) in self.world.deletedTopics[list] ?? [:] {
                        deleted[TruthPeer.user(peer).peerId.toInt64()] = at
                    }
                    return (server, deleted)
                }
                for listed in self.world.rankedTopics(list) {
                    server[Int64(listed.topic.id)] = listed.top.id
                }
                return (server, self.world.deletedTopics[list] ?? [:])
            }
            for (thread, top) in server.sorted(by: { $0.key < $1.key }) {
                guard let appTop = stored[thread] else {
                    found.append(TruthDiscrepancy(kind: .topicUnlisted, chat: list, ids: [Int32(clamping: thread)], note: ""))
                    continue
                }
                if appTop != top {
                    found.append(TruthDiscrepancy(kind: .topicWrongTop, chat: list, ids: [Int32(clamping: thread), appTop, top], note: ""))
                }
            }
            if self.judgesCoreTopicLists, let sweptAt = self.completedTopSweep[list] {
                for thread in stored.keys.sorted() where server[thread] == nil {
                    if let at = deleted[thread], at <= sweptAt {
                        found.append(TruthDiscrepancy(kind: .topicDeletedListed, chat: list, ids: [Int32(clamping: thread)], note: "deleted at topic-list event \(at), a sweep from the top completed after \(sweptAt)"))
                    }
                }
            }
        }
        return found
    }

    /// The threads and pinned lists the session opened (M5b), judged at the end with the rest: outside the thread's (the
    /// tag's) holes the app holds exactly the server's replies (pinned messages). Mid-session a deletion's push may still
    /// be on its way.
    private func compareThreadsAndTags() -> [TruthDiscrepancy] {
        var found: [TruthDiscrepancy] = []
        // A deletion or clear the app made that a definite answer refused leaves the message on the server (M6b): not
        // missing here either, as in `compare()`.
        let refusedDeletions = self.withWorld { self.outboxRefusedDeletions() }
        let refused: (TruthPeer, Int32) -> Bool = { chat, id in
            return refusedDeletions[chat].map { $0.ids.contains(id) || id <= $0.upTo } ?? false
        }
        for chat in self.openedThreads.sorted(by: { $0.peerId.toInt64() < $1.peerId.toInt64() }) {
            guard let top = self.withWorld({ self.world.threadTops[chat] }) else {
                continue
            }
            let peerId = chat.peerId
            let (stored, holes) = self.fixture.transaction { transaction -> (Set<Int32>, IndexSet) in
                let messages = transaction.getMessagesWithThreadId(peerId: peerId, namespace: Namespaces.Message.Cloud, threadId: Int64(top), from: MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Cloud), includeFrom: false, to: MessageIndex.upperBound(peerId: peerId, namespace: Namespaces.Message.Cloud), limit: 10000)
                return (Set(messages.map { $0.id.id }), transaction.getThreadIndexHoles(peerId: peerId, threadId: Int64(top), namespace: Namespaces.Message.Cloud))
            } ?? (Set(), IndexSet())
            let truth = Set(self.withWorld { self.world.replies(chat, top: top).map { $0.id } })
            let missing = truth.filter { !stored.contains($0) && !holes.contains(Int($0)) && !refused(chat, $0) }.sorted()
            let ghosts = stored.filter { !truth.contains($0) && !holes.contains(Int($0)) }.sorted()
            if !missing.isEmpty {
                found.append(TruthDiscrepancy(kind: .missing, chat: chat, ids: missing, note: "thread \(top), outside its holes"))
            }
            if !ghosts.isEmpty {
                found.append(TruthDiscrepancy(kind: .ghost, chat: chat, ids: ghosts, note: "thread \(top), outside its holes"))
            }
        }
        for chat in self.openedPinned.sorted(by: { $0.peerId.toInt64() < $1.peerId.toInt64() }) {
            let peerId = chat.peerId
            let truth = Set(self.withWorld { self.world.existing(chat).filter { $0.pinned }.map { $0.id } })
            let (stored, inHole) = self.fixture.transaction { transaction -> (Set<Int32>, Set<Int32>) in
                var stored = Set<Int32>()
                transaction.withAllMessages(peerId: peerId, namespace: Namespaces.Message.Cloud, { message in
                    if message.tags.contains(.pinned) {
                        stored.insert(message.id.id)
                    }
                    return true
                })
                var inHole = Set<Int32>()
                for id in truth.union(stored) where transaction.getHole(containing: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id))[.tag(.pinned)] != nil {
                    inHole.insert(id)
                }
                return (stored, inHole)
            } ?? (Set(), Set())
            let missing = truth.filter { !stored.contains($0) && !inHole.contains($0) && !refused(chat, $0) }.sorted()
            let ghosts = stored.filter { !truth.contains($0) && !inHole.contains($0) }.sorted()
            if !missing.isEmpty {
                found.append(TruthDiscrepancy(kind: .missing, chat: chat, ids: missing, note: "pinned, outside the tag's holes"))
            }
            if !ghosts.isEmpty {
                found.append(TruthDiscrepancy(kind: .ghost, chat: chat, ids: ghosts, note: "pinned, outside the tag's holes"))
            }
        }
        return found
    }

    /// The app's chat list against the server's: every chat the world lists is listed, its index the world's top
    /// message, and no other chat is listed by a message. A chat listed with no message (index id 0: a channel the
    /// account is in stays in the list with no posts) is not extra. A chat whose top is, or was, a history-cleared
    /// service message is not judged (`historyClearIds`: whether the server keeps that message is unknown). A listed
    /// chat is in the server's list (the root or the archive), and the root list's pinned chats are the server's, in
    /// its order (M4).
    private func compareChatList() -> [TruthDiscrepancy] {
        var result: [TruthDiscrepancy] = []
        let refusedDeletions = self.withWorld { self.outboxRefusedDeletions() }
        let (worldPinned, archived) = self.withWorld { () -> ([PeerId], Set<TruthPeer>) in
            // A pinned chat with no top is in the pinned chats' answer (`truthDialogs(includesTopless:)`; owner,
            // 2026-11-03: "Server includes it"), so the app is told every pinned chat; the chat list (getDialogs) still
            // lists none with no top.
            return (self.world.pinned.map { $0.peerId }, self.world.archived)
        }
        let appPinned = (self.fixture.transaction { transaction -> [PeerId] in
            return transaction.getPinnedItemIds(groupId: .root).compactMap { item -> PeerId? in
                if case let .peer(peerId) = item {
                    return peerId
                }
                return nil
            }
        }) ?? []
        let pinnedPeers = Set(self.withWorld { self.world.pinned.map { $0.peerId } })
        // The outbox (M6b): the order is judged only when the app was told the newest made elsewhere and no definite
        // answer refused a pinned request (whose change the app then keeps alone, by design).
        let (pinnedJudged, refusedFolders) = self.withWorld { () -> (Bool, Set<TruthPeer>) in
            let refusedPinned = self.outboxRejections.contains { rejection in
                switch rejection.request {
                case .getPinnedDialogs, .reorderPinnedDialogs:
                    return true
                default:
                    return false
                }
            }
            var lastArchive: [TruthPeer: TruthOutboxChange] = [:]
            for change in self.outboxChanges {
                if case let .archive(chat, _) = change.kind {
                    lastArchive[chat] = change
                }
            }
            let refusedFolders = Set(lastArchive.filter { $0.value.local && self.outboxRejected($0.value) }.keys)
            return (!self.pinnedUntold && !refusedPinned, refusedFolders)
        }
        if pinnedJudged && (appPinned.contains(where: { !pinnedPeers.contains($0) }) || appPinned.filter({ worldPinned.contains($0) }) != worldPinned) {
            result.append(TruthDiscrepancy(kind: .wrongPinned, chat: nil, ids: [], note: "app \(appPinned), server \(worldPinned)"))
        }
        for chat in self.world.chats() {
            let (worldTop, cleared, clearIds) = self.withWorld { () -> (Int32?, Bool, Set<Int32>) in
                return (self.world.existing(chat).last?.id, self.world.clearedTop[chat] != nil, self.world.historyClearIds[chat] ?? [])
            }
            // A chat with a draft and no message is listed by the draft's time under the pseudo id 1 (Postbox's
            // `ChatListTable`, M6b's drafts): no message, as id 0 is.
            let appIndex = self.fixture.transaction { transaction -> (PeerGroupId, ChatListIndex, Bool)? in
                return transaction.getPeerChatListIndex(chat.peerId).map { ($0.0, $0.1, transaction.getMessage($0.1.messageIndex.id) != nil) }
            } ?? nil
            let appTop = appIndex.map { $0.2 ? $0.1.messageIndex.id.id : 0 }
            if (worldTop == nil && cleared) || appTop.map({ clearIds.contains($0) }) == true {
                continue
            }
            // A deletion or clear the app made that a definite answer refused leaves the server's top in place (M6b).
            if let worldTop, let refused = refusedDeletions[chat], refused.ids.contains(worldTop) || worldTop <= refused.upTo {
                continue
            }
            if let appGroup = appIndex?.0, worldTop != nil, !refusedFolders.contains(chat), appGroup != (archived.contains(chat) ? Namespaces.PeerGroup.archive : .root) {
                result.append(TruthDiscrepancy(kind: .wrongFolder, chat: chat, ids: [], note: "app \(appGroup)"))
            }
            switch (appTop, worldTop) {
            case (nil, .some):
                result.append(TruthDiscrepancy(kind: .unlisted, chat: chat, ids: [], note: ""))
            case let (.some(app), nil) where app != 0:
                result.append(TruthDiscrepancy(kind: .extraListed, chat: chat, ids: [app], note: ""))
            case let (.some(app), .some(world)) where app != world:
                result.append(TruthDiscrepancy(kind: .wrongTop, chat: chat, ids: [app, world], note: ""))
            default:
                break
            }
        }
        return result
    }
}

extension TruthLogEntry {
    /// The channel whose log holds the entry, nil for the account's.
    var channelId: Int64? {
        let chat: TruthPeer
        switch self.event {
        case let .newMessage(message), let .edit(message):
            chat = message.chat
        case let .delete(deleted, _):
            chat = deleted
        case let .read(read, _, _):
            chat = read
        case let .readTopic(forum, _, _):
            chat = forum
        case let .readContents(read, _, _):
            chat = read
        case let .reaction(reacted, _):
            chat = reacted
        case let .pollVote(voted, _):
            chat = voted
        case .folder, .pinnedOrder, .draft, .chatFolders, .stickerSets, .story, .savedPinnedOrder, .refresh:
            // The outbox's (M6b), the chat folders' (decision 4), the sticker sets' (decision 6) and the refresh
            // machine's entries' (launch sync time, Part 4a): the account's.
            return nil
        }
        if case let .channel(id) = chat {
            return id
        }
        return nil
    }
}

/// The push the server sends the running app for `entry`: `updateShortMessage` / `updateShortChatMessage` for a new
/// private-chat or basic-group message, `updates` with the update otherwise (seq 0: no seq to check).
/// The seq of a push of an event made elsewhere with no pts: the world's, which `noteSide` just moved, with
/// `TruthShape.differenceCarries` (the owner's Q5 answer); 0 (unsequenced) without, as always.
func truthSideSeq(_ world: TruthWorld) -> Int32 {
    return world.shape.differenceCarries ? world.seq : 0
}

/// Unread counters: `updateChannelReadMessagesContents` (`top_msg_id` flags.0 in a forum topic).
func truthChannelReadContents(channelId: Int64, topic: Int32?, ids: [Int32]) -> Api.Update {
    return .updateChannelReadMessagesContents(.init(flags: topic != nil ? (1 << 0) : 0, channelId: channelId, topMsgId: topic, savedPeerId: nil, messages: ids))
}

/// Unread counters: `updateMessageReactions` of a message's current reactions, with its forum topic (`top_msg_id`
/// flags.0); nil when the message is gone or nobody reacted.
func truthReactionUpdate(_ chat: TruthPeer, id: Int32, world: TruthWorld) -> Api.Update? {
    guard let message = world.message(chat, id), let reactions = TruthApi.reactions(message) else {
        return nil
    }
    let topic: Int32? = world.isForum(chat) ? world.topicId(of: message) : nil
    return .updateMessageReactions(.init(flags: topic != nil ? (1 << 0) : 0, peer: TruthApi.peer(chat), msgId: id, topMsgId: topic, savedPeerId: nil, reactions: reactions))
}

/// Unread counters: a vote on the account's poll, `updateMessagePoll` naming its message (`peer`, `msg_id` flags.1) with
/// its results.
func truthPollUpdate(_ chat: TruthPeer, id: Int32, world: TruthWorld) -> Api.Update? {
    guard let message = world.message(chat, id), message.poll else {
        return nil
    }
    return .updateMessagePoll(.init(flags: 1 << 1, peer: TruthApi.peer(chat), msgId: id, topMsgId: nil, pollId: TruthApi.pollId(message), poll: nil, results: TruthApi.pollResults(message)))
}

/// The chat an event is about, when it is about one chat's messages (the counters judgment's excuses).
func truthEventChat(_ event: TruthEvent?) -> TruthPeer? {
    switch event {
    case let .newMessage(message)?, let .edit(message)?:
        return message.chat
    case let .delete(chat, _)?, let .readContents(chat, _, _)?, let .reaction(chat, _)?, let .pollVote(chat, _)?:
        return chat
    case let .read(chat, _, _)?:
        return chat
    default:
        return nil
    }
}

func truthPush(_ entry: TruthLogEntry, world: TruthWorld) -> Api.Updates {
    switch entry.event {
    case let .newMessage(message):
        // A message with media (an account's poll, unread counters) is never pushed short: the server sends it whole, as
        // `updateNewMessage` (pushed short, the app stored a poll without its media, so no vote could reach it).
        if message.poll && !message.chat.isChannel {
            return StateSyncApi.updates([StateSyncApi.updateNewMessage(TruthApi.message(message), pts: entry.pts, ptsCount: entry.ptsCount)], users: TruthApi.users(world), chats: TruthApi.chats(world), date: message.date, seq: 0)
        }
        switch message.chat {
        case let .user(userId):
            let flags: Int32 = (message.outgoing ? (1 << 1) : 0) | (message.customEmoji.isEmpty ? 0 : (1 << 7)) | (message.mentioned ? (1 << 4) : 0) | (message.mentionUnseen ? (1 << 5) : 0)
            return .updateShortMessage(.init(flags: flags, id: message.id, userId: userId, message: message.text, pts: entry.pts, ptsCount: entry.ptsCount, date: message.date, fwdFrom: nil, viaBotId: nil, replyTo: nil, entities: TruthApi.customEmojiEntities(message), ttlPeriod: nil))
        case let .chat(chatId):
            let flags: Int32 = (message.outgoing ? (1 << 1) : 0) | (message.customEmoji.isEmpty ? 0 : (1 << 7)) | (message.mentioned ? (1 << 4) : 0) | (message.mentionUnseen ? (1 << 5) : 0)
            return .updateShortChatMessage(.init(flags: flags, id: message.id, fromId: message.fromUserId ?? TruthWorld.accountId, chatId: chatId, message: message.text, pts: entry.pts, ptsCount: entry.ptsCount, date: message.date, fwdFrom: nil, viaBotId: nil, replyTo: nil, entities: TruthApi.customEmojiEntities(message), ttlPeriod: nil))
        case .channel:
            return StateSyncApi.updates([StateSyncApi.updateNewChannelMessage(TruthApi.message(message), pts: entry.pts, ptsCount: entry.ptsCount)], users: TruthApi.users(world), chats: TruthApi.chats(world), date: message.date, seq: 0)
        case .selfUser:
            // A saved message (M5c): `updateNewMessage`, as the server sends the account's own messages.
            return StateSyncApi.updates([StateSyncApi.updateNewMessage(TruthApi.message(message), pts: entry.pts, ptsCount: entry.ptsCount)], users: TruthApi.users(world), chats: TruthApi.chats(world), date: message.date, seq: 0)
        }
    case let .edit(message):
        let update: Api.Update
        if message.chat.isChannel {
            update = .updateEditChannelMessage(.init(message: TruthApi.message(message), pts: entry.pts, ptsCount: entry.ptsCount))
        } else {
            update = .updateEditMessage(.init(message: TruthApi.message(message), pts: entry.pts, ptsCount: entry.ptsCount))
        }
        return StateSyncApi.updates([update], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
    case let .delete(chat, ids):
        if case let .channel(channelId) = chat {
            return StateSyncApi.updates([StateSyncApi.updateDeleteChannelMessages(channelId: channelId, messages: ids, pts: entry.pts, ptsCount: entry.ptsCount)], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
        }
        return StateSyncApi.updateShort(.updateDeleteMessages(.init(messages: ids, pts: entry.pts, ptsCount: entry.ptsCount)), date: world.date)
    case let .read(chat, outbox, maxId):
        // A read elsewhere (M6a): a private chat's or basic group's in the account's pts; a channel's carries the
        // channel's pts, which it does not move.
        if case let .channel(channelId) = chat {
            let update: Api.Update
            if outbox {
                update = .updateReadChannelOutbox(.init(channelId: channelId, maxId: maxId))
            } else {
                update = .updateReadChannelInbox(.init(flags: 0, folderId: nil, channelId: channelId, maxId: maxId, stillUnreadCount: world.unreadAbove(chat, maxId), pts: world.channelPts[channelId] ?? 0))
            }
            return StateSyncApi.updates([update], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
        }
        return StateSyncApi.updateShort(truthReadUpdate(chat, outbox: outbox, maxId: maxId, pts: entry.pts, ptsCount: entry.ptsCount, world: world), date: world.date)
    case let .readContents(chat, topic, ids):
        // Unread counters: a read of contents elsewhere, a channel's with no pts.
        if case let .channel(channelId) = chat {
            return StateSyncApi.updates([truthChannelReadContents(channelId: channelId, topic: topic, ids: ids)], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
        }
        return StateSyncApi.updateShort(.updateReadMessagesContents(.init(flags: 0, messages: ids, pts: entry.pts, ptsCount: entry.ptsCount, date: nil)), date: world.date)
    case let .reaction(chat, id):
        // Unread counters: a reaction, with no pts.
        let updates: [Api.Update] = truthReactionUpdate(chat, id: id, world: world).map { [$0] } ?? []
        return StateSyncApi.updates(updates, users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
    case let .pollVote(chat, id):
        // Unread counters: a vote on the account's poll, with no pts.
        let updates: [Api.Update] = truthPollUpdate(chat, id: id, world: world).map { [$0] } ?? []
        return StateSyncApi.updates(updates, users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
    case let .readTopic(forum, topic, maxId):
        guard case let .channel(channelId) = forum else {
            preconditionFailure("truth world: a topic read of \(forum)")
        }
        return StateSyncApi.updates([.updateReadChannelDiscussionInbox(.init(flags: 0, channelId: channelId, topMsgId: topic, readMaxId: maxId, broadcastId: nil, broadcastPost: nil))], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
    case .folder:
        // The outbox (M6b): chats moved to or from the archive, in the account's pts.
        return StateSyncApi.updates([truthFolderUpdate(entry)], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
    case let .pinnedOrder(order):
        return StateSyncApi.updates([.updatePinnedDialogs(.init(flags: 1 << 0, folderId: nil, order: order.map { .dialogPeer(.init(peer: TruthApi.peer($0))) }))], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
    case let .draft(chat, text):
        let draft: Api.DraftMessage = text.isEmpty ? .draftMessageEmpty(.init(flags: 1 << 0, date: world.date, aiStyle: nil)) : .draftMessage(.init(flags: 0, replyTo: nil, message: text, entities: nil, media: nil, date: world.date, effect: nil, suggestedPost: nil, richMessage: nil, aiStyle: nil))
        return StateSyncApi.updates([.updateDraftMessage(.init(flags: 0, peer: TruthApi.peer(chat), topMsgId: nil, savedPeerId: nil, draft: draft))], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
    case let .chatFolders(push):
        // Chat folders (decision 4): `updateDialogFilter` (no filter: deleted), `updateDialogFilterOrder`,
        // `updateDialogFilters`.
        let update: Api.Update
        switch push {
        case let .folder(id, folder):
            update = .updateDialogFilter(.init(flags: folder == nil ? 0 : 1 << 0, id: id, filter: folder.map(TruthApi.dialogFilter)))
        case let .order(order):
            update = .updateDialogFilterOrder(.init(order: order))
        case .changed:
            update = .updateDialogFilters
        }
        return StateSyncApi.updates([update], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
    case let .stickerSets(push):
        // Stickers and custom emoji (decision 6): `updateStickerSets` (emojis: flags.1), `updateStickerSetsOrder`.
        let update: Api.Update
        switch push {
        case let .changed(kind):
            update = .updateStickerSets(.init(flags: kind == .emoji ? (1 << 1) : 0))
        case let .order(kind, order):
            update = .updateStickerSetsOrder(.init(flags: kind == .emoji ? (1 << 1) : 0, order: order))
        }
        return StateSyncApi.updates([update], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
    case let .story(key, deleted):
        // Stories (decision 5): `updateStory`, with the item, or `storyItemDeleted`.
        let item: Api.StoryItem
        if !deleted, let story = world.story(key) {
            item = TruthApi.storyItem(story)
        } else {
            item = .storyItemDeleted(.init(id: key.id))
        }
        return StateSyncApi.updates([.updateStory(.init(peer: .peerUser(.init(userId: key.peer)), story: item))], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
    case let .savedPinnedOrder(order):
        // Pinned saved chats (decision 7): `updatePinnedSavedDialogs`.
        return StateSyncApi.updates([.updatePinnedSavedDialogs(.init(flags: 1 << 0, order: order.map { .dialogPeer(.init(peer: .peerUser(.init(userId: $0)))) }))], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: truthSideSeq(world))
    case let .refresh(entry):
        // The refresh machine's entries (launch sync time, Part 4a): `updateAttachMenuBots`, `updateConfig`, unsequenced.
        let update: Api.Update = entry == .appConfiguration ? .updateConfig : .updateAttachMenuBots
        return StateSyncApi.updates([update], users: TruthApi.users(world), chats: TruthApi.chats(world), date: world.date, seq: 0)
    }
}
