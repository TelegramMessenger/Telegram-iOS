#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
@testable import TelegramApi
@testable import TelegramCore

private final class LinkedNetEvents {
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: [Any]) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    private var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return values.count
    }

    private func pump(until deadline: Date, while waiting: () -> Bool) {
        while waiting() && Date() < deadline {
            RunLoop.current.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
            Thread.sleep(forTimeInterval: 0.002)
        }
    }

    func wait(until condition: () -> Bool) {
        pump(until: Date(timeIntervalSinceNow: 20.0), while: { !condition() })
    }

    func take(_ expected: Int) -> [Any] {
        pump(until: Date(timeIntervalSinceNow: 20.0), while: { count < expected })
        pump(until: Date(timeIntervalSinceNow: 0.08), while: { true })
        lock.lock()
        defer { lock.unlock() }
        let result = values
        values = []
        return result
    }
}

private final class LinkedNetNumber: NSObject, MTBignum {
    let data: Data

    init(_ data: Data) {
        self.data = data
    }
}

private final class LinkedNetPublicKey: NSObject, MTRsaPublicKey {
    let modulus: Data

    init(_ modulus: Data) {
        self.modulus = modulus
    }
}

private final class LinkedNetArithmetic: NSObject, MTBignumContext {
    func create() -> MTBignum { LinkedNetNumber(Data()) }
    func clone(_ other: MTBignum) -> MTBignum { preconditionFailure() }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) { preconditionFailure() }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure() }
    func assignBin(to bignum: MTBignum, value: Data) { preconditionFailure() }
    func assignOne(to bignum: MTBignum) { preconditionFailure() }
    func assignZero(to bignum: MTBignum) { preconditionFailure() }
    func isOne(_ bignum: MTBignum) -> Bool { preconditionFailure() }
    func isZero(_ bignum: MTBignum) -> Bool { preconditionFailure() }
    func getBin(_ bignum: MTBignum) -> Data { (bignum as! LinkedNetNumber).data }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure() }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 { preconditionFailure() }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure() }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure() }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt { preconditionFailure() }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure() }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { LinkedNetNumber(Data([1, 0, 1])) }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { LinkedNetNumber((publicKey as! LinkedNetPublicKey).modulus) }
}

private final class LinkedNetCrypto: NSObject, EncryptionProvider {
    func createBignumContext() -> MTBignumContext { LinkedNetArithmetic() }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { preconditionFailure() }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { LinkedNetPublicKey(Data(publicKey.utf8)) }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { preconditionFailure() }
}

private let linkedNetCategories: [MediaResourceStatsCategory] = [.generic, .image, .video, .audio, .file, .call, .stickers, .voiceMessages]

private func linkedNetSpeedEvent(_ value: Any) -> NetworkSpeedLimitedEvent {
    if value as! String == "upload" {
        return .upload
    }
    return .download(.message(MessageId(peerId: PeerId(1), namespace: 0, id: 1)))
}

private func linkedNetSpeedName(_ event: NetworkSpeedLimitedEvent) -> String {
    switch event {
    case .upload:
        return "upload"
    case .download:
        return "download"
    }
}

private func linkedNetBytes(_ data: Data) -> [Int] {
    return data.map { Int($0) }
}

private func linkedNetData(_ value: Any) -> Data {
    return Data((value as! [Int]).map { UInt8($0) })
}

private func linkedNetSerialized(_ body: (Buffer) -> Void) -> [Int] {
    let buffer = Buffer()
    body(buffer)
    return linkedNetBytes(buffer.makeData())
}

private final class LinkedNetSession: NetworkEngineSession, NetworkEngineRequestService {
    let number: Int
    let datacenterId: Int
    let engine: LinkedNetEngine
    var requestService: NetworkEngineRequestService { self }

    init(number: Int, datacenterId: Int, engine: LinkedNetEngine) {
        self.number = number
        self.datacenterId = datacenterId
        self.engine = engine
    }

    func setPaused(_ paused: Bool) { engine.events.add(["paused", number, paused]) }
    func setOnline(_ online: Bool) { engine.events.add(["online", number, online]) }
    func awaitLaunchLead() { engine.events.add(["awaitLead", number]) }
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) { engine.events.add(["sink", number]) }
    func stop() { engine.events.add(["stop", number]) }
    func add(_ request: NetworkEngineRequest) -> Disposable { engine.add(request, session: number) }
}

private final class LinkedNetEngine: NetworkEngineFactory, NetworkEngine {
    let kind: NetworkEngineKind = .rust
    let events: LinkedNetEvents
    private let lock = NSLock()
    private var sessionCount = 0
    private var stored: [NetworkEngineRequest] = []
    private var delegates: [NetworkEngineSessionDelegate] = []
    var refuses = false
    var context: MTContext?

    init(events: LinkedNetEvents) {
        self.events = events
    }

    var requests: [NetworkEngineRequest] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    var delegate: NetworkEngineSessionDelegate? {
        return delegates.first
    }

    func makeEngine(context: MTContext) -> NetworkEngine {
        self.context = context
        return self
    }

    func activate() { events.add(["activate"]) }

    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession {
        lock.lock()
        sessionCount += 1
        let number = sessionCount
        if let delegate = delegate {
            delegates.append(delegate)
        }
        lock.unlock()
        let roleValue: Any
        switch role {
        case .main:
            roleValue = "main"
        case let .worker(masterDatacenterId, isMedia, isCdn):
            roleValue = [masterDatacenterId, isMedia, isCdn] as [Any]
        }
        let usage = usageCalculationInfo.map { [$0.incomingWWANKey, $0.outgoingWWANKey, $0.incomingOtherKey, $0.outgoingOtherKey] as Any } ?? NSNull()
        events.add(["session", number, datacenterId, roleValue, usage, delegate != nil])
        return LinkedNetSession(number: number, datacenterId: datacenterId, engine: self)
    }

    func add(_ request: NetworkEngineRequest, session: Int) -> Disposable {
        lock.lock()
        let index = stored.count
        stored.append(request)
        lock.unlock()
        events.add(["request", index, session, request.shortMetadata.functionName ?? "", linkedNetBytes(request.payload), request.options.isLaunchLead, Int(request.options.expectedResponseSize), request.options.needsTimeoutTimer])
        if refuses {
            return EmptyDisposable
        }
        return ActionDisposable { [events] in
            events.add(["cancelled", index])
        }
    }
}

private final class LinkedNetAuthAction: MTDatacenterAuthAction {
    override func execute(_ context: MTContext!, datacenterId: Int) {
    }
}

private struct LinkedNetTag: NetworkRequestDependencyTag {
    let name: String
    let after: String

    func shouldDependOn(other: NetworkRequestDependencyTag) -> Bool {
        return (other as? LinkedNetTag)?.name == after
    }
}

private func linkedNetProxy(_ value: Any?) -> ProxySettings? {
    guard let spec = value as? [String: Any] else {
        return nil
    }
    let connection: ProxyServerConnection
    if let secret = spec["secret"] {
        connection = .mtp(secret: linkedNetData(secret))
    } else {
        connection = .socks5(username: spec["user"] as? String, password: spec["password"] as? String)
    }
    let server = ProxyServerSettings(host: spec["host"] as! String, port: Int32(spec["port"] as! Int), connection: connection)
    return ProxySettings(enabled: spec["enabled"] as? Bool ?? true, servers: [server], activeServer: server, useForCalls: false)
}

private func linkedNetSocks(_ settings: MTSocksProxySettings?) -> Any {
    guard let settings = settings else {
        return NSNull()
    }
    return [settings.ip, Int(settings.port), settings.username.map { $0 as Any } ?? NSNull(), settings.password.map { $0 as Any } ?? NSNull(), settings.secret.map { linkedNetBytes($0) as Any } ?? NSNull()] as [Any]
}

private func linkedNetStatus(_ status: ConnectionStatus) -> [Any] {
    switch status {
    case .waitingForNetwork:
        return ["status", "waiting"]
    case let .connecting(proxyAddress, proxyHasConnectionIssues):
        return ["status", "connecting", proxyAddress.map { $0 as Any } ?? NSNull(), proxyHasConnectionIssues]
    case let .updating(proxyAddress):
        return ["status", "updating", proxyAddress.map { $0 as Any } ?? NSNull()]
    case let .online(proxyAddress):
        return ["status", "online", proxyAddress.map { $0 as Any } ?? NSNull()]
    }
}

private func linkedNetPage(_ page: NetworkFirstLaunchPage) -> [Any] {
    switch page {
    case let .dialogs(dialogs):
        return ["dialogs", linkedNetSerialized { dialogs.serialize($0, true) }]
    case let .error(error):
        return ["error", Int(error.errorCode), error.errorDescription ?? ""]
    }
}

private func linkedNetUsage(_ entry: NetworkUsageStatsConnectionsEntry) -> [Int64] {
    return [entry.cellular.incoming, entry.cellular.outgoing, entry.wifi.incoming, entry.wifi.outgoing]
}

private func linkedNetError(_ error: MTRpcError) -> [Any] {
    return [Int(error.errorCode), error.errorDescription ?? ""]
}

func observeLinkedNetNetwork(_ input: [String: Any]) throws -> Any {
    let root = NSTemporaryDirectory() + "linked-net-network-\(UUID().uuidString)"
    try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true, attributes: nil)
    defer { try? FileManager.default.removeItem(atPath: root) }

    let logger = Logger(rootPath: root, basePath: root + "/logs")
    logger.logToConsole = false
    logger.logToFile = false
    Logger.setSharedLogger(logger)

    let events = LinkedNetEvents()
    let engine = LinkedNetEngine(events: events)
    var network: Network?
    var disposables: [String: Disposable] = [:]
    var workers: [String: Download] = [:]
    var authActions: [MTDatacenterAuthAction] = []
    var startedIds: [String: Int64] = [:]
    var keychainValues: [String: Data] = [:]
    let appData = Promise<Data?>()
    var accountManager: AccountManager<TelegramAccountManagerTypes>?
    var accountRecordId: AccountRecordId?

    let keychain = Keychain(get: { key in
        events.add(["keychainGet", key])
        return keychainValues[key]
    }, set: { key, data in
        keychainValues[key] = data
        events.add(["keychainSet", key, linkedNetBytes(data.prefix(8))])
    }, remove: { key in
        keychainValues.removeValue(forKey: key)
        events.add(["keychainRemove", key])
    })

    func drain() {
        for _ in 0 ..< 3 {
            MTContext.contextQueue().nativeQueue().sync {}
        }
    }
    func watchNetwork(_ value: Network) {
        value.loggedOut = {
            events.add(["loggedOut"])
        }
        value.permanentKeyUnknown = { datacenterId, authKeyId in
            events.add(["permanentKeyUnknown", datacenterId, authKeyId])
        }
        value.didReceiveSoftAuthResetError = {
            events.add(["softAuthReset"])
        }
    }
    func first<T>(_ signal: Signal<T, NoError>) throws -> T {
        let semaphore = DispatchSemaphore(value: 0)
        var result: T?
        let disposable = (signal |> take(1)).start(next: { value in
            result = value
            semaphore.signal()
        })
        defer { disposable.dispose() }
        guard semaphore.wait(timeout: .now() + 20) == .success, let value = result else {
            throw CocoaError(.featureUnsupported)
        }
        return value
    }
    func observe<T>(_ name: String, _ signal: Signal<T, MTRpcError>, _ describe: @escaping (T) -> Any) {
        disposables[name] = signal.start(next: { value in
            events.add(["value", name, describe(value)])
        }, error: { error in
            events.add(["error", name] + linkedNetError(error))
        }, completed: {
            events.add(["completed", name])
        })
    }
    func tag(_ value: Any?) -> NetworkRequestDependencyTag? {
        guard let spec = value as? [String] else {
            return nil
        }
        return LinkedNetTag(name: spec[0], after: spec[1])
    }
    func requestResult<T>(_ name: String, _ data: (FunctionDescription, Buffer, DeserializeFunctionResponse<T>), _ options: [String: Any], _ describe: @escaping (T) -> Any) {
        let floodWait = options["floodWait"] as? Bool ?? true
        let onFlood: ((String) -> Void)? = (options["floodCallback"] as? Bool ?? false) ? { text in
            events.add(["floodWait", name, text])
        } : nil
        if let info = options["info"] as? Int {
            observe(name, network!.requestWithAdditionalInfo(data, info: NetworkRequestAdditionalInfo(rawValue: Int32(info)), tag: tag(options["tag"]), automaticFloodWait: floodWait, onFloodWaitError: onFlood), { result -> Any in
                switch result {
                case let .result(value):
                    return ["result", describe(value)] as [Any]
                case .acknowledged:
                    return ["acknowledged"] as [Any]
                case let .progress(progress, packetSize):
                    return ["progress", Double(progress), Int(packetSize)] as [Any]
                }
            })
        } else {
            observe(name, network!.request(data, tag: tag(options["tag"]), automaticFloodWait: floodWait, failOnServerErrors: options["failOnServer"] as? Bool ?? false, onFloodWaitError: onFlood, asLaunchLead: options["lead"] as? Bool ?? false, started: { id in
                startedIds[name] = id.value
            }), describe)
        }
    }
    func request(_ name: String, _ method: String, _ options: [String: Any]) {
        switch method {
        case "getState":
            requestResult(name, Api.functions.updates.getState(), options, { value in linkedNetSerialized { value.serialize($0, true) } })
        case "getDialogFilters":
            requestResult(name, Api.functions.messages.getDialogFilters(), options, { value in linkedNetSerialized { value.serialize($0, true) } })
        default:
            preconditionFailure()
        }
    }

    var trace: [Any] = []
    for a in input["actions"] as! [[Any]] {
        try autoreleasepool {
            switch a[0] as! String {
            case "take":
                trace.append(events.take(a[1] as! Int))
            case "testing":
                let spec = a[1] as! [String: Any]
                let value = Network.makeForTesting(engine: engine, basePath: root, encryptionProvider: LinkedNetCrypto(), datacenterId: spec["dc"] as? Int ?? 2, awaitsLaunchLead: spec["lead"] as? Bool ?? false)
                network = value
                watchNetwork(value)
            case "initialize":
                let spec = a[1] as! [String: Any]
                let verification = spec["verification"] as? [String: String] ?? [:]
                if let text = spec["appData"] as? String {
                    appData.set(.single(Data(text.utf8)))
                } else {
                    appData.set(.single(nil))
                }
                let arguments = NetworkInitializationArguments(apiId: Int32(spec["apiId"] as? Int ?? 7), apiHash: "hash", languagesCategory: "cat", appVersion: "9.9", voipMaxLayer: 0, voipVersions: [], appData: appData.get(), externalRequestVerificationStream: .single(verification), externalRecaptchaRequestVerification: { method, siteKey in .single("solved:\(method):\(siteKey)") }, autolockDeadine: .single(nil), encryptionProvider: LinkedNetCrypto(), deviceModelName: nil, useBetaFeatures: spec["beta"] as? Bool ?? false, isICloudEnabled: false, networkEngineFactory: engine)
                if spec["countRequests"] as? Bool ?? false {
                    setenv("TG_LAUNCH_SYNC_REQUESTS", "1", 1)
                }
                var networkSettings: NetworkSettings?
                if let value = spec["settings"] as? [String: Any] {
                    networkSettings = NetworkSettings(reducedBackupDiscoveryTimeout: value["reduced"] as? Bool ?? false, applicationUpdateUrlPrefix: nil, backupHostOverride: value["backupHost"] as? String, useExperimentalDownload: value["experimental"] as? Bool)
                }
                var appConfiguration = AppConfiguration.defaultValue
                if let text = spec["appConfig"] as? String {
                    appConfiguration.data = JSON(data: Data(text.utf8))
                }
                let value = try first(initializedNetwork(accountId: AccountRecordId(rawValue: Int64(spec["account"] as? Int ?? 1)), arguments: arguments, supplementary: spec["supplementary"] as? Bool ?? true, datacenterId: spec["dc"] as? Int ?? 2, keychain: keychain, basePath: root, testingEnvironment: spec["testing"] as? Bool ?? false, languageCode: spec["language"] as? String, proxySettings: linkedNetProxy(spec["proxy"]), networkSettings: networkSettings, phoneNumber: nil, useRequestTimeoutTimers: spec["timers"] as? Bool ?? false, appConfiguration: appConfiguration, awaitsLaunchLead: spec["lead"] as? Bool ?? false))
                network = value
                watchNetwork(value)
            case "environment":
                drain()
                let environment = network!.context.apiEnvironment
                events.add(["environment", Int(environment.apiId), environment.langPack ?? "", environment.layer?.intValue ?? 0, environment.disableUpdates, environment.langPackCode ?? "", environment.accessHostOverride.map { $0 as Any } ?? NSNull(), environment.systemCode.map { linkedNetBytes($0) as Any } ?? NSNull(), linkedNetSocks(environment.socksProxySettings)])
            case "features":
                events.add(["features", network!.useExperimentalFeatures, network!.useBetaFeatures, network!.telemetry != nil, network!.datacenterId, network!.context.isTestingEnvironment, network!.context.keychain != nil, network!.context.verify != nil, network!.context.recaptcha != nil, network!.context.discover != nil])
            case "seeds":
                for id in 1 ... 6 {
                    let set = network!.context.addressSetForDatacenter(withId: id)
                    events.add(["seed", id, set.addressList.compactMap { $0 as? MTDatacenterAddress }.map { [$0.ip ?? "", Int($0.port)] as [Any] }])
                }
            case "telemetryDirectory":
                if a[1] as! String == "make" {
                    try FileManager.default.createDirectory(atPath: root + "/network-telemetry", withIntermediateDirectories: true, attributes: nil)
                } else {
                    events.wait(until: { FileManager.default.fileExists(atPath: root + "/network-telemetry") == a[2] as! Bool })
                    events.add(["telemetryDirectory", FileManager.default.fileExists(atPath: root + "/network-telemetry")])
                }
            case "verify":
                disposables["verify"] = network!.context.verify!(a[1] as! String).start(next: { value in
                    events.add(["verified", value.map { $0 as Any } ?? NSNull()])
                })
            case "recaptcha":
                disposables["recaptcha"] = network!.context.recaptcha!(a[1] as! String, a[2] as! String).start(next: { value in
                    events.add(["verified", value.map { $0 as Any } ?? NSNull()])
                })
            case "appData":
                appData.set(.single((a[1] as? String).map { Data($0.utf8) }))
            case "description":
                events.add(["description", network!.description.hasPrefix("Network context: ")])
            case "status":
                disposables["status"] = network!.connectionStatus.start(next: { status in
                    events.add(linkedNetStatus(status))
                })
            case "state":
                let spec = a[1] as! [String: Any]
                engine.delegate!.networkSessionConnectionStateChanged(NetworkEngineConnectionState(isNetworkAvailable: spec["available"] as? Bool ?? true, isConnected: spec["connected"] as? Bool ?? true, isUpdatingConnectionContext: spec["updating"] as? Bool ?? false, isPerformingServiceTasks: spec["service"] as? Bool ?? false, proxyAddress: spec["proxy"] as? String, proxyHasConnectionIssues: spec["issues"] as? Bool ?? false))
            case "dropStatus":
                network!.dropConnectionStatus()
            case "mockStatus":
                if a[1] is NSNull {
                    network!.mockConnectionStatus = nil
                } else {
                    network!.mockConnectionStatus = .updating(proxyAddress: a[1] as? String)
                }
            case "authorizationRequired":
                engine.delegate!.networkSessionAuthorizationRequired()
            case "softReset":
                engine.delegate!.networkSessionSoftAuthReset()
            case "unknownKey":
                let context = network!.context
                context.authActionFactory = { _, _, _, completion in
                    let action = LinkedNetAuthAction(completion: completion)
                    authActions.append(action)
                    return action
                }
                context.updateAuthInfoForDatacenter(withId: a[1] as! Int, authInfo: MTDatacenterAuthInfo(authKey: Data([1]), authKeyId: Int64(a[2] as! Int), validUntilTimestamp: 0, saltSet: [], authKeyAttributes: nil), selector: .persistent)
                context.checkIfLoggedOut(a[1] as! Int)
                drain()
                let action = authActions.last!
                action.bindError = MTRpcError(errorCode: 400, errorDescription: "ENCRYPTED_MESSAGE_INVALID")
                action.fail()
                drain()
            case "request":
                request(a[1] as! String, a[2] as! String, a[3] as! [String: Any])
            case "startedId":
                events.add(["startedId", startedIds[a[1] as! String] == engine.requests[a[2] as! Int].metadata.requestId.value])
            case "increasing":
                let ids = (a[1] as! [Int]).map { engine.requests[$0].metadata.requestId.value }
                events.add(["increasing", ids == ids.sorted() && Set(ids).count == ids.count])
            case "dispose":
                disposables.removeValue(forKey: a[1] as! String)!.dispose()
            case "reply":
                let request = engine.requests[a[1] as! Int]
                let info = a.count > 3 ? a[3] as! [String: Any] : [:]
                let responseInfo = NetworkEngineResponseInfo(timestamp: info["timestamp"] as? Double ?? 100, networkType: Int32(info["networkType"] as? Int ?? 0), duration: info["duration"] as? Double ?? 0, transmissions: info["sends"] as? Int ?? 1, answeredMessageId: Int64(info["id"] as? Int ?? 0), chainedToMessageId: Int64(info["chained"] as? Int ?? 0))
                if let result = request.parse(linkedNetData(a[2])) {
                    request.completed(.success(NetworkEngineResponse(result: result, info: responseInfo)))
                } else {
                    events.add(["unparsed", a[1] as! Int])
                }
            case "mismatch":
                let request = engine.requests[a[1] as! Int]
                request.completed(.success(NetworkEngineResponse(result: BoxedMessage("other"), info: NetworkEngineResponseInfo(timestamp: 55, networkType: 0, duration: 0))))
            case "fail":
                let request = engine.requests[a[1] as! Int]
                request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: Int32(a[2] as! Int), errorDescription: a[3] as! String), info: NetworkEngineResponseInfo(timestamp: 77, networkType: 0, duration: 0))))
            case "ack":
                engine.requests[a[1] as! Int].acknowledged?()
                events.add(["acked", engine.requests[a[1] as! Int].acknowledged != nil])
            case "progress":
                engine.requests[a[1] as! Int].progress?(Float(a[2] as! Double), a[3] as! Int)
                events.add(["progressed", engine.requests[a[1] as! Int].progress != nil])
            case "continue":
                let spec = a[2] as! [String: Any]
                let result = engine.requests[a[1] as! Int].shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: spec["seconds"] as? Int ?? 0, floodWaitErrorText: spec["text"] as? String, internalServerErrorCount: spec["server"] as? Int ?? 0))
                events.add(["continue", result])
            case "depends":
                let first = engine.requests[a[1] as! Int]
                let second = engine.requests[a[2] as! Int]
                events.add(["depends", first.dependsOn.map { $0(second.metadata) as Any } ?? NSNull()])
            case "metadata":
                let request = engine.requests[a[1] as! Int]
                events.add(["metadata", request.metadata.description, request.shortMetadata.description, request.metadata.tag != nil])
            case "batch":
                observe(a[1] as! String, network!.requestFirstLaunchBatch(rootLimit: Int32(a[2] as! Int), archiveLimit: Int32(a[3] as! Int)), { batch -> Any in
                    switch batch {
                    case let .answered(state, root, archive, folders):
                        return ["answered", linkedNetSerialized { state.serialize($0, true) }, linkedNetPage(root), linkedNetPage(archive), folders.map { value in linkedNetSerialized { value.serialize($0, true) } as Any } ?? NSNull()] as [Any]
                    case let .repeatNeeded(reason):
                        return ["repeat", reason] as [Any]
                    }
                })
            case "publicKeys":
                let id = a[1] as! Int
                disposables["publicKeys"] = network!.context.requestPublicKeys!(id).start(next: { value in
                    let list = value as! [[String: Any]]
                    events.add(["publicKeys", id, list.map { [$0["key"] as! String, ($0["fingerprint"] as! NSNumber).uint64Value] as [Any] }])
                }, completed: {
                    events.add(["completed", "publicKeys"])
                })
            case "watchProxyId":
                disposables["proxyId"] = network!.contextProxyId.start(next: { value in
                    events.add(["proxyId", value.map { String(describing: $0) as Any } ?? NSNull()])
                })
            case "proxy":
                network!.updateProxySettings(linkedNetProxy(a[1])?.effectiveActiveServer)
                drain()
            case "keep":
                network!.shouldKeepConnection.set(.single(a[1] as! Bool))
            case "online":
                network!.isUserOnline.set(.single(a[1] as! Bool))
            case "explicit":
                network!.shouldExplicitelyKeepWorkerConnections.set(.single(a[1] as! Bool))
            case "background":
                network!.shouldKeepBackgroundDownloadConnections.set(.single(a[1] as! Bool))
            case "worker":
                let name = a[1] as! String
                let spec = a[2] as! [String: Any]
                let tagValue: MediaResourceFetchTag? = (spec["category"] as? Int).map { TelegramMediaResourceFetchTag(statsCategory: linkedNetCategories[$0], userContentType: .other) }
                let signal: Signal<Download, NoError>
                switch spec["kind"] as! String {
                case "download":
                    signal = network!.download(datacenterId: spec["dc"] as! Int, isMedia: spec["media"] as! Bool, isCdn: spec["cdn"] as? Bool ?? false, tag: tagValue)
                case "upload":
                    signal = network!.upload(tag: tagValue)
                default:
                    signal = network!.background()
                }
                disposables[name] = signal.start(next: { value in
                    workers[name] = value
                }, completed: {
                    events.add(["workerReady", name])
                })
            case "releaseWorker":
                disposables.removeValue(forKey: a[1] as! String)?.dispose()
                workers.removeValue(forKey: a[1] as! String)
            case "workerInfo":
                let worker = workers[a[1] as! String]!
                events.add(["worker", worker.datacenterId, worker.isCdn])
            case "part":
                let worker = workers[a[1] as! String]!
                let location = Api.InputFileLocation.inputDocumentFileLocation(.init(id: 1, accessHash: 2, fileReference: Buffer(data: Data([3])), thumbSize: ""))
                disposables[a[2] as! String] = worker.part(location: location, offset: Int64(a[3] as! Int), length: a[4] as! Int).start(next: { value in
                    events.add(["value", a[2] as! String, linkedNetBytes(value)])
                }, completed: {
                    events.add(["completed", a[2] as! String])
                })
            case "webPart":
                let worker = workers[a[1] as! String]!
                let location = Api.InputWebFileLocation.inputWebFileLocation(.init(url: "u", accessHash: 2))
                disposables[a[2] as! String] = worker.webFilePart(location: location, offset: a[3] as! Int, length: a[4] as! Int).start(next: { value in
                    events.add(["value", a[2] as! String, linkedNetBytes(value)])
                }, completed: {
                    events.add(["completed", a[2] as! String])
                })
            case "uploadPart":
                let worker = workers[a[1] as! String]!
                let spec = a[3] as! [String: Any]
                let name = a[2] as! String
                disposables[name] = worker.uploadPart(fileId: 9, index: spec["index"] as! Int, data: linkedNetData(spec["data"]!), asBigPart: spec["big"] as! Bool, bigTotalParts: spec["total"] as? Int, useCompression: spec["compress"] as? Bool ?? false, onFloodWaitError: { text in
                    events.add(["floodWait", name, text])
                }).start(error: { error in
                    events.add(["error", name, String(describing: error)])
                }, completed: {
                    events.add(["completed", name])
                })
            case "multiplexedUpload":
                let spec = a[2] as! [String: Any]
                let name = a[1] as! String
                disposables[name] = Download.uploadPart(multiplexedManager: network!.multiplexedRequestManager, datacenterId: spec["dc"] as! Int, consumerId: 1, tag: nil, fileId: 9, index: spec["index"] as! Int, data: linkedNetData(spec["data"]!), asBigPart: spec["big"] as! Bool, bigTotalParts: spec["total"] as? Int).start(error: { error in
                    events.add(["error", name, String(describing: error)])
                }, completed: {
                    events.add(["completed", name])
                })
            case "workerRequest":
                let worker = workers[a[1] as! String]!
                let name = a[2] as! String
                observe(name, worker.request(Api.functions.updates.getState(), expectedResponseSize: (a.count > 3 ? a[3] as? Int : nil).map { Int32($0) }), { value in linkedNetSerialized { value.serialize($0, true) } })
            case "workerData":
                let worker = workers[a[1] as! String]!
                let name = a[2] as! String
                disposables[name] = worker.requestWithAdditionalData(Api.functions.updates.getState()).start(next: { value, timestamp in
                    events.add(["value", name, linkedNetSerialized { value.serialize($0, true) }, timestamp])
                }, error: { error, timestamp in
                    events.add(["error", name] + linkedNetError(error) + [timestamp])
                }, completed: {
                    events.add(["completed", name])
                })
            case "workerRaw":
                let worker = workers[a[1] as! String]!
                let name = a[2] as! String
                let function = Api.functions.updates.getState()
                disposables[name] = worker.rawRequest((function.0, function.1, { buffer in function.2.parse(buffer) })).start(next: { value, info in
                    let state = value as! Api.updates.State
                    events.add(["value", name, linkedNetSerialized { state.serialize($0, true) }, info.timestamp, info.networkType == .wifi ? "wifi" : "cellular", info.networkDuration])
                }, error: { error, timestamp in
                    events.add(["error", name] + linkedNetError(error) + [timestamp])
                }, completed: {
                    events.add(["completed", name])
                })
            case "refuse":
                engine.refuses = a[1] as! Bool
            case "close":
                network!.closeForRemovedAccount()
                events.add(["closed", network!.requestGate.closed])
            case "watchRecord":
                let manager = AccountManager<TelegramAccountManagerTypes>(basePath: root + "/accounts", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
                accountManager = manager
                let id = try first(manager.transaction { transaction -> AccountRecordId in
                    return transaction.createRecord([])
                })
                accountRecordId = id
                network!.closeWhenAccountRecordIsRemoved(accountManager: manager, id: id)
            case "removeRecord":
                let id = accountRecordId!
                _ = try first(accountManager!.transaction { transaction -> Bool in
                    transaction.updateRecord(id, { _ in nil })
                    return true
                })
                events.wait(until: { network!.requestGate.closed })
            case "closed":
                events.add(["closed", network!.requestGate.closed])
            case "addSink":
                final class Sink: NetworkEngineUpdateSink {
                    func networkSessionDidReset(valid: NetworkSessionResetValidRequests) {}
                    func networkSessionDidReceive(message: Any) {}
                }
                network!.addUpdateSink(Sink())
            case "address":
                let secret = (a[4] as? [Int]).map { linkedNetData($0) }
                network!.mergeBackupDatacenterAddress(datacenterId: Int32(a[1] as! Int), host: a[2] as! String, port: Int32(a[3] as! Int), secret: secret)
                drain()
                let set = network!.context.addressSetForDatacenter(withId: a[1] as! Int)
                events.add(["addresses", set.addressList.compactMap { $0 as? MTDatacenterAddress }.map { [$0.ip ?? "", Int($0.port), $0.secret.map { linkedNetBytes($0) as Any } ?? NSNull()] as [Any] }])
            case "authKey":
                if let keyId = a[1] as? Int {
                    network!.context.updateAuthInfoForDatacenter(withId: network!.datacenterId, authInfo: MTDatacenterAuthInfo(authKey: Data([1]), authKeyId: Int64(keyId), validUntilTimestamp: 0, saltSet: [], authKeyAttributes: nil), selector: .persistent)
                }
                events.add(["authKey", try first(network!.getAuthKeyId())])
            case "time":
                let difference = a[1] as! Double
                network!.context.setGlobalTimeDifference(difference)
                let now = Date().timeIntervalSince1970
                let current = try first(network!.currentGlobalTime)
                events.add(["time", network!.globalTimeDifference, abs(network!.globalTime - now - difference) < 3.0, abs(current - now - difference) < 3.0, abs(Double(network!.getApproximateRemoteTimestamp()) - now - difference) < 3.0])
            case "watchSpeed":
                disposables["speed"] = network!.networkSpeedLimitedEvents.start(next: { event in
                    events.add(["speedLimited", linkedNetSpeedName(event)])
                })
            case "speed":
                network!.addNetworkSpeedLimitedEvent(event: linkedNetSpeedEvent(a[1]))
            case "claim":
                events.add(["claim", network!.claimNetworkSpeedLimitToast(for: linkedNetSpeedEvent(a[1]))])
            case "speedInterval":
                network!.updateNetworkSpeedLimitedEventNotifyInterval(value: a[1] as! Double)
            case "resetSpeed":
                network!.resetNetworkSpeedLimitToasts()
            case "usage":
                let values = (a[2] as! [Int]).map { Int64($0) }
                updateNetworkUsageStats(basePath: root, category: linkedNetCategories[a[1] as! Int], delta: NetworkUsageStatsConnectionsEntry(cellular: NetworkUsageStatsDirectionsEntry(incoming: values[0], outgoing: values[1]), wifi: NetworkUsageStatsDirectionsEntry(incoming: values[2], outgoing: values[3])))
            case "usageFile":
                Thread.sleep(forTimeInterval: 0.1)
                events.add(["file", linkedNetBytes(try Data(contentsOf: URL(fileURLWithPath: root + "/network-stats")))])
            case "stats":
                let reset = ResetNetworkUsageStats(rawValue: Int32(a[1] as! Int))
                let stats = try first(networkUsageStats(basePath: root, reset: reset))
                events.add(["stats", [stats.generic, stats.image, stats.video, stats.audio, stats.file, stats.call, stats.sticker, stats.voiceMessage].map { linkedNetUsage($0) }, stats.resetWifiTimestamp > 1_000_000, stats.resetCellularTimestamp > 1_000_000])
            case "statsEqual":
                let before = try first(networkUsageStats(basePath: root, reset: []))
                let same = try first(networkUsageStats(basePath: root, reset: []))
                updateNetworkUsageStats(basePath: root, category: .generic, delta: NetworkUsageStatsConnectionsEntry(cellular: NetworkUsageStatsDirectionsEntry(incoming: 1, outgoing: 0), wifi: NetworkUsageStatsDirectionsEntry(incoming: 0, outgoing: 0)))
                let after = try first(networkUsageStats(basePath: root, reset: []))
                events.add(["statsEqual", before == same, before == after])
            case "keysAfterRelease":
                let context = network!.context
                network = nil
                drain()
                disposables["publicKeys"] = context.requestPublicKeys!(a[1] as! Int).start(next: { _ in
                    events.add(["publicKeys"])
                }, completed: {
                    events.add(["completed", "publicKeys"])
                })
            case "keychain":
                switch a[1] as! String {
                case "setNumber":
                    keychain.setObject(NSNumber(value: a[4] as! Int), forKey: a[2] as? String, group: a[3] as? String)
                case "setDictionary":
                    keychain.setObject(a[4] as! NSDictionary, forKey: a[2] as? String, group: a[3] as? String)
                case "setNil":
                    keychain.setObject(nil, forKey: a[2] as? String, group: a[3] as? String)
                case "number":
                    events.add(["number", keychain.number(forKey: a[2] as? String, group: a[3] as? String).map { $0 as Any } ?? NSNull()])
                case "dictionary":
                    events.add(["dictionary", keychain.dictionary(forKey: a[2] as? String, group: a[3] as? String).map { $0 as NSDictionary as Any } ?? NSNull()])
                case "nilNumber":
                    events.add(["number", keychain.number(forKey: nil, group: "g").map { $0 as Any } ?? NSNull()])
                    events.add(["dictionary", keychain.dictionary(forKey: "k", group: nil).map { $0 as NSDictionary as Any } ?? NSNull()])
                case "legacy":
                    events.add(["legacy", legacy_unarchiveDeprecated(data: keychainValues[a[2] as! String]!) as? NSNumber ?? -1])
                case "remove":
                    keychain.removeObject(forKey: a[2] as? String, group: a[3] as? String)
                default:
                    preconditionFailure()
                }
            case "retry":
                let name = a[1] as! String
                let function = Api.functions.updates.getState()
                if a[2] as! Bool {
                    disposables[name] = retryRequestIfNotFrozen(signal: network!.request(function)).start(next: { value in
                        events.add(["value", name, value.map { state in linkedNetSerialized { state.serialize($0, true) } as Any } ?? NSNull()])
                    }, completed: {
                        events.add(["completed", name])
                    })
                } else {
                    disposables[name] = retryRequest(signal: network!.request(function)).start(next: { state in
                        events.add(["value", name, linkedNetSerialized { state.serialize($0, true) }])
                    }, completed: {
                        events.add(["completed", name])
                    })
                }
            case "release":
                disposables.values.forEach { $0.dispose() }
                disposables = [:]
                workers = [:]
                network = nil
                drain()
            case "awaitSystemCode":
                events.wait(until: { network!.context.apiEnvironment.systemCode.map { linkedNetBytes($0) } == a[1] as? [Int] })
            case "sleep":
                Thread.sleep(forTimeInterval: a[1] as! Double)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    disposables.values.forEach { $0.dispose() }
    return trace
}
#endif
