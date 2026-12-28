#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

func observeLinkedCoreChanBatch(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var extensionPoll: Atomic<Bool?>?
    let previousCap = SyncCoreHost.priorityCapMillis
    defer { SyncCoreHost.priorityCapMillis = previousCap }
    if let cap = input["cap"] as? Int {
        SyncCoreHost.priorityCapMillis = UInt64(cap)
    }
    return try runLinkedCoreExec(input, host: host, extra: { driver, action in
        switch action[0] as! String {
        case "unauthorize":
            let _ = try driver.transaction { transaction -> Bool in
                transaction.setState(UnauthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, contents: .empty))
                return true
            }
        case "closeChatList":
            let _ = try driver.transaction { transaction -> Bool in
                for hole in transaction.allChatListHoles(groupId: .root) {
                    transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
                }
                return true
            }
        case "prebuilt":
            guard let updates = Api.parse(Buffer(data: coreExecBytes(action[1]))) as? Api.Updates, case let .updates(data) = updates else {
                throw CocoaError(.coderReadCorrupt)
            }
            let postbox = driver.account.postbox
            let network = driver.network
            let accountPeerId = driver.account.peerId
            let built = try driver.host.first(initialStateWithUpdateGroups(postbox: postbox, groups: [.withPts(updates: data.updates, users: data.users, chats: data.chats)])
            |> mapToSignal { snapshot -> Signal<AccountFinalState, NoError> in
                return finalStateWithUpdates(accountPeerId: accountPeerId, postbox: postbox, network: network, state: snapshot!, updates: data.updates, shouldPoll: false, missingUpdates: false, shouldResetChannels: false, updatesDate: nil, asyncResetChannels: nil)
            })
            driver.observations.append(try driver.host.first(driver.manager!.addReplayAsynchronouslyBuiltFinalState(built)))
        case "startExtensionPoll":
            let done = Atomic<Bool?>(value: nil)
            extensionPoll = done
            driver.subscriptions.append(driver.manager!.standalonePollDifference().start(next: { (value: Bool) in
                let _ = done.swap(value)
            }))
        case "resource":
            driver.account.postbox.mediaBox.dataQueue.sync {}
            return try coreChanAction(driver, action)
        case "finishExtensionPoll":
            let done = extensionPoll!
            try driver.wait("extension poll") { done.with { $0 } != nil }
            driver.observations.append(done.with { $0 }!)
        default:
            return try coreChanAction(driver, action)
        }
        return true
    })
}
#endif
