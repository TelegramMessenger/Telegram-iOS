import Foundation
import SwiftSignalKit
import TelegramCore
import WalletEngineFFI

/// What the pool keeps of a deposit's message as a gas reserve and returns: a deposit of X Grams carries X and this.
let walletStakingDepositReserve: Int64 = 1_000_000_000

/// How far a payout may be from what was asked for: the pool's fees, or the reward of the last hours.
private let walletStakingPayoutTolerance: Int64 = 100_000_000

/// A validator round of the pool, in seconds (65536, about 18 hours).
private let walletStakingRoundDuration: Int32 = 65_536

@available(macOS 10.15, *)
public extension WalletContext {
    /// The gas reserve a deposit carries on top of the staked amount; the pool returns what is left of it.
    static var stakingDepositReserve: Int64 {
        return walletStakingDepositReserve
    }

    enum StakingOperationError: Error, Equatable, Sendable {
        case staking(WalletStakingError)
        case wallet(WalletError)
    }

    /// A withdrawal row that waits for the round to end. `amount` is nil when the pool's pending sum cannot be
    /// attributed to it alone.
    struct PendingStakingWithdrawal: Equatable, Sendable {
        public let amount: Int64?
        public let closesAt: Int32

        public init(amount: Int64?, closesAt: Int32) {
            self.amount = amount
            self.closesAt = closesAt
        }
    }

    /// How a withdrawal of some amount is paid: a part at once, the rest when the round closes.
    struct StakingWithdrawalSplit: Equatable, Sendable {
        public let immediate: Int64
        public let deferred: Int64

        public init(immediate: Int64, deferred: Int64) {
            self.immediate = immediate
            self.deferred = deferred
        }
    }

    static func stakingWithdrawalSplit(amount: Int64, info: WalletStakingInfo) -> StakingWithdrawalSplit {
        // More than is staked cannot come back.
        let amount = max(0, min(amount, info.staked))
        let immediate = max(0, min(amount, info.available))
        return StakingWithdrawalSplit(immediate: immediate, deferred: amount - immediate)
    }

    /// What `amount` staked Grams earn in a year at the current round's estimated yield.
    static func stakingYearlyReward(amount: Int64, apr: Double) -> Int64 {
        guard amount > 0, apr.isFinite, apr > 0.0 else {
            return 0
        }
        let value = (Double(amount) * apr).rounded()
        guard value < Double(Int64.max) else {
            return Int64.max
        }
        return Int64(value)
    }

    /// The history's withdrawal rows the pool has not paid yet, by `presentationId`. Such a row is there because the pool
    /// put the withdrawal off to the end of the round, so it waits until then whatever the position's pending sum is: the
    /// server caches it, and it was still 0 for two and a half minutes after one (logged 2026-11-30). The row has no amount: it is the pending sum when one row
    /// waits, or what this device asked for.
    static func pendingStakingWithdrawals(transactions: [Transaction], info: WalletStakingInfo?, requests: [WalletStakingWithdrawalRequest] = [], now: Int32) -> [String: PendingStakingWithdrawal] {
        guard let info, info.roundClosesAt > now else {
            return [:]
        }
        let roundStart = info.roundClosesAt - walletStakingRoundDuration
        let settled = transactions.filter { $0.status == .completed && ($0.stakingAction == .withdrawPending || $0.stakingAction == .withdraw) && $0.timestamp >= roundStart - 600 }

        // Which row each request became: by the hash of its message, or else the first one after it.
        var requestByRow: [String: WalletStakingWithdrawalRequest] = [:]
        var unmatched: [WalletStakingWithdrawalRequest] = []
        for request in requests {
            if let hash = request.messageHash, let row = settled.first(where: { requestByRow[$0.presentationId] == nil && walletTransactionMatchesMessageHash($0, hash) }) {
                requestByRow[row.presentationId] = request
            } else {
                unmatched.append(request)
            }
        }
        for request in unmatched.sorted(by: { $0.createdAt < $1.createdAt }) {
            let row = settled.filter { requestByRow[$0.presentationId] == nil && $0.timestamp >= request.createdAt - 15 && $0.timestamp <= request.createdAt + 600 }.min(by: { $0.timestamp < $1.timestamp })
            if let row {
                requestByRow[row.presentationId] = request
            }
        }

        // A payout nobody asked for now is an earlier withdrawal arriving.
        var payouts = settled.filter { $0.stakingAction == .withdraw && requestByRow[$0.presentationId] == nil }
        var waiting: [(row: Transaction, request: WalletStakingWithdrawalRequest?)] = []
        for row in settled.sorted(by: { $0.timestamp < $1.timestamp }) where row.stakingAction == .withdrawPending && row.timestamp >= roundStart {
            let request = requestByRow[row.presentationId]
            if let request, let index = payouts.firstIndex(where: { $0.timestamp >= row.timestamp && abs(abs($0.amount) - request.amount) <= walletStakingPayoutTolerance }) {
                payouts.remove(at: index)
                continue
            }
            waiting.append((row, request))
        }
        var result: [String: PendingStakingWithdrawal] = [:]
        for (row, request) in waiting {
            let amount = waiting.count == 1 && info.pending > 0 ? info.pending : request?.amount
            result[row.presentationId] = PendingStakingWithdrawal(amount: amount, closesAt: info.roundClosesAt)
        }
        return result
    }

    /// What the pool pays when the round closes, nil when nothing waits. `amount` is nil when it is not known.
    static func pendingStakingPayout(transactions: [Transaction], info: WalletStakingInfo?, requests: [WalletStakingWithdrawalRequest], now: Int32) -> PendingStakingWithdrawal? {
        guard let info, info.roundClosesAt > now else {
            return nil
        }
        if info.pending > 0 {
            return PendingStakingWithdrawal(amount: info.pending, closesAt: info.roundClosesAt)
        }
        let waiting = self.pendingStakingWithdrawals(transactions: transactions, info: info, requests: requests, now: now)
        guard !waiting.isEmpty else {
            return nil
        }
        var amount: Int64? = 0
        for (_, withdrawal) in waiting {
            amount = amount.flatMap { sum in withdrawal.amount.map { sum + $0 } }
        }
        return PendingStakingWithdrawal(amount: amount, closesAt: info.roundClosesAt)
    }

    /// Asks the server for the message that stakes `amount` (or everything, less the fee reserves) and prepares it for
    /// `submitTransfer`.
    func prepareStake(amount: Int64, stakeAll: Bool) -> Signal<PreparedTransfer, StakingOperationError> {
        let (attached, overflow) = amount.addingReportingOverflow(walletStakingDepositReserve)
        guard amount > 0 || stakeAll, !overflow else {
            return .fail(.wallet(.invalidAmount))
        }
        return self.prepareStakingTransfer(request: self.engine.wallet.prepareStake(amount: attached, stakeAll: stakeAll)) { prepared in
            guard prepared.value > walletStakingDepositReserve, stakeAll || prepared.value <= attached else {
                return nil
            }
            return StakingOperation(action: .deposit, amount: prepared.value - walletStakingDepositReserve)
        }
    }

    /// Asks the server for the message that takes `amount` (or everything) out of the pool and prepares it for
    /// `submitTransfer`.
    func prepareUnstake(amount: Int64, withdrawAll: Bool) -> Signal<PreparedTransfer, StakingOperationError> {
        guard amount > 0 else {
            return .fail(.wallet(.invalidAmount))
        }
        return self.prepareStakingTransfer(request: self.engine.wallet.prepareUnstake(amount: amount, withdrawAll: withdrawAll)) { prepared in
            guard prepared.value > 0 else {
                return nil
            }
            return StakingOperation(action: .withdraw, amount: amount)
        }
    }

    private func prepareStakingTransfer(
        request: Signal<WalletStakingPrepared, WalletStakingError>,
        operation: @escaping (WalletStakingPrepared) -> StakingOperation?
    ) -> Signal<PreparedTransfer, StakingOperationError> {
        guard case let .wallet(info) = self.stateValue.phase else {
            return .fail(.wallet(.unavailable))
        }
        let walletAddress = info.address
        return request
        |> mapError { StakingOperationError.staking($0) }
        |> deliverOnMainQueue
        |> mapToSignal { [weak self] prepared -> Signal<PreparedTransfer, StakingOperationError> in
            guard let self else {
                return .fail(.wallet(.unavailable))
            }
            guard let stakingOperation = operation(prepared), !prepared.body.isEmpty else {
                return .fail(.staking(.generic))
            }
            return self.whenIdle { [weak self] () -> Signal<PreparedTransfer, WalletError> in
                guard let self else {
                    return .fail(.unavailable)
                }
                return self.signal(
                    name: "preparing_staking_transfer",
                    discardResult: { [impl = self.impl] prepared in
                        Task { await impl.discardPreparedTransfer(prepared) }
                    }
                ) { impl, operationId in
                    let message = try walletGiftOnchainSaleMessage(address: prepared.destination, amount: prepared.value, payload: prepared.body)
                    return try await impl.prepareGiftContractTransfer(
                        collectible: nil, messages: [message], amount: prepared.value,
                        expiration: .engineDefault, allowsGasless: false, walletAddress: walletAddress,
                        operationId: operationId, stakingOperation: stakingOperation
                    )
                }
            }
            |> mapError { StakingOperationError.wallet($0) }
        }
    }
}

/// The wallet's staking position (`wallet.getStakingInfo`), kept while someone shows it. Main queue only.
@available(macOS 10.15, *)
public final class WalletStakingContext {
    private let engine: TelegramEngine
    private let logger: WalletLogger
    private let infoPromise = ValuePromise<WalletStakingInfo?>(nil, ignoreRepeated: true)
    public private(set) var infoValue: WalletStakingInfo?
    private let requestsPromise = ValuePromise<[WalletStakingWithdrawalRequest]>([], ignoreRepeated: true)
    public private(set) var requestsValue: [WalletStakingWithdrawalRequest] = []
    private let requestsDisposable = MetaDisposable()

    private var walletAddress: String?
    private var lastStakingTransactionId: String?
    private var hasObservedTransactions = false
    private var demandCount = 0
    private var requestId = 0
    private let requestDisposable = MetaDisposable()
    private let cacheDisposable = MetaDisposable()
    private var stateDisposable: Disposable?
    private var refreshTimer: SwiftSignalKit.Timer?
    private var retryTimer: SwiftSignalKit.Timer?
    private var pollTimers: [SwiftSignalKit.Timer] = []

    public var info: Signal<WalletStakingInfo?, NoError> {
        return self.infoPromise.get()
    }

    /// The withdrawals this device sent.
    public var requests: Signal<[WalletStakingWithdrawalRequest], NoError> {
        return self.requestsPromise.get()
    }

    init(engine: TelegramEngine, logger: WalletLogger, state: Signal<WalletContext.State, NoError>) {
        self.engine = engine
        self.logger = logger
        self.stateDisposable = (state
        |> deliverOnMainQueue).start(next: { [weak self] state in
            self?.update(state: state)
        })
    }

    deinit {
        self.stateDisposable?.dispose()
        self.requestDisposable.dispose()
        self.cacheDisposable.dispose()
        self.requestsDisposable.dispose()
        self.refreshTimer?.invalidate()
        self.retryTimer?.invalidate()
        for timer in self.pollTimers {
            timer.invalidate()
        }
    }

    private func update(state: WalletContext.State) {
        if self.walletAddress != state.walletAddress {
            self.walletAddress = state.walletAddress
            self.lastStakingTransactionId = nil
            self.hasObservedTransactions = false
            self.cancelPolling()
            self.requestId += 1
            self.requestDisposable.set(nil)
            self.set(nil)
            self.loadCachedInfo()
            self.loadRequests()
            if self.demandCount > 0 {
                self.refresh()
            }
        }
        // Another device's operation, or the payout at the end of a round: only the history tells of it.
        let transactionId = state.transactions.items.first(where: { $0.stakingAction != nil && $0.status == .completed })?.id
        if self.lastStakingTransactionId != transactionId {
            self.lastStakingTransactionId = transactionId
            if self.hasObservedTransactions, self.demandCount > 0 {
                self.refresh()
            }
        }
        self.hasObservedTransactions = true
    }

    /// The position as it was last seen: shown at once, until the server answers.
    private func loadCachedInfo() {
        guard let walletAddress = self.walletAddress else {
            self.cacheDisposable.set(nil)
            return
        }
        self.cacheDisposable.set((self.engine.wallet.getCachedStakingInfo(address: walletAddress)
        |> deliverOnMainQueue).start(next: { [weak self] info in
            guard let self, self.walletAddress == walletAddress, self.infoValue == nil, let info else {
                return
            }
            self.set(info)
        }))
    }

    private func loadRequests() {
        self.setRequests([])
        guard let walletAddress = self.walletAddress else {
            self.requestsDisposable.set(nil)
            return
        }
        self.requestsDisposable.set((self.engine.wallet.getStakingRequests(address: walletAddress)
        |> deliverOnMainQueue).start(next: { [weak self] requests in
            guard let self, self.walletAddress == walletAddress else {
                return
            }
            // What was sent while these were being read stays.
            self.setRequests(requests + self.requestsValue.filter { !requests.contains($0) })
        }))
    }

    private func setRequests(_ requests: [WalletStakingWithdrawalRequest]) {
        self.requestsValue = requests
        self.requestsPromise.set(requests)
    }

    private func register(withdrawal pending: WalletContext.PendingTransfer) {
        guard let operation = pending.stakingOperation, operation.action == .withdraw, let walletAddress = self.walletAddress else {
            return
        }
        let request = WalletStakingWithdrawalRequest(amount: operation.amount, createdAt: pending.createdAt, messageHash: pending.sentTransfer?.msgHash)
        // A round is under a day; what is older cannot wait.
        let requests = (self.requestsValue.filter { $0.createdAt > request.createdAt - 3 * 24 * 60 * 60 } + [request]).suffix(50)
        self.setRequests(Array(requests))
        let _ = self.engine.wallet.setStakingRequests(address: walletAddress, requests: Array(requests)).startStandalone()
    }

    /// The server's answer: replaces whatever was stored.
    private func store(_ info: WalletStakingInfo?) {
        self.cacheDisposable.set(nil)
        if let walletAddress = self.walletAddress, self.infoValue != info || info == nil {
            let _ = self.engine.wallet.setCachedStakingInfo(address: walletAddress, info: info).startStandalone()
        }
        self.set(info)
    }

    private func set(_ info: WalletStakingInfo?) {
        self.infoValue = info
        self.infoPromise.set(info)
    }

    /// Keeps the position fresh until the result is disposed of.
    public func beginUpdates() -> Disposable {
        self.demandCount += 1
        if self.demandCount == 1 {
            let timer = SwiftSignalKit.Timer(timeout: 60.0, repeat: true, completion: { [weak self] in
                self?.refresh()
            }, queue: Queue.mainQueue())
            self.refreshTimer = timer
            timer.start()
            self.refresh()
        }
        return ActionDisposable { [weak self] in
            Queue.mainQueue().async {
                guard let self else {
                    return
                }
                self.demandCount -= 1
                if self.demandCount == 0 {
                    self.refreshTimer?.invalidate()
                    self.refreshTimer = nil
                }
            }
        }
    }

    public func refresh() {
        guard self.walletAddress != nil else {
            return
        }
        self.requestId += 1
        let requestId = self.requestId
        self.requestDisposable.set((self.engine.wallet.getStakingInfo()
        |> deliverOnMainQueue).start(next: { [weak self] info in
            guard let self, self.requestId == requestId else {
                return
            }
            if self.infoValue != info {
                self.logger.log("event=wallet_staking_info halted=\(info.isHalted ? 1 : 0) deposits_closed=\(info.depositsClosed ? 1 : 0) apr=\(info.apr) staked=\(info.staked) available=\(info.available) pending=\(info.pending) round_closes_at=\(info.roundClosesAt)")
            }
            self.store(info)
        }, error: { [weak self] error in
            guard let self, self.requestId == requestId else {
                return
            }
            self.logger.error("wallet_staking_info_failed", error)
            // A failed refresh keeps the last position, unless the server says the feature is off.
            if error == .disabled {
                self.store(nil)
            } else if self.infoValue == nil {
                // Nothing is shown yet: the minute until the next refresh is too long to wait.
                self.retryTimer?.invalidate()
                let timer = SwiftSignalKit.Timer(timeout: 5.0, repeat: false, completion: { [weak self] in
                    guard let self, self.demandCount > 0, self.infoValue == nil else {
                        return
                    }
                    self.refresh()
                }, queue: Queue.mainQueue())
                self.retryTimer = timer
                timer.start()
            }
        }))
    }

    /// After an operation was sent: nothing announces the position's change.
    public func operationSent(_ pending: WalletContext.PendingTransfer) {
        self.register(withdrawal: pending)
        self.cancelPolling()
        for delay in [3.0, 8.0, 15.0, 30.0] {
            let timer = SwiftSignalKit.Timer(timeout: delay, repeat: false, completion: { [weak self] in
                self?.refresh()
            }, queue: Queue.mainQueue())
            self.pollTimers.append(timer)
            timer.start()
        }
    }

    private func cancelPolling() {
        for timer in self.pollTimers {
            timer.invalidate()
        }
        self.pollTimers.removeAll()
    }
}

@available(macOS 10.15, *)
private let walletStakingReserveTolerance: Int64 = 1_200_000_000

/// Whether `row` (a staking row of the server's history) is the result of `pending`, for a row that shares no hash with it.
@available(macOS 10.15, *)
func walletStakingRowResolvesPending(_ row: WalletContext.Transaction, pending: WalletContext.PendingTransfer) -> Bool {
    guard let operation = pending.stakingOperation, let action = row.stakingAction,
          row.status == .completed || row.status == .failed, !row.id.isEmpty,
          !row.presentationId.hasPrefix("pending:") || row.presentationId == "pending:\(pending.id)",
          row.timestamp >= pending.createdAt - 15, row.timestamp <= pending.createdAt + 600 else {
        return false
    }
    switch operation.action {
    case .deposit:
        return action == .deposit && abs(abs(row.amount) - operation.amount) <= walletStakingReserveTolerance
    case .withdraw, .withdrawPending:
        return action == .withdraw || action == .withdrawPending
    }
}

/// Whether a raw account transaction off the stream (`transaction`) is a part of an operation the history already shows
/// as one staking row: the deposit with its reserve, the reserve coming back, the payout.
@available(macOS 10.15, *)
func walletStreamingTransactionIsPartOfStakingRow(_ transaction: WalletContext.Transaction, rows: [WalletContext.Transaction]) -> Bool {
    guard transaction.stakingAction == nil, transaction.collectible == nil, transaction.currency == .ton else {
        return false
    }
    let amount = abs(transaction.amount)
    return rows.contains { row in
        guard let action = row.stakingAction, abs(Int64(row.timestamp) - Int64(transaction.timestamp)) <= 120 else {
            return false
        }
        switch transaction.direction {
        case .incoming:
            return amount <= walletStakingReserveTolerance
                || (action == .withdraw && abs(amount - abs(row.amount)) <= walletStakingReserveTolerance)
        case .outgoing:
            switch action {
            case .deposit:
                return amount >= abs(row.amount) && amount - abs(row.amount) <= walletStakingReserveTolerance
            case .withdraw, .withdrawPending:
                return amount <= walletStakingReserveTolerance
            }
        case .unknown:
            return false
        }
    }
}
