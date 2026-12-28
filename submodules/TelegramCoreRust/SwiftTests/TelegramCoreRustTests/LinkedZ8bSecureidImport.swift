#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func z8bSIData(_ hex: String) -> Data {
    var data = Data()
    var index = hex.startIndex
    while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        data.append(UInt8(hex[index ..< next], radix: 16)!)
        index = next
    }
    return data
}

func observeLinkedZ8bSecureidImport(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let kind = input["case"] as! String
    var output: [String: Any] = [:]
    switch kind {
    case "secureid_crypto_edges":
        let derivation = TwoStepSecurePasswordDerivation.sha512(salt: Data([1, 2, 3, 4]))
        let decBadLen = decryptedSecureSecret(encryptedSecretData: Data([1, 2, 3, 4, 5]), password: "pw", derivation: derivation, id: 1)
        let encBadLen = encryptedSecureSecret(secretData: Data([1, 2, 3, 4, 5]), password: "pw", inputDerivation: derivation)
        let encBadChecksum = encryptedSecureSecret(secretData: Data(repeating: 0, count: 32), password: "pw", inputDerivation: derivation)
        let accessCtx = SecureIdAccessContext(secret: Data(repeating: 1, count: 32), id: 10)
        let badValCtx = SecureIdValueAccessContext(secret: Data([1, 2, 3, 4, 5]), id: 11)
        let encValBadSecret = encryptedSecureValueData(context: accessCtx, valueContext: badValCtx, data: Data([1, 2, 3]))
        output = [
            "decBadLenNil": decBadLen == nil,
            "encBadLenNil": encBadLen == nil,
            "encBadChecksumNil": encBadChecksum == nil,
            "encValBadSecretNil": encValBadSecret == nil,
        ]

    case "upload_secureid_unreadable":
        try host.withAccount { account, _ in
            let resource = LocalFileMediaResource(fileId: 8801)
            account.postbox.mediaBox.storeResourceData(resource.id, data: Data("secret-file".utf8))
            account.postbox.mediaBox.dataQueue.sync {}
            let path = account.postbox.mediaBox.completedResourcePath(resource)!
            chmod(path, 0)
            defer { chmod(path, 0o600) }
            let accessCtx = SecureIdAccessContext(secret: Data(repeating: 1, count: 32), id: 10)
            let event = try host.first(dematerialize(signal: uploadSecureIdFile(context: accessCtx, engine: TelegramEngine(account: account), resource: EngineMediaResource(resource))))
            if case let .Error(err) = event {
                output["error"] = String(describing: err)
            } else {
                output["error"] = "unexpected"
            }
        }

    case "history_import_edges":
        try host.withAccount { account, engine in
            try host.seedUsers([201], in: account)
            let secretId = PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(600))
            let secretPeer = TelegramSecretChat(id: secretId, creationDate: 100, regularPeerId: PeerId(201), accessHash: 1, role: .participant, embeddedState: .active, messageAutoremoveTimeout: nil)
            try host.first(account.postbox.transaction { transaction -> Void in
                updatePeersCustom(transaction: transaction, peers: [secretPeer], update: { _, updated in updated })
            })
            let historyImport = TelegramEngine(account: account).historyImport
            let checkSecretEvent = try host.first(dematerialize(signal: historyImport.checkPeerImport(peerId: secretId)))
            let checkSecretError: String
            if case let .Error(err) = checkSecretEvent {
                checkSecretError = String(describing: err)
            } else {
                checkSecretError = "unexpected"
            }

            TempBox.initializeShared(basePath: account.basePath, processType: "z8b-import", launchSpecificId: 1)
            let headFile = TempBox.shared.tempFile(fileName: "head.txt")
            defer { TempBox.shared.dispose(headFile) }
            try Data("hello".utf8).write(to: URL(fileURLWithPath: headFile.path))
            engine.enqueue("upload.saveFilePart", [.value(z8bSIData(input["boolTrue"] as! String)), .value(z8bSIData(input["boolTrue"] as! String))])
            engine.enqueue("messages.initHistoryImport", [.value(z8bSIData(input["historyImportReply"] as! String))])
            engine.enqueue("messages.uploadImportedMedia", [.value(z8bSIData(input["mediaReply"] as! String))])
            engine.enqueue("upload.saveBigFilePart", [.rpcError(400, "FILE_PART_INVALID")])

            let session = try host.first(historyImport.initSession(peerId: PeerId(201), file: headFile, mediaCount: 2) |> `catch` { _ -> Signal<TelegramEngine.HistoryImport.Session, NoError> in .complete() })

            let smallFile = TempBox.shared.tempFile(fileName: "small.jpg")
            try Data("jpg".utf8).write(to: URL(fileURLWithPath: smallFile.path))
            let smallPath = smallFile.path
            let smallProgress = Atomic<[Float]>(value: [])
            let smallOk = try host.terminal(historyImport.uploadMedia(session: session, file: smallFile, disposeFileAfterDone: true, fileName: "small.jpg", mimeType: "image/jpeg", type: .photo) |> beforeNext { value in
                _ = smallProgress.modify { $0 + [value] }
            })
            let disposeDeadline = Date().addingTimeInterval(20)
            while FileManager.default.fileExists(atPath: smallPath) && Date() < disposeDeadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            let smallDisposed = !FileManager.default.fileExists(atPath: smallPath)

            let bigFile = TempBox.shared.tempFile(fileName: "big.bin")
            defer { TempBox.shared.dispose(bigFile) }
            FileManager.default.createFile(atPath: bigFile.path, contents: nil)
            let handle = try FileHandle(forWritingTo: URL(fileURLWithPath: bigFile.path))
            handle.truncateFile(atOffset: 30 * 1024 * 1024)
            handle.closeFile()
            let bigEvent = try host.first(dematerialize(signal: historyImport.uploadMedia(session: session, file: bigFile, disposeFileAfterDone: false, fileName: "big.bin", mimeType: "application/octet-stream", type: .file)))
            let bigError: String
            if case let .Error(err) = bigEvent {
                bigError = String(describing: err)
            } else {
                bigError = "unexpected"
            }

            output = [
                "checkSecretError": checkSecretError,
                "smallOk": smallOk,
                "smallDisposed": smallDisposed,
                "bigError": bigError,
                "smallProgress": smallProgress.with { $0 },
                "init": engine.payloads("messages.initHistoryImport").map { Array($0) },
                "parts": engine.payloads("upload.saveFilePart").map { Array($0) },
                "media": engine.payloads("messages.uploadImportedMedia").map { Array($0) },
                "bigPart": engine.payloads("upload.saveBigFilePart").first.map { Array($0.prefix(4)) + Array($0.dropFirst(12).prefix(8)) } ?? [],
            ]
        }

    default:
        throw CocoaError(.featureUnsupported)
    }
    return output
}
#endif
