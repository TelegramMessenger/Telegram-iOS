import Foundation
internal import TelegramApi
import Postbox
import SwiftSignalKit
import NetworkPrimitives


public struct TermsOfServiceUpdate: Equatable {
    public let id: String
    public let text: String
    public let entities: [MessageTextEntity]
    public let ageConfirmation: Int32?
    
    init(id: String, text: String, entities: [MessageTextEntity], ageConfirmation: Int32?) {
        self.id = id
        self.text = text
        self.entities = entities
        self.ageConfirmation = ageConfirmation
    }
}

extension TermsOfServiceUpdate {
    init?(apiTermsOfService: Api.help.TermsOfService) {
        switch apiTermsOfService {
            case let .termsOfService(termsOfServiceData):
                let (_, id, text, entities, minAgeConfirm) = (termsOfServiceData.flags, termsOfServiceData.id, termsOfServiceData.text, termsOfServiceData.entities, termsOfServiceData.minAgeConfirm)
                let idData: String
                switch id {
                case let .dataJSON(dataJSONData):
                    let data = dataJSONData.data
                    idData = data
                }
                self.init(id: idData, text: text, entities: messageTextEntitiesFromApiEntities(entities), ageConfirmation: minAgeConfirm)
        }
    }
}

func _internal_acceptTermsOfService(account: Account, id: String) -> Signal<Void, NoError> {
    return account.network.request(Api.functions.help.acceptTermsOfService(id: .dataJSON(.init(data: id))))
    |> `catch` { _ -> Signal<Api.Bool, NoError> in
        return .complete()
    }
    |> mapToSignal { [weak account] _ -> Signal<Void, NoError> in
        account?.stateManager.modifyTermsOfServiceUpdate({ _ in nil })
        return .complete()
    }
}

/// A `help.getTermsOfServiceUpdate` answer as the update to show (nil: none pending).
private func termsOfServiceUpdate(_ result: Api.help.TermsOfServiceUpdate) -> TermsOfServiceUpdate? {
    switch result {
    case let .termsOfServiceUpdate(termsOfServiceUpdateData):
        let (_, termsOfService) = (termsOfServiceUpdateData.expires, termsOfServiceUpdateData.termsOfService)
        return TermsOfServiceUpdate(apiTermsOfService: termsOfService)
    case .termsOfServiceUpdateEmpty:
        return nil
    }
}

/// One refresh of the pending terms of service (launch sync time, Part 4b): `help.getTermsOfServiceUpdate`, the update
/// handed to `apply` (the account's event hub, which the app shows), then the outcome; an error applies nothing.
func synchronizeTermsOfServiceOnce(network: Network, apply: @escaping (TermsOfServiceUpdate?) -> Void) -> Signal<RefreshOutcome, NoError> {
    return refreshAnswer(network.request(Api.functions.help.getTermsOfServiceUpdate()))
    |> map { answer -> RefreshOutcome in
        switch answer {
        case let .error(error):
            return refreshOutcome(failure: error)
        case let .value(result):
            apply(termsOfServiceUpdate(result))
            return .answered(nextMillis: nil)
        }
    }
}

func managedTermsOfServiceUpdates(postbox: Postbox, network: Network, stateManager: AccountStateManager) -> Signal<Void, NoError> {
    let poll = network.request(Api.functions.help.getTermsOfServiceUpdate())
    |> retryRequest
    |> mapToSignal { [weak stateManager] result -> Signal<Void, NoError> in
        let updated = termsOfServiceUpdate(result)
        stateManager?.modifyTermsOfServiceUpdate { _ in
            return updated
        }
        return .complete()
    }
    
    return (poll |> then(.complete() |> suspendAwareDelay(1.0 * 60.0 * 60.0, queue: Queue.concurrentDefaultQueue()))) |> restart
}

