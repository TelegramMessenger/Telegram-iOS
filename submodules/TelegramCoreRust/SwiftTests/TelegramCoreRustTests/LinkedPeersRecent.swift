#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func linkedRecentId(_ value: Any) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value((value as! NSNumber).int64Value))
}

private func linkedRecentNumber(_ id: PeerId) -> Int64 {
    id.id._internalGetInt64Value()
}

func observeLinkedPeersRecent(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func completed(_ signal: Signal<Void, NoError>) throws -> Int {
            try host.first(signal |> map { _ -> Int in 1 } |> reduceLeft(value: 0, f: { $0 + $1 }))
        }
        func recent() throws -> Any {
            switch try host.first(peers.recentPeers()) {
            case .disabled: return "disabled"
            case let .peers(list): return list.map { linkedRecentNumber($0.id) }
            }
        }
        func apps() throws -> Any {
            try host.first(peers.recentApps()).map(linkedRecentNumber)
        }
        func bots() throws -> Any {
            try host.first(peers.recentlyUsedInlineBots()).map { [linkedRecentNumber($0.0.id), $0.1] as [Any] }
        }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let records = (step[1] as! [Any]).map { value -> Peer in
                    let id = linkedRecentId(value)
                    return TelegramUser(id: id, accessHash: .personal(linkedRecentNumber(id) + 1000), firstName: "User", lastName: nil,
                        username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                        subscriberCount: nil, verificationIconFileId: nil)
                }
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: records, update: { _, updated in updated }) }
            case "recent":
                trace.append(try recent())
            case "recentIds":
                trace.append(try transaction { _internal_getRecentPeers(transaction: $0).map(linkedRecentNumber) })
            case "apps":
                trace.append(try apps())
            case "bots":
                trace.append(try bots())
            case "managed":
                let isApps = step[1] as! String == "apps"
                let method = "contacts.getTopPeers"
                let disposable = (isApps ? peers.managedUpdatedRecentApps() : peers.managedUpdatedRecentPeers()).start()
                let expected = step[2] as! NSObject
                let count = (step[3] as! NSNumber).intValue
                let arrived = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
                    guard engine.payloads(method).count >= count else { return false }
                    return ((try? (isApps ? apps() : recent())) as? NSObject)?.isEqual(expected) == true
                }, object: nil)
                _ = XCTWaiter.wait(for: [arrived], timeout: 25)
                trace.append(try isApps ? apps() : recent())
                trace.append(engine.payloads(method).count)
                disposable.dispose()
            case "syncBots":
                let outcomes = try host.first(synchronizeRecentlyUsedInlineBotsOnce(postbox: account.postbox, network: account.network,
                    accountPeerId: account.peerId) |> map { value -> [String] in
                        switch value {
                        case let .answered(nextMillis): return [nextMillis == nil ? "answered" : "answered:\(nextMillis!)"]
                        case .refused: return ["refused"]
                        case .failed: return ["failed"]
                        }
                    } |> reduceLeft(value: [String](), f: { $0 + $1 }))
                trace.append(outcomes)
            case "managedBots":
                trace.append(try completed(_internal_managedRecentlyUsedInlineBots(postbox: account.postbox, network: account.network,
                    accountPeerId: account.peerId)))
            case "addBot":
                trace.append(try completed(peers.addRecentlyUsedInlineBot(peerId: linkedRecentId(step[1]))))
            case "removeBot":
                trace.append(try completed(peers.removeRecentlyUsedInlineBot(peerId: linkedRecentId(step[1]))))
            case "removePeer":
                trace.append(try completed(peers.removeRecentPeer(peerId: linkedRecentId(step[1]))))
            case "removeApp":
                trace.append(try completed(peers.removeRecentlyUsedApp(peerId: linkedRecentId(step[1]))))
            case "enabled":
                trace.append(try completed(peers.updateRecentPeersEnabled(enabled: step[1] as! Bool)))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif
