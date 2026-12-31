import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives

func _internal_toggleAntiSpamProtection(account: Account, peerId: PeerId, enabled: Bool) -> Signal<Never, UpdateChatSettingError> {
    return updateChatSetting(postbox: account.postbox, peerId: peerId, input: { _, peer in
        return apiInputChannel(peer)
    }, send: { inputChannel in
        return account.network.request(Api.functions.channels.toggleAntiSpam(channel: inputChannel, enabled: enabled ? .boolTrue : .boolFalse))
    }, addUpdates: { updates in
        account.stateManager.addUpdates(updates)
    }, refetch: {
        account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
    })
}

func _internal_reportAntiSpamFalsePositive(account: Account, peerId: PeerId, messageId: MessageId) -> Signal<Bool, NoError> {
    return account.postbox.transaction { transaction -> Signal<Bool, NoError> in
        if let peer = transaction.getPeer(peerId), let inputChannel = apiInputChannel(peer) {
            return account.network.request(Api.functions.channels.reportAntiSpamFalsePositive(channel: inputChannel, msgId: messageId.id))
            |> map { result -> Bool in
                switch result {
                    case .boolTrue:
                        return true
                    case .boolFalse:
                        return false
                }
            }
            |> `catch` { _ -> Signal<Bool, NoError> in
                return .single(false)
            }
        } else {
            return .complete()
        }
    } |> switchToLatest
}
