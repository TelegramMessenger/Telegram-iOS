import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

// The core path's unread counters (unread counters plan 3): the counters machine (`SyncCore/Counters/`) decides what is
// asked when; its requests and commits run the executors both paths share (`MessageCounterExecutors.swift`), a request
// sent once (`MessageCounterSend.once`), the machine backing off a transient failure.

extension MessageCounterKey {
    var syncCoreKey: SyncCoreCountersKey {
        let kind: SyncCoreCountersKind
        if self.kind == .mention {
            kind = .mention
        } else if self.kind == .reaction {
            kind = .reaction
        } else {
            kind = .pollVote
        }
        return SyncCoreCountersKey(peer: UInt64(bitPattern: self.peerId.toInt64()), thread: self.threadId.map { UInt64(bitPattern: $0) }, kind: kind)
    }

    init(_ key: SyncCoreCountersKey) {
        let kind: MessageCounterKind
        switch key.kind {
        case .mention:
            kind = .mention
        case .reaction:
            kind = .reaction
        case .pollVote:
            kind = .pollVote
        }
        self.init(peerId: PeerId(Int64(bitPattern: key.peer)), threadId: key.thread.map { Int64(bitPattern: $0) }, kind: kind)
    }
}

/// Keys in a fixed order (by chat, thread, kind).
func sortedMessageCounterKeys<S: Sequence>(_ keys: S) -> [MessageCounterKey] where S.Element == MessageCounterKey {
    return keys.sorted(by: { lhs, rhs in
        if lhs.peerId != rhs.peerId {
            return lhs.peerId.toInt64() < rhs.peerId.toInt64()
        }
        if lhs.threadId != rhs.threadId {
            return (lhs.threadId ?? Int64.min) < (rhs.threadId ?? Int64.min)
        }
        return lhs.kind.rawValue < rhs.kind.rawValue
    })
}

/// The keys as the machine takes them, in that order.
func syncCoreCounterKeys(_ keys: Set<MessageCounterKey>) -> [SyncCoreCountersKey] {
    return sortedMessageCounterKeys(keys).map { $0.syncCoreKey }
}

extension MessageCounterStoredReadAll {
    /// The version as the machine takes it (a read-all without one as 0).
    var syncCoreVersion: UInt64 {
        return UInt64(UInt32(bitPattern: self.version ?? 0))
    }
}

/// The host's record of an answer, which the commit writes from (never the machine's numbers).
final class SyncCoreCountersAnswerBox {
    enum Content {
        /// A confirmation's answers (several after a definite error split a chat batch) and the keys a definite error
        /// ended.
        case confirmation([MessageCounterConfirmationAnswer], ended: [MessageCounterKey])
        /// A fill's page; none when there was nothing to ask or a definite answer ended it.
        case fill(MessageCounterFillAnswer?)
        /// A read-all's answer; none when nothing was sent (the read-all it was for gone, or its chat not addressable).
        case readAll(Api.messages.AffectedHistory?)
        /// Nothing to write.
        case nothing
    }

    let content: Content

    init(_ content: Content) {
        self.content = content
    }
}

extension AccountStateManager.Impl {
    /// `send`: a confirmation (`getPeerDialogs` of a batch of chats, or `getForumTopicsByID` of one forum's topics), a
    /// fill (`getUnread*` of the key's lowest hole as it is at the send, as the old path asks: the jump's range can be stale
    /// by then, a reset since having grown the hole, and a fill of part of it takes the server's count, which a push in
    /// flight on an id the index knows then counts again; plan 4, Task 8) or a read-all (`read*` of the key, covering the read-all the log
    /// holds for it then, which the host records for the commit), sent once; its answer, or a failure as the machine
    /// takes it, is fed back. A confirmation's definite error is split in halves inside (its ended keys come back in the
    /// commit's result); a fill's ends it with nothing; a read-all's is the machine's `rejected`.
    func syncCoreCountersSend(_ host: any SyncCoreHosting, token: SyncCoreToken, request: SyncCoreCountersRequest) {
        let queue = self.queue
        let signal: Signal<SyncCoreCountersAnswer, NoError>
        switch request {
        case let .confirm(keys):
            signal = requestMessageCounterConfirmation(postbox: self.postbox, network: self.network, keys: keys.map(MessageCounterKey.init), mode: .once)
            |> map { request -> SyncCoreCountersAnswer in
                switch request {
                case .transient:
                    return .failed(error: .transient)
                case let .answered(answers, ended):
                    return .answered(content: SyncCoreCountersAnswerBox(.confirmation(answers, ended: ended)))
                }
            }
        case let .fill(key, _, _):
            // A fill after raced ones waits the account's race backoff (`SyncCoreHost.counterFillDelay`).
            let fillDelay = host.counterFillDelay(MessageCounterKey(key))
            var fill = requestMessageCounterFill(postbox: self.postbox, network: self.network, key: MessageCounterKey(key), hole: nil, limit: 100, mode: .once)
            if fillDelay > 0.0 {
                fill = fill |> delay(fillDelay, queue: queue)
            }
            signal = fill
            |> map { request -> SyncCoreCountersAnswer in
                switch request {
                case .transient:
                    return .failed(error: .transient)
                case .none:
                    return .answered(content: SyncCoreCountersAnswerBox(.fill(nil)))
                case let .answered(answer):
                    return .answered(content: SyncCoreCountersAnswerBox(.fill(answer)))
                }
            }
        case let .readAll(key, _):
            let counterKey = MessageCounterKey(key)
            host.countersInFlight(token).set(requestMessageCounterReadAll(postbox: self.postbox, network: self.network, key: counterKey).start(next: { [weak host] request in
                queue.async {
                    guard let host else {
                        return
                    }
                    let answer: SyncCoreCountersAnswer
                    switch request {
                    case .transient:
                        answer = .failed(error: .transient)
                    case let .definite(error, stored):
                        host.recordCounterReadAllSent(counterKey, stored)
                        answer = .failed(error: .definite(code: UInt64(clamping: error.errorCode), description: error.errorDescription))
                    case let .unsent(stored):
                        host.recordCounterReadAllSent(counterKey, stored)
                        answer = .answered(content: SyncCoreCountersAnswerBox(.readAll(nil)))
                    case let .answered(result, stored):
                        host.recordCounterReadAllSent(counterKey, stored)
                        answer = .answered(content: SyncCoreCountersAnswerBox(.readAll(result)))
                    }
                    host.feedCounters(.answered(token: token, answer: answer))
                }
            }))
            return
        }
        host.countersInFlight(token).set(signal.start(next: { [weak host] answer in
            queue.async {
                host?.feedCounters(.answered(token: token, answer: answer))
            }
        }))
    }

    /// `commit`: the write half of the answer's executor. A confirmation names the keys to ask again (raced, or left
    /// unconfirmed by a pending read) and the ones a definite error ended; a fill names its key when it raced (it is
    /// sent again), and once it ends its jumps go on. A read-all's answer moves its pts (a channel's), then commits `more`
    /// while the server has more to read; otherwise, as after a definite answer, the read-all its request covered leaves
    /// the log, acknowledged or not (`endMessageCounterReadAll`), and one the log still holds for the key is fed again.
    func syncCoreCountersCommit(_ host: any SyncCoreHosting, token: SyncCoreToken, plan: SyncCoreCountersPlan) {
        let queue = self.queue
        let postbox = self.postbox
        let network = self.network
        let accountPeerId = self.accountPeerId
        let content: (AnyObject) -> SyncCoreCountersAnswerBox.Content = { object in
            if let box = object as? SyncCoreCountersAnswerBox {
                return box.content
            }
            assertionFailure("a counters answer that is not a SyncCoreCountersAnswerBox")
            return .nothing
        }
        // `filled`: the fill of that key ended; `racedFill`: the fill of that key raced (it is sent again after a backoff).
        let committed: (SyncCoreCountersCommitResult, MessageCounterKey?, MessageCounterKey?) -> Void = { [weak host] result, filled, racedFill in
            queue.async {
                guard let host else {
                    return
                }
                if let racedFill {
                    host.counterFillRaced(racedFill)
                }
                host.feedCounters(.committed(token: token, result: result))
                if let filled {
                    host.counterFillEnded(filled)
                }
            }
        }
        let signal: Signal<Void, NoError>
        switch plan {
        case let .confirmed(_, object):
            guard case let .confirmation(answers, ended) = content(object) else {
                committed(.done(again: [], ended: []), nil, nil)
                return
            }
            let writes = answers.map { writeMessageCounterConfirmation(postbox: postbox, network: network, accountPeerId: accountPeerId, answer: $0) }
            let again: Signal<[MessageCounterKey], NoError> = writes.isEmpty ? .single([]) : (combineLatest(writes) |> take(1) |> map { $0.flatMap { $0 } })
            signal = again
            |> map { again -> Void in
                committed(.done(again: syncCoreCounterKeys(Set(again)), ended: syncCoreCounterKeys(Set(ended))), nil, nil)
            }
        case let .filled(key, _, _, object):
            let messageCounterKey = MessageCounterKey(key)
            guard case let .fill(answer) = content(object), let answer else {
                committed(.done(again: [], ended: []), messageCounterKey, nil)
                return
            }
            signal = writeMessageCounterFill(postbox: postbox, network: network, accountPeerId: accountPeerId, answer: answer)
            |> map { raced -> Void in
                committed(.done(again: raced ? [key] : [], ended: []), raced ? nil : messageCounterKey, raced ? messageCounterKey : nil)
            }
        case let .read(key, _, object):
            let counterKey = MessageCounterKey(key)
            let stored = host.takeCounterReadAllSent(counterKey)
            var answer: Api.messages.AffectedHistory?
            if case let .readAll(value) = content(object) {
                answer = value
            }
            if let answer, case let .affectedHistory(data) = answer {
                self.addUpdateGroups([messageCounterReadAllPtsGroup(peerId: counterKey.peerId, pts: data.pts, ptsCount: data.ptsCount)])
                if data.offset != 0 {
                    committed(.more, nil, nil)
                    return
                }
            }
            signal = self.syncCoreCounterReadAllEnded(host, token: token, key: counterKey, stored: stored, acknowledged: answer != nil)
        case let .rejected(request, error):
            Logger.shared.log("MessageCounterConfirmation", "SyncCoreHost: \(request): a definite answer (\(error)); not asked again")
            if case let .readAll(key, _) = request {
                let counterKey = MessageCounterKey(key)
                signal = self.syncCoreCounterReadAllEnded(host, token: token, key: counterKey, stored: host.takeCounterReadAllSent(counterKey), acknowledged: false)
                break
            }
            var filled: MessageCounterKey?
            if case let .fill(key, _, _) = request {
                filled = MessageCounterKey(key)
            }
            committed(.done(again: [], ended: []), filled, nil)
            return
        }
        host.countersInFlight(token).set(signal.start())
    }

    /// A read-all ends: `stored` leaves the log (`endMessageCounterReadAll`), the commit is done, and the key's read-all
    /// still in the log, if any, is fed again (`SyncCoreHost.counterReadAllEnded`).
    private func syncCoreCounterReadAllEnded(_ host: any SyncCoreHosting, token: SyncCoreToken, key: MessageCounterKey, stored: MessageCounterStoredReadAll?, acknowledged: Bool) -> Signal<Void, NoError> {
        let queue = self.queue
        return endMessageCounterReadAll(postbox: self.postbox, key: key, stored: stored, acknowledged: acknowledged)
        |> map { [weak host] remaining -> Void in
            queue.async {
                guard let host else {
                    return
                }
                host.feedCounters(.committed(token: token, result: .done(again: [], ended: [])))
                host.counterReadAllEnded(key, remaining: remaining)
            }
        }
    }
}
