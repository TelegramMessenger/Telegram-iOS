import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


/// One refresh of the auto-download presets (launch sync time, Part 4b): `account.getAutoDownloadSettings`, stored in the
/// app-wide shared data as the loop stores it, then the outcome; an error stores nothing. The loop keeps its own retry.
func synchronizeAutodownloadSettingsOnce(accountManager: AccountManager<TelegramAccountManagerTypes>, network: Network) -> Signal<RefreshOutcome, NoError> {
    return refreshAnswer(network.request(Api.functions.account.getAutoDownloadSettings()))
    |> mapToSignal { answer -> Signal<RefreshOutcome, NoError> in
        switch answer {
        case let .error(error):
            return .single(refreshOutcome(failure: error))
        case let .value(result):
            let store: Signal<RefreshOutcome, NoError> = refreshQuiet(updateAutodownloadSettingsInteractively(accountManager: accountManager, { _ -> AutodownloadSettings in
                return AutodownloadSettings(apiAutodownloadSettings: result)
            })
            |> ignoreValues)
            return store
            |> then(.single(.answered(nextMillis: nil)))
        }
    }
}

func managedAutodownloadSettingsUpdates(accountManager: AccountManager<TelegramAccountManagerTypes>, network: Network) -> Signal<Void, NoError> {
    let poll = Signal<Void, NoError> { subscriber in
        return (network.request(Api.functions.account.getAutoDownloadSettings())
        |> retryRequestIfNotFrozen
        |> mapToSignal { result -> Signal<Void, NoError> in
            guard let result else {
                return .complete()
            }
            return updateAutodownloadSettingsInteractively(accountManager: accountManager, { _ -> AutodownloadSettings in
                return AutodownloadSettings(apiAutodownloadSettings: result)
            })
        }).start(completed: {
            subscriber.putCompletion()
        })
    }
    return (poll |> then(.complete() |> suspendAwareDelay(1.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}

public enum SavedAutodownloadPreset {
    case low
    case medium
    case high 
}

public func saveAutodownloadSettings(account: Account, preset: SavedAutodownloadPreset, settings: AutodownloadPresetSettings) -> Signal<Void, NoError> {
    var flags: Int32 = 0
    switch preset {
        case .low:
            flags |= (1 << 0)
        case .high:
            flags |= (1 << 1)
        default:
            break
    }
    return account.network.request(Api.functions.account.saveAutoDownloadSettings(flags: flags, settings: apiAutodownloadPresetSettings(settings)))
        |> `catch` { _ -> Signal<Api.Bool, NoError> in
            return .complete()
        }
        |> mapToSignal { _ -> Signal<Void, NoError> in
            return .complete()
    }
}
