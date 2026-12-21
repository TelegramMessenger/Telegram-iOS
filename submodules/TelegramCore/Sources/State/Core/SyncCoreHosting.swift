import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// What the executors and the state manager call on a Lean sync core host (the one machine's phase B, Task 2):
/// `SyncCoreHost` (`ios_lean_sync_core` 1, eleven machines side by side) and `SyncCoreHost2` (value 2, the one step).
/// Its members are `SyncCoreHost`'s, with its signatures; the five it calls with default arguments are below.
protocol SyncCoreHosting: AnyObject {
    var impl: AccountStateManager.Impl? { get set }
    var chainEndPts: Int32? { get set }
    var firstLaunchPages: [UInt64: SyncCoreFirstLaunchPage] { get set }
    var historyPendingReferences: PendingMessageReferences? { get }
    var kind: SyncCorePolicyKind { get }
    var priorityCapReleases: Int { get }
    var priorityHeld: Bool { get }
    var priorityPhase: SyncCorePriorityStatus { get }
    var recorder: SyncCoreRecorder { get }
    var referencePolicy: SyncReferencePolicy { get }
    var refsOpenPeers: Set<PeerId> { get }
    var refsSkeletons: SyncCoreRefsSkeletons { get }
    var resetCount: Int { get set }
    var runningPoll: (token: SyncCoreToken, id: NetworkRequestId)? { get set }

    func addBarrierSubscriber(id: Int32, _ f: @escaping ([MessageId]) -> Void)
    func addCustom(id: Int32, signal: Signal<Void, NoError>)
    func addPrebuilt(_ finalState: AccountFinalState, completion: @escaping () -> Void)
    func askChannelResets(_ channelIds: [Int64], tops: [Int64: SyncCoreChannelTop])
    func askOwedChannelResets(_ channelIds: [Int64])
    func beginChannelRead()
    func chainEndTaken() -> Bool
    func channelInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func channelResetsEnded(events: AccountFinalStateEvents?)
    func chatListInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func counterFillDelay(_ key: MessageCounterKey) -> Double
    func counterFillEnded(_ key: MessageCounterKey)
    func counterFillRaced(_ key: MessageCounterKey)
    func counterReadAllEnded(_ key: MessageCounterKey, remaining: MessageCounterStoredReadAll?)
    func countersInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func enableRefresh()
    func endChannelRead()
    func feed(_ input: SyncCoreInput)
    func feedChannel(_ input: SyncCoreChannelInput)
    func feedChatList(_ input: SyncCoreChatListInput)
    func feedCounters(_ input: SyncCoreCountersInput)
    func feedHistory(_ input: SyncCoreHistoryInput)
    func feedOutbox(_ input: SyncCoreOutboxInput)
    func feedReadState(_ input: SyncCoreReadStateInput)
    func feedRefresh(_ input: SyncCoreRefreshInput)
    func feedRefs(_ input: SyncCoreRefsInput)
    func feedTopicList(_ input: SyncCoreTopicListInput)
    func fillMessageCounter(key: MessageCounterKey, range: ClosedRange<Int32>, completion: @escaping () -> Void)
    func fillOpenerHole(_ viewEntry: MessageHistoryHolesViewEntry, occupied: Bool, completion: @escaping (FetchMessageHistoryHoleResult?) -> Void)
    func fillSparseHole(_ viewEntry: MessageHistoryHolesViewEntry, completion: @escaping (FetchMessageHistoryHoleResult?) -> Void)
    func historyFillCommitted(_ entry: SyncCoreHistoryEntry, result: FetchMessageHistoryHoleResult?, committed: SyncCoreHistoryCommitResult)
    func historyFillEnded(_ entry: MessageHistoryHolesViewEntry)
    func historyInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func inFlight(_ token: SyncCoreToken) -> MetaDisposable
    func launch(foreground: Signal<Bool, NoError>, connected: Signal<Bool, NoError>)
    func outboxInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func poll(completion: @escaping () -> Void)
    func pollFinished(_ token: SyncCoreToken)
    func priorityFirstPageRead(entries: [SyncCoreFirstPageEntry], holeAbove: Bool, thenChainEnded: Int?)
    func pushed(_ groups: [UpdateGroup])
    func readStateCommitEnded(_ slot: SyncCoreReadStateSlot, stored: SyncCoreReadStateStored?)
    func readStateInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func recordCounterReadAllSent(_ key: MessageCounterKey, _ stored: MessageCounterStoredReadAll?)
    func recordOutboxAnswer(_ token: SyncCoreToken, _ record: SyncCoreOutboxRecord)
    func refreshInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func refreshTailEnded(_ token: SyncCoreToken)
    func refreshTriggered(by updates: [Api.Update])
    func refsInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func refsStoredChanged(_ work: [SyncCoreRefsWork])
    func removeBarrierSubscriber(id: Int32)
    func resetChannelsNow(_ channelIds: [Int64])
    func resetHistoryPeer(_ peerId: PeerId)
    func setPendingMessageReferences(_ references: PendingMessageReferences)
    func showChatListHoles(_ entries: [ChatListHolesEntry])
    func showHistoryHoles(_ entries: Set<MessageHistoryHolesViewEntry>, pendingReferences: PendingMessageReferences?)
    func showHistoryValidations(view: Int32, batches: [SyncCoreHistoryValidation])
    func showMessageCounters(context: Int, keys: Set<MessageCounterKey>)
    func showOutboxEntries(tag: SyncCoreOutboxTag, entries: [SyncCoreOutboxStoredEntry], flush: Bool, runner: SyncCoreOutboxRunner)
    func showPreloadHoles(_ entries: [MessageHistoryHolesViewEntry])
    func showReadStates(_ stored: [SyncCoreReadStateSlot: SyncCoreReadStateStored], threads: Bool)
    func showStoredReadAlls(kind counterKind: MessageCounterKind, stored: [MessageCounterKey: MessageCounterStoredReadAll])
    func showThreadHole(context: Int, entry: MessageHistoryHolesViewEntry?)
    func showTopicListHoles(_ entries: [ForumTopicListHolesEntry])
    func startOthers(storedChatListHoles: Set<SyncCoreChatListHoleKey>?)
    func stopOutbox(tag: SyncCoreOutboxTag)
    func takeCounterReadAllSent(_ key: MessageCounterKey) -> MessageCounterStoredReadAll?
    func tearDown()
    func topicListInFlight(_ token: SyncCoreToken) -> MetaDisposable
    func wantChatListHoleAgain(_ hole: SyncCoreChatListHole)
    func wantTopicListHoleAgain(_ hole: SyncCoreTopicListHole)
    func whenChannelWorkSettled(includingTimers: Bool, _ f: @escaping () -> Void)
    func whenHistoryFillEnded(_ entry: MessageHistoryHolesViewEntry, _ f: @escaping () -> Void)

    /// The one machine's: the executors hand a page's channel positions over with its commit (`pageCommitted`).
    var observes: Bool { get }
    func pageCommitted(_ commit: SyncCoreSyncInput, positions: [SyncCoreOnePosition])
}

extension SyncCoreHosting {
    var observes: Bool {
        return false
    }

    func pageCommitted(_ commit: SyncCoreSyncInput, positions: [SyncCoreOnePosition]) {
        preconditionFailure("a host that does not observe pages was handed one")
    }

    func askChannelResets(_ channelIds: [Int64]) {
        self.askChannelResets(channelIds, tops: [:])
    }

    func launch(foreground: Signal<Bool, NoError>) {
        self.launch(foreground: foreground, connected: .single(true))
    }

    func priorityFirstPageRead(entries: [SyncCoreFirstPageEntry], holeAbove: Bool) {
        self.priorityFirstPageRead(entries: entries, holeAbove: holeAbove, thenChainEnded: nil)
    }

    func startOthers() {
        self.startOthers(storedChatListHoles: nil)
    }

    func whenChannelWorkSettled(_ f: @escaping () -> Void) {
        self.whenChannelWorkSettled(includingTimers: false, f)
    }
}
