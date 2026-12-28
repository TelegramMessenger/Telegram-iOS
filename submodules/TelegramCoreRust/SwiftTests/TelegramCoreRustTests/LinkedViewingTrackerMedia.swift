#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ReelFields = [String: Any]

private func reelRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func reelField<T>(_ input: ReelFields, _ key: String) throws -> T {
    try reelRequire(input[key] as? T)
}

private func reelNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func reelId(_ input: ReelFields) throws -> MessageId {
    MessageId(peerId: PeerId(try reelField(input, "peer") as Int64),
        namespace: input["namespace"] as? Int32 ?? Namespaces.Message.Cloud, id: try reelField(input, "id"))
}

private func reelIds(_ input: ReelFields) throws -> Set<MessageId> {
    let ids: [ReelFields] = try reelField(input, "ids")
    return Set(try ids.map(reelId))
}

private func reelStory(_ input: ReelFields) throws -> StoryId {
    StoryId(peerId: PeerId(try reelField(input, "peer") as Int64), id: try reelField(input, "story"))
}

private func reelFile(_ input: ReelFields) throws -> TelegramMediaFile {
    let id: Int64 = try reelField(input, "file")
    let set: Int64? = input["set"] as? Int64
    var attributes: [TelegramMediaFileAttribute] = [.FileName(fileName: "a.tgs")]
    if let set {
        attributes.append(.Sticker(displayText: "s", packReference: .id(id: set, accessHash: set + 1), maskData: nil))
    } else if input["named"] as? Bool == true {
        attributes.append(.Sticker(displayText: "s", packReference: .name("pack"), maskData: nil))
    }
    return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil,
        resource: CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 1, size: 1, fileReference: nil, fileName: "a.tgs"),
        previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker",
        size: 1, attributes: attributes, alternativeRepresentations: [])
}

private func reelMedia(_ input: ReelFields, now: Int32) throws -> Media {
    let kind: String = try reelField(input, "kind")
    switch kind {
    case "pending":
        let local: Bool = try reelField(input, "local")
        return TelegramMediaWebpage(webpageId: MediaId(namespace: local ? Namespaces.Media.LocalWebpage : Namespaces.Media.CloudWebpage,
            id: try reelField(input, "page")), content: .Pending(0, input["url"] as? String))
    case "storyPage":
        let story = try reelStory(input)
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: try reelField(input, "page")),
            content: .Loaded(TelegramMediaWebpageLoadedContent(url: "u", displayUrl: "u", hash: 0, type: nil, websiteName: nil,
                title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil,
                isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil,
                story: TelegramMediaStory(storyId: story, isMention: false), attributes: [], instantPage: nil)))
    case "poll":
        let timeout = input["timeout"] as? Int32
        let closed: Bool = input["closed"] as? Bool ?? false
        let cloud: Bool = input["local"] as? Bool != true
        return TelegramMediaPoll(pollId: MediaId(namespace: cloud ? Namespaces.Media.CloudPoll : Namespaces.Media.LocalPoll,
            id: try reelField(input, "poll")), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q",
            textEntities: [], options: [], correctAnswers: nil,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil,
                canViewStats: false),
            isClosed: closed, deadlineTimeout: timeout, deadlineDate: nil, pollHash: input["hash"] as? Int64 ?? 0)
    case "story": return TelegramMediaStory(storyId: try reelStory(input), isMention: false)
    case "conference":
        return TelegramMediaAction(action: .conferenceCall(.init(callId: try reelField(input, "call"), duration: input["duration"] as? Int32,
            flags: [], otherParticipants: [])))
    case "sticker": return try reelFile(input)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func reelStored(_ input: ReelFields, now: Int32) throws -> StoreMessage {
    let id = try reelId(input)
    let age = input["age"] as? Int32 ?? 1000
    let media = try (input["media"] as? [ReelFields] ?? []).map { try reelMedia($0, now: now) }
    var attributes: [MessageAttribute] = []
    if let story = input["replyStory"] as? ReelFields {
        attributes.append(ReplyStoryAttribute(storyId: try reelStory(story)))
    }
    let forward = (input["forwardedAge"] as? Int32).map { age in
        StoreMessageForwardInfo(authorId: nil, sourceId: nil, sourceMessageId: nil, date: now - age, authorSignature: "a", psaType: nil, flags: [])
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: input["thread"] as? Int64,
        timestamp: input["date"] as? Int32 ?? now - age, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: nil, text: "m",
        attributes: attributes, media: media)
}

private func reelDescribe(_ media: Media) -> Any {
    if let page = media as? TelegramMediaWebpage {
        switch page.content {
        case let .Pending(_, url): return ["pending", page.webpageId.id, reelNull(url)] as [Any]
        case let .Loaded(content): return ["page", page.webpageId.id, content.url] as [Any]
        }
    }
    if let file = media as? TelegramMediaFile {
        return ["file", file.fileId.id, reelNull(file.size)] as [Any]
    }
    if let action = media as? TelegramMediaAction, case let .conferenceCall(call) = action.action {
        return ["conference", call.callId, reelNull(call.duration)] as [Any]
    }
    return ["other"]
}

private func reelWait(_ seconds: Double, _ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        if ready() { return true }
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

func observeLinkedViewingTrackerMedia(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [ReelFields] = try reelField(input, "steps")
    let replies: [String: [Any]] = try reelField(input, "replies")
    let methods: [String] = try reelField(input, "methods")
    var result: ReelFields = [:]
    try host.withAccount { account, engine in
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try reelRequire(value as? [UInt8])))
            })
        }
        let tracker = try reelRequire(account.viewTracker)
        var views: [String: Disposable] = [:]
        defer {
            for view in views.values {
                view.dispose()
            }
        }
        let now = Int32(Date().timeIntervalSince1970)
        let transaction: (@escaping (Transaction) throws -> Any) throws -> Any = { body in
            let wrapped: Signal<Result<Any, Error>, NoError> = account.postbox.transaction { transaction in
                Result { try body(transaction) }
            }
            return try host.first(wrapped).get()
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try reelField(step, "op")
            switch operation {
            case "peers":
                let users: [Int64] = try reelField(step, "users")
                let channels: [Int64] = step["channels"] as? [Int64] ?? []
                let peers = users.map { host.fixtureUser($0) as Peer } + channels.map { id -> Peer in
                    TelegramChannel(id: PeerId(id), accessHash: .personal(77), title: "C", username: nil, photo: [], creationDate: 1,
                        version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
                        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
                        linkedMonoforumId: nil)
                }
                return try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                    for id in channels {
                        transaction.updatePeerChatListInclusion(PeerId(id), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                    }
                    return NSNull()
                }
            case "seed":
                let rows: [ReelFields] = try reelField(step, "messages")
                let messages = try rows.map { try reelStored($0, now: now) }
                return try transaction { transaction in
                    _ = transaction.addMessages(messages, location: .InOrder)
                    for id in messages.compactMap({ message -> MessageId? in
                        guard case let .Id(id) = message.id else { return nil }
                        return id
                    }) where id.namespace == Namespaces.Message.Cloud {
                        transaction.closeHistoryRange(peerId: id.peerId, threadId: nil, namespace: id.namespace, space: .everywhere,
                            range: 1 ... Int32.max - 1)
                    }
                    return NSNull()
                }
            case "row":
                let id = try reelId(step)
                let expected = step["until"] as? [Any]
                var media: [Any] = []
                var failure: Error?
                _ = reelWait(25) {
                    do {
                        media = try reelRequire(transaction { transaction in
                            reelNull(transaction.getMessage(id).map { $0.media.map(reelDescribe) })
                        } as? [Any])
                    } catch {
                        failure = error
                        return true
                    }
                    return expected.map { NSArray(array: media).isEqual(to: $0) } ?? true
                }
                if let failure { throw failure }
                return media
            case "open":
                let name: String = try reelField(step, "name")
                let kind: String = try reelField(step, "view")
                let loaded = Atomic<Bool>(value: false)
                let signal: Signal<(MessageHistoryView, ViewUpdateType, InitialMessageHistoryData?), NoError>
                switch kind {
                case "history":
                    let location = ChatLocationInput.peer(peerId: PeerId(try reelField(step, "peer") as Int64), threadId: nil)
                    signal = tracker.aroundMessageHistoryViewForLocation(location, index: .upperBound, anchorIndex: .upperBound, count: 40,
                        trackHoles: false, fixedCombinedReadStates: nil)
                case "scheduled":
                    let location = ChatLocationInput.peer(peerId: PeerId(try reelField(step, "peer") as Int64), threadId: nil)
                    signal = tracker.scheduledMessagesViewForLocation(location)
                case "quick":
                    signal = tracker.quickReplyMessagesViewForLocation(quickReplyId: try reelField(step, "shortcut"))
                default:
                    throw CocoaError(.featureUnsupported)
                }
                views[name] = signal.start(next: { view in
                    if !view.0.entries.isEmpty {
                        _ = loaded.swap(true)
                    }
                })
                return reelWait(25) { loaded.with { $0 } }
            case "close":
                views.removeValue(forKey: try reelField(step, "name"))?.dispose()
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                return NSNull()
            case "await":
                let method: String = try reelField(step, "method")
                let count: Int = try reelField(step, "count")
                return reelWait(25) { engine.payloads(method).count >= count }
            case "idle":
                let method: String = try reelField(step, "method")
                RunLoop.current.run(until: Date().addingTimeInterval(try reelField(step, "seconds")))
                return engine.payloads(method).count
            case "stickers":
                tracker.refreshSecretMediaMediaForMessageIds(messageIds: try reelIds(step))
                return NSNull()
            case "stories":
                tracker.refreshStoriesForMessageIds(messageIds: try reelIds(step))
                return NSNull()
            case "calls":
                tracker.refreshInlineGroupCallsForMessageIds(messageIds: try reelIds(step))
                return NSNull()
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) } as Any) })
    }
    return result
}
#endif
