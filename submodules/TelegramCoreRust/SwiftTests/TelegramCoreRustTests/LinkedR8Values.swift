#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private struct R8ImageReference: Decodable {
    let value: TelegramMediaImageReference

    init(from decoder: Decoder) throws {
        self.value = try TelegramMediaImageReference(from: decoder)
    }
}

private func r8Reference(_ input: [String: Any]) throws -> [String: Any] {
    let stored = try JSONSerialization.data(withJSONObject: ["data": input["stored"] as! String])
    func read() -> Any {
        do {
            switch try JSONDecoder().decode(R8ImageReference.self, from: stored).value {
            case let .cloud(imageId, accessHash, fileReference):
                return [imageId, accessHash, fileReference.map { Array($0) } ?? []] as [Any]
            }
        } catch {
            return "\(error)"
        }
    }
    let before = read()
    declareEncodable(TelegramMediaImageReference.self, f: { TelegramMediaImageReference(decoder: $0) })
    return ["before": before, "after": read()]
}

private func r8GroupPhoto(_ input: [String: Any], host: OfflineAccountCase) throws -> [String: Any] {
    var out: [String: Any] = [:]
    try host.withAccount { harness, engine in
        let updates = (input["updates"] as! [[UInt8]]).map { ScriptedEngine.Reply.value(Data($0)) }
        engine.enqueue("messages.editChatPhoto", updates)
        let userFull = Data(input["userFull"] as! [UInt8])
        engine.enqueue("users.getFullUser", [.value(userFull), .value(userFull)])
        engine.enqueue("account.getConnectedBots", [.error("R8_SKIP"), .error("R8_SKIP")])
        let network = Network.makeForTesting(engine: engine, basePath: harness.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: harness.basePath + "/r8-group-accounts", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        let groupId = PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(2000))
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 82), basePath: harness.basePath, testingEnvironment: true, postbox: harness.postbox, network: network, networkArguments: harness.networkArguments, peerId: groupId, auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
        defer {
            account = nil
            host.drainManager(manager)
        }
        let group = TelegramGroup(id: groupId, title: "G", photo: [], participantCount: 2, role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        _ = try host.first(harness.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [group], update: { _, updated in updated })
        })
        let data = TelegramEngine(account: account!).accountData
        var calls: [Any] = []
        let markup = UploadPeerPhotoMarkup.emoji(fileId: 1, backgroundColors: [0x112233])
        for (method, fileId, size) in [("main", Int64(8101), UInt8(1)), ("fallback", Int64(8102), UInt8(2))] {
            let resource = LocalFileMediaResource(fileId: fileId)
            harness.postbox.mediaBox.storeResourceData(resource.id, data: Data([1, 2, 3, 4]), synchronous: true)
            var mapped: [Any] = []
            var small: TelegramMediaResource?
            let map: (EngineMediaResource, [TelegramMediaImageRepresentation]) -> Signal<[Int: Data], NoError> = { source, representations in
                small = representations.first?.resource
                mapped.append([(source._asResource() as? LocalFileMediaResource)?.fileId ?? 0, representations.map { $0.dimensions.width }] as [Any])
                return .single([0: Data([size, size])])
            }
            let signal = method == "main"
                ? data.updateAccountPhoto(resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: markup, mapResourceToAvatarSizes: map)
                : data.updateFallbackPhoto(resource: EngineMediaResource(resource), videoResource: nil, videoStartTimestamp: nil, markup: markup, mapResourceToAvatarSizes: map)
            var finished: [Int32] = []
            let ended = host.expectation(description: method)
            let subscription = signal.start(next: { status in
                if case let .complete(representations) = status {
                    finished = representations.map { $0.dimensions.width }
                }
            }, error: { _ in
                ended.fulfill()
            }, completed: {
                ended.fulfill()
            })
            host.wait(for: [ended], timeout: 20)
            subscription.dispose()
            let stored = try small.map { resource in
                try host.first(harness.postbox.mediaBox.resourceData(resource, option: .complete(waitUntilFetchStatus: false)) |> filter { $0.complete })
            }
            let bytes = stored.flatMap { FileManager.default.contents(atPath: $0.path) }.map { Array($0) } ?? []
            calls.append(["mapped": mapped, "complete": finished, "small": bytes] as [String: Any])
        }
        out = ["calls": calls, "requests": engine.payloads("messages.editChatPhoto").map { Array($0.prefix(12)) }, "ownFull": engine.payloads("users.getFullUser").count]
    }
    return out
}

func observeLinkedR8Values(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    switch input["kind"] as! String {
    case "reference":
        return try r8Reference(input)
    case "groupPhoto":
        return try r8GroupPhoto(input, host: host)
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif
