#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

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

private func peer(_ value: EnginePeer) -> Any {
    [key(value.id), value.debugDisplayTitle] as [Any]
}

private func info(_ value: ExternalJoiningChatState) -> Any {
    switch value {
    case let .invite(invite):
        let flags = invite.flags
        return ["invite", [flags.isChannel, flags.isBroadcast, flags.isPublic, flags.isMegagroup, flags.requestNeeded, flags.isVerified, flags.isScam, flags.isFake, flags.canRefulfillSubscription],
            invite.title, opt(invite.about), opt(invite.photoRepresentation.map { [$0.dimensions.width, $0.dimensions.height] }), invite.participantsCount,
            opt(invite.participants.map { $0.map(peer) }), opt(invite.nameColor?.rawValue), opt(invite.subscriptionPricing.map { [$0.period, $0.amount.value] as [Any] }),
            opt(invite.subscriptionFormId), opt(invite.verification.map { [key($0.botId), $0.iconFileId, $0.description] as [Any] })] as [Any]
    case let .alreadyJoined(value): return ["joined", peer(value)] as [Any]
    case .invalidHash: return ["invalid"]
    case let .peek(value, expires): return ["peek", peer(value), expires] as [Any]
    }
}

private func joined(_ value: JoinLinkResult) -> Any {
    switch value {
    case let .joined(value): return ["joined", opt(value.map(peer))] as [Any]
    case let .webView(web): return ["webView", peer(web.botPeer), opt(web.url), web.queryId, opt(web.peerId.map(key))] as [Any]
    }
}

private func call(_ value: JoinCallLinkInformation) -> Any {
    let reference: Any
    switch value.reference {
    case let .link(slug): reference = ["link", slug]
    case let .message(id): reference = ["message", key(id.peerId), id.id] as [Any]
    case .id: reference = ["id"]
    }
    return [reference, value.id, value.accessHash, opt(value.inviter.map(peer)), value.members.map(peer), value.totalMemberCount] as [Any]
}

private func outcome<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        _ = events.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)]] }
        ended.fulfill()
    }, completed: {
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: 10) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

func observeLinkedEngineJoinLinks(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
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
            switch a[0] as! String {
            case "info": trace.append(outcome(engine.peers.joinLinkInformation(a[1] as! String), info))
            case "join": trace.append(outcome(engine.peers.joinChatInteractively(with: a[1] as! String), joined))
            case "call": trace.append(outcome(engine.peers.joinCallLinkInformation(a[1] as! String), call))
            case "invitation":
                let id = MessageId(peerId: peerId(a[1]), namespace: Int32(int(a[2])), id: Int32(int(a[3])))
                trace.append(outcome(engine.peers.joinCallInvitationInformation(messageId: id), call))
            case "channel":
                let channel = TelegramChannel(id: peerId(a[1]), accessHash: .personal(1), title: a[2] as! String, username: nil, photo: [], creationDate: 1, version: 1,
                    participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                    defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                    profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                    sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
                _ = try host.terminal(account.postbox.transaction { updatePeersCustom(transaction: $0, peers: [channel], update: { _, updated in updated }) })
                trace.append(NSNull())
            case "stored":
                let id = peerId(a[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    opt(transaction.getPeer(id).map { EnginePeer($0).debugDisplayTitle })
                }))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
