#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z3aManagedTempAccountManager(_ tag: String) -> (URL, AccountManager<TelegramAccountManagerTypes>) {
    let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
    let dir = tempRoot.appendingPathComponent("z3a-mops-\(tag)-\(UUID().uuidString)")
    let mgr = AccountManager<TelegramAccountManagerTypes>(
        basePath: dir.path,
        isTemporary: true,
        isReadOnly: false,
        useCaches: false,
        removeDatabaseOnError: true,
        accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {})
    )
    return (dir, mgr)
}

private func z3aAuthorize(_ account: Account, host: OfflineAccountCase) throws {
    _ = try host.first(account.postbox.transaction { tx -> Bool in
        tx.setState(AuthorizedAccountState(
            isTestingEnvironment: true,
            masterDatacenterId: 2,
            peerId: account.peerId,
            state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1),
            invalidatedChannels: []
        ))
        return true
    })
}

private func z3aEmptyDiff() -> Data {
    wireWords(0x5d75a138, 100, 1)
}

func observeLinkedZ3aManagedOps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["kind"] as! String
    switch kind {
    case "cloudRemoveWrongAndMissing":
        var result: [String: Any] = [:]
        _ = contractLogger
        initializeAccountManagement()
        let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let rootDir = tempRoot.appendingPathComponent("z3a-mops-rm-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: rootDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: rootDir) }
        let enc = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)
        let postbox = try host.first(openPostbox(
            basePath: rootDir.appendingPathComponent("postbox").path,
            seedConfiguration: telegramPostboxSeedConfiguration,
            encryptionParameters: enc,
            timestampForAbsoluteTimeBasedOperations: 7200,
            isMainProcess: true,
            isTemporary: false,
            isReadOnly: false,
            useCopy: false,
            useCaches: false,
            removeDatabaseOnError: false
        ) |> mapToSignal { r -> Signal<Postbox, NoError> in
            if case let .postbox(p) = r { return .single(p) }
            return .complete()
        })
        let engine = ScriptedEngine()
        let network = Network.makeForTesting(engine: engine, basePath: rootDir.path, encryptionProvider: SessionContractEncryptionProvider())
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let (dir, mgr) = z3aManagedTempAccountManager("rm")
        defer {
            host.drainManager(mgr)
            try? FileManager.default.removeItem(at: dir)
            _ = try? host.first(postbox.transaction { _ in true })
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        let accountPeerId = PeerId(1000)
        _ = try host.first(postbox.transaction { tx -> Bool in
            tx.setState(AuthorizedAccountState(
                isTestingEnvironment: true,
                masterDatacenterId: 2,
                peerId: accountPeerId,
                state: AuthorizedAccountState.State(pts: 10, qts: 1, date: 100, seq: 1),
                invalidatedChannels: []
            ))
            updatePeersCustom(transaction: tx, peers: [host.fixtureUser(801)], update: { _, updated in updated })
            return true
        })
        engine.enqueue("updates.getDifference", [.value(z3aEmptyDiff()), .value(z3aEmptyDiff())])
        let existingPeer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(801))
        let missingPeer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(802))
        let oldSm = AccountStateManager(
            accountPeerId: accountPeerId,
            accountManager: mgr,
            postbox: postbox,
            network: network,
            callSessionManager: nil,
            shouldKeepOnlinePresence: .single(false),
            applicationInForeground: .single(false),
            peerInputActivityManager: nil,
            auxiliaryMethods: auxiliary,
            ignoresShortSentMessages: false,
            syncCoreVariant: .old
        )
        _ = try host.first(postbox.transaction { tx -> Bool in
            tx.operationLogAddEntry(
                peerId: existingPeer,
                tag: OperationLogTags.CloudChatRemoveMessages,
                tagLocalIndex: .automatic,
                tagMergedIndex: .automatic,
                contents: SynchronizePinnedChatsOperation(previousItemIds: [])
            )
            return true
        })
        let oldDisp = managedCloudChatRemoveMessagesOperations(
            postbox: postbox,
            network: network,
            stateManager: oldSm,
            mainApp: false
        ).start()
        let deadline1 = Date().addingTimeInterval(20.0)
        while Date() < deadline1 {
            let empty = try host.first(postbox.transaction { tx -> Bool in
                var found = false
                tx.operationLogEnumerateEntries(peerId: existingPeer, tag: OperationLogTags.CloudChatRemoveMessages, { _ in
                    found = true
                    return false
                })
                return !found
            })
            if empty { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        oldDisp.dispose()
        let sm = AccountStateManager(
            accountPeerId: accountPeerId,
            accountManager: mgr,
            postbox: postbox,
            network: network,
            callSessionManager: nil,
            shouldKeepOnlinePresence: .single(false),
            applicationInForeground: .single(false),
            peerInputActivityManager: nil,
            auxiliaryMethods: auxiliary,
            ignoresShortSentMessages: false,
            syncCoreVariant: .core
        )
        _ = try host.first(postbox.transaction { tx -> Bool in
            tx.operationLogAddEntry(
                peerId: missingPeer,
                tag: OperationLogTags.CloudChatRemoveMessages,
                tagLocalIndex: .automatic,
                tagMergedIndex: .automatic,
                contents: CloudChatRemoveMessagesOperation(messageIds: [MessageId(peerId: missingPeer, namespace: Namespaces.Message.Cloud, id: 1)], threadId: nil, type: .forLocalPeer)
            )
            tx.operationLogAddEntry(
                peerId: existingPeer,
                tag: OperationLogTags.CloudChatRemoveMessages,
                tagLocalIndex: .automatic,
                tagMergedIndex: .automatic,
                contents: SynchronizePinnedChatsOperation(previousItemIds: [])
            )
            return true
        })
        let coreDisp = managedCloudChatRemoveMessagesOperations(
            postbox: postbox,
            network: network,
            stateManager: sm,
            mainApp: true
        ).start()
        sm.reset()
        let deadline2 = Date().addingTimeInterval(20.0)
        while Date() < deadline2 {
            let done = try host.first(postbox.transaction { tx -> Bool in
                var n = 0
                tx.operationLogEnumerateEntries(peerId: missingPeer, tag: OperationLogTags.CloudChatRemoveMessages, { _ in n += 1; return true })
                tx.operationLogEnumerateEntries(peerId: existingPeer, tag: OperationLogTags.CloudChatRemoveMessages, { _ in n += 1; return true })
                return n == 0
            })
            if done { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        coreDisp.dispose()
        result = ["deleteRequests": engine.payloads("messages.deleteMessages").count]
        return result
    case "pinnedAndStickerWrongAndErrors":
        var result: [String: Any] = [:]
        try host.withAccount { account, engine in
            let (dir, mgr) = z3aManagedTempAccountManager("pin")
            defer {
                host.drainManager(mgr)
                try? FileManager.default.removeItem(at: dir)
            }
            try z3aAuthorize(account, host: host)
            engine.enqueue("updates.getDifference", [.value(z3aEmptyDiff())])
            engine.enqueue("messages.getPinnedDialogs", [.rpcError(400, "FROZEN_METHOD_INVALID")])
            engine.enqueue("messages.getPinnedSavedDialogs", [.rpcError(400, "FROZEN_METHOD_INVALID")])
            let tapped = Atomic<[String]>(value: [])
            let prevTags = Logger.shared.tapTags
            let prevTap = Logger.shared.tap
            Logger.shared.tapTags = ["SynchronizePinnedChats"]
            Logger.shared.tap = { _, line in
                _ = tapped.modify { $0 + [line] }
            }
            defer {
                Logger.shared.tapTags = prevTags
                Logger.shared.tap = prevTap
            }
            let rootPeer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(0))
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.operationLogAddEntry(
                    peerId: rootPeer,
                    tag: OperationLogTags.SynchronizePinnedChats,
                    tagLocalIndex: .automatic,
                    tagMergedIndex: .automatic,
                    contents: CloudChatRemoveMessagesOperation(messageIds: [], threadId: nil, type: .forLocalPeer)
                )
                tx.operationLogAddEntry(
                    peerId: rootPeer,
                    tag: OperationLogTags.SynchronizePinnedChats,
                    tagLocalIndex: .automatic,
                    tagMergedIndex: .automatic,
                    contents: SynchronizePinnedChatsOperation(previousItemIds: [])
                )
                tx.operationLogAddEntry(
                    peerId: rootPeer,
                    tag: OperationLogTags.SynchronizePinnedSavedChats,
                    tagLocalIndex: .automatic,
                    tagMergedIndex: .automatic,
                    contents: SynchronizePinnedChatsOperation(previousItemIds: [])
                )
                tx.operationLogAddEntry(
                    peerId: rootPeer,
                    tag: OperationLogTags.SynchronizeInstalledStickerPacks,
                    tagLocalIndex: .automatic,
                    tagMergedIndex: .automatic,
                    contents: SynchronizePinnedChatsOperation(previousItemIds: [])
                )
                return true
            })
            let d1 = managedSynchronizePinnedChatsOperations(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager, tag: OperationLogTags.SynchronizePinnedChats).start()
            let d2 = managedSynchronizePinnedChatsOperations(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: account.stateManager, tag: OperationLogTags.SynchronizePinnedSavedChats).start()
            let d3 = managedSynchronizeInstalledStickerPacksOperations(postbox: account.postbox, network: account.network, stateManager: account.stateManager, namespace: .stickers).start()
            let deadline1 = Date().addingTimeInterval(20.0)
            while Date() < deadline1 {
                let done = try host.first(account.postbox.transaction { tx -> Bool in
                    var n = 0
                    tx.operationLogEnumerateEntries(peerId: rootPeer, tag: OperationLogTags.SynchronizePinnedChats, { _ in n += 1; return true })
                    tx.operationLogEnumerateEntries(peerId: rootPeer, tag: OperationLogTags.SynchronizePinnedSavedChats, { _ in n += 1; return true })
                    tx.operationLogEnumerateEntries(peerId: rootPeer, tag: OperationLogTags.SynchronizeInstalledStickerPacks, { _ in n += 1; return true })
                    return n == 0
                })
                if done { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            d1.dispose()
            d2.dispose()
            d3.dispose()
            let sm = AccountStateManager(
                accountPeerId: account.peerId,
                accountManager: mgr,
                postbox: account.postbox,
                network: account.network,
                callSessionManager: nil,
                shouldKeepOnlinePresence: .single(false),
                applicationInForeground: .single(false),
                peerInputActivityManager: nil,
                auxiliaryMethods: account.auxiliaryMethods,
                ignoresShortSentMessages: false,
                syncCoreVariant: .core
            )
            _ = try host.first(account.postbox.transaction { tx -> Bool in
                tx.operationLogAddEntry(
                    peerId: rootPeer,
                    tag: OperationLogTags.SynchronizePinnedChats,
                    tagLocalIndex: .automatic,
                    tagMergedIndex: .automatic,
                    contents: CloudChatRemoveMessagesOperation(messageIds: [], threadId: nil, type: .forLocalPeer)
                )
                tx.operationLogAddEntry(
                    peerId: rootPeer,
                    tag: OperationLogTags.SynchronizeInstalledStickerPacks,
                    tagLocalIndex: .automatic,
                    tagMergedIndex: .automatic,
                    contents: SynchronizePinnedChatsOperation(previousItemIds: [])
                )
                return true
            })
            let c1 = managedSynchronizePinnedChatsOperations(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, stateManager: sm, tag: OperationLogTags.SynchronizePinnedChats).start()
            let c2 = managedSynchronizeInstalledStickerPacksOperations(postbox: account.postbox, network: account.network, stateManager: sm, namespace: .stickers).start()
            sm.reset()
            let deadline2 = Date().addingTimeInterval(20.0)
            while Date() < deadline2 {
                let done = try host.first(account.postbox.transaction { tx -> Bool in
                    var n = 0
                    tx.operationLogEnumerateEntries(peerId: rootPeer, tag: OperationLogTags.SynchronizePinnedChats, { _ in n += 1; return true })
                    tx.operationLogEnumerateEntries(peerId: rootPeer, tag: OperationLogTags.SynchronizeInstalledStickerPacks, { _ in n += 1; return true })
                    return n == 0
                })
                if done { break }
                Thread.sleep(forTimeInterval: 0.01)
            }
            c1.dispose()
            c2.dispose()
            let lines = tapped.with { $0 }
            result = [
                "pinnedReq": engine.payloads("messages.getPinnedDialogs").count,
                "savedPinnedReq": engine.payloads("messages.getPinnedSavedDialogs").count,
                "loggedPinned": lines.contains(where: { $0.contains("messages.getPinnedDialogs 0") }),
                "loggedSaved": lines.contains(where: { $0.contains("messages.getPinnedSavedDialogs") })
            ]
        }
        return result
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
