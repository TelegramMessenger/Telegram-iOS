import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

// The core path's executors (the M2a plan's decisions 4–8, `docs/state-sync.md`, "The core path"): each performs one
// effect of the account machine with today's code and feeds its answer back to the host that asked, on the queue: the
// app's core (`Impl.core`) or the notification extension's (`Impl.extensionCore`, `standalonePollDifference`; its
// read, request and difference commit are the extension's). They run only when the manager was built with
// `useLeanSyncCore`; the old path never calls them. Every completion holds the host and the Impl weakly and hops to
// the queue itself, as `runFetchDifference`'s does (Q13).

extension AccountStateManager.Impl {
    /// `readPollInputs`: the reads of `fetchAndApplyDifference(.mainApp)`, in its one transaction. The channels the
    /// store owes a reset that another process recorded (another marker: the extension, an earlier launch, the old
    /// path) go to the channel machine, each once (`askOwedChannelResets`), as the old path's poll hands them to the
    /// coordinator; `ios_disable_parallel_channel_reset_v2`, the coordinator's key, has no coordinator here (M3).
    func syncCoreReadPollInputs(_ host: any SyncCoreHosting, token: SyncCoreToken) {
        if host.kind == .notificationExtension {
            self.syncCoreReadExtensionPollInputs(host, token: token)
            return
        }
        let queue = self.queue
        let currentValidityMarker = self.currentValidityMarker
        let read = self.postbox.transaction { transaction -> MainAppPollRead in
            return MainAppPollRead(transaction: transaction, currentValidityMarker: currentValidityMarker)
        }
        host.inFlight(token).set(read.start(next: { [weak host] read in
            queue.async {
                guard let host else {
                    return
                }
                let stored = read.state?.state
                if stored != nil {
                    // A state is stored: the other machines start (M8a; at the launch's read on an install that has one).
                    host.startOthers()
                }
                if host.kind == .mainApp, let state = read.state {
                    host.askOwedChannelResets(state.invalidatedChannels.filter {
                        $0.validityMarker != currentValidityMarker && $0.peerId.namespace == Namespaces.Peer.CloudChannel
                    }.map { $0.peerId.id._internalGetInt64Value() })
                }
                let inputs = SyncCorePollInputs(stored: stored.map { SyncCoreAccountState($0) }, ptsTotalLimit: read.ptsTotalLimit.map { UInt64(clamping: $0) })
                host.feed(.pollInputs(token: token, inputs: inputs))
            }
        }))
    }

    /// Whether a state is stored, read once for a host that keeps inputs for its other machines before it has read one
    /// (M8a): a core that is never launched (a supplementary account's) never reads its poll inputs, and starts them
    /// here; a first launch finds none and waits for its reset.
    func syncCoreReadStoredStateForStart(_ host: any SyncCoreHosting) {
        let _ = (self.postbox.transaction { transaction -> Bool in
            return (transaction.getState() as? AuthorizedAccountState)?.state != nil
        }
        |> deliverOn(self.queue)).start(next: { [weak host] hasState in
            if hasState {
                host?.startOthers()
            }
        })
    }

    /// The extension's read (`fetchAndApplyDifference(.notificationExtension)`): it waits for an authorized record in
    /// `stateView()` and reads the `pts_total_limit` (read again before every try, in `syncCoreSend`).
    private func syncCoreReadExtensionPollInputs(_ host: any SyncCoreHosting, token: SyncCoreToken) {
        let queue = self.queue
        let postbox = self.postbox
        let read = postbox.stateView()
        |> mapToSignal { view -> Signal<AuthorizedAccountState, NoError> in
            if let state = view.state as? AuthorizedAccountState {
                return .single(state)
            } else {
                return .complete()
            }
        }
        |> take(1)
        |> mapToSignal { state -> Signal<(AuthorizedAccountState.State?, Int32?), NoError> in
            return postbox.transaction { transaction -> (AuthorizedAccountState.State?, Int32?) in
                return (state.state, currentPtsTotalLimit(transaction: transaction))
            }
        }
        host.inFlight(token).set(read.start(next: { [weak host] stored, ptsTotalLimit in
            queue.async {
                let inputs = SyncCorePollInputs(stored: stored.map { SyncCoreAccountState($0) }, ptsTotalLimit: ptsTotalLimit.map { UInt64(clamping: $0) })
                host?.feed(.pollInputs(token: token, inputs: inputs))
            }
        }))
    }

    /// `send`: getDifference (`requestDifference`, `.mainApp`, or the extension's `.notificationExtension` with the
    /// limit read again before every try) or the first launch's batch (M8b), once; the core owns the retries (decision
    /// 8), so every getDifference `MTRpcError` is fed as a definite answer.
    func syncCoreSend(_ host: any SyncCoreHosting, token: SyncCoreToken, request: SyncCoreRequest) {
        let queue = self.queue
        switch request {
        case let .getDifference(state, ptsTotalLimit):
            let requested = state.authorized
            let requestStartTime = CFAbsoluteTimeGetCurrent()
            let sentAt = FetchedAnswerAge.now()
            let network = self.network
            let signal: Signal<Api.updates.Difference, MTRpcError>
            if host.kind == .notificationExtension {
                signal = self.postbox.transaction { transaction -> Int32? in
                    return currentPtsTotalLimit(transaction: transaction)
                }
                |> castError(MTRpcError.self)
                |> mapToSignal { ptsTotalLimit -> Signal<Api.updates.Difference, MTRpcError> in
                    return requestDifference(network: network, from: requested, ptsTotalLimit: ptsTotalLimit, policy: .notificationExtension)
                }
            } else {
                // The poll's id, for a session reset that lists it (`SyncCoreHost.runningPoll`): handed over in the
                // signal's start, on this queue.
                signal = requestDifference(network: network, from: requested, ptsTotalLimit: ptsTotalLimit.map { Int32(clamping: $0) }, policy: .mainApp, started: { [weak host] id in
                    assert(queue.isCurrent())
                    host?.runningPoll = (token: token, id: id)
                })
            }
            host.inFlight(token).set(signal.start(next: { [weak host] difference in
                logDifferenceAnswer(difference, requestPts: requested.pts, requestStartTime: requestStartTime)
                queue.async {
                    host?.pollFinished(token)
                    host?.refreshTriggered(by: syncCoreRefreshDifferenceUpdates(difference))
                    host?.feed(.answered(token: token, answer: syncCoreAnswer(difference, sentAt: sentAt)))
                }
            }, error: { [weak host] error in
                queue.async {
                    host?.pollFinished(token)
                    host?.feed(.answered(token: token, answer: syncCoreFailure(error)))
                }
            }))
        case let .firstPage(rootLimit, archiveLimit):
            self.syncCoreSendFirstLaunchBatch(host, token: token, rootLimit: rootLimit, archiveLimit: archiveLimit)
        }
    }

    /// `send (firstPage rootLimit archiveLimit)` (M8b): the first launch's batch in one round trip, `updates.getState`
    /// with the root list's and the archive's top pages chained to it, and the account's folders
    /// (`Network.requestFirstLaunchBatch`). The pinned
    /// lists' write mark and the answers' age clock are read before it goes out, as the account reset reads them; the
    /// page is held by the batch's token (`SyncCoreHost.firstLaunchPages`) for its commit, and the core gets the state.
    /// A page that may have been computed before the state (`.repeatNeeded`), getState's error and the root page's are a
    /// transient failure: the core sends the whole batch again after its backoff. The archive's error is an empty
    /// archive page (an account without an archive); after a server error it is asked for apart (`LeftOutArchive`).
    private func syncCoreSendFirstLaunchBatch(_ host: any SyncCoreHosting, token: SyncCoreToken, rootLimit: UInt64, archiveLimit: UInt64) {
        let queue = self.queue
        let network = self.network
        let accountPeerId = self.accountPeerId
        // A new batch: an earlier one's page is no commit's any more.
        host.firstLaunchPages.removeAll()
        let signal = self.postbox.transaction { transaction -> Int64 in
            return transaction.pinnedItemsServerWriteMark()
        }
        |> castError(MTRpcError.self)
        |> mapToSignal { pinnedWriteMark -> Signal<(NetworkFirstLaunchBatch, Double, Int64), MTRpcError> in
            // The batch's answers are none of them older than this.
            let fetchStartedAt = FetchedAnswerAge.now()
            return network.requestFirstLaunchBatch(rootLimit: Int32(clamping: rootLimit), archiveLimit: Int32(clamping: archiveLimit))
            |> map { batch -> (NetworkFirstLaunchBatch, Double, Int64) in
                return (batch, fetchStartedAt, pinnedWriteMark)
            }
        }
        host.inFlight(token).set(signal.start(next: { [weak host] batch, fetchStartedAt, pinnedWriteMark in
            queue.async {
                guard let host else {
                    return
                }
                switch batch {
                case let .answered(state, root, archive, folders):
                    let rootDialogs: Api.messages.Dialogs
                    switch root {
                    case let .dialogs(dialogs):
                        if case .dialogsNotModified = dialogs {
                            Logger.shared.log("State", "SyncCoreHost: the first launch's batch got messages.dialogsNotModified for the root list; sent again")
                            host.feed(.answered(token: token, answer: .failed(error: .transient)))
                            return
                        }
                        rootDialogs = dialogs
                    case let .error(error):
                        Logger.shared.log("State", "SyncCoreHost: the first launch's root page failed (\(error.errorCode) \(error.errorDescription ?? "")); the batch is sent again")
                        host.feed(.answered(token: token, answer: .failed(error: .transient)))
                        return
                    }
                    var archiveDialogs: Api.messages.Dialogs?
                    var archiveWasLeftOut = false
                    switch archive {
                    case let .dialogs(dialogs):
                        if case .dialogsNotModified = dialogs {
                            archiveDialogs = nil
                        } else {
                            archiveDialogs = dialogs
                        }
                    case let .error(error):
                        Logger.shared.log("State", "SyncCoreHost: the first launch's archive page answered \(error.errorCode) \(error.errorDescription ?? ""); an empty archive page")
                        archiveDialogs = nil
                        archiveWasLeftOut = isServerError(error)
                    }
                    var chats = fetchedFirstLaunchPage(root: rootDialogs, archive: archiveDialogs, accountPeerId: accountPeerId)
                    chats.archiveWasLeftOut = archiveWasLeftOut
                    // The folders' error is no folders: the folders' sync asks for them later.
                    let firstLaunchFolders = folders.map(FirstLaunchFolders.init)
                    let answer = syncCoreFirstPageAnswer(state)
                    if case let .firstPage(firstState) = answer {
                        host.firstLaunchPages[token.n] = SyncCoreFirstLaunchPage(state: firstState.authorized, chats: chats, fetchStartedAt: fetchStartedAt, pinnedWriteMark: pinnedWriteMark, folders: firstLaunchFolders)
                    }
                    Logger.shared.log("State", "SyncCoreHost: the first launch's batch answered: \(chats.chatPeerIds.count) root dialogs (\(chats.pinnedItemIds?.count ?? 0) pinned), \(chats.peerGroupIds.count) archived, \(firstLaunchFolders.map { "\($0.filters.count) folders" } ?? "no folders (an error)")")
                    host.feed(.answered(token: token, answer: answer))
                case let .repeatNeeded(reason):
                    Logger.shared.log("State", "SyncCoreHost: the first launch's batch has a page not chained to the state that answered (\(reason)); nothing of it is used, sent again")
                    host.feed(.answered(token: token, answer: .failed(error: .transient)))
                }
            }
        }, error: { [weak host] error in
            queue.async {
                Logger.shared.log("State", "SyncCoreHost: the first launch's getState failed (\(error.errorCode) \(error.errorDescription ?? "")); the batch is sent again")
                host?.feed(.answered(token: token, answer: .failed(error: .transient)))
            }
        }))
    }

    func syncCoreCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreWritePlan) {
        let plan = AccountStateManager.syncCorePlanForTesting?(plan) ?? plan
        switch plan.origin {
        case .batch:
            self.syncCoreCommitBatch(host, token: token, plan: plan)
        case .difference:
            self.syncCoreCommitDifference(host, token: token, plan: plan)
        }
    }

    /// A pushed batch (decision 5): the snapshot over every group pushed (`initialStateWithUpdateGroups`), the guard
    /// against its state, the plan's merges and its state written once, the plan's updates through
    /// `finalStateWithUpdates`, then the replay in one transaction, as `runProcessBatch`. The machine decides what
    /// follows; the executor reports the final state's own reason to poll (`forcesPoll`) and `discard`. The push's
    /// channel part is the channel machine's (M3 Task 6): its spanned updates and `updateChannelPts` groups are not in
    /// the plan, and the channels the batch would poll go to the channel machine once it is applied.
    private func syncCoreCommitBatch(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreWritePlan) {
        // The app stores first (M7b); the extension resolves inline, the thread-info stage once (A6, A7).
        let references = host.referencePolicy
        let openPeers = host.refsOpenPeers
        let skeletons = host.kind == .mainApp ? host.refsSkeletons : nil
        let postbox = self.postbox
        let network = self.network
        let accountPeerId = self.accountPeerId
        let queue = self.queue
        let replayer = self.replayer

        let pushedGroups = plan.sources.compactMap { $0 as? SyncCoreGroupsBox }.flatMap(\.groups)
        let pushedPeers = self.pushedChannelPeers
        let guardState: AuthorizedAccountState.State?
        switch plan.`guard` {
        case let .state(s):
            guardState = s.authorized
        case .unguarded:
            guardState = nil
        case .noState:
            assertionFailure("a batch plan guarded by no state")
            guardState = nil
        }
        let merges = plan.merges.compactMap { $0 as? SyncCorePeersBox }
        let updates: [Api.Update] = plan.updates.compactMap { ($0.content as? SyncCoreUpdateBox)?.update }
        let polls = Atomic<Set<PeerId>>(value: Set())
        // A channel the push's channel part names without a stored state is polled by the channel machine already
        // (its updates cannot be sequenced): the batch's explicit poll of it would be a second one.
        var pushedChannels = Set<PeerId>()
        for group in pushedGroups {
            for update in group.updates {
                if let ranged = apiChannelUpdatePtsRange(update) {
                    pushedChannels.insert(PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(ranged.channelId)))
                }
            }
        }
        let polledByChannels = Atomic<Set<PeerId>>(value: Set())
        let plannedState = plan.state?.authorized
        let updatesDate = plan.updatesDate.map(syncCoreValue)

        // The snapshot is the account part's (M3's follow-up 2): the channel machine's updates and `updateChannelPts`
        // groups are its own commits', over their own snapshots, which ask their explicit channel polls. A peer only
        // they reference no longer rejects the account's part (`missingPeers`, a getDifference), nor do they feed its
        // reply ids or chat-info resolves. The groups' users and chats stay: they are merged either way.
        let accountGroups = pushedGroups.compactMap { group -> UpdateGroup? in
            if case .updateChannelPts = group {
                return nil
            }
            return group.withoutUpdates(where: syncCoreIsChannelUpdate)
        }
        let signal = initialStateWithUpdateGroups(postbox: postbox, groups: accountGroups)
        |> mapToSignal { [weak self] snapshot -> Signal<SyncCoreCommitResult, NoError> in
            guard let snapshot = snapshot else {
                return .single(.rejected(found: nil))
            }
            if let guardState = guardState, snapshot.state != guardState {
                Logger.shared.log("State", "SyncCoreHost: batch planned on \(guardState), stored \(snapshot.state)")
                return .single(.rejected(found: SyncCoreAccountState(snapshot.state)))
            }
            let _ = polledByChannels.swap(pushedChannels.filter { snapshot.channelStates[$0] == nil })
            var state = snapshot
            for box in merges {
                state.mergeChats(box.chats)
                state.mergeUsers(box.users)
            }
            if let plannedState = plannedState {
                state.updateState(plannedState)
            }
            return finalStateWithUpdates(accountPeerId: accountPeerId, postbox: postbox, network: network, state: state, updates: updates, shouldPoll: false, missingUpdates: false, shouldResetChannels: false, updatesDate: updatesDate, asyncResetChannels: nil, channelPolls: { peerIds in
                let _ = polls.modify { $0.union(peerIds) }
            }, references: references)
            |> deliverOn(queue)
            |> mapToSignal { finalState -> Signal<SyncCoreCommitResult, NoError> in
                if !finalState.discard && !finalState.state.preCachedResources.isEmpty {
                    for (resource, data) in finalState.state.preCachedResources {
                        postbox.mediaBox.storeResourceData(resource.id, data: data)
                    }
                }
                let removePossiblyDeliveredMessagesUniqueIds = self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary()
                return postbox.transaction { transaction -> SyncCoreCommitResult in
                    defer { syncCoreForgetStoredPushedChannelPeers(pushedPeers, transaction: transaction) }
                    if finalState.discard {
                        return .discarded
                    }
                    guard let replayedState = replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, transaction: transaction) else {
                        return .rejected(found: syncCoreStoredState(transaction))
                    }
                    syncCoreAuditCommit(plannedState: plannedState, transaction: transaction)
                    // What the stored messages reference and the store lacks becomes a persisted follow-up (M7b).
                    syncCoreRegisterReferences(transaction: transaction, messages: syncCoreStoredMessages(state: finalState.state), openPeers: openPeers, skeletons: skeletons)
                    return .applied(events: syncCoreEventsBox(AccountFinalStateEvents(state: replayedState)), forcesPoll: finalState.shouldPoll)
                }
            }
        }
        host.inFlight(token).set(signal.start(next: { [weak self, weak host] result in
            queue.async {
                guard let host else {
                    return
                }
                host.feed(.committed(token: token, result: result))
                if case .applied = result {
                    let requested = polls.with { $0 }.subtracting(polledByChannels.with { $0 })
                    if !requested.isEmpty {
                        self?.syncCoreRequestChannelPolls(host, peerIds: requested)
                    }
                }
            }
        }))
    }

    /// A difference answer (decision 6): `applyDifferenceAnswer`'s steps, with the states found on a rejection: the
    /// snapshot against the state the request was made from (the plan's guard), then the replay's own verification.
    /// The channels the difference names for a reset are written as owed (`invalidatedChannels`, with this launch's
    /// marker) in the replay's transaction, and the channel machine resets them as soon as the slice commits, beside the
    /// chain's next slice (the owner, 2026-11-02: "Start after first slice", superseding M3 Task 6's chain-end rule); the
    /// extension's at once, on its own core (Task 8). The extension's replay keeps the stored date
    /// (`.verifiedKeepingStoredDate`).
    private func syncCoreCommitDifference(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreWritePlan) {
        guard case let .state(basis) = plan.`guard`, let box = plan.sources.first as? SyncCoreDifferenceBox else {
            // `differencePlan` always sets both. Answered, so that the poll asks again instead of waiting for an
            // answer that never comes (we never abandon syncing).
            Logger.shared.log("State", "SyncCoreHost: a difference plan without its request's state or its answer")
            host.feed(.committed(token: token, result: .rejected(found: nil)))
            return
        }
        let postbox = self.postbox
        let network = self.network
        let accountPeerId = self.accountPeerId
        let queue = self.queue
        let replayer = self.replayer
        let requestedFrom = basis.authorized
        let difference = box.difference
        let sentAt = box.sentAt
        let plannedState = plan.state?.authorized
        let isExtension = host.kind == .notificationExtension
        let references = host.referencePolicy
        let openPeers = host.refsOpenPeers
        let skeletons = isExtension ? nil : host.refsSkeletons
        let replayPolicy = isExtension ? DifferencePolicy.notificationExtension.replayPolicy : DifferencePolicy.mainApp.replayPolicy
        let currentValidityMarker = self.currentValidityMarker
        let asked = Atomic<[(peerId: PeerId, pts: Int32?)]>(value: [])
        // The channels whose carried top message the commit stored (the main app's, layer 238), set in its transaction.
        let storedTops = Atomic<[PeerId: MessageIndex]>(value: [:])
        let deferredCarriedTops = self.deferredCarriedTopNotifications
        let asyncResetChannels: ([(peer: Peer, pts: Int32?)]) -> Void = { peers in
            let _ = asked.modify { current in
                var current = current
                for peer in peers where peer.peer.id.namespace == Namespaces.Peer.CloudChannel && !current.contains(where: { $0.peerId == peer.peer.id }) {
                    current.append((peer.peer.id, peer.pts))
                }
                return current
            }
        }

        let signal = initialStateWithDifference(postbox: postbox, difference: difference)
        |> mapToSignal { [weak self] snapshot -> Signal<SyncCoreCommitResult, NoError> in
            guard let snapshot = snapshot else {
                return .single(.rejected(found: nil))
            }
            if snapshot.initialState.state != requestedFrom {
                Logger.shared.log("State", "pollDifference initial state \(requestedFrom) != current state \(snapshot.initialState.state)")
                return .single(.rejected(found: SyncCoreAccountState(snapshot.initialState.state)))
            }
            return finalStateWithDifference(accountPeerId: accountPeerId, postbox: postbox, network: network, state: snapshot, difference: difference, asyncResetChannels: asyncResetChannels, references: references, tooLongChannelTops: isExtension ? .none : .storeCarriedMessage(sentAt: sentAt))
            |> deliverOn(queue)
            |> mapToSignal { finalState -> Signal<SyncCoreCommitResult, NoError> in
                if !finalState.state.preCachedResources.isEmpty {
                    for (resource, data) in finalState.state.preCachedResources {
                        postbox.mediaBox.storeResourceData(resource.id, data: data)
                    }
                }
                let removePossiblyDeliveredMessagesUniqueIds = self?.removePossiblyDeliveredMessagesUniqueIds ?? Dictionary()
                return postbox.transaction { transaction -> SyncCoreCommitResult in
                    // The carried tops through the records of recent deletions and edits once more, now (layer 238).
                    let checkedState = finalStateRecheckingCarriedTops(transaction: transaction, finalState: finalState, sentAt: sentAt)
                    let _ = storedTops.swap(checkedState.storedChannelTops)
                    // Read before the replay stores them, as its prepass reads what it leaves out.
                    let deferred = newIncomingCarriedTops(transaction: transaction, finalState: checkedState)
                    guard let replayedState = replayer.applyReplay(checkedState, policy: replayPolicy, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, transaction: transaction) else {
                        return .rejected(found: syncCoreStoredState(transaction))
                    }
                    if !deferred.isEmpty {
                        // Notified by each channel's own commit (`syncCoreTakeDeferredCarriedTopNotification`).
                        let _ = deferredCarriedTops.modify { current in
                            var current = current
                            for (peerId, id) in deferred {
                                if let waiting = current[peerId], waiting.id >= id.id {
                                    continue
                                }
                                current[peerId] = id
                            }
                            return current
                        }
                    }
                    syncCoreAuditCommit(plannedState: plannedState, transaction: transaction)
                    // What the stored messages reference and the store lacks becomes a persisted follow-up (M7b; the
                    // extension's, what its inline resolve left, A6).
                    syncCoreRegisterReferences(transaction: transaction, messages: syncCoreStoredMessages(state: checkedState.state), openPeers: openPeers, skeletons: skeletons)
                    let owed = asked.with { $0 }
                    if !owed.isEmpty, let state = transaction.getState() as? AuthorizedAccountState {
                        var invalidatedChannels = state.invalidatedChannels.filter { record in !owed.contains(where: { $0.peerId == record.peerId }) }
                        for channel in owed {
                            invalidatedChannels.append(AuthorizedAccountState.InvalidatedChannel(peerId: channel.peerId, pts: channel.pts, validityMarker: currentValidityMarker))
                        }
                        transaction.setState(state.withInvalidatedChannels(invalidatedChannels))
                    }
                    // The difference paths replay whatever the final state's flags say (Q10).
                    return .applied(events: syncCoreEventsBox(AccountFinalStateEvents(state: replayedState)), forcesPoll: false)
                }
            }
        }
        host.inFlight(token).set(signal.start(next: { [weak host] result in
            queue.async {
                guard let host else {
                    return
                }
                if case .applied = result {
                    host.chainEndPts = plannedState?.pts
                    let channelIds = asked.with { $0 }.map { $0.peerId.id._internalGetInt64Value() }
                    if isExtension {
                        host.resetChannelsNow(channelIds)
                    } else {
                        host.askChannelResets(channelIds, tops: syncCoreChannelTooLongTops(difference, stored: storedTops.with { $0 }))
                    }
                }
                host.feed(.committed(token: token, result: result))
            }
        }))
    }

    /// `replayPrebuilt`: `runReplayPrebuilt`'s replay; the caller's completion runs after the answer is fed,
    /// whatever the replay came to.
    func syncCoreReplayPrebuilt(_ host: any SyncCoreHosting, token: SyncCoreToken, box: SyncCorePrebuiltBox) {
        let finalState = box.finalState
        if !finalState.state.preCachedResources.isEmpty {
            for (resource, data) in finalState.state.preCachedResources {
                self.postbox.mediaBox.storeResourceData(resource.id, data: data)
            }
        }
        let queue = self.queue
        let replayer = self.replayer
        let removePossiblyDeliveredMessagesUniqueIds = self.removePossiblyDeliveredMessagesUniqueIds
        let signal = self.postbox.transaction { transaction -> SyncCoreCommitResult in
            guard let replayedState = replayer.applyReplay(finalState, policy: .verified, removePossiblyDeliveredMessagesUniqueIds: removePossiblyDeliveredMessagesUniqueIds, transaction: transaction) else {
                return .rejected(found: syncCoreStoredState(transaction))
            }
            return .applied(events: syncCoreEventsBox(AccountFinalStateEvents(state: replayedState)), forcesPoll: false)
        }
        host.inFlight(token).set(signal.start(next: { [weak host] result in
            queue.async {
                guard let host else {
                    return
                }
                host.feed(.committed(token: token, result: result))
                box.completion()
            }
        }))
    }

    /// `waitBeforeReset n`: `AccountStateManager.consecutiveResetDelay(n)`, held where the old path holds its delayed
    /// reset (`accountResetDisposable`, disposed only in `deinit`); no wait for the first reset in a row.
    func syncCoreWaitBeforeReset(_ host: any SyncCoreHosting, token: SyncCoreToken, n: UInt64) {
        let count = Int(clamping: n)
        host.resetCount = count
        let resetDelay = AccountStateManager.consecutiveResetDelay(count)
        if resetDelay > 0.0 {
            Logger.shared.log("State", "differenceTooLong: reset \(count) in a row in this cycle, waiting \(resetDelay) s first")
            self.accountResetDisposable.set((Signal<Never, NoError>.complete()
            |> delay(resetDelay, queue: self.queue)).start(completed: { [weak host] in
                host?.feed(.timerFired(token: token))
            }))
        } else {
            host.feed(.timerFired(token: token))
        }
    }

    /// `resetAccount pts`: `_internal_resetAccountState`, held in `accountResetDisposable`, never lowering a stored pts
    /// another writer moved past `pts` (D-e); then the stored state is read for the machine's projection, and each
    /// channel the reset's write moved is the channel machine's `storeChanged` (M3's follow-up 4): it polls from there.
    func syncCoreResetAccount(_ host: any SyncCoreHosting, token: SyncCoreToken, pts: UInt64) {
        let replyPts = syncCoreValue(pts)
        Logger.shared.log("State", "SyncCoreHost: reset \(host.resetCount) to pts \(replyPts)")
        self.syncCoreRunReset(host, token: token, pts: replyPts, keepsHigherStoredPts: true, installing: nil)
    }

    /// `firstLaunchCommit batch state` (M8b): a first launch (no inner state stored) is the account reset installing the
    /// batch's state with the page the batch fetched (`firstLaunchPages`), in its one transaction, with no request of its
    /// own. It writes nothing unless the record still has no inner state, nor when the answers are too old to store
    /// (`FetchedAnswerAge`); the machine then reads what is stored (none: the batch again after the backoff). The
    /// batch's page for this state is always held: the model proves its commit finds it (`first_commit_takes_its_batch`).
    /// Without it (a host bug) the reset fetches the page itself, as M8a's did: correct, but more round trips, so a debug
    /// build stops there.
    func syncCoreFirstLaunchCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, batch: SyncCoreToken, state: SyncCoreAccountState) {
        let installing = state.authorized
        let page = host.firstLaunchPages.removeValue(forKey: batch.n)
        var prefetched: (chats: FetchedChatList, fetchStartedAt: Double, pinnedWriteMark: Int64, folders: FirstLaunchFolders?)?
        if let page, page.state == installing {
            prefetched = (chats: page.chats, fetchStartedAt: page.fetchStartedAt, pinnedWriteMark: page.pinnedWriteMark, folders: page.folders)
        } else {
            Logger.shared.log("State", "SyncCoreHost: UNEXPECTED: the first launch's commit has no page of its batch \(batch.n) (held: \(page != nil)); fetching one, more round trips")
            assertionFailure("a first launch's commit without its batch's page")
        }
        Logger.shared.log("State", "SyncCoreHost: first launch, a reset installing pts \(installing.pts), qts \(installing.qts), date \(installing.date), seq \(installing.seq), \(prefetched == nil ? "fetching its page" : "with the batch's page")")
        self.syncCoreRunReset(host, token: token, pts: installing.pts, keepsHigherStoredPts: false, installing: installing, prefetched: prefetched)
    }

    /// The reset's run on the core path, both kinds: the write, then the stored state read for the machine's projection,
    /// and each channel the write moved as the channel machine's `storeChanged`.
    private func syncCoreRunReset(_ host: any SyncCoreHosting, token: SyncCoreToken, pts replyPts: Int32, keepsHigherStoredPts: Bool, installing: AuthorizedAccountState.State?, prefetched: (chats: FetchedChatList, fetchStartedAt: Double, pinnedWriteMark: Int64, folders: FirstLaunchFolders?)? = nil) {
        let postbox = self.postbox
        let queue = self.queue
        let moved = Atomic<Set<PeerId>>(value: Set())
        let chatListResetEpoch = self.chatListResetEpoch
        let openPeers = host.refsOpenPeers
        let skeletons = host.refsSkeletons
        let reset = _internal_resetAccountState(postbox: postbox, network: self.network, accountPeerId: self.accountPeerId, pts: replyPts, keepsHigherStoredPts: keepsHigherStoredPts, installing: installing, requiresInnerState: installing == nil, prefetched: prefetched, wroteChannels: { channels in
            // Inside the reset's transaction, which rebuilt the chat-list holes: a page sent before it writes nothing.
            let _ = moved.swap(channels)
            let _ = chatListResetEpoch.modify { $0 + 1 }
        }, registerReferences: SyncCoreHost.storesFirst ? { transaction, messages in
            // The page is stored first; what it references is a follow-up (M7b).
            syncCoreRegisterReferences(transaction: transaction, messages: messages, openPeers: openPeers, skeletons: skeletons)
        } : nil, followUps: self.accountResetFollowUps)
        self.accountResetDisposable.set((reset
        |> deliverOn(queue)).start(completed: { [weak self, weak host] in
            guard let self else {
                return
            }
            let channels = moved.with { $0 }
            self.accountResetDisposable.set(postbox.transaction { transaction -> (AuthorizedAccountState.State?, [(PeerId, SyncCoreChannelState?)], Set<SyncCoreChatListHoleKey>) in
                let stored = (transaction.getState() as? AuthorizedAccountState)?.state
                let states = channels.map { peerId in
                    (peerId, (transaction.getPeerChatState(peerId) as? ChannelState).map(SyncCoreChannelState.init))
                }
                // The chat-list holes after the write, which rebuilt them.
                var holes = Set<SyncCoreChatListHoleKey>()
                for groupId in [PeerGroupId.root, Namespaces.PeerGroup.archive] {
                    for hole in transaction.allChatListHoles(groupId: groupId) {
                        holes.insert(SyncCoreChatListHoleKey(ChatListHolesEntry(groupId: groupId, hole: hole)))
                    }
                }
                return (stored, states, holes)
            }.start(next: { [weak self, weak host] stored, states, holes in
                queue.async {
                    guard let host else {
                        return
                    }
                    if stored != nil {
                        // A first launch's write (or a state another writer stored meanwhile): the other machines start
                        // (M8a), before the channels the write moved are told, without the wants of holes it removed.
                        host.startOthers(storedChatListHoles: holes)
                    }
                    host.feed(.resetDone(token: token, stored: stored.map { SyncCoreAccountState($0) }))
                    for (peerId, state) in states where peerId.namespace == Namespaces.Peer.CloudChannel {
                        host.feedChannel(.storeChanged(channel: SyncCoreChannelId(peerId.id._internalGetInt64Value()), stored: state))
                    }
                    // The reset rebuilt the chat list: the first page is read again (M7).
                    self?.syncCorePriorityReadFirstPage(host)
                }
            }))
        }))
    }

    /// `dispatch`: `runDispatchEvents`, with the delivered incoming ids for the barriers.
    func syncCoreDispatch(_ host: any SyncCoreHosting, token: SyncCoreToken, events: AccountFinalStateEvents) {
        let completed: () -> Void = { [weak self, weak host] in
            guard let self else {
                return
            }
            self.eventHub.dispatchAfterNotificationMessages(events)
            if let updatedQts = events.updatedQts {
                self.appliedQtsPromise.set(.single(updatedQts))
            }
            let incoming: SyncCoreIncomingBox? = events.addedIncomingMessageIds.isEmpty ? nil : SyncCoreIncomingBox(messageIds: events.addedIncomingMessageIds)
            host?.feed(.dispatched(token: token, incoming: incoming))
        }
        self.eventHub.dispatch(events, completed: completed)
    }

    /// `endChain`: the resets the chain's slices started (each as its slice committed, `askChannelResets`) that still
    /// run take the chain's end, and the account waits for the channel machine's context to settle (`resetsSettled` →
    /// `channelResetsEnded`); the machine delivers the chain's events at once all the same, since the context's carry
    /// none of them.
    func syncCoreEndChain(_ host: any SyncCoreHosting, token: SyncCoreToken, events: AccountFinalStateEvents) {
        let taken = host.chainEndTaken()
        let endPts = host.chainEndPts.map { "\($0)" } ?? "none"
        Logger.shared.log("State", "SyncCoreHost: chain ended, pts \(endPts), channel resets running \(taken)")
        host.chainEndPts = nil
        host.feed(.chainEnded(token: token, taken: taken))
    }

    /// `probe`: the barrier's `help.test` round trip (`runStateBarrier`); an error passes too.
    func syncCoreProbe(_ host: any SyncCoreHosting, token: SyncCoreToken) {
        let signal = self.network.request(Api.functions.help.test())
        |> deliverOn(self.queue)
        host.inFlight(token).set(signal.start(error: { [weak host] _ in
            host?.feed(.probed(token: token))
        }, completed: { [weak host] in
            host?.feed(.probed(token: token))
        }))
    }

    /// `status`: `isUpdating`, and at a cycle's end `significantStateUpdateCompleted`, as `finishPollCycle`.
    func syncCoreStatus(_ status: SyncCoreSyncStatus) {
        switch status {
        case .catchingUp:
            self.currentIsUpdatingValue = true
        case .idle:
            self.currentIsUpdatingValue = false
            self.eventHub.notifySignificantStateUpdateCompleted()
        }
    }

    /// The priority machine's status (M7 decision 4): `chatListCurrent` ends the "Updating…" title on the core path
    /// (`AccountStateManager.isUpdatingChatList`); every other `isUpdating` consumer still waits for `idle`.
    func syncCorePriorityStatus(_ status: SyncCorePriorityStatus) {
        switch status {
        case .catchingUp:
            self.currentChatListCatchingUp = true
        case .chatListCurrent, .idle:
            self.currentChatListCatchingUp = false
        }
    }

    /// The first page (M7 decision 5): the root list's top 20 entries as the store holds them, their channels, and
    /// whether a chat-list hole lies above the 20th (after a fresh login or an account reset the top is a hole).
    /// `thenChainEnded`: the chain's end, fed after the page (`endChain`), unless a newer chain started (by the host's
    /// count of chains).
    func syncCorePriorityReadFirstPage(_ host: any SyncCoreHosting, thenChainEnded: Int? = nil) {
        let queue = self.queue
        let _ = (self.postbox.transaction { transaction -> ([SyncCoreFirstPageEntry], Bool) in
            return syncCoreFirstPage(transaction)
        }).start(next: { [weak host] entries, holeAbove in
            queue.async {
                host?.priorityFirstPageRead(entries: entries, holeAbove: holeAbove, thenChainEnded: thenChainEnded)
            }
        })
    }

    /// The foreground's read (decision 4): the stored state, for the machine's projection.
    func syncCoreReadStoredState(_ host: any SyncCoreHosting) {
        let queue = self.queue
        let _ = (self.postbox.transaction { transaction -> AuthorizedAccountState.State? in
            return (transaction.getState() as? AuthorizedAccountState)?.state
        }).start(next: { [weak host] stored in
            queue.async {
                host?.feed(.storeChanged(stored: stored.map { SyncCoreAccountState($0) }))
            }
        })
    }
}

/// The first page's size: the root list's top 20 entries.
let syncCoreFirstPageSize = 20

/// A root list entry of the first page as the store holds it: its chat and its index (pinned chats rank first).
struct SyncCoreFirstPageEntry: Equatable {
    let peerId: PeerId
    let index: ChatListIndex
}

/// A channel's newest message as an `updateChannelTooLong` carries it (flags.1: `last_msg_id`, `last_msg_date`).
struct SyncCoreChannelTop: Equatable {
    let id: Int32
    let date: Int32
    /// The commit stored the message the update carried (layer 238's `last_message`): the store shows the channel at its
    /// top, so it is no work of the first page's (`syncCoreRankedFirstPage`) and its reset waits for the release.
    var stored: Bool = false
}

/// The tops the difference's `updateChannelTooLong`s carry, by channel id (one without flags.1 carries none); `stored`:
/// the channels whose carried message its commit stored (`AccountFinalState.storedChannelTops`), each at that message.
func syncCoreChannelTooLongTops(_ difference: Api.updates.Difference, stored: [PeerId: MessageIndex] = [:]) -> [Int64: SyncCoreChannelTop] {
    let updates: [Api.Update]
    switch difference {
    case let .difference(data):
        updates = data.otherUpdates
    case let .differenceSlice(data):
        updates = data.otherUpdates
    case .differenceEmpty, .differenceTooLong:
        updates = []
    }
    var tops: [Int64: SyncCoreChannelTop] = [:]
    for update in updates {
        guard case let .updateChannelTooLong(data) = update else {
            continue
        }
        if let index = stored[PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(data.channelId))] {
            tops[data.channelId] = SyncCoreChannelTop(id: index.id.id, date: index.timestamp, stored: true)
        } else if let id = data.lastMsgId, let date = data.lastMsgDate {
            tops[data.channelId] = SyncCoreChannelTop(id: id, date: date)
        }
    }
    return tops
}

/// The first page's channels (M7a): the store's top entries merged with the channels the current catch-up named too
/// long, each placed by the top its `updateChannelTooLong` carried (a stored one by the later of that and its stored
/// index, so a pinned chat keeps its place), and the channels among the first `size` of that. The named channel's
/// message is not stored until its reset, so its place is the server's word, kept in memory only. One whose update
/// carried no top (an older server) is on the page whatever its place, as M7a's stopgap had every named channel (the
/// owner, 2026-11-02: "For now we should play it safe"). One whose update carried its message, which the commit stored
/// (`SyncCoreChannelTop.stored`, layer 238), ranks but is none of the page's channels: the store shows it as the server
/// has it, so `chatListCurrent` does not wait for its reset, which waits for the release like an off-page one's.
func syncCoreRankedFirstPage(store: [SyncCoreFirstPageEntry], named: [UInt64], tops: [UInt64: SyncCoreChannelTop], size: Int = syncCoreFirstPageSize) -> [UInt64] {
    var ranked: [(peerId: PeerId, index: ChatListIndex)] = store.map { ($0.peerId, $0.index) }
    var unranked: [UInt64] = []
    for id in named {
        guard let top = tops[id] else {
            unranked.append(id)
            continue
        }
        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(Int64(bitPattern: id)))
        let index = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: top.id), timestamp: top.date))
        if let i = ranked.firstIndex(where: { $0.peerId == peerId }) {
            ranked[i].index = max(ranked[i].index, index)
        } else {
            ranked.append((peerId, index))
        }
    }
    ranked.sort(by: { $0.index > $1.index })
    var channels: [UInt64] = ranked.prefix(size).compactMap { entry -> UInt64? in
        guard entry.peerId.namespace == Namespaces.Peer.CloudChannel else {
            return nil
        }
        return UInt64(bitPattern: entry.peerId.id._internalGetInt64Value())
    }
    for id in unranked where !channels.contains(id) {
        channels.append(id)
    }
    return channels.filter { tops[$0]?.stored != true }
}

/// The root list's top `size` entries (pinned chats first, then by index) with their indices, and whether a chat-list
/// hole lies above the last of them (any hole, when the list has fewer). A chat whose peer the store lacks keeps its
/// place (M7a's left-open note; the owner, 2026-11-03: "Then do the deferred core items"): before, the page came up
/// one short and any hole counted as above it, so that catch-up ended only at the cap.
func syncCoreFirstPage(_ transaction: Transaction, size: Int = syncCoreFirstPageSize) -> ([SyncCoreFirstPageEntry], Bool) {
    let (indices, holeAmong) = transaction.getTopChatListIndices(groupId: .root, count: size)
    let entries = indices.map { SyncCoreFirstPageEntry(peerId: $0.messageIndex.id.peerId, index: $0) }
    let holeAbove: Bool
    if holeAmong {
        holeAbove = true
    } else if entries.count < size {
        holeAbove = !transaction.allChatListHoles(groupId: .root).isEmpty
    } else if let last = entries.last {
        holeAbove = transaction.allChatListHoles(groupId: .root).contains(where: { ChatListIndex(pinningIndex: nil, messageIndex: $0.index) > last.index })
    } else {
        holeAbove = false
    }
    return (entries, holeAbove)
}

private func syncCoreStoredState(_ transaction: Transaction) -> SyncCoreAccountState? {
    return ((transaction.getState() as? AuthorizedAccountState)?.state).map { SyncCoreAccountState($0) }
}

/// nil for no events: the machine queues no delivery for them, as `insertDispatchEvents` does not.
private func syncCoreEventsBox(_ events: AccountFinalStateEvents) -> SyncCoreEventsBox? {
    if events.isEmpty {
        return nil
    }
    return SyncCoreEventsBox(events: events)
}

/// The runtime audit (spec section 8), DEBUG only: an applied commit wrote exactly the state the machine planned.
private func syncCoreAuditCommit(plannedState: AuthorizedAccountState.State?, transaction: Transaction) {
    #if DEBUG
    if let plannedState = plannedState {
        let stored = (transaction.getState() as? AuthorizedAccountState)?.state
        if stored != plannedState {
            assertionFailure("SyncCoreHost: the commit stored \(String(describing: stored)), the core planned \(plannedState)")
        }
    }
    #endif
}

/// A first launch's batch's page (M8b), held by the host for the batch's commit: the state it was answered with, the
/// page built from its two answers, when the batch went out and the pinned lists' write mark before it.
struct SyncCoreFirstLaunchPage {
    let state: AuthorizedAccountState.State
    let chats: FetchedChatList
    let fetchStartedAt: Double
    let pinnedWriteMark: Int64
    /// The batch's folders, nil when their request answered an error.
    let folders: FirstLaunchFolders?
}
