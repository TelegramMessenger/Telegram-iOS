#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func messageId(_ value: Any) -> MessageId {
    let fields = value as! [Any]
    return MessageId(peerId: peerId(fields[0]), namespace: (fields.count > 2 ? fields[2] as! Int32 : Namespaces.Message.Cloud), id: fields[1] as! Int32)
}

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func action(_ value: Any) throws -> EngineFeedAction {
    let fields = value as! [String]
    switch fields[0] {
    case "forward": return .forward(EngineFeedForwardKind(rawValue: fields[1])!)
    case "openLink": return .openLink(EngineFeedLinkKind(rawValue: fields[1])!)
    case "openMedia": return .openMedia(EngineFeedMediaKind(rawValue: fields[1])!)
    case "hideChannel": return .hideChannel
    case "openChannel": return .openChannel
    case "openPost": return .openPost
    case "openInstantView": return .openInstantView
    case "expand": return .expand
    case "listView": return .listView
    default: throw CocoaError(.featureUnsupported)
    }
}

private func attribution(_ value: Any?) -> EngineFeedAttribution? {
    (value as? [Any]).map { fields in
        EngineFeedAttribution(recommendation: EngineFeedRecommendation(messageId: MessageId(peerId: PeerId(1), namespace: 0, id: 1), id: fields[0] as? Int64,
            rank: fields[1] as! Int32), role: EngineFeedRecommendationRole(rawValue: fields[2] as! String)!)
    }
}

private func wait(_ condition: () -> Bool, seconds: Double = 20.0) {
    let deadline = Date().addingTimeInterval(seconds)
    while !condition() && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
}

private func settle(_ seconds: Double) {
    wait({ false }, seconds: seconds)
}

private func outbox(_ url: URL) -> Any {
    guard let data = try? Data(contentsOf: url), let events = try? JSONDecoder().decode([PendingFeedEvent].self, from: data) else {
        return NSNull()
    }
    return events.map { event -> Any in
        [event.randomId, event.messageId, event.action, optional(event.kind), event.surface.rawValue, optional(event.recommendationId), event.rank,
         optional(event.role?.rawValue), optional(event.durationMs), event.eventTime, optional(event.held), optional(event.refusals), event.logDescription] as [Any]
    }
}

private func pending(_ fields: [String: Any]) throws -> PendingFeedEvent? {
    PendingFeedEvent(peerId: peerId(fields["peer"]!), messageId: fields["id"] as! Int32, action: try action(fields["action"]!),
        surface: EngineFeedSurface(rawValue: fields["surface"] as! String)!, attribution: attribution(fields["attribution"]),
        durationMs: fields["duration"] as? Int32, eventTime: fields["time"] as! Int32, randomId: fields["random"] as! Int64,
        held: fields["held"] as? Bool ?? false, via: fields["via"].flatMap { $0 is NSNull ? nil : messageId($0) })
}

private func media(_ kind: String) -> Media {
    var attributes: [TelegramMediaFileAttribute] = []
    switch kind {
    case "image": return TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "location": return TelegramMediaMap(latitude: 0, longitude: 0, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: nil, liveProximityNotificationRadius: nil)
    case "sticker": attributes = [.Sticker(displayText: "", packReference: nil, maskData: nil)]
    case "voice": attributes = [.Audio(isVoice: true, duration: 1, title: nil, performer: nil, waveform: nil)]
    case "round": attributes = [.Video(duration: 1, size: PixelDimensions(width: 1, height: 1), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)]
    case "gif": attributes = [.Animated]
    case "video": attributes = [.Video(duration: 1, size: PixelDimensions(width: 1, height: 1), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)]
    default: attributes = [.FileName(fileName: "a.pdf")]
    }
    return TelegramMediaFile(fileId: MediaId(namespace: 0, id: 2), partialReference: nil, resource: LocalFileMediaResource(fileId: 3), previewRepresentations: [],
        videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: 1, attributes: attributes, alternativeRepresentations: [])
}

private func channel(_ fields: [String: Any]) -> TelegramChannel {
    let info: TelegramChannelInfo = fields["group"] as? Bool == true ? .group(.init(flags: [])) : .broadcast(.init(flags: []))
    return TelegramChannel(id: peerId(fields["peer"]!), accessHash: (fields["hash"] as? Int64).map { .personal($0) }, title: "Channel", username: nil, photo: [],
        creationDate: 1, version: 1, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func scripted(_ value: Any) -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    if let fields = value as? [Any], let code = fields.first as? Int32, fields.count == 2, let text = fields[1] as? String {
        return .rpcError(code, text)
    }
    return .value(Data(value as! [UInt8]))
}

private func message(_ fields: [String: Any]) -> StoreMessage {
    let id = messageId(fields["id"]!)
    let forward = (fields["forward"] as? [String: Any]).map { forward in
        StoreMessageForwardInfo(authorId: nil, sourceId: (forward["source"]).flatMap { $0 is NSNull ? nil : peerId($0) },
            sourceMessageId: forward["message"].flatMap { $0 is NSNull ? nil : messageId($0) }, date: 1, authorSignature: nil, psaType: nil, flags: [])
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [], tags: [],
        globalTags: [], localTags: [], forwardInfo: forward, authorId: nil, text: "", attributes: [], media: [])
}

func observeLinkedFeedEvents(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    let method = "messages.reportFeedEvents"
    var requests: [[UInt8]] = []
    try host.withAccount { account, engine in
        let feed = TelegramEngine(account: account).feed
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("feed-events-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        var file = directory.appendingPathComponent("outbox.json")
        let accountFile = URL(fileURLWithPath: account.basePath).appendingPathComponent("feed-events.json")
        let clock = Atomic<Int32>(value: 100000)
        var reporter: FeedEventReporter?
        var timed: [String: EngineFeedTimedAction] = [:]
        var ids: [Any] = []
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "clock": _ = clock.swap(step[1] as! Int32)
            case "corrupt": try Data("{".utf8).write(to: file)
            case "save", "saveAccount":
                let events = try (step[1] as! [[String: Any]]).map { try pending($0)! }
                try JSONEncoder().encode(events).write(to: step[0] as! String == "save" ? file : accountFile)
            case "directory": try FileManager.default.createDirectory(at: file, withIntermediateDirectories: true)
            case "restore": try FileManager.default.removeItem(at: file)
            case "missingParent": file = directory.appendingPathComponent("absent").appendingPathComponent("outbox.json")
            case "createParent": try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            case "start":
                let network = account.network
                reporter = FeedEventReporter(file: file, batchDelay: step[1] as! Double, retryDelay: step[2] as! Double, clock: { clock.with { $0 } }, send: { events in
                    requestFeedEvents(events.map { $0.apiEvent(peer: .inputPeerSelf) }, request: { network.request($0, automaticFloodWait: false) })
                })
            case "stop": reporter = nil
            case "enqueue": reporter!.enqueue(try pending(step[1] as! [String: Any])!)
            case "release": reporter!.release(randomId: step[1] as! Int64, durationMs: step[2] as? Int32)
            case "drop": reporter!.drop(randomId: step[1] as! Int64)
            case "outbox": trace.append(outbox(file))
            case "outboxUntil", "accountOutboxUntil":
                let url = step[0] as! String == "outboxUntil" ? file : accountFile
                let count = step[1] as! Int
                wait({ (outbox(url) as? [Any])?.count == count })
                trace.append(outbox(url))
            case "accountOutbox": trace.append(outbox(accountFile))
            case "valid": trace.append(try pending(step[1] as! [String: Any]) != nil)
            case "reply": engine.enqueue(method, (step[1] as! [Any]).map(scripted))
            case "waitRequests":
                let count = step[1] as! Int
                wait({ engine.payloads(method).count >= count })
            case "settle": settle(step[1] as! Double)
            case "count": trace.append(engine.payloads(method).count)
            case "users": try host.seedUsers(step[1] as! [Int64], in: account)
            case "channels":
                let channels = (step[1] as! [[String: Any]]).map(channel)
                _ = try host.terminal(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: channels, update: { _, updated in updated })
                })
            case "messages":
                let messages = (step[1] as! [[String: Any]]).map(message)
                _ = try host.terminal(account.postbox.transaction { $0.addMessages(messages, location: .Random) })
            case "resume": feed.resumeEventReporting()
            case "report":
                let fields = step[1] as! [String: Any]
                let result = feed.reportEvent(peerId: peerId(fields["peer"]!), messageId: fields["id"] as! Int32, action: try action(fields["action"]!),
                    surface: EngineFeedSurface(rawValue: fields["surface"] as! String)!, attribution: attribution(fields["attribution"]),
                    durationMs: fields["duration"] as? Int32, eventTime: fields["time"] as! Int32, held: fields["held"] as? Bool ?? false,
                    via: fields["via"].flatMap { $0 is NSNull ? nil : messageId($0) })
                ids.append(optional(result))
            case "releaseEvent": feed.releaseEvent(id: ids[step[1] as! Int] as! Int64, durationMs: step[2] as? Int32)
            case "dropEvent": feed.dropEvent(id: ids[step[1] as! Int] as! Int64)
            case "forwarded":
                feed.reportForwardedPostEvent(messageId: messageId(step[1]), action: try action(step[2]), surface: EngineFeedSurface(rawValue: step[3] as! String)!)
                _ = try host.first(account.postbox.transaction { _ in true })
                _ = try host.first(Signal<Bool, NoError>.single(true) |> delay(0.02, queue: .mainQueue()))
            case "timed":
                let fields = step[2] as! [String: Any]
                timed[step[1] as! String] = feed.reportTimedEvent(peerId: peerId(fields["peer"]!), messageId: fields["id"] as! Int32,
                    action: try action(fields["action"]!), surface: EngineFeedSurface(rawValue: fields["surface"] as! String)!, eventTime: fields["time"] as! Int32)
                trace.append(timed[step[1] as! String] != nil)
            case "cover": timed[step[1] as! String]!.cover()
            case "uncover": timed[step[1] as! String]!.uncover()
            case "end": timed[step[1] as! String]!.end()
            case "dropTimed": timed[step[1] as! String]!.drop()
            case "offset": trace.append(feedTimeOffset(account.network))
            case "available": trace.append(newsFeedApiIsAvailable)
            case "once":
                let action = try action(step[1])
                let reported = Atomic<[String]>(value: [])
                let report = action.reportOnSuccess { value in
                    _ = reported.modify { $0 + [String(describing: value)] }
                }
                for succeeded in step[2] as! [Bool] {
                    report(succeeded)
                }
                trace.append(reported.with { $0 })
            case "mediaKinds":
                trace.append((step[1] as! [String]).map { optional(EngineFeedMediaKind(media: media($0))?.rawValue) })
            case "viewTracker":
                var reports: [Any] = []
                let tracker = ChatListViewTracker(accountId: step[1] as! Int64, report: { id, duration, time in
                    reports.append([id.peerId.id._internalGetInt64Value(), id.id, duration, time] as [Any])
                })
                let other = ChatListViewTracker(accountId: (step[1] as! Int64) + 1, report: { id, duration, _ in
                    reports.append(["other", id.id, duration] as [Any])
                })
                for update in step[2] as! [[Any]] {
                    let rows = (update[1] as? [Any]).map { Set($0.map(messageId)) }
                    (update[0] as! Int == 0 ? tracker : other).update(rows: rows, now: update[2] as! Double)
                    trace.append(reports)
                    reports = []
                }
            default: throw CocoaError(.featureUnsupported)
            }
        }
        requests = engine.payloads(method).map { Array($0) }
        trace.append(["ids": ids])
        reporter = nil
    }
    return ["trace": trace, "requests": requests]
}
#endif
