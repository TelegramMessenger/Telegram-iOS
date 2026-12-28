#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias RosterFields = [String: Any]
private typealias Roster = GroupCallParticipantsContext
private typealias RosterMember = GroupCallParticipantsContext.Participant

private func rosterRead<T>(_ value: Any?) throws -> T {
    try XCTUnwrap(value as? T)
}

private func rosterInt(_ value: Any?) throws -> Int64 {
    try XCTUnwrap(value as? NSNumber).int64Value
}

private func rosterData(_ value: Any?) throws -> Data {
    let bytes: [UInt8] = try rosterRead(value)
    return Data(bytes)
}

private func rosterOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private final class RosterChain: ConferenceCallE2EContextState {
    let participants = Atomic<[ConferenceCallE2EContext.BlockchainParticipant]>(value: [])
    let rejected = Atomic<Bool>(value: false)

    func getEmojiState() -> Data? { nil }
    func getParticipantIds() -> [Int64] { participants.with { $0.map { $0.userId } } }
    func getParticipants() -> [ConferenceCallE2EContext.BlockchainParticipant] { participants.with { $0 } }
    func getParticipantLatencies() -> [Int64: Double] { [:] }
    func applyBlock(block: Data) -> Bool { !rejected.with { $0 } }
    func applyBroadcastBlock(block: Data) {}
    func generateRemoveParticipantsBlock(participantIds: [Int64]) -> Data? { nil }
    func takeOutgoingBroadcastBlocks() -> [Data] { [] }
    func encrypt(message: Data, channelId: Int32, plaintextPrefixLength: Int) -> Data? { nil }
    func decrypt(message: Data, userId: Int64) -> Data? { nil }
}

private func rosterChainRows(_ value: Any?) throws -> [ConferenceCallE2EContext.BlockchainParticipant] {
    let rows: [[Any]] = try rosterRead(value)
    return try rows.map { row in
        try ConferenceCallE2EContext.BlockchainParticipant(userId: rosterInt(row[0]), internalId: rosterRead(row[1]))
    }
}

private func rosterMember(_ fields: RosterFields, host: OfflineAccountCase) throws -> RosterMember {
    let id: RosterMember.Id
    var peer: EnginePeer?
    if let local = fields["chain"] as? String {
        id = .blockchain(local)
    } else {
        let value = try rosterInt(fields["peer"])
        id = .peer(PeerId(value))
        if fields["anonymous"] == nil {
            peer = EnginePeer(host.fixtureUser(value))
        }
    }
    let video = (fields["video"] as? String).map {
        RosterMember.VideoDescription(endpointId: $0, ssrcGroups: [], audioSsrc: nil, isPaused: false)
    }
    let screen = (fields["screen"] as? String).map {
        RosterMember.VideoDescription(endpointId: $0, ssrcGroups: [], audioSsrc: nil, isPaused: false)
    }
    let mute = (fields["mute"] as? [Bool]).map { RosterMember.MuteState(canUnmute: $0[0], mutedByYou: $0[1]) }
    return RosterMember(id: id, peer: peer, ssrc: (fields["ssrc"] as? NSNumber)?.uint32Value, videoDescription: video, presentationDescription: screen, joinTimestamp: (fields["join"] as? NSNumber)?.int32Value ?? 0, raiseHandRating: (fields["rating"] as? NSNumber)?.int64Value, hasRaiseHand: fields["hand"] as? Bool ?? false, activityTimestamp: (fields["activity"] as? String == "now") ? Date().timeIntervalSince1970 : (fields["activity"] as? NSNumber)?.doubleValue, activityRank: (fields["rank"] as? NSNumber)?.intValue, muteState: mute, volume: (fields["volume"] as? NSNumber)?.int32Value, about: fields["about"] as? String, joinedVideo: fields["joinedVideo"] as? Bool ?? false, paidStarsTotal: (fields["stars"] as? NSNumber)?.int64Value)
}

private func rosterId(_ id: RosterMember.Id) -> Any {
    switch id {
    case let .peer(peerId): return peerId.toInt64()
    case let .blockchain(value): return value
    }
}

private func rosterMemberValue(_ member: RosterMember) -> [Any] {
    let activity: Any = member.activityTimestamp.map { value -> Any in
        abs(Date().timeIntervalSince1970 - value) < 30.0 ? "now" as Any : value as Any
    } ?? NSNull()
    return [rosterId(member.id), member.joinTimestamp, activity, rosterOptional(member.activityRank), member.hasRaiseHand,
        rosterOptional(member.raiseHandRating), rosterOptional(member.muteState.map { [$0.canUnmute, $0.mutedByYou] }),
        rosterOptional(member.ssrc), rosterOptional(member.volume)]
}

private func rosterState(_ fields: RosterFields, host: OfflineAccountCase) throws -> Roster.State {
    let rows: [RosterFields] = fields["participants"] as? [RosterFields] ?? []
    let participants = try rows.map { try rosterMember($0, host: host) }
    let admins = (fields["admins"] as? [NSNumber] ?? []).map { PeerId($0.int64Value) }
    return Roster.State(participants: participants, nextParticipantsFetchOffset: nil, adminIds: Set(admins),
        isCreator: fields["creator"] as? Bool ?? false,
        defaultParticipantsAreMuted: Roster.State.DefaultParticipantsAreMuted(isMuted: false, canChange: true),
        messagesAreEnabled: Roster.State.MessagesAreEnabled(isEnabled: true, canChange: true, sendPaidMessagesStars: nil),
        sortAscending: fields["ascending"] as? Bool ?? true, recordingStartTimestamp: nil, title: nil, scheduleTimestamp: nil,
        subscribedToScheduled: false, totalCount: (fields["count"] as? NSNumber)?.intValue ?? participants.count,
        isVideoEnabled: false, unmutedVideoLimit: 0, isStream: false, sendPaidMessagesStars: nil, defaultSendAs: nil,
        version: (fields["version"] as? NSNumber)?.int32Value ?? 1)
}

private func rosterStateValue(_ state: Roster.State) -> RosterFields {
    ["participants": state.participants.map(rosterMemberValue), "count": state.totalCount, "version": state.version,
        "admins": state.adminIds.map { $0.toInt64() }.sorted(),
        "muted": state.defaultParticipantsAreMuted.isMuted,
        "messages": [state.messagesAreEnabled.isEnabled, rosterOptional(state.messagesAreEnabled.sendPaidMessagesStars)] as [Any]]
}

private func rosterWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 30)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}

private func rosterDrain(_ host: OfflineAccountCase, account: Account, network: ScriptedEngine, peer: PeerId?) throws {
    for _ in 0 ..< 5 {
        for _ in 0 ..< 2 {
            network.enqueue("help.getNearestDc", [.error("PROBE")])
            _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
        }
        _ = try host.first(account.stateManager.addCustomOperation(Signal<Bool, NoError>.single(true)))
        if let peer {
            _ = try host.first(account.peerInputActivities(peerId: PeerActivitySpace(peerId: peer, category: .voiceChat)))
        }
        _ = try host.first(account.postbox.transaction { _ in true })
        let passed = XCTestExpectation(description: "Main queue passed")
        DispatchQueue.main.async { passed.fulfill() }
        host.wait(for: [passed], timeout: 30)
    }
}

private func rosterPure(_ op: [Any], host: OfflineAccountCase) throws -> Any {
    let name: String = try rosterRead(op[0])
    switch name {
    case "sort":
        let rows: [RosterFields] = try rosterRead(op[1])
        let ascending: Bool = try rosterRead(op[2])
        let members = try rows.map { try rosterMember($0, host: host) }
        return members.sorted(by: { RosterMember.compare(lhs: $0, rhs: $1, sortAscending: ascending) }).map { rosterId($0.id) }
    case "order":
        let rows: [RosterFields] = try rosterRead(op[1])
        let ids = try rows.map { try rosterMember($0, host: host).id }
        return ids.map { left in ids.map { left < $0 } }
    case "describe":
        let rows: [RosterFields] = try rosterRead(op[1])
        return try rows.map { row -> [String] in
            let member = try rosterMember(row, host: host)
            return [member.id.description, member.description]
        }
    case "equal":
        let rows: [[RosterFields]] = try rosterRead(op[1])
        return try rows.map { pair in
            try rosterMember(pair[0], host: host) == rosterMember(pair[1], host: host)
        }
    case "merge":
        var state = try rosterState(try rosterRead(op[1]), host: host)
        let other = try rosterState(try rosterRead(op[2]), host: host)
        let mine = (op[3] as? NSNumber).map { PeerId($0.int64Value) }
        let previous = (op[4] as? NSNumber).map { PeerId($0.int64Value) }
        state.mergeActivity(from: other, myPeerId: mine, previousMyPeerId: previous, mergeActivityTimestamps: try rosterRead(op[5]))
        return state.participants.map(rosterMemberValue)
    default:
        XCTFail(name)
        return NSNull()
    }
}

private func rosterScenario(_ input: RosterFields, host: OfflineAccountCase, account: Account, network: ScriptedEngine) throws -> [Any] {
    let users: [NSNumber] = input["users"] as? [NSNumber] ?? []
    if !users.isEmpty {
        try host.seedUsers(users.map { $0.int64Value }, in: account)
    }
    let chats = try (input["chats"] as? [Any] ?? []).map { row -> Api.Chat in
        try XCTUnwrap(Api.parse(Buffer(data: try rosterData(row))) as? Api.Chat)
    }
    let _: Bool = try host.first(account.postbox.transaction { transaction -> Bool in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 0), invalidatedChannels: []))
        updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: []))
        return true
    })
    var holds: [String: DispatchGroup] = [:]
    let replies = input["replies"] as? [String: [Any]] ?? [:]
    for (method, values) in replies {
        network.enqueue(method, try values.map { value in
            if let error = value as? String {
                return .error(error)
            }
            if let fields = value as? RosterFields {
                let group = DispatchGroup()
                group.enter()
                holds[try rosterRead(fields["hold"])] = group
                return .after(group, delay: .milliseconds(0), try rosterData(fields["value"]))
            }
            return .value(try rosterData(value))
        })
    }

    let chain = RosterChain()
    var encryption: ConferenceCallE2EContext?
    if let fields = input["chain"] as? RosterFields {
        _ = chain.participants.swap(try rosterChainRows(fields["participants"]))
        let keyData = Data((0 ..< 32).map { UInt8($0) })
        let keyPair = TelegramKeyPair(id: 5, publicKey: try XCTUnwrap(TelegramPublicKey(data: keyData)))
        let context = ConferenceCallE2EContext(engine: TelegramEngine(account: account), callId: 900, accessHash: 901, userId: 1000, reference: .id(id: 900, accessHash: 901), keyPair: keyPair, initializeState: { _, _, _ in chain })
        context.begin(initialState: JoinGroupCallResult.E2EState(subChain0: (offset: 1, blocks: [Data([1])]), subChain1: (offset: 0, blocks: [])))
        encryption = context
    }

    let myPeer = (input["myPeer"] as? NSNumber)?.int64Value ?? account.peerId.toInt64()
    let context = Roster(account: account, peerId: (input["peer"] as? NSNumber).map { PeerId($0.int64Value) }, myPeerId: PeerId(myPeer), id: 900, reference: .id(id: 900, accessHash: 901), state: try rosterState(input["state"] as? RosterFields ?? [:], host: host), previousServiceState: nil, e2eContext: encryption)
    let states = Atomic<Roster.State?>(value: nil)
    let speakers = Atomic<[Int64]>(value: [])
    let events = Atomic<[[Any]]>(value: [])
    let failed = Atomic<Bool>(value: false)
    let listeners = DisposableSet()
    listeners.add(context.state.start(next: { state in
        _ = states.swap(state)
    }))
    listeners.add(context.activeSpeakers.start(next: { value in
        _ = speakers.swap(value.map { $0.toInt64() }.sorted())
    }))
    listeners.add(context.memberEvents.start(next: { event in
        _ = events.modify { $0 + [[event.peerId.toInt64(), event.joined, event.canUnmute]] }
    }))
    listeners.add(context.isFailedEvent.start(next: { value in
        _ = failed.swap(value)
    }))
    defer {
        listeners.dispose()
        withExtendedLifetime((context, encryption)) {}
    }

    var trace: [Any] = []
    let activityPeer = (input["peer"] as? NSNumber).map { PeerId($0.int64Value) }
    func drain() throws {
        try rosterDrain(host, account: account, network: network, peer: activityPeer)
    }
    let ops: [[Any]] = try rosterRead(input["ops"])
    for op in ops {
        let name: String = try rosterRead(op[0])
        func peer(_ index: Int) throws -> PeerId {
            PeerId(try rosterInt(op[index]))
        }
        switch name {
        case "push", "pushNow":
            let rows: [Any] = try rosterRead(op[1])
            let updates = try rows.map { row -> Api.Update in
                try XCTUnwrap(Api.parse(Buffer(data: try rosterData(row))) as? Api.Update)
            }
            let date: Int32 = name == "pushNow" ? Int32(Date().timeIntervalSince1970 + account.network.globalTimeDifference) : 100
            account.stateManager.addUpdateGroups(groupUpdates(updates, users: [], chats: [], date: date, seqRange: nil))
            try drain()
        case "add":
            let rows: [Any] = try rosterRead(op[1])
            for row in rows {
                let parsed = try XCTUnwrap(Api.parse(Buffer(data: try rosterData(row))) as? Api.Update)
                guard case let .updateGroupCallParticipants(data) = parsed else {
                    XCTFail("participants")
                    continue
                }
                context.addUpdates(updates: [.state(update: Roster.Update.StateUpdate(participants: data.participants, version: data.version))])
            }
            try drain()
        case "ensure":
            let ssrcs: [NSNumber] = try rosterRead(op[1])
            context.ensureHaveParticipants(ssrcs: Set(ssrcs.map { $0.uint32Value }))
            try drain()
        case "release":
            holds.removeValue(forKey: try rosterRead(op[1]))?.leave()
            try drain()
        case "speaking":
            let rows: [[NSNumber]] = try rosterRead(op[1])
            context.reportSpeakingParticipants(ids: Dictionary(uniqueKeysWithValues: rows.map { (PeerId($0[0].int64Value), $0[1].uint32Value) }))
            try drain()
        case "mute":
            let mute = (op[2] as? [Bool]).map { RosterMember.MuteState(canUnmute: $0[0], mutedByYou: $0[1]) }
            context.updateMuteState(peerId: try peer(1), muteState: mute, volume: (op[3] as? NSNumber)?.int32Value, raiseHand: op[4] as? Bool)
            try drain()
        case "video":
            context.updateVideoState(peerId: try peer(1), isVideoMuted: op[2] as? Bool, isVideoPaused: op[3] as? Bool, isPresentationPaused: op[4] as? Bool)
            try drain()
        case "defaultMute":
            context.updateDefaultParticipantsAreMuted(isMuted: try rosterRead(op[1]))
            try drain()
        case "messages":
            context.updateMessagesEnabled(isEnabled: try rosterRead(op[1]), sendPaidMessageStars: (op[2] as? NSNumber)?.int64Value)
            try drain()
        case "removeLocal":
            context.removeLocalPeerId()
            try drain()
        case "participants":
            _ = chain.participants.swap(try rosterChainRows(op[1]))
        case "blocks":
            let rows: [Any] = try rosterRead(op[1])
            encryption?.addChainBlocksUpdate(subChainId: 0, blocks: try rows.map(rosterData), nextOffset: Int(try rosterInt(op[2])))
            try drain()
        case "reject":
            _ = chain.rejected.swap(true)
        case "awaitCount":
            let count = Int(try rosterInt(op[1]))
            rosterWait { states.with { $0?.participants.count } == count }
        case "awaitRanked":
            let count = Int(try rosterInt(op[1]))
            rosterWait { states.with { $0?.participants.filter({ $0.activityRank != nil }).count } == count }
        case "state":
            try drain()
            trace.append(rosterOptional(states.with { $0 }.map(rosterStateValue)))
        case "speakers":
            trace.append(speakers.with { $0 })
        case "events":
            trace.append(events.with { $0 })
        case "failed":
            rosterWait { failed.with { $0 } }
            trace.append(failed.with { $0 })
        case "requests":
            let method: String = try rosterRead(op[1])
            trace.append(network.payloads(method).map { [UInt8]($0) })
        default:
            XCTFail(name)
        }
    }
    return trace
}

func observeLinkedCallsParticipants(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        if let pure = input["pure"] as? [[Any]] {
            trace = try pure.map { try rosterPure($0, host: host) }
        } else {
            trace = try rosterScenario(input, host: host, account: account, network: network)
        }
    }
    return trace
}
#endif
