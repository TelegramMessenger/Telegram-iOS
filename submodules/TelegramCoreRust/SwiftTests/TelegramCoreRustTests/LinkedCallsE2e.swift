#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias E2EFields = [String: Any]

private let e2eSilence: DispatchGroup = {
    let group = DispatchGroup()
    group.enter()
    return group
}()

private func e2eRead<T>(_ value: Any?) throws -> T {
    try XCTUnwrap(value as? T)
}

private func e2eInt(_ value: Any?) throws -> Int64 {
    try XCTUnwrap(value as? NSNumber).int64Value
}

private func e2eData(_ value: Any?) throws -> Data {
    let bytes: [UInt8] = try e2eRead(value)
    return Data(bytes)
}

private func e2eBlocks(_ value: Any?) throws -> [Data] {
    let rows: [Any] = try e2eRead(value)
    return try rows.map(e2eData)
}

private final class E2EScript {
    var values: E2EFields = [:]
    var log: [[Any]] = []
    var outgoing: [Data] = []

    func record(_ entry: [Any]) {
        log.append(entry)
    }
}

private final class E2EState: ConferenceCallE2EContextState {
    private let script: E2EScript

    init(script: E2EScript) {
        self.script = script
    }

    private func list(_ key: String) -> [Any] {
        script.values[key] as? [Any] ?? []
    }

    func getEmojiState() -> Data? {
        (script.values["emoji"] as? [UInt8]).map { Data($0) }
    }

    func getParticipantIds() -> [Int64] {
        list("ids").compactMap { ($0 as? NSNumber)?.int64Value }
    }

    func getParticipants() -> [ConferenceCallE2EContext.BlockchainParticipant] {
        list("participants").compactMap { row in
            guard let row = row as? [Any], let id = row[0] as? NSNumber, let internalId = row[1] as? String else { return nil }
            return ConferenceCallE2EContext.BlockchainParticipant(userId: id.int64Value, internalId: internalId)
        }
    }

    func getParticipantLatencies() -> [Int64: Double] {
        [:]
    }

    func applyBlock(block: Data) -> Bool {
        script.record(["apply", [UInt8](block)])
        return !list("rejectApply").contains(where: { ($0 as? [UInt8]) == [UInt8](block) })
    }

    func applyBroadcastBlock(block: Data) {
        script.record(["broadcast", [UInt8](block)])
    }

    func generateRemoveParticipantsBlock(participantIds: [Int64]) -> Data? {
        script.record(["remove", participantIds])
        return (script.values["removeBlock"] as? [UInt8]).map { Data($0) }
    }

    func takeOutgoingBroadcastBlocks() -> [Data] {
        let blocks = script.outgoing
        script.outgoing = []
        return blocks
    }

    func encrypt(message: Data, channelId: Int32, plaintextPrefixLength: Int) -> Data? {
        nil
    }

    func decrypt(message: Data, userId: Int64) -> Data? {
        nil
    }
}

private func e2eReply(_ value: Any, holds: inout [String: DispatchGroup]) throws -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    if let fields = value as? E2EFields {
        let tag: String = try e2eRead(fields["hold"])
        let group = DispatchGroup()
        group.enter()
        holds[tag] = group
        return try .after(group, delay: .milliseconds(0), e2eData(fields["value"]))
    }
    return try .value(e2eData(value))
}

private func e2eSpin(_ host: OfflineAccountCase, milliseconds: Int) throws {
    let signal = Signal<Never, NoError> { subscriber in
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(milliseconds))
        timer.setEventHandler { subscriber.putCompletion() }
        timer.resume()
        return ActionDisposable { timer.cancel() }
    }
    _ = try host.terminal(signal)
}

private func e2eMain(_ host: OfflineAccountCase) {
    let passed = XCTestExpectation(description: "Main queue passed")
    DispatchQueue.main.async { passed.fulfill() }
    host.wait(for: [passed], timeout: 30)
}

private func e2eDrain(_ host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws {
    for _ in 0 ..< 5 {
        for _ in 0 ..< 2 {
            engine.enqueue("help.getNearestDc", [.error("PROBE")])
            _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
        }
        _ = try host.first(account.postbox.transaction { _ in true })
        e2eMain(host)
    }
}

private func e2eWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 30)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}

private func e2eChain(_ value: Any?) throws -> (offset: Int, blocks: [Data]) {
    let row: [Any] = try e2eRead(value)
    return try (Int(e2eInt(row[0])), e2eBlocks(row[1]))
}

func observeLinkedCallsE2e(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: E2EFields = [:]
    try host.withAccount { account, engine in
        let users: [NSNumber] = try e2eRead(input["users"])
        try host.seedUsers(users.map { $0.int64Value }, in: account)
        var holds: [String: DispatchGroup] = [:]
        let replies: [String: [Any]] = try e2eRead(input["replies"])
        for (method, values) in replies {
            engine.enqueue(method, try values.map { try e2eReply($0, holds: &holds) })
        }
        let chainRows: [[Any]] = try e2eRead(input["chains"])
        let lock = NSLock()
        var chains = try chainRows.map { try $0.map { try e2eReply($0, holds: &holds) } }
        engine.route("phone.getGroupCallChainBlocks") { payload in
            let subChain = Int([UInt8](payload)[24])
            lock.lock()
            defer { lock.unlock() }
            guard subChain < chains.count, !chains[subChain].isEmpty else {
                return .after(e2eSilence, delay: .milliseconds(0), Data())
            }
            return chains[subChain].removeFirst()
        }
        let script = E2EScript()
        let reference = InternalGroupCallReference.id(id: 900, accessHash: 901)
        let keyData = Data((0 ..< 32).map { UInt8($0) })
        let keyPair = TelegramKeyPair(id: 5, publicKey: try XCTUnwrap(TelegramPublicKey(data: keyData)))
        var context: ConferenceCallE2EContext? = ConferenceCallE2EContext(engine: TelegramEngine(account: account), callId: 900, accessHash: 901, userId: 1000, reference: reference, keyPair: keyPair, initializeState: { keyPair, userId, block in
            script.record(["init", userId, [UInt8](block), [UInt8](keyPair.publicKey.data)])
            if (script.values["rejectInit"] as? [Any] ?? []).contains(where: { ($0 as? [UInt8]) == [UInt8](block) }) {
                return nil
            }
            return E2EState(script: script)
        })
        var hashes: [Any] = []
        var participants: [Any] = []
        var failed: [Bool] = []
        var listeners: [Disposable] = []
        listeners.append(context!.e2eEncryptionKeyHash.start(next: { value in
            hashes.append(value.map { [UInt8]($0) as Any } ?? NSNull())
        }))
        listeners.append(context!.blockchainParticipants.start(next: { value in
            participants.append(value.map { [$0.userId, $0.internalId] as [Any] })
        }))
        listeners.append(context!.isFailed.start(next: { value in
            failed.append(value)
        }))
        defer { listeners.forEach { $0.dispose() } }

        let actions: [E2EFields] = try e2eRead(input["actions"])
        for action in actions {
            let op: String = try e2eRead(action["op"])
            switch op {
            case "script":
                let values: E2EFields = try e2eRead(action["values"])
                script.values.merge(values) { _, new in new }
                if let outgoing = values["outgoing"] {
                    script.outgoing = try e2eBlocks(outgoing)
                }
            case "begin":
                var initial: JoinGroupCallResult.E2EState?
                if let chains = action["chains"] as? [Any] {
                    initial = try JoinGroupCallResult.E2EState(subChain0: e2eChain(chains[0]), subChain1: e2eChain(chains[1]))
                }
                context?.begin(initialState: initial)
            case "update":
                context?.addChainBlocksUpdate(subChainId: Int(try e2eInt(action["sub"])), blocks: try e2eBlocks(action["blocks"]), nextOffset: Int(try e2eInt(action["next"])))
            case "sync":
                for _ in 0 ..< ((action["times"] as? NSNumber)?.intValue ?? 1) {
                    context?.synchronizeRemovedParticipants()
                }
            case "kick":
                context?.kickPeer(id: PeerId(try e2eInt(action["id"])))
            case "release":
                let tag: String = try e2eRead(action["tag"])
                try XCTUnwrap(holds.removeValue(forKey: tag)).leave()
            case "drop":
                context = nil
            case "drain":
                try e2eDrain(host, account: account, engine: engine)
            case "settle":
                try e2eSpin(host, milliseconds: Int(try e2eInt(action["ms"])))
            case "log":
                let count = Int(try e2eInt(action["count"]))
                e2eWait { script.log.count >= count }
            case "requests":
                let method: String = try e2eRead(action["method"])
                let count = Int(try e2eInt(action["count"]))
                e2eWait { engine.payloads(method).count >= count }
            default:
                XCTFail("Unknown operation \(op)")
            }
            e2eMain(host)
        }
        try e2eDrain(host, account: account, engine: engine)
        let methods: [String] = try e2eRead(input["methods"])
        var payloads: E2EFields = [:]
        for method in methods {
            payloads[method] = engine.payloads(method).map { [UInt8]($0) }
        }
        output = ["log": script.log, "hashes": hashes, "participants": participants, "failed": failed, "payloads": payloads]
        context = nil
        e2eMain(host)
    }
    return output
}
#endif
