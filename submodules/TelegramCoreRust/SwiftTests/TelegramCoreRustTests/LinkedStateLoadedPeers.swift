#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func loadedPeer(_ fields: [String: Any]) throws -> Peer {
    let id = PeerId((fields["id"] as! NSNumber).int64Value)
    let name = fields["name"] as! String
    let hash = (fields["hash"] as? NSNumber).map { $0.int64Value }
    switch fields["kind"] as! String {
    case "channel":
        let status: TelegramChannelParticipationStatus
        switch fields["status"] as! String {
        case "left": status = .left
        case "kicked": status = .kicked
        default: status = .member
        }
        return TelegramChannel(id: id, accessHash: hash.map { .personal($0) }, title: name, username: nil, photo: [], creationDate: 1,
            version: 1, participationStatus: status, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    case "user":
        return TelegramUser(id: id, accessHash: hash.map { .personal($0) }, firstName: name, lastName: nil, username: nil, phone: nil,
            photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 2, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func loadedPeerRow(_ peer: Peer?) -> Any {
    guard let peer else { return NSNull() }
    if let channel = peer as? TelegramChannel {
        return [channel.id.toInt64(), channel.title, channel.participationStatus == .member] as [Any]
    }
    if let user = peer as? TelegramUser {
        return [user.id.toInt64(), user.firstName ?? "", user.accessHash.map { $0.value as Any } ?? NSNull()] as [Any]
    }
    if let group = peer as? TelegramGroup {
        return [group.id.toInt64(), group.title] as [Any]
    }
    return NSNull()
}

private func loadedStore(_ peers: [Peer], account: Account, host: OfflineAccountCase) throws {
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: peers, update: { _, new in new })
    })
}

private func loadedBlock(_ spec: [String: Any]) throws -> InstantPageBlock {
    switch spec["kind"] as! String {
    case "paragraph":
        return .paragraph(.plain(spec["text"] as! String))
    case "list":
        return .list(items: try (spec["items"] as! [[String: Any]]).map(loadedItem), ordered: spec["ordered"] as! Bool)
    case "details":
        return .details(title: .plain(spec["title"] as! String), blocks: try (spec["blocks"] as! [[String: Any]]).map(loadedBlock),
            expanded: true)
    case "quote":
        return .blockQuote(blocks: try (spec["blocks"] as! [[String: Any]]).map(loadedBlock), caption: .plain(spec["title"] as! String),
            collapsed: false)
    case "cover":
        return .cover(try loadedBlock(spec["block"] as! [String: Any]))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func loadedItem(_ spec: [String: Any]) throws -> InstantPageListItem {
    let checked = (spec["checked"] as? NSNumber)?.boolValue
    switch spec["kind"] as! String {
    case "text":
        return .text(.plain(spec["text"] as! String), nil, checked)
    case "blocks":
        return .blocks(try (spec["blocks"] as! [[String: Any]]).map(loadedBlock), nil, checked)
    default:
        return .unknown
    }
}

private func loadedBlockRow(_ block: InstantPageBlock) -> Any {
    func check(_ value: Bool?) -> Any { value.map { $0 as Any } ?? NSNull() }
    switch block {
    case let .paragraph(text):
        return text.plainText
    case let .list(items, ordered):
        return ["list", ordered, items.map { item -> Any in
            switch item {
            case let .text(text, _, checked): return ["text", text.plainText, check(checked)] as [Any]
            case let .blocks(blocks, _, checked): return ["blocks", blocks.map(loadedBlockRow), check(checked)] as [Any]
            case .unknown: return "unknown"
            }
        }] as [Any]
    case let .details(title, blocks, _):
        return ["details", title.plainText, blocks.map(loadedBlockRow)] as [Any]
    case let .blockQuote(blocks, caption, _):
        return ["quote", caption.plainText, blocks.map(loadedBlockRow)] as [Any]
    case let .cover(inner):
        return ["cover", loadedBlockRow(inner)] as [Any]
    default:
        return "other"
    }
}

func observeLinkedStateLoadedPeers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        try loadedStore(try (input["peers"] as! [[String: Any]]).map(loadedPeer), account: account, host: host)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { reply in
                if let error = reply as? String { return .error(error) }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        var trace: [Any] = []
        for action in input["actions"] as! [[String: Any]] {
            switch action["op"] as! String {
            case "actualize":
                let peer = try loadedPeer(action["peer"] as! [String: Any])
                let values = Atomic<[Any]>(value: [])
                let subscription = actualizedPeer(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, peer: peer)
                    .start(next: { value in
                        _ = values.modify { $0 + [loadedPeerRow(value)] }
                    })
                func wait(_ count: Int) throws {
                    let deadline = Date().addingTimeInterval(30)
                    while values.with({ $0.count }) < count && Date() < deadline {
                        RunLoop.current.run(until: Date().addingTimeInterval(0.002))
                    }
                    for _ in 0 ..< 3 {
                        _ = try host.first(account.postbox.transaction { _ in true })
                    }
                }
                try wait((action["count"] as! NSNumber).intValue)
                if let update = action["update"] as? [String: Any] {
                    try loadedStore([try loadedPeer(update)], account: account, host: host)
                    try wait((action["count"] as! NSNumber).intValue + 1)
                }
                subscription.dispose()
                trace.append(values.with { $0 })
            case "fromMessage":
                let source = action["message"] as! [NSNumber]
                let messageId = MessageId(peerId: PeerId(source[0].int64Value), namespace: Namespaces.Message.Cloud, id: source[1].int32Value)
                let peerId = PeerId((action["peer"] as! NSNumber).int64Value)
                trace.append(loadedPeerRow(try host.first(loadedPeerFromMessage(account: account, peerId: peerId, messageId: messageId))))
            case "toggle":
                let blocks = try (action["blocks"] as! [[String: Any]]).map(loadedBlock)
                let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: true, url: "https://t.me/page", views: 5,
                    noAnimatePaths: [[0]])
                let toggled = page.togglingCheckbox(at: (action["path"] as! [NSNumber]).map { $0.intValue },
                    to: (action["value"] as! NSNumber).boolValue)
                trace.append([toggled.blocks.map(loadedBlockRow), toggled.isComplete, toggled.rtl, toggled.url, toggled.views.map { $0 as Any } ?? NSNull(),
                    toggled.noAnimatePaths.sorted { $0.lexicographicallyPrecedes($1) }, toggled == page] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["payloads"] = Dictionary(uniqueKeysWithValues: (input["methods"] as! [String]).map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return result
}
#endif
