import Foundation
import XCTest
import TelegramCore
import WalletEngineFFI
@testable import WalletContext

/// A Fragment on-chain sale step (buy, list, cancel) is one message to the lot's contract: `amount` nanotons, the
/// server's payload as the body (none for a purchase), always bounceable so a refused call returns the TON.
final class WalletGiftOnchainSaleTests: XCTestCase {
    private func address(_ format: TonAddressFormat) -> String {
        return try! convertTonAddress(value: "0:" + String(repeating: "ab", count: 32), format: format)
    }

    func testEmptyPayloadBuildsBodylessMessage() throws {
        let message = try walletGiftOnchainSaleMessage(address: self.address(.userFriendly(bounceable: true, testnet: false)), amount: 5_000_000_000, payload: Data())
        guard case .empty = message.body else {
            return XCTFail("expected an empty body, got \(message.body)")
        }
        guard case let .exact(nanograms) = message.amount else {
            return XCTFail("expected an exact amount")
        }
        XCTAssertEqual(nanograms, "5000000000")
    }

    func testPayloadBecomesRawBody() throws {
        let payload = Data([0xb5, 0xee, 0x9c, 0x72])
        let message = try walletGiftOnchainSaleMessage(address: self.address(.userFriendly(bounceable: true, testnet: false)), amount: 100_000_000, payload: payload)
        guard case let .rawPayload(boc) = message.body else {
            return XCTFail("expected a raw payload body")
        }
        XCTAssertEqual(boc, payload.base64EncodedString())
    }

    func testRecipientIsTheLotContractAndBounceable() throws {
        let bounceable = self.address(.userFriendly(bounceable: true, testnet: false))
        for given in [self.address(.raw), self.address(.userFriendly(bounceable: false, testnet: false)), bounceable] {
            let message = try walletGiftOnchainSaleMessage(address: given, amount: 1, payload: Data())
            XCTAssertEqual(message.destination, bounceable)
            XCTAssertTrue(message.bounce)
        }
    }

    func testTestnetAndGarbageAddressesAreRefused() {
        XCTAssertThrowsError(try walletGiftOnchainSaleMessage(address: self.address(.userFriendly(bounceable: true, testnet: true)), amount: 1, payload: Data()))
        XCTAssertThrowsError(try walletGiftOnchainSaleMessage(address: "not an address", amount: 1, payload: Data()))
        XCTAssertThrowsError(try walletGiftOnchainSaleMessage(address: self.address(.raw), amount: -1, payload: Data()))
    }

    // A purchase's msg-hash lookup returns the trace's wallet transaction: the bought NFT arriving from the lot's
    // contract, at the same address the TON went to, under its own transaction hash (logged 2026-11-05, Cat-5123).
    private let msgHash = "jGb6RYKui2VCbtve28560cHEkxCXJBIOWIlcZoUI4S8="

    private func purchasePending(recipient: String, collectibleAddress: String? = nil) -> WalletContext.PendingTransfer {
        return WalletContext.PendingTransfer(id: "p1", recipient: recipient, amount: 5_000_000_000, comment: nil, collectibleAddress: collectibleAddress, createdAt: 1_793_871_470, status: .pending)
    }

    private func incomingNft(at address: String, status: WalletContext.Transaction.Status = .completed) -> WalletContext.Transaction {
        return WalletContext.Transaction(
            id: "114638856000007:2fl2fJ10N+cp7DbzfzkL7W5NeGKMxxhQx1wnxSKngE8=",
            transactionHash: "2fl2fJ10N+cp7DbzfzkL7W5NeGKMxxhQx1wnxSKngE8=",
            logicalTime: "114638856000007",
            timestamp: 1_793_871_474,
            direction: .incoming,
            amount: 0,
            fee: 1_390_017,
            peer: .address(self.address(.userFriendly(bounceable: false, testnet: false)), domain: nil),
            comment: nil,
            collectible: WalletContext.Transaction.CollectibleTransfer(address: address, name: "cat-5123", image: nil, kind: .gift),
            status: status
        )
    }

    func testPurchaseIsConfirmedByTheArrivingNft() {
        let lot = self.address(.userFriendly(bounceable: true, testnet: false))
        let pending = self.purchasePending(recipient: lot)
        let arrived = self.incomingNft(at: self.address(.userFriendly(bounceable: false, testnet: false)))
        XCTAssertEqual(walletTransactionsApplicableToMessageHash([arrived], self.msgHash, pendings: [pending]), [arrived])
        XCTAssertEqual(walletTransferResolutionCandidate(pending, transactions: [arrived]), arrived)
    }

    func testOtherIncomingNftsDoNotConfirmAPurchase() {
        let pending = self.purchasePending(recipient: self.address(.userFriendly(bounceable: true, testnet: false)))
        let elsewhere = try! convertTonAddress(value: "0:" + String(repeating: "cd", count: 32), format: .userFriendly(bounceable: false, testnet: false))
        let other = self.incomingNft(at: elsewhere)
        XCTAssertEqual(walletTransactionsApplicableToMessageHash([other], self.msgHash, pendings: [pending]), [])
        XCTAssertNil(walletTransferResolutionCandidate(pending, transactions: [other]))
        XCTAssertNil(walletTransferResolutionCandidate(pending, transactions: [self.incomingNft(at: self.address(.raw), status: .pending)]))
    }

    func testASentCollectibleIsNotConfirmedByAnIncomingNft() {
        // Sending an NFT away is never confirmed by an NFT arriving, even at the same address.
        let nft = self.address(.userFriendly(bounceable: true, testnet: false))
        let pending = self.purchasePending(recipient: nft, collectibleAddress: nft)
        let arrived = self.incomingNft(at: nft)
        XCTAssertEqual(walletTransactionsApplicableToMessageHash([arrived], self.msgHash, pendings: [pending]), [])
        XCTAssertNil(walletTransferResolutionCandidate(pending, transactions: [arrived]))
    }

    // A sale step (re-pricing, unlisting) or an offer sends TON to Telegram's contract. The server reports it as an
    // on-chain gift operation, which names no counterparty address, and under two transactions: the history has it
    // at one logical time with the sent message's hash, the msg-hash lookup at another with the wallet's own
    // transaction hash (logged 2026-11-18, CrystalBall-796 re-priced from 100 to 50).
    private let repriceMsgHash = "aSfXU9/CUwrq6Di25sxRgAzvUhxeHy9ehyq469LvLi4="

    private func repricePending(collectibleAddress: String? = nil, status: WalletContext.PendingTransfer.Status = .confirmed) -> WalletContext.PendingTransfer {
        return WalletContext.PendingTransfer(
            id: "p1",
            recipient: self.address(.userFriendly(bounceable: true, testnet: false)),
            amount: 165_678,
            comment: nil,
            collectibleAddress: collectibleAddress,
            sentTransfer: WalletSentTransfer(gasless: false, msgHash: self.repriceMsgHash),
            transactionHash: "QlY8zfaQ48L1t7fyRiO2lNqMBp9e6iAG09RSnNIbhz0=",
            createdAt: 1_794_937_370,
            status: status
        )
    }

    private func repriceOperation(logicalTime: String, hash: String, fee: Int64, action: WalletOnchainGiftAction? = .changePrice(oldPrice: 100_000_000_000, newPrice: 50_000_000_000)) -> WalletContext.Transaction {
        let gift = try! convertTonAddress(value: "0:" + String(repeating: "ef", count: 32), format: .userFriendly(bounceable: false, testnet: false))
        return WalletContext.Transaction(
            id: "\(logicalTime):\(hash)",
            transactionHash: hash,
            logicalTime: logicalTime,
            timestamp: 1_794_937_379,
            direction: .outgoing,
            amount: -165_678,
            fee: fee,
            peer: .unsupported,
            comment: nil,
            collectible: WalletContext.Transaction.CollectibleTransfer(address: gift, name: "crystalball-796", image: nil, kind: .gift),
            onchainGiftAction: action
        )
    }

    private var repriceInHistory: WalletContext.Transaction {
        return self.repriceOperation(logicalTime: "117306008000041", hash: self.repriceMsgHash, fee: 0)
    }

    private var repriceFromLookup: WalletContext.Transaction {
        return self.repriceOperation(logicalTime: "117306008000039", hash: "QlY8zfaQ48L1t7fyRiO2lNqMBp9e6iAG09RSnNIbhz0=", fee: 425_602)
    }

    func testSaleStepIsConfirmedByItsOnchainGiftOperation() {
        let pending = self.repricePending()
        let found = self.repriceFromLookup
        XCTAssertEqual(walletTransactionsApplicableToMessageHash([found], self.repriceMsgHash, pendings: [pending]), [found])
        XCTAssertEqual(walletTransferResolutionCandidate(pending, transactions: [found]), found)
    }

    func testSaleStepResolvesToTheHistoryRowOfItsOperation() {
        // The history's row is the one on screen: the lookup's transaction must not become a second row of it.
        let pending = self.repricePending()
        let history = self.repriceInHistory
        XCTAssertEqual(walletHistoryTransactionForPending(pending, transactions: [history]), history)
        XCTAssertEqual(walletTransferResolutionCandidate(pending, transactions: [self.repriceFromLookup], history: [history]), history)
    }

    func testConfirmedSaleStepLeavesWithTheHistoryRowOfItsOperation() {
        let pending = self.repricePending()
        let reconciled = walletPendingTransfersReconciledWithHistory([pending], transactions: [self.repriceInHistory], streamingTransactionHashes: { _ in nil })
        XCTAssertEqual(reconciled.pendingTransfers, [])
        XCTAssertEqual(reconciled.removedPendingCount, 1)
    }

    func testAPlainTransactionWithTheMessageHashDoesNotResolveASaleStep() {
        // Only an on-chain gift operation stands for a transfer whose recipient it does not name.
        let pending = self.repricePending()
        let plain = self.repriceOperation(logicalTime: "117306008000041", hash: self.repriceMsgHash, fee: 0, action: nil)
        XCTAssertNil(walletHistoryTransactionForPending(pending, transactions: [plain]))
        let reconciled = walletPendingTransfersReconciledWithHistory([pending], transactions: [plain], streamingTransactionHashes: { _ in nil })
        XCTAssertEqual(reconciled.pendingTransfers, [pending])
    }

    func testASentCollectibleIsNotConfirmedByAnOnchainGiftOperation() {
        // A collectible leaving the wallet is matched by its own rules, never by another operation on a gift.
        let pending = self.repricePending(collectibleAddress: self.address(.userFriendly(bounceable: true, testnet: false)))
        XCTAssertEqual(walletTransactionsApplicableToMessageHash([self.repriceFromLookup], self.repriceMsgHash, pendings: [pending]), [])
        XCTAssertNil(walletTransferResolutionCandidate(pending, transactions: [self.repriceFromLookup]))
    }

    func testTwoOnchainGiftOperationsForOneMessageResolveNothing() {
        let pending = self.repricePending()
        let other = self.repriceOperation(logicalTime: "117306008000050", hash: "kNoEKw7juxSEdmYLf8vuDx753oeb3nKYaqb82bvX//A=", fee: 0, action: .delist)
        XCTAssertNil(walletTransferResolutionCandidate(pending, transactions: [self.repriceFromLookup, other]))
    }
}
