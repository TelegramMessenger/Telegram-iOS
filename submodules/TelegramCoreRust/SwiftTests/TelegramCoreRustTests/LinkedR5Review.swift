#if RUST_REFERENCE
import Foundation
@testable import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private let r5Resource = LocalFileMediaResource(fileId: 501)

private func r5Image() -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 501), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 8, height: 8), resource: r5Resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func r5File() -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 501), partialReference: nil, resource: r5Resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 4, attributes: [.FileName(fileName: "a.bin")], alternativeRepresentations: [])
}

private func r5Spin(_ condition: () -> Bool) -> Bool {
    let deadline = Date(timeIntervalSinceNow: 20)
    while !condition() {
        if Date() > deadline {
            return false
        }
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01))
    }
    return true
}

private func r5PrepareUpload(account: Account, encrypt: Bool, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Disposable {
    try host.seedUsers([42], in: account)
    engine.route("upload.saveFilePart") { _ in .value(wireWords(0x997275b5)) }
    let path = account.basePath + "/r5-preupload"
    let content = Data([1, 2, 3, 4])
    try content.write(to: URL(fileURLWithPath: path))
    account.postbox.mediaBox.storeResourceData(r5Resource.id, data: content, synchronous: true)
    let completed = DispatchSemaphore(value: 0)
    let source = EngineMediaResource.ResourceData(path: path, availableSize: Int64(content.count), isComplete: true)
    let disposable = TelegramEngine(account: account).resources.preUpload(id: 501, encrypt: encrypt, tag: nil, source: .single(source), onComplete: { completed.signal() })
    guard completed.wait(timeout: .now() + 20) == .success else {
        disposable.dispose()
        throw CocoaError(.userCancelled)
    }
    return disposable
}

private func r5Upload(_ input: [String: Any], account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Any {
    engine.route("messages.uploadMedia") { _ in .error("R5_UPLOAD_REFUSED") }
    let preupload = try r5PrepareUpload(account: account, encrypt: input["encrypt"] as! Bool, engine: engine, host: host)
    defer { preupload.dispose() }
    let media: Media = input["media"] as! String == "image" ? r5Image() : r5File()
    let success = try host.terminal(uploadMediaToCloud(network: account.network, postbox: account.postbox, messageMediaPreuploadManager: account.messageMediaPreuploadManager, peerId: PeerId(42), media: media))
    return [
        "success": success,
        "parts": engine.payloads("upload.saveFilePart").count,
        "uploads": engine.payloads("messages.uploadMedia").count
    ] as [String: Any]
}

private func r5Edit(_ input: [String: Any], account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> [String: Any] {
    engine.route("messages.editMessage") { _ in .error("MESSAGE_NOT_MODIFIED") }
    let preupload = try r5PrepareUpload(account: account, encrypt: true, engine: engine, host: host)
    defer { preupload.dispose() }
    let messageId = MessageId(peerId: PeerId(42), namespace: Namespaces.Message.Cloud, id: 20)
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        _ = transaction.addMessages([StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: account.peerId, text: "old", attributes: [], media: [])], location: .Random)
    })
    guard let schedule = input["schedule"] as? String, ["inline", "queued"].contains(schedule),
          let manager = account.messageMediaPreuploadManager, let queue = Mirror(reflecting: manager).descendant("impl", "queue") as? Queue else { throw CocoaError(.featureUnsupported) }
    let startedOnUploadQueue = Atomic(value: false)
    let values = Atomic<[String]>(value: [])
    let signal = requestEditMessage(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, stateManager: account.stateManager, transformOutgoingMessageMedia: nil, messageMediaPreuploadManager: account.messageMediaPreuploadManager, mediaReferenceRevalidationContext: account.mediaReferenceRevalidationContext, messageId: messageId, text: "new", media: .update(.standalone(media: r5File())), entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, disableUrlPreview: false, scheduleInfoAttribute: nil, invertMediaAttribute: nil)
    let observed = signal |> beforeStarted { _ = startedOnUploadQueue.swap(queue.isCurrent()) }
    |> beforeNext { value in
        switch value {
        case let .progress(progress):
            _ = values.modify { $0 + ["progress \(Int((progress * 100).rounded()))"] }
        case let .done(applied):
            _ = values.modify { $0 + ["done \(applied)"] }
        }
    }
    let beforeReplay = Atomic<[String]?>(value: nil)
    let queued = Signal<RequestEditMessageResult, RequestEditMessageError> { subscriber in
        queue.queue.suspend()
        defer { queue.queue.resume() }
        let disposable = observed.start(next: subscriber.putNext, error: subscriber.putError, completed: subscriber.putCompletion)
        _ = beforeReplay.swap(values.with { $0 })
        return disposable
    }
    let success = try host.terminal(schedule == "inline" ? (observed |> runOn(queue)) : queued)
    return [
        "success": success, "values": values.with { $0 }, "startedOnUploadQueue": startedOnUploadQueue.with { $0 },
        "beforeReplay": beforeReplay.with { $0.map { $0 as Any } ?? NSNull() },
        "parts": engine.payloads("upload.saveFilePart").count, "uploads": engine.payloads("messages.uploadMedia").count,
        "edits": engine.payloads("messages.editMessage").map { Array($0) }
    ]
}

private func r5Autoremove(_ input: [String: Any], account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Any {
    let namespace = input["namespace"] as! String == "secret" ? Namespaces.Peer.SecretChat : Namespaces.Peer.CloudUser
    let peerId = PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(9))
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        let user = TelegramUser(id: peerId, accessHash: .personal(1009), firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        transaction.updatePeersInternal([user], update: { _, updated in updated })
    })
    engine.route("messages.setHistoryTTL") { _ in .value(wireWords(0x74ae4240) + wireVector([]) + wireVector([]) + wireVector([]) + wireWords(1, 0)) }
    let success = try host.terminal(_internal_setChatMessageAutoremoveTimeoutInteractively(account: account, peerId: peerId, timeout: 60))
    let cached = try host.first(account.postbox.transaction { transaction -> String in
        guard let data = transaction.getPeerCachedData(peerId: peerId) else {
            return "none"
        }
        guard let user = data as? CachedUserData, case let .known(value) = user.autoremoveTimeout else {
            return "other"
        }
        return "user \(value?.peerValue ?? -1)"
    })
    return [
        "success": success,
        "cached": cached,
        "requests": engine.payloads("messages.setHistoryTTL").map { Array($0) }
    ] as [String: Any]
}

private func r5Additional(account: Account, host: OfflineAccountCase) throws -> Any {
    try host.seedUsers([42], in: account)
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        transaction.replaceAdditionalChatListItems([PromoChatListItem(peerId: PeerId(42), kind: .psa(type: "kind", message: "text"))])
    })
    let view = try host.first(account.viewTracker.tailChatListView(groupId: .root, count: 10)).0
    let entry = view.additionalItemEntries[0]
    let hole = ChatListAdditionalItemEntry(entry: .HoleEntry(ChatListHole(index: MessageIndex(id: MessageId(peerId: PeerId(42), namespace: Namespaces.Message.Cloud, id: 7), timestamp: 100))), info: entry.info)
    return [
        "message": EngineChatList.AdditionalItem(entry).map { item -> Any in item.item.renderedPeer.peerId.toInt64() } ?? NSNull(),
        "hole": EngineChatList.AdditionalItem(hole) == nil
    ] as [String: Any]
}

private func r5PendingDeinit(_ input: [String: Any]) -> Any {
    let fails = input["late"] as! String == "error"
    let queue = Queue()
    let ids = [5, 6].map { MessageId(peerId: PeerId(42), namespace: Namespaces.Message.Cloud, id: $0) }
    let subscribers = Atomic<[Subscriber<RequestEditMessageResult, RequestEditMessageError>]>(value: [])
    let completions = Atomic<[(Int32, String)]>(value: [])
    let errors = Atomic<Int>(value: 0)
    let sent = Atomic<Int>(value: 0)
    var manager: PendingUpdateMessageManagerImpl?
    var errorSubscription: Disposable?
    queue.sync {
        let impl = PendingUpdateMessageManagerImpl(queue: queue, makeRequest: { _, _ in
            return Signal { subscriber in
                _ = subscribers.modify { $0 + [subscriber] }
                return EmptyDisposable
            }
        })
        errorSubscription = impl.errors.start(next: { _ in _ = errors.modify { $0 + 1 } })
        for (index, messageId) in ids.enumerated() {
            impl.add(messageId: messageId, text: "text", media: .keep, entities: nil, richText: nil, inlineStickers: [:], webpagePreviewAttribute: nil, invertMediaAttribute: nil, disableUrlPreview: false, completion: { result in
                _ = completions.modify { $0 + [(messageId.id, String(describing: result))] }
                let other = subscribers.with { $0[1 - index] }
                _ = sent.modify { $0 + 1 }
                if fails {
                    other.putError(.generic)
                } else {
                    other.putNext(.done(true))
                }
            })
        }
        manager = impl
    }
    let alive = manager != nil
    queue.sync {
        manager = nil
    }
    queue.sync {}
    errorSubscription?.dispose()
    return [
        "alive": alive,
        "completions": completions.with { $0 }.sorted(by: { $0.0 < $1.0 }).map { [$0.0, $0.1] as [Any] },
        "lateEvents": sent.with { $0 },
        "errors": errors.with { $0 }
    ] as [String: Any]
}

private func r5ReplyRelease(_ input: [String: Any], account: Account, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Any {
    let release = input["release"] as! Bool
    let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(42))
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        let channel = TelegramChannel(id: peerId, accessHash: .personal(2042), title: "Thread", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
        updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
    })
    let calls = Atomic<Int>(value: 0)
    let asked = DispatchSemaphore(value: 0)
    let answer = DispatchSemaphore(value: 0)
    let delivered = DispatchGroup()
    delivered.enter()
    let reply = wireWords(0xa6341782, 0) + wireVector([]) + wireWords(7) + wireVector([]) + wireVector([])
    engine.route("messages.getDiscussionMessage") { _ in
        let call = calls.modify { $0 + 1 }
        if call == 1 {
            return .error("R5_INITIAL")
        }
        asked.signal()
        _ = answer.wait(timeout: .now() + 20)
        return .releasing(delivered, reply)
    }
    engine.route("messages.readDiscussion") { _ in .value(wireWords(0x997275b5)) }
    let data = ChatReplyThreadMessage(peerId: peerId, threadId: 9, channelMessageId: nil, isChannelPost: false, isForumPost: false, isMonoforumPost: false, maxMessage: nil, maxReadIncomingMessageId: nil, maxReadOutgoingMessageId: nil, unreadCount: 3, initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
    var context: ReplyThreadHistoryContext? = ReplyThreadHistoryContext(account: account, peerId: peerId, data: data)
    weak var weakContext = context
    let queue = Mirror(reflecting: context!).children.first(where: { $0.label == "queue" })!.value as! Queue
    let unread = Atomic<[Int]>(value: [])
    let unreadSubscription = context!.unreadCount.start(next: { value in _ = unread.modify { $0 + [value] } })
    defer { unreadSubscription.dispose() }
    _ = try host.first(context!.state)
    let worker = managedThreadReadPushes(postbox: account.postbox, network: account.network).start()
    defer { worker.dispose() }
    let initial = r5Spin { calls.with { $0 } >= 1 }
    context!.applyMaxReadIndex(messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: 10), timestamp: 100))
    let revalidating = r5Spin { asked.wait(timeout: .now()) == .success }
    answer.signal()
    let answered = delivered.wait(timeout: .now() + 20) == .success
    if release {
        context = nil
        queue.sync {}
    }
    let drained = Atomic<Bool>(value: false)
    DispatchQueue.main.async { _ = drained.swap(true) }
    let mainDrained = r5Spin { drained.with { $0 } }
    queue.sync {}
    let released = weakContext == nil
    context = nil
    return [
        "steps": [Thread.isMainThread, initial, revalidating, answered, mainDrained],
        "released": released,
        "unread": unread.with { $0 }
    ] as [String: Any]
}

private final class R5CloudResource: TelegramCloudMediaResource {
    private let located: Bool

    init(located: Bool) {
        self.located = located
    }

    init(decoder: PostboxDecoder) {
        self.located = decoder.decodeInt32ForKey("l", orElse: 0) != 0
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.located ? 1 : 0, forKey: "l")
    }

    var id: MediaResourceId { MediaResourceId("r5-cloud") }
    var size: Int64? { nil }

    func isEqual(to: MediaResource) -> Bool {
        to.id == self.id
    }

    func apiInputLocation(fileReference: Data?) -> Api.InputFileLocation? {
        self.located ? .inputEncryptedFileLocation(.init(id: 5, accessHash: 6)) : nil
    }
}

private func r5Location(_ input: [String: Any], account: Account, engine: ScriptedEngine) throws -> Any {
    let located = input["located"] as! Bool
    let resource = R5CloudResource(located: located)
    let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 77), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [], alternativeRepresentations: [])
    let info = TelegramCloudMediaResourceFetchInfo(reference: .media(media: .savedGif(media: file), resource: resource), preferBackgroundReferenceRevalidation: false, continueInBackground: false)
    let fetch = multipartFetch(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, mediaReferenceRevalidationContext: MediaReferenceRevalidationContext(), networkStatsContext: nil, resource: resource, datacenterId: 2, size: nil, intervals: .single([(0 ..< Int64.max, .default)]), parameters: MediaResourceFetchParameters(tag: nil, info: info, location: nil, contentType: 0, isRandomAccessAllowed: true)).start()
    defer { fetch.dispose() }
    let expected = located ? "upload.getFile" : "messages.getSavedGifs"
    let requested = r5Spin { !engine.payloads(expected).isEmpty }
    return [
        "requested": requested,
        "files": engine.payloads("upload.getFile").map { Array($0) },
        "revalidations": engine.payloads("messages.getSavedGifs").count
    ] as [String: Any]
}

func observeLinkedR5Review(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let op = input["op"] as! String
    if op == "pendingDeinit" {
        return r5PendingDeinit(input)
    }
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        switch op {
        case "upload":
            output = try r5Upload(input, account: account, engine: engine, host: host)
        case "edit":
            output = try r5Edit(input, account: account, engine: engine, host: host)
        case "autoremove":
            output = try r5Autoremove(input, account: account, engine: engine, host: host)
        case "additional":
            output = try r5Additional(account: account, host: host)
        case "replyRelease":
            output = try r5ReplyRelease(input, account: account, engine: engine, host: host)
        case "location":
            output = try r5Location(input, account: account, engine: engine)
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return output
}
#endif
