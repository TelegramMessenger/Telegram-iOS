#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private struct MsglastAttachLegacyBot: Codable {
    let peerId: Int64
    let name: String?
    let hasSettings: Bool?
}

private struct MsglastAttachLegacyBots: Codable {
    let hash: Int64
    let bots: [MsglastAttachLegacyBot]
}

private func msglastAttachFile(_ id: Int64) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: 1, attributes: [], alternativeRepresentations: [])
}

private func msglastAttachBot(_ fields: [String: Any]) -> AttachMenuBots.Bot {
    var icons: [AttachMenuBots.Bot.IconName: TelegramMediaFile] = [:]
    if let icon = fields["icon"] as? Int64 {
        icons[.default] = msglastAttachFile(icon)
    }
    return AttachMenuBots.Bot(peerId: PeerId(fields["peerId"] as! Int64), name: fields["name"] as! String, icons: icons, peerTypes: .init(rawValue: fields["peerTypes"] as! UInt32), flags: .init(rawValue: fields["flags"] as! Int32))
}

private func msglastAttachApp(_ fields: [String: Any]) -> BotApp {
    let photo = (fields["photo"] as? Int64).map { id in
        TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }
    return BotApp(id: fields["id"] as! Int64, accessHash: fields["accessHash"] as! Int64, shortName: fields["shortName"] as! String, title: fields["title"] as! String, description: fields["description"] as! String, photo: photo, document: (fields["document"] as? Int64).map(msglastAttachFile), hash: fields["hash"] as! Int64, flags: .init(rawValue: fields["flags"] as! Int32))
}

private func msglastAttachMenu(_ fields: [String: Any]) -> AttachMenuBots {
    AttachMenuBots(hash: fields["hash"] as! Int64, bots: (fields["bots"] as! [[String: Any]]).map(msglastAttachBot))
}

func observeLinkedMsglastAttach(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    switch input["op"] as! String {
    case "equality":
        return (input["pairs"] as! [[String: Any]]).map { pair -> Bool in
            let lhs = pair["lhs"] as! [String: Any]
            let rhs = pair["rhs"] as! [String: Any]
            switch pair["kind"] as! String {
            case "bot":
                return msglastAttachBot(lhs) == msglastAttachBot(rhs)
            case "menu":
                return msglastAttachMenu(lhs) == msglastAttachMenu(rhs)
            default:
                return msglastAttachApp(lhs) == msglastAttachApp(rhs)
            }
        }
    case "flags":
        return [AttachMenuBots.Bot.PeerFlags.all.rawValue, AttachMenuBots.Bot.PeerFlags.default.rawValue]
    case "apiApp":
        return (input["apps"] as! [[String: Any]]).map { fields -> Any in
            let api: Api.BotApp
            if let id = fields["id"] as? Int64 {
                api = .botApp(.init(flags: 0, id: id, accessHash: fields["accessHash"] as! Int64, shortName: fields["shortName"] as! String, title: fields["title"] as! String, description: fields["description"] as! String, photo: .photoEmpty(.init(id: fields["photo"] as! Int64)), document: (fields["document"] as? Int64).map { .documentEmpty(.init(id: $0)) }, hash: fields["hash"] as! Int64))
            } else {
                api = .botAppNotModified
            }
            guard let app = BotApp(apiBotApp: api) else {
                return NSNull()
            }
            return [app.id, app.accessHash, app.shortName, app.title, app.description, app.hash, app.flags.rawValue, app.photo?.imageId.id as Any, app.document?.fileId.id as Any]
        }
    case "legacy":
        let bots = (input["bots"] as! [[String: Any]]).map { MsglastAttachLegacyBot(peerId: $0["peerId"] as! Int64, name: $0["name"] as? String, hasSettings: $0["hasSettings"] as? Bool) }
        let entry = CodableEntry(MsglastAttachLegacyBots(hash: input["hash"] as! Int64, bots: bots))!
        let key = ValueBoxKey(length: 8)
        key.setInt64(0, value: 0)
        let entryId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.attachMenuBots, key: key)
        var result: Any = NSNull()
        try host.withAccount { account, _ in
            let cache = try host.first(account.postbox.transaction { transaction -> AttachMenuBots? in
                transaction.putItemCacheEntry(id: entryId, entry: entry)
                return transaction.retrieveItemCacheEntry(id: entryId)?.get(AttachMenuBots.self)
            })
            result = cache.map { value in
                [value.hash, value.bots.map { [$0.peerId.toInt64(), $0.name, $0.icons.count, $0.peerTypes.rawValue, $0.flags.rawValue] as [Any] }] as [Any]
            } as Any
        }
        return result
    case "managed":
        var result: [Any] = []
        try host.withAccount { account, network in
            network.enqueue("messages.getAttachMenuBots", (input["replies"] as! [Any]).map { value in
                if let error = value as? String {
                    return .error(error)
                }
                return .value(Data(value as! [UInt8]))
            })
            var values = 0
            var completed = false
            let disposable = managedSynchronizeAttachMenuBots(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, force: true).start(next: { _ in
                values += 1
            }, completed: {
                completed = true
            })
            let requested = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in !network.payloads("messages.getAttachMenuBots").isEmpty }, object: nil)
            host.wait(for: [requested], timeout: 10)
            if input["expectValue"] as! Bool {
                let delivered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in values > 0 }, object: nil)
                host.wait(for: [delivered], timeout: 10)
            } else {
                let settled = host.expectation(description: "settled")
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(700)) { settled.fulfill() }
                host.wait(for: [settled], timeout: 10)
            }
            result = [values, completed, network.payloads("messages.getAttachMenuBots").map { Array($0) }]
            disposable.dispose()
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
