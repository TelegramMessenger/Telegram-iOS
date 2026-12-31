import Foundation
import Postbox
internal import TelegramApi
import SwiftSignalKit
import NetworkPrimitives

func _internal_updateChannelSlowModeInteractively(postbox: Postbox, network: Network, accountStateManager: AccountStateManager, peerId: PeerId, timeout: Int32?) -> Signal<Never, UpdateChatSettingError> {
    return updateChannelSlowMode(postbox: postbox, peerId: peerId, timeout: timeout, send: { inputChannel, seconds in
        return network.request(Api.functions.channels.toggleSlowMode(channel: inputChannel, seconds: seconds))
    }, addUpdates: { updates in
        accountStateManager.addUpdates(updates)
    })
}

func updateChannelSlowMode(postbox: Postbox, peerId: PeerId, timeout: Int32?, send: @escaping (Api.InputChannel, Int32) -> Signal<Api.Updates, MTRpcError>, addUpdates: @escaping (Api.Updates) -> Void) -> Signal<Never, UpdateChatSettingError> {
    return updateChatSetting(postbox: postbox, peerId: peerId, input: { _, peer in
        return apiInputChannel(peer)
    }, send: { inputChannel in
        return send(inputChannel, timeout ?? 0)
    }, addUpdates: addUpdates, store: { transaction in
        transaction.updatePeerCachedData(peerIds: [peerId], update: { _, currentData in
            let currentData = currentData as? CachedChannelData ?? CachedChannelData()
            return currentData.withUpdatedSlowModeTimeout(timeout)
        })
    })
}
