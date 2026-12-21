import Foundation
import SwiftSignalKit
import TelegramCore
import WalletEngineFFI

// Binding a collectible username's TON DNS domain to the wallet: `fragment.assignUsername` without a peer returns the
// transaction (`AssignCollectibleUsernameResult.wallet`), which the wallet sends unchanged, the user confirming it in the
// TON Connect window as a widget's transaction (`WalletWidgetCalls.swift`): prepared, emulated, then `submitTransfer`.
// The payment for a username's bot permission (`fragment.assignUsername` with a bot) is the same kind of transaction.

@available(macOS 10.15, *)
public extension WalletContext {
    /// The binding's transaction prepared by the wallet: `request` for the window, and the transfer to send once
    /// confirmed.
    struct UsernameBindingTransaction: Equatable, Sendable {
        public let request: TonConnectOperationRequest
        let transfer: PreparedTransfer

        /// The network fee alone, in nanotons.
        public var fee: Int64 {
            return self.transfer.fee
        }

        /// What the binding costs the wallet: the amount sent to the NFT and the network fee, in nanotons.
        public var totalCost: Int64? {
            let (sum, overflow) = self.transfer.amount.addingReportingOverflow(self.transfer.fee)
            return overflow ? nil : sum
        }
    }

    /// One message of `amount` nanotons to the NFT at `nftAddress`, with `payload` (a BOC) as its body; the window names
    /// `applicationName` and `domain` as the requester. Fails `insufficientBalance` when the balance is short of the
    /// amount and its fee.
    func prepareUsernameBinding(nftAddress: String, payload: Data, amount: Int64, applicationName: String, domain: String) -> Signal<UsernameBindingTransaction, WalletError> {
        return self.signal(
            name: "preparing_username_binding",
            discardResult: { [impl = self.impl] prepared in
                Task { await impl.discardPreparedTransfer(prepared.transfer) }
            }
        ) { impl, operationId in
            try await impl.prepareUsernameBinding(nftAddress: nftAddress, payload: payload, amount: amount, applicationName: applicationName, domain: domain, operationId: operationId)
        }
    }

    /// The user declined: the prepared transfer is dropped.
    func discardUsernameBinding(_ prepared: UsernameBindingTransaction) {
        let _ = self.discardPreparedTransfer(prepared.transfer).start()
    }

    /// Sends the confirmed binding (`wallet.sendTransfer`; the wallet's passcode if protection is on).
    func submitUsernameBinding(_ prepared: UsernameBindingTransaction) -> Signal<Never, WalletError> {
        return self.submitTransfer(prepared.transfer)
        |> ignoreValues
    }
}

@available(macOS 10.15, *)
extension WalletContextImpl {
    func prepareUsernameBinding(nftAddress: String, payload: Data, amount: Int64, applicationName: String, domain: String, operationId: UUID) async throws -> WalletContext.UsernameBindingTransaction {
        return try await self.performOperation(.preparingTransfer, operationId: operationId) {
            guard case let .wallet(info) = self.currentState.phase, info.canSign else {
                throw WalletError.unavailable
            }
            guard amount >= 0 else {
                throw WalletError.invalidAmount
            }
            let destination = try WalletTransferDestination(nftAddress)
            let message = SendMessage(
                destination: destination.address,
                amount: .exact(nanograms: String(amount)),
                body: .rawPayload(boc: payload.base64EncodedString()),
                bounce: destination.bounce,
                stateInit: nil
            )
            let intent = SendIntent(expiration: .engineDefault, messages: [message])
            let preview = try await self.runtime.previewSend(intent: intent)
            try Task.checkCancellation()
            guard let fee = Int64(preview.emulation.walletFeesNanograms) else {
                throw WalletError.previewFailed
            }
            if let balance = self.currentState.balance.currentValue, amount > balance || fee > balance - amount {
                let (required, overflow) = amount.addingReportingOverflow(fee)
                throw WalletError.insufficientBalance(required: overflow ? Int64.max : required)
            }
            let transfer = PreparedTransfer(
                id: UUID().uuidString.lowercased(),
                recipient: destination.address,
                amount: amount,
                comment: nil,
                fee: fee,
                expiresAt: Int32(clamping: preview.validUntil)
            )
            self.preparedTransfers[transfer.id] = PreparedEngineTransferRecord(
                walletAddress: info.address,
                transfer: transfer,
                request: .send(intent),
                allowsGasless: false
            )
            self.removeExpiredPreparedTransfers()
            let request = Self.tonConnectOperation(id: transfer.id, applicationName: applicationName, domain: domain, icon: nil, preview: preview)
            return WalletContext.UsernameBindingTransaction(request: request, transfer: transfer)
        }
    }
}
