import Foundation
import XCTest
import TelegramCore
@testable import WalletContext

/// The presented transaction list is keyed by `presentationId`; two rows with one id leave an empty row on screen.
final class WalletTransactionPresentationIdTests: XCTestCase {
    private func transaction(id: String, presentationId: String? = nil, status: WalletContext.Transaction.Status = .completed) -> WalletContext.Transaction {
        return WalletContext.Transaction(
            id: id,
            presentationId: presentationId,
            logicalTime: "1",
            timestamp: 1,
            direction: .outgoing,
            amount: -1,
            fee: 0,
            peer: .address("address", domain: nil),
            comment: nil,
            status: status
        )
    }

    func testUniqueListIsReturnedUnchanged() {
        let list = [self.transaction(id: "a"), self.transaction(id: "b", presentationId: "pending:1")]
        XCTAssertEqual(walletTransactionsWithUniquePresentationIds(list), list)
    }

    func testPendingRowGivesWayToItsSettledRow() {
        let pending = self.transaction(id: "pending:1", status: .pending)
        let settled = self.transaction(id: "10:hash", presentationId: "pending:1")
        let other = self.transaction(id: "9:other")
        for list in [[pending, settled, other], [settled, pending, other]] {
            let result = walletTransactionsWithUniquePresentationIds(list)
            XCTAssertEqual(result.map(\.id), ["10:hash", "9:other"])
            XCTAssertEqual(result.map(\.presentationId), ["pending:1", "9:other"])
        }
    }

    func testDifferentSettledTransactionsBothStay() {
        let first = self.transaction(id: "10:hash", presentationId: "pending:1")
        let second = self.transaction(id: "11:hash", presentationId: "pending:1")
        let result = walletTransactionsWithUniquePresentationIds([first, second])
        XCTAssertEqual(result.map(\.id), ["10:hash", "11:hash"])
        XCTAssertEqual(result.map(\.presentationId), ["pending:1", "11:hash"])
    }

    func testTheSameTransactionTwiceIsOneRow() {
        let row = self.transaction(id: "10:hash")
        let result = walletTransactionsWithUniquePresentationIds([row, self.transaction(id: "9:other"), row])
        XCTAssertEqual(result.map(\.id), ["10:hash", "9:other"])
    }

    func testResultNeverRepeatsAPresentationId() {
        let list = [
            self.transaction(id: "b", presentationId: "a"),
            self.transaction(id: "a"),
            self.transaction(id: "c", presentationId: "a"),
            self.transaction(id: "pending:2", presentationId: "a", status: .pending)
        ]
        let ids = walletTransactionsWithUniquePresentationIds(list).map(\.presentationId)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids, ["a", "c"])
    }
}
