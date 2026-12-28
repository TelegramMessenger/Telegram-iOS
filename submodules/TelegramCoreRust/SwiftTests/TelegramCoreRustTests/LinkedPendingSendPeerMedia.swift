#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias PeerMediaFields = [String: Any]

private func peerMediaHex(_ value: Any?) throws -> Data {
    guard let bytes = value as? [NSNumber] else { throw CocoaError(.fileReadCorruptFile) }
    return Data(bytes.map { $0.uint8Value })
}

private func peerMediaNumber(_ value: Any?) throws -> Int64 {
    guard let number = value as? NSNumber else { throw CocoaError(.fileReadCorruptFile) }
    return number.int64Value
}

private func peerMediaScaled(_ value: Float) -> Int {
    return Int((value * 1000.0).rounded())
}

private func peerMediaSettings(_ fields: PeerMediaFields) -> WallpaperSettings {
    return WallpaperSettings(blur: fields["blur"] as? Bool ?? false, motion: fields["motion"] as? Bool ?? false,
        colors: (fields["colors"] as? [NSNumber] ?? []).map { $0.uint32Value },
        intensity: (fields["intensity"] as? NSNumber)?.int32Value, rotation: (fields["rotation"] as? NSNumber)?.int32Value)
}

private func peerMediaImage(_ resource: TelegramMediaResource, _ settings: WallpaperSettings) -> TelegramWallpaper {
    return .image([TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 90, height: 160), resource: resource,
        progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], settings)
}

private func peerMediaWallpaper(_ fields: PeerMediaFields) throws -> TelegramWallpaper {
    if let color = fields["color"] as? NSNumber {
        return .color(color.uint32Value)
    }
    if let emoticon = fields["emoticon"] as? String {
        return .emoticon(emoticon)
    }
    if let local = fields["local"] as? NSNumber {
        return peerMediaImage(LocalFileMediaResource(fileId: local.int64Value), peerMediaSettings(fields))
    }
    if let reference = fields["reference"] as? NSNumber {
        return peerMediaImage(LocalFileReferenceMediaResource(localFilePath: "/nonexistent", randomId: reference.int64Value), peerMediaSettings(fields))
    }
    if fields["empty"] != nil {
        return .image([], peerMediaSettings(fields))
    }
    if let colors = fields["gradient"] as? [NSNumber] {
        return .gradient(TelegramWallpaper.Gradient(id: (fields["id"] as? NSNumber)?.int64Value, colors: colors.map { $0.uint32Value }, settings: peerMediaSettings(fields)))
    }
    if fields["builtin"] != nil {
        return .builtin(peerMediaSettings(fields))
    }
    throw CocoaError(.coderInvalidValue)
}

private func peerMediaData(_ resource: MediaResource, _ postbox: Postbox) -> Any {
    guard let path = postbox.mediaBox.completedResourcePath(resource), let data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
        return NSNull()
    }
    return data.map { Int($0) }
}

private func peerMediaSnapshot(_ wallpaper: TelegramWallpaper, _ postbox: Postbox) -> Any {
    switch wallpaper {
    case let .color(color):
        return ["color", color] as [Any]
    case let .emoticon(emoticon):
        return ["emoticon", emoticon] as [Any]
    case let .gradient(gradient):
        return ["gradient", gradient.id as Any? ?? NSNull(), gradient.colors] as [Any]
    case .builtin:
        return ["builtin"] as [Any]
    case let .image(representations, _):
        return ["image", representations.count] as [Any]
    case let .file(file):
        return ["file", file.slug, file.id, file.accessHash, peerMediaData(file.file.resource, postbox),
            file.file.previewRepresentations.map { peerMediaData($0.resource, postbox) }] as [Any]
    }
}

private func peerMediaId(_ id: MessageId?) -> Any {
    guard let id = id else { return NSNull() }
    return [id.namespace, id.id] as [Any]
}

private func peerMediaMessage(_ message: Message?, seededTimestamp: Int32, postbox: Postbox) -> Any {
    guard let message = message else { return NSNull() }
    let timestamp: Any = message.timestamp > 1_700_000_000 && message.timestamp < seededTimestamp ? "clock" : message.timestamp
    let media: [Any] = message.media.map { media -> Any in
        if let action = media as? TelegramMediaAction, case let .setChatWallpaper(wallpaper, forBoth) = action.action {
            return ["wallpaper", forBoth, peerMediaSnapshot(wallpaper, postbox)] as [Any]
        }
        return String(describing: type(of: media))
    }
    let outgoing = message.attributes.compactMap { $0 as? OutgoingMessageInfoAttribute }.first
    return [
        "timestamp": timestamp,
        "author": message.author?.id.toInt64() as Any? ?? NSNull(),
        "flags": message.flags.rawValue,
        "unique": message.globallyUniqueId != nil,
        "outgoing": outgoing.map { [$0.uniqueId == message.globallyUniqueId, $0.acknowledged] as [Any] } as Any? ?? NSNull(),
        "media": media
    ] as PeerMediaFields
}

private func peerMediaWait(_ condition: () -> Bool) throws {
    let deadline = Date(timeIntervalSinceNow: 25.0)
    while !condition() {
        if Date() > deadline { throw CocoaError(.executableRuntimeMismatch) }
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private func peerMediaSecretChat(_ id: Int64, _ regular: Int64) -> TelegramSecretChat {
    return TelegramSecretChat(id: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(id)), creationDate: 100,
        regularPeerId: PeerId(regular), accessHash: id + 5000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
}

private func peerMediaSeed(_ input: PeerMediaFields, account: Account, host: OfflineAccountCase) throws {
    try host.seedUsers((input["users"] as? [NSNumber] ?? []).map { $0.int64Value }, in: account)
    let strangers = (input["strangers"] as? [NSNumber] ?? []).map { id -> Peer in
        TelegramUser(id: PeerId(id.int64Value), accessHash: nil, firstName: "Stranger", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    let secrets = (input["secrets"] as? [[NSNumber]] ?? []).map { peerMediaSecretChat($0[0].int64Value, $0[1].int64Value) as Peer }
    let cached = (input["cached"] as? [NSNumber] ?? []).map { PeerId($0.int64Value) }
    let messages = (input["seed"] as? [[NSNumber]] ?? []).map { row -> StoreMessage in
        StoreMessage(id: MessageId(peerId: PeerId(row[0].int64Value), namespace: Namespaces.Message.Cloud, id: row[1].int32Value), customStableId: nil,
            globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: row[2].int32Value, flags: [.Incoming], tags: [], globalTags: [],
            localTags: [], forwardInfo: nil, authorId: PeerId(row[0].int64Value), text: "seed", attributes: [], media: [])
    }
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: strangers + secrets, update: { _, updated in updated })
        for id in cached {
            transaction.updatePeerCachedData(peerIds: [id], update: { _, _ in CachedUserData() })
        }
        let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
    })
}

func observeLinkedPendingSendPeerMedia(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: PeerMediaFields = [:]
    try host.withAccount { account, network in
        try peerMediaSeed(input, account: account, host: host)
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            network.enqueue(method, try replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(try peerMediaHex(value))
            })
        }
        for (method, spec) in input["held"] as? [String: PeerMediaFields] ?? [:] {
            let delay = Int(try peerMediaNumber(spec["ms"]))
            let reply = try peerMediaHex(spec["reply"])
            network.route(method) { _ in .after(DispatchGroup(), delay: .milliseconds(delay), reply) }
        }
        let manager: PendingPeerMediaUploadManager = account.pendingPeerMediaUploadManager
        let states = Atomic<[Any]>(value: [])
        let items = Atomic<[Int64: Bool]>(value: [:])
        let disposables = DisposableSet()
        defer { disposables.dispose() }
        let postbox = account.postbox
        disposables.add(manager.uploadingPeerMedia.start(next: { value in
            let rows: [Any] = value.keys.sorted(by: { $0.toInt64() < $1.toInt64() }).map { peerId -> Any in
                let item = value[peerId]!
                var summary: [Any] = [peerId.toInt64()]
                switch item.content {
                case let .wallpaper(wallpaper, forBoth):
                    summary.append(peerMediaSnapshot(wallpaper, postbox))
                    summary.append(forBoth)
                }
                summary.append(peerMediaId(item.messageId))
                summary.append(peerMediaScaled(item.progress))
                return summary
            }
            _ = items.swap(Dictionary(uniqueKeysWithValues: value.map { ($0.key.toInt64(), $0.value.messageId != nil) }))
            _ = states.modify { $0 + [rows] }
        }))
        var progress: [Atomic<[Any]>] = []
        var events: [Atomic<Int>] = []
        for watch in input["watch"] as? [[NSNumber]] ?? [] {
            let peerId = PeerId(watch[0].int64Value)
            let values = Atomic<[Any]>(value: [])
            let count = Atomic<Int>(value: 0)
            progress.append(values)
            events.append(count)
            disposables.add(manager.uploadProgress(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: watch[1].int32Value)).start(next: { value in
                _ = values.modify { $0 + [value.map { peerMediaScaled($0) } as Any? ?? NSNull()] }
            }))
            disposables.add(manager.sentMessageEvents(peerId: peerId).start(next: { _ in
                _ = count.modify { $0 + 1 }
            }))
        }
        let seededTimestamp = Int32(truncatingIfNeeded: (input["seed"] as? [[NSNumber]])?.map { $0[2].int64Value }.max() ?? Int64(Int32.max))
        var trace: [Any] = []
        for row in input["actions"] as! [PeerMediaFields] {
            let peerId = (row["peer"] as? NSNumber).map { PeerId($0.int64Value) }
            switch row["op"] as! String {
            case "resource":
                let resource = LocalFileMediaResource(fileId: try peerMediaNumber(row["local"]))
                postbox.mediaBox.storeResourceData(resource.id, data: try peerMediaHex(row["bytes"]), synchronous: true)
            case "add":
                manager.add(peerId: peerId!, content: .wallpaper(wallpaper: try peerMediaWallpaper(row["wallpaper"] as! PeerMediaFields), forBoth: row["both"] as? Bool ?? false))
            case "cancel":
                manager.cancel(peerId: peerId!)
            case "block":
                let interval = Double(try peerMediaNumber(row["ms"])) / 1000.0
                disposables.add(postbox.transaction({ _ in Thread.sleep(forTimeInterval: interval) }).start())
            case "started":
                try peerMediaWait { items.with { $0[peerId!.toInt64()] == true } }
            case "settled":
                let delivered = Atomic(value: false)
                disposables.add(manager.uploadingPeerMedia.start(next: { _ in _ = delivered.swap(true) }))
                try peerMediaWait { delivered.with { $0 } }
            case "states":
                let count = Int(try peerMediaNumber(row["count"]))
                try peerMediaWait { states.with { $0.count } >= count }
            case "finished":
                try peerMediaWait { items.with { $0[peerId!.toInt64()] == nil } }
            case "requested":
                let method = row["method"] as! String
                let count = Int(try peerMediaNumber(row["count"]))
                try peerMediaWait { network.payloads(method).count >= count }
            case "sleep":
                Thread.sleep(forTimeInterval: Double(try peerMediaNumber(row["ms"])) / 1000.0)
            case "delete":
                let id = MessageId(peerId: peerId!, namespace: Namespaces.Message.Local, id: Int32(try peerMediaNumber(row["id"])))
                _ = try host.first(postbox.transaction { $0.deleteMessages([id], forEachMedia: nil) })
            case "messages":
                let ids = (row["ids"] as! [[NSNumber]]).map { MessageId(peerId: peerId!, namespace: $0[0].int32Value, id: $0[1].int32Value) }
                trace.append(try host.first(postbox.transaction { transaction in
                    ids.map { peerMediaMessage(transaction.getMessage($0), seededTimestamp: seededTimestamp, postbox: postbox) }
                }))
            case "cached":
                trace.append(try host.first(postbox.transaction { transaction -> Any in
                    guard let data = transaction.getPeerCachedData(peerId: peerId!) as? CachedUserData, let wallpaper = data.wallpaper else {
                        return NSNull()
                    }
                    return peerMediaSnapshot(wallpaper, postbox)
                }))
            default:
                throw CocoaError(.coderInvalidValue)
            }
        }
        var requests: [String: [[Int]]] = [:]
        for method in input["record"] as? [String] ?? [] {
            requests[method] = network.payloads(method).map { $0.map { Int($0) } }
        }
        result = [
            "trace": trace,
            "states": states.with { $0 },
            "progress": progress.map { $0.with { $0 } },
            "events": events.map { $0.with { $0 } },
            "requests": requests
        ]
    }
    return result
}
#endif
