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
    let durationMs: Int32?
    let eventTime: Int32
    let randomId: Int64

    init?(peerId: PeerId, messageId: Int32, action: EngineFeedAction, surface: EngineFeedSurface, attribution: EngineFeedAttribution?, durationMs: Int32?, eventTime: Int32, randomId: Int64) {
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
    }

    /// For the log: the action on the post, where, for which recommendation, and its details.
    var logDescription: String {
        var result = "\(self.action)\(self.kind.flatMap { "(\($0))" } ?? "") \(self.peerId.id._internalGetInt64Value()):\(self.messageId) \(self.surface.rawValue)"
        if let role = self.role {
            result += " \(self.recommendationId.flatMap { "\($0)" } ?? "-")#\(self.rank) \(role.rawValue)"
        }
        if let durationMs = self.durationMs {
            result += " \(durationMs)ms"
        }
        return result
    }

    func apiEvent(peer: Api.InputPeer) -> Api.InputFeedEvent {
        var flags: Int32 = (1 << 1) | (1 << 5) | (1 << 6)
        if self.recommendationId != nil { flags |= 1 << 0 }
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
            recommendationRank: self.rank,
            recommendationRole: self.role?.rawValue,
            kind: self.kind,
            durationMs: self.durationMs,
            eventTime: self.eventTime,
            randomId: self.randomId
        ))
    }
}

final class FeedEventReporter {
    enum DeliveryResult {
        case accepted
        case invalidPeer
        case retry
    }

    private let queue = Queue(name: "FeedEventReporter")
    private let file: URL
    private let send: ([PendingFeedEvent]) -> Signal<DeliveryResult, NoError>
    private let batchDelay: Double
    private let retryDelay: Double
    private var events: [PendingFeedEvent] = []
    private var timer: SwiftSignalKit.Timer?
    private let request = MetaDisposable()
    private var sending = false
    private var loaded = false
    private var dirty = false
    private var failures = 0
    private var batchLimit = 100

    init(file: URL, batchDelay: Double = 1, retryDelay: Double = 2, send: @escaping ([PendingFeedEvent]) -> Signal<DeliveryResult, NoError>) {
        self.file = file
        self.batchDelay = batchDelay
        self.retryDelay = retryDelay
        self.send = send
        self.queue.async { [weak self] in
            self?.flush()
        }
    }

    deinit {
        self.timer?.invalidate()
        self.request.dispose()
    }

    func enqueue(_ event: PendingFeedEvent) {
        Logger.shared.log("FeedEvents", event.logDescription)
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

    private func prepareOutbox() -> Bool {
        do {
            if !self.loaded {
                do {
                    let data = try Data(contentsOf: self.file)
                    self.events.insert(contentsOf: try JSONDecoder().decode([PendingFeedEvent].self, from: data), at: 0)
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

    private func flush() {
        guard !self.sending else { return }
        guard self.prepareOutbox() else {
            self.schedule(after: self.retryDelay)
            return
        }
        guard !self.events.isEmpty else { return }
        let batch = Array(self.events.prefix(self.batchLimit))
        self.sending = true
        self.request.set((self.send(batch) |> take(1) |> deliverOn(self.queue)).start(next: { [weak self] result in
            guard let self else { return }
            self.sending = false
            switch result {
            case .accepted:
                self.acknowledge(batch.count)
                self.batchLimit = 100
            case .invalidPeer:
                Logger.shared.log("FeedEvents", "reportFeedEvents(\(batch.count)): invalid peer")
                if batch.count == 1 {
                    self.acknowledge(1)
                    self.batchLimit = 100
                } else {
                    self.batchLimit = max(1, batch.count / 2)
                }
            case .retry:
                Logger.shared.log("FeedEvents", "reportFeedEvents(\(batch.count)): failed, retrying")
                self.failures = min(self.failures + 1, 8)
                self.schedule(after: self.retryDelay * pow(2, Double(self.failures - 1)))
                return
            }
            self.failures = 0
            if self.dirty || !self.events.isEmpty {
                self.schedule(after: 0)
            }
        }))
    }

    private func acknowledge(_ count: Int) {
        self.events.removeFirst(count)
        self.dirty = true
        _ = self.prepareOutbox()
    }
}

func requestFeedEvents(
    _ events: [Api.InputFeedEvent],
    request: (NewsRPC<Api.Bool>) -> Signal<Api.Bool, MTRpcError>
) -> Signal<FeedEventReporter.DeliveryResult, NoError> {
    return request(Api.functions.messages.reportFeedEvents(events: events))
    |> map { result -> FeedEventReporter.DeliveryResult in
        if case .boolTrue = result { return .accepted }
        return .retry
    }
    |> `catch` { error -> Signal<FeedEventReporter.DeliveryResult, NoError> in
        switch error.errorDescription {
        case "PEER_ID_INVALID", "CHANNEL_INVALID", "CHANNEL_PRIVATE", "CHAT_ID_INVALID", "USER_ID_INVALID":
            return .single(.invalidPeer)
        default:
            return .single(.retry)
        }
    }
}

func makeFeedEventReporter(account: Account) -> FeedEventReporter {
    return FeedEventReporter(file: URL(fileURLWithPath: account.basePath).appendingPathComponent("feed-events.json"), send: { [weak account] events in
        guard let account else { return .single(.retry) }
        return account.postbox.transaction { transaction -> [Api.InputFeedEvent]? in
            var peers: [PeerId: Api.InputPeer] = [:]
            var result: [Api.InputFeedEvent] = []
            for event in events {
                guard let peer = peers[event.peerId] ?? transaction.getPeer(event.peerId).flatMap(apiInputPeer) else {
                    return nil
                }
                peers[event.peerId] = peer
                result.append(event.apiEvent(peer: peer))
            }
            return result
        }
        |> mapToSignal { events -> Signal<FeedEventReporter.DeliveryResult, NoError> in
            guard let events else { return .single(.invalidPeer) }
            return requestFeedEvents(events, request: { request in
                account.network.request(request, automaticFloodWait: false)
            })
        }
    })
}
#endif
