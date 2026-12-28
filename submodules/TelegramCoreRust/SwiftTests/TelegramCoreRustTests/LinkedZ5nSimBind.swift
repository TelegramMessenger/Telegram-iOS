#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SimBindRules
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class Z5nSimChecker: SimStatusChecking {
    private let lock = NSLock()
    private var replies: [SimCheckObservation] = []

    var isAvailable: Bool { return true }

    func enqueue(_ observation: SimCheckObservation) {
        lock.lock()
        replies.append(observation)
        lock.unlock()
    }

    func check(phoneNumber: String, interactive: Bool) -> Signal<SimCheckObservation, NoError> {
        lock.lock()
        let reply = replies.isEmpty ? nil : replies.removeFirst()
        lock.unlock()
        guard let reply else { return .never() }
        return .single(reply)
    }
}

private func z5nSimFlowName(_ flow: EngineSimBindFlowState) -> [Any] {
    switch flow {
    case .idle: return ["idle"]
    case .checking: return ["checking"]
    case let .waitingForSms(c): return ["sms", c.presentationId, c.polling]
    case let .codeSent(c): return ["code", c.timeout.map { $0 as Any } ?? NSNull()]
    case let .done(outcome): return ["done", String(describing: outcome)]
    case let .failed(failure): return ["failed", String(describing: failure)]
    }
}

private func z5nSimJSON(_ value: Any) -> JSON {
    if let value = value as? [String: Any] { return .dictionary(value.mapValues(z5nSimJSON)) }
    return .bool((value as! NSNumber).boolValue)
}

func observeLinkedZ5nSimBind(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    let checker = Z5nSimChecker()
    setSimStatusChecker(checker)
    defer { setSimStatusChecker(nil) }

    try host.withAccount { account, engine in
        var clock = 1_000_000.0
        let foreground = ValuePromise<Bool>(false)
        let diagnosticsForeground = ValuePromise<Bool?>(nil)
        var context: SimBindStateContext?
        var disposables: [Disposable] = []
        defer {
            disposables.forEach { $0.dispose() }
            context = nil
        }

        func settle() throws {
            for _ in 0 ..< 4 {
                context?.queueForTesting.sync {}
                _ = try host.first(account.postbox.transaction { _ in true })
                Thread.sleep(forTimeInterval: 0.02)
            }
            context?.queueForTesting.sync {}
        }

        func wait(_ predicate: () throws -> Bool) throws {
            let deadline = Date().addingTimeInterval(20)
            while true {
                try settle()
                if try predicate() { return }
                if Date() > deadline { trace.append("timeout"); return }
            }
        }

        func reply(_ value: Any) -> ScriptedEngine.Reply {
            let dict = value as! [String: Any]
            if let text = dict["error"] as? String {
                return .rpcError((dict["code"] as! NSNumber).int32Value, text)
            }
            var bytes = dict["bytes"] as! [UInt8]
            if let offset = dict["expiresAt"] as? Int {
                let time = UInt32(bitPattern: account.network.getApproximateRemoteTimestamp() + (dict["in"] as! NSNumber).int32Value)
                for index in 0 ..< 4 { bytes[offset + index] = UInt8(truncatingIfNeeded: time >> (8 * index)) }
            }
            return .value(Data(bytes))
        }

        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "phone":
                let phone = a[1] as? String
                _ = try host.first(account.postbox.transaction { tx in
                    let user = TelegramUser(id: PeerId(1000), accessHash: .personal(2000), firstName: "Me", lastName: nil, username: nil, phone: phone, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                    updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                })
            case "config":
                let data = (a[1] as? [String: Any]).map(z5nSimJSON)
                _ = try host.first(account.postbox.transaction { tx in
                    tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: data, hash: 0)))
                })
                try settle()
            case "saveState":
                let v = a[1] as! [String: Any]
                let state = SimBindState(bound: v["bound"] as? Bool ?? false, primary: v["primary"] as? Bool ?? false, weak: false, untilDate: nil, required: false, restricted: false, limited: false, prompt: (v["prompt"] as? String).flatMap(SimBindPromptKind.init(rawValue:)), nextCheck: (v["nextCheck"] as? NSNumber)?.int32Value, lastSeq: nil)
                _ = try host.terminal(saveSimBindState(postbox: account.postbox, state: state, receivedAt: 5))
            case "clock":
                clock = (a[1] as! NSNumber).doubleValue
            case "start":
                let t = a[1] as! [Double]
                let value = SimBindStateContext(
                    network: account.network,
                    postbox: account.postbox,
                    accountPeerId: PeerId(1000),
                    applicationInForeground: foreground.get(),
                    diagnosticsForeground: diagnosticsForeground.get(),
                    networkType: .single(.wifi),
                    timings: SimBindTimings(outboundPoll: t[0], nativeRecheckAfter: t[1], pushWait: t[2], freshStateMaxAge: t[3]),
                    now: { clock },
                    setReportRunning: { _ in }
                )
                context = value
                try settle()
            case "startCellular":
                #if os(iOS)
                let type: NetworkType = .cellular(.lte)
                #else
                let type: NetworkType = .wifi
                #endif
                context = SimBindStateContext(network: account.network, postbox: account.postbox, accountPeerId: PeerId(1000), applicationInForeground: foreground.get(), diagnosticsForeground: diagnosticsForeground.get(), networkType: .single(type), now: { clock })
                try settle()
            case "foreground":
                foreground.set(a[1] as! Bool)
                try settle()
            case "diagnosticsForeground":
                diagnosticsForeground.set(a[1] as? Bool)
                try settle()
            case "promptShown":
                context!.promptShown()
                try settle()
            case "promptShownThenDrop":
                let gate = DispatchSemaphore(value: 0)
                context!.queueForTesting.async { _ = gate.wait(timeout: .now() + 20) }
                context!.promptShown()
                context = nil
                gate.signal()
                try settle()
            case "queue":
                try settle()
                let queue = try host.first(simBindDiagnosticsQueue(postbox: account.postbox))
                trace.append(queue.events.map { [$0.trigger.rawValue, $0.network.rawValue, $0.uiEvent?.rawValue ?? "-", $0.clientDate] as [Any] })
            case "check":
                for obs in a[1] as! [[Any]] {
                    let auth = (obs[0] as? String).flatMap(SimAuthorization.init(rawValue:))
                    let before = (obs[1] as? String).flatMap(SimAuthorization.init(rawValue:))
                    checker.enqueue(SimCheckObservation(authorization: auth, authorizationBefore: before, hint: .availableHigh, interactive: obs[2] as! Bool, checkDate: (obs[3] as! NSNumber).int32Value))
                }
            case "reply":
                engine.enqueue(a[1] as! String, (a[2] as! [Any]).map(reply))
            case "push":
                let updates = Api.functions.account.getSimBindState().2.parse(Buffer(data: Data(a[1] as! [UInt8])))!
                context!.networkSessionDidReceive(message: BoxedMessage(updates))
                try settle()
            case "flow":
                let kind = a[1] as! String
                context!.withFlows { flows in
                    switch kind {
                    case "outbound": flows.startOutbound()
                    default: flows.composerFinished(presentationId: Int64(a[2] as! Int), sent: true)
                    }
                }
                try settle()
            case "blockQueue":
                let ms = a[1] as! Int
                let started = DispatchSemaphore(value: 0)
                context!.queueForTesting.async {
                    started.signal()
                    Thread.sleep(forTimeInterval: Double(ms) / 1000.0)
                }
                _ = started.wait(timeout: .now() + 20)
                context!.queueForTesting.sync {}
            case "awaitFlow":
                let name = a[1] as! String
                try wait { (z5nSimFlowName(try host.first(context!.flowProgress).flow)[0] as! String) == name }
            case "progress":
                try settle()
                trace.append(z5nSimFlowName(try host.first(context!.flowProgress).flow))
            case "requests":
                try settle()
                trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            case "count":
                try settle()
                trace.append(engine.payloads(a[1] as! String).count)
            case "lineage":
                try settle()
                let value = try host.first(simBindLineage(postbox: account.postbox))
                trace.append([value.lastSeq.map { $0 as Any } ?? NSNull(), value.handledDueToken.map { $0 as Any } ?? NSNull(), value.lastRoutineReportAt.map { $0 as Any } ?? NSNull()])
            case "probeAnswered":
                let results = Atomic<[String]>(value: [])
                engine.enqueue("account.getSimBindState", [reply(a[1])])
                let gate = DispatchSemaphore(value: 0)
                context!.queueForTesting.async { _ = gate.wait(timeout: .now() + 20) }
                for label in ["a", "b"] {
                    disposables.append(context!.probeState(reason: label).start(next: { state in
                        _ = results.modify { $0 + ["\(label):\(state?.logDescription ?? "nil")"] }
                    }))
                }
                gate.signal()
                try wait { results.with { $0.count } == 2 }
                trace.append([engine.payloads("account.getSimBindState").count, results.with { $0 }] as [Any])
            case "probeDisposedBeforeStart":
                let gate = DispatchSemaphore(value: 0)
                let received = Atomic<Int>(value: 0)
                context!.queueForTesting.async { _ = gate.wait(timeout: .now() + 20) }
                context!.probeState(reason: "early").start(next: { _ in _ = received.modify { $0 + 1 } }).dispose()
                gate.signal()
                try settle()
                trace.append([engine.payloads("account.getSimBindState").count, received.with { $0 }])
            case "probeAfterDrop":
                let signal = context!.probeState(reason: "dropped")
                context = nil
                let received = Atomic<[String]>(value: [])
                disposables.append(signal.start(next: { state in
                    _ = received.modify { $0 + [state?.logDescription ?? "nil"] }
                }, completed: {
                    _ = received.modify { $0 + ["completed"] }
                }))
                let deadline = Date().addingTimeInterval(20)
                while received.with({ $0.count }) < 2 && Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
                trace.append(received.with { $0 })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
