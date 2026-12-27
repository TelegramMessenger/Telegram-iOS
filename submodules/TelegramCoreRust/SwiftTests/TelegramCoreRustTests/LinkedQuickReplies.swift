#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias QuickFields = [String: Any]

private func quickValue<T: Decodable>(_ fields: QuickFields, _ type: T.Type) throws -> T? {
    guard let value = fields["value"] as? QuickFields else { return nil }
    return try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
}

private func quickJSON<T: Encodable>(_ value: T?) throws -> Any {
    guard let value else { return NSNull() }
    return try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
}

private func quickChannel(_ value: QuickFields) -> TelegramChannel {
    TelegramChannel(id: PeerId(value["id"] as! Int64), accessHash: (value["hash"] as? Int64).map { .genericPublic($0) },
        title: value["title"] as! String, username: nil, photo: [], creationDate: value["date"] as! Int32,
        version: value["version"] as! Int32, participationStatus: .member, info: .broadcast(.init(flags: [])),
        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
        usernames: [], storiesHidden: false, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func quickIntro(_ fields: QuickFields) -> TelegramBusinessIntro {
    let sticker = (fields["file"] as? QuickFields).map { row -> TelegramMediaFile in
        let id = MediaId(namespace: row["namespace"] as! Int32, id: row["id"] as! Int64)
        let name = row["name"] as! String
        let size = row["size"] as! Int64
        let resource = CloudDocumentMediaResource(datacenterId: row["dc"] as! Int, fileId: id.id,
            accessHash: row["hash"] as! Int64, size: size, fileReference: (row["reference"] as? [UInt8]).map { Data($0) }, fileName: name)
        return TelegramMediaFile(fileId: id, partialReference: nil, resource: resource, previewRepresentations: [],
            videoThumbnails: [], immediateThumbnailData: nil, mimeType: row["mime"] as! String, size: size,
            attributes: [.FileName(fileName: name)], alternativeRepresentations: [])
    }
    return TelegramBusinessIntro(title: fields["title"] as! String, text: fields["text"] as! String, stickerFile: sticker)
}

private func quickCache(_ data: CachedUserData?, field: String) throws -> Any {
    guard let data else { return NSNull() }
    switch field {
    case "greeting": return try quickJSON(data.greetingMessage)
    case "away": return try quickJSON(data.awayMessage)
    case "bot": return try quickJSON(data.connectedBot)
    case "personal": return try quickJSON(data.personalChannel)
    case "intro":
        switch data.businessIntro {
        case .unknown: return ["unknown"]
        case .known(nil): return ["known", NSNull()] as [Any]
        case let .known(.some(intro)):
            let file = intro.stickerFile.map { file -> [Any] in
                let resource = file.resource as? CloudDocumentMediaResource
                return [file.fileId.namespace, file.fileId.id, resource?.accessHash as Any,
                    resource?.fileReference.map { Array($0) } as Any, file.mimeType, file.size as Any]
            }
            return ["known", intro.title, intro.text, file as Any] as [Any]
        }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedQuickReplies(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: QuickFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(input["users"] as! [Int64], in: account)
        let scripts = input["replies"] as! [String: [Any]]
        for (method, values) in scripts {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var sent: [String: ValuePromise<Int>] = [:]
        let routes = input["routes"] as! [String: [UInt8]]
        for (method, bytes) in routes {
            let count = Atomic<Int>(value: 0)
            let received = ValuePromise<Int>(0)
            sent[method] = received
            engine.route(method) { _ in
                received.set(count.modify { $0 + 1 })
                return .value(Data(bytes))
            }
        }
        var trace: [Any] = []
        for action in input["actions"] as! [QuickFields] {
            switch action["op"] as! String {
            case "seed":
                let shortcuts = (action["rows"] as! [QuickFields]).map { QuickReplyMessageShortcut(id: $0["id"] as! Int32, shortcut: $0["name"] as! String) }
                _ = try host.first(account.postbox.transaction { tx in
                    tx.setPreferencesEntry(key: PreferencesKeys.shortcutMessages(), value: PreferencesEntry(QuickReplyMessageShortcutsState(shortcuts: shortcuts)))
                })
            case "channels":
                let channels = (action["rows"] as! [QuickFields]).map(quickChannel)
                _ = try host.first(account.postbox.transaction { tx in
                    updatePeersCustom(transaction: tx, peers: channels, update: { _, updated in updated })
                })
            case "shortcuts":
                let state = try host.first(_internal_quickReplyMessageShortcutsState(account: account))
                trace.append(state?.shortcuts.map { [$0.id, $0.shortcut] as [Any] } as Any)
            case "list":
                let list = try host.first(_internal_shortcutMessageList(account: account, onlyRemote: action["remote"] as! Bool))
                let rows = list.items.map { [$0.id as Any, $0.shortcut, $0.topMessage.id.id, $0.topMessage.text, $0.totalCount] as [Any] }
                trace.append([list.isLoading, rows] as [Any])
            case "messages":
                let ids = (action["ids"] as! [Int32]).map { MessageId(peerId: account.peerId, namespace: action["namespace"] as! Int32, id: $0) }
                trace.append(try host.first(account.postbox.transaction { tx in
                    ids.map { id in tx.getMessage(id).map { [$0.text, $0.threadId as Any] as [Any] } as Any }
                }))
            case "refresh":
                trace.append(try host.terminal(_internal_keepShortcutMessagesUpdated(account: account)))
            case "edit":
                trace.append(try host.terminal(_internal_editMessageShortcut(account: account, id: action["id"] as! Int32, shortcut: action["name"] as! String)))
            case "reorder":
                let callbacks = Atomic<Int>(value: 0)
                let completed = try host.terminal(_internal_reorderMessageShortcuts(account: account, ids: action["ids"] as! [Int32], localCompletion: {
                    _ = callbacks.modify { $0 + 1 }
                }))
                trace.append([completed, callbacks.with { $0 }] as [Any])
            case "delete":
                trace.append(try host.terminal(_internal_deleteMessageShortcuts(account: account, ids: action["ids"] as! [Int32])))
            case "wait":
                let count = action["count"] as! Int
                trace.append(try host.first(sent[action["method"] as! String]!.get() |> filter { $0 >= count }))
            case "send":
                trace.append(try host.terminal(_internal_sendMessageShortcut(account: account, peerId: PeerId(action["peer"] as! Int64), id: action["id"] as! Int32)))
            case "cache":
                let data = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: account.peerId) as? CachedUserData })
                trace.append(try quickCache(data, field: action["field"] as! String))
            case "greeting":
                trace.append(try host.terminal(_internal_updateBusinessGreetingMessage(account: account, greetingMessage: quickValue(action, TelegramBusinessGreetingMessage.self))))
            case "away":
                trace.append(try host.terminal(_internal_updateBusinessAwayMessage(account: account, awayMessage: quickValue(action, TelegramBusinessAwayMessage.self))))
            case "intro":
                trace.append(try host.terminal(_internal_updateBusinessIntro(account: account, intro: (action["value"] as? QuickFields).map(quickIntro))))
            case "personal":
                trace.append(try host.terminal(_internal_updatePersonalChannel(account: account, personalChannel: quickValue(action, TelegramPersonalChannel.self))))
            case "bot":
                trace.append(try host.terminal(_internal_setAccountConnectedBot(account: account, bot: quickValue(action, TelegramAccountConnectedBot.self))))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: Set(scripts.keys).union(routes.keys).map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif
