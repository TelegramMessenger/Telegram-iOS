import Foundation
import Postbox
import SwiftSignalKit
internal import TelegramApi

public enum AssignCollectibleUsernameError {
    case generic
    /// The target already has as many active usernames as it may.
    case activeLimitReached
    /// Too many attempts (`FLOOD_WAIT_*`): returned at once rather than waited out.
    case floodWait
}

public enum AssignCollectibleUsernameResult: Equatable {
    /// The username is assigned to the peer and active there.
    case assigned
    /// A transaction for the wallet to sign and send (`wallet.sendTransfer`): to the NFT at `nftAddress`, `amount`
    /// nanotons, with `payload` (a BOC) as its body unchanged. Without a target it binds the username's TON DNS domain to
    /// the user's wallet; with a bot as the target it pays for the permission to assign the username to bots (1000 TON in
    /// production), after which the username's info has `bot_allowed` and assigning it to the bot again succeeds. Until
    /// it is confirmed and indexed nothing changes: neither the owner, nor the assigned peer.
    case wallet(nftAddress: String, payload: Data, amount: Int64)
}

/// `fragment.assignUsername`: with a target the server assigns the username to it and makes it active there; without
/// one it returns the wallet binding's transaction and changes nothing. A bot target for a username without
/// `bot_allowed` also returns a transaction, the permission's payment, and changes nothing. All are idempotent on the
/// server.
func _internal_assignCollectibleUsername(account: Account, username: String, peerId: PeerId?, previousPeerId: PeerId?) -> Signal<AssignCollectibleUsernameResult, AssignCollectibleUsernameError> {
    let accountPeerId = account.peerId
    return account.postbox.transaction { transaction -> (Peer?, Peer?) in
        return (peerId.flatMap(transaction.getPeer), previousPeerId.flatMap(transaction.getPeer))
    }
    |> castError(AssignCollectibleUsernameError.self)
    |> mapToSignal { peer, previousPeer -> Signal<AssignCollectibleUsernameResult, AssignCollectibleUsernameError> in
        var inputPeer: Api.InputPeer?
        if peerId != nil {
            guard let peer, let value = apiInputPeer(peer) else {
                return .fail(.generic)
            }
            inputPeer = value
        }

        // The peers' usernames change on the server: load them again.
        func reload(_ peer: Peer?) -> Signal<Never, NoError> {
            guard let peer, let reference = PeerReference(peer) else {
                return .complete()
            }
            return _internal_updatedRemotePeer(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, peer: reference)
            |> ignoreValues
            |> `catch` { _ -> Signal<Never, NoError> in
                return .complete()
            }
        }

        return account.network.request(Api.functions.fragment.assignUsername(flags: inputPeer != nil ? (1 << 0) : 0, peer: inputPeer, username: username), automaticFloodWait: false)
        |> mapError { error -> AssignCollectibleUsernameError in
            if error.errorDescription == "USERNAMES_ACTIVE_TOO_MUCH" {
                return .activeLimitReached
            }
            if error.errorDescription.hasPrefix("FLOOD_WAIT") {
                return .floodWait
            }
            return .generic
        }
        |> mapToSignal { result -> Signal<AssignCollectibleUsernameResult, AssignCollectibleUsernameError> in
            switch result {
            case .assignUsernameResultAssigned:
                var reloads: Signal<Never, NoError> = reload(peer)
                if let previousPeer, previousPeer.id != peer?.id {
                    reloads = reloads |> then(reload(previousPeer))
                }
                return Signal { subscriber in
                    return reloads.start(completed: {
                        subscriber.putNext(.assigned)
                        subscriber.putCompletion()
                    })
                }
            case let .assignUsernameResultWallet(data):
                return .single(.wallet(nftAddress: data.nftAddress, payload: data.payload.makeData(), amount: data.amount))
            }
        }
    }
}
