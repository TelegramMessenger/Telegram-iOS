#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ContactRequestFields = [String: Any]

private struct LinkedCommonGroupsCache: Codable {
    let peerIds: [PeerId]
    let count: Int32
}

private func contactRequestPeer(_ f: ContactRequestFields, host: OfflineAccountCase) throws -> Peer {
    let id = f["id"] as! Int64
    switch f["type"] as! String {
    case "user":
        var user = host.fixtureUser(id).withUpdatedStoriesHidden(f["hidden"] as? Bool)
        if let names = f["names"] as? ContactRequestFields {
            user = user.withUpdatedNames(firstName: names["first"] as? String, lastName: names["last"] as? String)
        }
        return user
    case "group":
        return TelegramGroup(id: PeerId(id), title: f["title"] as! String, photo: [], participantCount: f["members"] as! Int, role: .member,
            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: f["date"] as! Int32, version: f["version"] as! Int)
    default: throw CocoaError(.coderInvalidValue)
    }
}

private func contactRequestCache(_ f: ContactRequestFields) throws -> CachedUserData {
    var data = CachedUserData().withUpdatedAbout(f["about"] as? String)
    if let flags = f["flags"] as? Int32 { data = data.withUpdatedFlags(CachedUserFlags(rawValue: flags)) }
    if let editable = f["editable"] as? [String] {
        data = data.withUpdatedEditableBotInfo(EditableBotInfo(name: editable[0], about: editable[1], description: editable[2]))
    }
    if let info = f["info"] as? ContactRequestFields {
        let commands = (info["commands"] as! [ContactRequestFields]).map {
            BotCommand(text: $0["text"] as! String, description: $0["description"] as! String, isEphemeral: $0["ephemeral"] as! Bool)
        }
        let button: BotMenuButton
        switch info["menu"] as! String {
        case "commands": button = .commands
        case "webView": button = .webView(text: info["label"] as! String, url: info["url"] as! String)
        default: throw CocoaError(.coderInvalidValue)
        }
        data = data.withUpdatedBotInfo(BotInfo(description: info["description"] as! String, photo: nil, video: nil,
            commands: commands, menuButton: button, privacyPolicyUrl: info["privacy"] as? String, appSettings: nil, verifierSettings: nil))
    }
    return data
}

private func contactBotSnapshot(_ user: TelegramUser?, _ cache: CachedUserData?) -> [Any] {
    let editable = cache?.editableBotInfo.map { [$0.name, $0.about, $0.description] }
    let info = cache?.botInfo.map { bot -> [Any] in
        let commands = bot.commands.map { [$0.text, $0.description, $0.isEphemeral] as [Any] }
        let menu: [String]
        switch bot.menuButton {
        case .commands: menu = ["commands"]
        case let .webView(text, url): menu = ["webView", text, url]
        }
        return [bot.description, commands, menu, bot.privacyPolicyUrl as Any]
    }
    return [user?.firstName as Any, user?.lastName as Any, editable as Any, cache?.about as Any, info as Any, cache?.flags.rawValue as Any]
}

private func contactGroupTitle(_ peer: Peer?) -> String? {
    (peer as? TelegramGroup)?.title ?? (peer as? TelegramChannel)?.title
}

func observeLinkedContactRequests(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let fixtures = input["peers"] as! [ContactRequestFields]
        let peers = try fixtures.map { try contactRequestPeer($0, host: host) }
        var cached: [PeerId: CachedPeerData] = [:]
        for f in fixtures {
            if let data = f["cache"] as? ContactRequestFields {
                cached[PeerId(f["id"] as! Int64)] = try contactRequestCache(data)
            }
        }
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers, update: { _, new in new })
            tx.updatePeerCachedData(peerIds: Set(cached.keys)) { id, _ in cached[id] }
        })
        let replies = input["replies"] as! [String: [Any]]
        var gates: [Int: DispatchGroup] = [:]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                if let held = value as? ContactRequestFields {
                    let gate = DispatchGroup()
                    gate.enter()
                    gates[held["gate"] as! Int] = gate
                    return .after(gate, delay: .nanoseconds(0), Data(held["bytes"] as! [UInt8]))
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        let api = TelegramEngine(account: account)
        var groups: GroupsInCommonContext?
        for a in input["actions"] as! [ContactRequestFields] {
            func peer() -> PeerId { PeerId(a["peer"] as! Int64) }
            func ids(_ key: String) -> [PeerId] { (a[key] as! [Int64]).map(PeerId.init) }
            func importKey() -> ValueBoxKey {
                TelegramDeviceContactImportIdentifier.phoneNumber(.init(rawValue: a["phone"] as! String)).key
            }
            func cacheId() -> ItemCacheEntryId {
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: peer().toInt64())
                return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupsInCommon, key: key)
            }
            switch a["op"] as! String {
            case "sync":
                trace.append(try host.terminal(syncContactsOnce(network: account.network, postbox: account.postbox, accountPeerId: account.peerId)))
            case "seedRoster":
                _ = try host.first(account.postbox.transaction { tx in
                    tx.replaceContactPeerIds(Set(ids("ids")))
                    if let count = a["count"] as? Int32 { tx.replaceRemoteContactCount(count) }
                })
            case "roster":
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    [tx.getContactPeerIds().map { $0.toInt64() }.sorted(), tx.getRemoteContactCount()]
                }))
            case "names":
                trace.append(try host.first(account.postbox.transaction { tx in
                    ids("ids").map { (tx.getPeer($0) as? TelegramUser)?.firstName as Any }
                }))
            case "seedStories":
                _ = try host.first(account.postbox.transaction { tx in
                    tx.replaceAllStorySubscriptions(key: .filtered, state: nil, peerIds: ids("filtered"))
                    tx.replaceAllStorySubscriptions(key: .hidden, state: nil, peerIds: ids("hidden"))
                })
            case "stories":
                trace.append(try host.first(account.postbox.transaction { tx in
                    [tx.getAllStorySubscriptions(key: .filtered).peerIds.map { $0.toInt64() }.sorted(),
                     tx.getAllStorySubscriptions(key: .hidden).peerIds.map { $0.toInt64() }.sorted()]
                }))
            case "retryLater":
                _ = try host.first(account.postbox.transaction { $0.setDeviceContactImportInfo(importKey(), value: TelegramDeviceContactImportedData.retryLater) })
            case "imports":
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    [tx.getDeviceContactImportInfoIdentifiers().count, tx.getDeviceContactImportInfo(importKey()) != nil]
                }))
            case "delete": trace.append(try host.terminal(api.contacts.deleteContactPeerInteractively(peerId: peer())))
            case "batchDelete": trace.append(try host.terminal(api.contacts.deleteContacts(peerIds: ids("ids"))))
            case "deleteAll": trace.append(try host.terminal(api.contacts.deleteAllContacts()))
            case "reset": trace.append(try host.terminal(_internal_resetSavedContacts(network: account.network)))
            case "seedGroups":
                let value = LinkedCommonGroupsCache(peerIds: ids("ids"), count: a["count"] as! Int32)
                _ = try host.first(account.postbox.transaction { $0.putItemCacheEntry(id: cacheId(), entry: CodableEntry(value)!) })
            case "cachedGroups":
                let value = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheId())?.get(LinkedCommonGroupsCache.self) })
                trace.append(value.map { entry -> [Any] in [entry.peerIds.map { $0.toInt64() }, entry.count] } as Any)
            case "titles":
                trace.append(try host.first(account.postbox.transaction { tx in ids("ids").map { contactGroupTitle(tx.getPeer($0)) as Any } }))
            case "open":
                groups = GroupsInCommonContext(account: account, peerId: peer(), hintGroupInCommon: (a["hint"] as? Int64).map(PeerId.init))
            case "more": groups!.loadMore()
            case "release": gates.removeValue(forKey: a["gate"] as! Int)!.leave()
            case "page":
                let loading = a["loading"] as! Bool
                let minimum = a["minimum"] as! Int
                let state = try host.first(groups!.state |> filter { state in
                    (state.dataState == .loading) == loading && state.peers.count >= minimum
                })
                let rows = state.peers.map { [$0.peerId.toInt64(), contactGroupTitle($0.peer) as Any] as [Any] }
                switch state.dataState {
                case .loading: trace.append([rows, state.count as Any, "loading"] as [Any])
                case let .ready(more): trace.append([rows, state.count as Any, "ready", more] as [Any])
                }
            case "bot":
                let (user, data) = try host.first(account.postbox.transaction { tx in
                    (tx.getPeer(peer()) as? TelegramUser, tx.getPeerCachedData(peerId: peer()) as? CachedUserData)
                })
                trace.append(contactBotSnapshot(user, data))
            case "name": trace.append(try host.terminal(api.peers.updateBotName(peerId: peer(), name: a["text"] as! String)))
            case "about": trace.append(try host.terminal(api.peers.updateBotAbout(peerId: peer(), about: a["text"] as! String)))
            case "description": trace.append(try host.terminal(_internal_updateBotDescription(account: account, peerId: peer(), description: a["text"] as! String)))
            case "emoji": trace.append(try host.terminal(api.peers.toggleBotEmojiStatusAccess(peerId: peer(), enabled: a["enabled"] as! Bool)))
            case "verify":
                let entities = try a["entities"].map { try JSONDecoder().decode([MessageTextEntity].self, from: JSONSerialization.data(withJSONObject: $0)) }
                let value: UpdateCustomVerificationValue = (a["enabled"] as! Bool) ? .enabled(description: a["text"] as? String, descriptionEntities: entities) : .disabled
                trace.append(try host.terminal(api.peers.updateCustomVerification(botId: PeerId(a["bot"] as! Int64), peerId: peer(), value: value)))
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif
