import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

/// Which poller a getDifference attempt serves (state-sync spec 3.3). `AccountStateManager.Impl`'s
/// `fetchAndApplyDifference(policy:)` runs one attempt for either and comes to one `DifferenceOutcome`; what follows
/// it is the caller's: the `fetchDifference` operation's completion, or `standalonePollDifference`'s `Bool`.
///
/// | | `.mainApp` (the `fetchDifference` operation) | `.notificationExtension` (`standalonePollDifference`) |
/// | --- | --- | --- |
/// | stored state | one transaction reads the state, its invalidated channels, `ios_disable_parallel_channel_reset_v2` and `pts_total_limit`; then a hop to the manager's queue | `stateView`, waiting until it holds an `AuthorizedAccountState`, once (`take(1)`); no hop |
/// | `pts_total_limit` | the value that transaction read, for every retry of the request | read in a transaction of its own before every try of the request |
/// | `date` sent, replay | the stored date, `.verified` | `Int32.max`, `.verifiedKeepingStoredDate` |
/// | channel resets | asynchronous (`addAsyncResetChannels`): the invalidated channels of an earlier run when the request is made, the difference's own once its final state is built; with `ios_disable_parallel_channel_reset_v2` the invalidated channels are not read and the difference's are reset inline | inline, in the final state |
/// | differenceTooLong | `.tooLong`; the caller resets the account (consecutive-reset backoff) and polls again in the same cycle | `.tooLong`, logged; nothing is written, the app resets (Q3) |
/// | log | `DifferenceChainLog.noteRequest` and `logDifferenceAnswer` here; the caller logs the chain's end | the differenceTooLong line |
/// | events | the caller dispatches them | the caller drops them |
/// | no inner state | `updates.getState`, written into the stored account state when there is one; `.noInnerState` | `.noInnerState`; nothing is fetched |
///
/// The rest is shared: the request (`requestDifference`), AUTH_KEY_DUPLICATED as `.authKeyDuplicated` with every
/// other error retried (`retryingDifferenceRequest`), and the answer's replay (`applyDifferenceAnswer`), including
/// `.stateChangedMeanwhile` and `.replayRejected`.
enum DifferencePolicy {
    case mainApp
    case notificationExtension

    /// The `date` updates.getDifference sends. The extension sends `Int32.max` and keeps the stored date when it
    /// replays the answer (`replayPolicy`).
    func requestDate(storedDate: Int32) -> Int32 {
        switch self {
        case .mainApp:
            return storedDate
        case .notificationExtension:
            return Int32.max
        }
    }

    /// How an applied difference is replayed (`FinalStateReplayer.applyReplay`).
    var replayPolicy: ReplayPolicy {
        switch self {
        case .mainApp:
            return .verified
        case .notificationExtension:
            return .verifiedKeepingStoredDate
        }
    }
}

/// The validity marker of an `invalidatedChannels` record a refused difference replay leaves (`recordRefusedInlineChannelResets`;
/// old seed 1 of the iterate gate, owner, 2026-11-04: "Record invalidated (Recommended)"). The main app's poll reads every
/// record whose marker is not its launch's (`currentValidityMarker`, never this one): the launch's own records are the
/// channel resets it has under way, an earlier launch's are left over. This one is neither: the extension, which writes
/// most of them, has no launch marker of the app's, and the app's next poll in the same launch must read them.
let refusedReplayChannelResetMarker: Int64 = 0

/// What the main app's poll reads before its request, in one transaction (`fetchAndApplyDifference(.mainApp)`, and the
/// core path's `readPollInputs`): the stored state, `ios_disable_parallel_channel_reset_v2`, the `pts_total_limit` it
/// sends (audit Q14) and the channels an earlier launch left invalidated (none read while the key is set), or, while it
/// is set, only those a refused replay recorded (`recordedChannels`), which the poll resets in a step of its own.
struct MainAppPollRead {
    let state: AuthorizedAccountState?
    let disablesParallelChannelReset: Bool
    let ptsTotalLimit: Int32?
    let invalidatedChannels: [(peer: Peer, pts: Int32?)]
    let recordedChannels: [(peer: Peer, pts: Int32?)]

    init(transaction: Transaction, currentValidityMarker: Int64) {
        let state = transaction.getState() as? AuthorizedAccountState

        var disableParallelChannelReset = false
        if let appConfig = transaction.getPreferencesEntry(key: PreferencesKeys.appConfiguration)?.get(AppConfiguration.self), let data = appConfig.data {
            if let _ = data["ios_disable_parallel_channel_reset_v2"] {
                disableParallelChannelReset = true
            }
        }

        let ptsTotalLimit = currentPtsTotalLimit(transaction: transaction)

        var invalidatedChannels: [(peer: Peer, pts: Int32?)] = []
        var recordedChannels: [(peer: Peer, pts: Int32?)] = []
        if let state = state {
            for record in state.invalidatedChannels {
                if !disableParallelChannelReset {
                    if record.validityMarker != currentValidityMarker {
                        if let peer = transaction.getPeer(record.peerId) {
                            invalidatedChannels.append((peer, record.pts))
                        }
                    }
                } else if record.validityMarker == refusedReplayChannelResetMarker {
                    if let peer = transaction.getPeer(record.peerId) {
                        recordedChannels.append((peer, record.pts))
                    }
                }
            }
        }

        self.state = state
        self.disablesParallelChannelReset = disableParallelChannelReset
        self.ptsTotalLimit = ptsTotalLimit
        self.invalidatedChannels = invalidatedChannels
        self.recordedChannels = recordedChannels
    }
}

/// updates.getDifference from `state`, with the `date` `policy` sends and `pts_total_limit` when there is one: flags.0
/// marks it present (audit Q14); a set bit with no value cannot be serialized, and a value without the bit is not
/// sent. Builds the request; nothing is sent before the signal is started. The main app's account network notes each
/// start and its first answer or error in its launch timeline (`LaunchSyncTimeline`; a retry is a poll of its own).
/// `started` gets the request's id when it is handed to the network (`Network.request`), in the signal's start.
func requestDifference(network: Network, from state: AuthorizedAccountState.State, ptsTotalLimit: Int32?, policy: DifferencePolicy, started: ((NetworkRequestId) -> Void)? = nil) -> Signal<Api.updates.Difference, MTRpcError> {
    let flags: Int32 = ptsTotalLimit != nil ? (1 << 0) : 0
    // The account's first poll of the process is the main session's launch lead (launch sync time, Part 3).
    let request = network.request(Api.functions.updates.getDifference(flags: flags, pts: state.pts, ptsLimit: nil, ptsTotalLimit: ptsTotalLimit, date: policy.requestDate(storedDate: state.date), qts: state.qts, qtsLimit: nil), asLaunchLead: true, started: started)
    guard let launchTimeline = network.launchTimeline else {
        return request
    }
    return Signal { subscriber in
        launchTimeline.notePollQueued()
        return request.start(next: { value in
            launchTimeline.notePollAnswered()
            subscriber.putNext(value)
        }, error: { error in
            launchTimeline.notePollAnswered()
            subscriber.putError(error)
        }, completed: {
            subscriber.putCompletion()
        })
    }
}

/// `request` with 406 AUTH_KEY_DUPLICATED as nil and every other error retried (`retryRequest`, which never gives up),
/// so a getDifference attempt always comes to an answer. nil is `DifferenceOutcome.authKeyDuplicated` (Q2): the key is
/// dead, and retrying cannot help.
func retryingDifferenceRequest(_ request: Signal<Api.updates.Difference, MTRpcError>) -> Signal<Api.updates.Difference?, NoError> {
    return request
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.updates.Difference?, MTRpcError> in
        if error.errorCode == 406 && error.errorDescription == "AUTH_KEY_DUPLICATED" {
            return .single(nil)
        } else {
            return .fail(error)
        }
    }
    |> retryRequest
}

/// What getDifference's answer comes to, for either policy. nil (AUTH_KEY_DUPLICATED) and differenceTooLong apply
/// nothing here: `.authKeyDuplicated`, `.tooLong` (the main app's reset is its caller's). Any other answer is built
/// into a final state over a snapshot of the stored state, which must still be the state the request was made from
/// (`authorizedState`; otherwise `.stateChangedMeanwhile`), and replayed under `policy.replayPolicy` after a hop to
/// `queue`: `.applied`, or `.replayRejected` when the replay's verification refuses it.
///
/// `asyncResetChannels` is `finalStateWithDifference`'s: nil resets the difference's channels inline.
/// `possiblyDeliveredMessagesUniqueIds` is read on `queue` just before the replay's transaction: the manager's
/// `removePossiblyDeliveredMessagesUniqueIds`, empty once the manager is gone.
func applyDifferenceAnswer(_ answer: Api.updates.Difference?, requestedFrom authorizedState: AuthorizedAccountState.State, policy: DifferencePolicy, accountPeerId: PeerId, postbox: Postbox, network: Network, queue: Queue, replayer: FinalStateReplayer, asyncResetChannels: (([(peer: Peer, pts: Int32?)]) -> Void)?, possiblyDeliveredMessagesUniqueIds: @escaping () -> [Int64: PeerId]) -> Signal<DifferenceOutcome, NoError> {
    guard let difference = answer else {
        return .single(.authKeyDuplicated)
    }
    switch difference {
    case let .differenceTooLong(differenceTooLongData):
        // The main app's poll resets to the pts the answer carries (its completion); the extension leaves the reset
        // to the app (Q3).
        return .single(.tooLong(replyPts: differenceTooLongData.pts))
    default:
        let isSlice: Bool
        if case .differenceSlice = difference {
            isSlice = true
        } else {
            isSlice = false
        }
        let mediaBox = postbox.mediaBox
        return initialStateWithDifference(postbox: postbox, difference: difference)
        |> mapToSignal { state -> Signal<DifferenceOutcome, NoError> in
            guard let state = state else {
                return .single(.stateChangedMeanwhile)
            }
            if state.initialState.state != authorizedState {
                Logger.shared.log("State", "pollDifference initial state \(authorizedState) != current state \(state.initialState.state)")
                return .single(.stateChangedMeanwhile)
            } else {
                return finalStateWithDifference(accountPeerId: accountPeerId, postbox: postbox, network: network, state: state, difference: difference, asyncResetChannels: asyncResetChannels)
                |> deliverOn(queue)
                |> mapToSignal { finalState -> Signal<DifferenceOutcome, NoError> in
                    if !finalState.state.preCachedResources.isEmpty {
                        for (resource, data) in finalState.state.preCachedResources {
                            mediaBox.storeResourceData(resource.id, data: data)
                        }
                    }
                    let removePossiblyDeliveredMessagesUniqueIds = possiblyDeliveredMessagesUniqueIds()
                    return postbox.transaction { transaction -> DifferenceOutcome in
                        let replayedState = replayer.applyReplay(finalState, policy: policy.replayPolicy, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, transaction: transaction)

                        if let replayedState = replayedState {
                            // The channels it reset inline were recorded ahead of the reset; applied, they are done.
                            dropInlineChannelResetRecords(transaction: transaction, peerIds: finalState.inlineChannelResets.map { $0.peerId })
                            return .applied(replayedState, isSlice: isSlice)
                        } else {
                            return .replayRejected
                        }
                    }
                    |> mapToSignal { outcome -> Signal<DifferenceOutcome, NoError> in
                        // A refused replay drops the channels it reset inline with it, and the next poll, from a moved
                        // state, may no longer name them: they are recorded for it, in a transaction of their own.
                        guard case .replayRejected = outcome, !finalState.inlineChannelResets.isEmpty else {
                            return .single(outcome)
                        }
                        return recordRefusedInlineChannelResets(postbox: postbox, channels: finalState.inlineChannelResets)
                        |> map { _ -> DifferenceOutcome in
                            return outcome
                        }
                    }
                }
            }
        }
    }
}

/// Records the channels a refused difference replay had reset inline (`AccountFinalState.inlineChannelResets`) in the
/// stored account state's `invalidatedChannels`, marked `refusedReplayChannelResetMarker`, so that the main app's next
/// poll resets them: through `ChannelResetCoordinator`, or with `ios_disable_parallel_channel_reset_v2` in a step of its
/// own (`resetRecordedChannelsInline`). A channel that already has a record keeps it: it is reset either way. Not an
/// account reset (the extension never resets the account), and nothing else of the state changes.
func recordRefusedInlineChannelResets(postbox: Postbox, channels: [(peerId: PeerId, pts: Int32?)]) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        recordInlineChannelResets(transaction: transaction, channels: channels, what: "difference replay refused: channels reset inline")
    }
}

/// The extension's budget gap (M7 ledger; the owner, 2026-11-06: "Let's resolve The extension's budget gap"): the
/// channels a difference resets inline (the extension's poll; the app's with `ios_disable_parallel_channel_reset_v2`),
/// recorded as `recordRefusedInlineChannelResets` records them, in a transaction of their own before the reset's request.
/// A poll that ends before its replay (the extension's time budget disposes it once `getPeerDialogs` is in flight)
/// leaves them for the app's next poll, which, from a state another writer moved past the update, is no longer told of
/// them. The replay that applies the reset drops them (`dropInlineChannelResetRecords`); a refused one keeps them.
func recordInlineChannelResetsAhead(postbox: Postbox, channels: [(peerId: PeerId, pts: Int32?)]) -> Signal<Void, NoError> {
    return postbox.transaction { transaction -> Void in
        recordInlineChannelResets(transaction: transaction, channels: channels, what: "channels to reset inline")
    }
}

private func recordInlineChannelResets(transaction: Transaction, channels: [(peerId: PeerId, pts: Int32?)], what: String) {
    guard let state = transaction.getState() as? AuthorizedAccountState else {
        return
    }
    var invalidatedChannels = state.invalidatedChannels
    var added: [PeerId] = []
    for channel in channels where !invalidatedChannels.contains(where: { $0.peerId == channel.peerId }) {
        invalidatedChannels.append(AuthorizedAccountState.InvalidatedChannel(peerId: channel.peerId, pts: channel.pts, validityMarker: refusedReplayChannelResetMarker))
        added.append(channel.peerId)
    }
    Logger.shared.log("State", "\(what) recorded for the next poll \(added), already recorded \(channels.map { $0.peerId }.filter { !added.contains($0) })")
    if !added.isEmpty {
        transaction.setState(state.withInvalidatedChannels(invalidatedChannels))
    }
}

/// Drops the `refusedReplayChannelResetMarker` records of `peerIds`, in the transaction of the replay that applied their
/// inline reset (`recordInlineChannelResetsAhead`). Records with another marker stay with their own reset.
func dropInlineChannelResetRecords(transaction: Transaction, peerIds: [PeerId]) {
    guard !peerIds.isEmpty, let state = transaction.getState() as? AuthorizedAccountState else {
        return
    }
    let remaining = state.invalidatedChannels.filter { record in
        return !(record.validityMarker == refusedReplayChannelResetMarker && peerIds.contains(record.peerId))
    }
    if remaining.count != state.invalidatedChannels.count {
        transaction.setState(state.withInvalidatedChannels(remaining))
    }
}
