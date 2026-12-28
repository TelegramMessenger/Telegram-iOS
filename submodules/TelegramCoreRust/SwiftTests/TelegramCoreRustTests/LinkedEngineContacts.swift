#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func ordered(_ ids: [PeerId]) -> [[Int64]] {
    ids.map(key).sorted { $0.lexicographicallyPrecedes($1) }
}

private func user(_ a: [Any]) -> Peer {
    let fields = a[2] as! Fields
    let id = peerId(a[1])
    return TelegramUser(id: id, accessHash: (fields["hash"] as? NSNumber).map { .personal($0.int64Value) }, firstName: fields["name"] as? String, lastName: nil, username: nil,
        phone: fields["phone"] as? String, photo: [], botInfo: (fields["bot"] as? Bool ?? false) ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil,
        restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func channel(_ id: PeerId, title: String, broadcast: Bool) -> Peer {
    TelegramChannel(id: id, accessHash: .personal(1), title: title, username: nil, photo: [], creationDate: 1, version: 1,
        participationStatus: .member, info: broadcast ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: [],
        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
        nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func number(_ value: Any) -> DeviceContactNormalizedPhoneNumber {
    DeviceContactNormalizedPhoneNumber(rawValue: value as! String)
}

private func state(_ ids: [PeerId], transaction: Transaction) -> Any {
    let contacts = ordered(Array(transaction.getContactPeerIds()))
    let peers = ids.map { id -> Any in
        let user = transaction.getPeer(id) as? TelegramUser
        let note = (transaction.getPeerCachedData(peerId: id) as? CachedUserData)?.note
        return [opt(user?.firstName), opt(note.map { [$0.text, $0.entities.map { [$0.range.lowerBound, $0.range.upperBound] }] as [Any] })] as [Any]
    }
    return [contacts, peers] as [Any]
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        _ = try host.terminal(account.postbox.transaction(body))
        return NSNull()
    }
    let contacts = engine.contacts
    let bold: (String) -> [MessageTextEntity] = { $0.isEmpty ? [] : [MessageTextEntity(range: 0 ..< 2, type: .Bold)] }
    switch a[0] as! String {
    case "user":
        return try write { updatePeersCustom(transaction: $0, peers: [user(a)], update: { _, updated in updated }) }
    case "channel":
        return try write { updatePeersCustom(transaction: $0, peers: [channel(peerId(a[1]), title: a[2] as! String, broadcast: a[3] as! Bool)], update: { _, updated in updated }) }
    case "group":
        let group = TelegramGroup(id: peerId(a[1]), title: a[2] as! String, photo: [], participantCount: 1, role: .member, membership: .Member, flags: [],
            defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        return try write { updatePeersCustom(transaction: $0, peers: [group], update: { _, updated in updated }) }
    case "chatList":
        let ids = (a[1] as! [Any]).map { peerId($0) }
        return try write { transaction in
            for (index, id) in ids.enumerated() {
                transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: UInt16(index), minTimestamp: nil))
            }
        }
    case "contacts":
        let ids = Set((a[1] as! [Any]).map { peerId($0) })
        return try write { $0.replaceContactPeerIds(ids) }
    case "cache":
        return try write { $0.updatePeerCachedData(peerIds: Set([peerId(a[1])]), update: { _, _ in CachedUserData() }) }
    case "state":
        let ids = (a[1] as! [Any]).map { peerId($0) }
        return try host.first(account.postbox.transaction { state(ids, transaction: $0) })
    case "import":
        let note = a[4] as! String
        return opt(try host.first(contacts.importContact(firstName: a[1] as! String, lastName: a[2] as! String, phoneNumber: a[3] as! String, noteText: note, noteEntities: bold(note))).map(key))
    case "add":
        let note = a[5] as! String
        return try host.terminal(contacts.addContactInteractively(peerId: peerId(a[1]), firstName: a[2] as! String, lastName: a[3] as! String, phoneNumber: a[4] as! String, noteText: note, noteEntities: bold(note), addToPrivacyExceptions: a[6] as! Bool))
    case "accept":
        return try host.terminal(contacts.acceptAndShareContact(peerId: peerId(a[1])))
    case "updateName":
        return try host.terminal(contacts.updateContactName(peerId: peerId(a[1]), firstName: a[2] as! String, lastName: a[3] as! String))
    case "updateNote":
        let note = a[2] as! String
        return try host.terminal(contacts.updateContactNote(peerId: peerId(a[1]), text: note, entities: bold(note)))
    case "resetSaved":
        return try host.terminal(contacts.resetSavedContacts())
    case "searchLocal":
        let scopes: [String: TelegramSearchPeersScope] = ["everywhere": .everywhere, "channels": .channels, "groups": .groups,
            "privateChats": .privateChats, "bots": .bots, "globalPosts": .globalPosts(allowPaidStars: nil)]
        return ordered(try host.first(contacts.searchLocalPeers(query: a[1] as! String, scope: scopes[a[2] as! String]!)).map { $0.peerId })
    case "searchContacts":
        let result = try host.first(contacts.searchContacts(query: a[1] as! String))
        return [ordered(result.0.map { $0.id }), ordered(Array(result.1.keys))] as [Any]
    case "searchRemote":
        let result = try host.first(contacts.searchRemotePeers(query: a[1] as! String))
        return [result.0.map { key($0.peer.id) }, result.1.map { key($0.peer.id) }]
    case "syncEnabled":
        _ = try host.terminal(contacts.updateIsContactSynchronizationEnabled(isContactSynchronizationEnabled: a[1] as! Bool))
        return try host.first(engine.data.get(TelegramEngine.EngineData.Item.Configuration.ContactsSettings())).synchronizeContacts
    case "records":
        let rows = a[1] as! [[Any]]
        return try write { transaction in
            for row in rows {
                let identifier = TelegramDeviceContactImportIdentifier.phoneNumber(number(row[0])).key
                if row.count == 2 {
                    transaction.setDeviceContactImportInfo(identifier, value: TelegramDeviceContactImportedData.retryLater)
                } else {
                    let data = ImportableDeviceContactData(firstName: "f", lastName: "l", localIdentifiers: row[1] as! [String])
                    transaction.setDeviceContactImportInfo(identifier, value: TelegramDeviceContactImportedData.imported(data: data, importedByCount: Int32(int(row[2])), peerId: row[3] is NSNull ? nil : peerId(row[3])))
                }
            }
        }
    case "importedBy":
        let rows = (a[1] as! [[Any]]).map { ($0[0] as! String, ($0[1] as! [Any]).map { number($0) }) }
        let result = try host.first(contacts.deviceContactsImportedByCount(contacts: rows))
        let numbers = rows.flatMap { $0.1 }
        let matched = try host.first(account.postbox.transaction { transaction -> [Any] in
            numbers.map { opt(deviceContactImportedPeerId(transaction: transaction, number: $0).map(key)) }
        })
        return [result.keys.sorted().map { [$0, result[$0]!] as [Any] }, matched] as [Any]
    case "findByLocal":
        return opt(try host.first(contacts.findPeerByLocalContactIdentifier(identifier: a[1] as! String)).map { key($0.id) })
    case "findLocal":
        let result = try host.first(contacts.findLocalContactIdentifiers(peerIds: (a[1] as! [Any]).map { peerId($0) }))
        return result.keys.sorted().map { [key($0), result[$0]!] as [Any] }
    case "localUpdates":
        let updates = contacts.localContactIdentifierUpdates()
        let triggered = Signal<[PeerId: [String]], NoError> { subscriber in
            let disposable = updates.start(next: { subscriber.putNext($0) })
            account.contactSyncManager.importRecordsUpdated.putNext(Void())
            return disposable
        }
        let result = try host.first(triggered)
        return result.keys.sorted().map { [key($0), result[$0]!] as [Any] }
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineContacts(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: Any] = [:]
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        for (method, replies) in input["replies"] as! [String: [Any]] {
            scripted.enqueue(method, replies.map { reply in
                if let error = reply as? String {
                    return .error(error)
                }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        for a in input["actions"] as! [[Any]] {
            trace.append(try apply(a, account: account, engine: engine, host: host))
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
