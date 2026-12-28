#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias Z3eRoomFields = [String: Any]

private final class Z3eRoomState: ConferenceCallE2EContextState {
    var ids: [Int64] = []
    var removeBlock: Data?
    var log: [[Any]] = []
    var onIds: (() -> Void)?

    func getEmojiState() -> Data? { nil }

    func getParticipantIds() -> [Int64] {
        let hook = self.onIds
        self.onIds = nil
        self.log.append(["ids"])
        hook?()
        return self.ids
    }

    func getParticipants() -> [ConferenceCallE2EContext.BlockchainParticipant] { [] }
    func getParticipantLatencies() -> [Int64: Double] { [:] }
    func applyBlock(block: Data) -> Bool { true }
    func applyBroadcastBlock(block: Data) {}

    func generateRemoveParticipantsBlock(participantIds: [Int64]) -> Data? {
        self.log.append(["remove", participantIds])
        return self.removeBlock
    }

    func takeOutgoingBroadcastBlocks() -> [Data] { [] }
    func encrypt(message: Data, channelId: Int32, plaintextPrefixLength: Int) -> Data? { nil }
    func decrypt(message: Data, userId: Int64) -> Data? { nil }
}

private func z3eRoomData(_ value: Any?) throws -> Data {
    let numbers = try XCTUnwrap(value as? [NSNumber])
    return Data(numbers.map(\.uint8Value))
}

private func z3eRoomSpin(_ host: OfflineAccountCase, milliseconds: Int) throws {
    let signal = Signal<Never, NoError> { subscriber in
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + .milliseconds(milliseconds))
        timer.setEventHandler { subscriber.putCompletion() }
        timer.resume()
        return ActionDisposable { timer.cancel() }
    }
    _ = try host.terminal(signal)
}

private func z3eRoomDrain(_ host: OfflineAccountCase, account: Account, engine: ScriptedEngine) throws {
    for _ in 0 ..< 5 {
        for _ in 0 ..< 2 {
            engine.enqueue("help.getNearestDc", [.error("PROBE")])
            _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
        }
        _ = try host.first(account.postbox.transaction { _ in true })
        let passed = XCTestExpectation(description: "Main queue passed")
        DispatchQueue.main.async { passed.fulfill() }
        host.wait(for: [passed], timeout: 30)
    }
}

func observeLinkedZ3eConference(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Z3eRoomFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers([42, 43], in: account)
        for (method, replies) in try XCTUnwrap(input["replies"] as? [String: [Any]]) {
            engine.enqueue(method, try replies.map { .value(try z3eRoomData($0)) })
        }
        let state = Z3eRoomState()
        let keyData = Data((0 ..< 32).map { UInt8($0) })
        let keyPair = TelegramKeyPair(id: 5, publicKey: try XCTUnwrap(TelegramPublicKey(data: keyData)))
        var context: ConferenceCallE2EContext? = ConferenceCallE2EContext(engine: TelegramEngine(account: account), callId: 900, accessHash: 901, userId: 1000, reference: .id(id: 900, accessHash: 901), keyPair: keyPair, initializeState: { _, _, _ in state })
        let holder = try XCTUnwrap(context).state.with { $0 }
        for action in try XCTUnwrap(input["actions"] as? [Z3eRoomFields]) {
            switch try XCTUnwrap(action["op"] as? String) {
            case "state":
                state.ids = try XCTUnwrap(action["ids"] as? [NSNumber]).map(\.int64Value)
                state.removeBlock = action["block"] is NSNull ? nil : try z3eRoomData(action["block"])
            case "syncOnNextIds":
                state.onIds = { [weak context] in
                    context?.synchronizeRemovedParticipants()
                }
            case "forgetOnNextIds":
                state.onIds = { [weak holder] in
                    holder?.state = nil
                }
            case "begin":
                context?.begin(initialState: JoinGroupCallResult.E2EState(subChain0: (offset: 1, blocks: [Data([20])]), subChain1: (offset: 0, blocks: [])))
            case "sync":
                context?.synchronizeRemovedParticipants()
            case "kick":
                context?.kickPeer(id: PeerId(try XCTUnwrap(action["id"] as? NSNumber).int64Value))
            case "drop":
                context = nil
            case "requests":
                let method = try XCTUnwrap(action["method"] as? String)
                let count = try XCTUnwrap(action["count"] as? NSNumber).intValue
                let deadline = Date(timeIntervalSinceNow: 30)
                while engine.payloads(method).count < count && Date() < deadline {
                    RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
                }
            case "drain":
                try z3eRoomDrain(host, account: account, engine: engine)
            case "settle":
                try z3eRoomSpin(host, milliseconds: try XCTUnwrap(action["ms"] as? NSNumber).intValue)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        try z3eRoomDrain(host, account: account, engine: engine)
        var payloads: Z3eRoomFields = [:]
        for method in try XCTUnwrap(input["methods"] as? [String]) {
            payloads[method] = engine.payloads(method).map { [UInt8]($0) }
        }
        output = ["log": state.log, "payloads": payloads]
        context = nil
    }
    return output
}
#endif
