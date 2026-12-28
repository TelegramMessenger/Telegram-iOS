#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msglastEphemeralId(_ raw: Any?) -> MessageId {
    let parts = raw as! [Int64]
    return MessageId(peerId: PeerId(parts[0]), namespace: Int32(parts[1]), id: Int32(parts[2]))
}

private func msglastEphemeralPage(_ spec: [String: Any], account: Account) -> RichTextMessageAttribute {
    let local = spec["local"] as! Bool
    let id = spec["id"] as! Int64
    let imageId = MediaId(namespace: local ? Namespaces.Media.LocalImage : Namespaces.Media.CloudImage, id: id)
    let resource = LocalFileMediaResource(fileId: id, size: 4)
    account.postbox.mediaBox.storeResourceData(resource.id, data: Data([1, 2, 3, 4]), synchronous: true)
    let representation = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 20), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
    let reference: TelegramMediaImageReference? = local ? nil : .cloud(imageId: id, accessHash: id + 1, fileReference: Data([9, 8]))
    let image = TelegramMediaImage(imageId: imageId, representations: [representation], immediateThumbnailData: nil, reference: reference, partialReference: nil, flags: [])
    let block = InstantPageBlock.image(id: imageId, caption: InstantPageCaption(text: .empty, credit: .empty), url: nil, webpageId: nil, spoiler: false)
    let page = InstantPage(blocks: [block], rawMedia: [imageId: image], isComplete: true, rtl: false, url: "", views: nil)
    return RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
}

private func msglastEphemeralRow(_ row: [String: Any], account: Account) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    if let marker = row["marker"] as? [String: Any] {
        attributes.append(EphemeralOutgoingMessageAttribute(botPeerId: PeerId(marker["bot"] as! Int64), randomId: marker["random"] as! Int64, state: .init(rawValue: marker["state"] as! Int32)!, isWelcomeTemplate: marker["welcome"] as! Bool))
    }
    if let page = row["page"] as? [String: Any] {
        attributes.append(msglastEphemeralPage(page, account: account))
    }
    return StoreMessage(id: msglastEphemeralId(row["id"]), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(1000), text: "Draft", attributes: attributes, media: [])
}

private func msglastEphemeralMessage(_ message: Message?) -> Any {
    guard let message else {
        return NSNull()
    }
    let outgoing = message.attributes.compactMap { $0 as? EphemeralOutgoingMessageAttribute }.first
    return [message.text, outgoing.map { Int($0.state.rawValue) } as Any, message.flags.contains(.Failed), message.flags.contains(.Sending)] as [Any]
}

func observeLinkedMsglastEphemeral(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    var counts: [String: Int] = [:]
    try host.withAccount { account, network in
        try host.seedUsers([41, 42, 1000], in: account)
        let group = PeerId(input["group"] as! Int64)
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [TelegramGroup(id: group, title: "Welcome", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [group]) { _, _ in CachedGroupData() }
            transaction.updatePeerCachedData(peerIds: [PeerId(41)]) { _, _ in CachedUserData().withUpdatedAbout("Kept") }
        })
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            network.enqueue(method, values.map { value in
                if let error = value as? String {
                    return .error(error)
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        let messages = TelegramEngine(account: account).messages
        for action in input["actions"] as! [[String: Any]] {
            switch action["op"] as! String {
            case "insert":
                let rows = (action["rows"] as! [[String: Any]]).map { msglastEphemeralRow($0, account: account) }
                _ = try host.first(account.postbox.transaction { transaction in
                    _ = transaction.addMessages(rows, location: .Random)
                })
            case "indexed":
                let peerIds = (action["peers"] as! [Int64]).map { PeerId($0) }
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setPreferencesEntry(key: PreferencesKeys.pendingEphemeralSendPeers, value: PreferencesEntry(PendingEphemeralSendPeers(peerIds: peerIds.map { $0.toInt64() })))
                })
            case "read":
                trace.append(msglastEphemeralMessage(try host.first(account.postbox.transaction { $0.getMessage(msglastEphemeralId(action["id"])) })))
            case "retry":
                let result = try host.first(messages.retryEphemeralOutgoingMessage(messageId: msglastEphemeralId(action["id"])))
                trace.append(result.map { [$0.peerId.toInt64(), Int64($0.namespace), Int64($0.id)] } as Any)
            case "retryDeleting":
                let id = msglastEphemeralId(action["id"])
                let method = action["method"] as! String
                let gate = DispatchGroup()
                gate.enter()
                network.enqueue(method, [.after(gate, delay: .milliseconds(0), Data(action["reply"] as! [UInt8]))])
                let finished = host.expectation(description: "held ephemeral send")
                var result: MessageId?
                let disposable = messages.retryEphemeralOutgoingMessage(messageId: id).start(next: { result = $0 }, completed: { finished.fulfill() })
                let requested = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !network.payloads(method).isEmpty }, object: nil)
                host.wait(for: [requested], timeout: 10)
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.deleteMessages([id], forEachMedia: nil)
                })
                gate.leave()
                host.wait(for: [finished], timeout: 10)
                disposable.dispose()
                trace.append(result.map { [$0.peerId.toInt64(), Int64($0.namespace), Int64($0.id)] } as Any)
            case "sweep":
                trace.append(try host.terminal(_internal_failStaleEphemeralOutgoingMessages(postbox: account.postbox)))
            case "refresh":
                trace.append(try host.terminal(messages.refreshWelcomeMessages(peerId: PeerId(action["peer"] as! Int64))))
            case "about":
                let data = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: PeerId(action["peer"] as! Int64)) })
                trace.append((data as? CachedUserData)?.about as Any)
            case "welcomeFlag":
                let data = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: group) })
                trace.append((data as? CachedGroupData)?.flags.contains(.hasWelcomeMessages) as Any)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            counts[method] = network.payloads(method).count
            payloads[method] = network.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "rpc": payloads, "counts": counts]
}
#endif
