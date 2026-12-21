import Foundation
import Postbox
import SwiftSignalKit
import NetworkPrimitives
internal import TelegramApi


public struct AppUpdateInfo: Equatable {
    public let blocking: Bool
    public let version: String
    public let text: String
    public let entities: [MessageTextEntity]
    
    public init(blocking: Bool, version: String, text: String, entities: [MessageTextEntity]) {
        self.blocking = blocking
        self.version = version
        self.text = text
        self.entities = entities
    }
}

extension AppUpdateInfo {
    init?(apiAppUpdate: Api.help.AppUpdate) {
        switch apiAppUpdate {
            case let .appUpdate(appUpdateData):
                let (flags, version, text, entities) = (appUpdateData.flags, appUpdateData.version, appUpdateData.text, appUpdateData.entities)
                self.blocking = (flags & (1 << 0)) != 0
                self.version = version
                self.text = text
                self.entities = messageTextEntitiesFromApiEntities(entities)
            case .noAppUpdate:
                return nil
        }
    }
}

/// One refresh of the app update notice (launch sync time, Part 4b): `help.getAppUpdate`, the notice handed to `apply`
/// (the account's event hub), then the outcome; an error applies nothing.
func synchronizeAppUpdateInfoOnce(network: Network, apply: @escaping (AppUpdateInfo?) -> Void) -> Signal<RefreshOutcome, NoError> {
    return refreshAnswer(network.request(Api.functions.help.getAppUpdate(source: "")))
    |> map { answer -> RefreshOutcome in
        switch answer {
        case let .error(error):
            return refreshOutcome(failure: error)
        case let .value(result):
            apply(AppUpdateInfo(apiAppUpdate: result))
            return .answered(nextMillis: nil)
        }
    }
}

func managedAppUpdateInfo(network: Network, stateManager: AccountStateManager) -> Signal<Never, NoError> {
    let poll = network.request(Api.functions.help.getAppUpdate(source: ""))
    |> retryRequest
    |> mapToSignal { [weak stateManager] result -> Signal<Never, NoError> in
        let updated = AppUpdateInfo(apiAppUpdate: result)
        stateManager?.modifyAppUpdateInfo { _ in
            return updated
        }
        return .complete()
    }
    
    return (poll |> then(.complete() |> suspendAwareDelay(12.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}
