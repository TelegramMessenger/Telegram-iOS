import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

/// The chat's active live locations (the banner's and the map's). Each subscription is an observer of
/// `viewTracker.liveLocationRevalidations`: other people's that it shows stale (`liveLocationMessageIdsToRevalidate`)
/// are fetched again for as long as it lasts.
func _internal_topPeerActiveLiveLocationMessages(viewTracker: AccountViewTracker, accountPeerId: PeerId, peerId: PeerId) -> Signal<(Peer?, [Message]), NoError> {
    let liveLocations = viewTracker.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), index: .upperBound, anchorIndex: .upperBound, count: 50, fixedCombinedReadStates: nil, tag: .tag(.liveLocation), orderStatistics: [], additionalData: [.peer(accountPeerId)])
    |> map { (view, _, _) -> (Peer?, [Message], Set<MessageId>) in
        var accountPeer: Peer?
        for entry in view.additionalData {
            if case let .peer(_, peer) = entry {
                accountPeer = peer
                break
            }
        }
        
        let timestamp = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
        var result: [Message] = []
        for entry in view.entries {
            for media in entry.message.media {
                if let location = media as? TelegramMediaMap, let liveBroadcastingTimeout = location.liveBroadcastingTimeout {
                    if liveBroadcastingTimeout == liveLocationIndefinitePeriod || entry.message.timestamp + liveBroadcastingTimeout > timestamp {
                        result.append(entry.message)
                    }
                } else {
                    assertionFailure()
                }
            }
        }
        return (accountPeer, result, Set(liveLocationMessageIdsToRevalidate(result, accountPeerId: accountPeerId, timestamp: timestamp)))
    }
    let revalidations = viewTracker.liveLocationRevalidations
    return Signal { subscriber in
        // Registered before the view starts, released when the subscription ends: every emission reports what this
        // subscriber shows stale now, and the registry keeps it to one request per message per interval.
        let observer = revalidations.addObserver()
        let disposable = liveLocations.start(next: { accountPeer, messages, staleIds in
            revalidations.update(observer: observer, messageIds: staleIds)
            subscriber.putNext((accountPeer, messages))
        }, completed: {
            subscriber.putCompletion()
        })
        return ActionDisposable {
            disposable.dispose()
            revalidations.removeObserver(observer)
        }
    }
}

/// How long another person's live location must have gone without an update before a chat that shows it asks the
/// server for it again (`LiveLocationRevalidations`), and how long after a refetch ended it asks again.
let liveLocationRevalidationInterval: Int32 = 5 * 60

/// A live location with less time left than this ends by itself soon enough not to be asked for.
let liveLocationRevalidationMinimumRemaining: Int32 = 15 * 60

/// The messages among a chat's active live locations (`_internal_topPeerActiveLiveLocationMessages`) to fetch again,
/// so that a stop this client missed is applied. A live location ends early only by its sender's stop, an edit that
/// rewrites its period to end then; a client that missed that edit (a too-long difference keeps the stored messages
/// below a chat's top and drops the edits of its gap) keeps showing an indefinite one forever, and a long one for the
/// rest of its period. These are other people's cloud live locations that are indefinite or have more than
/// `liveLocationRevalidationMinimumRemaining` left, and have not been updated for `liveLocationRevalidationInterval`:
/// one whose position keeps arriving is not stopped.
func liveLocationMessageIdsToRevalidate(_ messages: [Message], accountPeerId: PeerId, timestamp: Int32) -> [MessageId] {
    var result: [MessageId] = []
    for message in messages {
        guard message.id.namespace == Namespaces.Message.Cloud else {
            continue
        }
        switch message.id.peerId.namespace {
        case Namespaces.Peer.CloudUser, Namespaces.Peer.CloudGroup, Namespaces.Peer.CloudChannel:
            break
        default:
            continue
        }
        guard message.flags.contains(.Incoming), message.author?.id != accountPeerId else {
            continue
        }
        guard let map = message.media.first(where: { $0 is TelegramMediaMap }) as? TelegramMediaMap, let period = map.liveBroadcastingTimeout else {
            continue
        }
        if period != liveLocationIndefinitePeriod && Int64(message.timestamp) + Int64(period) - Int64(timestamp) <= Int64(liveLocationRevalidationMinimumRemaining) {
            continue
        }
        if liveLocationUpdateTimestamp(EngineMessage(message)) > timestamp - liveLocationRevalidationInterval {
            continue
        }
        result.append(message.id)
    }
    return result
}

/// Fetches `messageIds` (cloud messages of one chat: the caller groups them by chat) and applies the answer as a history fill applies its
/// confirmation (`applyStoredMessageConfirmation`): a message the server still has is stored again from its fresh copy,
/// one it no longer has (`messageEmpty`, or left out) is deleted as a received deletion deletes it. Only messages still
/// stored at the version read before the request are touched, so an edit or a deletion received while it was in flight
/// wins, and nothing that is not stored is added. A transient error (a 5xx, a flood wait) is asked again with the
/// read-state backoff, 0.2 s more after each failure and at most 5 s apart, until the signal is disposed
/// (`LiveLocationRevalidations` disposes it once no banner or map shows the messages); a definite answer
/// (`historyFillRequestErrorIsDefinite`: the chat or the messages can no longer be read) is logged, changes nothing and
/// ends it.
func _internal_refreshLiveLocationMessages(postbox: Postbox, network: Network, accountPeerId: PeerId, messageIds: [MessageId]) -> Signal<Void, NoError> {
    guard let peerId = messageIds.first?.peerId else {
        return .complete()
    }
    return postbox.transaction { transaction -> (Peer, [MessageId: UInt32])? in
        guard let peer = transaction.getPeer(peerId) else {
            Logger.shared.log("LiveLocation", "not refetching \(messageIds): \(peerId) is not stored")
            return nil
        }
        var versions: [MessageId: UInt32] = [:]
        for id in messageIds {
            if let message = transaction.getMessage(id) {
                versions[id] = message.stableVersion
            }
        }
        return (peer, versions)
    }
    |> mapToSignal { peerAndVersions -> Signal<Void, NoError> in
        guard let (peer, versions) = peerAndVersions, !versions.isEmpty else {
            return .complete()
        }
        let requestedIds = versions.keys.sorted()
        let inputMessages = requestedIds.map { Api.InputMessage.inputMessageID(.init(id: $0.id)) }
        let request: Signal<Api.messages.Messages, MTRpcError>
        if peerId.namespace == Namespaces.Peer.CloudUser || peerId.namespace == Namespaces.Peer.CloudGroup {
            request = network.request(Api.functions.messages.getMessages(id: inputMessages))
        } else if peerId.namespace == Namespaces.Peer.CloudChannel, let inputChannel = apiInputChannel(peer) {
            request = network.request(Api.functions.channels.getMessages(channel: inputChannel, id: inputMessages))
        } else {
            Logger.shared.log("LiveLocation", "not refetching \(requestedIds): no input peer")
            return .complete()
        }
        Logger.shared.log("LiveLocation", "refetching \(requestedIds)")
        // Every attempt's answer is applied against `versions`, read before the first one went out.
        return requestRetryingTransientErrorsEndingOnDefiniteAnswer(request, logTag: "LiveLocation", describe: {
            return "refetching \(requestedIds)"
        })
        |> mapToSignal { result -> Signal<Void, NoError> in
            guard let result else {
                return .complete()
            }
            return postbox.transaction { transaction -> Void in
                let knownForumPeerIds: Set<PeerId> = peer.isForumOrMonoForum ? [peerId] : []
                var confirmation = parseStoredMessageConfirmation(transaction: transaction, result, requested: requestedIds, accountPeerId: accountPeerId, knownForumPeerIds: knownForumPeerIds)
                // A channel's posts carry the pts they were fetched at, as a channel's history fill stamps them.
                if case let .channelMessages(channelMessagesData) = result {
                    confirmation.existing = confirmation.existing.map { message in
                        var attributes = message.attributes
                        attributes.append(ChannelMessageStateVersionAttribute(pts: channelMessagesData.pts))
                        return message.withUpdatedAttributes(attributes)
                    }
                }
                applyStoredMessageConfirmation(transaction: transaction, accountPeerId: accountPeerId, mediaBox: postbox.mediaBox, confirmation: confirmation, versions: versions)
            }
        }
    }
}

/// The refetches of other people's stale live locations for the chats whose banner or map shows them. Each
/// subscription of `_internal_topPeerActiveLiveLocationMessages` is an observer, which reports on every emission the
/// ones it shows stale (`liveLocationMessageIdsToRevalidate`). Per account, held by `AccountViewTracker`; all state on
/// `queue`.
///
/// A message an observer shows is fetched again (`_internal_refreshLiveLocationMessages`, a chat's together) unless its
/// refetch is in flight or ended less than `liveLocationRevalidationInterval` ago. A refetch runs, asking again after
/// each transient error, for as long as some observer still shows one of its messages (the owner, 2026-11-24: retry
/// while the banner or the map is visible); once none does it is cancelled and nothing is recorded, so the next
/// observer to show one of them asks at once.
final class LiveLocationRevalidations {
    private struct Request {
        let messageIds: Set<MessageId>
        let disposable: Disposable
    }

    private let queue: Queue
    private let postbox: Postbox
    private let network: Network
    private let accountPeerId: PeerId

    private let nextObserverId = Atomic<Int>(value: 0)
    /// What each observer shows stale now, from `addObserver` until `removeObserver`.
    private var observed: [Int: Set<MessageId>] = [:]
    private var requests: [Int: Request] = [:]
    private var nextRequestId = 0
    /// When each message's last refetch ended (`CFAbsoluteTimeGetCurrent`, in seconds); only the ones within
    /// `liveLocationRevalidationInterval` are kept.
    private var endedAt: [MessageId: Int32] = [:]

    init(queue: Queue, postbox: Postbox, network: Network, accountPeerId: PeerId) {
        self.queue = queue
        self.postbox = postbox
        self.network = network
        self.accountPeerId = accountPeerId
    }

    deinit {
        for (_, request) in self.requests {
            request.disposable.dispose()
        }
    }

    /// A new observer, showing nothing until its first `update`. Registered ahead of anything sent after this returns.
    func addObserver() -> Int {
        let observer = self.nextObserverId.modify { $0 + 1 }
        self.queue.async {
            self.observed[observer] = Set()
        }
        return observer
    }

    /// The stale live locations `observer` shows now. Ignored once it is removed: a view's last emission can race the
    /// disposal of its subscription, and would otherwise leave an observer that nothing removes.
    func update(observer: Int, messageIds: Set<MessageId>) {
        self.queue.async {
            guard self.observed[observer] != nil else {
                return
            }
            self.observed[observer] = messageIds
            self.cancelUnobservedRequests()
            self.startRequests(messageIds)
        }
    }

    func removeObserver(_ observer: Int) {
        self.queue.async {
            self.observed.removeValue(forKey: observer)
            self.cancelUnobservedRequests()
        }
    }

    private func cancelUnobservedRequests() {
        var shown = Set<MessageId>()
        for (_, messageIds) in self.observed {
            shown.formUnion(messageIds)
        }
        let unobserved = self.requests.filter { $0.value.messageIds.isDisjoint(with: shown) }
        for (requestId, request) in unobserved {
            Logger.shared.log("LiveLocation", "not refetching \(request.messageIds.sorted()) any more: no chat shows them")
            self.requests.removeValue(forKey: requestId)
            request.disposable.dispose()
        }
    }

    private func startRequests(_ messageIds: Set<MessageId>) {
        let now = Int32(CFAbsoluteTimeGetCurrent())
        var inFlight = Set<MessageId>()
        for (_, request) in self.requests {
            inFlight.formUnion(request.messageIds)
        }
        var due = Set<MessageId>()
        for messageId in messageIds {
            if inFlight.contains(messageId) {
                continue
            }
            if let endedAt = self.endedAt[messageId], endedAt >= now - liveLocationRevalidationInterval {
                continue
            }
            due.insert(messageId)
        }
        for (_, chatMessageIds) in messagesIdsGroupedByPeerId(due) {
            let requestId = self.nextRequestId
            self.nextRequestId += 1
            let disposable = MetaDisposable()
            // In the table before it starts: its end can arrive inline.
            self.requests[requestId] = Request(messageIds: Set(chatMessageIds), disposable: disposable)
            disposable.set((_internal_refreshLiveLocationMessages(postbox: self.postbox, network: self.network, accountPeerId: self.accountPeerId, messageIds: chatMessageIds)
            |> deliverOn(self.queue)).start(completed: { [weak self] in
                self?.requestEnded(requestId)
            }))
        }
    }

    /// A refetch that ended by itself (an answer applied, a definite error, or nothing to ask), not cancelled: its
    /// messages wait out `liveLocationRevalidationInterval` before they are asked again.
    private func requestEnded(_ requestId: Int) {
        guard let request = self.requests.removeValue(forKey: requestId) else {
            return
        }
        let now = Int32(CFAbsoluteTimeGetCurrent())
        self.endedAt = self.endedAt.filter { $0.value >= now - liveLocationRevalidationInterval }
        for messageId in request.messageIds {
            self.endedAt[messageId] = now
        }
    }
}

/// When a live location message last reported a position: every update edits the message, so its edit date,
/// else the date it was sent.
public func liveLocationUpdateTimestamp(_ message: EngineMessage) -> Int32 {
    for attribute in message.attributes {
        if let attribute = attribute as? EditedMessageAttribute {
            return attribute.date
        }
    }
    return message.timestamp
}

/// Keeps only the newest live location of each author, in the order given. An indefinite live location
/// never expires, so one shared from a phone its owner no longer uses stays active beside the one from
/// the new phone; the newest is the one updated last, ties going to the later message. Only users are
/// grouped: messages posted as a chat (a channel, an anonymous admin) or without an author are all kept, as
/// they may come from different people.
public func newestLiveLocationPerAuthor(_ messages: [EngineMessage]) -> [EngineMessage] {
    func userAuthorId(_ message: EngineMessage) -> EnginePeer.Id? {
        if case let .user(user) = message.author {
            return user.id
        }
        return nil
    }
    
    var newestByAuthor: [EnginePeer.Id: EngineMessage] = [:]
    for message in messages {
        guard let authorId = userAuthorId(message) else {
            continue
        }
        if let current = newestByAuthor[authorId] {
            let currentKey = (liveLocationUpdateTimestamp(current), current.index)
            let messageKey = (liveLocationUpdateTimestamp(message), message.index)
            if messageKey > currentKey {
                newestByAuthor[authorId] = message
            }
        } else {
            newestByAuthor[authorId] = message
        }
    }
    return messages.filter { message in
        guard let authorId = userAuthorId(message) else {
            return true
        }
        return newestByAuthor[authorId]?.id == message.id
    }
}
