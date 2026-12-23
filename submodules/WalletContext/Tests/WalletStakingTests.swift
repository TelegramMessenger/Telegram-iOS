import Foundation
import XCTest
import TelegramCore
import WalletEngineFFI
@testable import WalletContext

final class WalletStakingTests: XCTestCase {
    private let gram: Int64 = 1_000_000_000
    private let now: Int32 = 1_795_000_000

    private func info(apr: Double = 0.042, staked: Int64 = 1_000, available: Int64 = 300, pending: Int64 = 0, closesIn: Int32 = 2_664) -> WalletStakingInfo {
        return WalletStakingInfo(
            isHalted: false, depositsClosed: false, apr: apr, staked: staked * self.gram, available: available * self.gram,
            pending: pending * self.gram, roundClosesAt: self.now + closesIn
        )
    }

    private func row(
        _ action: WalletStakingAction?, id: String = "100:hash", amount: Int64, timestamp: Int32? = nil,
        direction: WalletContext.Transaction.Direction = .outgoing, hash: String? = "rowhash",
        status: WalletContext.Transaction.Status = .completed, presentationId: String? = nil
    ) -> WalletContext.Transaction {
        return WalletContext.Transaction(
            id: id, presentationId: presentationId, transactionHash: hash, logicalTime: "100", timestamp: timestamp ?? self.now,
            direction: direction, amount: amount, fee: 1, peer: .unsupported, comment: nil, status: status, stakingAction: action
        )
    }

    private func pending(_ operation: WalletContext.StakingOperation?, amount: Int64, msgHash: String = "msghash") -> WalletContext.PendingTransfer {
        return WalletContext.PendingTransfer(
            id: "p1", recipient: try! convertTonAddress(value: "0:" + String(repeating: "ab", count: 32), format: .userFriendly(bounceable: true, testnet: false)),
            amount: amount, comment: nil, sentTransfer: WalletSentTransfer(gasless: false, msgHash: msgHash),
            createdAt: self.now, status: .confirmed, stakingOperation: operation
        )
    }

    func testYearlyReward() {
        XCTAssertEqual(WalletContext.stakingYearlyReward(amount: 1_000 * self.gram, apr: 0.042), 42 * self.gram)
        XCTAssertEqual(WalletContext.stakingYearlyReward(amount: 0, apr: 0.042), 0)
        XCTAssertEqual(WalletContext.stakingYearlyReward(amount: self.gram, apr: .nan), 0)
        XCTAssertEqual(WalletContext.stakingYearlyReward(amount: self.gram, apr: -1.0), 0)
    }

    func testWithdrawalSplit() {
        let split = WalletContext.stakingWithdrawalSplit(amount: 500 * self.gram, info: self.info())
        XCTAssertEqual(split, WalletContext.StakingWithdrawalSplit(immediate: 300 * self.gram, deferred: 200 * self.gram))
        XCTAssertEqual(WalletContext.stakingWithdrawalSplit(amount: 100 * self.gram, info: self.info()).deferred, 0)
        XCTAssertEqual(WalletContext.stakingWithdrawalSplit(amount: 5_000 * self.gram, info: self.info()).deferred, 700 * self.gram)
        XCTAssertEqual(WalletContext.stakingWithdrawalSplit(amount: 100 * self.gram, info: self.info(available: 0)).immediate, 0)
    }

    func testPendingSumIsShownOnTheOnlyWaitingRow() {
        let info = self.info(pending: 200)
        let waiting = self.row(.withdrawPending, amount: 0)
        let result = WalletContext.pendingStakingWithdrawals(transactions: [waiting, self.row(.withdraw, id: "99:a", amount: 5)], info: info, now: self.now)
        XCTAssertEqual(result, [waiting.presentationId: WalletContext.PendingStakingWithdrawal(amount: 200 * self.gram, closesAt: info.roundClosesAt)])
    }

    func testPendingSumIsNotSplitBetweenRows() {
        let info = self.info(pending: 200)
        let rows = [self.row(.withdrawPending, id: "1:a", amount: 0), self.row(.withdrawPending, id: "2:b", amount: 0)]
        let result = WalletContext.pendingStakingWithdrawals(transactions: rows, info: info, now: self.now)
        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.values.allSatisfy { $0.amount == nil })
    }

    func testPaidOrPreviousRoundRowsDoNotWait() {
        let waiting = self.row(.withdrawPending, amount: 0)
        XCTAssertTrue(WalletContext.pendingStakingWithdrawals(transactions: [waiting], info: nil, now: self.now).isEmpty)
        XCTAssertTrue(WalletContext.pendingStakingWithdrawals(transactions: [waiting], info: self.info(pending: 1, closesIn: -1), now: self.now).isEmpty)
        let old = self.row(.withdrawPending, amount: 0, timestamp: self.now - 70_000)
        XCTAssertTrue(WalletContext.pendingStakingWithdrawals(transactions: [old], info: self.info(pending: 1), now: self.now).isEmpty)
    }

    // The server's pending sum lagged two and a half minutes behind a withdrawal it had put off (logged 2026-11-30): the row waits at once, for the
    // amount this device asked for.
    func testRowWaitsWithoutThePendingSum() {
        let waiting = self.row(.withdrawPending, id: "120095127000014:oRKz", amount: 0, hash: "oRKz")
        let request = WalletStakingWithdrawalRequest(amount: 4_990_000_000, createdAt: self.now - 7, messageHash: "oRKz")
        let info = self.info(pending: 0)
        XCTAssertEqual(WalletContext.pendingStakingWithdrawals(transactions: [waiting], info: info, now: self.now)[waiting.presentationId], WalletContext.PendingStakingWithdrawal(amount: nil, closesAt: info.roundClosesAt))
        XCTAssertEqual(WalletContext.pendingStakingWithdrawals(transactions: [waiting], info: info, requests: [request], now: self.now)[waiting.presentationId]?.amount, 4_990_000_000)
        XCTAssertEqual(WalletContext.pendingStakingPayout(transactions: [waiting], info: info, requests: [request], now: self.now)?.amount, 4_990_000_000)
        XCTAssertEqual(WalletContext.pendingStakingPayout(transactions: [waiting], info: info, requests: [], now: self.now), WalletContext.PendingStakingWithdrawal(amount: nil, closesAt: info.roundClosesAt))
        XCTAssertNil(WalletContext.pendingStakingPayout(transactions: [], info: info, requests: [request], now: self.now))
        // The server's sum wins once it has one.
        XCTAssertEqual(WalletContext.pendingStakingPayout(transactions: [waiting], info: self.info(pending: 5), requests: [request], now: self.now)?.amount, 5 * self.gram)
    }

    func testRequestsFindTheirRows() {
        let info = self.info(pending: 0)
        let first = self.row(.withdrawPending, id: "1:a", amount: 0, timestamp: self.now - 100, hash: "a")
        let second = self.row(.withdrawPending, id: "2:b", amount: 0, timestamp: self.now - 50, hash: "b")
        // The second by its hash, the first by its time.
        let requests = [
            WalletStakingWithdrawalRequest(amount: 2 * self.gram, createdAt: self.now - 55, messageHash: "b"),
            WalletStakingWithdrawalRequest(amount: 1 * self.gram, createdAt: self.now - 105, messageHash: nil)
        ]
        let result = WalletContext.pendingStakingWithdrawals(transactions: [second, first], info: info, requests: requests, now: self.now)
        XCTAssertEqual(result[first.presentationId]?.amount, 1 * self.gram)
        XCTAssertEqual(result[second.presentationId]?.amount, 2 * self.gram)
        XCTAssertEqual(WalletContext.pendingStakingPayout(transactions: [second, first], info: info, requests: requests, now: self.now)?.amount, 3 * self.gram)
    }

    func testAPaidWithdrawalNoLongerWaits() {
        let info = self.info(pending: 0)
        let waiting = self.row(.withdrawPending, id: "1:a", amount: 0, timestamp: self.now - 3_000, hash: "a")
        let request = WalletStakingWithdrawalRequest(amount: 5 * self.gram, createdAt: self.now - 3_005, messageHash: "a")
        let payout = self.row(.withdraw, id: "2:b", amount: 5 * self.gram - 3_000_000, timestamp: self.now - 1_000, direction: .incoming, hash: "b")
        XCTAssertTrue(WalletContext.pendingStakingWithdrawals(transactions: [payout, waiting], info: info, requests: [request], now: self.now).isEmpty)
        // A withdrawal of the same amount that was paid at once is not that payout.
        let instant = WalletStakingWithdrawalRequest(amount: 5 * self.gram, createdAt: self.now - 1_005, messageHash: "b")
        XCTAssertEqual(WalletContext.pendingStakingWithdrawals(transactions: [payout, waiting], info: info, requests: [request, instant], now: self.now).count, 1)
    }

    func testStakingRowsAreAlwaysInHistory() {
        XCTAssertTrue(self.row(.withdrawPending, amount: 0, direction: .incoming).isVisibleInWalletHistory)
        XCTAssertFalse(self.row(nil, amount: 0, direction: .incoming).isVisibleInWalletHistory)
    }

    func testPendingDepositShowsItsNetAmount() throws {
        let pending = self.pending(WalletContext.StakingOperation(action: .deposit, amount: 1_000 * self.gram), amount: 1_001 * self.gram)
        let transaction = try XCTUnwrap(walletPendingTransferTransaction(pending))
        XCTAssertEqual(transaction.amount, -1_000 * self.gram)
        XCTAssertEqual(transaction.direction, .outgoing)
        XCTAssertEqual(transaction.stakingAction, .deposit)
        XCTAssertEqual(transaction.status, .pending)
    }

    func testPendingOperationSurvivesEncoding() throws {
        let pending = self.pending(WalletContext.StakingOperation(action: .withdraw, amount: 5), amount: 1_050_000_000)
        XCTAssertEqual(try JSONDecoder().decode(WalletContext.PendingTransfer.self, from: JSONEncoder().encode(pending)), pending)
        let accepted = acceptedWalletTransferSubmission(pending: pending, messageHash: nil, phase: .submitted, acceptedAt: self.now)
        XCTAssertEqual(accepted?.stakingOperation, pending.stakingOperation)
    }

    func testStoredTransactionKeepsTheAction() throws {
        let transaction = self.row(.withdraw, amount: 5, direction: .incoming)
        let stored = try JSONDecoder().decode(WalletStoredTransaction.self, from: JSONEncoder().encode(WalletStoredTransaction(transaction)))
        XCTAssertEqual(stored.transaction(peers: [:]), transaction)
    }

    func testMessageHashLookupResolvesTheOperation() {
        let pending = self.pending(WalletContext.StakingOperation(action: .withdraw, amount: 5), amount: 1_050_000_000)
        let row = self.row(.withdraw, amount: 5 * self.gram, direction: .incoming)
        XCTAssertEqual(walletTransferResolutionCandidate(pending, transactions: [row]), row)
    }

    func testHistoryRowWithoutASharedHashResolvesTheOperation() {
        let deposit = self.pending(WalletContext.StakingOperation(action: .deposit, amount: 1_000 * self.gram), amount: 1_001 * self.gram)
        func reconciled(_ row: WalletContext.Transaction) -> Int {
            return walletPendingTransfersReconciledWithHistory([deposit], transactions: [row], streamingTransactionHashes: { _ in nil }).removedPendingCount
        }
        XCTAssertEqual(reconciled(self.row(.deposit, amount: -1_000 * self.gram, timestamp: self.now + 5)), 1)
        XCTAssertEqual(reconciled(self.row(.deposit, amount: -1_000 * self.gram, timestamp: self.now - 600)), 0)
        XCTAssertEqual(reconciled(self.row(.deposit, amount: -500 * self.gram, timestamp: self.now + 5)), 0)
        XCTAssertEqual(reconciled(self.row(.withdraw, amount: 1_000 * self.gram, timestamp: self.now + 5)), 0)
        XCTAssertEqual(reconciled(self.row(.deposit, amount: -1_000 * self.gram, timestamp: self.now + 5, presentationId: "pending:other")), 0)
    }

    // One deposit under two transactions of its trace (logged 2026-11-30): the history has it with the sent message's
    // hash, the msg-hash lookup with the wallet's own transaction.
    func testLookupOfAnOperationInHistoryIsNotASecondRow() {
        let messageHash = "zb+3IY5gcw5WBEVmLUGJj85mfF3HOYAfv2KmMAxW+8A="
        let inHistory = self.row(.deposit, id: "120079921000032:" + messageHash, amount: -5 * self.gram, timestamp: self.now + 2, hash: messageHash, presentationId: "pending:p1")
        let lookup = self.row(.deposit, id: "120079921000023:JuyX", amount: -5 * self.gram, hash: "JuyX")
        let final = walletFinalTransactionInHistory(lookup, messageHash: messageHash, history: [inHistory])
        XCTAssertEqual(final, inHistory)
        XCTAssertEqual(mergeTransactions(existing: [inHistory], new: [final]), [inHistory])
    }

    // A withdrawal's row shares no hash with its message: the same action, time and amount are the same operation.
    func testLookupOfAWithdrawalInHistoryIsNotASecondRow() {
        let inHistory = self.row(.withdraw, id: "120075613000011:lGwN", amount: 4_997_000_000, direction: .incoming, hash: "lGwN")
        let lookup = self.row(.withdraw, id: "120075613000003:bTq9", amount: 4_997_000_000, direction: .incoming, hash: "bTq9")
        XCTAssertEqual(walletFinalTransactionInHistory(lookup, messageHash: "4xPM", history: [inHistory]), inHistory)
    }

    func testHistoryPageReplacesALookupThatCameDuringItsRequest() {
        let lookup = self.row(.deposit, id: "120079921000023:JuyX", amount: -5 * self.gram, hash: "JuyX")
        let inHistory = self.row(.deposit, id: "120079921000032:zb", amount: -5 * self.gram, hash: "zb")
        var history = WalletTransactionHistory()
        let state = history.applyRefresh(
            WalletTransactionHistory.Page(items: [inHistory], nextOffset: nil),
            previous: WalletContext.TransactionsState(items: [lookup], offset: 1, canLoadMore: false, isLoadingMore: false, error: nil),
            retaining: [lookup]
        )
        XCTAssertEqual(state.items, [inHistory])
    }

    func testLookupOfAnotherOperationKeepsItsRow() {
        let earlier = self.row(.deposit, id: "1:a", amount: -5 * self.gram, timestamp: self.now - 60, hash: "a")
        let lookup = self.row(.deposit, id: "2:b", amount: -5 * self.gram, hash: "b")
        XCTAssertEqual(walletFinalTransactionInHistory(lookup, messageHash: "m", history: [earlier]), lookup)
        let transfer = self.row(nil, id: "3:c", amount: -5 * self.gram, hash: "c")
        XCTAssertEqual(walletFinalTransactionInHistory(transfer, messageHash: "m", history: [self.row(.deposit, id: "4:m", amount: -5 * self.gram, hash: "m")]), transfer)
    }

    func testRawPartsOfAnOperationAreHidden() {
        let rows = [self.row(.deposit, amount: -1_000 * self.gram)]
        func hidden(_ direction: WalletContext.Transaction.Direction, _ amount: Int64, at timestamp: Int32? = nil) -> Bool {
            return walletStreamingTransactionIsPartOfStakingRow(self.row(nil, amount: amount, timestamp: timestamp, direction: direction), rows: rows)
        }
        XCTAssertTrue(hidden(.outgoing, -1_001 * self.gram))
        XCTAssertTrue(hidden(.incoming, 950_000_000))
        XCTAssertFalse(hidden(.incoming, 50 * self.gram))
        XCTAssertFalse(hidden(.outgoing, -20 * self.gram))
        XCTAssertFalse(hidden(.outgoing, -1_001 * self.gram, at: self.now + 600))
        XCTAssertFalse(walletStreamingTransactionIsPartOfStakingRow(self.row(nil, amount: 950_000_000, direction: .incoming), rows: []))
    }

    func testPaidWithdrawalHidesItsRawPayout() {
        let rows = [self.row(.withdraw, amount: 300 * self.gram, direction: .incoming)]
        XCTAssertTrue(walletStreamingTransactionIsPartOfStakingRow(self.row(nil, amount: 300 * self.gram + 10_000_000, direction: .incoming), rows: rows))
        XCTAssertFalse(walletStreamingTransactionIsPartOfStakingRow(self.row(nil, amount: 310 * self.gram, direction: .incoming), rows: rows))
    }
}
