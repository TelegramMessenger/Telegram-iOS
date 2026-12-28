#if RUST_REFERENCE
import EncryptionProvider
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias SessionFields = [String: Any]

private func sessionRead<T>(_ value: Any?) throws -> T {
    guard let result = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return result
}

private func sessionData(_ value: Any?) throws -> Data {
    let bytes: [UInt8] = try sessionRead(value)
    return Data(bytes)
}

private func sessionInt(_ value: Any?) throws -> Int64 {
    let number: NSNumber = try sessionRead(value)
    return number.int64Value
}

private func sessionOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private final class SessionBignum: NSObject, MTBignum {
    var value: [UInt8] = []
}

private func sessionNormalized(_ bytes: [UInt8]) -> [UInt8] {
    Array(bytes.drop(while: { $0 == 0 }))
}

private final class SessionBignumContext: NSObject, MTBignumContext {
    let power: ([UInt8], [UInt8], [UInt8]) -> [UInt8]

    init(power: @escaping ([UInt8], [UInt8], [UInt8]) -> [UInt8]) {
        self.power = power
    }

    private func read(_ number: MTBignum) -> [UInt8] {
        (number as! SessionBignum).value
    }

    private func write(_ number: MTBignum, _ bytes: [UInt8]) {
        (number as! SessionBignum).value = sessionNormalized(bytes)
    }

    func create() -> MTBignum { SessionBignum() }
    func clone(_ other: MTBignum) -> MTBignum {
        let result = SessionBignum()
        result.value = self.read(other)
        return result
    }
    func setConstantTime(_ other: MTBignum) {}
    func assignWord(to bignum: MTBignum, value: UInt) {
        self.write(bignum, (0 ..< 8).reversed().map { UInt8(truncatingIfNeeded: value >> (UInt($0) * 8)) })
    }
    func assignHex(to bignum: MTBignum, value: String) { preconditionFailure("unused") }
    func assignBin(to bignum: MTBignum, value: Data) {
        (bignum as! SessionBignum).value = [UInt8](value)
    }
    func assignOne(to bignum: MTBignum) { self.write(bignum, [1]) }
    func assignZero(to bignum: MTBignum) { self.write(bignum, []) }
    func isOne(_ bignum: MTBignum) -> Bool { sessionNormalized(self.read(bignum)) == [1] }
    func isZero(_ bignum: MTBignum) -> Bool { sessionNormalized(self.read(bignum)).isEmpty }
    func getBin(_ bignum: MTBignum) -> Data { Data(self.read(bignum)) }
    func isPrime(_ bignum: MTBignum, numberOfChecks: Int32) -> Int32 { preconditionFailure("unused") }
    func compare(_ a: MTBignum, with b: MTBignum) -> Int32 {
        let lhs = sessionNormalized(self.read(a))
        let rhs = sessionNormalized(self.read(b))
        if lhs.count != rhs.count { return lhs.count < rhs.count ? -1 : 1 }
        if lhs == rhs { return 0 }
        return lhs.lexicographicallyPrecedes(rhs) ? -1 : 1
    }
    func modAdd(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modSub(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modMul(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modExp(into result: MTBignum, a: MTBignum, b: MTBignum, mod: MTBignum) -> Bool {
        (result as! SessionBignum).value = self.power(self.read(a), self.read(b), self.read(mod))
        return true
    }
    func add(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure("unused") }
    func sub(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        let lhs = sessionNormalized(self.read(a))
        let rhs = sessionNormalized(self.read(b))
        var output = lhs
        var borrow = 0
        for offset in 0 ..< output.count {
            var digit = Int(output[output.count - 1 - offset]) - borrow - (offset < rhs.count ? Int(rhs[rhs.count - 1 - offset]) : 0)
            borrow = digit < 0 ? 1 : 0
            if digit < 0 { digit += 256 }
            output[output.count - 1 - offset] = UInt8(digit)
        }
        self.write(result, output)
        return true
    }
    func mul(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool { preconditionFailure("unused") }
    func exp(into result: MTBignum, a: MTBignum, b: MTBignum) -> Bool {
        precondition(sessionNormalized(self.read(a)) == [2])
        let bits = sessionNormalized(self.read(b)).reduce(0) { $0 * 256 + Int($1) }
        var output = [UInt8](repeating: 0, count: bits / 8 + 1)
        output[0] = 1 << (bits % 8)
        self.write(result, output)
        return true
    }
    func modInverse(into result: MTBignum, a: MTBignum, mod: MTBignum) -> Bool { preconditionFailure("unused") }
    func modWord(_ a: MTBignum, mod: UInt) -> UInt {
        self.read(a).reduce(UInt(0)) { ($0 * 256 + UInt($1)) % mod }
    }
    func rightShift1Bit(_ result: MTBignum, a: MTBignum) -> Bool { preconditionFailure("unused") }
    func rsaGetE(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure("unused") }
    func rsaGetN(_ publicKey: MTRsaPublicKey) -> MTBignum { preconditionFailure("unused") }
}

private final class SessionCrypto: NSObject, EncryptionProvider {
    private let lock = NSLock()
    private var powers: [([UInt8], [UInt8])] = []
    private var prime: [UInt8] = []
    private var exponents: [[UInt8]] = []
    private var calls: [[Any]] = []

    func set(powers: [([UInt8], [UInt8])], prime: [UInt8]) {
        lock.lock()
        defer { lock.unlock() }
        self.powers = powers
        self.prime = prime
    }

    var log: [[Any]] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    private func power(_ base: [UInt8], _ exponent: [UInt8], _ modulus: [UInt8]) -> [UInt8] {
        lock.lock()
        defer { lock.unlock() }
        let exponentIndex: Int
        if let index = exponents.firstIndex(of: exponent) {
            exponentIndex = index
        } else {
            exponentIndex = exponents.count
            exponents.append(exponent)
        }
        let index = powers.firstIndex(where: { $0.0 == base })
        calls.append([sessionOptional(index), exponent.count, exponentIndex, modulus == prime])
        return index.map { powers[$0].1 } ?? []
    }

    func createBignumContext() -> MTBignumContext {
        SessionBignumContext(power: { [unowned self] in self.power($0, $1, $2) })
    }
    func rsaEncrypt(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func rsaEncryptPKCS1OAEP(withPublicKey publicKey: String, data: Data) -> Data? { nil }
    func parseRSAPublicKey(_ publicKey: String) -> MTRsaPublicKey { preconditionFailure("unused") }
    func macosRSAEncrypt(_ publicKey: String, data: Data) -> Data { data }
}

private final class SessionKeychain: NSObject, MTKeychain {
    private let lock = NSLock()
    private var values: [String: Any] = [:]

    func setObject(_ object: Any!, forKey aKey: String!, group: String!) {
        lock.lock()
        defer { lock.unlock() }
        values[group + "/" + aKey] = object
    }

    func dictionary(forKey aKey: String!, group: String!) -> [AnyHashable: Any]! {
        lock.lock()
        defer { lock.unlock() }
        return values[group + "/" + aKey] as? [AnyHashable: Any]
    }

    func number(forKey aKey: String!, group: String!) -> NSNumber! {
        lock.lock()
        defer { lock.unlock() }
        return values[group + "/" + aKey] as? NSNumber
    }

    func removeObject(forKey aKey: String!, group: String!) {
        lock.lock()
        defer { lock.unlock() }
        values.removeValue(forKey: group + "/" + aKey)
    }
}

private func sessionReason(_ reason: CallSessionTerminationReason) -> Any {
    switch reason {
    case let .ended(type):
        switch type {
        case .hungUp: return "hungUp"
        case .busy: return "busy"
        case .missed: return "missed"
        case let .switchedToConference(slug): return ["switched", slug]
        }
    case let .error(error):
        switch error {
        case .generic: return ["error", "generic"]
        case .privacyRestricted: return ["error", "privacy"]
        case let .notSupportedByPeer(isVideo): return ["error", "notSupported", isVideo] as [Any]
        case let .serverProvided(text): return ["error", "server", text]
        case .disconnected: return ["error", "disconnected"]
        }
    }
}

private func sessionConnection(_ connection: CallSessionConnection) -> [Any] {
    switch connection {
    case let .reflector(value):
        return ["reflector", value.id, value.ip, value.ipv6, value.isTcp, value.port, Array(value.peerTag)]
    case let .webRtcReflector(value):
        return ["webrtc", value.id, value.hasStun, value.hasTurn, value.ip, value.ipv6, value.port, value.username, value.password]
    }
}

private func sessionState(_ state: CallSessionState) -> [Any] {
    switch state {
    case .ringing:
        return ["ringing"]
    case .accepting:
        return ["accepting"]
    case let .requesting(ringing):
        return ["requesting", ringing]
    case let .active(id, key, keyVisualHash, connections, maxLayer, version, customParameters, allowsP2P, supportsConferenceCalls):
        return ["active", [id.id, id.accessHash], Array(key), Array(keyVisualHash),
            [sessionConnection(connections.primary)] + connections.alternatives.map(sessionConnection),
            maxLayer, version, sessionOptional(customParameters), allowsP2P, supportsConferenceCalls]
    case let .switchedToConference(slug):
        return ["switched", slug]
    case let .dropping(reason):
        return ["dropping", sessionReason(reason)]
    case let .terminated(id, reason, options):
        return ["terminated", sessionOptional(id.map { [$0.id, $0.accessHash] }), sessionReason(reason), options.rawValue]
    }
}

private func sessionValue(_ session: CallSession, names: [UUID: String]) -> SessionFields {
    ["id": names[session.id] ?? "?", "stable": sessionOptional(session.stableId), "outgoing": session.isOutgoing,
        "video": session.type == .video, "videoPossible": session.isVideoPossible, "state": sessionState(session.state)]
}

private func sessionRinging(_ states: [CallSessionRingingState], names: [UUID: String]) -> [SessionFields] {
    states.map { state -> SessionFields in
        ["id": names[state.id] ?? "?", "peer": state.peerId.toInt64(), "video": state.isVideo,
            "videoPossible": state.isVideoPossible,
            "source": sessionOptional(state.conferenceSource.map { [$0.peerId.toInt64(), Int64($0.id)] }),
            "others": state.otherParticipants.map { $0.id.toInt64() }]
    }.sorted(by: { ($0["id"] as! String) < ($1["id"] as! String) })
}

private func sessionReply(_ value: Any, holds: inout [String: DispatchGroup]) throws -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    if let fields = value as? SessionFields {
        if let tag = fields["hold"] as? String {
            let group = DispatchGroup()
            group.enter()
            holds[tag] = group
            if fields["value"] == nil {
                return try .gatedError(group, Int32(sessionInt(fields["code"])), sessionRead(fields["text"]))
            }
            return try .after(group, delay: .milliseconds(0), sessionData(fields["value"]))
        }
        return try .rpcError(Int32(sessionInt(fields["code"])), sessionRead(fields["text"]))
    }
    return try .value(sessionData(value))
}

private func sessionVersions(_ value: Any?) throws -> [CallSessionManagerImplementationVersion] {
    let rows: [[Any]] = try sessionRead(value)
    return try rows.map { try CallSessionManagerImplementationVersion(version: sessionRead($0[0]), supportsVideo: sessionRead($0[1])) }
}

private func sessionWait(_ host: OfflineAccountCase, _ condition: @escaping () -> Bool) throws {
    let signal = Signal<Never, NoError> { subscriber in
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5))
        timer.setEventHandler {
            if condition() { subscriber.putCompletion() }
        }
        timer.resume()
        return ActionDisposable { timer.cancel() }
    }
    _ = try host.terminal(signal)
}

private func sessionRPC(_ method: String?) -> String? {
    switch method {
    case "messages.getDhConfig", "phone.requestCall", "phone.confirmCall", "phone.discardCall", "help.getNearestDc": return method
    default: return nil
    }
}

private final class SessionEvents {
    private let lock = NSLock()
    private var rows: [[Any]] = []
    private let start = DispatchTime.now().uptimeNanoseconds

    @discardableResult func record(_ kind: String, _ fields: [Any] = []) -> Int {
        lock.lock()
        defer { lock.unlock() }
        let sequence = rows.count
        rows.append([sequence, (DispatchTime.now().uptimeNanoseconds - start) / 1_000, Thread.isMainThread, kind, fields])
        return sequence
    }

    var snapshot: [[Any]] {
        lock.lock()
        defer { lock.unlock() }
        return rows
    }

    func published(_ session: CallSession, watch: Int) -> Int {
        let state: String
        switch session.state {
        case .ringing: state = "ringing"
        case .accepting: state = "accepting"
        case let .requesting(ringing): state = ringing ? "requesting.ringing" : "requesting"
        case .active: state = "active"
        case .switchedToConference: state = "switched"
        case .dropping: state = "dropping"
        case .terminated: state = "terminated"
        }
        return record("watch.enter", [watch, state, session.stableId != nil])
    }

    func reportFailure() {
        if let data = try? JSONSerialization.data(withJSONObject: snapshot) {
            FileHandle.standardError.write(Data("CALL_ISOLATION ".utf8) + data + Data([10]))
        }
    }
}

private final class SessionRun {
    let host: OfflineAccountCase
    let account: Account
    let engine: ScriptedEngine
    let events: SessionEvents?
    let crypto = SessionCrypto()
    let network: Network
    var manager: CallSessionManager?
    var ids: [String: UUID] = [:]
    let namesBox = Atomic<[UUID: String]>(value: [:])
    var names: [UUID: String] { namesBox.with { $0 } }
    var holds: [String: DispatchGroup] = [:]
    let watches = Atomic<[String: [SessionFields]]>(value: [:])
    let ringing = Atomic<[[SessionFields]]>(value: [])
    let signals = Atomic<[String: [[[UInt8]]]]>(value: [:])
    let updates = Atomic<[[UInt8]]>(value: [])
    private let discardDelivered = DispatchSemaphore(value: 0)
    var listeners: [String: Disposable] = [:]
    var trace: [Any] = []

    init(input: SessionFields, account: Account, directory: String, host: OfflineAccountCase, events: SessionEvents?) throws {
        self.host = host
        self.account = account
        self.events = events
        self.engine = ScriptedEngine(observeRequest: events.map { events in
            { request in
                if let method = sessionRPC(request.shortMetadata.functionName) { events.record("rpc", [method]) }
            }
        })
        self.network = Network.makeForTesting(engine: engine, basePath: directory, encryptionProvider: crypto)
        self.network.context.keychain = SessionKeychain()
        let powers: [[Any]] = try sessionRead(input["powers"])
        let prime: [UInt8] = try sessionRead(input["prime"])
        crypto.set(powers: try powers.map { try (sessionRead($0[0]), sessionRead($0[1])) }, prime: prime)
        let replies: [String: [Any]] = try sessionRead(input["replies"])
        for (method, values) in replies {
            engine.enqueue(method, try values.map { try sessionReply($0, holds: &holds) })
        }
        let updates = self.updates
        let discardDelivered = self.discardDelivered
        let deliveryEngine = self.engine
        let pause = holds["discard"] != nil
        self.manager = try CallSessionManager(postbox: account.postbox, network: network, accountPeerId: account.peerId,
            maxLayer: Int32(sessionInt(input["maxLayer"])), versions: sessionVersions(input["versions"]), addUpdates: { value in
                let buffer = TelegramApi.Buffer()
                value.serialize(buffer, true)
                let bytes = [UInt8](buffer.makeData())
                _ = updates.modify { $0 + [bytes] }
                if pause {
                    deliveryEngine.afterDelivery { discardDelivered.signal() }
                }
            })
    }

    func register(_ name: String, _ id: UUID) {
        ids[name] = id
        _ = namesBox.modify { current in
            var current = current
            current[id] = name
            return current
        }
    }

    func id(_ action: SessionFields) throws -> UUID {
        let name: String = try sessionRead(action["id"])
        if let id = ids[name] { return id }
        let id = UUID()
        register(name, id)
        return id
    }

    func current(_ id: UUID) throws -> SessionFields {
        try sessionValue(host.first(manager!.callState(internalId: id)), names: names)
    }

    func flush() throws {
        _ = try host.first(manager!.ringingStates())
    }

    func drain() throws {
        for round in 0 ..< 5 {
            for probe in 0 ..< 2 {
                engine.enqueue("help.getNearestDc", [.error("PROBE")])
                events?.record("drain.rpc", [round, probe])
                _ = try host.terminal(network.request(Api.functions.help.getNearestDc()))
            }
            events?.record("drain.postbox", [round])
            _ = try host.first(account.postbox.transaction { _ in true })
            events?.record("drain.main", [round])
            _ = try host.first(Signal<Bool, NoError>.single(true) |> deliverOn(Queue.mainQueue()))
            events?.record("drain.manager", [round])
            if manager != nil { try flush() }
        }
    }

    func messageId(_ fields: SessionFields) throws -> MessageId {
        try MessageId(peerId: PeerId(sessionInt(fields["peer"])), namespace: Namespaces.Message.Cloud, id: Int32(sessionInt(fields["message"])))
    }

    func addMessage(_ action: SessionFields) throws {
        let id = try messageId(action)
        let kind: String = try sessionRead(action["kind"])
        var media: [Media] = []
        if kind == "conference" {
            let flags: Int = try sessionRead(action["flags"])
            let others: [NSNumber] = try sessionRead(action["others"])
            media = [TelegramMediaAction(action: .conferenceCall(TelegramMediaActionType.ConferenceCall(
                callId: try sessionInt(action["call"]), duration: (action["duration"] as? NSNumber)?.int32Value,
                flags: TelegramMediaActionType.ConferenceCall.Flags(rawValue: Int32(flags)),
                otherParticipants: others.map { PeerId($0.int64Value) })))]
        } else if kind == "pin" {
            media = [TelegramMediaAction(action: .pinnedMessageUpdated)]
        }
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
            timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
            authorId: id.peerId, text: "", attributes: [], media: media)
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            if transaction.getMessage(id) != nil {
                transaction.updateMessage(id, update: { _ in .update(message) })
            } else {
                _ = transaction.addMessages([message], location: .Random)
            }
            return true
        })
    }

    func perform(_ action: SessionFields, index: Int) throws {
        let manager = self.manager
        let op: String = try sessionRead(action["op"])
        let phase: String
        switch op {
        case "watch", "request", "watched", "await", "update", "requests", "drop", "release", "drain": phase = op
        default: phase = "other"
        }
        events?.record("action.begin", [index, phase])
        var completed = false
        defer { events?.record(completed ? "action.end" : "action.failed", [index, phase]) }
        switch op {
        case "name":
            let name: String = try sessionRead(action["id"])
            if action["stable"] != nil {
                register(name, try CallSessionManager.getStableIncomingUUID(stableId: sessionInt(action["stable"])))
            } else {
                register(name, try CallSessionManager.getStableIncomingUUID(peerId: sessionInt(action["peerKey"]), messageId: Int32(sessionInt(action["message"]))))
            }
        case "pauseDrop":
            let events = self.events
            let name: String = try sessionRead(action["id"])
            let tag: String = try sessionRead(action["tag"])
            guard let gate = holds.removeValue(forKey: tag) else { throw CocoaError(.coderInvalidValue) }
            let discardDelivered = self.discardDelivered
            let manager = self.manager!
            let released = Atomic(value: false)
            listeners["pause/" + name] = manager.callState(internalId: try id(action)).start(next: { [weak manager] session in
                if case .dropping = session.state, !released.swap(true) {
                    events?.record("pause.enter")
                    gate.leave()
                    let deadline = DispatchTime.now() + 20
                    guard discardDelivered.wait(timeout: deadline) == .success else { return XCTFail("discard reply was not delivered") }
                    events?.record("discard.delivered")
                    let checkpoint = DispatchSemaphore(value: 0)
                    let probe = manager?.ringingStates().start(next: { _ in checkpoint.signal() })
                    defer { probe?.dispose() }
                    guard checkpoint.wait(timeout: deadline) == .success else { return XCTFail("manager checkpoint timed out") }
                    events?.record("pause.exit")
                }
            })

            try flush()
        case "watch":
            let name: String = try sessionRead(action["id"])
            let id = try self.id(action)
            let watches = self.watches
            let names = self.namesBox
            let events = self.events
            listeners["watch/" + name] = manager!.callState(internalId: id).start(next: { session in
                let publication = events?.published(session, watch: index)
                let value = sessionValue(session, names: names.with { $0 })
                _ = watches.modify { current in
                    var current = current
                    current[name, default: []].append(value)
                    if let publication = publication {
                        events?.record("watch.append", [index, publication, current[name, default: []].count])
                    }
                    return current
                }
            })
            try flush()
        case "unwatch":
            let name: String = try sessionRead(action["id"])
            listeners.removeValue(forKey: "watch/" + name)?.dispose()
            try flush()
        case "watchRinging":
            let ringing = self.ringing
            let names = self.namesBox
            listeners["ringing"] = manager!.ringingStates().start(next: { states in
                let value = sessionRinging(states, names: names.with { $0 })
                _ = ringing.modify { $0 + [value] }
            })
            try flush()
        case "unwatchRinging":
            listeners.removeValue(forKey: "ringing")?.dispose()
            try flush()
        case "ringing":
            trace.append(try sessionRinging(host.first(manager!.ringingStates()), names: names))
        case "state":
            trace.append(try current(try self.id(action)))
        case "await":
            let id = try self.id(action)
            let kind: String = try sessionRead(action["kind"])
            let signal = manager!.callState(internalId: id) |> filter { sessionState($0.state)[0] as? String == kind }
            trace.append(try sessionValue(host.first(signal), names: names))
        case "watched":
            let name: String = try sessionRead(action["id"])
            let count = try Int(sessionInt(action["count"]))
            let watches = self.watches
            events?.record("wait.watch", [count, watches.with { $0[name]?.count ?? 0 }])
            try sessionWait(host) { watches.with { $0[name]?.count ?? 0 } >= count }
        case "reference":
            let parsed = Api.parse(TelegramApi.Buffer(data: try sessionData(action["call"])))
            let call = try XCTUnwrap(parsed as? Api.InputGroupCall)
            trace.append(sessionOptional(GroupCallReference(call).map { reference -> [Any] in
                let buffer = TelegramApi.Buffer()
                reference.apiInputGroupCall.serialize(buffer, true)
                return [reference.id, reference.accessHash, [UInt8](buffer.makeData())]
            }))
        case "reasons":
            let values: [CallSessionTerminationReason] = [.ended(.hungUp), .ended(.busy), .ended(.switchedToConference(slug: "a")),
                .ended(.switchedToConference(slug: "b")), .error(.generic), .error(.notSupportedByPeer(isVideo: true)),
                .error(.notSupportedByPeer(isVideo: false))]
            trace.append(values.map { lhs in values.map { lhs == $0 } })
            trace.append([CallTerminationOptions().rawValue, CallTerminationOptions.reportRating.rawValue, CallTerminationOptions.sendDebugLogs.rawValue])
        case "awaitRinging":
            let count = try Int(sessionInt(action["count"]))
            let signal = manager!.ringingStates() |> filter { $0.count == count }
            trace.append(try sessionRinging(host.first(signal), names: names))
        case "requests":
            let method: String = try sessionRead(action["method"])
            let count = try Int(sessionInt(action["count"]))
            let engine = self.engine
            if let events = events, let method = sessionRPC(method) {
                events.record("wait.rpc", [method, count, engine.payloads(method).count])
            }
            try sessionWait(host) { engine.payloads(method).count >= count }
        case "awaitUpdates":
            let count = try Int(sessionInt(action["count"]))
            let updates = self.updates
            try sessionWait(host) { updates.with { $0.count } >= count }
        case "request":
            let id = try self.id(action)
            let result = try host.first(manager!.request(peerId: PeerId(sessionInt(action["peer"])), isVideo: sessionRead(action["video"]),
                enableVideo: sessionRead(action["enableVideo"]), internalId: id))
            trace.append(names[result] ?? "?")
        case "update":
            let parsed = Api.parse(TelegramApi.Buffer(data: try sessionData(action["call"])))
            let call = try XCTUnwrap(parsed as? Api.PhoneCall)
            let names = self.names
            let events = self.events
            let signal = Signal<Any, NoError> { subscriber in
                manager!.updateSession(call, completion: { result in
                    events?.record("update.complete", [index])
                    let value: Any
                    if let result = result {
                        value = ["ringing": sessionRinging([result.0], names: names), "session": sessionValue(result.1, names: names)] as SessionFields
                    } else {
                        value = NSNull()
                    }
                    subscriber.putNext(value)
                    subscriber.putCompletion()
                })
                return EmptyDisposable
            }
            let result = try host.first(signal)
            if action["quiet"] as? Bool != true { trace.append(result) }
        case "accept":
            manager!.accept(internalId: try self.id(action))
            try flush()
        case "drop":
            let id = try self.id(action)
            let reason: String = try sessionRead(action["reason"])
            let reasons: [String: DropCallReason] = ["hangUp": .hangUp, "busy": .busy, "disconnect": .disconnect, "missed": .missed]
            manager!.drop(internalId: id, reason: try XCTUnwrap(reasons[reason]), debugLog: .single(nil))
            try flush()
        case "dropStable":
            let reason: String = try sessionRead(action["reason"])
            let reasons: [String: DropCallReason] = ["hangUp": .hangUp, "busy": .busy, "disconnect": .disconnect, "missed": .missed]
            manager!.drop(stableId: try sessionInt(action["stable"]), reason: try XCTUnwrap(reasons[reason]))
            try flush()
        case "dropAll":
            manager!.dropAll()
            try flush()
        case "signal":
            manager!.addCallSignalingData(id: try sessionInt(action["stable"]), data: try sessionData(action["data"]))
            try flush()
        case "receive":
            let tag: String = try sessionRead(action["tag"])
            let signals = self.signals
            listeners["receive/" + tag] = manager!.beginReceivingCallSignalingData(internalId: try self.id(action), { data in
                _ = signals.modify { current in
                    var current = current
                    current[tag, default: []].append(data.map { [UInt8]($0) })
                    return current
                }
            })
            try flush()
            try flush()
        case "stopReceive":
            let tag: String = try sessionRead(action["tag"])
            listeners.removeValue(forKey: "receive/" + tag)?.dispose()
            try flush()
        case "send":
            manager!.sendSignalingData(internalId: try self.id(action), data: try sessionData(action["data"]))
            try flush()
        case "conference":
            manager!.createConferenceIfNecessary(internalId: try self.id(action))
            try flush()
        case "callType":
            manager!.updateCallType(internalId: try self.id(action), type: (try sessionRead(action["video"]) as Bool) ? .video : .audio)
            try flush()
        case "versions":
            manager!.updateVersions(versions: try sessionVersions(action["versions"]))
            try flush()
        case "addMessage":
            try addMessage(action)
        case "invite":
            let rows: [SessionFields] = try sessionRead(action["messages"])
            let ids = try rows.map { row -> (id: MessageId, externalInfo: IncomingConferenceTermporaryExternalInfo?) in
                var external: IncomingConferenceTermporaryExternalInfo?
                if let call = row["external"] as? NSNumber {
                    external = try IncomingConferenceTermporaryExternalInfo(callId: call.int64Value, isVideo: sessionRead(row["video"]))
                }
                return (try messageId(row), external)
            }
            manager!.addConferenceInvitationMessages(ids: ids)
            try flush()
        case "decline":
            manager!.dropOutgoingConferenceRequest(messageId: try messageId(action))
            try flush()
        case "clock":
            let now = try sessionInt(action["now"])
            network.context.setGlobalTimeDifference(Double(now) + 0.05 - Date().timeIntervalSince1970)
        case "release":
            let tag: String = try sessionRead(action["tag"])
            holds.removeValue(forKey: tag)?.leave()
        case "drain":
            try drain()
        case "awaitNoRinging":
            let deadline = Date(timeIntervalSinceNow: 30)
            while try !host.first(manager!.ringingStates()).isEmpty {
                guard Date() < deadline else { throw CocoaError(.userCancelled) }
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            }
        case "settle":
            let done = XCTestExpectation(description: "settled")
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Int(try sessionInt(action["ms"])))) { done.fulfill() }
            host.wait(for: [done], timeout: 30)
            try flush()
        case "release_manager":
            for listener in listeners.values { listener.dispose() }
            listeners.removeAll()
            self.manager = nil
        default:
            throw CocoaError(.featureUnsupported)
        }
        completed = true
    }

    func result(methods: [String]) -> SessionFields {
        for listener in listeners.values { listener.dispose() }
        listeners.removeAll()
        for group in holds.values { group.leave() }
        holds.removeAll()
        return ["trace": trace, "watch": watches.with { $0 }, "ringing": ringing.with { $0 }, "signals": signals.with { $0 },
            "updates": updates.with { $0 }, "powers": crypto.log,
            "payloads": Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) }) })]
    }
}

func linkedCallSessionScenario(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let env = ProcessInfo.processInfo.environment
    let capture = input["callIsolation"] as? Bool == true ||
        (env["TELEGRAM_CORE_SUITE"] == "linked-calls_confirming" && env["TELEGRAM_CORE_CALL_ISOLATION"] == "1")
    let events = capture ? SessionEvents() : nil
    var result: SessionFields = [:]
    do {
        let caseOrdinal = (input["callIsolationCase"] as? Int).flatMap { (0 ..< 6).contains($0) ? [$0] : nil }
        events?.record("account.open", caseOrdinal ?? [])
        try host.withAccount { account, _ in
            events?.record("account.seed")
            let users: [NSNumber] = try sessionRead(input["users"])
            if !users.isEmpty { try host.seedUsers(users.map { $0.int64Value }, in: account) }
            let run = try SessionRun(input: input, account: account, directory: account.basePath, host: host, events: events)
            let actions: [SessionFields] = try sessionRead(input["actions"])
            for (index, action) in actions.enumerated() { try run.perform(action, index: index) }
            result = run.result(methods: try sessionRead(input["methods"]))
            events?.record("account.cleanup")
        }
    } catch {
        events?.reportFailure()
        throw error
    }
    if let events = events { result["callEvents"] = events.snapshot }
    return result
}

func observeLinkedCallsRinging(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    try linkedCallSessionScenario(input, host: host)
}
#endif
