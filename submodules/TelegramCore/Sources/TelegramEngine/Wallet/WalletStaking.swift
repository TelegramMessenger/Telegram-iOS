import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
internal import TelegramApi

/// What a staking row of the wallet's history did (`walletTransactionPeerStaking`).
public enum WalletStakingAction: Int32, Codable, Equatable, Sendable {
    /// Grams left for the pool (`amount` is net of the returned reserve).
    case deposit = 0
    /// Grams the pool paid out, at once or at the end of a round.
    case withdraw = 1
    /// A withdrawal was requested and is paid out when the round ends; its amount is unknown until then (0).
    case withdrawPending = 2
}

/// The wallet's position in the staking pool. Amounts are in nanograms.
public struct WalletStakingInfo: Codable, Equatable, Sendable {
    /// The pool is stopped: nothing can be staked or unstaked.
    public let isHalted: Bool
    /// The pool takes no new deposits; unstaking works.
    public let depositsClosed: Bool
    /// The current round's estimated yearly yield as a fraction: 0.042 is 4.2%.
    public let apr: Double
    public let staked: Int64
    /// The part of `staked` the pool can pay out at once.
    public let available: Int64
    /// What the pool pays out when the round closes.
    public let pending: Int64
    public let roundClosesAt: Int32
    /// The server's forecasts for the position at today's rate: a day's income and 30 days'.
    public let dailyProfit: Int64?
    public let monthlyProfit: Int64?
    /// Everything earned so far, the current position, the pending payout and every past deposit and withdrawal counted;
    /// nil while the server cannot tell (its history is syncing, or pool jettons were moved outside the wallet).
    public let earnedTotal: Int64?

    public init(isHalted: Bool, depositsClosed: Bool, apr: Double, staked: Int64, available: Int64, pending: Int64, roundClosesAt: Int32, dailyProfit: Int64? = nil, monthlyProfit: Int64? = nil, earnedTotal: Int64? = nil) {
        self.isHalted = isHalted
        self.depositsClosed = depositsClosed
        self.apr = apr
        self.staked = staked
        self.available = available
        self.pending = pending
        self.roundClosesAt = roundClosesAt
        self.dailyProfit = dailyProfit
        self.monthlyProfit = monthlyProfit
        self.earnedTotal = earnedTotal
    }

    public var canStake: Bool {
        return !self.isHalted && !self.depositsClosed
    }
}

/// A withdrawal this device sent: the server reports one that waits for the round's end without its amount.
public struct WalletStakingWithdrawalRequest: Codable, Equatable, Sendable {
    public let amount: Int64
    public let createdAt: Int32
    public let messageHash: String?

    public init(amount: Int64, createdAt: Int32, messageHash: String?) {
        self.amount = amount
        self.createdAt = createdAt
        self.messageHash = messageHash
    }
}

/// The message a staking operation sends: exactly `value` nanograms to `destination` with `body`.
public struct WalletStakingPrepared: Equatable, Sendable {
    public let destination: String
    public let value: Int64
    public let body: Data

    public init(destination: String, value: Int64, body: Data) {
        self.destination = destination
        self.value = value
        self.body = body
    }
}

public enum WalletStakingError: Error, Equatable, Sendable {
    case disabled
    case unavailable
    case amountTooSmall
    case depositsClosed
    case halted
    /// The pool could not be reached: the request can be repeated.
    case unreachable
    /// Nothing is staked.
    case nothingStaked
    case network
    case generic
}

private func walletStakingError(_ error: MTRpcError) -> WalletStakingError {
    switch error.errorDescription {
    case "WALLET_STAKING_DISABLED":
        return .disabled
    case "WALLET_CREATING", "WALLET_UNAVAILABLE":
        return .unavailable
    case "WALLET_STAKE_AMOUNT_TOO_SMALL", "WALLET_UNSTAKE_AMOUNT_TOO_SMALL":
        return .amountTooSmall
    case "WALLET_STAKING_DEPOSITS_CLOSED":
        return .depositsClosed
    case "WALLET_STAKING_POOL_HALTED":
        return .halted
    case "WALLET_STAKING_POOL_UNREACHABLE":
        return .unreachable
    case "WALLET_STAKING_NOTHING":
        return .nothingStaked
    default:
        return error.errorCode < 0 ? .network : .generic
    }
}

extension WalletStakingAction {
    init?(apiPeer: Api.WalletTransactionPeer) {
        guard case let .walletTransactionPeerStaking(peer) = apiPeer else {
            return nil
        }
        switch peer.action {
        case .walletStakingActionDeposit:
            self = .deposit
        case .walletStakingActionWithdraw:
            self = .withdraw
        case .walletStakingActionWithdrawPending:
            self = .withdrawPending
        }
    }
}

extension WalletStakingPrepared {
    init(apiPrepared: Api.wallet.StakingPrepared) {
        switch apiPrepared {
        case let .walletStakingPrepared(data):
            self.init(destination: data.destination, value: data.value, body: data.body.makeData())
        }
    }
}

func _internal_getWalletStakingInfo(account: Account) -> Signal<WalletStakingInfo, WalletStakingError> {
    return account.network.request(Api.functions.wallet.getStakingInfo(), automaticFloodWait: false)
    |> mapError(walletStakingError)
    |> map { result -> WalletStakingInfo in
        switch result {
        case let .walletStakingInfo(info):
            return WalletStakingInfo(
                isHalted: (info.flags & (1 << 0)) != 0,
                depositsClosed: (info.flags & (1 << 1)) != 0,
                apr: info.apr,
                staked: info.staked,
                available: info.available,
                pending: info.pendingTon,
                roundClosesAt: info.roundClosesAt,
                dailyProfit: info.dailyProfit,
                monthlyProfit: info.monthlyProfit,
                earnedTotal: info.earnedTotal
            )
        }
    }
}

/// The last position shown for `address`, kept in the wallet addresses' cache collection (the collection ids have run
/// out) under a key prefix of its own.
private func walletStakingInfoCacheId(address: String) -> ItemCacheEntryId {
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedWalletUserAddresses, key: ValueBoxKey("stakingInfo:\(address)"))
}

func _internal_getCachedWalletStakingInfo(account: Account, address: String) -> Signal<WalletStakingInfo?, NoError> {
    return account.postbox.transaction { transaction -> WalletStakingInfo? in
        return transaction.retrieveItemCacheEntry(id: walletStakingInfoCacheId(address: address))?.get(WalletStakingInfo.self)
    }
}

func _internal_setCachedWalletStakingInfo(account: Account, address: String, info: WalletStakingInfo?) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Void in
        let id = walletStakingInfoCacheId(address: address)
        if let info {
            if let entry = CodableEntry(info) {
                transaction.putItemCacheEntry(id: id, entry: entry)
            }
        } else {
            transaction.removeItemCacheEntry(id: id)
        }
    }
}

private func walletStakingRequestsCacheId(address: String) -> ItemCacheEntryId {
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedWalletUserAddresses, key: ValueBoxKey("stakingRequests:\(address)"))
}

func _internal_getWalletStakingRequests(account: Account, address: String) -> Signal<[WalletStakingWithdrawalRequest], NoError> {
    return account.postbox.transaction { transaction -> [WalletStakingWithdrawalRequest] in
        return transaction.retrieveItemCacheEntry(id: walletStakingRequestsCacheId(address: address))?.get([WalletStakingWithdrawalRequest].self) ?? []
    }
}

func _internal_setWalletStakingRequests(account: Account, address: String, requests: [WalletStakingWithdrawalRequest]) -> Signal<Void, NoError> {
    return account.postbox.transaction { transaction -> Void in
        if let entry = CodableEntry(requests) {
            transaction.putItemCacheEntry(id: walletStakingRequestsCacheId(address: address), entry: entry)
        }
    }
}

func _internal_prepareWalletStake(account: Account, amount: Int64, stakeAll: Bool) -> Signal<WalletStakingPrepared, WalletStakingError> {
    return account.network.request(Api.functions.wallet.stake(flags: stakeAll ? (1 << 0) : 0, amount: amount), automaticFloodWait: false)
    |> mapError(walletStakingError)
    |> map(WalletStakingPrepared.init(apiPrepared:))
}

func _internal_prepareWalletUnstake(account: Account, amount: Int64, withdrawAll: Bool) -> Signal<WalletStakingPrepared, WalletStakingError> {
    return account.network.request(Api.functions.wallet.unstake(flags: withdrawAll ? (1 << 0) : 0, amount: amount), automaticFloodWait: false)
    |> mapError(walletStakingError)
    |> map(WalletStakingPrepared.init(apiPrepared:))
}
