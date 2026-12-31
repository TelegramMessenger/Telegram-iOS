import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi
import NetworkPrimitives


func _internal_toggleShouldChannelMessagesSignatures(account: Account, peerId: PeerId, signaturesEnabled: Bool, profilesEnabled: Bool) -> Signal<Never, UpdateChatSettingError> {
    return updateChatSetting(postbox: account.postbox, peerId: peerId, input: { _, peer in
        return (peer as? TelegramChannel).flatMap(apiInputChannel)
    }, send: { inputChannel in
        var flags: Int32 = 0
        if signaturesEnabled {
            flags |= 1 << 0
        }
        if profilesEnabled {
            flags |= 1 << 1
        }
        return account.network.request(Api.functions.channels.toggleSignatures(flags: flags, channel: inputChannel))
    }, addUpdates: { updates in
        account.stateManager.addUpdates(updates)
    }, refetch: {
        account.viewTracker.forceUpdateCachedPeerData(peerId: peerId)
    })
}
