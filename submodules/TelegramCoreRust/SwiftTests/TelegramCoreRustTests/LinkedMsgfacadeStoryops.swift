#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeStoryopsNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeStoryopsInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeStoryopsBool(_ value: Any?) -> Bool {
    (value as! NSNumber).boolValue
}

private func msgfacadeStoryopsPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeStoryopsInt(value))
}

private func msgfacadeStoryopsStoryId(_ value: Any?) -> Int32 {
    Int32(msgfacadeStoryopsInt(value))
}

private func msgfacadeStoryopsIds(_ value: Any?) -> [Int32] {
    (value as! [NSNumber]).map { $0.int32Value }
}

private func msgfacadeStoryopsPeer(_ id: PeerId, _ kind: String) -> Peer {
    let raw = id.id._internalGetInt64Value()
    if kind == "channel" {
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
    return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: kind == "bot" ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func msgfacadeStoryopsEnd<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [String: Any] {
    let values = Atomic<[Any]>(value: [])
    let state = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = state.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = state.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: 5.0)
    return ["values": values.with { $0 }, "end": state.with { $0 }]
}

private func msgfacadeStoryopsNone<E>(_ signal: Signal<Never, E>) -> [String: Any] {
    msgfacadeStoryopsEnd(signal) { _ in NSNull() }
}

private func msgfacadeStoryopsAwait(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(10.0)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func msgfacadeStoryopsReaction(_ value: Any?) -> MessageReaction.Reaction? {
    guard let value = value as? String else { return nil }
    return value == "stars" ? .stars : .builtin(value)
}

private func msgfacadeStoryopsReactionName(_ value: MessageReaction.Reaction?) -> Any {
    guard let value else { return NSNull() }
    switch value {
    case let .builtin(emoji):
        return emoji
    case .stars:
        return "stars"
    case let .custom(id):
        return id
    }
}

private func msgfacadeStoryopsPrivacy() -> EngineStoryPrivacy {
    EngineStoryPrivacy(base: .everyone, additionallyIncludePeers: [])
}

private func msgfacadeStoryopsTarget(_ value: Any?) -> Stories.PendingTarget {
    let value = value as! [Any]
    switch value[0] as! String {
    case "mine":
        return .myStories
    case "peer":
        return .peer(msgfacadeStoryopsPeerId(value[1]))
    default:
        return .botPreview(id: msgfacadeStoryopsPeerId(value[1]), language: nil)
    }
}

private func msgfacadeStoryopsUploadResult(_ result: StoryUploadResult) -> Any {
    switch result {
    case let .progress(value):
        return ["progress", value] as [Any]
    case let .completed(id):
        return ["completed", msgfacadeStoryopsNull(id)] as [Any]
    }
}

private func msgfacadeStoryopsItem(_ item: EngineStoryItem) -> Any {
    [item.id, item.timestamp, item.expirationTimestamp, msgfacadeStoryopsNull(item.views?.seenCount), item.isPinned, item.text] as [Any]
}

private func msgfacadeStoryopsReportAd(_ result: ReportAdMessageResult) -> Any {
    switch result {
    case let .options(title, options):
        return ["options", title, options.map { [$0.text, Array($0.option).map { Int($0) }] as [Any] }] as [Any]
    case .adsHidden:
        return ["adsHidden"]
    case .reported:
        return ["reported"]
    }
}

private func msgfacadeStoryopsReport(_ result: ReportContentResult) -> Any {
    switch result {
    case let .options(title, options):
        return ["options", title, options.map { [$0.text, Array($0.option).map { Int($0) }] as [Any] }] as [Any]
    case let .addComment(optional, option):
        return ["comment", optional, Array(option).map { Int($0) }] as [Any]
    case .reported:
        return ["reported"]
    }
}

func observeLinkedMsgfacadeStoryops(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, scripted in
        for (method, values) in input["replies"] as! [String: [Any]] {
            scripted.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        let messages = TelegramEngine(account: account).messages
        var items: [Int32: EngineStoryItem] = [:]
        var held: [Disposable] = []
        var groupContexts: [GroupCallMessagesContext] = []
        for step in input["steps"] as! [[Any]] {
            let op = step[0] as! String
            switch op {
            case "peer":
                let id = msgfacadeStoryopsPeerId(step[1])
                let kind = step[2] as! String
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeersInternal([msgfacadeStoryopsPeer(id, kind)], update: { _, updated in updated })
                })
            case "message":
                let peerId = msgfacadeStoryopsPeerId(step[1])
                let id = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: msgfacadeStoryopsStoryId(step[2]))
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "m", attributes: [], media: [])], location: .Random)
                })
            case "botPreview":
                let id = msgfacadeStoryopsPeerId(step[1])
                let codes = step[2] as! [String]
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in
                        CachedUserData().withUpdatedBotPreview(CachedUserData.BotPreview(items: [], alternativeLanguageCodes: codes))
                    })
                })
            case "previewCodes":
                let id = msgfacadeStoryopsPeerId(step[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    msgfacadeStoryopsNull((transaction.getPeerCachedData(peerId: id) as? CachedUserData)?.botPreview?.alternativeLanguageCodes)
                }))
            case "stored":
                let id = StoryId(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]))
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let value = transaction.getStory(id: id)?.get(Stories.StoredItem.self), case let .item(item) = value else { return NSNull() }
                    return [msgfacadeStoryopsNull(item.views?.seenCount), msgfacadeStoryopsNull(item.views?.reactedCount), msgfacadeStoryopsReactionName(item.myReaction), item.isPinned] as [Any]
                }))
            case "refresh":
                trace.append(msgfacadeStoryopsNone(messages.refreshStories(peerId: msgfacadeStoryopsPeerId(step[1]), ids: msgfacadeStoryopsIds(step[2]))))
            case "holdRefresh":
                held.append(messages.refreshStories(peerId: msgfacadeStoryopsPeerId(step[1]), ids: msgfacadeStoryopsIds(step[2])).start())
            case "pollLive":
                trace.append(msgfacadeStoryopsEnd(messages.pollAndGetLiveStory(peerId: msgfacadeStoryopsPeerId(step[1]))) { msgfacadeStoryopsNull($0) })
            case "refreshViews":
                trace.append(msgfacadeStoryopsNone(messages.refreshStoryViews(peerId: msgfacadeStoryopsPeerId(step[1]), ids: msgfacadeStoryopsIds(step[2]))))
            case "getStory":
                trace.append(msgfacadeStoryopsEnd(messages.getStory(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]))) { item in
                    if let item { items[item.id] = item }
                    return msgfacadeStoryopsNull(item.map(msgfacadeStoryopsItem))
                })
            case "react":
                trace.append(msgfacadeStoryopsNone(messages.setStoryReaction(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]), reaction: msgfacadeStoryopsReaction(step[3]))))
            case "reactFrom":
                trace.append(msgfacadeStoryopsNone(messages.setStoryReaction(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]), reaction: msgfacadeStoryopsReaction(step[3]), previousReaction: msgfacadeStoryopsReaction(step[4]))))
            case "holdReact":
                held.append(messages.setStoryReaction(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]), reaction: msgfacadeStoryopsReaction(step[3])).start())
            case "stars":
                trace.append(msgfacadeStoryopsNone(messages.sendStoryStars(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]), count: Int(msgfacadeStoryopsInt(step[3])))))
            case "pin":
                var values: [Int32: EngineStoryItem] = [:]
                for pair in step[2] as! [[NSNumber]] {
                    values[pair[0].int32Value] = items[pair[1].int32Value]!
                }
                trace.append(msgfacadeStoryopsNone(messages.updateStoriesArePinned(peerId: msgfacadeStoryopsPeerId(step[1]), ids: values, isPinned: msgfacadeStoryopsBool(step[3]))))
            case "pinTop":
                trace.append(msgfacadeStoryopsNone(messages.updatePinnedToTopStories(peerId: msgfacadeStoryopsPeerId(step[1]), ids: msgfacadeStoryopsIds(step[2]))))
            case "delete":
                trace.append(msgfacadeStoryopsNone(messages.deleteStories(peerId: msgfacadeStoryopsPeerId(step[1]), ids: msgfacadeStoryopsIds(step[2]))))
            case "seen":
                trace.append(msgfacadeStoryopsNone(messages.markStoryAsSeen(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]), asPinned: msgfacadeStoryopsBool(step[3]))))
            case "upload":
                let media = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: 5), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
                trace.append(msgfacadeStoryopsEnd(messages.uploadStory(target: msgfacadeStoryopsTarget(step[1]), media: .existing(media: media), mediaAreas: [], text: step[2] as! String, entities: [], pin: msgfacadeStoryopsBool(step[3]), privacy: msgfacadeStoryopsPrivacy(), isForwardingDisabled: msgfacadeStoryopsBool(step[4]), period: Int(msgfacadeStoryopsInt(step[5])), randomId: msgfacadeStoryopsInt(step[6]), forwardInfo: nil, folders: [3], music: nil)) { $0 >= 2000000 })
            case "uploads":
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    (transaction.getLocalStoryState()?.get(Stories.LocalState.self)?.items ?? []).map { item -> Any in
                        var mine = false
                        if case .myStories = item.target { mine = true }
                        return [item.text, item.pin, item.isForwardingDisabled, item.period, item.randomId, item.folders, mine] as [Any]
                    }
                }))
            case "golive":
                let stars = (step[5] as? NSNumber)?.int64Value
                trace.append(msgfacadeStoryopsEnd(messages.beginStoryLivestream(peerId: msgfacadeStoryopsPeerId(step[1]), rtmp: msgfacadeStoryopsBool(step[2]), privacy: msgfacadeStoryopsPrivacy(), isForwardingDisabled: msgfacadeStoryopsBool(step[3]), messagesEnabled: msgfacadeStoryopsBool(step[4]), sendPaidMessageStars: stars)) { msgfacadeStoryopsNull($0.map(msgfacadeStoryopsItem)) })
            case "edit":
                trace.append(msgfacadeStoryopsEnd(messages.editStory(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]), media: nil, mediaAreas: nil, text: step[3] as? String, entities: nil, privacy: nil)) { msgfacadeStoryopsUploadResult($0) })
            case "editPrivacy":
                trace.append(msgfacadeStoryopsNone(messages.editStoryPrivacy(id: msgfacadeStoryopsStoryId(step[1]), privacy: msgfacadeStoryopsPrivacy())))
            case "canUpload":
                trace.append(msgfacadeStoryopsEnd(messages.checkStoriesUploadAvailability(target: msgfacadeStoryopsTarget(step[1]))) { String(describing: $0) })
            case "exportLink":
                trace.append(msgfacadeStoryopsEnd(messages.exportStoryLink(peerId: msgfacadeStoryopsPeerId(step[1]), id: msgfacadeStoryopsStoryId(step[2]))) { msgfacadeStoryopsNull($0) })
            case "stealth":
                trace.append(msgfacadeStoryopsNone(messages.enableStoryStealthMode()))
            case "deletePreviews":
                trace.append(msgfacadeStoryopsNone(messages.deleteBotPreviews(peerId: msgfacadeStoryopsPeerId(step[1]), language: step[2] as? String, media: [])))
            case "deletePreviewsLanguage":
                trace.append(msgfacadeStoryopsNone(messages.deleteBotPreviewsLanguage(peerId: msgfacadeStoryopsPeerId(step[1]), language: step[2] as! String, media: [])))
            case "reportAd":
                let option = (step[2] as? [NSNumber]).map { Data($0.map { $0.uint8Value }) }
                trace.append(msgfacadeStoryopsEnd(messages.reportAdMessage(opaqueId: Data((step[1] as! String).utf8), option: option)) { msgfacadeStoryopsReportAd($0) })
            case "report":
                let value = step[1] as! [Any]
                let subject: ReportContentSubject
                switch value[0] as! String {
                case "peer":
                    subject = .peer(msgfacadeStoryopsPeerId(value[1]))
                case "stories":
                    subject = .stories(msgfacadeStoryopsPeerId(value[1]), msgfacadeStoryopsIds(value[2]))
                default:
                    subject = .messages(msgfacadeStoryopsIds(value[2]).map { MessageId(peerId: msgfacadeStoryopsPeerId(value[1]), namespace: Namespaces.Message.Cloud, id: $0) })
                }
                let option = (step[2] as? String).map { Data($0.utf8) }
                trace.append(msgfacadeStoryopsEnd(messages.reportContent(subject: subject, option: option, message: step[3] as? String)) { msgfacadeStoryopsReport($0) })
            case "extendedMedia":
                let ids = msgfacadeStoryopsIds(step[2]).map { MessageId(peerId: msgfacadeStoryopsPeerId(step[1]), namespace: Namespaces.Message.Cloud, id: $0) }
                trace.append(msgfacadeStoryopsNone(messages.updateExtendedMedia(messageIds: ids)))
            case "adAction":
                messages.markAdAction(opaqueId: Data((step[1] as! String).utf8), media: msgfacadeStoryopsBool(step[2]), fullscreen: msgfacadeStoryopsBool(step[3]))
            case "adSeen":
                messages.markAdAsSeen(opaqueId: Data((step[1] as! String).utf8))
            case "awaitRequest":
                msgfacadeStoryopsAwait { scripted.payloads(step[1] as! String).count >= Int(msgfacadeStoryopsInt(step[2])) }
            case "refreshPostSearch":
                trace.append(msgfacadeStoryopsNone(messages.refreshGlobalPostSearchState()))
            case "postSearch":
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let value = transaction.getPreferencesEntry(key: PreferencesKeys.globalPostSearchState())?.get(TelegramGlobalPostSearchState.self) else { return NSNull() }
                    return [value.totalFreeSearches, value.remainingFreeSearches, value.price.value, value.price.nanos, msgfacadeStoryopsNull(value.unlockTimestamp)] as [Any]
                }))
            case "groupMessages":
                let context = messages.groupCallMessages(appConfig: .defaultValue, callId: msgfacadeStoryopsInt(step[1]), reference: .id(id: msgfacadeStoryopsInt(step[1]), accessHash: 2), e2eContext: nil, messageLifetime: 10, isLiveStream: false)
                groupContexts.append(context)
                let state = try host.first(context.state)
                trace.append([state.messages.count, state.pinnedMessages.count, state.topStars.count, state.totalStars, state.pendingMyStars] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            payloads[method] = scripted.payloads(method).map { Array($0) }
        }
        withExtendedLifetime((held, groupContexts)) {}
    }
    return ["trace": trace, "payloads": payloads]
}
#endif
