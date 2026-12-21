import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

// What crosses to the Lean core as content (`SyncCore.Handle`): the Swift objects behind its handles, and the
// classification that turns today's update groups and answers into the core's inputs (the M2a plan's decision 7: the
// core reads spans, `updateWebPage` and the groups' sequence fields; everything else stays content). A handle's object
// is released on whichever thread drops it last, so every box is immutable.

/// One update of a pushed group: the record's content.
final class SyncCoreUpdateBox {
    let update: Api.Update

    init(update: Api.Update) {
        self.update = update
    }
}

/// A pushed container's chats and users, which an applied span merges (`mergeChats`, `mergeUsers`).
final class SyncCorePeersBox {
    let users: [Api.User]
    let chats: [Api.Chat]

    init(users: [Api.User], chats: [Api.Chat]) {
        self.users = users
        self.chats = chats
    }
}

/// A push's groups as `UpdateMessageService` made them: the batch executor's snapshot reads them all, and their
/// `updateChannelPts` groups become synthetic channel updates.
final class SyncCoreGroupsBox {
    let groups: [UpdateGroup]

    init(groups: [UpdateGroup]) {
        self.groups = groups
    }
}

/// A getDifference answer, which the difference executor builds its final state from, and when its request went out
/// (`FetchedAnswerAge`'s clock): an edit recorded since then replaces a channel's carried top message before it is
/// stored (`ChannelTooLongTopPolicy.storeCarriedMessage`).
final class SyncCoreDifferenceBox {
    let difference: Api.updates.Difference
    let sentAt: Double

    init(difference: Api.updates.Difference, sentAt: Double) {
        self.difference = difference
        self.sentAt = sentAt
    }
}

/// A replayed state's events.
final class SyncCoreEventsBox {
    let events: AccountFinalStateEvents

    init(events: AccountFinalStateEvents) {
        self.events = events
    }
}

/// The incoming message ids an event delivery delivered, for the barrier's subscribers.
final class SyncCoreIncomingBox {
    let messageIds: [MessageId]

    init(messageIds: [MessageId]) {
        self.messageIds = messageIds
    }
}

/// A final state built outside the queue (`addReplayAsynchronouslyBuiltFinalState`) and its caller's completion.
final class SyncCorePrebuiltBox {
    let finalState: AccountFinalState
    let completion: () -> Void

    init(finalState: AccountFinalState, completion: @escaping () -> Void) {
        self.finalState = finalState
        self.completion = completion
    }
}

/// A state field as it crosses to the core: its 32 bits as they are, so a negative value (the server never sends one)
/// comes back unchanged (`syncCoreValue`) and a guard made from it still matches the store. Clamped to 0, a stored
/// negative field matched no basis, and every commit was rejected and polled again. The core's sequencing takes a qts
/// or seq at or above 2^31 as the negative it is: its first span is a gap (`Run.startSigned`, Sequencing.lean).
func syncCoreField(_ value: Int32) -> UInt64 {
    return UInt64(UInt32(bitPattern: value))
}

func syncCoreValue(_ field: UInt64) -> Int32 {
    return Int32(bitPattern: UInt32(truncatingIfNeeded: field))
}

extension SyncCoreAccountState {
    init(_ state: AuthorizedAccountState.State) {
        self.init(pts: syncCoreField(state.pts), qts: syncCoreField(state.qts), date: syncCoreField(state.date),
            seq: syncCoreField(state.seq))
    }

    var authorized: AuthorizedAccountState.State {
        return AuthorizedAccountState.State(pts: syncCoreValue(self.pts), qts: syncCoreValue(self.qts),
            date: syncCoreValue(self.date), seq: syncCoreValue(self.seq))
    }
}

extension SyncCoreSpan {
    /// A negative count (a malformed `updatesCombined`) crosses as 0, which classifies the same: never applied.
    init(_ span: SequenceSpan) {
        self.init(last: UInt64(clamping: span.end), count: UInt64(clamping: span.count))
    }
}

private func syncCoreRecord(_ update: Api.Update, span: SequenceSpan?) -> SyncCoreUpdateRecord {
    let kind: SyncCoreUpdateKind
    if case .updateWebPage = update {
        kind = .webPage
    } else {
        kind = .other
    }
    return SyncCoreUpdateRecord(span: span.map(SyncCoreSpan.init), kind: kind, content: SyncCoreUpdateBox(update: update))
}

/// Whether the channel machine takes `update` (`syncCoreChannelGroups`): a channel update with its span, or
/// `updateChannelTooLong`. The account's groups leave it out.
func syncCoreIsChannelUpdate(_ update: Api.Update) -> Bool {
    if case .updateChannelTooLong = update {
        return true
    }
    return apiChannelUpdatePtsRange(update) != nil
}

/// The core's groups for a push: the pts and qts spans `ptsUpdates`/`qtsUpdates` read, a container's seq span and date,
/// and each group's chats and users. `updateChannelPts` and `ensurePeerHasLocalState` cross only in the push's source;
/// the channel machine's updates (`syncCoreIsChannelUpdate`) not at all (M3 Task 6). A session reset whose valid
/// requests hold `runningPoll` (the account's running getDifference) is `.coveredReset`: that poll's answer comes from
/// the new session.
func syncCoreGroups(_ groups: [UpdateGroup], runningPoll: NetworkRequestId? = nil) -> [SyncCoreUpdateGroup] {
    var result: [SyncCoreUpdateGroup] = []
    for group in groups {
        let group = group.withoutUpdates(where: syncCoreIsChannelUpdate)
        switch group {
        case let .withPts(updates, users, chats):
            result.append(.withPts(updates: updates.map { syncCoreRecord($0, span: apiUpdatePtsRange($0)) },
                peers: SyncCorePeersBox(users: users, chats: chats)))
        case let .withQts(updates, users, chats):
            result.append(.withQts(updates: updates.map { syncCoreRecord($0, span: apiUpdateQtsRange($0)) },
                peers: SyncCorePeersBox(users: users, chats: chats)))
        case let .withSeq(updates, seqRange, date, users, chats):
            result.append(.withSeq(updates: updates.map { syncCoreRecord($0, span: nil) }, span: SyncCoreSpan(seqRange),
                date: syncCoreField(date), peers: SyncCorePeersBox(users: users, chats: chats)))
        case let .withDate(updates, date, users, chats):
            result.append(.withDate(updates: updates.map { syncCoreRecord($0, span: nil) }, date: syncCoreField(date),
                peers: SyncCorePeersBox(users: users, chats: chats)))
        case let .reset(valid):
            if let runningPoll, valid.contains(runningPoll) {
                result.append(.coveredReset)
            } else {
                result.append(.reset)
            }
        case let .updatePts(pts, ptsCount):
            result.append(.updatePts(span: SyncCoreSpan(SequenceSpan(end: pts, count: ptsCount)),
                peers: SyncCorePeersBox(users: [], chats: [])))
        case .updateChannelPts, .ensurePeerHasLocalState:
            break
        }
    }
    return result
}

extension SyncCoreChannelId {
    init(_ channelId: Int64) {
        self.init(id: UInt64(bitPattern: channelId))
    }

    var apiChannelId: Int64 {
        return Int64(bitPattern: self.id)
    }
}

extension SyncCoreChannelState {
    init(_ state: ChannelState) {
        self.init(pts: syncCoreField(state.pts), invalidated: state.invalidatedPts.map(syncCoreField))
    }
}

/// A channel update's channel and pts span: the updates `UpdateInterpreter+Channels` checks against their channel's
/// state. Every other channel update carries no span and stays the account's content.
func apiChannelUpdatePtsRange(_ update: Api.Update) -> (channelId: Int64, span: SequenceSpan)? {
    func channel(_ message: Api.Message) -> Int64? {
        guard let peerId = message.peerId, peerId.namespace == Namespaces.Peer.CloudChannel else {
            return nil
        }
        return peerId.id._internalGetInt64Value()
    }
    switch update {
    case let .updateNewChannelMessage(data):
        return channel(data.message).map { (channelId: $0, span: SequenceSpan(end: data.pts, count: data.ptsCount)) }
    case let .updateEditChannelMessage(data):
        return channel(data.message).map { (channelId: $0, span: SequenceSpan(end: data.pts, count: data.ptsCount)) }
    case let .updateDeleteChannelMessages(data):
        return (channelId: data.channelId, span: SequenceSpan(end: data.pts, count: data.ptsCount))
    case let .updateChannelWebPage(data):
        return (channelId: data.channelId, span: SequenceSpan(end: data.pts, count: data.ptsCount))
    case let .updatePinnedChannelMessages(data):
        return (channelId: data.channelId, span: SequenceSpan(end: data.pts, count: data.ptsCount))
    default:
        return nil
    }
}

/// The channel machine's groups for a push (M3 Task 5): each channel's spanned updates in push order, one group per
/// channel, then each `updateChannelTooLong` as its own group. An `updateChannelPts` group crosses as the synthetic
/// `updateDeleteChannelMessages` the replay makes of it, after the push's updates as there (`SyncCoreExecutors`). `stored` and `reachable` are the
/// channel's state and whether the account can reach it, as the push's snapshot read them.
func syncCoreChannelGroups(_ groups: [UpdateGroup], stored: (Int64) -> SyncCoreChannelState?,
    reachable: (Int64) -> Bool) -> [SyncCoreChannelGroup] {
    var order: [Int64] = []
    var records: [Int64: [SyncCoreUpdateRecord]] = [:]
    var tooLong: [SyncCoreChannelGroup] = []
    func add(_ channelId: Int64, _ update: Api.Update, _ span: SequenceSpan) {
        if records[channelId] == nil {
            order.append(channelId)
        }
        records[channelId, default: []].append(SyncCoreUpdateRecord(span: SyncCoreSpan(span), kind: .other,
            content: SyncCoreUpdateBox(update: update)))
    }
    for group in groups {
        for update in group.updates {
            if case let .updateChannelTooLong(data) = update {
                tooLong.append(.tooLong(channel: SyncCoreChannelId(data.channelId), stored: stored(data.channelId),
                    reachable: reachable(data.channelId), pts: data.pts.map(syncCoreField)))
            } else if let ranged = apiChannelUpdatePtsRange(update) {
                add(ranged.channelId, update, ranged.span)
            }
        }
    }
    for case let .updateChannelPts(channelId, pts, ptsCount) in groups {
        add(channelId, .updateDeleteChannelMessages(.init(channelId: channelId, messages: [], pts: pts,
            ptsCount: ptsCount)), SequenceSpan(end: pts, count: ptsCount))
    }
    let spanned: [SyncCoreChannelGroup] = order.map { channelId in
        .updates(channel: SyncCoreChannelId(channelId), stored: stored(channelId), reachable: reachable(channelId),
            records: records[channelId] ?? [])
    }
    return spanned + tooLong
}

private func syncCoreState(_ state: Api.updates.State) -> SyncCoreAccountState {
    switch state {
    case let .state(stateData):
        return SyncCoreAccountState(AuthorizedAccountState.State(pts: stateData.pts, qts: stateData.qts, date: stateData.date,
            seq: stateData.seq))
    }
}

/// A getDifference answer as the core takes it: its kind and state, the raw answer as content. The message and update
/// records stay empty: no row of `step` reads them.
func syncCoreAnswer(_ difference: Api.updates.Difference, sentAt: Double) -> SyncCoreAnswer {
    let content = SyncCoreDifferenceBox(difference: difference, sentAt: sentAt)
    switch difference {
    case let .differenceEmpty(differenceEmptyData):
        return .differenceEmpty(date: syncCoreField(differenceEmptyData.date), seq: syncCoreField(differenceEmptyData.seq),
            content: content)
    case let .difference(differenceData):
        return .difference(messages: [], updates: [], state: syncCoreState(differenceData.state), content: content)
    case let .differenceSlice(differenceSliceData):
        return .differenceSlice(messages: [], updates: [], state: syncCoreState(differenceSliceData.intermediateState),
            content: content)
    case let .differenceTooLong(differenceTooLongData):
        return .differenceTooLong(pts: syncCoreField(differenceTooLongData.pts))
    }
}

/// The first launch's batch's answer (M8b): its `updates.getState`, whose pages the host holds.
func syncCoreFirstPageAnswer(_ state: Api.updates.State) -> SyncCoreAnswer {
    return .firstPage(state: syncCoreState(state))
}

/// A request's error as the core takes it (decision 8): every `MTRpcError` is a definite answer; AUTH_KEY_DUPLICATED
/// ends the cycle and the core retries every other.
func syncCoreFailure(_ error: MTRpcError) -> SyncCoreAnswer {
    return .failed(error: .definite(code: UInt64(clamping: error.errorCode), description: error.errorDescription))
}
