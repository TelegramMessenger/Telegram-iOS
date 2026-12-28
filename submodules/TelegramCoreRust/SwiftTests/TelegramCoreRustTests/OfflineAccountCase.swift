import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

func wireWords(_ words: UInt32...) -> Data {
    Data(words.flatMap { word in
        [UInt8(truncatingIfNeeded: word), UInt8(truncatingIfNeeded: word >> 8), UInt8(truncatingIfNeeded: word >> 16), UInt8(truncatingIfNeeded: word >> 24)]
    })
}

func wireLong(_ value: Int64) -> Data {
    let bits = UInt64(bitPattern: value)
    return wireWords(UInt32(truncatingIfNeeded: bits), UInt32(truncatingIfNeeded: bits >> 32))
}

func wireVector(_ records: [Data]) -> Data {
    records.reduce(wireWords(0x1cb5c415, UInt32(records.count)), +)
}

final class ScriptedEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    enum Reply {
        case value(Data)
        case valueWithInfo(Data, NetworkEngineResponseInfo)
        case after(DispatchGroup, delay: DispatchTimeInterval, Data)
        case releasing(DispatchGroup, Data)
        case error(String)
        case rpcError(Int32, String)
        case gatedError(DispatchGroup, Int32, String)
    }

    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let queue = DispatchQueue(label: "ScriptedEngine.queue")
    private let lock = NSLock()
    private var scripts: [String: [Reply]] = [:]
    private var routes: [String: (Data) -> Reply] = [:]
    private var requests: [String: [Data]] = [:]
    private var pending: [UUID: NetworkEngineRequest] = [:]
    private let observeRequest: ((NetworkEngineRequest) -> Void)?

    init(observeRequest: ((NetworkEngineRequest) -> Void)? = nil) {
        self.observeRequest = observeRequest
    }

    func enqueue(_ method: String, _ replies: [Reply]) {
        lock.lock()
        scripts[method, default: []].append(contentsOf: replies)
        lock.unlock()
    }

    func route(_ method: String, _ route: @escaping (Data) -> Reply) {
        lock.lock()
        routes[method] = route
        lock.unlock()
    }

    func payloads(_ method: String) -> [Data] {
        lock.lock()
        defer { lock.unlock() }
        return requests[method] ?? []
    }

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard let method = request.shortMetadata.functionName else { return EmptyDisposable }
        let id = UUID()
        lock.lock()
        requests[method, default: []].append(request.payload)
        observeRequest?(request)
        let scripted = scripts[method]?.isEmpty == false ? scripts[method]?.removeFirst() : nil
        let route = routes[method]
        guard let reply = scripted ?? route?(request.payload) else {
            lock.unlock()
            return EmptyDisposable
        }
        pending[id] = request
        lock.unlock()
        if case let .gatedError(group, _, _) = reply {
            group.notify(queue: queue) { [weak self] in self?.deliver(id, reply: reply) }
        } else if case let .after(group, delay, _) = reply {
            group.notify(queue: queue) { [weak self] in
                self?.queue.asyncAfter(deadline: .now() + delay) { [weak self] in
                    self?.deliver(id, reply: reply)
                }
            }
        } else {
            queue.async { [weak self] in self?.deliver(id, reply: reply) }
        }
        return ActionDisposable { [weak self] in self?.discard(id) }
    }

    func afterDelivery(_ action: @escaping () -> Void) {
        queue.async { action() }
    }

    private func discard(_ id: UUID) {
        lock.lock()
        pending.removeValue(forKey: id)
        lock.unlock()
    }

    private func deliver(_ id: UUID, reply: Reply) {
        lock.lock()
        let request = pending.removeValue(forKey: id)
        lock.unlock()
        defer {
            if case let .releasing(group, _) = reply { group.leave() }
        }
        guard let request else { return }
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        switch reply {
        case let .value(data), let .after(_, _, data), let .releasing(_, data):
            deliverValue(data, for: request, info: info)
        case let .valueWithInfo(data, responseInfo):
            deliverValue(data, for: request, info: responseInfo)
        case let .rpcError(code, text), let .gatedError(_, code, text):
            request.completed(.failure(.init(error: MTRpcError(errorCode: code, errorDescription: text), info: info)))
        case let .error(text):
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: text), info: info)))
        }
    }

    private func deliverValue(_ data: Data, for request: NetworkEngineRequest, info: NetworkEngineResponseInfo) {
        guard let parsed = request.parse(data) else {
            XCTFail("Fixture could not be parsed by \(request.shortMetadata.description)")
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "FIXTURE_PARSE_ERROR"), info: info)))
            return
        }
        request.completed(.success(.init(result: parsed, info: info)))
    }
}

class OfflineAccountCase: XCTestCase {
    func fixtureUser(_ id: Int64) -> TelegramUser {
        TelegramUser(id: PeerId(id), accessHash: .personal(id + 1000), firstName: "Fixture \(id)", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    func seedUsers(_ ids: [Int64], in account: Account) throws {
        let users = ids.map(fixtureUser)
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: users, update: { _, updated in updated })
        })
    }

    func first<T>(_ signal: Signal<T, NoError>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let arrived = expectation(description: "Value arrived")
        let result = Atomic<T?>(value: nil)
        let subscription = (signal |> take(1)).start(next: { value in
            _ = result.swap(value)
            arrived.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [arrived], timeout: 20)
        return try XCTUnwrap(result.with { $0 }, file: file, line: line)
    }

    func terminal<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> Bool {
        let ended = expectation(description: "Signal ended")
        let success = Atomic<Bool?>(value: nil)
        let subscription = signal.start(error: { _ in
            _ = success.swap(false)
            ended.fulfill()
        }, completed: {
            _ = success.swap(true)
            ended.fulfill()
        })
        defer { subscription.dispose() }
        wait(for: [ended], timeout: 20)
        return try XCTUnwrap(success.with { $0 }, file: file, line: line)
    }

    func drainManager(_ manager: AccountManager<TelegramAccountManagerTypes>) {
        AccountManager<TelegramAccountManagerTypes>.sharedQueue.sync {}
        _ = try? first(manager.mediaBox.storageBox.all())
        _ = try? first(manager.mediaBox.cacheStorageBox.all())
        manager.mediaBox.dataQueue.sync {}
    }

    func withAccount(_ body: (Account, ScriptedEngine) throws -> Void) throws {
        _ = contractLogger
        initializeAccountManagement()
        let tempRoot = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let directory = tempRoot.appendingPathComponent("account-contracts-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let postbox = try first(openPostbox(basePath: directory.appendingPathComponent("postbox").path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
        |> mapToSignal { result -> Signal<Postbox, NoError> in
            if case let .postbox(postbox) = result { return .single(postbox) }
            return .complete()
        })
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let engine = ScriptedEngine()
        let encryptionProvider = SessionContractEncryptionProvider()
        let network = Network.makeForTesting(engine: engine, basePath: directory.path, encryptionProvider: encryptionProvider)
        let arguments = NetworkInitializationArguments(apiId: 1, apiHash: "fixture", languagesCategory: "", appVersion: "1", voipMaxLayer: 0, voipVersions: [], appData: .single(nil), externalRequestVerificationStream: .single([:]), externalRecaptchaRequestVerification: { _, _ in .single(nil) }, autolockDeadine: .single(nil), encryptionProvider: encryptionProvider, deviceModelName: nil, useBetaFeatures: false, isICloudEnabled: false, networkEngineFactory: engine)
        let auxiliary = AccountAuxiliaryMethods(fetchResource: { _, _, _, _ in nil }, fetchResourceMediaReferenceHash: { _ in .single(nil) }, prepareSecretThumbnailData: { _ in nil }, backgroundUpload: { _, _, _ in .single(nil) })
        var account: Account? = Account(accountManager: manager, id: AccountRecordId(rawValue: 1), basePath: directory.path, testingEnvironment: true, postbox: postbox, network: network, networkArguments: arguments, peerId: PeerId(1000), auxiliaryMethods: auxiliary, supplementary: true, isSupportUser: false)
        defer {
            account = nil
            drainManager(manager)
            _ = try? first(postbox.transaction { _ in true })
            _ = try? first(postbox.mediaBox.storageBox.all())
            _ = try? first(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
            Postbox.sharedQueue.sync {}
        }
        try body(try XCTUnwrap(account), engine)
    }
}
