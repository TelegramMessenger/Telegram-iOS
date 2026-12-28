#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class LinkedZ5mManagerEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let condition = NSCondition()
    private var requests: [NetworkEngineRequest] = []

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard request.shortMetadata.functionName == "upload.saveFilePart" else { return EmptyDisposable }
        condition.lock()
        let index = requests.count
        requests.append(request)
        condition.broadcast()
        condition.unlock()
        return EmptyDisposable
    }

    var count: Int {
        condition.lock()
        defer { condition.unlock() }
        return requests.count
    }

    func wait(count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(20)
        condition.lock()
        defer { condition.unlock() }
        while requests.count < count {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }

    func request(_ index: Int) -> NetworkEngineRequest? {
        guard wait(count: index + 1) else { return nil }
        condition.lock()
        defer { condition.unlock() }
        return requests[index]
    }
}

func observeLinkedZ5mManager(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let engine = LinkedZ5mManagerEngine()
        let network = Network.makeForTesting(engine: engine, basePath: account.basePath, encryptionProvider: SessionContractEncryptionProvider())
        let worker = try host.first(network.download(datacenterId: 2, isMedia: true, tag: nil))
        let entered = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        let log = LinkedNetmoreLog()
        var manager: MultiplexedRequestManager? = MultiplexedRequestManager(takeWorker: { target, _, _ in
            if case .cdn = target {
                entered.signal()
                _ = resume.wait(timeout: .now() + 20)
                return nil
            }
            return worker
        })
        let disposables = DisposableSet()
        defer {
            resume.signal()
            disposables.dispose()
        }
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        func part() -> (FunctionDescription, Buffer, DeserializeFunctionResponse<Api.Bool>) {
            return Api.functions.upload.saveFilePart(fileId: 1, filePart: 0, bytes: Buffer(data: Data()))
        }
        func describe(_ error: MTRpcError) -> [Any] {
            return [Int(error.errorCode), error.errorDescription ?? ""]
        }
        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "request":
                let name = a[1] as! String
                let target: MultiplexedRequestTarget = a[2] as! Bool ? .cdn(4) : .main(2)
                disposables.add(manager!.request(to: target, consumerId: 1, resourceId: nil, data: part(), tag: nil, continueInBackground: false, expectedResponseSize: nil).start(next: { _ in
                    log.add(["value", name])
                }, error: { error in
                    log.add(["error", name] + describe(error))
                }))
            case "requestWithInfo":
                let name = a[1] as! String
                disposables.add(manager!.requestWithAdditionalInfo(to: .main(2), consumerId: 1, resourceId: nil, data: part(), tag: nil, continueInBackground: false, expectedResponseSize: nil).start(next: { _ in
                    log.add(["value", name])
                }, error: { error, timestamp in
                    log.add(["error", name] + describe(error) + [timestamp])
                }))
            case "await":
                if !engine.wait(count: a[1] as! Int) {
                    trace.append("timeout waiting for requests \(a[1])")
                }
            case "awaitWorkerLookup":
                if entered.wait(timeout: .now() + 20) != .success {
                    trace.append("timeout waiting for the worker lookup")
                }
            case "release":
                manager = nil
            case "resume":
                resume.signal()
            case "reply":
                guard let request = engine.request(a[1] as! Int), let result = request.parse(Data([0xb5, 0x75, 0x72, 0x99])) else {
                    trace.append("no usable request \(a[1])")
                    break
                }
                request.completed(.success(NetworkEngineResponse(result: result, info: info)))
            case "replyForeign":
                engine.request(a[1] as! Int)!.completed(.success(NetworkEngineResponse(result: BoxedMessage("foreign"), info: info)))
            case "fail":
                engine.request(a[1] as! Int)!.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 500, errorDescription: "FIXTURE"), info: info)))
            case "awaitEvents":
                if !log.wait(a[1] as! Int) {
                    trace.append("timeout waiting for events \(a[1])")
                }
            case "settle":
                Thread.sleep(forTimeInterval: 0.3)
            case "count":
                trace.append(engine.count)
            case "events":
                trace.append(log.take())
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
