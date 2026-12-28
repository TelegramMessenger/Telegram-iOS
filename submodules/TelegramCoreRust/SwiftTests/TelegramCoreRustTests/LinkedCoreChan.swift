#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

func observeLinkedCoreChan(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let previousCap = SyncCoreHost.priorityCapMillis
    defer { SyncCoreHost.priorityCapMillis = previousCap }
    SyncCoreHost.priorityCapMillis = (input["cap"] as? Int).map { UInt64($0) } ?? previousCap
    return try runLinkedCoreExec(input, host: host, extra: coreChanAction)
}

func coreChanAction(_ driver: CoreExecDriver, _ action: [Any]) throws -> Bool {
    switch action[0] as! String {
    case "holdAccount":
        let gate = ValuePromise(false)
        _ = try driver.host.first(driver.manager!.addCustomOperation(gate.get() |> take(2)))
        defer { gate.set(true) }
        for step in action[1] as! [[Any]] { try driver.perform(step) }
    case "drainChannel":
        _ = try driver.host.first(driver.manager!.channelWorkSettled())
    case "pushedPeer":
        let id = coreExecPeerId(action[1])
        guard let local = Mirror(reflecting: driver.manager!).descendant("impl") as? QueueLocalObject<AccountStateManager.Impl> else {
            throw CocoaError(.coderReadCorrupt)
        }
        let cache = local.syncWith { $0.pushedChannelPeers }
        if action.count == 3 {
            let previous = driver.channelSnapshots[action[2] as! Int]
            try driver.wait("new pushed peer") { cache.with { peers in
                guard let peer = peers[id] else { return false }
                return peer !== previous
            } }
        }
        if let peer = cache.with({ $0[id] }) as? TelegramChannel {
            if !driver.channelSnapshots.contains(where: { $0 === peer }) { driver.channelSnapshots.append(peer) }
            driver.observations.append([driver.channelSnapshots.firstIndex(where: { $0 === peer })!, peer.accessHash.map { $0.value as Any } ?? NSNull()] as [Any])
        } else {
            driver.observations.append(NSNull())
        }
    case "channelPeer":
        driver.observations.append(try driver.transaction { transaction -> [Any] in
            let peer = transaction.getPeer(coreExecPeerId(action[1])) as? TelegramChannel
            return [peer != nil, peer?.accessHash.map { $0.value as Any } ?? NSNull()]
        })
    case "online":
        driver.network.mockConnectionStatus = .online(proxyAddress: nil)
    case "reactions":
        let peerId = coreExecPeerId(action[1])
        let messageId = MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(action[2] as! Int))
        driver.observations.append(try driver.transaction { transaction -> [Any] in
            let attribute = transaction.getMessage(messageId)?.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first
            return (attribute?.reactions ?? []).map { reaction -> Any in
                let emoji = if case let .builtin(value) = reaction.value { value } else { "" }
                return [emoji, Int(reaction.count), reaction.chosenOrder.map { $0 as Any } ?? NSNull()] as [Any]
            }
        })
    case "resource":
        let resource = CloudPhotoSizeMediaResource(datacenterId: Int32(action[1] as! Int), photoId: Int64(action[2] as! Int), accessHash: Int64(action[3] as! Int), sizeSpec: action[4] as! String, size: nil, fileReference: Data())
        let data = driver.account.postbox.mediaBox.completedResourcePath(resource).flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
        driver.observations.append(data.map { $0.map { Int($0) } as Any } ?? NSNull())
    case "withMediaQueueHeld":
        let queue = driver.account.postbox.mediaBox.dataQueue.queue
        queue.suspend()
        defer { queue.resume() }
        for step in action[1] as! [[Any]] { try driver.perform(step) }
    case "drainMediaQueue":
        driver.account.postbox.mediaBox.dataQueue.sync {}
    case "channelChatState":
        let peerId = coreExecPeerId(action[1])
        driver.observations.append(try driver.transaction { transaction -> Any in
            (transaction.getPeerChatState(peerId) as? ChannelState).map { state in
                [Int(state.pts), state.invalidatedPts.map { Int($0) as Any } ?? NSNull()] as [Any]
            } ?? NSNull()
        })
    case "waitOwed":
        let count = action[1] as! Int
        try driver.wait("owed resets x\(count)") {
            (try? driver.transaction { ($0.getState() as? AuthorizedAccountState)?.invalidatedChannels.count }) == count
        }
    case "waitText":
        let messageId = MessageId(peerId: coreExecPeerId(action[1]), namespace: Namespaces.Message.Cloud, id: Int32(action[2] as! Int))
        let text = action[3] as! String
        try driver.wait("message text \(text)") { (try? driver.transaction { $0.getMessage(messageId)?.text }) == text }
    case "polledSoFar":
        driver.observations.append(driver.channelPollLogs[action[1] as! Int].with { $0 })
    default: return false
    }
    return true
}
#endif
