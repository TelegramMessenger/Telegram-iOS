#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func z8RuntimeWait(_ label: String, _ condition: () -> Bool) throws {
    let deadline = Date().addingTimeInterval(20)
    while !condition() {
        if Date() >= deadline {
            throw NSError(domain: "Z8AccountRuntime", code: 1, userInfo: [NSLocalizedDescriptionKey: label])
        }
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private let z8RuntimeAuxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })

private var z8RetainedLoggers: [Logger] = []

private let z8RuntimeEncryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: .init(data: Data(count: 32))!, salt: .init(data: Data(count: 16))!)

private func z8RuntimeManager(_ path: String) -> AccountManager<TelegramAccountManagerTypes> {
    AccountManager<TelegramAccountManagerTypes>(basePath: path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
}

private func z8RuntimePostbox(_ path: String, host: OfflineAccountCase) throws -> Postbox {
    try host.first(openPostbox(basePath: path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: z8RuntimeEncryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result {
            return .single(postbox)
        }
        return .complete()
    })
}

func observeLinkedZ8AccountRuntime(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var out: [String: Any] = [:]
    try host.withAccount { harness, engine in
        let network = Network.makeForTesting(engine: engine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let manager = z8RuntimeManager(harness.basePath + "/z8-runtime")
        defer { host.drainManager(manager) }
        let makeAccount: (Postbox, Bool) -> Account = { postbox, supplementary in
            Account(accountManager: manager, id: AccountRecordId(rawValue: 94), basePath: harness.basePath, testingEnvironment: true, postbox: postbox, network: network, networkArguments: harness.networkArguments, peerId: harness.peerId, auxiliaryMethods: z8RuntimeAuxiliary, supplementary: supplementary, isSupportUser: false)
        }
        switch input["kind"] as! String {
        case "lockedPayload":
            let path = harness.basePath + "/z8-locked/postbox"
            let postbox = try z8RuntimePostbox(path, host: host)
            postbox.setCanBeginTransactions(false)
            var account: Account? = makeAccount(postbox, true)
            defer {
                account = nil
                postbox.setCanBeginTransactions(true)
                _ = try? host.first(postbox.transaction { _ in true })
            }
            let payload = try host.first(decryptedNotificationPayload(account: account!, data: Data(repeating: 1, count: 40)))
            out["whileLocked"] = payload.map { Array($0) as Any } ?? NSNull()
            postbox.setCanBeginTransactions(true)
            let key = try host.first(masterNotificationsKey(account: account!, ignoreDisabled: false))
            out["afterUnlock"] = [key.id.count, key.data.count]
        case "standaloneReleased":
            let root = harness.basePath + "/z8-standalone"
            let id = AccountRecordId(rawValue: 503)
            let path = "\(root)/\(accountRecordIdPathName(id))/postbox"
            do {
                let seed = try z8RuntimePostbox(path, host: host)
                _ = try host.first(seed.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: PeerId(1000), state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
                })
            }
            Postbox.sharedQueue.sync {}
            var stateManager: AccountStateManager? = try host.first(standaloneStateManager(accountManager: manager, networkArguments: harness.networkArguments, id: id, encryptionParameters: z8RuntimeEncryption, rootPath: root, auxiliaryMethods: z8RuntimeAuxiliary))
            out["opened"] = stateManager != nil
            weak var postbox: Postbox? = stateManager?.postbox
            let mediaBox = stateManager!.postbox.mediaBox
            let fetch = mediaBox.fetchResource!
            stateManager = nil
            try z8RuntimeWait("standalone postbox released") {
                Postbox.sharedQueue.sync {}
                return postbox == nil
            }
            let events = Atomic<[String]>(value: [])
            let parameters = MediaResourceFetchParameters(tag: nil, info: nil, location: nil, contentType: .other, isRandomAccessAllowed: true)
            let disposable = fetch(LocalFileMediaResource(fileId: 1), .single([(0 ..< 1024, .default)]), parameters).start(next: { _ in
                _ = events.modify { $0 + ["next"] }
            }, error: { _ in
                _ = events.modify { $0 + ["error"] }
            }, completed: {
                _ = events.modify { $0 + ["completed"] }
            })
            disposable.dispose()
            out["afterRelease"] = events.with { $0 }
        case "releasedBeforeSettings":
            let postbox = try z8RuntimePostbox(harness.basePath + "/z8-early/postbox", host: host)
            let gate = DispatchSemaphore(value: 0)
            AccountManager<TelegramAccountManagerTypes>.sharedQueue.justDispatch {
                _ = gate.wait(timeout: .now() + 25.0)
            }
            weak var weakAccount: Account?
            autoreleasepool {
                var account: Account? = makeAccount(postbox, false)
                weakAccount = account
                account = nil
                _ = account
            }
            try z8RuntimeWait("account released") { weakAccount == nil }
            gate.signal()
            AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
            out["released"] = weakAccount == nil
        case "softAuthReset":
            let logPath = harness.basePath + "/z8-logs"
            try FileManager.default.createDirectory(atPath: logPath, withIntermediateDirectories: true)
            var log = Data()
            for record in input["records"] as! [[Any]] {
                let text = Data((record[1] as! String).utf8)
                var marker = UInt64(0xcadebabef00dcafe).littleEndian
                var length = Int32(8 + text.count).littleEndian
                var timestamp = (record[0] as! NSNumber).doubleValue.bitPattern.littleEndian
                withUnsafeBytes(of: &marker) { log.append(contentsOf: $0) }
                withUnsafeBytes(of: &length) { log.append(contentsOf: $0) }
                withUnsafeBytes(of: &timestamp) { log.append(contentsOf: $0) }
                log.append(text)
            }
            try log.write(to: URL(fileURLWithPath: logPath + "/critlog-z8"))
            engine.enqueue("help.saveAppLog", [.value(Data(input["reply"] as! [UInt8])), .rpcError(400, "LOG_REFUSED")])
            var account: Account? = makeAccount(harness.postbox, true)
            defer { account = nil }
            _ = try host.first(harness.postbox.transaction { _ in true })
            let previous = Logger.shared
            let logger = Logger(rootPath: logPath, basePath: logPath)
            logger.logToFile = false
            logger.logToConsole = false
            z8RetainedLoggers.append(logger)
            Logger.setSharedLogger(logger)
            setPostboxLogger({ _ in }, sync: {})
            defer { Logger.setSharedLogger(previous) }
            let expected = (input["expected"] as! NSNumber).intValue
            account!.network.didReceiveSoftAuthResetError?()
            try z8RuntimeWait("log posted") { engine.payloads("help.saveAppLog").count >= expected }
            account!.network.didReceiveSoftAuthResetError?()
            _ = try host.first(logger.collectShortLog())
            _ = try host.first(harness.postbox.transaction { _ in true })
            out["requests"] = engine.payloads("help.saveAppLog").map { Array($0) }
            Logger.setSharedLogger(previous)
            account = makeAccount(harness.postbox, true)
            _ = try host.first(harness.postbox.transaction { _ in true })
            Logger.setSharedLogger(logger)
            setPostboxLogger({ _ in }, sync: {})
            account!.network.didReceiveSoftAuthResetError?()
            try z8RuntimeWait("refused log posted") { engine.payloads("help.saveAppLog").count >= expected * 2 }
            _ = try host.first(harness.postbox.transaction { _ in true })
            out["refused"] = engine.payloads("help.saveAppLog").dropFirst(expected).map { Array($0) }
            try FileManager.default.removeItem(atPath: logPath + "/critlog-z8")
            Logger.setSharedLogger(previous)
            account = makeAccount(harness.postbox, true)
            _ = try host.first(harness.postbox.transaction { _ in true })
            Logger.setSharedLogger(logger)
            setPostboxLogger({ _ in }, sync: {})
            account!.network.didReceiveSoftAuthResetError?()
            _ = try host.first(logger.collectShortLog())
            _ = try host.first(harness.postbox.transaction { _ in true })
            out["withoutLog"] = engine.payloads("help.saveAppLog").count - expected * 2
        case "promoPolling":
            engine.enqueue("updates.getDifference", [.value(Data(input["difference"] as! [UInt8]))])
            let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(555))
            let channel = TelegramChannel(id: channelId, accessHash: .personal(77), title: "Promo", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .left, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
            _ = try host.first(harness.postbox.transaction { transaction in
                transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: harness.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
                updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                transaction.replaceAdditionalChatListItems([PromoChatListItem(peerId: channelId, kind: .proxy)])
            })
            var account: Account? = makeAccount(harness.postbox, false)
            defer {
                account?.shouldBeServiceTaskMaster.set(.single(.never))
                account = nil
                _ = try? host.first(harness.postbox.transaction { _ in true })
            }
            account!.shouldBeServiceTaskMaster.set(.single(.always))
            account!.stateManager.reset()
            try z8RuntimeWait("promo channel polled") { !engine.payloads("updates.getChannelDifference").isEmpty }
            out["polled"] = Array(engine.payloads("updates.getChannelDifference")[0])
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
    return out
}
#endif
