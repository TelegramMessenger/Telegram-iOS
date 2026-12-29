import Foundation
import SwiftSignalKit
import Postbox

public typealias EnginePreferencesEntry = PreferencesEntry

public extension TelegramEngine {
    final class Preferences {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func get(id: EngineDataBuffer) -> Signal<EnginePreferencesEntry?, NoError> {
            return self.account.postbox.transaction { $0.getPreferencesEntry(key: id) }
        }

        public func updateWithMessages<T>(id: EngineDataBuffer, _ update: @escaping (EnginePreferencesEntry?, (EngineMessage.Id) -> EngineMessage?, (EngineMessage.Id, Int64?) -> OpaqueChatInterfaceState?) -> (EnginePreferencesEntry?, T)) -> Signal<T, NoError> {
            return self.account.postbox.transaction { transaction in
                let (replacement, result) = update(transaction.getPreferencesEntry(key: id), { transaction.getMessage($0).map(EngineMessage.init) }) { id, threadId in
                    let state = threadId.map { transaction.getPeerChatThreadInterfaceState(id.peerId, threadId: $0) } ?? transaction.getPeerChatInterfaceState(id.peerId)
                    return state.flatMap(_internal_decodeStoredChatInterfaceState)
                }
                if let replacement = replacement {
                    transaction.setPreferencesEntry(key: id, value: replacement)
                }
                return result
            }
        }

        public func update(id: ValueBoxKey, _ f: @escaping (PreferencesEntry?) -> PreferencesEntry?) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.updatePreferencesEntry(key: id, { entry in
                    return f(entry)
                })
            }
            |> ignoreValues
        }
    }
}

extension TelegramEngine {
    public static func sharedPreference(accountManager: AccountManager<TelegramAccountManagerTypes>, id: EngineDataBuffer) -> Signal<EnginePreferencesEntry?, NoError> {
        return accountManager.sharedData(keys: [id]) |> map { $0.entries[id] }
    }

    public static func updateSharedPreference(accountManager: AccountManager<TelegramAccountManagerTypes>, id: EngineDataBuffer, _ update: @escaping (EnginePreferencesEntry?) -> EnginePreferencesEntry?) -> Signal<Never, NoError> {
        return accountManager.transaction { $0.updateSharedData(id, update) } |> ignoreValues
    }

    public static func withSharedPreferences<T>(accountManager: AccountManager<TelegramAccountManagerTypes>, _ body: @escaping ((EngineDataBuffer) -> EnginePreferencesEntry?, (EngineDataBuffer, (EnginePreferencesEntry?) -> EnginePreferencesEntry?) -> Void) -> T) -> Signal<T, NoError> {
        return accountManager.transaction { body($0.getSharedData, $0.updateSharedData) }
    }

    public func updateGlobalNotificationSettingsInteractively(_ update: @escaping (GlobalNotificationSettingsSet) -> GlobalNotificationSettingsSet) -> Signal<Void, NoError> {
        return TelegramCore.updateGlobalNotificationSettingsInteractively(postbox: self.account.postbox, update)
    }

    public func updateNetworkSettingsInteractively(_ update: @escaping (NetworkSettings) -> NetworkSettings) -> Signal<Void, NoError> {
        return TelegramCore.updateNetworkSettingsInteractively(postbox: self.account.postbox, network: self.account.network, update)
    }
}

extension TelegramEngineUnauthorized {
    public func networkSettings() -> Signal<NetworkSettings?, NoError> {
        let key = PreferencesKeys.networkSettings
        return self.account.postbox.preferencesView(keys: [key]) |> map { $0.values[key]?.get(NetworkSettings.self) }
    }
}
