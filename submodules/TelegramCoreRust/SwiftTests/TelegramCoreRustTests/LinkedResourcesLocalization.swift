#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func languageInfo(_ info: LocalizationInfo) -> [Any] {
    [info.languageCode, info.baseLanguageCode as Any, info.customPluralizationCode as Any, info.title, info.localizedTitle, info.isOfficial, info.totalStringCount, info.translatedStringCount, info.platformUrl]
}

private func languageEntries(_ entries: [LocalizationEntry]) -> [Any] {
    entries.map { entry -> [Any] in
        switch entry {
        case let .string(key, value):
            return [key, value]
        case let .pluralizedString(key, zero, one, two, few, many, other):
            return [key, zero as Any, one as Any, two as Any, few as Any, many as Any, other]
        }
    }
}

private func languageComponent(_ component: LocalizationComponent) -> [String: Any] {
    [
        "code": component.languageCode,
        "name": component.localizedName,
        "version": component.localization.version,
        "plural": component.customPluralizationCode as Any,
        "entries": languageEntries(component.localization.entries)
    ]
}

private func languageSeedComponent(_ value: [String: Any]) -> LocalizationComponent {
    let entries = (value["entries"] as! [[String]]).map { LocalizationEntry.string(key: $0[0], value: $0[1]) }
    return LocalizationComponent(languageCode: value["code"] as! String, localizedName: value["name"] as! String, localization: Localization(version: (value["version"] as! NSNumber).int32Value, entries: entries), customPluralizationCode: value["plural"] as? String)
}

private func languageCountries(_ countries: [Country]) -> [Any] {
    countries.map { country in
        [country.id, country.name, country.localizedName as Any, country.hidden, country.countryCodes.map { [$0.code, $0.prefixes, $0.patterns] as [Any] }] as [Any]
    }
}

private func languageSaved(_ code: String) -> LocalizationInfo {
    LocalizationInfo(languageCode: code, baseLanguageCode: nil, customPluralizationCode: nil, title: code + " title", localizedTitle: code + " native", isOfficial: false, totalStringCount: 2, translatedStringCount: 1, platformUrl: "u")
}

private func languageData(_ value: Any) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func languageHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func languageReply(_ reply: [String: Any]) -> ScriptedEngine.Reply {
    if let text = reply["error"] as? String {
        return .rpcError((reply["code"] as? NSNumber)?.int32Value ?? 400, text)
    }
    return .value(languageData(reply["value"]!))
}

func observeLinkedResourcesLocalization(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var observations: [Any] = []
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [[String: Any]]] ?? [:] {
            engine.enqueue(method, replies.map(languageReply))
        }
        for (method, reply) in input["routes"] as? [String: [String: Any]] ?? [:] {
            let scripted = languageReply(reply)
            engine.route(method) { _ in scripted }
        }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: account.basePath + "/shared", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let localization = TelegramEngine(account: account).localization
        let login = UnauthorizedAccount(accountManager: manager, networkArguments: account.networkArguments, id: AccountRecordId(rawValue: 2), rootPath: account.basePath, basePath: account.basePath, testingEnvironment: true, postbox: account.postbox, network: account.network, shouldKeepAutoConnection: false)
        let unauthorized = TelegramEngineUnauthorized(account: login).localization
        let loop = MetaDisposable()
        var coreState: AccountStateManager?
        defer {
            loop.dispose()
            withExtendedLifetime(coreState) {}
        }

        func collect<T, E>(_ signal: Signal<T, E>, _ map: @escaping (T) -> Any) throws -> [Any] {
            let values = Atomic<[Any]>(value: [])
            let succeeded = try host.terminal(signal |> afterNext { value in
                let mapped = map(value)
                _ = values.modify { $0 + [mapped] }
            })
            return values.with { $0 } + [succeeded ? "completed" : "failed"]
        }

        func settings() throws -> Any {
            try host.first(manager.transaction { transaction -> Any in
                guard let settings = transaction.getSharedData(SharedDataKeys.localizationSettings)?.get(LocalizationSettings.self) else {
                    return NSNull()
                }
                return [languageComponent(settings.primaryComponent), settings.secondaryComponent.map(languageComponent) as Any] as [Any]
            })
        }

        func listState() throws -> Any {
            try host.first(account.postbox.transaction { transaction -> Any in
                let state = transaction.getPreferencesEntry(key: PreferencesKeys.localizationListState)?.get(LocalizationListState.self) ?? LocalizationListState.defaultSettings
                return [
                    "official": state.availableOfficialLocalizations.map(languageInfo),
                    "saved": state.availableSavedLocalizations.map(languageInfo)
                ] as [String: Any]
            })
        }

        func operationCount() throws -> Int {
            try host.first(account.postbox.transaction { transaction -> Int in
                var count = 0
                transaction.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeLocalizationUpdates, { _ in
                    count += 1
                    return true
                })
                return count
            })
        }

        func wait(_ condition: () throws -> Bool) throws -> Bool {
            let deadline = Date(timeIntervalSinceNow: 12)
            while Date() < deadline {
                if try condition() {
                    return true
                }
                Thread.sleep(forTimeInterval: 0.01)
            }
            return try condition()
        }

        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "enqueue":
                engine.enqueue(step["method"] as! String, (step["replies"] as! [[String: Any]]).map(languageReply))
            case "countries":
                let language = step["language"] as? String
                let force = step["force"] as! Bool
                let signal = (step["unauthorized"] as? Bool ?? false)
                    ? unauthorized.getCountriesList(accountManager: manager, langCode: language, forceUpdate: force)
                    : localization.getCountriesList(accountManager: manager, langCode: language, forceUpdate: force)
                observations.append(try collect(signal, { languageCountries($0) }))
            case "storedCountries":
                observations.append(try host.first(manager.transaction { transaction -> Any in
                    guard let list = transaction.getSharedData(SharedDataKeys.countriesList)?.get(CountriesList.self) else {
                        return NSNull()
                    }
                    return [list.hash, languageCountries(list.countries)] as [Any]
                }))
            case "seen":
                let code = step["language"] as! String
                let signal = (step["unauthorized"] as? Bool ?? false)
                    ? unauthorized.markSuggestedLocalizationAsSeenInteractively(languageCode: code)
                    : localization.markSuggestedLocalizationAsSeenInteractively(languageCode: code)
                _ = try host.first(signal)
                observations.append(try host.first(account.postbox.transaction { transaction -> Any in
                    guard let entry = transaction.getPreferencesEntry(key: PreferencesKeys.suggestedLocalization)?.get(SuggestedLocalizationEntry.self) else {
                        return NSNull()
                    }
                    return [entry.languageCode, entry.isSeen] as [Any]
                }))
            case "suggest":
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.updatePreferencesEntry(key: PreferencesKeys.suggestedLocalization, { _ in
                        PreferencesEntry(SuggestedLocalizationEntry(languageCode: step["language"] as! String, isSeen: false))
                    })
                })
            case "seedList":
                _ = try host.first(updateLocalizationListStateInteractively(postbox: account.postbox, { state in
                    var state = state
                    state.availableOfficialLocalizations = (step["official"] as! [String]).map(languageSaved)
                    state.availableSavedLocalizations = (step["saved"] as! [String]).map(languageSaved)
                    return state
                }))
            case "listState":
                observations.append(try listState())
            case "synchronizeList":
                observations.append(try host.terminal(localization.synchronizedLocalizationListState()))
            case "removeSaved":
                observations.append(try host.terminal(localization.removeSavedLocalization(languageCode: step["language"] as! String)))
            case "suggestedInfo":
                let info: (SuggestedLocalizationInfo) -> Any = { info in
                    [info.languageCode, languageEntries(info.extractedEntries), info.availableLocalizations.map(languageInfo)] as [Any]
                }
                if step["current"] as? Bool ?? false {
                    observations.append(try collect(unauthorized.currentlySuggestedLocalization(extractKeys: step["keys"] as! [String]), { $0.map(info) ?? NSNull() }))
                } else {
                    observations.append(try collect(localization.suggestedLocalizationInfo(languageCode: step["language"] as! String, extractKeys: step["keys"] as! [String]), info))
                }
            case "preview":
                observations.append(try collect(localization.requestLocalizationPreview(identifier: step["language"] as! String), { languageInfo($0) }))
            case "available":
                observations.append(try collect(_internal_availableLocalizations(postbox: account.postbox, network: account.network, allowCached: step["cached"] as! Bool), { $0.map(languageInfo) }))
            case "download":
                observations.append(try collect(_internal_downloadLocalization(network: account.network, languageCode: step["language"] as! String), { [$0.version, languageEntries($0.entries)] as [Any] }))
            case "apply":
                let code = step["language"] as! String
                let signal = (step["unauthorized"] as? Bool ?? false)
                    ? unauthorized.downloadAndApplyLocalization(accountManager: manager, languageCode: code)
                    : localization.downloadAndApplyLocalization(accountManager: manager, languageCode: code)
                observations.append(try collect(signal, { _ in "value" }))
            case "seedSettings":
                _ = try host.first(manager.transaction { transaction in
                    transaction.updateSharedData(SharedDataKeys.localizationSettings, { _ in
                        PreferencesEntry(LocalizationSettings(primaryComponent: languageSeedComponent(step["primary"] as! [String: Any]), secondaryComponent: (step["secondary"] as? [String: Any]).map(languageSeedComponent)))
                    })
                })
            case "settings":
                observations.append(try settings())
            case "tryDifference":
                let difference = Api.parse(Buffer(data: languageData(step["difference"]!))) as! Api.LangPackDifference
                observations.append(try host.first(manager.transaction { transaction in
                    tryApplyingLanguageDifference(transaction: transaction, langCode: step["language"] as! String, difference: difference)
                }))
            case "startSync":
                if step["core"] as! Bool {
                    coreState = AccountStateManager(accountPeerId: account.peerId, accountManager: manager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .core)
                    _ = try host.first(account.postbox.transaction { transaction in
                        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: .init(pts: 1, qts: 0, date: 7200, seq: 0), invalidatedChannels: []))
                    })
                    coreState?.reset()
                }
                loop.set(managedLocalizationUpdatesOperations(accountManager: manager, postbox: account.postbox, network: account.network, stateManager: coreState).start())
            case "stopSync":
                loop.set(nil)
            case "addOperation":
                _ = try host.first(account.postbox.transaction { transaction in
                    addSynchronizeLocalizationUpdatesOperation(transaction: transaction)
                })
            case "operations":
                observations.append(try operationCount())
            case "settle":
                observations.append(try wait { try operationCount() == 0 })
            case "await":
                let method = step["method"] as! String
                observations.append(try wait { engine.payloads(method).count >= (step["count"] as! NSNumber).intValue })
            case "pause":
                Thread.sleep(forTimeInterval: (step["seconds"] as! NSNumber).doubleValue)
            case "requests":
                observations.append(engine.payloads(step["method"] as! String).map(languageHex))
            case "core":
                observations.append(coreState?.usesLeanSyncCore ?? false)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return observations
}
#endif
