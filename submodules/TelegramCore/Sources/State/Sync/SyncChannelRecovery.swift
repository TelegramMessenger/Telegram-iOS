import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import MtProtoKit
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

/// Recovers the channels an update batch could not apply in place (`channelRecovery`), then resolves what the
/// state references. On the push path (`shouldResetChannels` false) each channel is polled on its own branch of the
/// state (`pollChannel`) and the branches are merged back in `channelRecovery.channelIds` order. On the difference
/// path the channels are reset (`resetChannels`), inline, or after the difference through `asyncResetChannels`
/// when the caller passes it. Then forum threads, associated messages, associated stories and missing chat infos
/// are resolved, in that order. A channel reset after the difference whose `updateChannelTooLong` named its last
/// message (layer 234) gets `.RaiseChatListMinTimestamp` in the difference's state when `raisesTooLongChannels` (the
/// old path; the core path ranks it by its in-memory top, `syncCoreChannelTooLongTops`), so its dialog sorts at that
/// message's date until the reset, which always restores it, is replayed.
func finalStateWithChannelRecovery(accountPeerId: PeerId, postbox: Postbox, network: Network, state initialState: AccountMutableState, channelRecovery: ChannelRecoveryRequests, shouldPoll: Bool, missingUpdates: Bool, shouldResetChannels: Bool, asyncResetChannels: (([(peer: Peer, pts: Int32?)]) -> Void)?, references: SyncReferencePolicy = .inline, raisesTooLongChannels: Bool = true) -> Signal<AccountFinalState, NoError> {
    var updatedState = initialState
    var pollChannelSignals: [Signal<ChannelPollOutcome, NoError>] = []
    // The channels reset inline below, for `AccountFinalState.inlineChannelResets`.
    var inlineChannelResets: [(peerId: PeerId, pts: Int32?)] = []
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
            for peer in channelPeers where raisesTooLongChannels {
                if let date = channelRecovery.lastMessageDate(for: peer.id) {
                    updatedState.raiseChatListMinTimestamp(peerId: peer.id, timestamp: date)
                }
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
                        return result
                    }
                }
            }
        }
    }
}
