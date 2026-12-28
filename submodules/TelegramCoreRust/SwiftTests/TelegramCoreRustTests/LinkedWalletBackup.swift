#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias BackupFields = [String: Any]

private func backupData(_ value: Any) -> Data {
    Data(value as! [UInt8])
}

private func backupProof(_ fields: BackupFields) -> WalletOwnershipProof {
    WalletOwnershipProof(timestamp: fields["time"] as! Int32, signature: backupData(fields["signature"]!))
}

private func backupState(_ value: WalletState) -> [Any] {
    switch value {
    case let .empty(creating): return ["empty", creating]
    case let .ready(backupEnabled, canExportPhrase, canEnableBackup, address, publicKey, balance):
        return ["ready", backupEnabled, canExportPhrase, canEnableBackup, address, Array(publicKey), balance]
    }
}

func observeLinkedWalletBackup(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: BackupFields = [:]
    try host.withAccount { account, engine in
        account.network.context.keychain = Keychain(get: { _ in nil }, set: { _, _ in }, remove: { _ in })
        let wallet = TelegramEngine.Wallet(account: account)
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? BackupFields { return .rpcError(error["code"] as! Int32, error["text"] as! String) }
                return .value(backupData(value))
            })
        }
        func outcome<T>(_ signal: Signal<T, WalletOperationError>, _ encode: (T) -> Any) throws -> Any {
            switch try host.first(dematerialize(signal: signal)) {
            case let .Next(value): return encode(value)
            case .Completion: return "completed"
            case let .Error(error): return ["error": String(describing: error)]
            }
        }
        for a in input["actions"] as! [BackupFields] {
            let password = a["password"] as? String
            let key = (a["key"] as? [UInt8]).map { Data($0) }
            let proof = (a["proof"] as? BackupFields).map(backupProof)
            switch a["op"] as! String {
            case "holders":
                trace.append(try outcome(wallet.getBackupHolders()) { $0.map { [$0.datacenterId, Array($0.publicKey)] as [Any] } })
            case "replaceNew":
                trace.append(try outcome(wallet.replaceWallet(replacement: .new, password: password), backupState))
            case "replaceImported":
                let replacement = WalletReplacement.imported(publicKey: key!, anchorPublicKey: (a["anchor"] as? [UInt8]).map { Data($0) }, proof: proof!)
                trace.append(try outcome(wallet.replaceWallet(replacement: replacement, password: password), backupState))
            case "disable":
                trace.append(try outcome(wallet.disableBackup(password: password, newPublicKey: key, proof: proof), backupState))
            case "enable":
                let parts = (a["parts"] as! [[UInt8]]).map { Data($0) }
                trace.append(try outcome(wallet.enableBackup(encryptedParts: parts, newPublicKey: key!, proof: proof!), backupState))
            case "export":
                trace.append(try outcome(wallet.requestSecretPhraseExport(password: password)) { [$0.token, $0.datacenterIds] as [Any] })
            case "part":
                let signal = wallet.fetchEncryptedSecretPhrasePart(datacenterId: a["dc"] as! Int32, token: a["token"] as! String, publicKey: key!)
                trace.append(try outcome(signal) { Array($0) })
            case "challenge":
                let current = account.network.getApproximateRemoteTimestamp()
                trace.append(try outcome(wallet.getProofChallenge()) {
                    [$0.payload, $0.expires, $0.domain, abs(Int64($0.timestamp) - Int64(current)) <= 30] as [Any]
                })
            default: throw CocoaError(.coderInvalidValue)
            }
        }
        for method in replies.keys { requests[method] = engine.payloads(method).map { Array($0) } }
    }
    return ["trace": trace, "requests": requests] as BackupFields
}
#endif
