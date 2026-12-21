import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import WalletContext

/// What a collectible username is the address of.
public enum WalletUsernameAddressTarget: Equatable {
    case wallet
    case peer(EnginePeer)

    public var peerId: EnginePeer.Id? {
        if case let .peer(peer) = self {
            return peer.id
        }
        return nil
    }
}

/// The peers a username can be assigned to (`fragment.assignUsername`): the account, the public channels and groups it
/// administers, and its bots (a username that does not allow bots yet is paid for once on the way to one).
public struct WalletUsernameAddressCandidates: Equatable {
    public let accountPeer: EnginePeer?
    public let channels: [EnginePeer]
    public let groups: [EnginePeer]
    public let bots: [EnginePeer]
    public let subscriberCounts: [EnginePeer.Id: Int]

    public var allPeers: [EnginePeer] {
        return (self.accountPeer.map { [$0] } ?? []) + self.channels + self.groups + self.bots
    }
}

/// The candidates, kept current: each peer is followed in the database, so that a username assigned to it shows up
/// once it is reloaded.
public func walletUsernameAddressCandidates(context: AccountContext) -> Signal<WalletUsernameAddressCandidates, NoError> {
    let botIds: Signal<[EnginePeer.Id], NoError> = .single([]) |> then(
        context.engine.peers.getPossibleStarRefBotTargets()
        |> map { peers -> [EnginePeer.Id] in
            return peers.compactMap { peer -> EnginePeer.Id? in
                if case let .user(user) = peer, user.botInfo != nil {
                    return peer.id
                }
                return nil
            }
        }
    )
    let admined: Signal<[TelegramAdminedPublicChannel], NoError> = .single([]) |> then(context.engine.peers.adminedPublicChannels(scope: .all))
    return combineLatest(admined, botIds)
    |> mapToSignal { admined, botIds -> Signal<WalletUsernameAddressCandidates, NoError> in
        var subscriberCounts: [EnginePeer.Id: Int] = [:]
        for item in admined {
            if let count = item.subscriberCount {
                subscriberCounts[item.peer.id] = count
            }
        }
        let chatIds = admined.map(\.peer.id)
        let ids = [context.account.peerId] + chatIds + botIds
        return context.engine.data.subscribe(EngineDataMap(ids.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:))))
        |> map { peers -> WalletUsernameAddressCandidates in
            var channels: [EnginePeer] = []
            var groups: [EnginePeer] = []
            for id in chatIds {
                guard let peer = peers[id] ?? nil, case let .channel(channel) = peer else {
                    continue
                }
                if case .broadcast = channel.info {
                    channels.append(peer)
                } else {
                    groups.append(peer)
                }
            }
            let bots = botIds.compactMap { peers[$0] ?? nil }
            return WalletUsernameAddressCandidates(
                accountPeer: peers[context.account.peerId] ?? nil,
                channels: channels,
                groups: groups,
                bots: bots,
                subscriberCounts: subscriberCounts
            )
        }
    }
    |> distinctUntilChanged
}

/// What `username` is the address of, from its info (`fragment.getCollectibleInfo`):
/// - the peer it is active on (`assigned_to`);
/// - else the wallet, when its TON DNS domain is bound to the user's wallet (`is_assigned_to_my_wallet`; `owner_address`
///   is for display only, possibly a domain);
/// - else nothing to show: it is inactive somewhere, not yet bound, or held by another wallet or a sale/escrow contract.
/// Nil also until the info is loaded.
public func walletUsernameAddressTarget(context: AccountContext, username: String) -> Signal<WalletUsernameAddressTarget?, NoError> {
    WalletUsernameBackdrops.shared.load(context: context, usernames: [username])
    return WalletUsernameBackdrops.shared.infoSignal(username: username)
    |> mapToSignal { info -> Signal<WalletUsernameAddressTarget?, NoError> in
        guard let info else {
            return .single(nil)
        }
        if let peerId = info.assignedToPeerId {
            return context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> mapToSignal { peer -> Signal<WalletUsernameAddressTarget?, NoError> in
                if let peer {
                    return .single(.peer(peer))
                }
                // A peer we have never seen (`assigned_to` carries only its id): resolve it by the username it is
                // active on, which also stores it.
                return context.engine.peers.resolvePeerByName(name: username, referrer: nil)
                |> mapToSignal { result -> Signal<WalletUsernameAddressTarget?, NoError> in
                    guard case let .result(peer) = result else {
                        return .complete()
                    }
                    guard let peer, peer.id == peerId else {
                        return .single(nil)
                    }
                    return .single(.peer(peer))
                }
            }
        }
        if info.isAssignedToMyWallet {
            return .single(.wallet)
        }
        return .single(nil)
    }
    |> distinctUntilChanged
}
