#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func r7fWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 25)
    while !condition() && Date() < deadline { RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.01)) }
    XCTAssertTrue(condition())
}

private func r7fEntries(_ account: Account, host: OfflineAccountCase) throws -> [String] {
    try host.first(account.postbox.transaction { transaction -> [String] in
        var names: [String] = []
        transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, { entry in
            names.append(entry.contents is SynchronizeChatListFiltersOperation ? "folders" : "foreign")
            return true
        })
        return names
    })
}

func observeLinkedR7Folders(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let core = try XCTUnwrap(input["core"] as? Bool)
    var out: Any = NSNull()
    try host.withAccount { account, engine in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("r7-folders-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var accountManager: AccountManager<TelegramAccountManagerTypes>?
        var stateManager: AccountStateManager?
        if core {
            account.network.shouldKeepConnection.set(.single(true))
            let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
            accountManager = manager
            try host.seedUsers([1000], in: account)
            _ = try host.first(account.postbox.transaction { transaction -> Bool in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: false, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 100, qts: 5, date: 1700000000, seq: 10), invalidatedChannels: []))
                return true
            })
            engine.enqueue("updates.getDifference", [.value(Data(try XCTUnwrap(input["difference"] as? [UInt8])))])
            let started = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, useLeanSyncCore: true)
            account.network.mockConnectionStatus = .online(proxyAddress: nil)
            started.reset()
            stateManager = started
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            transaction.operationLogAddEntry(peerId: PeerId(0), tag: OperationLogTags.SynchronizeChatListFilters, tagLocalIndex: .automatic, tagMergedIndex: .automatic, contents: SynchronizeMarkFeaturedStickerPacksAsSeenOperation(ids: [ItemCollectionId(namespace: 0, id: 1)]))
            return true
        })
        let before = try r7fEntries(account, host: host)
        let subscription = managedChatListFilters(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: stateManager).start()
        r7fWait { !engine.payloads("messages.getDialogFilters").isEmpty && (try? r7fEntries(account, host: host).contains("foreign")) == false }
        out = [
            "before": before,
            "foreignLeft": try r7fEntries(account, host: host).filter { $0 == "foreign" }.count,
            "core": stateManager?.usesLeanSyncCore ?? false,
            "pulls": engine.payloads("messages.getDialogFilters").count
        ] as [String: Any]
        subscription.dispose()
        stateManager = nil
        if let accountManager = accountManager { host.drainManager(accountManager) }
    }
    return out
}
#endif
