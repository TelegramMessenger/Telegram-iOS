#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private final class ServerConfigBox {
    private let lock = NSLock()
    private var values: [Any] = []

    func append(_ value: Any) {
        self.lock.lock()
        self.values.append(value)
        self.lock.unlock()
    }

    var all: [Any] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.values
    }
}

private func serverConfigNumber(_ value: Any) -> Int32 {
    return (value as! NSNumber).int32Value
}

private func serverConfigOptional(_ value: Any?) -> Any {
    return value ?? NSNull()
}

private func serverConfigJson(_ value: JSON) -> Any {
    switch value {
    case .null: return NSNull()
    case let .number(number): return number
    case let .string(string): return string
    case let .bool(flag): return flag
    case let .array(items): return items.map(serverConfigJson)
    case let .dictionary(fields): return fields.mapValues(serverConfigJson)
    }
}

private func serverConfigApp(_ configuration: AppConfiguration) -> Any {
    return [configuration.hash, configuration.data.map(serverConfigJson) ?? NSNull()] as [Any]
}

private func serverConfigOutcome(_ outcome: RefreshOutcome) -> Any {
    switch outcome {
    case let .answered(nextMillis): return ["answered", serverConfigOptional(nextMillis)] as [Any]
    case .refused: return "refused"
    case .failed: return "failed"
    }
}

private func serverConfigPremium(_ transaction: Transaction) -> Any {
    guard let value = transaction.getPreferencesEntry(key: PreferencesKeys.premiumPromo)?.get(PremiumPromoConfiguration.self) else {
        return NSNull()
    }
    let videos = value.videos.keys.sorted().map { key -> Any in
        return [key, value.videos[key]!.fileId.id, value.videos[key]!.fileName ?? ""] as [Any]
    }
    let options = value.premiumProductOptions.map { option -> Any in
        return [option.isCurrent, option.months, option.currency, option.amount, option.botUrl, serverConfigOptional(option.transactionId), option.availableForUpgrade, serverConfigOptional(option.storeProductId)] as [Any]
    }
    let entities = value.statusEntities.map { entity -> Any in
        return [entity.range.lowerBound, entity.range.upperBound, String(describing: entity.type)] as [Any]
    }
    return ["status": value.status, "entities": entities, "videos": videos, "options": options] as [String: Any]
}

private func serverConfigStored(_ transaction: Transaction) -> [String: Any] {
    let limits = currentLimitsConfiguration(transaction: transaction)
    let bots = currentSearchBotsConfiguration(transaction: transaction)
    var result: [String: Any] = [:]
    result["limits"] = [limits.maxGroupMemberCount, limits.maxSupergroupMemberCount, limits.maxMessageForwardBatchSize, limits.maxRecentStickerCount, limits.maxMessageEditingInterval, limits.canRemoveIncomingMessagesInPrivateChats, limits.maxMessageRevokeInterval, limits.maxMessageRevokeIntervalInPrivateChats] as [Any]
    result["searchBots"] = [serverConfigOptional(bots.imageBotUsername), serverConfigOptional(bots.gifBotUsername), serverConfigOptional(bots.venueBotUsername)]
    result["autologin"] = serverConfigOptional(currentLinksConfiguration(transaction: transaction).autologinToken)
    if let settings = transaction.getPreferencesEntry(key: PreferencesKeys.reactionSettings)?.get(ReactionSettings.self) {
        switch settings.quickReaction {
        case let .builtin(value): result["quickReaction"] = ["builtin", value] as [Any]
        case let .custom(fileId): result["quickReaction"] = ["custom", fileId] as [Any]
        case .stars: result["quickReaction"] = ["stars"]
        }
    } else {
        result["quickReaction"] = NSNull()
    }
    result["webDocumentsDatacenter"] = serverConfigOptional(transaction.getPreferencesEntry(key: PreferencesKeys.remoteStorageConfiguration)?.get(RemoteStorageConfiguration.self)?.webDocumentsHostDatacenterId)
    result["suggested"] = transaction.getPreferencesEntry(key: PreferencesKeys.suggestedLocalization)?.get(SuggestedLocalizationEntry.self).map { [$0.languageCode, $0.isSeen] as [Any] } ?? NSNull()
    result["network"] = transaction.getPreferencesEntry(key: PreferencesKeys.networkSettings)?.get(NetworkSettings.self).map { [$0.reducedBackupDiscoveryTimeout, serverConfigOptional($0.applicationUpdateUrlPrefix)] as [Any] } ?? NSNull()
    result["autoremove"] = transaction.getPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings)?.get(GlobalMessageAutoremoveTimeoutSettings.self).map { [serverConfigOptional($0.messageAutoremoveTimeout)] as [Any] } ?? NSNull()
    var operations = 0
    transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeLocalizationUpdates, { _ in
        operations += 1
        return true
    })
    result["localizationOperations"] = operations
    result["appConfig"] = serverConfigApp(currentAppConfiguration(transaction: transaction))
    result["transcriptionCooldown"] = transaction.getPreferencesEntry(key: PreferencesKeys.audioTranscriptionTrialState)?.get(AudioTranscription.TrialState.self).map { [serverConfigOptional($0.cooldownUntilTime)] as [Any] } ?? NSNull()
    result["premium"] = serverConfigPremium(transaction)
    return result
}

private func serverConfigReplies(_ input: [String: Any], _ engine: ScriptedEngine) {
    for (method, values) in input["replies"] as? [String: [Any]] ?? [:] {
        engine.enqueue(method, values.map { value -> ScriptedEngine.Reply in
            if let error = value as? String {
                return .error(error)
            }
            if let failure = value as? [String: Any] {
                return .rpcError(serverConfigNumber(failure["code"]!), failure["error"] as! String)
            }
            return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
        })
    }
}

func observeLinkedManagedServerConfig(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("server-config-\(UUID().uuidString)")
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer {
            host.drainManager(manager)
            try? FileManager.default.removeItem(at: directory)
        }
        let held = input["held"] as? [String: Any] ?? [:]
        let heldDeadline = Date().addingTimeInterval(10.0)
        while Date() < heldDeadline && held.contains(where: { engine.payloads($0.key).count < Int(serverConfigNumber($0.value)) }) {
            Thread.sleep(forTimeInterval: 0.01)
        }
        serverConfigReplies(input, engine)
        let seed = input["seed"] as? [String: Any] ?? [:]
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            if let suggested = seed["suggested"] as? [Any] {
                transaction.setPreferencesEntry(key: PreferencesKeys.suggestedLocalization, value: PreferencesEntry(SuggestedLocalizationEntry(languageCode: suggested[0] as! String, isSeen: suggested[1] as! Bool)))
            }
            if let timeout = seed["autoremove"] {
                transaction.setPreferencesEntry(key: PreferencesKeys.globalMessageAutoremoveTimeoutSettings, value: PreferencesEntry(GlobalMessageAutoremoveTimeoutSettings(messageAutoremoveTimeout: serverConfigNumber(timeout))))
            }
            if let app = seed["appConfig"] as? [Any] {
                updateAppConfiguration(transaction: transaction, { _ in
                    return AppConfiguration(data: .dictionary(["seeded": .string(app[1] as! String)]), hash: serverConfigNumber(app[0]))
                })
            }
            if let cooldown = seed["cooldown"] {
                _internal_updateAudioTranscriptionTrialState(transaction: transaction, { $0.withUpdatedCooldownUntilTime(serverConfigNumber(cooldown)) })
            }
        })
        if let localization = seed["localization"] as? [Any] {
            func component(_ code: String, _ version: Any) -> LocalizationComponent {
                return LocalizationComponent(languageCode: code, localizedName: code, localization: Localization(version: serverConfigNumber(version), entries: []), customPluralizationCode: nil)
            }
            _ = try host.first(manager.transaction { transaction -> Void in
                transaction.updateSharedData(SharedDataKeys.localizationSettings, { _ in
                    let secondary = localization[1] is NSNull ? nil : component("base", localization[1])
                    return PreferencesEntry(LocalizationSettings(primaryComponent: component("primary", localization[0]), secondaryComponent: secondary))
                })
            })
        }

        func stored() throws -> [String: Any] {
            return try host.first(account.postbox.transaction(serverConfigStored))
        }
        func settle(_ seconds: Double) throws {
            Thread.sleep(forTimeInterval: seconds)
            host.drainManager(manager)
            _ = try stored()
        }
        func waitRequests(_ counts: [String: Any]) {
            let deadline = Date().addingTimeInterval(10.0)
            while Date() < deadline && counts.contains(where: { engine.payloads($0.key).count < Int(serverConfigNumber($0.value)) }) {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
        func snapshot() throws -> Data {
            return try JSONSerialization.data(withJSONObject: try stored(), options: [.sortedKeys])
        }

        let confirmed = ServerConfigBox()
        let confirm: (AppConfiguration) -> Signal<Void, NoError> = { configuration in
            confirmed.append(serverConfigApp(configuration))
            return .complete()
        }
        let before = try snapshot()
        let action = input["action"] as! String
        var disposable: Disposable?
        switch action {
        case "config":
            disposable = managedConfigurationUpdates(accountManager: manager, postbox: account.postbox, network: account.network).start()
        case "appConfig":
            disposable = managedAppConfigurationUpdates(postbox: account.postbox, network: account.network, confirmed: input["confirm"] as? Bool == false ? nil : confirm).start()
        case "premium":
            disposable = managedPremiumPromoConfigurationUpdates(accountPeerId: account.peerId, postbox: account.postbox, network: account.network).start()
        case "appConfigOnce":
            let outcome = try host.first(updateAppConfigurationOnceReporting(postbox: account.postbox, network: account.network, sendsHash: input["sendsHash"] as! Bool, confirmed: input["confirm"] as? Bool == false ? nil : confirm))
            result["outcome"] = serverConfigOutcome(outcome)
        case "premiumOnce":
            var outcomes: [Any] = []
            for _ in 0 ..< serverConfigNumber(input["times"] ?? 1) {
                outcomes.append(serverConfigOutcome(try host.first(synchronizePremiumPromoOnce(accountPeerId: account.peerId, postbox: account.postbox, network: account.network))))
            }
            result["outcomes"] = outcomes
        case "premiumPublic":
            let values = ServerConfigBox()
            let completed = DispatchSemaphore(value: 0)
            let task = updatePremiumPromoConfigurationOnce(account: account).start(next: { _ in
                values.append("next")
            }, completed: {
                values.append("completed")
                completed.signal()
            })
            _ = completed.wait(timeout: .now() + 10.0)
            task.dispose()
            result["events"] = values.all
        default:
            break
        }
        if disposable != nil {
            waitRequests(input["requests"] as! [String: Any])
            if input["changes"] as? Bool != false {
                let deadline = Date().addingTimeInterval(10.0)
                while Date() < deadline, try snapshot() == before {
                    Thread.sleep(forTimeInterval: 0.01)
                }
            }
            try settle(0.6)
        }
        disposable?.dispose()
        result["stored"] = try stored()
        result["confirmed"] = confirmed.all
        if let ids = input["datacenters"] as? [Any] {
            result["datacenters"] = ids.map { id -> Any in
                let addresses = account.network.context.addressSetForDatacenter(withId: Int(serverConfigNumber(id))).addressList.compactMap { $0 as? MTDatacenterAddress }
                return addresses.map { address -> Any in
                    return [serverConfigOptional(address.ip), address.port, address.preferForMedia, address.restrictToTcp, address.cdn, address.preferForProxy, address.secret.map { $0.map { String(format: "%02x", $0) }.joined() as Any } ?? NSNull()] as [Any]
                }
            }
            result["reducedBackupDiscovery"] = serverConfigOptional(account.network.context.apiEnvironment.networkSettings?.reducedBackupDiscoveryTimeout)
        }
        result["users"] = try host.first(account.postbox.transaction { transaction -> [Any] in
            return (input["users"] as? [Any] ?? []).map { id -> Any in
                let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value((id as! NSNumber).int64Value))
                return serverConfigOptional((transaction.getPeer(peerId) as? TelegramUser)?.firstName)
            }
        })
        var requests: [String: Any] = [:]
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { $0.map { Int($0) } }
        }
        result["requests"] = requests
    }
    return result
}
#endif
