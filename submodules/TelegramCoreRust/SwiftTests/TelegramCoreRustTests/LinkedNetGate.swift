#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import SwiftSignalKit
@testable import TelegramCore

private final class LinkedGateState {
    var events: [Any] = []
    var quiet = false
    var silent: [String] = []
    var sent: [String: [NetworkEngineRequest]] = [:]
    var hooks: [String: [[Any]]] = [:]
    var run: (([Any]) -> Void)?

    func add(_ value: [Any]) {
        events.append(value)
    }

    func take() -> [Any] {
        let result = events
        events = []
        return result
    }
}

private final class LinkedGateService: NetworkEngineRequestService {
    let name: String
    unowned let state: LinkedGateState

    init(name: String, state: LinkedGateState) {
        self.name = name
        self.state = state
    }

    func add(_ request: NetworkEngineRequest) -> Disposable {
        let key = request.metadata.description
        state.sent[key, default: []].append(request)
        let number = state.sent[key]!.count
        if state.quiet {
            state.silent.append(key)
        } else {
            state.add(["sent", name, key, number])
        }
        if let actions = state.hooks.removeValue(forKey: key) {
            for action in actions {
                state.run?(action)
            }
        }
        return ActionDisposable { [state] in
            state.add(["cancelled", key, number])
        }
    }
}

func observeLinkedNetGate(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    let state = LinkedGateState()
    let gate = NetworkRequestGate()
    let services = ["main": LinkedGateService(name: "main", state: state), "worker": LinkedGateService(name: "worker", state: state)]
    var requests: [String: NetworkEngineRequest] = [:]
    var disposables: [String: Disposable] = [:]
    var trace: [Any] = []

    Logger.shared.tapTags = ["SimBind"]
    Logger.shared.tap = { _, text in
        state.add(["log", text])
    }
    defer {
        Logger.shared.tap = nil
        Logger.shared.tapTags = []
        SimBindDebug.simulatesFreeze = false
        SimBindDebug.simulatesLimited = false
        NetworkSpeedLimitDebug.simulatesPremiumWait = false
    }

    func make(_ name: String, _ payload: [Int]) {
        requests[name] = NetworkEngineRequest(payload: Data(payload.map { UInt8($0) }), name: name, parse: { $0.count }, shouldContinueAfterError: { context in
            state.add(["policy", name, context.floodWaitSeconds, context.floodWaitErrorText])
            return true
        }, completed: { result in
            switch result {
            case let .success(response):
                state.add(["done", name, response.result as! Int])
            case let .failure(failure):
                state.add(["failed", name, Int(failure.error.errorCode), failure.error.errorDescription ?? ""])
            }
        })
    }

    func add(_ name: String, _ service: String) {
        let disposable = gate.add(requests[name]!, to: services[service]!)
        disposables[name] = disposable
    }

    func answer(_ name: String, _ number: Int, _ code: Int, _ text: String) {
        let request = state.sent[name]![number - 1]
        let info = NetworkEngineResponseInfo(timestamp: 7200, networkType: 0, duration: 0)
        if code == 0 {
            request.completed(.success(NetworkEngineResponse(result: text.count, info: info)))
        } else {
            request.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: Int32(code), errorDescription: text), info: info)))
        }
    }

    func run(_ a: [Any]) {
        switch a[0] as! String {
        case "request":
            make(a[1] as! String, a[2] as! [Int])
        case "add":
            add(a[1] as! String, a[2] as! String)
        case "answer":
            answer(a[1] as! String, a[2] as! Int, a[3] as! Int, a[4] as! String)
        case "continue":
            let request = state.sent[a[1] as! String]![(a[2] as! Int) - 1]
            state.add(["continue", a[1] as! String, request.shouldContinueAfterError(NetworkEngineErrorContext(floodWaitSeconds: a[3] as! Int, floodWaitErrorText: "FLOOD_WAIT_\(a[3] as! Int)", internalServerErrorCount: 0))])
        case "hook":
            state.hooks[a[1] as! String] = (a[2] as! [[Any]])
        case "dispose":
            disposables[a[1] as! String]!.dispose()
        case "refused":
            state.add(["refused", a[1] as! String, disposables[a[1] as! String]! === EmptyDisposable])
        case "listeners":
            gate.setSimBindHoldStarted {
                state.add(["holdStarted", gate.isSimBindHeld])
            }
            gate.setSimBindLimitedParked {
                if !state.quiet {
                    state.add(["limitedParked", gate.hasSimBindLimitedParked])
                }
            }
        case "releaseHold":
            gate.releaseSimBindHold()
        case "releaseLimited":
            gate.releaseSimBindLimited()
        case "close":
            let first = state.events.count
            gate.close()
            let closed = state.events[first...].map { $0 as! [Any] }.enumerated().sorted { a, b in
                (a.element[1] as! String, a.offset) < (b.element[1] as! String, b.offset)
            }
            state.events.replaceSubrange(first..., with: closed.map { $0.element as Any })
        case "state":
            state.add(["state", gate.closed, gate.isSimBindHeld, gate.hasSimBindLimitedParked])
        case "allowed":
            state.add(["allowed", NetworkRequestGate.isAllowedWhileSimBindHeld(payload: Data((a[1] as! [Int]).map { UInt8($0) }))])
        case "freeze":
            SimBindDebug.simulatesFreeze = a[1] as! Bool
        case "limitedDebug":
            SimBindDebug.simulatesLimited = a[1] as! Bool
        case "premium":
            NetworkSpeedLimitDebug.simulatesPremiumWait = a[1] as! Bool
        case "quiet":
            state.quiet = a[1] as! Bool
        case "limitMany":
            for index in 0 ..< (a[1] as! Int) {
                let name = "b\(index)"
                make(name, [1, 2, 3, 4])
                add(name, "main")
                answer(name, 1, 403, NetworkRequestGate.simBindLimitedText)
            }
        case "silent":
            state.add(["silent", state.silent.count, state.silent.first ?? "-", state.silent.last ?? "-"])
            state.silent = []
        default:
            preconditionFailure("unknown gate action")
        }
    }
    state.run = run

    for a in input["actions"] as! [[Any]] {
        if a[0] as! String == "take" {
            trace.append(state.take())
        } else {
            run(a)
        }
    }
    state.run = nil
    return trace
}
#endif
