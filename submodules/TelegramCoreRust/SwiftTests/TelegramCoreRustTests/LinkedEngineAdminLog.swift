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

private func action(_ value: AdminLogEventAction) -> Any {
    switch value {
    case let .changeTitle(prev, new): return ["title", prev, new]
    case let .toggleSignatures(value): return ["signatures", value] as [Any]
    default: return "other"
    }
}

private func entry(_ value: ChannelAdminEventLogEntry) -> Any {
    [value.event.id, value.event.date, value.stableId, value.headerStableId, key(value.event.peerId), action(value.event.action),
        value.peers.keys.map(key).sorted { $0.lexicographicallyPrecedes($1) }] as [Any]
}

private func kind(_ value: ChannelAdminEventLogUpdateType) -> String {
    switch value {
    case .initial: return "initial"
    case .generic: return "generic"
    case .load: return "load"
    }
}

private func filter(_ a: [Any]) -> ChannelAdminEventLogFilter {
    let admins = (a[2] as? [Any]).map { $0.map { peerId($0) } }
    let events = (a[1] as? NSNumber).map { AdminLogEventsFlags(rawValue: $0.uint32Value) } ?? .all
    return ChannelAdminEventLogFilter().withQuery(a[0] as? String).withEvents(events).withAdminPeerIds(admins)
}

private final class Observations {
    private var values: [Any] = []
    private var target = 0
    private var expectation: XCTestExpectation?
    private var taken = 0

    func append(_ value: Any) {
        self.values.append(value)
        if self.values.count >= self.target {
            self.expectation?.fulfill()
            self.expectation = nil
        }
    }

    func take(_ count: Int) -> [Any] {
        self.target = self.taken + count
        if self.values.count < self.target {
            let expectation = XCTestExpectation(description: "Log updates")
            self.expectation = expectation
            _ = XCTWaiter.wait(for: [expectation], timeout: 5)
        }
        let result = Array(self.values[self.taken...])
        self.taken = self.values.count
        return result
    }
}

private func settle() {
    let expectation = XCTestExpectation(description: "Pause")
    expectation.isInverted = true
    _ = XCTWaiter.wait(for: [expectation], timeout: 0.3)
}

func observeLinkedEngineAdminLog(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try host.withAccount { account, scripted in
        let engine = TelegramEngine(account: account)
        scripted.enqueue("channels.getAdminLog", (input["replies"] as! [Any]).map { reply in
            if let error = reply as? String {
                return .error(error)
            }
            return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
        })
        for row in input["peers"] as! [[Any]] {
            let id = peerId(row[0])
            let peer: Peer
            if id.namespace == Namespaces.Peer.CloudChannel {
                peer = TelegramChannel(id: id, accessHash: .personal(int(row[1])), title: "c", username: nil, photo: [], creationDate: 1, version: 1,
                    participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil,
                    defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                    profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                    sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            } else {
                peer = TelegramUser(id: id, accessHash: .personal(int(row[1])), firstName: "u", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
                    restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                    profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
            }
            _ = try host.terminal(account.postbox.transaction { updatePeersCustom(transaction: $0, peers: [peer], update: { _, updated in updated }) })
        }
        var context: ChannelAdminEventLogContext? = engine.peers.channelAdminEventLog(peerId: peerId(input["peer"]!))
        let observations = Observations()
        var subscriptions: [Disposable] = []
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "subscribe":
                subscriptions.append(context!.get().start(next: { entries, hasEarlier, type, hasEntries in
                    observations.append([entries.map(entry), hasEarlier, kind(type), hasEntries] as [Any])
                }))
                trace.append(observations.take(1))
            case "unsubscribe":
                subscriptions.removeFirst().dispose()
                settle()
            case "load":
                context!.loadMoreEntries()
                trace.append(observations.take(Int(int(a[1]))))
            case "reload":
                context!.reload()
                trace.append(observations.take(Int(int(a[1]))))
            case "filter":
                context!.setFilter(filter(a[1] as! [Any]))
                trace.append(observations.take(Int(int(a[2]))))
            case "pause":
                settle()
                trace.append(observations.take(0))
            case "compare":
                let first = filter(a[1] as! [Any])
                let second = filter(a[2] as! [Any])
                trace.append([first == second, first.isEmpty, second.isEmpty])
            case "release":
                let pending = context!.get()
                context = nil
                var received = 0
                pending.start(next: { _ in received += 1 }).dispose()
                settle()
                trace.append(received)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        subscriptions.forEach { $0.dispose() }
        requests = scripted.payloads("channels.getAdminLog").map { Array($0) }
    }
    return ["trace": trace, "requests": requests]
}
#endif
