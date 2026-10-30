import Foundation
import Postbox
import SwiftSignalKit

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

public struct EngineAgentSettings: Codable, Equatable {
    public let keys: [EngineAgentProviderKey]
    public let activeProvider: String?

    public init(keys: [EngineAgentProviderKey], activeProvider: String?) {
        self.keys = keys
        self.activeProvider = activeProvider
    }
}

public enum EngineAgentError: Error, Equatable {
    case notAvailable
    case keyInvalid
    case keyMissing
    case providerUnavailable
    case generic
}

public final class AgentSettingsContext {
    public struct State: Equatable {
        public var settings: EngineAgentSettings?
        public var providers: [EngineAgentProvider]?
    }

    public var state: Signal<State, NoError> {
        return .single(State(settings: nil, providers: nil))
    }

    init(account: Account) {
    }

    public func reload() {
    }

    public func connect(provider: String, key: String) -> Signal<EngineAgentSettings, EngineAgentError> {
        return .fail(.notAvailable)
    }

    public func disconnect(provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
        return .fail(.notAvailable)
    }

    public func setActiveProvider(_ provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
        return .fail(.notAvailable)
    }
}

public extension TelegramEngine {
    final class Agent {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func settingsContext() -> AgentSettingsContext {
            return AgentSettingsContext(account: self.account)
        }

        public func providers() -> Signal<[EngineAgentProvider], EngineAgentError> {
            return .fail(.notAvailable)
        }

        public func settings() -> Signal<EngineAgentSettings, EngineAgentError> {
            return .fail(.notAvailable)
        }

        public func connect(provider: String, key: String) -> Signal<EngineAgentSettings, EngineAgentError> {
            return .fail(.notAvailable)
        }

        public func disconnect(provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
            return .fail(.notAvailable)
        }

        public func setActiveProvider(_ provider: String) -> Signal<EngineAgentSettings, EngineAgentError> {
            return .fail(.notAvailable)
        }

        public func settingsUpdates() -> Signal<EngineAgentSettings, NoError> {
            return .complete()
        }
    }
}
