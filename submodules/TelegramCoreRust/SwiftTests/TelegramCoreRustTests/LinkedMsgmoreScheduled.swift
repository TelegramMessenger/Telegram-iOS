#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func scheduledPeerId(_ value: Any) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: ._internalFromInt32Value(fields[0].int32Value), id: ._internalFromInt64Value(fields[1].int64Value))
}

private func scheduledMessageId(_ value: Any) -> MessageId {
    let fields = value as! [Any]
    return MessageId(peerId: scheduledPeerId(fields[0]), namespace: (fields[1] as! NSNumber).int32Value, id: (fields[2] as! NSNumber).int32Value)
}

private func scheduledPeer(_ value: [String: Any]) throws -> Peer {
    let id = scheduledPeerId(value["peer"]!)
    let hash = (value["hash"] as? NSNumber).map { $0.int64Value }
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: hash.map { .personal($0) }, firstName: "Fixture", lastName: nil, username: nil, phone: nil,
            photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: hash.map { .personal($0) }, title: "Channel", username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func scheduledResource(_ fileId: Int64) -> LocalFileMediaResource {
    LocalFileMediaResource(fileId: fileId)
}

func observeLinkedMsgmoreScheduled(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let sentIds = Atomic<[[MessageId]]>(value: [])
        let sentSubscription = MetaDisposable()
        defer { sentSubscription.dispose() }
        let peers = try (input["peers"] as! [[String: Any]]).map(scheduledPeer)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        })
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let text = reply as? String {
                    return .error(text)
                }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "startSync":
                let peerId = scheduledPeerId(action[1])
                let pts = (action[2] as! NSNumber).int32Value
                let date = (action[3] as! NSNumber).int32Value
                try host.first(account.postbox.transaction { transaction in
                    let state = AuthorizedAccountState.State(pts: pts, qts: 0, date: date, seq: 0)
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: state, invalidatedChannels: []))
                    transaction.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
                    transaction.updateCurrentPeerNotificationSettings([peerId: TelegramPeerNotificationSettings.defaultSettings])
                })
                sentSubscription.set(account.stateManager.sentScheduledMessageIds.start(next: { ids in
                    sentIds.modify { $0 + [ids.sorted()] }
                }))
                account.stateManager.reset()
                _ = try host.first(account.stateManager.pollStateUpdateCompletion())
            case "message":
                let id = scheduledMessageId(action[1])
                var media: [Media] = []
                if let file = (action[2] as? NSNumber)?.int64Value {
                    account.postbox.mediaBox.storeResourceData(scheduledResource(file).id, data: Data([1, 2, 3]), synchronous: true)
                    media.append(TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: file), partialReference: nil,
                        resource: scheduledResource(file), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                        mimeType: "application/octet-stream", size: 3, attributes: [], alternativeRepresentations: []))
                }
                try host.first(account.postbox.transaction { transaction in
                    let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: 100 + id.id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: PeerId(1000), text: "later", attributes: [], media: media)], location: .Random)
                })
            case "queue":
                trace.append(try host.terminal(_internal_sendScheduledMessageNowInteractively(postbox: account.postbox, messageId: scheduledMessageId(action[1]))))
            case "sendNow":
                let ids = (action[1] as! [Any]).map(scheduledMessageId)
                trace.append(try host.terminal(TelegramEngine(account: account).messages.sendScheduledMessagesNow(messageIds: ids)))
            case "sentIds":
                _ = try host.first(account.stateManager.pollStateUpdateCompletion())
                trace.append(sentIds.swap([]).map { batch in
                    batch.map { id -> [Any] in
                        let peer: [Any] = [id.peerId.namespace._internalGetInt32Value(), id.peerId.id._internalGetInt64Value()]
                        return [peer, id.namespace, id.id]
                    }
                })
            case "run":
                let key = PostboxViewKey.pendingMessageActions(type: .sendScheduledMessageImmediately)
                let disposable = managedApplyPendingScheduledMessagesActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
                _ = try host.first(account.postbox.combinedView(keys: [key])
                    |> filter { view in (view.views[key] as! PendingMessageActionsView).entries.isEmpty }
                    |> map { _ in true })
                disposable.dispose()
            case "runThenStop":
                let sent = DispatchSemaphore(value: 0)
                let method = action[1] as! String
                let disposable = managedApplyPendingScheduledMessagesActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global())
                timer.schedule(deadline: .now(), repeating: .milliseconds(10))
                timer.setEventHandler {
                    if !engine.payloads(method).isEmpty {
                        timer.cancel()
                        sent.signal()
                    }
                }
                timer.resume()
                let waited = sent.wait(timeout: .now() + 20)
                timer.cancel()
                disposable.dispose()
                trace.append(waited == .success)
            case "state":
                let ids = (action[1] as! [Any]).map(scheduledMessageId)
                let stored = try host.first(account.postbox.transaction { transaction in
                    ids.map { id -> [Any] in
                        [transaction.getMessage(id) != nil,
                         transaction.getPendingMessageAction(type: .sendScheduledMessageImmediately, id: id) != nil]
                    }
                })
                trace.append(stored)
            case "rows":
                let ids = (action[1] as! [Any]).map(scheduledMessageId)
                let rows = try host.first(account.postbox.transaction { transaction in
                    ids.map { id -> Any in
                        guard let message = transaction.getMessage(id) else { return NSNull() }
                        return [message.text, message.timestamp, message.flags.contains(.WasScheduled)] as [Any]
                    }
                })
                trace.append(rows)
            case "files":
                account.postbox.mediaBox.dataQueue.sync {}
                trace.append((action[1] as! [NSNumber]).map { account.postbox.mediaBox.completedResourcePath(scheduledResource($0.int64Value)) != nil })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
