#if RUST_REFERENCE
import Foundation
import NetworkPrimitives
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias EngineFields = [String: Any]

private func engineRead<T>(_ value: Any?) throws -> T {
    try XCTUnwrap(value as? T)
}

private func engineInt(_ value: Any?) throws -> Int64 {
    try XCTUnwrap(value as? NSNumber).int64Value
}

private func engineData(_ value: Any?) throws -> Data {
    let bytes: [UInt8] = try engineRead(value)
    return Data(bytes)
}

private func engineOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private final class EngineScenario {
    let host: OfflineAccountCase
    let account: Account
    let engine: TelegramEngine
    let network: ScriptedEngine
    var disposables: [Disposable] = []
    var events = Atomic<[Any]>(value: [])
    var ended = Atomic<Bool>(value: false)
    var dataSource: AudioBroadcastDataSource?
    var participants: GroupCallParticipantsContext.State?
    var participantsContext: GroupCallParticipantsContext?

    init(host: OfflineAccountCase, account: Account, network: ScriptedEngine) {
        self.host = host
        self.account = account
        self.engine = TelegramEngine(account: account)
        self.network = network
    }

    func start<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> Any) {
        let events = self.events
        let ended = self.ended
        disposables.append(signal.start(next: { next in
            let observed = value(next)
            _ = events.modify { $0 + [observed] }
        }, error: { error in
            let observed: Any
            if let error = error as? MTRpcError {
                observed = ["error", error.errorCode, error.errorDescription ?? ""] as [Any]
            } else {
                observed = ["error", String(describing: error)] as [Any]
            }
            _ = events.modify { $0 + [observed] }
            _ = ended.swap(true)
        }, completed: {
            _ = events.modify { $0 + ["completed"] }
            _ = ended.swap(true)
        }))
    }
}

private func engineDrain(_ host: OfflineAccountCase, account: Account, network: ScriptedEngine) throws {
    for _ in 0 ..< 5 {
        for _ in 0 ..< 2 {
            network.enqueue("help.getNearestDc", [.error("PROBE")])
            _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
        }
        _ = try host.first(account.stateManager.addCustomOperation(Signal<Bool, NoError>.single(true)))
        _ = try host.first(account.postbox.transaction { _ in true })
        let passed = XCTestExpectation(description: "Main queue passed")
        DispatchQueue.main.async { passed.fulfill() }
        host.wait(for: [passed], timeout: 30)
    }
}

private func engineWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 30)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}

private func engineCall(_ name: String, _ args: EngineFields, _ scenario: EngineScenario) throws {
    let calls = scenario.engine.calls
    let account = scenario.account
    let id = (args["id"] as? NSNumber)?.int64Value ?? 0
    let hash = (args["hash"] as? NSNumber)?.int64Value ?? 0
    let callId = CallId(id: id, accessHash: hash)
    let reference = InternalGroupCallReference.id(id: id, accessHash: hash)
    let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value((args["channel"] as? NSNumber)?.int64Value ?? 0))
    let user = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value((args["user"] as? NSNumber)?.int64Value ?? 0))
    let text = args["text"] as? String ?? ""
    let flag = args["flag"] as? Bool ?? false
    let number = (args["number"] as? NSNumber)?.int64Value ?? 0
    let kind: (Any) -> Any = { _ in "value" }
    switch name {
    case "voipModels":
        scenario.start(calls.getVoipModels(version: Int32(number))) { models in
            models.map { [$0.document.fileId.id, $0.version] as [Any] }
        }
    case "rate":
        scenario.start(calls.rateCall(callId: callId, starsCount: Int32(number), comment: text, userInitiated: flag), kind)
    case "debugLog":
        scenario.start(calls.saveCallDebugLog(callId: callId, log: String(repeating: text, count: Int(number)))) { result in
            switch result {
            case .done: return "done"
            case .sendFullLog: return "sendFullLog"
            }
        }
    case "completeLog":
        TempBox.initializeShared(basePath: account.basePath, processType: "linked-calls-engine", launchSpecificId: 1)
        var path = FileManager.default.temporaryDirectory.appendingPathComponent("calls-engine-log-\(UUID().uuidString)").path
        if flag {
            try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        } else {
            path += "-missing"
        }
        scenario.start(calls.saveCompleteCallDebugLog(callId: callId, logPath: path), kind)
    case "current":
        scenario.start(calls.getCurrentGroupCall(reference: reference, peerId: nil), kind)
    case "create":
        scenario.start(calls.createGroupCall(peerId: channel, title: text, scheduleDate: Int32(number), isExternalStream: flag), kind)
    case "startScheduled":
        scenario.start(calls.startScheduledGroupCall(peerId: channel, callId: id, accessHash: hash), kind)
    case "subscribe":
        scenario.start(calls.toggleScheduledGroupCallSubscription(peerId: channel, reference: reference, subscribe: flag), kind)
    case "joinAs":
        scenario.start(calls.updateGroupCallJoinAsPeer(peerId: channel, joinAs: user), kind)
    case "participants":
        scenario.start(calls.getGroupCallParticipants(reference: reference, offset: text, ssrcs: [UInt32(number)], limit: 30, sortAscending: flag)) { [weak scenario] state in
            scenario?.participants = state
            return ["state", state.participants.count, state.totalCount, state.version] as [Any]
        }
    case "context":
        let state = try XCTUnwrap(scenario.participants)
        let context = calls.groupCall(peerId: channel, myPeerId: account.peerId, id: id, reference: reference, state: state, previousServiceState: nil, e2eContext: nil)
        scenario.participantsContext = context
        scenario.start(context.state |> take(1)) { state in
            ["context", context.id, context.myPeerId.toInt64(), state.participants.count, state.version] as [Any]
        }
    case "join":
        scenario.start(calls.joinGroupCall(peerId: channel, joinAs: nil, callId: id, reference: reference, isStream: false, streamPeerId: nil, preferMuted: flag, joinPayload: text, peerAdminIds: .single([]), inviteHash: nil, generateE2E: nil), kind)
    case "screencast":
        scenario.start(calls.joinGroupCallAsScreencast(callId: id, accessHash: hash, joinPayload: text), kind)
    case "leaveScreencast":
        scenario.start(calls.leaveGroupCallAsScreencast(callId: id, accessHash: hash), kind)
    case "leave":
        scenario.start(calls.leaveGroupCall(callId: id, accessHash: hash, source: UInt32(number)), kind)
    case "stop":
        scenario.start(calls.stopGroupCall(peerId: channel, callId: id, accessHash: hash), kind)
    case "check":
        scenario.start(calls.checkGroupCall(callId: id, accessHash: hash, ssrcs: [UInt32(number)])) { ssrcs in ssrcs }
    case "invite":
        scenario.start(calls.inviteToGroupCall(callId: id, accessHash: hash, peerId: user), kind)
    case "links":
        scenario.start(calls.groupCallInviteLinks(reference: reference, isConference: flag)) { links in
            engineOptional(links.map { [$0.listenerLink, engineOptional($0.speakerLink)] as [Any] })
        }
    case "title":
        scenario.start(calls.editGroupCallTitle(callId: id, accessHash: hash, title: text), kind)
    case "createConference":
        scenario.start(calls.createConferenceCall(), kind)
    case "revoke":
        scenario.start(calls.revokeConferenceInviteLink(reference: reference, link: text), kind)
    case "poll":
        scenario.start(calls.pollConferenceCallBlockchain(reference: reference, subChainId: Int(number), offset: 3, limit: 9)) { result in
            engineOptional(result.map { [$0.blocks.map { [UInt8]($0) }, $0.nextOffset] as [Any] })
        }
    case "broadcast":
        scenario.start(calls.sendConferenceCallBroadcast(callId: id, accessHash: hash, block: Data(text.utf8)), kind)
    case "conferenceInvite":
        scenario.start(calls.inviteConferenceCallParticipant(reference: reference, peerId: user, isVideo: flag), kind)
    case "remove":
        scenario.start(calls.removeGroupCallBlockchainParticipants(callId: id, accessHash: hash, mode: .kick, participantIds: [number], block: Data(text.utf8))) { result in
            String(describing: result)
        }
    case "clearPeers":
        scenario.start(calls.clearCachedGroupCallDisplayAsAvailablePeers(peerId: channel), kind)
    case "peers":
        scenario.start(calls.cachedGroupCallDisplayAsAvailablePeers(peerId: channel)) { peers in
            peers.map { [$0.peer.id.toInt64(), engineOptional($0.subscribers)] as [Any] }
        }
    case "currentPeerCall":
        scenario.start(calls.updatedCurrentPeerGroupCall(peerId: channel)) { call in
            engineOptional(call.map { [$0.id, $0.accessHash, engineOptional($0.title)] as [Any] })
        }
    case "dataSource":
        scenario.start(calls.getAudioBroadcastDataSource(callId: id, accessHash: hash)) { [weak scenario] source in
            scenario?.dataSource = source
            return source != nil
        }
    case "audioPart", "videoPart":
        let source = try XCTUnwrap(scenario.dataSource)
        let signal = name == "audioPart"
            ? calls.getAudioBroadcastPart(dataSource: source, callId: id, accessHash: hash, timestampIdMilliseconds: number, durationMilliseconds: 1000)
            : calls.getVideoBroadcastPart(dataSource: source, callId: id, accessHash: hash, timestampIdMilliseconds: number, durationMilliseconds: 500, channelId: 2, quality: 1)
        scenario.start(signal) { result in
            if case let .data(data) = result.status {
                return [UInt8](data)
            }
            return String(describing: result.status)
        }
    case "streamState":
        let source = try XCTUnwrap(scenario.dataSource)
        scenario.start(calls.requestStreamState(dataSource: source, callId: id, accessHash: hash)) { state in
            engineOptional(state.map { $0.channels.map { [$0.id, $0.scale, $0.latestTimestamp] as [Any] } })
        }
    case "credentials":
        scenario.start(calls.getGroupCallStreamCredentials(peerId: channel, isLiveStream: flag, revokePreviousCredentials: flag)) { credentials in
            [credentials.url, credentials.streamKey]
        }
    case "serverTime":
        scenario.start(calls.serverTime()) { value in value }
    case "setSettings":
        calls.setGroupCallPersistentSettings(callId: id, value: CodableEntry(data: Data(text.utf8)))
        scenario.start(Signal<Bool, NoError>.single(true), kind)
    case "getSettings":
        scenario.start(calls.getGroupCallPersistentSettings(callId: id)) { entry in
            engineOptional(entry.map { String(decoding: $0.data, as: UTF8.self) })
        }
    case "voipConfigUpdates":
        scenario.start(managedVoipConfigurationUpdates(postbox: account.postbox, network: account.network), kind)
    case "settle":
        try engineDrain(scenario.host, account: account, network: scenario.network)
        scenario.start(Signal<Bool, NoError>.complete(), kind)
    case "voipConfig":
        scenario.start(account.postbox.transaction { transaction -> String? in
            currentVoipConfiguration(transaction: transaction).serializedData
        }) { data in engineOptional(data) }
    default:
        XCTFail(name)
    }
}

func observeLinkedCallsEngine(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        let users: [NSNumber] = input["users"] as? [NSNumber] ?? []
        try host.seedUsers(users.map { $0.int64Value }, in: account)
        let chats = try (input["chats"] as? [Any] ?? []).map { row -> Api.Chat in
            try XCTUnwrap(Api.parse(Buffer(data: try engineData(row))) as? Api.Chat)
        }
        let _: Bool = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: []))
            return true
        })
        let scenario = EngineScenario(host: host, account: account, network: network)
        defer {
            scenario.disposables.forEach { $0.dispose() }
        }
        let ops: [EngineFields] = try engineRead(input["ops"])
        var seen: [String: Int] = [:]
        for op in ops {
            let name: String = try engineRead(op["do"])
            let replies = op["replies"] as? [[Any]] ?? []
            for reply in replies {
                let method: String = try engineRead(reply[0])
                if let message = reply[1] as? String {
                    network.enqueue(method, [.error(message)])
                } else {
                    network.enqueue(method, [.value(try engineData(reply[1]))])
                }
            }
            let watched = op["watch"] as? [String] ?? []
            let wait = op["wait"] as? String
            scenario.events = Atomic<[Any]>(value: [])
            scenario.ended = Atomic<Bool>(value: false)
            try engineCall(name, op, scenario)
            if let wait {
                let count = (seen[wait] ?? 0) + Int((op["count"] as? NSNumber)?.int64Value ?? 1)
                engineWait { network.payloads(wait).count >= count }
            } else {
                let ended = scenario.ended
                engineWait { ended.with { $0 } }
            }
            var requests: [[Any]] = []
            for method in watched {
                let payloads = network.payloads(method)
                for payload in payloads.dropFirst(seen[method] ?? 0) {
                    requests.append([method, [UInt8](payload)])
                }
                seen[method] = payloads.count
            }
            trace.append([scenario.events.with { $0 }, requests] as [Any])
        }
    }
    return trace
}
#endif
