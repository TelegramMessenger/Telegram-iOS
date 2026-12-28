#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

final class LinkedNetmoreEngine: NetworkEngineFactory, NetworkEngine, NetworkEngineSession, NetworkEngineRequestService {
    let kind: NetworkEngineKind = .rust
    let datacenterId = 2
    var requestService: NetworkEngineRequestService { self }
    private let queue = DispatchQueue(label: "LinkedNetmoreEngine.queue")
    private let condition = NSCondition()
    private var requests: [String: [NetworkEngineRequest]] = [:]
    private var disposed: [String: Set<Int>] = [:]
    private var automatic: [String: Data] = [:]

    func makeEngine(context: MTContext) -> NetworkEngine { self }
    func makeSession(datacenterId: Int, role: NetworkEngineSessionRole, usageCalculationInfo: MTNetworkUsageCalculationInfo?, delegate: NetworkEngineSessionDelegate?) -> NetworkEngineSession { self }
    func setPaused(_ paused: Bool) {}
    func setOnline(_ online: Bool) {}
    func awaitLaunchLead() {}
    func addUpdateSink(_ sink: NetworkEngineUpdateSink) {}
    func stop() {}

    func add(_ request: NetworkEngineRequest) -> Disposable {
        guard let method = request.shortMetadata.functionName else { return EmptyDisposable }
        condition.lock()
        let index = requests[method]?.count ?? 0
        requests[method, default: []].append(request)
        let reply = automatic[method]
        condition.broadcast()
        condition.unlock()
        if let reply {
            queue.async { [weak self] in self?.succeed(method, index, reply) }
        }
        return ActionDisposable { [weak self] in
            guard let self else { return }
            condition.lock()
            disposed[method, default: []].insert(index)
            condition.broadcast()
            condition.unlock()
        }
    }

    private func request(_ method: String, _ index: Int) -> NetworkEngineRequest {
        condition.lock()
        defer { condition.unlock() }
        return requests[method]![index]
    }

    func automaticReply(_ method: String, _ data: Data) {
        condition.lock()
        automatic[method] = data
        condition.unlock()
    }

    func count(_ method: String) -> Int {
        condition.lock()
        defer { condition.unlock() }
        return requests[method]?.count ?? 0
    }

    func payloads(_ method: String) -> [Data] {
        condition.lock()
        defer { condition.unlock() }
        return (requests[method] ?? []).map { $0.payload }
    }

    func disposedIndices(_ method: String) -> [Int] {
        condition.lock()
        defer { condition.unlock() }
        return (disposed[method] ?? []).sorted()
    }

    func wait(_ method: String, count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(20)
        condition.lock()
        defer { condition.unlock() }
        while (requests[method]?.count ?? 0) < count {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }

    func waitDisposed(_ method: String, index: Int) -> Bool {
        let deadline = Date().addingTimeInterval(20)
        condition.lock()
        defer { condition.unlock() }
        while !(disposed[method]?.contains(index) ?? false) {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }

    func succeed(_ method: String, _ index: Int, _ data: Data) {
        let request = request(method, index)
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        guard let parsed = request.parse(data) else {
            request.completed(.failure(.init(error: MTRpcError(errorCode: 400, errorDescription: "FIXTURE_PARSE_ERROR"), info: info)))
            return
        }
        request.completed(.success(.init(result: parsed, info: info)))
    }

    func fail(_ method: String, _ index: Int, code: Int, text: String) {
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        request(method, index).completed(.failure(.init(error: MTRpcError(errorCode: Int32(code), errorDescription: text), info: info)))
    }

    func floodWait(_ method: String, _ index: Int, seconds: Int, text: String) -> Bool {
        return request(method, index).shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: seconds, floodWaitErrorText: text, internalServerErrorCount: 0))
    }
}

final class LinkedNetmoreLog {
    private let condition = NSCondition()
    private var values: [Any] = []
    private var total = 0

    func add(_ value: Any) {
        condition.lock()
        values.append(value)
        total += 1
        condition.broadcast()
        condition.unlock()
    }

    func take() -> [Any] {
        condition.lock()
        defer { condition.unlock() }
        let result = values
        values = []
        return result
    }

    func wait(_ count: Int) -> Bool {
        let deadline = Date().addingTimeInterval(20)
        condition.lock()
        defer { condition.unlock() }
        while total < count {
            if !condition.wait(until: deadline) { return false }
        }
        return true
    }
}

func linkedNetmorePattern(size: Int, block: Int) -> Data {
    var data = Data(capacity: size)
    var index = 0
    while data.count < size {
        data.append(Data(repeating: UInt8(index % 251), count: min(block, size - data.count)))
        index += 1
    }
    return data
}

func linkedNetmoreRuns(_ data: Data) -> [[Int]] {
    var runs: [[Int]] = []
    data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
        for byte in bytes {
            if let last = runs.last, last[0] == Int(byte) {
                runs[runs.count - 1][1] += 1
            } else {
                runs.append([Int(byte), 1])
            }
        }
    }
    return runs
}
#endif
