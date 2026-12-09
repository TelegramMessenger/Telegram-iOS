import Foundation
import Postbox
import SwiftSignalKit

func ayuGramReadOnAction(transaction: Transaction, account: Account, peerId: PeerId) {
    guard AyuGramFeatures.isEnabled(.readOnAction), AyuGramFeatures.isEffective(.antiRead),
          peerId.namespace != Namespaces.Peer.SecretChat,
          let index = transaction.getTopPeerMessageIndex(peerId: peerId, namespace: Namespaces.Message.Cloud),
          peerKeepsReadState(transaction.getPeer(peerId)) else { return }
    _internal_applyMaxReadIndexInteractively(transaction: transaction, stateManager: account.stateManager, index: index, ayuGramAction: true)
    AyuGramReadActionPermissions.authorize(scope: account.postbox.mediaBox.basePath, peerId: peerId.toInt64(), maxId: index.id.id)
}

func ayuGramReadStateGated<T, E>(_ source: Signal<T, E>, postbox: Postbox, peerId: PeerId, readState: PeerReadState) -> Signal<T, E> {
    let maxId: Int32
    if case let .idBased(incoming, _, _, _, _) = readState {
        maxId = incoming
    } else {
        maxId = 0
    }
    return ayuGramReadStateGated(source, postbox: postbox, peerId: peerId, maxId: maxId)
}

func ayuGramReadStateGated<T, E>(_ source: Signal<T, E>, postbox: Postbox, peerId: PeerId, maxId: Int32) -> Signal<T, E> {
    return ayuGramPrivacyGated(source, feature: .antiRead, allowWhileEnabled: {
        return AyuGramReadActionPermissions.allows(scope: postbox.mediaBox.basePath, peerId: peerId.toInt64(), maxId: maxId)
    })
}
