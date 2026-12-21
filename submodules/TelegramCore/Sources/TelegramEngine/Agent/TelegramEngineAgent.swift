import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi

public struct EngineAgentProvider: Codable, Equatable {
    public let id: String
    public let title: String
    public let vendor: String
    public let keyUrl: String
    public let modelsSearchable: Bool
    public let iconEmojiId: Int64?

    public init(id: String, title: String, vendor: String, keyUrl: String, modelsSearchable: Bool, iconEmojiId: Int64?) {
        self.id = id
        self.title = title
        self.vendor = vendor
        self.keyUrl = keyUrl
        self.modelsSearchable = modelsSearchable
        self.iconEmojiId = iconEmojiId
    }
}

public struct EngineAgentProviderKey: Codable, Equatable {
    public let provider: String
    public let keyLast4: String
    public let dateConnected: Int32

    public init(provider: String, keyLast4: String, dateConnected: Int32) {
        self.provider = provider
        self.keyLast4 = keyLast4
        self.dateConnected = dateConnected
    }
}

public struct EngineAgentModel: Equatable {
    public let id: String
    public let name: String
    public let description: String?
    public let iconEmojiId: Int64?
    public let effortSupported: Bool

    public init(id: String, name: String, description: String?, iconEmojiId: Int64?, effortSupported: Bool) {
        self.id = id
        self.name = name
        self.description = description
        self.iconEmojiId = iconEmojiId
        self.effortSupported = effortSupported
    }
}

public struct EngineAgentModelsPage: Equatable {
    public let models: [EngineAgentModel]
    public let nextOffset: String?

    public init(models: [EngineAgentModel], nextOffset: String?) {
        self.models = models
        self.nextOffset = nextOffset
    }
}

public enum EngineAgentEffort: String, CaseIterable {
    case fast
    case medium
    case expert
    case ultra
}

public struct EngineAgentSettings: Codable, Equatable {
    public let keys: [EngineAgentProviderKey]
    public let activeProvider: String?
    public let model: String?
    public let modelName: String?
    private let effortValue: String?
    private let supportsEffort: Bool?

    public var effort: EngineAgentEffort? {
        return self.effortValue.flatMap(EngineAgentEffort.init(rawValue:))
    }

    public var effortSupported: Bool {
        return self.supportsEffort == true
    }

    public init(keys: [EngineAgentProviderKey], activeProvider: String?, model: String? = nil, modelName: String? = nil, effort: EngineAgentEffort? = nil, effortSupported: Bool = false) {
        self.keys = keys
        self.activeProvider = activeProvider
        self.model = model
        self.modelName = modelName
        self.effortValue = effort?.rawValue
        self.supportsEffort = effortSupported ? true : nil
    }
}

public enum EngineAgentError: Error, Equatable {
    case notAvailable
    case keyInvalid
    case keyMissing
    case providerUnavailable
    case providerInvalid
    case modelInvalid
    case effortInvalid
    case generic
}

/// Whether this build talks the agent API (`TELEGRAM_AGENT_API`, defined in TelegramCore's `BUILD` and
/// `Package.swift`). When the condition is off nothing is sent, every request fails with `.notAvailable`,
/// `updateAgentSettings` is not decoded, and the app shows no agent bot's provider rows (`peerInfoScreenData`;
/// `submodules/TelegramApi/CLAUDE.md`, "Parking an API").
#if TELEGRAM_AGENT_API
public let agentApiIsAvailable = true
#else
public let agentApiIsAvailable = false
#endif

#if TELEGRAM_AGENT_API
extension EngineAgentProvider {
    init(apiProvider: Api.agent.Provider) {
        switch apiProvider {
        case let .agentProvider(data):
            self.init(id: data.id, title: data.title, vendor: data.vendor, keyUrl: data.keyUrl, modelsSearchable: (data.flags & (1 << 0)) != 0, iconEmojiId: data.iconEmojiId)
        }
    }
}

extension EngineAgentSettings {
    init(apiSettings: Api.agent.Settings) {
        switch apiSettings {
        case let .settings(data):
            self.init(keys: data.keys.map { key in
                switch key {
                case let .providerKey(keyData):
                    return EngineAgentProviderKey(provider: keyData.provider, keyLast4: keyData.keyLast4, dateConnected: keyData.dateConnected)
                }
            }, activeProvider: data.activeProvider, model: data.model, modelName: data.modelName, effort: data.effort.flatMap(EngineAgentEffort.init(rawValue:)), effortSupported: (data.flags & (1 << 4)) != 0)
        }
    }
}

private func agentError(_ error: MTRpcError) -> EngineAgentError {
    return agentError(description: error.errorDescription)
}

private func agentError(description: String?) -> EngineAgentError {
    switch description {
    case "AGENT_NOT_AVAILABLE":
        return .notAvailable
    case "AGENT_KEY_INVALID":
        return .keyInvalid
    case "AGENT_KEY_MISSING":
        return .keyMissing
    case "AGENT_PROVIDER_UNAVAILABLE":
        return .providerUnavailable
    case "AGENT_PROVIDER_INVALID":
        return .providerInvalid
    case "AGENT_MODEL_INVALID":
        return .modelInvalid
    case "AGENT_EFFORT_INVALID":
        return .effortInvalid
    default:
        return .generic
    }
}
#endif

private struct CachedAgentProviders: Codable {
    let hash: Int64
    let providers: [EngineAgentProvider]
}

private func agentSettingsCacheKey() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setInt8(0, value: 0)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedAgent, key: key)
}

private func agentProvidersCacheKey() -> ItemCacheEntryId {
    let key = ValueBoxKey(length: 1)
    key.setInt8(0, value: 1)
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedAgent, key: key)
}

private func storeAgentSettings(postbox: Postbox, settings: EngineAgentSettings) -> Signal<Never, NoError> {
    return postbox.transaction { transaction -> Void in
        if let entry = CodableEntry(settings) {
            transaction.putItemCacheEntry(id: agentSettingsCacheKey(), entry: entry)
        }
    }
    |> ignoreValues
}

/// An `agent.*` request that answers with the settings.
private enum AgentSettingsRequest {
    case getSettings
    case connect(provider: String, key: String)
    case disconnect(provider: String)
    case setActiveProvider(String)
    case setModel(String)
    case setEffort(EngineAgentEffort)
}

private func agentSettingsRequest(network: Network, postbox: Postbox, _ request: AgentSettingsRequest) -> Signal<EngineAgentSettings, EngineAgentError> {
#if TELEGRAM_AGENT_API
    let function: (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.agent.Settings>)
    switch request {
    case .getSettings:
        function = Api.functions.agent.getSettings()
    case let .connect(provider, key):
        function = Api.functions.agent.connect(provider: provider, key: key)
    case let .disconnect(provider):
        function = Api.functions.agent.disconnect(provider: provider)
    case let .setActiveProvider(provider):
        function = Api.functions.agent.setActiveProvider(provider: provider)
    case let .setModel(model):
        function = Api.functions.agent.setModel(model: model)
    case let .setEffort(effort):
        function = Api.functions.agent.setEffort(effort: effort.rawValue)
    }
    let isRefresh: Bool
    if case .getSettings = request {
        isRefresh = true
    } else {
        isRefresh = false
    }
    let cacheKey = agentSettingsCacheKey()
    let beforeRequest: Signal<EngineAgentSettings?, NoError> = isRefresh ? postbox.transaction { transaction in
        transaction.retrieveItemCacheEntry(id: cacheKey)?.get(EngineAgentSettings.self)
    } : .single(nil)
    return beforeRequest
    |> castError(EngineAgentError.self)
    |> mapToSignal { before in
        return network.request(function, automaticFloodWait: false)
        |> mapError(agentError)
        |> timeout(20, queue: .concurrentDefaultQueue(), alternate: .fail(.generic))
        |> mapToSignal { result -> Signal<EngineAgentSettings, EngineAgentError> in
            let settings = EngineAgentSettings(apiSettings: result)
            return postbox.transaction { transaction -> EngineAgentSettings in
                if isRefresh, let current = transaction.retrieveItemCacheEntry(id: cacheKey)?.get(EngineAgentSettings.self), current != before {
                    return current
                }
                if let entry = CodableEntry(settings) {
                    transaction.putItemCacheEntry(id: cacheKey, entry: entry)
                }
                return settings
            }
            |> castError(EngineAgentError.self)
        }
    }
#else
    // Parked (TELEGRAM_AGENT_API off): nothing is sent.
    return .fail(.notAvailable)
#endif
}

private func agentModels(network: Network, provider: String, query: String?, offset: String?, limit: Int32) -> Signal<EngineAgentModelsPage, EngineAgentError> {
#if TELEGRAM_AGENT_API
    let query = query?.trimmingCharacters(in: .whitespacesAndNewlines)
    let queryValue = query.flatMap { $0.isEmpty ? nil : $0 }
    let offsetValue = offset.flatMap { $0.isEmpty ? nil : $0 }
    let flags: Int32 = (queryValue == nil ? 0 : 1 << 0) | (offsetValue == nil ? 0 : 1 << 1)
    return network.request(Api.functions.agent.getModels(flags: flags, provider: provider, query: queryValue, offset: offsetValue, limit: limit <= 0 ? 20 : min(limit, 50)), automaticFloodWait: false)
    |> mapError(agentError)
    |> timeout(20, queue: .concurrentDefaultQueue(), alternate: .fail(.generic))
    |> map { result -> EngineAgentModelsPage in
        switch result {
        case let .models(data):
            return EngineAgentModelsPage(models: data.models.map { model in
                switch model {
                case let .agentModel(model):
                    return EngineAgentModel(id: model.id, name: model.name, description: model.description, iconEmojiId: model.iconEmojiId, effortSupported: (model.flags & (1 << 2)) != 0)
                }
            }, nextOffset: data.nextOffset.flatMap { $0.isEmpty ? nil : $0 })
        }
    }
#else
    return .fail(.notAvailable)
#endif
}

private func refreshAgentProviders(network: Network, postbox: Postbox) -> Signal<Never, NoError> {
#if TELEGRAM_AGENT_API
    return postbox.transaction { transaction -> CachedAgentProviders? in
        return transaction.retrieveItemCacheEntry(id: agentProvidersCacheKey())?.get(CachedAgentProviders.self)
    }
    |> mapToSignal { cached -> Signal<Never, NoError> in
        return network.request(Api.functions.agent.getProviders(hash: cached?.hash ?? 0))
        |> map(Optional.init)
        |> `catch` { _ -> Signal<Api.agent.Providers?, NoError> in
            return .single(nil)
        }
        |> mapToSignal { result -> Signal<Never, NoError> in
            guard let result else {
                return .complete()
            }
            switch result {
            case .providersNotModified:
                return .complete()
            case let .providers(data):
                let providers = data.providers.map(EngineAgentProvider.init(apiProvider:))
                return postbox.transaction { transaction -> Void in
                    if let entry = CodableEntry(CachedAgentProviders(hash: data.hash, providers: providers)) {
                        transaction.putItemCacheEntry(id: agentProvidersCacheKey(), entry: entry)
                    }
                }
                |> ignoreValues
            }
        }
    }
#else
    // Parked (TELEGRAM_AGENT_API off): nothing to refresh.
    return .complete()
#endif
}

/// The agent's provider keys as the profile of an agent bot shows them. The state is read from the cache, so it is
/// there at once on a second open; creating a context refreshes it from the server, and every change (this context's
/// own calls and `updateAgentSettings` from other sessions) is written back to the cache.
public final class AgentSettingsContext {
    public struct State: Equatable {
        /// nil until the settings were loaded at least once.
        public var settings: EngineAgentSettings?
        /// nil until the provider catalog was loaded at least once.
        public var providers: [EngineAgentProvider]?
        public var loadFailed: Bool
    }

    private let network: Network
    private let postbox: Postbox
    private let settingsUpdates = MetaDisposable()
    private let reloadDisposable = MetaDisposable()
    private let providersDisposable = MetaDisposable()
    private let loadFailed = ValuePromise(false, ignoreRepeated: true)

    public var state: Signal<State, NoError> {
        return AgentSettingsContext.state(postbox: self.postbox, loadFailed: self.loadFailed.get())
    }

    private static func state(postbox: Postbox, loadFailed: Signal<Bool, NoError>) -> Signal<State, NoError> {
        let settingsKey = PostboxViewKey.cachedItem(agentSettingsCacheKey())
        let providersKey = PostboxViewKey.cachedItem(agentProvidersCacheKey())
        return combineLatest(postbox.combinedView(keys: [settingsKey, providersKey]), loadFailed)
        |> map { views, failed -> State in
            let settings = (views.views[settingsKey] as? CachedItemView)?.value?.get(EngineAgentSettings.self)
            let providers = (views.views[providersKey] as? CachedItemView)?.value?.get(CachedAgentProviders.self)?.providers
            return State(settings: settings, providers: providers, loadFailed: failed)
        }
        |> distinctUntilChanged
    }

    convenience init(account: Account) {
        self.init(network: account.network, postbox: account.postbox, updates: account.stateManager.agentSettingsUpdates())
    }

    init(network: Network, postbox: Postbox, updates: Signal<EngineAgentSettings, NoError>) {
        self.network = network
        self.postbox = postbox
        self.settingsUpdates.set((updates
        |> mapToSignal { settings -> Signal<Never, NoError> in
            return storeAgentSettings(postbox: postbox, settings: settings)
        }).startStrict())

        self.reload()
    }

    deinit {
        self.settingsUpdates.dispose()
        self.reloadDisposable.dispose()
        self.providersDisposable.dispose()
    }

    public func reload() {
        let loadFailed = self.loadFailed
        loadFailed.set(false)
        self.reloadDisposable.set(agentSettingsRequest(network: self.network, postbox: self.postbox, .getSettings).startStrict(error: { _ in
            loadFailed.set(true)
        }))
        self.providersDisposable.set(refreshAgentProviders(network: self.network, postbox: self.postbox).startStrict())
    }

    public func models(provider: String, query: String? = nil, offset: String? = nil, limit: Int32 = 20) -> Signal<EngineAgentModelsPage, EngineAgentError> {
        return agentModels(network: self.network, provider: provider, query: query, offset: offset, limit: limit)
    }

    public func setModel(_ model: String) -> Signal<EngineAgentSettings, EngineAgentError> {
        return agentSettingsRequest(network: self.network, postbox: self.postbox, .setModel(model))
    }

    public func setEffort(_ effort: EngineAgentEffort) -> Signal<EngineAgentSettings, EngineAgentError> {
        return agentSettingsRequest(network: self.network, postbox: self.postbox, .setEffort(effort))
    }

    public func connect(provider: String, key: String) -> Signal<EngineAgentSettings, EngineAgentError> {
        return agentSettingsRequest(network: self.network, postbox: self.postbox, .connect(provider: provider, key: key))
    }

    public func disconnect(provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
        return agentSettingsRequest(network: self.network, postbox: self.postbox, .disconnect(provider: provider))
    }

    public func setActiveProvider(_ provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
        return agentSettingsRequest(network: self.network, postbox: self.postbox, .setActiveProvider(provider))
    }
}

public extension TelegramEngine {
    final class Agent {
        private let account: Account
        private let cachedProviders = Atomic<(hash: Int64, providers: [EngineAgentProvider])?>(value: nil)

        init(account: Account) {
            self.account = account
        }

        public func settingsContext() -> AgentSettingsContext {
            return AgentSettingsContext(account: self.account)
        }

        public func providers() -> Signal<[EngineAgentProvider], EngineAgentError> {
#if TELEGRAM_AGENT_API
            let cache = self.cachedProviders
            let hash = cache.with { $0?.hash } ?? 0
            return self.account.network.request(Api.functions.agent.getProviders(hash: hash))
            |> mapError(agentError)
            |> map { result -> [EngineAgentProvider] in
                switch result {
                case let .providers(data):
                    let providers = data.providers.map(EngineAgentProvider.init(apiProvider:))
                    let _ = cache.swap((data.hash, providers))
                    return providers
                case .providersNotModified:
                    return cache.with { $0?.providers } ?? []
                }
            }
#else
            // Parked (TELEGRAM_AGENT_API off): nothing is sent.
            return .fail(.notAvailable)
#endif
        }

        public func settings() -> Signal<EngineAgentSettings, EngineAgentError> {
            return agentSettingsRequest(network: self.account.network, postbox: self.account.postbox, .getSettings)
        }

        public func connect(provider: String, key: String) -> Signal<EngineAgentSettings, EngineAgentError> {
            return agentSettingsRequest(network: self.account.network, postbox: self.account.postbox, .connect(provider: provider, key: key))
        }

        public func disconnect(provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
            return agentSettingsRequest(network: self.account.network, postbox: self.account.postbox, .disconnect(provider: provider))
        }

        public func setActiveProvider(_ provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
            return agentSettingsRequest(network: self.account.network, postbox: self.account.postbox, .setActiveProvider(provider))
        }

        public func settingsUpdates() -> Signal<EngineAgentSettings, NoError> {
            return self.account.stateManager.agentSettingsUpdates()
        }

        /// The settings as last stored, at once and after every change; nil until they were loaded once. Nothing is
        /// requested: an `AgentSettingsContext` keeps them fresh.
        public func cachedSettings() -> Signal<EngineAgentSettings?, NoError> {
            let key = PostboxViewKey.cachedItem(agentSettingsCacheKey())
            return self.account.postbox.combinedView(keys: [key])
            |> map { views -> EngineAgentSettings? in
                return (views.views[key] as? CachedItemView)?.value?.get(EngineAgentSettings.self)
            }
            |> distinctUntilChanged
        }
    }
}
