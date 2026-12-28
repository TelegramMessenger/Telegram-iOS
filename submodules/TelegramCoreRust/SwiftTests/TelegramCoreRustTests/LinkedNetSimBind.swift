#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SimBindRules
import SwiftSignalKit
@testable import TelegramApi
@testable import TelegramCore

private final class LinkedSimLog {
    private let lock = NSLock()
    private var values: [Any] = []

    func add(_ value: Any) {
        lock.lock()
        values.append(value)
        lock.unlock()
    }

    func take() -> [Any] {
        lock.lock()
        defer { lock.unlock() }
        let result = values
        values = []
        return result
    }
}

private final class LinkedSimChecker: SimStatusChecking {
    private let lock = NSLock()
    private var replies: [(SimCheckObservation, Double)] = []
    var available = true
    let log: LinkedSimLog

    init(log: LinkedSimLog) {
        self.log = log
    }

    var isAvailable: Bool { return available }

    func enqueue(_ observation: SimCheckObservation, delay: Double) {
        lock.lock()
        replies.append((observation, delay))
        lock.unlock()
    }

    func check(phoneNumber: String, interactive: Bool) -> Signal<SimCheckObservation, NoError> {
        log.add(["check", phoneNumber, interactive] as [Any])
        lock.lock()
        let reply = replies.isEmpty ? nil : replies.removeFirst()
        lock.unlock()
        guard let (observation, delay) = reply else { return .never() }
        if delay > 0 {
            return Signal<SimCheckObservation, NoError>.single(observation) |> SwiftSignalKit.delay(delay, queue: Queue.concurrentDefaultQueue())
        }
        return .single(observation)
    }
}

private func linkedSimObservation(_ v: [Any]) -> SimCheckObservation {
    let authorization = (v[0] as? String).flatMap(SimAuthorization.init(rawValue:))
    let before = (v[1] as? String).flatMap(SimAuthorization.init(rawValue:))
    let hint: SimHint?
    switch v[2] as? String {
    case "availableHigh": hint = .availableHigh
    case "availableLow": hint = .availableLow
    case "unavailableHigh": hint = .unavailableHigh
    case "unavailableLow": hint = .unavailableLow
    default: hint = nil
    }
    return SimCheckObservation(authorization: authorization, authorizationBefore: before, hint: hint, interactive: v[3] as! Bool, checkDate: v[4] as! Int32)
}

private func linkedSimState(_ state: SimBindState?) -> Any {
    guard let state else { return NSNull() }
    return state.logDescription
}

private func linkedSimFlow(_ flow: EngineSimBindFlowState) -> [Any] {
    switch flow {
    case .idle: return ["idle"]
    case .checking: return ["checking"]
    case let .waitingForSms(c): return ["sms", c.presentationId, c.token, c.number, c.polling]
    case let .codeSent(c): return ["code", String(describing: c.type), c.nextType.map { $0.rawValue as Any } ?? NSNull(), c.timeout.map { $0 as Any } ?? NSNull()]
    case let .done(outcome): return ["done", String(describing: outcome)]
    case let .failed(failure): return ["failed", String(describing: failure)]
    }
}

private func linkedSimProgress(_ value: EngineSimBindProgress) -> Any {
    let ways = value.unavailableWays.map { String(describing: $0) }.sorted()
    return [linkedSimFlow(value.flow), value.escalated, ways, value.notInScope] as [Any]
}

private func linkedSimJSON(_ value: Any) -> JSON {
    if let value = value as? String { return .string(value) }
    if let value = value as? [String: Any] { return .dictionary(value.mapValues(linkedSimJSON)) }
    if let value = value as? NSNumber {
        if CFGetTypeID(value) == CFBooleanGetTypeID() { return .bool(value.boolValue) }
        return .number(value.doubleValue)
    }
    return .null
}

private func linkedSimEvent(_ event: SimDiagnosticEvent, id: (String) -> Any) -> Any {
    var result: [Any] = [event.trigger.rawValue, event.network.rawValue, event.clientDate, event.reason?.rawValue ?? "-", event.uiEvent?.rawValue ?? "-"]
    result.append(event.correlationId.map(id) ?? NSNull())
    result.append(event.backgroundSeconds.map { $0 as Any } ?? NSNull())
    result.append(event.checkDurationMs != nil)
    result.append(event.cachedStateAgeSeconds.map { $0 as Any } ?? NSNull())
    result.append(event.lastServerOutcome ?? NSNull())
    return result
}

func observeLinkedNetSimBind(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    let log = LinkedSimLog()
    let resetSimulations = {
        SimBindDebug.simulatesFreeze = false
        SimBindDebug.simulatesLimited = false
        SimBindDebug.simulatedRole = nil
        SimBindDebug.simulatedPrompt = nil
        SimBindDebug.uiOverride = nil
        SimBindDebug.diagnosticsOverride = false
    }
    resetSimulations()
    defer { resetSimulations() }
    let checker = LinkedSimChecker(log: log)
    setSimStatusChecker(checker)
    defer { setSimStatusChecker(nil) }

    try host.withAccount { account, engine in
        var clock = 1_000_000.0
        let foreground = ValuePromise<Bool>(false)
        let diagnosticsForeground = ValuePromise<Bool?>(nil)
        let networkType = ValuePromise<NetworkType>(.wifi)
        var context: SimBindStateContext?
        var disposables: [Disposable] = []
        defer {
            disposables.forEach { $0.dispose() }
            context = nil
            engine.enqueue("account.getSimBindState", [])
        }
        var ids: [String] = []
        func shortId(_ id: String) -> Any {
            if let index = ids.firstIndex(of: id) { return index }
            ids.append(id)
            return ids.count - 1
        }
        func transaction<T>(_ f: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction(f))
        }
        func settle() throws {
            for _ in 0 ..< 3 {
                context?.queueForTesting.sync {}
                _ = try transaction { _ in true }
                Thread.sleep(forTimeInterval: 0.02)
            }
            context?.queueForTesting.sync {}
        }
        func current<T>(_ signal: Signal<T, NoError>) throws -> T {
            return try host.first(signal)
        }
        func wait(_ predicate: () throws -> Bool) throws {
            let deadline = Date().addingTimeInterval(20)
            while true {
                try settle()
                if try predicate() { return }
                if Date() > deadline { log.add("timeout"); return }
            }
        }
        func parse(_ bytes: [UInt8]) -> Api.Updates? {
            return Api.functions.account.getSimBindState().2.parse(Buffer(data: Data(bytes)))
        }
        func reply(_ value: Any) -> ScriptedEngine.Reply {
            if let text = value as? String { return .error(text) }
            let value = value as! [String: Any]
            if let text = value["error"] as? String { return .rpcError(value["code"] as! Int32, text) }
            var bytes = value["bytes"] as! [UInt8]
            if let offset = value["expiresAt"] as? Int {
                let time = account.network.getApproximateRemoteTimestamp() + (value["in"] as! Int32)
                withUnsafeBytes(of: time.littleEndian) { raw in
                    for (index, byte) in raw.enumerated() { bytes[offset + index] = byte }
                }
            }
            return .value(Data(bytes))
        }
        func configure(_ config: [String: Any]?) throws {
            let data: JSON? = config.map(linkedSimJSON)
            _ = try transaction { tx in
                tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: data, hash: 0)))
            }
        }

        func makeContext(_ t: [Double]) -> SimBindStateContext {
            let result = SimBindStateContext(network: account.network, postbox: account.postbox, accountPeerId: PeerId(1000), applicationInForeground: foreground.get(), diagnosticsForeground: diagnosticsForeground.get(), networkType: networkType.get(), timings: SimBindTimings(outboundPoll: t[0], nativeRecheckAfter: t[1], pushWait: t[2], freshStateMaxAge: t[3]), now: { clock }, setReportRunning: { log.add(["running", $0] as [Any]) })
            disposables.append(result.limitedEvents.start(next: { _ in log.add("limitedEvent") }))
            return result
        }

        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "config": try configure(a[1] as? [String: Any])
            case "phone":
                let phone = a[1] as? String
                _ = try transaction { tx in
                    let user = TelegramUser(id: PeerId(1000), accessHash: .personal(2000), firstName: "Me", lastName: nil, username: nil, phone: phone, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                    updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                }
            case "saveState":
                let v = a[1] as! [String: Any]
                let state = SimBindState(bound: v["bound"] as? Bool ?? false, primary: v["primary"] as? Bool ?? false, weak: v["weak"] as? Bool ?? false, untilDate: v["until"] as? Int32, required: v["required"] as? Bool ?? false, restricted: v["restricted"] as? Bool ?? false, limited: v["limited"] as? Bool ?? false, prompt: (v["prompt"] as? String).flatMap(SimBindPromptKind.init(rawValue:)), nextCheck: v["nextCheck"] as? Int32, lastSeq: v["lastSeq"] as? Int64)
                _ = try host.terminal(saveSimBindState(postbox: account.postbox, state: state, receivedAt: 5))
            case "lineage":
                let value = SavedSimBindLineage(lastSeq: a[1] as? Int64, handledDueToken: a[2] as? Int32, lastRoutineReportAt: a[3] as? Int32)
                _ = try host.terminal(updateSimBindLineage(postbox: account.postbox, { _ in value }))
            case "diagnosticsQueue":
                let data = try JSONSerialization.data(withJSONObject: a[1])
                let queue = try JSONDecoder().decode(SimDiagnosticsQueue.self, from: data)
                _ = try current(updateSimBindDiagnosticsQueue(postbox: account.postbox, { _ in queue }))
            case "clock": clock = a[1] as! Double
            case "start":
                context = makeContext(a[1] as! [Double])
                try settle()
            case "startWithPush":
                let timings = a[1] as! [Double]
                let label = a[2] as! String
                _ = try transaction { _ in
                    let value = makeContext(timings)
                    context = value
                    disposables.append(value.reportForPush().start(completed: { log.add(["pushDone", label] as [Any]) }))
                    value.queueForTesting.sync {}
                }
                try settle()
            case "pushDisposedBeforeStart":
                let label = a[1] as! String
                let gate = DispatchSemaphore(value: 0)
                context!.queueForTesting.async { gate.wait() }
                context!.reportForPush().start(completed: { log.add(["pushDone", label] as [Any]) }).dispose()
                gate.signal()
                try settle()
            case "pushAfterDrop":
                let label = a[1] as! String
                let signal = context!.reportForPush()
                context = nil
                _ = try transaction { _ in true }
                disposables.append(signal.start(completed: { log.add(["pushDone", label] as [Any]) }))
                try wait { true }
                Thread.sleep(forTimeInterval: 0.1)
            case "drop":
                context = nil
            case "reply": engine.enqueue(a[1] as! String, (a[2] as! [Any]).map(reply))
            case "check":
                for observation in a[1] as! [[Any]] {
                    checker.enqueue(linkedSimObservation(observation), delay: observation.count > 5 ? observation[5] as! Double : 0)
                }
            case "available": checker.available = a[1] as! Bool
            case "noChecker": setSimStatusChecker(nil)
            case "withChecker": setSimStatusChecker(checker)
            case "foreground": foreground.set(a[1] as! Bool); try settle()
            case "diagnosticsForeground": diagnosticsForeground.set(a[1] as? Bool); try settle()
            case "network": networkType.set((a[1] as! String) == "none" ? .none : .wifi); try settle()
            case "reset": context!.networkSessionDidReset(valid: .none); try settle()
            case "online":
                account.network.mockConnectionStatus = (a[1] as! Bool) ? .online(proxyAddress: nil) : .connecting(proxyAddress: nil, proxyHasConnectionIssues: false)
                try settle()
            case "push":
                if let bytes = a[1] as? [UInt8], let updates = parse(bytes) {
                    context!.networkSessionDidReceive(message: BoxedMessage(updates))
                } else {
                    context!.networkSessionDidReceive(message: "other")
                }
                try settle()
            case "pushReport":
                let label = a[1] as! String
                let disposable = context!.reportForPush().start(completed: { log.add(["pushDone", label] as [Any]) })
                disposables.append(disposable)
                if a.count > 2 { disposable.dispose() }
                try settle()
            case "probeState":
                let label = a[1] as! String
                disposables.append(context!.probeState(reason: "test").start(next: { log.add(["probed", label, linkedSimState($0)] as [Any]) }))
                try settle()
            case "flow":
                let kind = a[1] as! String
                context!.withFlows { flows in
                    switch kind {
                    case "report": flows.startReport(allow: false)
                    case "allow": flows.startReport(allow: true)
                    case "native": flows.startNative(fallBackToSms: false)
                    case "makeMain": flows.startNative(fallBackToSms: true)
                    case "outbound": flows.startOutbound()
                    case "reopen": flows.reopenComposer()
                    case "composer": flows.composerFinished(presentationId: Int64(a[2] as! Int), sent: a[3] as! Bool)
                    case "code": flows.requestCode()
                    case "confirm": flows.confirmCode(a[2] as! String)
                    default: flows.cancel()
                    }
                }
                try settle()
            case "awaitFlow":
                let name = a[1] as! String
                try wait { (linkedSimFlow(try current(context!.flowProgress).flow)[0] as! String) == name }
            case "awaitRequests":
                try wait { engine.payloads(a[1] as! String).count >= a[2] as! Int }
            case "awaitLog": try settle(); Thread.sleep(forTimeInterval: a[1] as! Double); try settle()
            case "promptShown": context!.promptShown(); try settle()
            case "request":
                let label = a[1] as! String
                let call: Signal<Bool, MTRpcError>
                switch a[2] as! String {
                case "send": call = account.network.request(Api.functions.messages.setTyping(flags: 0, peer: .inputPeerSelf, topMsgId: nil, action: .sendMessageTypingAction)) |> map { _ in true }
                case "forward": call = account.network.request(Api.functions.messages.forwardMessages(flags: 0, fromPeer: .inputPeerSelf, id: [], randomId: [], toPeer: .inputPeerSelf, topMsgId: nil, replyTo: nil, scheduleDate: nil, scheduleRepeatPeriod: nil, sendAs: nil, quickReplyShortcut: nil, effect: nil, videoTimestamp: nil, allowPaidStars: nil, suggestedPost: nil)) |> map { _ in true }
                default: call = account.network.request(Api.functions.account.updateStatus(offline: .boolTrue)) |> map { _ in true }
                }
                disposables.append(call.start(next: { _ in log.add(["answered", label] as [Any]) }, error: { log.add(["failed", label, $0.errorDescription ?? ""] as [Any]) }))
                try settle()
            case "gate": trace.append([account.network.requestGate.isSimBindHeld, account.network.requestGate.hasSimBindLimitedParked])
            case "close": account.network.requestGate.close(); try settle()
            case "settle": try settle()
            case "log": try settle(); trace.append(log.take())
            case "requests": try settle(); trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            case "count": try settle(); trace.append(engine.payloads(a[1] as! String).count)
            case "state": trace.append(linkedSimState(try current(context!.state)))
            case "progress": trace.append(linkedSimProgress(try current(context!.flowProgress)))
            case "seen": try settle(); context!.queueForTesting.sync { trace.append([linkedSimState(context!.lastFreshState), linkedSimState(context!.lastKnownState), context!.lastFreshStateAt.map { $0 as Any } ?? NSNull()] as [Any]) }
            case "saved": try settle(); trace.append(linkedSimState(try current(savedSimBindState(postbox: account.postbox))))
            case "savedLineage":
                try settle()
                let value = try current(simBindLineage(postbox: account.postbox))
                trace.append([value.lastSeq.map { $0 as Any } ?? NSNull(), value.handledDueToken.map { $0 as Any } ?? NSNull(), value.lastRoutineReportAt.map { $0 as Any } ?? NSNull()])
            case "queue":
                try settle()
                let queue = try current(simBindDiagnosticsQueue(postbox: account.postbox))
                let events = queue.events.map { linkedSimEvent($0, id: shortId) }
                trace.append([events, queue.lastServerOutcome ?? NSNull(), queue.lastFreshStateAt.map { $0 as Any } ?? NSNull(), queue.floodUntil.map { $0 as Any } ?? NSNull(), queue.pendingLogin, queue.episode.map { [shortId($0.id), $0.kind.rawValue] as [Any] } ?? NSNull()] as [Any])
            case "diagnosticsWire":
                try settle()
                let queue = try current(simBindDiagnosticsQueue(postbox: account.postbox))
                var all = ids
                for event in queue.events {
                    _ = shortId(event.eventId)
                    if let correlation = event.correlationId { _ = shortId(correlation) }
                }
                all = ids
                trace.append(engine.payloads("account.reportSimBindDiagnostics").map { data -> [UInt8] in
                    var bytes = Array(data)
                    var found: [(Int, String)] = []
                    var offset = 0
                    while offset + 17 <= bytes.count {
                        if bytes[offset] == 16, let text = String(bytes: bytes[offset + 1 ..< offset + 17], encoding: .ascii), text.allSatisfy({ $0.isHexDigit }) {
                            found.append((offset + 1, text))
                            offset += 20
                        } else {
                            offset += 4
                        }
                    }
                    for (position, text) in found {
                        if !all.contains(text) { all.append(text) }
                        let replacement = Array(String(format: "id%014d", all.firstIndex(of: text)!).utf8)
                        bytes.replaceSubrange(position ..< position + 16, with: replacement)
                    }
                    return bytes
                })
                ids = all
            case "simulate":
                switch a[1] as! String {
                case "freeze": SimBindDebug.simulatesFreeze = a[2] as! Bool
                case "limited": SimBindDebug.simulatesLimited = a[2] as! Bool
                case "role": SimBindDebug.simulatedRole = (a[2] as? String).flatMap(SimBindDebugRole.init(rawValue:))
                case "prompt": SimBindDebug.simulatedPrompt = (a[2] as? String).flatMap(SimBindPromptKind.init(rawValue:))
                case "ui": SimBindDebug.uiOverride = (a[2] as? String).flatMap(SimBindDebugUI.init(rawValue:))
                default: SimBindDebug.diagnosticsOverride = a[2] as! Bool
                }
                try settle()
            case "debugValues":
                trace.append([SimBindDebug.simulatesFreeze, SimBindDebug.simulatesLimited, SimBindDebug.simulatedRole?.rawValue ?? "-", SimBindDebug.simulatedPrompt?.rawValue ?? "-", SimBindDebug.uiOverride?.rawValue ?? "-", SimBindDebug.diagnosticsOverride] as [Any])
                trace.append([try current(SimBindDebug.simulatesFreezeSignal), try current(SimBindDebug.simulatesLimitedSignal), try current(SimBindDebug.simulatedRoleSignal)?.rawValue ?? "-", try current(SimBindDebug.simulatedPromptSignal)?.rawValue ?? "-", try current(SimBindDebug.uiOverrideSignal)?.rawValue ?? "-", try current(SimBindDebug.diagnosticsOverrideSignal)] as [Any])
            case "switches":
                let value = try current(simBindSwitches(postbox: account.postbox))
                let diagnostics = try current(simBindDiagnosticsSwitch(postbox: account.postbox))
                trace.append([value.uiEnabled, value.nativeEnabled, value.promptInterval, diagnostics.map { $0 as Any } ?? NSNull()] as [Any])
            case "overlay":
                let base: SimBindState? = (a[1] as! Bool) ? SimBindState(bound: true, primary: true, weak: true, untilDate: 9, required: false, restricted: false, limited: true) : nil
                let result = simBindDebugOverlay(base, simulatesFreeze: a[2] as! Bool, role: (a[3] as? String).flatMap(SimBindDebugRole.init(rawValue:)), prompt: (a[4] as? String).flatMap(SimBindPromptKind.init(rawValue:)), limited: a[5] as! Bool)
                trace.append(linkedSimState(result))
                trace.append(result.map { [$0.bound, $0.primary, $0.required] as [Any] } ?? NSNull())
            case "decode":
                trace.append((a[1] as! [[UInt8]]).map { bytes -> Any in
                    guard let updates = parse(bytes), let state = simBindState(from: updates) else { return NSNull() }
                    return [state.logDescription, state.untilDate.map { $0 as Any } ?? NSNull(), state.nextCheck.map { $0 as Any } ?? NSNull(), state.lastSeq.map { $0 as Any } ?? NSNull()] as [Any]
                })
            case "delays":
                trace.append((a[1] as! [[Any]]).map { simBindProbeDelay(previousDelay: $0[0] as! Double, secondsSinceRelease: $0[1] as? Double) })
            case "logout":
                let runs = a[1] as! Bool
                let timeout = a[2] as! Double
                let signal = simBindLogOut(postbox: account.postbox, network: account.network, runsSimBindDiagnostics: runs, diagnosticsTimeout: timeout, networkType: (a.count > 3 ? .never() : .single(.wifi)))
                let value = try host.first(signal)
                trace.append(value == nil ? "nil" : "loggedOut")
            case "removeAccount": account.network.closeForRemovedAccount(); try settle()
            default: throw CocoaError(.featureUnsupported)
            }
        }
        context = nil
    }
    return trace
}
#endif
