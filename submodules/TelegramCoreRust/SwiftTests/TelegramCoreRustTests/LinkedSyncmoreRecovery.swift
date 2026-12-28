#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func syncmoreReply(_ value: Any) -> ScriptedEngine.Reply {
    if let text = value as? String, text.first?.isUppercase == true {
        return .error(text)
    }
    let hex = Array(value as! String)
    var data = Data()
    for index in stride(from: 0, to: hex.count, by: 2) {
        data.append(UInt8(String(hex[index ... index + 1]), radix: 16)!)
    }
    return .value(data)
}

private func syncmorePeerId(_ value: Any?) -> PeerId {
    let parts = (value as! String).split(separator: ":")
    let namespaces = ["u": Namespaces.Peer.CloudUser, "g": Namespaces.Peer.CloudGroup, "c": Namespaces.Peer.CloudChannel]
    return PeerId(namespace: namespaces[String(parts[0])]!, id: PeerId.Id._internalFromInt64Value(Int64(parts[1])!))
}

private func syncmoreOwnStep(_ step: [String: Any], account: Account, host: OfflineAccountCase) throws -> Any? {
    switch step["op"] as! String {
    case "closeThread":
        let peerId = syncmorePeerId(step["peer"])
        let threadId = (step["thread"] as! NSNumber).int64Value
        try host.first(account.postbox.transaction { transaction in
            transaction.closeHistoryRange(peerId: peerId, threadId: threadId, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... (Int32.max - 1))
        })
        return NSNull()
    case "feed":
        let filterId = Int32((step["filter"] as! NSNumber).intValue)
        return try host.first(account.postbox.transaction { transaction -> Any in
            let read = transaction.retrieveItemCacheEntry(id: feedReadStateEntryId(filterId: filterId))?.get(FeedReadState.self)
            let settings = transaction.retrieveItemCacheEntry(id: feedSettingsEntryId())?.get(EngineFeedSettings.self)
            let position: Any = read.map { [$0.maxPosition.date, $0.maxPosition.peerId.id._internalGetInt64Value(), $0.maxPosition.id] as [Any] } ?? NSNull()
            let stored: Any = settings.map { [$0.excludeArchive, $0.openAdded, $0.filterIds, $0.forYouTranslateToLanguage ?? "-", $0.forYouDoNotTranslateLanguages] as [Any] } ?? NSNull()
            return [position, stored] as [Any]
        })
    default:
        return nil
    }
}

func syncmoreRun(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try host.withAccount { account, engine in
        let run = try SyncReplayRun(account: account, engine: engine, host: host)
        defer { run.close() }
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map(syncmoreReply))
        }
        for step in input["steps"] as! [[String: Any]] {
            if let value = try syncmoreOwnStep(step, account: account, host: host) {
                results.append(value)
            } else {
                results.append(try run.perform(step))
            }
        }
    }
    return results
}

func observeLinkedSyncmoreRecovery(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try syncmoreRun(input, host: host)
}
#endif
