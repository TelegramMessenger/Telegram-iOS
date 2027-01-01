import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

/// Confirms the counter keys on screen (the spec's "Confirmation of what is on screen"). A key that comes on screen, in
/// any screen context, is asked once (zero counts too); off every screen, it is asked again when it comes back. Keys
/// coming on screen are asked together once no other has come for 0.3 s (at most 1 s after the first): a fling past a
/// row asks nothing for it, and a list that moves asks in few requests. While on
/// screen, a key that is or becomes unconfirmed (a member learned inside its hole, a raced answer, an answer that came
/// while a read of it was pending) is asked again after its backoff: 1, 2, 4, 8, 16, then every 30 s, back to 1 s once
/// it has stayed confirmed for 30 s (a key whose fills keep unconfirming it does not ask once a second). Chat keys go
/// out in batches of up to 100 chats per `messages.getPeerDialogs`, forum topic keys per forum by
/// `messages.getForumTopicsByID`. Each answer is written as a page (`writeServerMessageCounter`, `.page`: an equal count
/// confirms, a different one resets) with the top message it carries stored, unless the key's version moved since the
/// request (raced: the answer may or may not include the change; the key stays as it was). Transient errors are asked
/// again; a batch answered with a definite error is asked again in halves, down to one chat, whose definite error ends
/// its keys until they come on screen again. Monoforum thread keys are not asked here.
/// Where the counter keys on screen go (unread counters plan 3): on the core path to the counters machine
/// (`AccountStateManager.showMessageCounters`), on the old path to its registry (`MessageCounterConfirmations`).
func routeVisibleMessageCounters(stateManager: AccountStateManager?, context: Int, keys: Set<MessageCounterKey>, registry: (Int, Set<MessageCounterKey>) -> Void) {
    if let stateManager, stateManager.usesLeanSyncCore {
        stateManager.showMessageCounters(context: context, keys: keys)
    } else {
        registry(context, keys)
    }
}

final class MessageCounterConfirmations {
    private static let chatBatchLimit = 100
    private static let reAskDelays: [Double] = [1.0, 2.0, 4.0, 8.0, 16.0, 30.0]
    /// How long keys coming on screen wait for others before they are asked, and at most since the first of them.
    private static let arrivalDelay: Double = 0.3
    private static let arrivalDelayLimit: Double = 1.0
    /// How long a key stays confirmed before its backoff starts again at 1 s.
    private static let backoffResetAfter: Double = 30.0

    private struct Backoff {
        /// The re-asks sent since the backoff last started again.
        var step: Int = 0
        /// When the key was last seen to become confirmed; nil while unconfirmed.
        var confirmedSince: Double?
    }

    /// A batch's outcome: the keys whose own request ended on a definite error.
    private typealias Ended = [MessageCounterKey]

    private let queue: Queue
    private let postbox: Postbox
    private let network: Network
    private let accountPeerId: PeerId

    private var visibleByContext: [Int: Set<MessageCounterKey>] = [:]
    private var visible = Set<MessageCounterKey>()
    /// The keys on screen asked (or being asked) since they came on screen.
    private var asked = Set<MessageCounterKey>()
    /// The keys on screen waiting to be asked (`arrivalDelay`), and when the first of them came.
    private var arriving = Set<MessageCounterKey>()
    private var firstArrivalAt: Double?
    private var arrivalTimer: SwiftSignalKit.Timer?
    private var inFlight = Set<MessageCounterKey>()
    /// Keys whose own request ended on a definite error: not asked again until they come on screen again.
    private var ended = Set<MessageCounterKey>()
    private var latestStats: [MessageCounterKey: MessageCounterStats] = [:]
    private var backoff: [MessageCounterKey: Backoff] = [:]
    private var reAskTimers: [MessageCounterKey: SwiftSignalKit.Timer] = [:]

    private let statsDisposable = MetaDisposable()
    private var requestDisposables: [Int: Disposable] = [:]
    private var nextRequestId = 0

    init(queue: Queue, postbox: Postbox, network: Network, accountPeerId: PeerId) {
        self.queue = queue
        self.postbox = postbox
        self.network = network
        self.accountPeerId = accountPeerId
    }

    deinit {
        self.statsDisposable.dispose()
        for (_, disposable) in self.requestDisposables {
            disposable.dispose()
        }
        for (_, timer) in self.reAskTimers {
            timer.invalidate()
        }
        self.arrivalTimer?.invalidate()
    }

    /// The keys a screen context shows now (empty: none).
    func update(context: Int, keys: Set<MessageCounterKey>) {
        self.queue.async {
            if keys.isEmpty {
                self.visibleByContext.removeValue(forKey: context)
            } else {
                self.visibleByContext[context] = keys
            }
            var visible = Set<MessageCounterKey>()
            for (_, keys) in self.visibleByContext {
                visible.formUnion(keys)
            }
            if visible == self.visible {
                return
            }
            for key in self.visible.subtracting(visible) {
                self.ended.remove(key)
                self.backoff.removeValue(forKey: key)
                self.latestStats.removeValue(forKey: key)
                self.reAskTimers.removeValue(forKey: key)?.invalidate()
            }
            self.visible = visible
            self.asked.formIntersection(visible)
            self.arriving.formIntersection(visible)
            let coming = visible.subtracting(self.asked).subtracting(self.arriving)
            self.arriving.formUnion(coming)
            self.observeStats()
            self.scheduleArrivals(restart: !coming.isEmpty)
        }
    }

    /// Asks the arriving keys once no other has come for `arrivalDelay` (at most `arrivalDelayLimit` after the first).
    private func scheduleArrivals(restart: Bool) {
        assert(self.queue.isCurrent())
        if self.arriving.isEmpty {
            self.arrivalTimer?.invalidate()
            self.arrivalTimer = nil
            self.firstArrivalAt = nil
            return
        }
        if self.arrivalTimer != nil && !restart {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        let first = self.firstArrivalAt ?? now
        self.firstArrivalAt = first
        let delay = max(0.0, min(MessageCounterConfirmations.arrivalDelay, first + MessageCounterConfirmations.arrivalDelayLimit - now))
        self.arrivalTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.arrivalTimer = nil
            self.firstArrivalAt = nil
            let coming = self.arriving.intersection(self.visible)
            self.arriving.removeAll()
            self.asked.formUnion(coming)
            self.confirm(coming)
        }, queue: self.queue)
        self.arrivalTimer = timer
        timer.start()
    }

    private func observeStats() {
        assert(self.queue.isCurrent())
        if self.visible.isEmpty {
            self.statsDisposable.set(nil)
            return
        }
        let viewKey = PostboxViewKey.messageCounterStats(keys: self.visible)
        self.statsDisposable.set((self.postbox.combinedView(keys: [viewKey])
        |> deliverOn(self.queue)).start(next: { [weak self] view in
            guard let self, let statsView = view.views[viewKey] as? MessageCounterStatsView else {
                return
            }
            self.takeStats(statsView.stats)
        }))
    }

    /// The stats of keys on screen, as the view or a finished request read them: unconfirmed ones are asked again.
    private func takeStats(_ stats: [MessageCounterKey: MessageCounterStats]) {
        assert(self.queue.isCurrent())
        let now = CFAbsoluteTimeGetCurrent()
        for (key, value) in stats where self.visible.contains(key) {
            self.latestStats[key] = value
            var backoff = self.backoff[key] ?? Backoff()
            if value.confirmed {
                if backoff.confirmedSince == nil {
                    backoff.confirmedSince = now
                }
            } else {
                if let since = backoff.confirmedSince, now - since >= MessageCounterConfirmations.backoffResetAfter {
                    backoff.step = 0
                }
                backoff.confirmedSince = nil
            }
            self.backoff[key] = backoff
            self.scheduleReAskIfNeeded(key)
        }
    }

    private func needsReAsk(_ key: MessageCounterKey) -> Bool {
        guard self.visible.contains(key), !self.inFlight.contains(key), !self.ended.contains(key), let stats = self.latestStats[key] else {
            return false
        }
        return !stats.confirmed
    }

    private func scheduleReAskIfNeeded(_ key: MessageCounterKey) {
        assert(self.queue.isCurrent())
        guard self.reAskTimers[key] == nil, self.needsReAsk(key) else {
            return
        }
        let step = self.backoff[key]?.step ?? 0
        let delay = MessageCounterConfirmations.reAskDelays[min(step, MessageCounterConfirmations.reAskDelays.count - 1)]
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.reAskTimers.removeValue(forKey: key)
            if self.needsReAsk(key) {
                self.backoff[key, default: Backoff()].step += 1
                self.confirm([key])
            }
        }, queue: self.queue)
        self.reAskTimers[key] = timer
        timer.start()
    }

    private func confirm(_ keys: Set<MessageCounterKey>) {
        assert(self.queue.isCurrent())
        if keys.isEmpty {
            return
        }
        self.inFlight.formUnion(keys)
        var chatKeys: [PeerId: [MessageCounterKey]] = [:]
        var topicKeys: [PeerId: [MessageCounterKey]] = [:]
        for key in keys {
            if key.threadId == nil {
                chatKeys[key.peerId, default: []].append(key)
            } else {
                topicKeys[key.peerId, default: []].append(key)
            }
        }
        var chatSignals: [Signal<Ended, NoError>] = []
        let peerIds = chatKeys.keys.sorted()
        var start = 0
        while start < peerIds.count {
            let batch = Array(peerIds[start ..< min(start + MessageCounterConfirmations.chatBatchLimit, peerIds.count)])
            chatSignals.append(self.confirmChats(batch.flatMap { chatKeys[$0] ?? [] }))
            start += MessageCounterConfirmations.chatBatchLimit
        }
        let topicSignals = topicKeys.keys.sorted().map { self.confirmTopics(peerId: $0, keys: topicKeys[$0] ?? []) }
        // The topics' answers first: one stores its topic's top message, which inside the chat key's hole unconfirms a
        // chat key confirmed before it; the chat's own top is its topic's top, stored by then.
        let topics: Signal<Ended, NoError> = topicSignals.isEmpty ? .single([]) : (combineLatest(topicSignals) |> map { $0.flatMap { $0 } } |> take(1))
        let postbox = self.postbox
        let signal = topics
        |> mapToSignal { topicEnded -> Signal<Ended, NoError> in
            let chats: Signal<Ended, NoError> = chatSignals.isEmpty ? .single([]) : (combineLatest(chatSignals) |> map { $0.flatMap { $0 } } |> take(1))
            return chats
            |> map { chatEnded -> Ended in
                return topicEnded + chatEnded
            }
        }
        |> mapToSignal { ended -> Signal<(ended: Ended, stats: [MessageCounterKey: MessageCounterStats]), NoError> in
            // The keys' stats as the answers left them, read after them (the view may not have delivered them yet).
            return postbox.transaction { transaction -> (ended: Ended, stats: [MessageCounterKey: MessageCounterStats]) in
                var stats: [MessageCounterKey: MessageCounterStats] = [:]
                for key in keys {
                    if let value = transaction.getMessageCounterStats(key) {
                        stats[key] = value
                    }
                }
                return (ended, stats)
            }
        }
        let requestId = self.nextRequestId
        self.nextRequestId += 1
        let disposable = MetaDisposable()
        self.requestDisposables[requestId] = disposable
        let queue = self.queue
        // No trailing `deliverOn(queue)`: a completion sent on the queue would overtake the result and drop it.
        disposable.set(signal.start(next: { [weak self] result in
            queue.async {
                guard let self else {
                    return
                }
                self.inFlight.subtract(keys)
                if !result.ended.isEmpty {
                    Logger.shared.log("MessageCounterConfirmation", "\(result.ended.count) keys ended on a definite error")
                    self.ended.formUnion(result.ended.filter { self.visible.contains($0) })
                }
                self.takeStats(result.stats)
            }
        }, completed: { [weak self] in
            queue.async {
                self?.requestDisposables.removeValue(forKey: requestId)
            }
        }))
    }

    /// The confirmation of a batch of chat keys, or of one forum's topic keys (`requestMessageCounterConfirmation`, then
    /// `writeMessageCounterConfirmation` for each answer): the keys a definite error ended.
    private func confirmChats(_ keys: [MessageCounterKey]) -> Signal<Ended, NoError> {
        let postbox = self.postbox
        let network = self.network
        let accountPeerId = self.accountPeerId
        return requestMessageCounterConfirmation(postbox: postbox, network: network, keys: keys, mode: .retrying)
        |> mapToSignal { request -> Signal<Ended, NoError> in
            guard case let .answered(answers, ended) = request else {
                return .single([])
            }
            let writes = answers.map { writeMessageCounterConfirmation(postbox: postbox, network: network, accountPeerId: accountPeerId, answer: $0) }
            if writes.isEmpty {
                return .single(ended)
            }
            return combineLatest(writes)
            |> take(1)
            |> map { _ -> Ended in
                return ended
            }
        }
    }

    private func confirmTopics(peerId: PeerId, keys: [MessageCounterKey]) -> Signal<Ended, NoError> {
        return self.confirmChats(keys.filter { $0.peerId == peerId && $0.threadId != nil })
    }
}
