import Foundation
import MtProtoKit
import Postbox
import SwiftSignalKit
internal import TelegramApi

typealias NewsRPC<T> = (FunctionDescription, Buffer, DeserializeFunctionResponse<T>)

public enum EngineFeedLinkKind: String, Codable {
    case external
    case inApp = "in_app"
}

public enum EngineFeedMediaKind: String, Codable {
    case photo, video, voice, round, document, gif

    public init?(media: Media) {
        if media is TelegramMediaImage {
            self = .photo
        } else if let file = media as? TelegramMediaFile {
            if file.isSticker || file.isAnimatedSticker || file.isVideoSticker {
                return nil
            } else if file.isVoice {
                self = .voice
            } else if file.isInstantVideo {
                self = .round
            } else if file.isAnimated {
                self = .gif
            } else if file.isVideo {
                self = .video
            } else {
                self = .document
            }
        } else {
            return nil
        }
    }
}

public enum EngineFeedForwardKind: String, Codable {
    case external
    case copyLink = "copy_link"
}

public enum EngineFeedAction {
    case forward(EngineFeedForwardKind)
    case openLink(EngineFeedLinkKind)
    case openMedia(EngineFeedMediaKind)
    case hideChannel
    case openChannel
    case openPost
    case openInstantView
    /// Show more, or the row's Expand swipe. Not in the server's table yet.
    case expand
    /// A channel row with an unread post seen in the chat list (`ChatListViewTracker`). Not in the server's table yet.
    case listView

    public func reportOnSuccess(_ report: @escaping (EngineFeedAction) -> Void) -> (Bool) -> Void {
        let reported = Atomic(value: false)
        return { succeeded in
            if succeeded && !reported.swap(true) {
                report(self)
            }
        }
    }

    fileprivate var wireValue: (name: String, kind: String?) {
        switch self {
        case let .forward(kind): return ("forward", kind.rawValue)
        case let .openLink(kind): return ("open_link", kind.rawValue)
        case let .openMedia(kind): return ("open_media", kind.rawValue)
        case .hideChannel: return ("hide_channel", nil)
        case .openChannel: return ("open_channel", nil)
        case .openPost: return ("open_post", nil)
        case .openInstantView: return ("open_iv", nil)
        case .expand: return ("expand", nil)
        case .listView: return ("list_view", nil)
        }
    }
}

#if TELEGRAM_NEWS_FEED_API
struct PendingFeedEvent: Codable {
    let peerId: PeerId
    let messageId: Int32
    let action: String
    let kind: String?
    let surface: EngineFeedSurface
    let recommendationId: Int64?
    let rank: Int32
    let role: EngineFeedRecommendationRole?
    var durationMs: Int32?
    let eventTime: Int32
    let randomId: Int64
    /// A forward's message in the chat where it was acted on, for the source channel's peer when its access hash is
    /// missing (`inputPeerChannelFromMessage`, reads.md §6).
    let via: MessageId?
    /// A timed action waiting for its return (reads.md §5): not sent until released. A saved one is sent untimed at the
    /// next start.
    var held: Bool?
    /// Its refusals sent alone; at three it is dropped.
    var refusals: Int?

    /// The end of the action, by which it is aged: `event_time` plus its duration.
    var endTime: Int32 {
        return self.eventTime + (self.durationMs ?? 0) / 1000
    }

    init?(peerId: PeerId, messageId: Int32, action: EngineFeedAction, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32, randomId: Int64, held: Bool = false, via: MessageId? = nil) {
        guard messageId > 0 || (messageId == 0 && (action.wireValue.name == "hide_channel" || action.wireValue.name == "open_channel")), randomId != 0 else {
            return nil
        }
        self.peerId = peerId
        self.messageId = messageId
        self.action = action.wireValue.name
        self.kind = action.wireValue.kind
        self.surface = surface
        self.recommendationId = attribution?.recommendation.id
        self.rank = attribution?.recommendation.rank ?? 0
        self.role = attribution?.role
        self.durationMs = durationMs
        self.eventTime = eventTime
        self.randomId = randomId
        self.held = held ? true : nil
        self.via = via
    }

    /// The capture line (reads-tests §1): `<action>(<kind>) <peer>:<post> <surface> <S>#<r> <role> [<d>ms] @<event_time>
    /// rid=<random_id>`; no slate `-#0`, no role `-`.
    var logDescription: String {
        let slate = self.recommendationId.map { "\($0)#\(self.rank)" } ?? "-#0"
        return "\(self.action)\(self.kind.flatMap { "(\($0))" } ?? "") \(self.peerId.id._internalGetInt64Value()):\(self.messageId) \(self.surface.rawValue) \(slate) \(self.role?.rawValue ?? "-")\(self.durationMs.map { " \($0)ms" } ?? "") @\(self.eventTime) rid=\(self.randomId)"
    }

    func apiEvent(peer: Api.InputPeer) -> Api.InputFeedEvent {
        // No slate: neither id nor rank (reads.md §5).
        var flags: Int32 = (1 << 5) | (1 << 6)
        if self.recommendationId != nil { flags |= (1 << 0) | (1 << 1) }
        if self.role != nil { flags |= 1 << 2 }
        if self.kind != nil { flags |= 1 << 3 }
        if self.durationMs != nil { flags |= 1 << 4 }
        return .inputFeedEvent(.init(
            peer: peer,
            msgId: self.messageId,
            action: self.action,
            surface: self.surface.rawValue,
            flags: flags,
            recommendationId: self.recommendationId,
            recommendationRank: self.recommendationId == nil ? nil : self.rank,
            recommendationRole: self.role?.rawValue,
            kind: self.kind,
            durationMs: self.durationMs,
            eventTime: self.eventTime,
            randomId: self.randomId
        ))
    }
}

final class FeedEventReporter {
    enum DeliveryResult: Equatable {
        case accepted
        /// `ACCESS_DENIED`: the whole batch is dropped, no halving, no retry.
        case denied
        /// A refusal (a 4xx the transport does not retry, a bad peer among them): a batch is halved at once to find the
        /// event; an event refused alone three times is dropped. The order never changes.
        case refused
        /// No answer about the events (`false`, a timeout, a 5xx, no network, no account): the same batch again after a
        /// backoff.
        case retry
        /// FLOOD_WAIT_X: asked again X seconds later.
        case wait(Double)
    }

    /// T: an event older than this by its end is dropped before every send, and a hold ends at T (reads.md §5).
    static let maxAge: Int32 = 60 * 60

    private let queue = Queue(name: "FeedEventReporter")
    private let file: URL
    private let send: ([PendingFeedEvent]) -> Signal<DeliveryResult, NoError>
    private let batchDelay: Double
    private let retryDelay: Double
    /// Now in server time, as `event_time` (events.md D14): the age check's clock.
    private let clock: () -> Int32
    private var events: [PendingFeedEvent] = []
    private var timer: SwiftSignalKit.Timer?
    /// Fires when the oldest held event's hold ends.
    private var holdTimer: SwiftSignalKit.Timer?
    private let request = MetaDisposable()
    private var sending = false
    private var loaded = false
    private var dirty = false
    private var failures = 0
    private var batchLimit = 100

    init(file: URL, batchDelay: Double = 1, retryDelay: Double = 2, clock: @escaping () -> Int32 = { Int32(Date().timeIntervalSince1970) }, send: @escaping ([PendingFeedEvent]) -> Signal<DeliveryResult, NoError>) {
        self.file = file
        self.batchDelay = batchDelay
        self.retryDelay = retryDelay
        self.clock = clock
        self.send = send
        self.queue.async { [weak self] in
            self?.flush()
        }
    }

    deinit {
        self.timer?.invalidate()
        self.holdTimer?.invalidate()
        self.request.dispose()
    }

    func enqueue(_ event: PendingFeedEvent) {
        if event.held != true {
            Logger.shared.log("FeedEvents", event.logDescription)
        }
        self.queue.async {
            self.events.append(event)
            self.dirty = true
            if self.prepareOutbox() {
                self.schedule(after: self.batchDelay)
            } else {
                self.schedule(after: self.retryDelay)
            }
        }
    }

    /// The held event is sent, with its duration (nil: untimed).
    func release(randomId: Int64, durationMs: Int32?) {
        self.queue.async {
            guard let index = self.events.firstIndex(where: { $0.randomId == randomId && $0.held == true }) else { return }
            self.events[index].held = nil
            self.events[index].durationMs = durationMs
            Logger.shared.log("FeedEvents", self.events[index].logDescription)
            self.dirty = true
            self.schedule(after: self.batchDelay)
        }
    }

    /// The held event is dropped, never sent.
    func drop(randomId: Int64) {
        self.queue.async {
            self.events.removeAll(where: { $0.randomId == randomId && $0.held == true })
            self.dirty = true
            _ = self.prepareOutbox()
        }
    }

    private func prepareOutbox() -> Bool {
        do {
            if !self.loaded {
                do {
                    let data = try Data(contentsOf: self.file)
                    if let saved = try? JSONDecoder().decode([PendingFeedEvent].self, from: data) {
                        // Held when the app was killed: the return never came, sent untimed.
                        self.events.insert(contentsOf: saved.map { event in
                            var event = event
                            if event.held == true {
                                event.held = nil
                                Logger.shared.log("FeedEvents", event.logDescription)
                            }
                            return event
                        }, at: 0)
                    } else {
                        // Unreadable (damaged, or written by a build with other fields): replaced, or nothing would
                        // ever be sent again.
                        Logger.shared.log("FeedEventReporter", "The event outbox cannot be decoded, dropped")
                        self.dirty = true
                    }
                } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFileReadNoSuchFileError {
                }
                self.loaded = true
            }
            if self.dirty {
                try JSONEncoder().encode(self.events).write(to: self.file, options: .atomic)
                self.dirty = false
            }
            return true
        } catch {
            Logger.shared.log("FeedEventReporter", "Cannot read or persist the event outbox: \(error)")
            return false
        }
    }

    private func schedule(after delay: Double) {
        guard self.timer == nil, !self.sending else { return }
        let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
            self?.timer = nil
            self?.flush()
        }, queue: self.queue)
        self.timer = timer
        timer.start()
    }

    /// A hold ends at T, sent with T as its duration (reads.md §5); the timer waits for the next one, and its send goes
    /// through `schedule`, behind a backoff or a flood wait.
    private func endHolds() {
        let now = self.clock()
        for index in self.events.indices where self.events[index].held == true && now - self.events[index].eventTime >= FeedEventReporter.maxAge {
            self.events[index].held = nil
            self.events[index].durationMs = FeedEventReporter.maxAge * 1000
            Logger.shared.log("FeedEvents", self.events[index].logDescription)
            self.dirty = true
        }
        self.holdTimer?.invalidate()
        self.holdTimer = nil
        if let oldest = self.events.filter({ $0.held == true }).map(\.eventTime).min() {
            let holdTimer = SwiftSignalKit.Timer(timeout: Double(oldest + FeedEventReporter.maxAge - now), repeat: false, completion: { [weak self] in
                guard let self else { return }
                self.holdTimer = nil
                self.endHolds()
                self.schedule(after: self.batchDelay)
            }, queue: self.queue)
            self.holdTimer = holdTimer
            holdTimer.start()
        }
    }

    private func flush() {
        guard !self.sending else { return }
        guard self.prepareOutbox() else {
            self.schedule(after: self.retryDelay)
            return
        }
        self.endHolds()
        let now = self.clock()
        let fresh = self.events.filter { now - $0.endTime < FeedEventReporter.maxAge }
        if fresh.count < self.events.count {
            Logger.shared.log("FeedEvents", "dropped \(self.events.count - fresh.count) older than \(FeedEventReporter.maxAge) s")
            self.events = fresh
            self.dirty = true
        }
        // The first events not held, in order.
        let batch = Array(self.events.lazy.filter { $0.held != true }.prefix(self.batchLimit))
        guard let first = batch.first else {
            _ = self.prepareOutbox()
            return
        }
        self.sending = true
        self.request.set((self.send(batch) |> take(1) |> deliverOn(self.queue)).start(next: { [weak self] result in
            guard let self else { return }
            self.sending = false
            switch result {
            case .accepted, .denied:
                let sent = Set(batch.map(\.randomId))
                self.events.removeAll(where: { sent.contains($0.randomId) })
                self.batchLimit = 100
            case .refused where batch.count > 1:
                self.batchLimit = batch.count / 2
            case .refused:
                if let index = self.events.firstIndex(where: { $0.randomId == first.randomId }) {
                    let refusals = (self.events[index].refusals ?? 0) + 1
                    if refusals >= 3 {
                        Logger.shared.log("FeedEvents", "\(first.action) refused alone 3 times, dropped")
                        self.events.remove(at: index)
                    } else {
                        self.events[index].refusals = refusals
                    }
                }
            case .retry:
                self.failures = min(self.failures + 1, 8)
                self.schedule(after: self.retryDelay * pow(2, Double(self.failures - 1)))
                return
            case let .wait(seconds):
                self.schedule(after: max(seconds, self.retryDelay))
                return
            }
            self.dirty = true
            _ = self.prepareOutbox()
            self.failures = 0
            if !self.events.isEmpty {
                self.schedule(after: 0)
            }
        }))
    }
}

/// reads.md §5: `ACCESS_DENIED` drops the batch; a FLOOD_WAIT is waited out; any other 4xx is a refusal; a timeout, a
/// 5xx or the client's own transport error is a retry.
func feedDeliveryResult(_ error: MTRpcError) -> FeedEventReporter.DeliveryResult {
    let text = error.errorDescription ?? ""
    if text == "ACCESS_DENIED" {
        return .denied
    }
    if error.errorCode == 420, let seconds = text.split(separator: "_").last.flatMap({ Double($0) }) {
        return .wait(seconds)
    }
    if (400 ..< 500).contains(error.errorCode) {
        return .refused
    }
    return .retry
}

func requestFeedEvents(
    _ events: [Api.InputFeedEvent],
    request: (NewsRPC<Api.Bool>) -> Signal<Api.Bool, MTRpcError>
) -> Signal<FeedEventReporter.DeliveryResult, NoError> {
    let ids = events.compactMap { event -> Int64? in
        if case let .inputFeedEvent(value) = event { return value.randomId }
        return nil
    }
    return feedDelivery(request(Api.functions.messages.reportFeedEvents(events: events)), call: "messages.reportFeedEvents \(events.count) rid=\(ids.first ?? 0)..\(ids.last ?? 0)")
}

/// The answer, and its delivery line (reads-tests §1): `sent <call> → ok` or `→ <error>`.
func feedDelivery(_ signal: Signal<Api.Bool, MTRpcError>, call: String) -> Signal<FeedEventReporter.DeliveryResult, NoError> {
    return signal
    |> map { result -> FeedEventReporter.DeliveryResult in
        // `false` is not in the server's answers (it answers true either way): no answer about the events.
        if case .boolTrue = result {
            Logger.shared.log("FeedEvents", "sent \(call) → ok")
            return .accepted
        }
        Logger.shared.log("FeedEvents", "sent \(call) → false")
        return .retry
    }
    |> `catch` { error -> Signal<FeedEventReporter.DeliveryResult, NoError> in
        Logger.shared.log("FeedEvents", "sent \(call) → \(error.errorDescription ?? "error")")
        return .single(feedDeliveryResult(error))
    }
}

func makeFeedEventReporter(account: Account) -> FeedEventReporter {
    let network = account.network
    return FeedEventReporter(file: URL(fileURLWithPath: account.basePath).appendingPathComponent("feed-events.json"), clock: { Int32(Date().timeIntervalSince1970) &+ feedTimeOffset(network) }, send: { [weak account] events in
        guard let account else { return .single(.retry) }
        return account.postbox.transaction { transaction -> [Api.InputPeer]? in
            var peers: [PeerId: Api.InputPeer] = [:]
            var result: [Api.InputPeer] = []
            for event in events {
                guard let peer = peers[event.peerId] ?? transaction.getPeer(event.peerId).flatMap({ apiInputPeer($0, sourceMessageId: event.via, transaction: transaction) }) else {
                    return nil
                }
                peers[event.peerId] = peer
                result.append(peer)
            }
            return result
        }
        |> mapToSignal { peers -> Signal<FeedEventReporter.DeliveryResult, NoError> in
            guard let peers else { return .single(.refused) }
            return requestFeedEvents(zip(events, peers).map { $0.apiEvent(peer: $1) }, request: { request in
                account.network.request(request, automaticFloodWait: false)
            })
        }
    })
}
#endif
