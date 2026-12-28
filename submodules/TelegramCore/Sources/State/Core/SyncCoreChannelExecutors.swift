import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

// The channel machine's executors on the core path (M3 Task 6, `docs/state-sync.md`, "The core path"): each performs
// one effect of the channel machine (`SyncCore/Channels/`) and feeds its answer back to the host, on the queue. A
// request is sent once, the machine owns the retries; a write is guarded by its channel's state alone, read in the
// write's own transaction, and replayed `.verified`. They replace, on the core path only, the pushed batch's channel
// polls (`finalStateWithChannelRecovery`) and `ChannelResetCoordinator`. Completions hold the host and the Impl weakly.

/// A getChannelDifference answer, which the channel's difference or too-long commit applies.
final class SyncCoreChannelDifferenceBox {
    let difference: Api.updates.ChannelDifference
    let pushedPeer: Peer?

    init(difference: Api.updates.ChannelDifference, pushedPeer: Peer? = nil) {
        self.difference = difference
        self.pushedPeer = pushedPeer
    }
}

/// A messages.getPeerDialogs answer, which the channel's reset commit applies, when its request went out
/// (`FetchedAnswerAge.now()`: the reset's top messages go through the recent edits since then), and the channel's
/// owed-reset records the store held then (`owedAtSend`), the only ones the commit settles.
final class SyncCorePeerDialogsBox {
    let dialogs: Api.messages.PeerDialogs
    let sentAt: Double
    let owedAtSend: [AuthorizedAccountState.InvalidatedChannel]

    init(dialogs: Api.messages.PeerDialogs, sentAt: Double, owedAtSend: [AuthorizedAccountState.InvalidatedChannel]) {
        self.dialogs = dialogs
        self.sentAt = sentAt
        self.owedAtSend = owedAtSend
    }
}

/// The channel's owed-reset records without those a request was sent for (`sent`): a record written while the request
/// was in flight (a difference naming the channel too long again: a newer pts, this launch's marker) outlives its
/// answer (M4's left-open "M2's rest"; the owner, 2026-11-03: "Then do the deferred core items"). Before, every
/// record of the channel went, so a kill before the next reset lost the newer one.
func syncCoreOwedRecordsSettled(_ records: [AuthorizedAccountState.InvalidatedChannel], peerId: PeerId, sent: [AuthorizedAccountState.InvalidatedChannel]) -> [AuthorizedAccountState.InvalidatedChannel] {
    return records.filter { $0.peerId != peerId || !sent.contains($0) }
}

private func syncCoreChannelPeerId(_ channelId: Int64) -> PeerId {
    return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(channelId))
}

private func syncCoreStoredChannelState(_ transaction: Transaction, _ peerId: PeerId) -> SyncCoreChannelState? {
    return (transaction.getPeerChatState(peerId) as? ChannelState).map(SyncCoreChannelState.init)
}

func syncCoreForgetStoredPushedChannelPeers(_ pushedPeers: Atomic<[PeerId: Peer]>, transaction: Transaction) {
    let peers = pushedPeers.with { $0 }
    guard !peers.isEmpty else { return }
    let stored = peers.filter { transaction.getPeer($0.key).flatMap { apiInputChannel($0) } != nil }
    guard !stored.isEmpty else { return }
    let _ = pushedPeers.modify { current in current.filter { stored[$0.key] !== $0.value } }
}

/// getChannelDifference's answer as the channel machine takes it: its pts, `final` (flags.0) and timeout; a too-long
/// answer's dialog pts and top. The messages and updates cross as the answer's content only.
func syncCoreChannelAnswer(_ difference: Api.updates.ChannelDifference, pushedPeer: Peer?) -> SyncCoreChannelAnswer {
    let content = SyncCoreChannelDifferenceBox(difference: difference, pushedPeer: pushedPeer)
    switch difference {
    case let .channelDifferenceEmpty(data):
        return .difference(pts: syncCoreField(data.pts), final: (data.flags & (1 << 0)) != 0,
            timeout: data.timeout.map { UInt64(clamping: $0) }, messages: [], updates: [], content: content)
    case let .channelDifference(data):
        return .difference(pts: syncCoreField(data.pts), final: (data.flags & (1 << 0)) != 0,
            timeout: data.timeout.map { UInt64(clamping: $0) }, messages: [], updates: [], content: content)
    case let .channelDifferenceTooLong(data):
        var dialogPts: UInt64?
        var top: UInt64?
        if case let .dialog(dialogData) = data.dialog {
            dialogPts = dialogData.pts.map(syncCoreField)
            top = syncCoreField(dialogData.topMessage)
        }
        return .tooLong(dialogPts: dialogPts, top: top, timeout: data.timeout.map { UInt64(clamping: $0) }, messages: [],
            content: content)
    }
}

/// getPeerDialogs' answer for `peerId`: its dialog's pts and top (none without its dialog, which excludes it).
func syncCoreChannelAnswer(_ dialogs: Api.messages.PeerDialogs, peerId: PeerId, sentAt: Double, owedAtSend: [AuthorizedAccountState.InvalidatedChannel]) -> SyncCoreChannelAnswer {
    let content = SyncCorePeerDialogsBox(dialogs: dialogs, sentAt: sentAt, owedAtSend: owedAtSend)
    if case let .peerDialogs(data) = dialogs {
        for dialog in data.dialogs {
            if case let .dialog(dialogData) = dialog, dialogData.peer.peerId == peerId {
                return .dialog(pts: dialogData.pts.map(syncCoreField), top: syncCoreField(dialogData.topMessage),
                    messages: [], content: content)
            }
        }
    }
    return .dialog(pts: nil, top: nil, messages: [], content: content)
}

/// The `updateMessageReactions` a channel's push commit replays after its edits. `edits` are the channel updates the
/// commit applies and `pushes` the updates of each pushed container the plan holds. For each message the commit edits,
/// the reactions update comes from the container of its newest applied edit, if that container has one (the answer to
/// `messages.sendReaction` carries both). An edit's reactions are the copy every member gets: no chosen order, and
/// counts that may not have the account's new reaction yet. The old path replayed a container as one batch, the edit
/// first, so the reactions update decided the account's reactions; the account machine commits it on its own, before
/// or after the edit.
func syncCoreReactionsOfEditedMessages(_ pushes: [[Api.Update]], edits: [Api.Update]) -> [Api.Update] {
    var newestEditPts: [MessageId: Int32] = [:]
    for update in edits {
        if case let .updateEditChannelMessage(data) = update, let id = data.message.id() {
            newestEditPts[id] = max(newestEditPts[id] ?? data.pts, data.pts)
        }
    }
    if newestEditPts.isEmpty {
        return []
    }
    var reactionsById: [MessageId: Api.Update] = [:]
    var order: [MessageId] = []
    for push in pushes {
        var newestEditedByPush = Set<MessageId>()
        for update in push {
            if case let .updateEditChannelMessage(data) = update, let id = data.message.id(), newestEditPts[id] == data.pts {
                newestEditedByPush.insert(id)
            }
        }
        for update in push {
            if case let .updateMessageReactions(data) = update {
                let id = MessageId(peerId: data.peer.peerId, namespace: Namespaces.Message.Cloud, id: data.msgId)
                if newestEditedByPush.contains(id) {
                    if reactionsById[id] == nil {
                        order.append(id)
                    }
                    reactionsById[id] = update
                }
            }
        }
    }
    return order.compactMap { reactionsById[$0] }
}

/// A channel request's error (the plan's rulings): CHANNEL_PRIVATE and CHANNEL_INVALID exclude the channel; every other
/// error is definite, and the machine retries it with the backoff.
func syncCoreChannelFailure(_ error: MTRpcError) -> SyncCoreChannelAnswer {
    switch error.errorDescription {
    case "CHANNEL_PRIVATE", "CHANNEL_INVALID":
        return .unavailable
    default:
        return .failed(error: .definite(code: UInt64(clamping: error.errorCode), description: error.errorDescription))
    }
}

extension AccountStateManager.Impl {
    /// The first launch: the channels the store still owes a reset (`invalidatedChannels`), reset outside any context.
    func syncCoreReadOwedChannelResets(_ host: any SyncCoreHosting) {
        let queue = self.queue
        host.beginChannelRead()
        let _ = (self.postbox.transaction { transaction -> [Int64] in
            guard let state = transaction.getState() as? AuthorizedAccountState else {
                return []
            }
            var channelIds: [Int64] = []
            for record in state.invalidatedChannels where record.peerId.namespace == Namespaces.Peer.CloudChannel {
                let channelId = record.peerId.id._internalGetInt64Value()
                if !channelIds.contains(channelId) {
                    channelIds.append(channelId)
                }
            }
            return channelIds
        }).start(next: { [weak host] channelIds in
            queue.async {
                guard let host else {
                    return
                }
                host.askOwedChannelResets(channelIds)
                host.endChannelRead()
            }
        })
    }

    /// A push's channel part: each channel's stored state and whether the account can reach it (an access hash in the
    /// store or in the push's chats), read in one transaction, then its groups in push order.
    func syncCoreClassifyChannelPush(_ host: any SyncCoreHosting, source: SyncCoreGroupsBox) {
        let groups = source.groups
        var channelIds = Set<Int64>()
        var tooLongChannels = Set<PeerId>()
        var pushedReachable = Set<Int64>()
        var pushedPeers: [PeerId: Peer] = [:]
        for group in groups {
            if case let .updateChannelPts(channelId, _, _) = group {
                channelIds.insert(channelId)
            }
            for update in group.updates {
                if case let .updateChannelTooLong(data) = update {
                    channelIds.insert(data.channelId)
                    tooLongChannels.insert(syncCoreChannelPeerId(data.channelId))
                } else if let ranged = apiChannelUpdatePtsRange(update) {
                    channelIds.insert(ranged.channelId)
                }
            }
            for chat in group.chats {
                if let peer = parseTelegramGroupOrChannel(chat: chat), apiInputChannel(peer) != nil {
                    pushedReachable.insert(peer.id.id._internalGetInt64Value())
                    if case .personal? = (peer as? TelegramChannel)?.accessHash ?? (peer as? TelegramCommunity)?.accessHash {
                        pushedPeers[peer.id] = peer
                    }
                }
            }
        }
        if channelIds.isEmpty {
            return
        }
        let queue = self.queue
        let pushedChannelPeers = self.pushedChannelPeers
        host.beginChannelRead()
        let _ = (self.postbox.transaction { transaction -> ([Int64: SyncCoreChannelState], Set<Int64>) in
            // A pushed updateChannelTooLong: the channel's updates without a pts may be lost (as the old path's
            // interpretation does, `applyChannelTooLong`).
            forgetChannelMessageCountersOnTooLong(transaction: transaction, channels: tooLongChannels)
            var stored: [Int64: SyncCoreChannelState] = [:]
            var reachable = pushedReachable
            var peersToCarry: [PeerId: Peer] = [:]
            for channelId in channelIds {
                let peerId = syncCoreChannelPeerId(channelId)
                stored[channelId] = syncCoreStoredChannelState(transaction, peerId)
                if let peer = transaction.getPeer(peerId), apiInputChannel(peer) != nil {
                    reachable.insert(channelId)
                } else if let pushedPeer = pushedPeers[peerId] {
                    peersToCarry[peerId] = pushedPeer
                }
            }
            if !peersToCarry.isEmpty {
                let _ = pushedChannelPeers.modify { $0.merging(peersToCarry) { _, newer in newer } }
            }
            return (stored, reachable)
        }).start(next: { [weak host] stored, reachable in
            queue.async {
                guard let host else {
                    return
                }
                for group in syncCoreChannelGroups(groups, stored: { stored[$0] }, reachable: { reachable.contains($0) }) {
                    host.feedChannel(.pushed(group: group, source: source))
                }
                host.endChannelRead()
            }
        })
    }

    /// Channels a commit asked to poll (a pushed batch's explicit polls, `updatePinnedForumTopics` without an order):
    /// each crosses as a too-long push without a pts, with what the store holds for it.
    func syncCoreRequestChannelPolls(_ host: any SyncCoreHosting, peerIds: Set<PeerId>) {
        let channelIds = peerIds.filter { $0.namespace == Namespaces.Peer.CloudChannel }.map { $0.id._internalGetInt64Value() }
        if channelIds.isEmpty {
            return
        }
        let queue = self.queue
        host.beginChannelRead()
        let _ = (self.postbox.transaction { transaction -> [(Int64, SyncCoreChannelState?, Bool)] in
            return channelIds.sorted().map { channelId in
                let peerId = syncCoreChannelPeerId(channelId)
                let reachable = transaction.getPeer(peerId).flatMap { apiInputChannel($0) } != nil
                return (channelId, syncCoreStoredChannelState(transaction, peerId), reachable)
            }
        }).start(next: { [weak host] channels in
            queue.async {
                guard let host else {
                    return
                }
                for (channelId, stored, reachable) in channels {
                    host.feedChannel(.pushed(group: .tooLong(channel: SyncCoreChannelId(channelId), stored: stored,
                        reachable: reachable, pts: nil), source: SyncCoreGroupsBox(groups: [])))
                }
                host.endChannelRead()
            }
        })
    }

    /// `readState`: the channel's stored state, which the request is decided and guarded against.
    func syncCoreChannelReadState(_ host: any SyncCoreHosting, token: SyncCoreToken, channelId: Int64) {
        let queue = self.queue
        let peerId = syncCoreChannelPeerId(channelId)
        let read = self.postbox.transaction { transaction -> SyncCoreChannelState? in
            return syncCoreStoredChannelState(transaction, peerId)
        }
        host.channelInFlight(token).set(read.start(next: { [weak host] stored in
            queue.async {
                host?.feedChannel(.stateRead(token: token, stored: stored))
            }
        }))
    }

    func syncCoreChannelSend(_ host: any SyncCoreHosting, token: SyncCoreToken, request: SyncCoreChannelRequest) {
        let queue = self.queue
        let network = self.network
        let channelId: Int64
        switch request {
        case let .difference(channel, _, _), let .dialog(channel):
            channelId = channel.apiChannelId
        }
        let peerId = syncCoreChannelPeerId(channelId)
        let pushedPeers = self.pushedChannelPeers
        let pushedPeer = host.kind == .mainApp ? pushedPeers.with { $0[peerId] } : nil
        // The channel's owed-reset records as the request goes out: an answer settles these only.
        let owedAtSend = Atomic<[AuthorizedAccountState.InvalidatedChannel]>(value: [])
        let signal = self.postbox.transaction { transaction -> Peer? in
            let owed = ((transaction.getState() as? AuthorizedAccountState)?.invalidatedChannels ?? []).filter { $0.peerId == peerId }
            let _ = owedAtSend.swap(owed)
            return transaction.getPeer(peerId)
        }
        |> castError(MTRpcError.self)
        |> mapToSignal { peer -> Signal<SyncCoreChannelAnswer, MTRpcError> in
            switch request {
            case let .difference(_, pts, limit):
                Logger.shared.log("State", "SyncCoreHost: channel \(peerId) getChannelDifference from pts \(syncCoreValue(pts))")
                let storedInput = peer.flatMap { apiInputChannel($0) }
                guard let inputChannel = storedInput ?? pushedPeer.flatMap({ apiInputChannel($0) }) else {
                    Logger.shared.log("State", "SyncCoreHost: can't poll channel \(peerId): can't create inputChannel")
                    return .single(.unavailable)
                }
                return network.request(Api.functions.updates.getChannelDifference(flags: 0, channel: inputChannel, filter: .channelMessagesFilterEmpty, pts: max(syncCoreValue(pts), 1), limit: Int32(clamping: limit)))
                |> map { syncCoreChannelAnswer($0, pushedPeer: storedInput == nil ? pushedPeer : nil) }
            case .dialog:
                Logger.shared.log("State", "SyncCoreHost: channel \(peerId) reset (getPeerDialogs)")
                guard let peer, let inputPeer = apiInputDialogPeer(peer) else {
                    Logger.shared.log("State", "SyncCoreHost: can't reset channel \(peerId): can't create inputPeer")
                    return .single(.unavailable)
                }
                let sentAt = FetchedAnswerAge.now()
                return network.request(Api.functions.messages.getPeerDialogs(peers: [inputPeer]))
                |> map { syncCoreChannelAnswer($0, peerId: peerId, sentAt: sentAt, owedAtSend: owedAtSend.with { $0 }) }
            }
        }
        let postbox = self.postbox
        let deferredCarriedTops = self.deferredCarriedTopNotifications
        // An answer that excludes the channel (unavailable, or a reset's getPeerDialogs with no dialog for it) is definite:
        // the store no longer owes the channel a reset (M3's follow-up 3), or every launch would try it once and exclude
        // it again. A sighting includes it again and polls. A carried top waiting for the channel's commit to be notified
        // (`deferredCarriedTopNotifications`) is dropped: a later commit would notify a stale post.
        let answered: (SyncCoreChannelAnswer) -> Void = { [weak host] answer in
            let excludes: Bool
            switch answer {
            case .unavailable:
                excludes = true
            case let .dialog(pts, top, _, _):
                excludes = pts == nil && top == nil
            default:
                excludes = false
            }
            guard excludes else {
                host?.feedChannel(.answered(token: token, request: request, answer: answer))
                return
            }
            let _ = (postbox.transaction { transaction -> Void in
                let _ = pushedPeers.modify { peers in
                    guard case .difference = request, let pushedPeer, peers[peerId] === pushedPeer else { return peers }
                    var peers = peers
                    peers[peerId] = nil
                    return peers
                }
                let _ = deferredCarriedTops.modify { current in
                    var current = current
                    current[peerId] = nil
                    return current
                }
                if let state = transaction.getState() as? AuthorizedAccountState {
                    let remaining = syncCoreOwedRecordsSettled(state.invalidatedChannels, peerId: peerId, sent: owedAtSend.with { $0 })
                    if remaining.count != state.invalidatedChannels.count {
                        Logger.shared.log("State", "SyncCoreHost: channel \(peerId) excluded: no longer owed a reset")
                        transaction.setState(state.withInvalidatedChannels(remaining))
                    }
                }
            }
            |> deliverOn(queue)).start(completed: { [weak host] in
                host?.feedChannel(.answered(token: token, request: request, answer: answer))
            })
        }
        host.channelInFlight(token).set(signal.start(next: { [weak self] answer in
            queue.async {
                switch answer {
                case let .difference(_, _, timeout, _, _, _), let .tooLong(_, _, timeout, _, _):
                    self?.channelPolled.putNext((peerId, timeout.map { Int32(clamping: $0) } ?? 30))
                default:
                    break
                }
                answered(answer)
            }
        }, error: { error in
            queue.async {
                answered(syncCoreChannelFailure(error))
            }
        }))
    }

    /// `commit`: the plan's content applied to a snapshot of its channel (a push's updates through the interpreter, a
    /// difference or too-long answer through `applyChannelDifference`, a reset's dialogs through `applyPeerDialogs`),
    /// then one transaction: the guard against the channel's stored state, the `.verified` replay, and for a reset its
    /// `invalidatedChannels` record cleared. The replay's events are delivered at once; the channels the push's
    /// interpretation asked to poll go back to the machine.
    func syncCoreChannelCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreChannelWritePlan) {
        let postbox = self.postbox
        let network = self.network
        let accountPeerId = self.accountPeerId
        let queue = self.queue
        let replayer = self.replayer
        let peerId = syncCoreChannelPeerId(plan.channel.apiChannelId)
        let guardState = plan.`guard`
        let plannedState = plan.state
        let origin = plan.origin
        let polls = Atomic<Set<PeerId>>(value: Set())
        let historyGapEpochs = self.historyGapEpochs
        let deferredCarriedTops = self.deferredCarriedTopNotifications
        // The app stores first and registers what the messages reference (M7b); the extension resolves inline, the
        // thread-info stage once (A6, A7), and registers what it leaves.
        let references = host.referencePolicy
        let openPeers = host.refsOpenPeers
        let skeletons = host.kind == .mainApp ? host.refsSkeletons : nil

        let finalState: Signal<AccountFinalState?, NoError>
        switch origin {
        case .push:
            let sources = plan.sources.compactMap { $0 as? SyncCoreGroupsBox }
            let groups = sources.lazy.flatMap(\.groups)
            let users = Array(groups.flatMap(\.users))
            let chats = Array(groups.flatMap(\.chats))
            let pushes = sources.map { $0.groups.flatMap(\.updates) }
            let channelUpdates = plan.updates.compactMap { ($0.content as? SyncCoreUpdateBox)?.update }
            let updates = channelUpdates + syncCoreReactionsOfEditedMessages(pushes, edits: channelUpdates)
            finalState = initialStateWithUpdateGroups(postbox: postbox, groups: [.withPts(updates: updates, users: users, chats: chats)])
            |> mapToSignal { snapshot -> Signal<AccountFinalState?, NoError> in
                guard var state = snapshot else {
                    return .single(nil)
                }
                state.mergeChats(chats)
                state.mergeUsers(users)
                return finalStateWithUpdates(accountPeerId: accountPeerId, postbox: postbox, network: network, state: state, updates: updates, shouldPoll: false, missingUpdates: false, shouldResetChannels: false, updatesDate: nil, asyncResetChannels: nil, channelPolls: { peerIds in
                    let _ = polls.modify { $0.union(peerIds) }
                }, references: references)
                |> map(Optional.init)
            }
        case .difference, .tooLong, .reset:
            let content = plan.sources.first
            finalState = postbox.transaction { transaction -> (Peer, AccountMutableState)? in
                return channelPollInitialState(transaction, peerId: peerId, pushedPeer: (content as? SyncCoreChannelDifferenceBox)?.pushedPeer)
            }
            |> mapToSignal { snapshot -> Signal<AccountFinalState?, NoError> in
                guard let snapshot else {
                    return .single(nil)
                }
                let (peer, state) = snapshot
                let applied: Signal<AccountMutableState, NoError>
                if let box = content as? SyncCoreChannelDifferenceBox {
                    applied = applyChannelDifference(accountPeerId: accountPeerId, postbox: postbox, network: network, peer: peer, difference: box.difference, state: state, references: references)
                    |> map { $0.state }
                } else if let box = content as? SyncCorePeerDialogsBox {
                    applied = applyPeerDialogs(accountPeerId: accountPeerId, postbox: postbox, network: network, result: box.dialogs, sentAt: box.sentAt, state: state, references: references)
                } else {
                    assertionFailure("a channel plan without its answer")
                    return .single(nil)
                }
                return applied
                |> mapToSignal { state -> Signal<AccountMutableState, NoError> in
                    if references == .storeFirst {
                        return .single(state)
                    }
                    return resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: state, repeatsThreads: false)
                }
                |> mapToSignal { state -> Signal<AccountMutableState, NoError> in
                    if references == .storeFirst {
                        return .single(state)
                    }
                    return resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: state)
                }
                |> mapToSignal { state -> Signal<AccountFinalState?, NoError> in
                    return resolveMissingPeerChatInfos(accountPeerId: accountPeerId, network: network, state: state)
                    |> map { state, _ -> AccountFinalState? in
                        return AccountFinalState(state: state, shouldPoll: false, incomplete: false, discard: false)
                    }
                }
            }
        }

        // A reset's answer carries the channel's owed-reset records as its request went out: the commit settles those.
        let resetOwedAtSend = (plan.sources.first as? SyncCorePeerDialogsBox)?.owedAtSend
        let pushedPeers = self.pushedChannelPeers
        let signal = finalState
        |> deliverOn(queue)
        |> mapToSignal { [weak self] finalState -> Signal<(SyncCoreChannelCommitResult, AccountFinalStateEvents?), NoError> in
            if let finalState, !finalState.discard && !finalState.state.preCachedResources.isEmpty {
                for (resource, data) in finalState.state.preCachedResources {
                    postbox.mediaBox.storeResourceData(resource.id, data: data)
                }
            }
            let removePossiblyDeliveredMessagesUniqueIds = self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary()
            return postbox.transaction { transaction -> (SyncCoreChannelCommitResult, AccountFinalStateEvents?) in
                defer { syncCoreForgetStoredPushedChannelPeers(pushedPeers, transaction: transaction) }
                let stored = syncCoreStoredChannelState(transaction, peerId)
                if stored?.pts != guardState?.pts || stored?.invalidated != guardState?.invalidated {
                    Logger.shared.log("State", "SyncCoreHost: channel \(peerId) planned on \(String(describing: guardState)), stored \(String(describing: stored))")
                    return (.rejected(found: stored), nil)
                }
                guard let finalState, !finalState.discard else {
                    return (.rejected(found: stored), nil)
                }
                guard let replayedState = replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, transaction: transaction) else {
                    return (.rejected(found: syncCoreStoredChannelState(transaction, peerId)), nil)
                }
                // What the stored messages reference and the store lacks becomes a persisted follow-up (A4, A6).
                syncCoreRegisterReferences(transaction: transaction, messages: syncCoreStoredMessages(state: finalState.state), openPeers: openPeers, skeletons: skeletons)
                switch origin {
                case .tooLong, .reset:
                    // A gap over the channel's history: a history page sent before it writes nothing (H-d).
                    let _ = historyGapEpochs.modify { epochs in
                        var epochs = epochs
                        epochs[peerId, default: 0] += 1
                        return epochs
                    }
                case .push, .difference:
                    break
                }
                if case .reset = origin, let state = transaction.getState() as? AuthorizedAccountState {
                    let sent = resetOwedAtSend ?? state.invalidatedChannels.filter { $0.peerId == peerId }
                    let remaining = syncCoreOwedRecordsSettled(state.invalidatedChannels, peerId: peerId, sent: sent)
                    if remaining.count != state.invalidatedChannels.count {
                        transaction.setState(state.withInvalidatedChannels(remaining))
                    }
                }
                syncCoreAuditChannelCommit(peerId: peerId, plannedState: plannedState, transaction: transaction)
                var events = AccountFinalStateEvents(state: replayedState)
                switch origin {
                case .difference, .tooLong, .reset:
                    var settles = false
                    if case .reset = origin {
                        settles = true
                    }
                    if let id = syncCoreTakeDeferredCarriedTopNotification(deferredCarriedTops, peerId: peerId, state: finalState.state, settles: settles), !events.addedIncomingMessageIds.contains(id) {
                        events = events.union(with: AccountFinalStateEvents(addedIncomingMessageIds: [id]))
                    }
                case .push:
                    break
                }
                return (.applied, events)
            }
        }
        host.channelInFlight(token).set(signal.start(next: { [weak self, weak host] result, events in
            queue.async {
                guard let self, let host else {
                    return
                }
                // The extension delivers no events (its old path's standalone replay did not).
                if let events, !events.isEmpty, host.kind == .mainApp {
                    let eventHub = self.eventHub
                    eventHub.dispatch(events, completed: {
                        eventHub.dispatchAfterNotificationMessages(events)
                    })
                }
                switch result {
                case .applied:
                    Logger.shared.log("State", "SyncCoreHost: channel \(peerId) \(origin) commit applied, pts \(syncCoreValue(plannedState.pts))")
                case let .rejected(found):
                    Logger.shared.log("State", "SyncCoreHost: channel \(peerId) \(origin) commit rejected, stored pts \(found.map { "\(syncCoreValue($0.pts))" } ?? "none")")
                }
                host.feedChannel(.committed(token: token, result: result))
                if case .applied = result {
                    let requested = polls.with { $0 }
                    if !requested.isEmpty {
                        self.syncCoreRequestChannelPolls(host, peerIds: requested)
                    }
                }
            }
        }))
    }
}

/// The channel commit's side of `AccountStateManager.Impl.deferredCarriedTopNotifications` (layer 238), inside an
/// applied difference, too-long or reset commit of `peerId`, after its replay. Only the commit's stores at the top or in
/// order count (`.UpperHistoryBlock`, `.InOrder`: the ones its prepass would notify). The carried top the difference
/// stored for the channel is returned, to be notified with the commit's events against the read state the commit
/// brought, when the commit stores it again so (its replay's prepass left it out, as stored), a newer one beside it or
/// not; it is dropped when the commit stores only newer messages of the channel so (those are notified as the commit's
/// own, as before layer 238), and when the commit is a reset (`settles`: what the reset stores is the channel's top, so
/// one it does not store again is not to be notified; a reset whose answer predates the carried top loses its
/// notification). Otherwise it keeps waiting (a difference or too-long answer that stores neither).
private func syncCoreTakeDeferredCarriedTopNotification(_ deferred: Atomic<[PeerId: MessageId]>, peerId: PeerId, state: AccountMutableState, settles: Bool) -> MessageId? {
    guard let waiting = deferred.with({ $0[peerId] }) else {
        return nil
    }
    var storesIt = false
    var storesNewer = false
    for operation in state.operations {
        if case let .AddMessages(messages, location) = operation, location == .UpperHistoryBlock || location == .InOrder {
            for message in messages {
                if case let .Id(id) = message.id, id.peerId == peerId, id.namespace == waiting.namespace {
                    if id == waiting {
                        storesIt = true
                    } else if id.id > waiting.id {
                        storesNewer = true
                    }
                }
            }
        }
    }
    if !storesIt && !storesNewer && !settles {
        return nil
    }
    let _ = deferred.modify { current in
        var current = current
        if current[peerId] == waiting {
            current[peerId] = nil
        }
        return current
    }
    return storesIt ? waiting : nil
}

/// The runtime audit (spec section 8), DEBUG only: an applied channel commit stored the pts the machine planned.
private func syncCoreAuditChannelCommit(peerId: PeerId, plannedState: SyncCoreChannelState, transaction: Transaction) {
    #if DEBUG
    let stored = transaction.getPeerChatState(peerId) as? ChannelState
    if stored.map({ syncCoreField($0.pts) }) != plannedState.pts {
        assertionFailure("SyncCoreHost: channel \(peerId) stored \(String(describing: stored)), the core planned \(plannedState)")
    }
    #endif
}
