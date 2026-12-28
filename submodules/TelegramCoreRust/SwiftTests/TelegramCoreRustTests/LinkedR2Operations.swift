#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class R2OperationsSettings: PeerNotificationSettings {
    let value: Int32

    init(value: Int32) {
        self.value = value
    }

    init(decoder: PostboxDecoder) {
        self.value = decoder.decodeInt32ForKey("v", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.value, forKey: "v")
    }

    func isRemovedFromTotalUnreadCount(`default`: Bool) -> Bool {
        false
    }

    var behavior: PeerNotificationSettingsBehavior {
        .none
    }

    func isEqual(to other: PeerNotificationSettings) -> Bool {
        (other as? R2OperationsSettings)?.value == self.value
    }
}

private let r2OperationsRegistration: Void = declareEncodable(R2OperationsSettings.self, f: { R2OperationsSettings(decoder: $0) })

private func r2OperationsWait(_ label: String, _ condition: () -> Bool) throws {
    let limit = Date().addingTimeInterval(20)
    while !condition() {
        if Date() > limit {
            throw NSError(domain: label, code: 1)
        }
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private func r2OperationsSettingsCase(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws -> Any {
    let peerId = PeerId((input["peer"] as! NSNumber).int64Value)
    let stored = (input["stored"] as! NSNumber).int32Value
    let pushed = (input["pushed"] as! NSNumber).int32Value
    _ = r2OperationsRegistration
    try host.seedUsers([(input["peer"] as! NSNumber).int64Value], in: account)
    _ = try host.first(account.postbox.transaction { transaction -> Void in
        transaction.updatePendingPeerNotificationSettings(peerId: peerId, settings: R2OperationsSettings(value: stored))
    })
    let completed = Atomic<Bool>(value: false)
    let disposable = pushPeerNotificationSettings(postbox: account.postbox, network: account.network, peerId: peerId, threadId: nil, settings: R2OperationsSettings(value: pushed)).start(completed: {
        let _ = completed.swap(true)
    })
    defer { disposable.dispose() }
    try r2OperationsWait("push completed", { completed.with { $0 } })
    let pending = try host.first(account.postbox.transaction { transaction -> [Int32] in
        (transaction.getPendingPeerNotificationSettings(peerId) as? R2OperationsSettings).map { [$0.value] } ?? []
    })
    return ["pending": pending, "requests": engine.payloads("account.updateNotifySettings").count] as [String: Any]
}

private func r2OperationsStoriesCase(_ input: [String: Any], host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws -> Any {
    let views = input["kind"] as! String == "views"
    let remove = input["remove"] as! Bool
    let user = (input["peer"] as! NSNumber).int64Value
    let peerId = PeerId(user)
    let method = views ? "stories.readStories" : "stories.getPeerStories"
    let tag = views ? OperationLogTags.SynchronizeViewStories : OperationLogTags.SynchronizePeerStories
    try host.seedUsers([user], in: account)
    engine.route(method) { _ in
        views ? .value(wireVector([])) : .error("PEER_ID_INVALID")
    }
    account.network.shouldKeepConnection.set(.single(true))
    let drain: () throws -> Void = {
        _ = try host.first(account.postbox.transaction { _ -> Void in })
    }
    try drain()
    let storyId = (input["story"] as! NSNumber).int32Value
    let gate = DispatchSemaphore(value: 0)
    let held = account.postbox.transaction { _ -> Void in
        gate.wait()
    }.start()
    let added = account.postbox.transaction { transaction -> Void in
        if views {
            _internal_addSynchronizeViewStoriesOperation(peerId: peerId, storyId: storyId, transaction: transaction)
        } else {
            _internal_addSynchronizePeerStoriesOperation(peerId: peerId, transaction: transaction)
        }
    }.start()
    var removed: Disposable?
    if remove {
        removed = account.postbox.transaction { transaction -> Void in
            transaction.operationLogRemoveAllEntries(peerId: peerId, tag: tag)
        }.start()
    }
    gate.signal()
    defer {
        held.dispose()
        added.dispose()
        removed?.dispose()
    }
    let entries: () throws -> Int = {
        try host.first(account.postbox.transaction { transaction -> Int in
            var count = 0
            transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag, { _ in
                count += 1
                return true
            })
            return count
        })
    }
    for _ in 0 ..< 3 {
        try drain()
    }
    if !remove {
        try r2OperationsWait("request sent", { !engine.payloads(method).isEmpty })
        try r2OperationsWait("entry removed", { (try? entries()) == 0 })
    }
    return ["requests": engine.payloads(method).count, "entries": try entries()] as [String: Any]
}

func observeLinkedR2Operations(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, engine in
        if input["kind"] as! String == "settings" {
            output = try r2OperationsSettingsCase(input, host: host, account: account, engine: engine)
        } else {
            output = try r2OperationsStoriesCase(input, host: host, account: account, engine: engine)
        }
    }
    return output
}
#endif
