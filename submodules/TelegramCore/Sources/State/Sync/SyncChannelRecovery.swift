import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives
import EncryptionProvider

/// How a commit treats what its messages reference (M7b, the plan's "M7b addendum").
enum SyncReferencePolicy {
    /// Every resolve stage before the commit (the old path).
    case inline
    /// Every resolve stage before the commit, the thread-info stage once (the core path's extension: it resolves inline,
    /// A6, and C10 goes, A7).
    case inlineOnce
    /// Stored first (the core path's app): only the two exceptions resolve before the commit (A2), thread infos of a
    /// topic not stored and chat infos needed for listing; the rest is registered as follow-ups in the replay's own
    /// transaction (`syncCoreRegisterReferences`).
    case storeFirst
}

/// The channels an update batch could not apply in place. `UpdateInterpreter` (Sync/UpdateInterpreter.swift)
/// collects them while it interprets the batch, and `finalStateWithChannelRecovery` (below) recovers them: each is
/// polled with getChannelDifference on the push path, or reset on the difference path.
///
/// It wraps the two containers the interpreter kept as locals, unchanged: `channelIds` is built from them exactly as
/// before, and its iteration order is the order the polled branches are merged in.
struct ChannelRecoveryRequests {
    /// A key is a poll request; its value is the pts an `updateChannelTooLong` named (nil: none). Optional-valued,
    /// so a request is inserted with `updateValue(_:forKey:)`: `polls[peerId] = nil` REMOVES the key, which is how
    /// seven sites requested nothing from 2023-01-31 until G1 was fixed.
    private var polls: [PeerId: Int32?] = [:]
    /// Channels whose update arrived after a pts gap.
    private var gaps = Set<PeerId>()
    /// The latest `last_msg_date` an `updateChannelTooLong` (layer 234) named for a channel with a poll request.
    private var lastMessageDates: [PeerId: Int32] = [:]
    /// The newest message an `updateChannelTooLong` carried (layer 238's `last_message`, flags.2) for a channel with a
    /// poll request.
    private var lastMessages: [PeerId: StoreMessage] = [:]
    
    /// Nothing to recover.
    var isEmpty: Bool {
        return self.polls.isEmpty && self.gaps.isEmpty
    }
    
    /// Every channel to recover, built afresh on each read.
    var channelIds: Set<PeerId> {
        return Set(self.polls.keys).union(self.gaps)
    }
    
    func isPollRequested(_ peerId: PeerId) -> Bool {
        if case .none = self.polls[peerId] {
            return false
        } else {
            return true
        }
    }
    
    /// The date of the newest message an `updateChannelTooLong` named for `peerId`; nil when none named one.
    func lastMessageDate(for peerId: PeerId) -> Int32? {
        return self.lastMessageDates[peerId]
    }

    /// Notes the date of the channel message an `updateChannelTooLong` stood for, keeping the latest.
    mutating func noteLastMessageDate(_ peerId: PeerId, date: Int32) {
        self.lastMessageDates[peerId] = max(self.lastMessageDates[peerId] ?? date, date)
    }

    /// The newest message an `updateChannelTooLong` carried for `peerId`; nil when none carried one.
    func lastMessage(for peerId: PeerId) -> StoreMessage? {
        return self.lastMessages[peerId]
    }

    /// Notes the channel message an `updateChannelTooLong` carried, keeping the newest by id. `message` is a cloud
    /// message of `peerId`'s (the caller checks).
    mutating func noteLastMessage(_ peerId: PeerId, message: StoreMessage) {
        if let current = self.lastMessages[peerId], case let .Id(currentId) = current.id, case let .Id(id) = message.id, currentId.id >= id.id {
            return
        }
        self.lastMessages[peerId] = message
    }

    /// The pts hint of the poll request for `peerId`; nil without a hint or without a request (a gap only).
    func ptsHint(for peerId: PeerId) -> Int32? {
        if let hint = self.polls[peerId] {
            return hint
        } else {
            return nil
        }
    }
    
    /// Requests a poll of `peerId` (a reset on the difference path) unless one is already requested, which keeps
    /// its hint. Returns whether this call requested it.
    @discardableResult
    mutating func requestPoll(_ peerId: PeerId, ptsHint: Int32?) -> Bool {
        if case .none = self.polls[peerId] {
            self.polls.updateValue(ptsHint, forKey: peerId)
            return true
        } else {
            return false
        }
    }
    
    /// An update for a channel the batch has no `ChannelState` for: a poll request without a hint (G1). Returns
    /// whether this call requested it.
    @discardableResult
    mutating func noteUnknownChannelState(_ peerId: PeerId) -> Bool {
        return self.requestPoll(peerId, ptsHint: nil)
    }
    
    /// An update for `peerId` arrived after a pts gap. Returns whether it is the batch's first for the channel.
    mutating func markGap(_ peerId: PeerId) -> Bool {
        return self.gaps.insert(peerId).inserted
    }
}

/// What a difference does with the top an `updateChannelTooLong` tells of a channel it resets afterwards, until the
/// reset (`finalStateWithChannelRecovery`'s asynchronous resets).
enum ChannelTooLongTopPolicy {
    /// The old path (layer 234): the dialog sorts at the date the update names (`.RaiseChatListMinTimestamp`), which the
    /// reset always restores.
    case raiseChatListMinTimestamp
    /// The core path's app (layer 238): the message the update carries is stored as the dialog's top with the
    /// difference (`.UpperHistoryBlock`, so Postbox holes the history below it, and without the pts, the anchor or the
    /// hole from the previous state the reset writes), and `AccountFinalState.storedChannelTops` names the channels it
    /// stored, whose resets the first page then does not wait for (`syncCoreRankedFirstPage`). `sentAt` is when the
    /// difference's request went out (`FetchedAnswerAge`'s clock), for the record of recent edits.
    case storeCarriedMessage(sentAt: Double)
    /// The core path's extension: nothing (it resets each channel right after the commit).
    case none
}

/// `finalState` with its carried tops (`storedChannelTops`, `.storeCarriedMessage`) put through the records of recent
/// deletions and edits again, in the replay's transaction (the core path's difference commit). The recovery's pass ran
/// before the resolve stages' requests, and a channel commit may delete or edit one meanwhile: a carried top moves no
/// pts, so nothing else keeps a stale one from being stored over that. An answer too old to store
/// (`FetchedAnswerAge`, timed from its request: its resolve stages retry until they are answered) may predate a deletion
/// the record has already forgotten, so then no carried top is stored, and each channel waits for its reset as one
/// whose update carries none. A top it drops is out of `storedChannelTops` too.
func finalStateRecheckingCarriedTops(transaction: Transaction, finalState: AccountFinalState, sentAt: Double) -> AccountFinalState {
    let carriedTopIds = Set(finalState.storedChannelTops.values.map { $0.id })
    if carriedTopIds.isEmpty {
        return finalState
    }
    let tooOld = FetchedAnswerAge.isTooOldToStore(answeredAt: sentAt)
    if tooOld {
        Logger.shared.log("State", "channel too long: the difference is too old to store its carried tops (\(carriedTopIds.map { $0.peerId }))")
    }
    func isCarried(_ message: StoreMessage) -> Bool {
        if case let .Id(id) = message.id {
            return carriedTopIds.contains(id)
        }
        return false
    }
    var result = finalState
    var kept = Set<MessageId>()
    var operations: [AccountStateMutationOperation] = []
    for operation in finalState.state.operations {
        guard case let .AddMessages(messages, location) = operation, location == .UpperHistoryBlock, messages.contains(where: isCarried) else {
            operations.append(operation)
            continue
        }
        let carried = tooOld ? [] : messages.filter(isCarried)
        let notDeleted = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: carried, logTag: "State", logPrefix: "channel too long, carried messages at the commit")
        let rechecked = fetchedMessagesWithRecentEdits(transaction: transaction, messages: notDeleted, since: sentAt, logTag: "State", logPrefix: "channel too long, carried messages at the commit")
        for message in rechecked {
            if case let .Id(id) = message.id {
                kept.insert(id)
            }
        }
        let remaining = messages.filter { !isCarried($0) } + rechecked
        if !remaining.isEmpty {
            operations.append(.AddMessages(remaining, location))
        }
    }
    result.state.operations = operations
    result.storedChannelTops = finalState.storedChannelTops.filter { kept.contains($0.value.id) }
    return result
}

/// Recovers the channels an update batch could not apply in place (`channelRecovery`), then resolves what the
/// state references. On the push path (`shouldResetChannels` false) each channel is polled on its own branch of the
/// state (`pollChannel`) and the branches are merged back in `channelRecovery.channelIds` order. On the difference
/// path the channels are reset (`resetChannels`), inline, or after the difference through `asyncResetChannels`
/// when the caller passes it. Then forum threads, associated messages, associated stories and missing chat infos
/// are resolved, in that order. A channel reset after the difference whose `updateChannelTooLong` named its last
/// message is treated by `tooLongChannelTops` until the reset: on the old path its dialog sorts at that message's date
/// (layer 234), on the core path's app the message the update carries is stored (layer 238; the core ranks a channel
/// whose update carried none by its in-memory top, `syncCoreChannelTooLongTops`).
func finalStateWithChannelRecovery(accountPeerId: PeerId, postbox: Postbox, network: Network, state initialState: AccountMutableState, channelRecovery: ChannelRecoveryRequests, shouldPoll: Bool, missingUpdates: Bool, shouldResetChannels: Bool, asyncResetChannels: (([(peer: Peer, pts: Int32?)]) -> Void)?, references: SyncReferencePolicy = .inline, tooLongChannelTops: ChannelTooLongTopPolicy = .raiseChatListMinTimestamp) -> Signal<AccountFinalState, NoError> {
    var updatedState = initialState
    var pollChannelSignals: [Signal<ChannelPollOutcome, NoError>] = []
    // The channels reset inline below, for `AccountFinalState.inlineChannelResets`.
    var inlineChannelResets: [(peerId: PeerId, pts: Int32?)] = []
    // The channels whose carried message is stored below, for `AccountFinalState.storedChannelTops`.
    let storedChannelTops = Atomic<[PeerId: MessageIndex]>(value: [:])
    if channelRecovery.isEmpty {
        pollChannelSignals = []
    } else if shouldResetChannels {
        var channelPeers: [Peer] = []
        for peerId in channelRecovery.channelIds {
            if let peer = updatedState.peers[peerId] {
                channelPeers.append(peer)
            } else {
                Logger.shared.log("State", "can't reset channel \(peerId): no peer found")
            }
        }
        
        if let asyncResetChannels = asyncResetChannels {
            pollChannelSignals = []
            switch tooLongChannelTops {
            case .raiseChatListMinTimestamp:
                for peer in channelPeers {
                    if let date = channelRecovery.lastMessageDate(for: peer.id) {
                        updatedState.raiseChatListMinTimestamp(peerId: peer.id, timestamp: date)
                    }
                }
            case let .storeCarriedMessage(sentAt):
                let carried = channelPeers.compactMap { channelRecovery.lastMessage(for: $0.id) }
                if !carried.isEmpty {
                    // Through the records of recent deletions and edits, as the reset's tops are (`applyPeerDialogs`): a
                    // post the app deleted while the difference was in flight is not stored again, and one edited since
                    // its request went out is stored as that edit (the reset, whose top may be newer, may never store it
                    // again).
                    let stateBeforeTops = updatedState
                    pollChannelSignals = [postbox.transaction { transaction -> ChannelPollOutcome in
                        let kept = fetchedMessagesWithoutRecentDeletions(transaction: transaction, messages: carried, logTag: "State", logPrefix: "channel too long, carried messages")
                        let messages = fetchedMessagesWithRecentEdits(transaction: transaction, messages: kept, since: sentAt, logTag: "State", logPrefix: "channel too long, carried messages")
                        var state = stateBeforeTops
                        var stored: [PeerId: MessageIndex] = [:]
                        for message in messages {
                            if case let .Id(id) = message.id {
                                stored[id.peerId] = MessageIndex(id: id, timestamp: message.timestamp)
                            }
                        }
                        if !messages.isEmpty {
                            Logger.shared.log("State", "channel too long: stored the carried top of \(stored.keys.sorted())")
                            state.addMessages(messages, location: .UpperHistoryBlock)
                        }
                        let _ = storedChannelTops.swap(stored)
                        return .applied(state, timeout: nil)
                    }]
                }
            case .none:
                break
            }
            asyncResetChannels(channelPeers.map({ peer -> (peer: Peer, pts: Int32?) in
                return (peer, channelRecovery.ptsHint(for: peer.id))
            }))
        } else {
            if !channelPeers.isEmpty {
                inlineChannelResets = channelPeers.map { peer -> (peerId: PeerId, pts: Int32?) in
                    return (peer.id, channelRecovery.ptsHint(for: peer.id))
                }
                // Recorded before the reset's request, dropped by the replay that applies it
                // (`recordInlineChannelResetsAhead`): a poll that ends before then (the extension's time budget) leaves
                // them to the app's next poll, which may no longer be told of them.
                let resetSignal = recordInlineChannelResetsAhead(postbox: postbox, channels: inlineChannelResets)
                |> mapToSignal { _ -> Signal<ChannelPollOutcome, NoError> in
                    return resetChannels(accountPeerId: accountPeerId, postbox: postbox, network: network, peers: channelPeers, state: updatedState)
                    |> map { resultState -> ChannelPollOutcome in
                        return .applied(resultState, timeout: nil)
                    }
                }
                pollChannelSignals = [resetSignal]
            } else {
                pollChannelSignals = []
            }
        }
    } else {
        for peerId in channelRecovery.channelIds {
            if let peer = updatedState.peers[peerId] {
                pollChannelSignals.append(pollChannel(accountPeerId: accountPeerId, postbox: postbox, network: network, peer: peer, state: updatedState.branch()))
            } else {
                Logger.shared.log("State", "can't poll channel \(peerId): no peer found")
            }
        }
    }
    
    let recoveredState = updatedState
    let resetInline = inlineChannelResets
    return combineLatest(pollChannelSignals)
    |> mapToSignal { states -> Signal<AccountFinalState, NoError> in
        var finalState: AccountMutableState = recoveredState
        var hadError = false
        
        if shouldResetChannels && states.count != 0 {
            assert(states.count == 1)
            finalState = states[0].state
        } else {
            for outcome in states {
                finalState.merge(outcome.state)
                switch outcome {
                case .channelUnavailable:
                    hadError = true
                case .applied, .noInputChannel:
                    break
                }
            }
        }
        
        return resolveForumThreads(accountPeerId: accountPeerId, postbox: postbox, source: .network(network), state: finalState)
        |> mapToSignal { finalState in
            let associated: Signal<AccountMutableState, NoError>
            switch references {
            case .inline, .inlineOnce:
                associated = resolveAssociatedMessages(accountPeerId: accountPeerId, postbox: postbox, network: network, state: finalState, repeatsThreads: references == .inline)
            case .storeFirst:
                associated = .single(finalState)
            }
            return associated
            |> mapToSignal { resultingState -> Signal<AccountFinalState, NoError> in
                let stories: Signal<AccountMutableState, NoError>
                if references == .storeFirst {
                    stories = .single(resultingState)
                } else {
                    stories = resolveAssociatedStories(postbox: postbox, network: network, accountPeerId: accountPeerId, state: resultingState)
                }
                return stories
                |> mapToSignal { resultingState -> Signal<AccountFinalState, NoError> in
                    return resolveMissingPeerChatInfos(accountPeerId: accountPeerId, network: network, state: resultingState)
                    |> map { resultingState, resolveError -> AccountFinalState in
                        var result = AccountFinalState(state: resultingState, shouldPoll: shouldPoll || hadError || resolveError, incomplete: missingUpdates, discard: resolveError)
                        result.inlineChannelResets = resetInline
                        result.storedChannelTops = storedChannelTops.with { $0 }
                        return result
                    }
                }
            }
        }
    }
}
