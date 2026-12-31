import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

public enum UpdateChatSettingError {
    case generic
}

/// The answer to a request that changes one setting of a chat. `CHAT_NOT_MODIFIED` says that the server has this value already: a
/// success without updates (nil).
func chatSettingUpdates(_ request: Signal<Api.Updates, MTRpcError>) -> Signal<Api.Updates?, UpdateChatSettingError> {
    return request
    |> map(Optional.init)
    |> `catch` { error -> Signal<Api.Updates?, UpdateChatSettingError> in
        if error.errorDescription == "CHAT_NOT_MODIFIED" {
            return .single(nil)
        }
        return .fail(.generic)
    }
}

/// Asks for one setting of a chat. `input` names the chat for `send`, in a transaction; nothing is asked for, and it fails, when
/// the chat is not known. `store` writes the value once the server has it; where there is none, the updates bring it, and `refetch`
/// asks for the chat's data when the server had the value already: none come then, and the account's copy is behind.
func updateChatSetting<Input>(
    postbox: Postbox,
    peerId: PeerId,
    input: @escaping (Transaction, Peer) -> Input?,
    send: @escaping (Input) -> Signal<Api.Updates, MTRpcError>,
    addUpdates: @escaping (Api.Updates) -> Void,
    store: ((Transaction) -> Void)? = nil,
    refetch: (() -> Void)? = nil
) -> Signal<Never, UpdateChatSettingError> {
    return postbox.transaction { transaction -> Input? in
        guard let peer = transaction.getPeer(peerId) else {
            return nil
        }
        return input(transaction, peer)
    }
    |> castError(UpdateChatSettingError.self)
    |> mapToSignal { input -> Signal<Never, UpdateChatSettingError> in
        guard let input else {
            return .fail(.generic)
        }
        return chatSettingUpdates(send(input))
        |> mapToSignal { updates -> Signal<Never, UpdateChatSettingError> in
            if let updates {
                addUpdates(updates)
            } else {
                refetch?()
            }
            guard let store else {
                return .complete()
            }
            return postbox.transaction { transaction -> Void in
                store(transaction)
            }
            |> castError(UpdateChatSettingError.self)
            |> ignoreValues
        }
    }
}
