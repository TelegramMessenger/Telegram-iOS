#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func int(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func user(_ fields: Fields) -> TelegramUser {
    var flags: UserInfoFlags = []
    for flag in fields["flags"] as! [String] {
        switch flag {
        case "premium":
            flags.insert(.isPremium)
        case "mutual":
            flags.insert(.mutualContact)
        case "stars":
            flags.insert(.requireStars)
        default:
            flags.insert(.requirePremium)
        }
    }
    let hash = (fields["hash"] as? NSNumber).map { TelegramPeerAccessHash.personal($0.int64Value) }
    return TelegramUser(id: PeerId(int(fields["id"])), accessHash: hash, firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
        restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
        profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func describe(_ value: LocalRequirementToContact?) -> Any {
    switch value {
    case .none:
        return NSNull()
    case .premium:
        return "premium"
    case let .stars(amount):
        return ["stars", amount.map { $0.value as Any } ?? NSNull()] as [Any]
    }
}

func observeLinkedStatemorePremium(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var rpc: [[UInt8]] = []
    try host.withAccount { account, engine in
        engine.enqueue("users.getRequirementsToContact", (input["replies"] as! [[NSNumber]]).map { .value(Data($0.map(\.uint8Value))) })
        let users = (input["users"] as! [Fields]).map(user)
        let cached = input["cached"] as! [Fields]
        _ = try host.first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: users, update: { _, updated in updated })
            for fields in cached {
                transaction.updatePeerCachedData(peerIds: Set([PeerId(int(fields["id"]))]), update: { _, _ in
                    var data = CachedUserData()
                    if let stars = fields["stars"] as? NSNumber {
                        data = data.withUpdatedSendPaidMessageStars(StarsAmount(value: stars.int64Value, nanos: 0))
                    }
                    if fields["premiumRequired"] as! Bool {
                        data = data.withUpdatedFlags(data.flags.union(.premiumRequired))
                    }
                    return data
                })
            }
        })
        func local(_ id: PeerId) throws -> Any {
            try host.first(account.postbox.transaction { transaction -> Any in
                guard let peer = transaction.getPeer(id) else {
                    return "missing"
                }
                return describe(localRequirementToContact(peer: peer, cachedData: transaction.getPeerCachedData(peerId: id)))
            })
        }
        for step in input["steps"] as! [Fields] {
            switch step["op"] as! String {
            case "local":
                trace.append(try (step["ids"] as! [NSNumber]).map { try local(PeerId($0.int64Value)) })
            case "group":
                let group = TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(5)), title: "g", photo: [], participantCount: 1,
                    role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
                trace.append(describe(localRequirementToContact(peer: group, cachedData: nil)))
            case "update":
                let ids = (step["ids"] as! [NSNumber]).map { PeerId($0.int64Value) }
                let result = try host.first(TelegramEngine(account: account).peers.isPremiumRequiredToContact(ids))
                trace.append(result.sorted { $0.key < $1.key }.map { entry -> [Any] in
                    switch entry.value {
                    case .premium:
                        return [entry.key.toInt64(), "premium"]
                    case let .stars(amount):
                        return [entry.key.toInt64(), amount.value]
                    }
                })
            case "cached":
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    (step["ids"] as! [NSNumber]).map { id -> Any in
                        guard let data = transaction.getPeerCachedData(peerId: PeerId(id.int64Value)) as? CachedUserData else {
                            return NSNull()
                        }
                        return [data.flags.contains(.premiumRequired), data.sendPaidMessageStars.map { $0.value as Any } ?? NSNull()] as [Any]
                    }
                }))
            default:
                preconditionFailure()
            }
        }
        rpc = engine.payloads("users.getRequirementsToContact").map { Array($0) }
    }
    return ["trace": trace, "rpc": rpc]
}
#endif
