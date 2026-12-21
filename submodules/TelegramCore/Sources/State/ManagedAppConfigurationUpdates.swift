import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

/// `confirmed` gets the stored configuration once the server confirmed it is current (a new one was
/// stored, or the stored one is not modified).
///
/// `forced` asks with hash 0, so the server answers with the configuration itself and never with
/// `appConfigNotModified` for the hash stored here. `requestError` gets the request's error, if it fails.
func updateAppConfigurationOnce(postbox: Postbox, network: Network, forced: Bool = false, confirmed: ((AppConfiguration) -> Signal<Void, NoError>)? = nil, requestError: Atomic<MTRpcError?>? = nil) -> Signal<Void, NoError> {
    return fetchAppConfiguration(
        storedHash: forced ? .single(0) : postbox.transaction { transaction -> Int32 in
            return currentAppConfiguration(transaction: transaction).hash
        },
        request: { hash in
            return network.request(Api.functions.help.getAppConfig(hash: hash))
            |> map(Optional.init)
            |> `catch` { error -> Signal<Api.help.AppConfig?, NoError> in
                let _ = requestError?.swap(error)
                return .single(nil)
            }
        },
        store: { data, hash in
            return postbox.transaction { transaction -> AppConfiguration? in
                guard let data = JSON(apiJson: data) else {
                    return nil
                }
                updateAppConfiguration(transaction: transaction, { configuration -> AppConfiguration in
                    var configuration = configuration
                    configuration.data = data
                    configuration.hash = hash
                    return configuration
                })
                
                if let audioTranscriptionCooldownUntilTimestamp = data["transcribe_audio_trial_cooldown_until"] as? Double {
                    _internal_updateAudioTranscriptionTrialState(transaction: transaction, { $0.withUpdatedCooldownUntilTime(Int32(audioTranscriptionCooldownUntilTimestamp)) })
                } else {
                    _internal_updateAudioTranscriptionTrialState(transaction: transaction, { $0.withUpdatedCooldownUntilTime(nil) })
                }
                return currentAppConfiguration(transaction: transaction)
            }
        },
        stored: postbox.transaction { transaction -> AppConfiguration in
            return currentAppConfiguration(transaction: transaction)
        },
        confirmed: confirmed
    )
}

/// `updateAppConfigurationOnce` with its storage and request passed in. `request` answers nil on an
/// error, `store` nil when the configuration cannot be parsed; neither confirms anything.
func fetchAppConfiguration(storedHash: Signal<Int32, NoError>, request: @escaping (Int32) -> Signal<Api.help.AppConfig?, NoError>, store: @escaping (Api.JSONValue, Int32) -> Signal<AppConfiguration?, NoError>, stored: Signal<AppConfiguration, NoError>, confirmed: ((AppConfiguration) -> Signal<Void, NoError>)?) -> Signal<Void, NoError> {
    return storedHash
    |> mapToSignal { hash -> Signal<Void, NoError> in
        return request(hash)
        |> mapToSignal { result -> Signal<Void, NoError> in
            let applied: Signal<AppConfiguration?, NoError>
            switch result {
            case let .appConfig(appConfigData):
                applied = store(appConfigData.config, appConfigData.hash)
            case .appConfigNotModified:
                guard confirmed != nil else {
                    return .complete()
                }
                applied = stored |> map(Optional.init)
            case .none:
                return .complete()
            }
            return applied
            |> mapToSignal { configuration -> Signal<Void, NoError> in
                guard let configuration = configuration, let confirmed = confirmed else {
                    return .complete()
                }
                return confirmed(configuration)
            }
        }
    }
}

/// One refresh of the app configuration for the refresh machine: `updateAppConfigurationOnce` (with the stored hash when
/// `sendsHash`), its request's error turned into the outcome. A not-modified answer is an answer, and `confirmed` gets
/// the stored configuration for it as for a new one.
func updateAppConfigurationOnceReporting(postbox: Postbox, network: Network, sendsHash: Bool, confirmed: ((AppConfiguration) -> Signal<Void, NoError>)?) -> Signal<RefreshOutcome, NoError> {
    let requestError = Atomic<MTRpcError?>(value: nil)
    return refreshQuiet(updateAppConfigurationOnce(postbox: postbox, network: network, forced: !sendsHash, confirmed: confirmed, requestError: requestError) |> ignoreValues)
    |> then(Signal { subscriber in
        if let error = requestError.with({ $0 }) {
            subscriber.putNext(refreshOutcome(failure: error))
        } else {
            subscriber.putNext(.answered(nextMillis: nil))
        }
        subscriber.putCompletion()
        return EmptyDisposable
    })
}

func managedAppConfigurationUpdates(postbox: Postbox, network: Network, confirmed: ((AppConfiguration) -> Signal<Void, NoError>)? = nil) -> Signal<Void, NoError> {
    let poll = Signal<Void, NoError> { subscriber in
        return updateAppConfigurationOnce(postbox: postbox, network: network, confirmed: confirmed).start(completed: {
            subscriber.putCompletion()
        })
    }
    return (poll |> then(.complete() |> suspendAwareDelay(1.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}
