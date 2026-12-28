#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias UpdatesFields = [String: Any]

private func updatesRead<T>(_ value: Any?) throws -> T {
    try XCTUnwrap(value as? T)
}

private func updatesInt(_ value: Any?) throws -> Int64 {
    try XCTUnwrap(value as? NSNumber).int64Value
}

private func updatesData(_ value: Any?) throws -> Data {
    let bytes: [UInt8] = try updatesRead(value)
    return Data(bytes)
}

private func updatesOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func updatesPeerId(_ row: [Any]) throws -> PeerId {
    let kind: String = try updatesRead(row[0])
    let namespace: PeerId.Namespace
    switch kind {
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "group": namespace = Namespaces.Peer.CloudGroup
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(try updatesInt(row[1])))
}

private func updatesActiveCall(_ value: CachedChannelData.ActiveCall?) -> Any {
    guard let value else { return NSNull() }
    return [value.id, value.accessHash, updatesOptional(value.title), updatesOptional(value.scheduleTimestamp), value.subscribedToScheduled, updatesOptional(value.isStream)] as [Any]
}

private func updatesVideo(_ value: GroupCallParticipantsContext.Participant.VideoDescription?) -> Any {
    guard let value else { return NSNull() }
    let groups = value.ssrcGroups.map { group -> [Any] in [group.semantics, group.ssrcs] }
    return [value.endpointId, groups, updatesOptional(value.audioSsrc), value.isPaused] as [Any]
}

private func updatesParticipant(_ value: GroupCallParticipantsContext.Update.StateUpdate.ParticipantUpdate) -> UpdatesFields {
    let status: String
    switch value.participationStatusChange {
    case .none: status = "none"
    case .joined: status = "joined"
    case .left: status = "left"
    }
    return ["peer": value.peerId.toInt64(), "ssrc": updatesOptional(value.ssrc), "video": updatesVideo(value.videoDescription),
        "presentation": updatesVideo(value.presentationDescription), "joined": value.joinTimestamp,
        "active": updatesOptional(value.activityTimestamp), "hand": updatesOptional(value.raiseHandRating),
        "mute": updatesOptional(value.muteState.map { [$0.canUnmute, $0.mutedByYou] }), "status": status,
        "volume": updatesOptional(value.volume), "about": updatesOptional(value.about), "joinedVideo": value.joinedVideo,
        "stars": updatesOptional(value.paidStarsTotal), "min": value.isMin]
}

private func updatesEntry(_ id: Int64, _ update: GroupCallParticipantsContext.Update) -> [Any] {
    switch update {
    case let .state(state):
        return [id, "state", state.version, state.participantUpdates.map(updatesParticipant), state.removePendingMuteStates.map { $0.toInt64() }.sorted()]
    case let .call(isTerminated, muted, messages, title, recording, schedule, isVideoEnabled, participantCount, isMin):
        let fields: UpdatesFields = ["terminated": isTerminated, "muted": [muted.isMuted, muted.canChange],
            "messages": [messages.isEnabled, messages.canChange, updatesOptional(messages.sendPaidMessagesStars)] as [Any],
            "title": updatesOptional(title), "recording": updatesOptional(recording), "schedule": updatesOptional(schedule),
            "videoEnabled": isVideoEnabled, "count": updatesOptional(participantCount), "min": isMin]
        return [id, "call", fields]
    case let .conferenceChainBlocks(subChainId, blocks, nextOffset):
        return [id, "blocks", subChainId, blocks.map { [UInt8]($0) }, nextOffset]
    }
}

private func updatesState(_ state: CallSessionState) -> [Any] {
    switch state {
    case .ringing: return ["ringing"]
    case .accepting: return ["accepting"]
    case .requesting: return ["requesting"]
    case .active: return ["active"]
    case .dropping: return ["dropping"]
    case .terminated: return ["terminated"]
    case .switchedToConference: return ["switchedToConference"]
    }
}

private func updatesWait(_ condition: @escaping () -> Bool) {
    let deadline = Date(timeIntervalSinceNow: 4.0)
    while !condition() && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}

func observeLinkedCallsUpdates(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        trace = try updatesScenario(input, host: host, account: account)
    }
    return trace
}

private func updatesScenario(_ input: [String: Any], host: OfflineAccountCase, account: Account) throws -> [Any] {
    let peers: [[Any]] = input["peers"] as? [[Any]] ?? []
    let parsed = try peers.map { row -> (PeerId, String, Int64?) in
        (try updatesPeerId(row), try updatesRead(row[0]), (row[2] as? NSNumber)?.int64Value)
    }
    let _: Bool = try host.first(account.postbox.transaction { transaction -> Bool in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 0), invalidatedChannels: []))
        for (peerId, kind, existing) in parsed {
            let call = existing.map { CachedChannelData.ActiveCall(id: $0, accessHash: $0 + 1, title: "old", scheduleTimestamp: nil, subscribedToScheduled: false, isStream: false) }
            transaction.updatePeerCachedData(peerIds: [peerId], update: { _, _ in
                switch kind {
                case "channel": return CachedChannelData().withUpdatedActiveCall(call)
                case "group": return CachedGroupData().withUpdatedActiveCall(call)
                default: return CachedUserData()
                }
            })
        }
        return true
    })

    let entries = Atomic<[[Any]]>(value: [])
    let ringing = Atomic<[CallSessionRingingState]>(value: [])
    let received = Atomic<[[[UInt8]]]>(value: [])
    var disposables: [Disposable] = []
    disposables.append(account.stateManager.groupCallParticipantUpdates.start(next: { updates in
        _ = entries.modify { $0 + updates.map { updatesEntry($0.0, $0.1) } }
    }))
    disposables.append(account.callSessionManager.ringingStates().start(next: { states in
        _ = ringing.swap(states)
    }))
    defer {
        disposables.forEach { $0.dispose() }
    }

    var trace: [Any] = []
    var consumed = 0
    var sessionId: CallSessionInternalId?
    let ops: [[Any]] = try updatesRead(input["ops"])
    for op in ops {
        let name: String = try updatesRead(op[0])
        switch name {
        case "push":
            let rows: [Any] = try updatesRead(op[1])
            let updates = try rows.map { row -> Api.Update in
                try XCTUnwrap(Api.parse(Buffer(data: try updatesData(row))) as? Api.Update)
            }
            account.stateManager.addUpdateGroups(groupUpdates(updates, users: [], chats: [], date: 100, seqRange: nil))
        case "await":
            let count = Int(try updatesInt(op[1]))
            updatesWait { entries.with { $0.count } >= count }
            let all = entries.with { $0 }
            trace.append(Array(all.dropFirst(consumed)))
            consumed = all.count
        case "cached":
            let rows: [Any] = try host.first(account.postbox.transaction { transaction -> [Any] in
                parsed.map { entry -> Any in
                    let (peerId, kind, _) = entry
                    let data = transaction.getPeerCachedData(peerId: peerId)
                    if let data = data as? CachedChannelData {
                        return updatesActiveCall(data.activeCall)
                    } else if let data = data as? CachedGroupData {
                        return updatesActiveCall(data.activeCall)
                    } else {
                        return kind
                    }
                }
            })
            trace.append(rows)
        case "ringing":
            let count = Int(try updatesInt(op[1]))
            updatesWait { ringing.with { $0.count } == count }
            let states = ringing.with { $0 }
            sessionId = states.first?.id ?? sessionId
            trace.append(states.map { state -> [Any] in [state.peerId.toInt64(), state.isVideo, state.isVideoPossible] })
        case "receive":
            let id = try XCTUnwrap(sessionId)
            disposables.append(account.callSessionManager.beginReceivingCallSignalingData(internalId: id, { data in
                _ = received.modify { $0 + [data.map { [UInt8]($0) }] }
            }))
            _ = try host.first(account.callSessionManager.ringingStates())
        case "received":
            let count = Int(try updatesInt(op[1]))
            updatesWait { received.with { $0.count } >= count }
            trace.append(received.with { $0 })
        case "incoming":
            let data = try updatesData(op[1])
            let result = Atomic<Any?>(value: nil)
            account.stateManager.processIncomingCallUpdate(data: data, completion: { value in
                let observed: Any = value.map { ringing, session -> [Any] in
                    [ringing.peerId.toInt64(), ringing.isVideo, ringing.isVideoPossible, updatesOptional(session.stableId), session.isOutgoing, updatesState(session.state), ringing.id == session.id] as [Any]
                } ?? "none"
                _ = result.swap(observed)
            })
            updatesWait { result.with { $0 != nil } }
            trace.append(updatesOptional(result.with { $0 }))
        default:
            XCTFail(name)
        }
    }
    return trace
}
#endif
