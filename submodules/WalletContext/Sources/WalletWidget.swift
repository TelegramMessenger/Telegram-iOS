import Foundation
import SwiftSignalKit
import TelegramCore
import WalletEngineFFI

@available(macOS 10.15, *)
public struct WidgetWalletPreparedCall: Sendable {
    public let presentation: WalletContext.TonConnectOperationRequest
    let wallet: WalletContext.WalletInfo
    let transfer: WalletContext.PreparedTransfer?
    let signature: TonConnectSignDataPayload?
}

@available(macOS 10.15, *)
struct WidgetWalletPayload {
    let transaction: SendIntent?
    let signature: TonConnectSignDataPayload?
    let expiresAt: UInt64?

    init(method: String, json: String, wallet: WalletContext.WalletInfo, now: UInt64) throws {
        guard let bytes = json.data(using: .utf8), bytes.count <= 131072,
              let object = try JSONSerialization.jsonObject(with: bytes) as? [String: Any] else { throw WalletContext.WalletError.invalidAddress }
        if let network = object["network"] as? String, network != "-239" { throw TonConnectFailure.wrongNetwork }
        if let from = object["from"] as? String, !walletEngineAddressesEqual(from, wallet.address) { throw TonConnectFailure.keyMismatch }
        switch method {
        case "sendTransaction":
            var expiration: SendExpiration = .engineDefault
            var until: UInt64?
            if let value = object["valid_until"] as? NSNumber {
                guard CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite,
                      value.doubleValue.rounded(.towardZero) == value.doubleValue,
                      value.doubleValue > Double(now), value.doubleValue < Double(UInt32.max) else { throw TonConnectFailure.expired }
                until = value.uint64Value
                expiration = .exact(unixTimestamp: value.uint64Value)
            }
            guard let batch = object["messages"] as? [[String: Any]], (1...255).contains(batch.count) else { throw WalletContext.WalletError.invalidAmount }
            let messages = try batch.map { message -> SendMessage in
                guard let address = message["address"] as? String, let amount = message["amount"] as? String,
                      !amount.isEmpty, amount.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { throw WalletContext.WalletError.invalidAmount }
                let parsed = try parseTonAddress(value: address)
                guard case let .userFriendly(bounceable, testnet) = parsed.format, !testnet else { throw WalletContext.WalletError.invalidAddress }
                return SendMessage(destination: address, amount: .exact(nanograms: amount), body: (message["payload"] as? String).map { .rawPayload(boc: $0) } ?? .empty, bounce: bounceable, stateInit: message["stateInit"] as? String)
            }
            transaction = SendIntent(expiration: expiration, messages: messages)
            signature = nil
            expiresAt = until
        case "signData":
            let payload: WalletEngineFFI.TonConnectSignDataPayload
            switch object["type"] as? String {
            case "text":
                guard let value = object["text"] as? String else { throw WalletContext.WalletError.invalidAmount }
                payload = .text(text: value)
            case "binary":
                guard let value = object["bytes"] as? String else { throw WalletContext.WalletError.invalidAmount }
                payload = .binary(bytes: value)
            case "cell":
                guard let schema = object["schema"] as? String, let cell = object["cell"] as? String else { throw WalletContext.WalletError.invalidAmount }
                payload = .cell(schema: schema, cell: cell)
            default: throw WalletContext.WalletError.invalidAmount
            }
            signature = try TonConnectSignDataPayload(WalletEngineFFI.TonConnectSignDataRequest(payload: payload, network: object["network"] as? String, from: object["from"] as? String))
            transaction = nil
            expiresAt = nil
        default: throw WalletContext.WalletError.unavailable
        }
    }
}

@available(macOS 10.15, *)
public extension WalletContext {
    func prepareWidgetWalletCall(method: String, json: String, botId: Int64, botName: String, botUsername: String?) -> Signal<WidgetWalletPreparedCall, WalletError> {
        signal(name: "widget_wallet_prepare", discardResult: { [impl] value in
            if let transfer = value.transfer { Task { await impl.discardPreparedTransfer(transfer) } }
        }) { impl, operationId in
            try await impl.prepareWidgetWalletCall(method: method, json: json, botId: botId, botName: botName, botUsername: botUsername, operationId: operationId)
        }
    }

    func discardWidgetWalletCall(_ call: WidgetWalletPreparedCall) {
        if let transfer = call.transfer { Task { await impl.discardPreparedTransfer(transfer) } }
    }

    func completeWidgetWalletCall(_ call: WidgetWalletPreparedCall) -> Signal<BotWidgetQueryType, WalletError> {
        if let transfer = call.transfer {
            return signal(name: "widget_wallet_check") { impl, _ in
                try await impl.checkWidgetWallet(call.wallet)
                return true
            } |> mapToSignal { _ in
                self.submitTransfer(transfer) |> mapToSignal { pending in
                    self.signal(name: "widget_wallet_outcome") { impl, _ in
                        let wallet = try await impl.widgetWalletOutcome(call.wallet)
                        guard let hash = pending.normalizedHash, !hash.isEmpty else { throw WalletError.network }
                        return .sentTransaction(wallet: wallet, messageHash: hash)
                    }
                }
            }
        }
        return signal(name: "widget_wallet_sign") { impl, operationId in
            try await impl.signWidgetWalletCall(call, operationId: operationId)
        }
    }
}

@available(macOS 10.15, *)
extension WalletContextImpl {
    func checkWidgetWallet(_ expected: WalletContext.WalletInfo) throws {
        guard !isShutdown, case let .wallet(info) = currentState.phase, info.canSign,
              info.address == expected.address, info.publicKey == expected.publicKey else { throw WalletError.unavailable }
    }

    func widgetWalletOutcome(_ expected: WalletContext.WalletInfo, publicKey: Data? = nil) async throws -> BotWidgetUserWallet {
        try checkWidgetWallet(expected)
        let stateInit = try await runtime.widgetWalletStateInit(address: expected.address)
        try checkWidgetWallet(expected)
        guard let balance = currentState.balance.currentValue else { throw WalletError.unavailable }
        let key: Data
        if let publicKey {
            guard publicKey.count == 32 else { throw WalletError.publicKeyInvalid }
            key = publicKey
        } else {
            let hex = Array(expected.publicKey.utf8)
            guard hex.count == 64 else { throw WalletError.publicKeyInvalid }
            var decoded = Data()
            for index in stride(from: 0, to: hex.count, by: 2) {
                guard let value = UInt8(String(decoding: hex[index...index + 1], as: UTF8.self), radix: 16) else { throw WalletError.publicKeyInvalid }
                decoded.append(value)
            }
            key = decoded
        }
        return BotWidgetUserWallet(address: expected.address, balance: balance, publicKey: key, stateInit: stateInit)
    }

    func prepareWidgetWalletCall(method: String, json: String, botId: Int64, botName: String, botUsername: String?, operationId: UUID) async throws -> WidgetWalletPreparedCall {
        guard botId > 0, case let .wallet(info) = currentState.phase, info.canSign else { throw WalletError.unavailable }
        let parsed = try WidgetWalletPayload(method: method, json: json, wallet: info, now: UInt64(max(0, engine.account.network.globalTime)))
        return try await performOperation(.preparingTransfer, operationId: operationId, requiresAuthorization: false) {
            try checkWidgetWallet(info)
            let id = UUID().uuidString.lowercased()
            let domain = "bot\(botId)"
            let identity = botUsername.map { "@\($0) · \(domain)" } ?? domain
            if let intent = parsed.transaction {
                let preview = try await runtime.previewSend(intent: intent)
                try checkWidgetWallet(info)
                guard !preview.emulation.isIncomplete, let fee = Int64(preview.emulation.walletFeesNanograms) else { throw WalletError.previewIncomplete }
                var total: Int64 = 0
                for message in intent.messages {
                    guard case let .exact(amount) = message.amount, let value = Int64(amount), value >= 0, total <= Int64.max - value else { throw WalletError.invalidAmount }
                    total += value
                }
                let transfer = PreparedTransfer(id: id, recipient: intent.messages[0].destination, amount: total, comment: nil, fee: fee, expiresAt: Int32(clamping: preview.validUntil))
                removeExpiredPreparedTransfers()
                preparedTransfers[id] = PreparedEngineTransferRecord(walletAddress: info.address, transfer: transfer, request: .send(intent), allowsGasless: false)
                let presentation = WalletContext.TonConnectOperationRequest(id: id, applicationName: botName, domain: identity, icon: nil, method: .sendTransaction, messages: intent.messages.enumerated().map { index, message in
                    let body: WalletContext.TonConnectOperationRequest.Message.Payload
                    switch message.body {
                    case .empty: body = .empty
                    case let .comment(text): body = .comment(text)
                    case let .rawPayload(boc): body = .raw(boc)
                    }
                    let amount: String
                    switch message.amount { case let .exact(value), let .exactWithMode(value, _): amount = value; case .all: amount = "all" }
                    return .init(id: "\(id):\(index)", destination: message.destination, amountNanograms: amount, payload: body, stateInit: message.stateInit)
                }, feeNanograms: String(fee), validUntil: preview.validUntil, relayerWillSubmit: false, needsWalletStateInit: false, warnings: preview.emulation.traceSucceeded ? [] : ["Some emulated actions may fail."], actions: preview.emulation.actions.map {
                    .init(id: $0.actionId, kind: $0.kind, succeeded: $0.succeeded, accounts: $0.accounts, detailsJson: $0.detailsJson)
                })
                return WidgetWalletPreparedCall(presentation: presentation, wallet: info, transfer: transfer, signature: nil)
            }
            guard let payload = parsed.signature else { throw WalletError.unavailable }
            let sign = WalletContext.TonConnectSignDataRequest(id: id, applicationName: botName, domain: domain, icon: nil, payload: payload.content, address: info.address, network: "-239")
            let presentation = WalletContext.TonConnectOperationRequest(id: id, applicationName: botName, domain: identity, icon: nil, method: .signData, messages: [], feeNanograms: nil, validUntil: nil, relayerWillSubmit: false, needsWalletStateInit: false, warnings: [], actions: [], signData: sign)
            return WidgetWalletPreparedCall(presentation: presentation, wallet: info, transfer: nil, signature: payload)
        }
    }

    func signWidgetWalletCall(_ call: WidgetWalletPreparedCall, operationId: UUID) async throws -> BotWidgetQueryType {
        guard let payload = call.signature, let sign = call.presentation.signData else { throw WalletError.unavailable }
        return try await performOperation(.tonConnect, operationId: operationId) {
            try checkWidgetWallet(call.wallet)
            let signed = try await runtime.signWidgetData(payload, domain: sign.domain, timestamp: UInt64(max(0, engine.account.network.globalTime)), address: call.wallet.address)
            try checkWidgetWallet(call.wallet)
            let wallet = try await widgetWalletOutcome(call.wallet, publicKey: signed.publicKey)
            let outcome: [String: Any] = ["signature": signed.signature.base64EncodedString(), "address": wallet.address, "timestamp": signed.timestamp, "domain": signed.domain, "payload": widgetSignPayloadJSON(signed.request.payload)]
            let data = try JSONSerialization.data(withJSONObject: outcome, options: [.sortedKeys])
            return .signData(wallet: wallet, data: String(decoding: data, as: UTF8.self))
        }
    }
}

@available(macOS 10.15, *)
func widgetSignPayloadJSON(_ payload: WalletEngineFFI.TonConnectSignDataPayload) -> [String: Any] {
    switch payload {
    case let .text(text): return ["type": "text", "text": text]
    case let .binary(bytes): return ["type": "binary", "bytes": bytes]
    case let .cell(schema, cell): return ["type": "cell", "schema": schema, "cell": cell]
    }
}
