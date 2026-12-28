#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SimBindRules
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private final class Z5sSimChecker: SimStatusChecking {
    private let lock = NSLock()
    private var replies: [SimCheckObservation] = []
    private var waiting: [(SimCheckObservation) -> Void] = []
    private(set) var calls = 0

    var isAvailable: Bool { return true }

    func answer() {
        lock.lock()
        let observation = SimCheckObservation(authorization: .authorized, authorizationBefore: .authorized, hint: .availableHigh, interactive: false, checkDate: 77)
        let pending = waiting
        waiting = []
        if pending.isEmpty { replies.append(observation) }
        lock.unlock()
        pending.forEach { $0(observation) }
    }

    func check(phoneNumber: String, interactive: Bool) -> Signal<SimCheckObservation, NoError> {
        return Signal { subscriber in
            self.lock.lock()
            self.calls += 1
            let finish: (SimCheckObservation) -> Void = { observation in
                subscriber.putNext(observation)
                subscriber.putCompletion()
            }
            if self.replies.isEmpty {
                self.waiting.append(finish)
                self.lock.unlock()
            } else {
                let observation = self.replies.removeFirst()
                self.lock.unlock()
                finish(observation)
            }
            return EmptyDisposable
        }
    }
}

private final class Z5sPostboxBox {
    var postbox: Postbox?
    weak var released: Postbox?
}

private func z5sSimFlow(_ flow: EngineSimBindFlowState) -> [Any] {
    switch flow {
    case .idle: return ["idle"]
    case .checking: return ["checking"]
    case .waitingForSms: return ["sms"]
    case .codeSent: return ["code"]
    case let .done(outcome): return ["done", String(describing: outcome)]
    case let .failed(failure): return ["failed", String(describing: failure)]
    }
}

private func z5sTemporaryPostbox(host: OfflineAccountCase, path: String) throws -> Z5sPostboxBox {
    let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: ValueBoxEncryptionParameters.Key(data: Data(count: 32))!, salt: ValueBoxEncryptionParameters.Salt(data: Data(count: 16))!)
    let box = Z5sPostboxBox()
    box.postbox = try host.first(openPostbox(basePath: path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: 7200, isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: false, removeDatabaseOnError: false)
    |> mapToSignal { result -> Signal<Postbox, NoError> in
        if case let .postbox(postbox) = result { return .single(postbox) }
        return .complete()
    })
    box.released = box.postbox
    return box
}

func observeLinkedZ5sSimReleased(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    let checker = Z5sSimChecker()
    setSimStatusChecker(checker)
    defer { setSimStatusChecker(nil) }
    let temporary = (ProcessInfo.processInfo.environment["TMPDIR"] ?? NSTemporaryDirectory()) + "/z5s-sim-\(UUID().uuidString)"
    defer { try? FileManager.default.removeItem(atPath: temporary) }

    try host.withAccount { account, engine in
        var context: SimBindStateContext?
        var queue: Queue!
        var flows: SimBindFlows?
        var reporter: SimBindReporter?
        var diagnostics: SimBindDiagnostics?
        var stored: Z5sPostboxBox?
        let pushes = Atomic<Int>(value: 0)
        defer {
            flows = nil
            reporter = nil
            diagnostics = nil
            context = nil
            stored?.postbox = nil
        }

        func settle() throws {
            for _ in 0 ..< 4 {
                queue?.sync {}
                _ = try host.first(account.postbox.transaction { _ in true })
                Thread.sleep(forTimeInterval: 0.02)
            }
            queue?.sync {}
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

        func progress() throws -> [Any] {
            return z5sSimFlow(try host.first(flows!.progress).flow)
        }

        for a in input["actions"] as! [[Any]] {
            switch a[0] as! String {
            case "phone":
                _ = try host.first(account.postbox.transaction { tx in
                    let user = TelegramUser(id: PeerId(1000), accessHash: .personal(2000), firstName: "Me", lastName: nil, username: nil, phone: "+919900000009", photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                    updatePeersCustom(transaction: tx, peers: [user], update: { _, updated in updated })
                })
            case "saveMainDevice":
                let state = SimBindState(bound: true, primary: true, weak: false, untilDate: nil, required: false, restricted: false, nextCheck: (a[1] as? NSNumber)?.int32Value)
                _ = try host.terminal(saveSimBindState(postbox: account.postbox, state: state, receivedAt: 5))
            case "lineage":
                let value = SavedSimBindLineage(lastSeq: nil, handledDueToken: nil, lastRoutineReportAt: (a[1] as! NSNumber).int32Value)
                _ = try host.terminal(updateSimBindLineage(postbox: account.postbox, { _ in value }))
            case "start":
                let value = SimBindStateContext(network: account.network, postbox: account.postbox, accountPeerId: PeerId(1000), applicationInForeground: .single(false), timings: SimBindTimings(outboundPoll: (a[1] as! NSNumber).doubleValue, nativeRecheckAfter: 100.0, pushWait: 5.0, freshStateMaxAge: 3600.0), now: { 1_000_000.0 })
                context = value
                queue = value.queueForTesting
                try settle()
                flows = value.flows
                reporter = value.reporter
            case "forgetServerTime":
                account.network.context.setGlobalTimeDifference(-Date().timeIntervalSince1970 - 1000.0)
            case "drop":
                weak var weakContext = context
                context = nil
                try wait { weakContext == nil }
            case "reply":
                engine.enqueue(a[1] as! String, (a[2] as! [Any]).map(reply))
            case "answerCheck":
                checker.answer()
                try settle()
            case "checks":
                try settle()
                trace.append(checker.calls)
            case "report":
                queue.sync { flows!.startReport(allow: false) }
            case "code":
                queue.sync { flows!.requestCode() }
            case "confirm":
                queue.sync { flows!.confirmCode("12345") }
            case "outbound":
                queue.sync { flows!.startOutbound() }
            case "composer":
                queue.sync { flows!.composerFinished(presentationId: (a[1] as! NSNumber).int64Value, sent: true) }
            case "awaitFlow":
                let name = a[1] as! String
                try wait { (try progress()[0] as! String) == name }
            case "progress":
                try settle()
                trace.append(try progress())
            case "requests":
                try settle()
                trace.append(engine.payloads(a[1] as! String).map { Array($0) })
            case "count":
                try settle()
                trace.append(engine.payloads(a[1] as! String).count)
            case "reporterForeground":
                queue.sync { reporter!.foreground() }
            case "reporterPush":
                queue.sync { reporter!.push(completion: { _ = pushes.modify { $0 + 1 } }) }
            case "pushes":
                try settle()
                trace.append(pushes.with { $0 })
            case "reportInFlight":
                try settle()
                queue.sync { trace.append(reporter!.reportInFlight) }
            case "releasedStoreFlows":
                let box = try z5sTemporaryPostbox(host: host, path: temporary)
                flows = SimBindFlows(queue: queue, context: context!, network: account.network, postbox: box.postbox!, accountPeerId: PeerId(1000), timings: SimBindTimings())
                box.postbox = nil
                stored = box
                trace.append(box.released == nil)
            case "releasedStoreReporter":
                let box = try z5sTemporaryPostbox(host: host, path: temporary)
                reporter = SimBindReporter(queue: queue, context: context!, network: account.network, postbox: box.postbox!, accountPeerId: PeerId(1000))
                box.postbox = nil
                stored = box
                trace.append(box.released == nil)
                queue.sync { reporter!.start() }
            case "releasedStoreDiagnostics":
                let box = try z5sTemporaryPostbox(host: host, path: temporary)
                let value = SimBindDiagnostics(queue: queue, context: context!, network: account.network, postbox: box.postbox!, applicationInForeground: .single(true), networkType: .single(.wifi))
                diagnostics = value
                box.postbox = nil
                stored = box
                trace.append(box.released == nil)
                queue.sync {
                    value.start()
                    value.record(.flowEnded)
                    value.promptShown()
                }
                try settle()
            case "diagnosticsAnsweredAfterStore":
                let box = try z5sTemporaryPostbox(host: host, path: temporary)
                stored = box
                _ = try host.first(box.postbox!.transaction { tx in
                    tx.setPreferencesEntry(key: PreferencesKeys.appConfiguration, value: PreferencesEntry(AppConfiguration(data: .dictionary(["sim_bind_diagnostics": .bool(true)]), hash: 0)))
                })
                let event = SimDiagnosticEvent(eventId: "00000000000000aa", trigger: .bind, network: .wifi, clientDate: 1_000_000)
                _ = try host.first(updateSimBindDiagnosticsQueue(postbox: box.postbox!, { _ in SimDiagnosticsQueue(events: [event]) }))
                let answer = reply(a[1])
                engine.route("account.reportSimBindDiagnostics", { _ in
                    box.postbox = nil
                    return answer
                })
                let value = SimBindDiagnostics(queue: queue, context: context!, network: account.network, postbox: box.postbox!, applicationInForeground: .single(true), networkType: .single(.wifi))
                diagnostics = value
                queue.sync { value.start() }
                try wait { engine.payloads("account.reportSimBindDiagnostics").count == 1 }
                try settle()
                try settle()
                queue.sync { trace.append([box.released == nil, engine.payloads("account.reportSimBindDiagnostics").count, context!.lastFreshState?.logDescription as Any? ?? NSNull()] as [Any]) }
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif
