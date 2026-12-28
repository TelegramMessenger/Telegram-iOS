#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias WebFields = [String: Any]

private func webRow(_ account: Account, _ value: WebpagePreviewResult.Result?) -> Any {
    guard let value else { return NSNull() }
    var row: WebFields = ["source": value.sourceUrl, "namespace": value.webpage.webpageId.namespace]
    switch value.webpage.content {
    case let .Pending(date, url):
        row["pending"] = [date, url.map { $0 as Any } ?? NSNull()] as [Any]
    case let .Loaded(content):
        account.postbox.mediaBox.dataQueue.sync {}
        row["url"] = content.url
        row["display"] = content.displayUrl
        row["title"] = content.title.map { $0 as Any } ?? NSNull()
        row["type"] = content.type.map { $0 as Any } ?? NSNull()
        row["images"] = (content.image?.representations ?? []).map { representation -> Any in
            let data = account.postbox.mediaBox.completedResourcePath(representation.resource)
                .flatMap { try? Data(contentsOf: URL(fileURLWithPath: $0)) }
            return data.map { [UInt8]($0) as Any } ?? NSNull()
        }
    }
    return row
}

private func webProgressRow(_ account: Account, _ value: WebpagePreviewWithProgressResult) -> Any {
    switch value {
    case let .progress(progress): return ["progress", progress] as [Any]
    case let .result(result): return ["result", webRow(account, result)] as [Any]
    }
}

private final class WebProgressEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    private let inner: ScriptedEngine
    private let steps: [[NSNumber]]

    init(inner: ScriptedEngine, steps: [[NSNumber]]) {
        self.inner = inner
        self.steps = steps
    }

    var kind: NetworkEngineKind { inner.kind }
    var datacenterId: Int { inner.datacenterId }
    var requestService: NetworkEngineRequestService { self }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        if request.shortMetadata.functionName == "messages.getWebPagePreview" {
            request.acknowledged?()
            for step in steps {
                request.progress?(step[0].floatValue, step[1].intValue)
            }
        }
        return inner.add(request)
    }
}

private func webAccount(_ steps: [[NSNumber]]?, host: OfflineAccountCase, body: (Account, ScriptedEngine) throws -> Void) throws {
    guard let steps else { return try host.withAccount(body) }
    _ = contractLogger
    initializeAccountManagement()
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent("sendmore-web-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
    let postbox = try host.first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
    let inner = ScriptedEngine()
    let engine = WebProgressEngine(inner: inner, steps: steps)
    let encryptionProvider = SessionContractEncryptionProvider()
    let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: encryptionProvider)
    let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: encryptionProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
    let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
    var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
    defer {
        account = nil
        host.drainManager(manager)
        _ = try? host.first(postbox.transaction { _ in true })
        _ = try? host.first(postbox.mediaBox.storageBox.all())
        _ = try? host.first(postbox.mediaBox.cacheStorageBox.all())
        postbox.mediaBox.dataQueue.sync {}
        Postbox.sharedQueue.sync {}
    }
    try body(try XCTUnwrap(account), inner)
}

func observeLinkedSendmoreWebpage(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [[UInt8]] = []
    try webAccount(input["progress"] as? [[NSNumber]], host: host) { account, engine in
        engine.enqueue("messages.getWebPagePreview", (input["replies"] as! [[UInt8]]).map { .value(Data($0)) })
        _ = try host.first(account.postbox.transaction { transaction -> Void in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
        })
        for action in input["actions"] as! [WebFields] {
            let urls = action["urls"] as! [String]
            let peer = (action["secret"] as? Bool == true) ? PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(40)) : nil
            if action["op"] as! String == "preview" {
                let values = Atomic<[Any]>(value: [])
                let completed = try host.terminal(webpagePreview(account: account, urls: urls, forPeerId: peer) |> beforeNext { value in
                    switch value {
                    case .progress: _ = values.modify { $0 + ["progress"] }
                    case let .result(result): _ = values.modify { $0 + [["result", webRow(account, result)] as [Any]] }
                    }
                })
                trace.append([completed, values.with { $0 }] as [Any])
            } else {
                let push = action["push"] as? [UInt8]
                let values = Atomic<[Any]>(value: [])
                let completed = try host.terminal(webpagePreviewWithProgress(account: account, urls: urls, forPeerId: peer) |> beforeNext { value in
                    let count = values.modify { $0 + [webProgressRow(account, value)] }.count
                    if count == 1, let push, let updates = Api.parse(TelegramApi.Buffer(data: Data(push))) as? Api.Updates,
                        case let .updateShort(short) = updates {
                        account.stateManager.addUpdateGroups([.withDate(updates: [short.update], date: short.date, users: [], chats: [])])
                    }
                })
                trace.append([completed, values.with { $0 }] as [Any])
            }
        }
        requests = engine.payloads("messages.getWebPagePreview").map { [UInt8]($0) }
    }
    return ["trace": trace, "requests": requests]
}
#endif
