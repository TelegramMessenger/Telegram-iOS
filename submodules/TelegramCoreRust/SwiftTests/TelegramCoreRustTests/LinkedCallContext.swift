#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias CallContext = GroupCallParticipantsContext
private typealias CallMember = CallContext.Participant
private typealias CallFields = [String: Any]
private typealias CallChange = CallContext.Update.StateUpdate.ParticipantUpdate

private func callContextRead<T>(_ value: Any?) throws -> T {
    guard let result = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return result
}

private func callContextOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func callContextPeers(_ value: Any?) throws -> Set<PeerId> {
    let ids: [Int64] = try callContextRead(value)
    return Set(ids.map { PeerId($0) })
}

private func callContextMute(_ fields: CallFields) throws -> CallMember.MuteState {
    try .init(canUnmute: callContextRead(fields["canUnmute"]), mutedByYou: callContextRead(fields["mutedByYou"]))
}

private func callContextMuted(_ fields: CallFields) throws -> CallContext.State.DefaultParticipantsAreMuted {
    try .init(isMuted: callContextRead(fields["muted"]), canChange: callContextRead(fields["canChange"]))
}

private func callContextMessages(_ fields: CallFields) throws -> CallContext.State.MessagesAreEnabled {
    try .init(isEnabled: callContextRead(fields["enabled"]), canChange: callContextRead(fields["canChange"]),
        sendPaidMessagesStars: fields["price"] as? Int64)
}

private func callContextVideo(_ fields: CallFields) throws -> CallMember.VideoDescription {
    let groups: [CallFields] = try callContextRead(fields["groups"])
    return try .init(endpointId: callContextRead(fields["endpoint"]),
        ssrcGroups: groups.map { try .init(semantics: callContextRead($0["semantics"]), ssrcs: callContextRead($0["sources"])) },
        audioSsrc: fields["audio"] as? UInt32, isPaused: callContextRead(fields["paused"]))
}

private func callContextMember(_ fields: CallFields, host: OfflineAccountCase) throws -> CallMember {
    let id: Int64 = try callContextRead(fields["peer"])
    return try CallMember(id: .peer(PeerId(id)), peer: EnginePeer(host.fixtureUser(id)), ssrc: fields["source"] as? UInt32,
        videoDescription: (fields["video"] as? CallFields).map(callContextVideo),
        presentationDescription: (fields["presentation"] as? CallFields).map(callContextVideo),
        joinTimestamp: callContextRead(fields["join"]), raiseHandRating: fields["rating"] as? Int64,
        hasRaiseHand: callContextRead(fields["hand"]), activityTimestamp: fields["activity"] as? Double,
        activityRank: fields["rank"] as? Int, muteState: (fields["mute"] as? CallFields).map(callContextMute),
        volume: fields["volume"] as? Int32, about: fields["about"] as? String, joinedVideo: callContextRead(fields["joinedVideo"]),
        paidStarsTotal: fields["stars"] as? Int64)
}

private func callContextChange(_ fields: CallFields) throws -> CallChange {
    let status: CallChange.ParticipationStatusChange
    switch fields["status"] as? String {
    case "none": status = .none
    case "joined": status = .joined
    case "left": status = .left
    default: throw CocoaError(.featureUnsupported)
    }
    let id: Int64 = try callContextRead(fields["peer"])
    return try CallChange(peerId: PeerId(id), ssrc: fields["source"] as? UInt32,
        videoDescription: (fields["video"] as? CallFields).map(callContextVideo),
        presentationDescription: (fields["presentation"] as? CallFields).map(callContextVideo),
        joinTimestamp: callContextRead(fields["join"]), activityTimestamp: fields["activity"] as? Double,
        raiseHandRating: fields["rating"] as? Int64, muteState: (fields["mute"] as? CallFields).map(callContextMute),
        participationStatusChange: status, volume: fields["volume"] as? Int32, about: fields["about"] as? String,
        joinedVideo: callContextRead(fields["joinedVideo"]), paidStarsTotal: fields["stars"] as? Int64,
        isMin: callContextRead(fields["minimal"]))
}

private func callContextUpdate(_ fields: CallFields) throws -> CallContext.Update {
    let kind: String = try callContextRead(fields["kind"])
    switch kind {
    case "call":
        return try .call(isTerminated: callContextRead(fields["terminated"]),
            defaultParticipantsAreMuted: callContextMuted(callContextRead(fields["defaultMute"])),
            messagesAreEnabled: callContextMessages(callContextRead(fields["messages"])), title: fields["title"] as? String,
            recordingStartTimestamp: fields["recording"] as? Int32, scheduleTimestamp: fields["schedule"] as? Int32,
            isVideoEnabled: callContextRead(fields["video"]), participantCount: fields["count"] as? Int,
            isMin: callContextRead(fields["minimal"]))
    case "participants":
        let changes: [CallFields] = try callContextRead(fields["changes"])
        return try .state(update: .init(participantUpdates: changes.map(callContextChange),
            version: callContextRead(fields["version"]), removePendingMuteStates: callContextPeers(fields["clear"])))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func callContextState(_ fields: CallFields, host: OfflineAccountCase) throws -> CallContext.State {
    let rows: [CallFields] = try callContextRead(fields["participants"])
    return try .init(participants: rows.map { try callContextMember($0, host: host) },
        nextParticipantsFetchOffset: fields["offset"] as? String, adminIds: callContextPeers(fields["admins"]),
        isCreator: callContextRead(fields["creator"]),
        defaultParticipantsAreMuted: callContextMuted(callContextRead(fields["defaultMute"])),
        messagesAreEnabled: callContextMessages(callContextRead(fields["messages"])),
        sortAscending: callContextRead(fields["ascending"]), recordingStartTimestamp: fields["recording"] as? Int32,
        title: fields["title"] as? String, scheduleTimestamp: fields["schedule"] as? Int32,
        subscribedToScheduled: callContextRead(fields["subscribed"]), totalCount: callContextRead(fields["count"]),
        isVideoEnabled: callContextRead(fields["video"]), unmutedVideoLimit: callContextRead(fields["videoLimit"]),
        isStream: callContextRead(fields["stream"]), sendPaidMessagesStars: fields["stars"] as? Int64,
        defaultSendAs: (fields["sendAs"] as? Int64).map { PeerId($0) }, version: callContextRead(fields["version"]))
}

private func callContextMuteValue(_ mute: CallMember.MuteState?) -> Any {
    callContextOptional(mute.map { [$0.canUnmute, $0.mutedByYou] })
}

private func callContextMemberValue(_ member: CallMember, fields: Set<String>) -> CallFields {
    let id: Any
    switch member.id {
    case let .peer(peer): id = peer.toInt64()
    case let .blockchain(local): id = local
    }
    let values: CallFields = [
        "peer": id, "source": callContextOptional(member.ssrc), "join": member.joinTimestamp,
        "rating": callContextOptional(member.raiseHandRating), "hand": member.hasRaiseHand,
        "rank": callContextOptional(member.activityRank), "activity": callContextOptional(member.activityTimestamp?.bitPattern.description),
        "mute": callContextMuteValue(member.muteState), "volume": callContextOptional(member.volume),
        "about": callContextOptional(member.about), "joinedVideo": member.joinedVideo,
        "stars": callContextOptional(member.paidStarsTotal)
    ]
    return values.filter { fields.contains($0.key) }
}

private func callContextStateValue(_ state: CallContext.State, fields: Set<String>, memberFields: Set<String>) -> CallFields {
    let values: CallFields = [
        "participants": state.participants.map { callContextMemberValue($0, fields: memberFields) },
        "sources": state.participants.map { callContextOptional($0.ssrc) },
        "mutes": state.participants.map { callContextMuteValue($0.muteState) },
        "memberCount": state.participants.count, "offset": callContextOptional(state.nextParticipantsFetchOffset),
        "version": state.version, "count": state.totalCount, "title": callContextOptional(state.title),
        "admins": state.adminIds.map { $0.toInt64() }.sorted(), "creator": state.isCreator,
        "defaultMute": [state.defaultParticipantsAreMuted.isMuted, state.defaultParticipantsAreMuted.canChange],
        "messages": [state.messagesAreEnabled.isEnabled, state.messagesAreEnabled.canChange,
            callContextOptional(state.messagesAreEnabled.sendPaidMessagesStars)] as [Any],
        "recording": callContextOptional(state.recordingStartTimestamp), "schedule": callContextOptional(state.scheduleTimestamp),
        "video": state.isVideoEnabled, "subscribed": state.subscribedToScheduled,
        "sendAs": callContextOptional(state.defaultSendAs?.toInt64()), "stars": callContextOptional(state.sendPaidMessagesStars)
    ]
    return values.filter { fields.contains($0.key) }
}

private func callContextObserve(_ action: CallFields, context: CallContext, engine: ScriptedEngine, host: OfflineAccountCase) throws -> Any? {
    func peer() throws -> PeerId {
        let id: Int64 = try callContextRead(action["peer"])
        return PeerId(id)
    }
    let op: String = try callContextRead(action["op"])
    switch op {
    case "state":
        let fields: [String] = try callContextRead(action["fields"])
        let members: [String] = try callContextRead(action["members"])
        let memberFields = Set(members)
        var signal = context.state
        if let wait = action["wait"] as? CallFields {
            let keys = Set(wait.keys)
            let selection = NSDictionary(dictionary: wait)
            signal = signal |> filter { state in
                selection.isEqual(NSDictionary(dictionary: callContextStateValue(state, fields: keys, memberFields: memberFields)))
            }
        }
        return try callContextStateValue(host.first(signal), fields: Set(fields), memberFields: memberFields)
    case "waitRequests":
        let method: String = try callContextRead(action["method"])
        let count: Int = try callContextRead(action["count"])
        let signal = Signal<Never, NoError> { subscriber in
            let timer = DispatchSource.makeTimerSource(queue: .main)
            timer.schedule(deadline: .now(), repeating: .milliseconds(5))
            timer.setEventHandler {
                if engine.payloads(method).count >= count { subscriber.putCompletion() }
            }
            timer.resume()
            return ActionDisposable { timer.cancel() }
        }
        return try host.terminal(signal)
    case "requests":
        let method: String = try callContextRead(action["method"])
        return engine.payloads(method).map { Array($0) }
    case "load":
        try context.loadMore(token: callContextRead(action["token"]))
    case "ensure":
        let sources: [UInt32] = try callContextRead(action["sources"])
        context.ensureHaveParticipants(ssrcs: Set(sources))
    case "update":
        let entries: [CallFields] = try callContextRead(action["updates"])
        try context.addUpdates(updates: entries.map(callContextUpdate))
    case "admins":
        try context.updateAdminIds(callContextPeers(action["peers"]))
    case "removeLocal":
        context.removeLocalPeerId()
    case "speaking":
        let entries: [CallFields] = try callContextRead(action["entries"])
        let ids: [(PeerId, UInt32)] = try entries.map { row in
            let id: Int64 = try callContextRead(row["peer"])
            return try (PeerId(id), callContextRead(row["source"]))
        }
        context.reportSpeakingParticipants(ids: Dictionary(uniqueKeysWithValues: ids))
    case "failed":
        return try host.first(context.isFailedEvent)
    case "speakers":
        return try host.first(context.activeSpeakers).map { $0.toInt64() }.sorted()
    case "mute":
        try context.updateMuteState(peerId: peer(), muteState: (action["mute"] as? CallFields).map(callContextMute),
            volume: action["volume"] as? Int32, raiseHand: action["hand"] as? Bool)
    case "raise":
        context.raiseHand()
    case "lower":
        context.lowerHand()
    case "video":
        try context.updateVideoState(peerId: peer(), isVideoMuted: action["muted"] as? Bool,
            isVideoPaused: action["paused"] as? Bool, isPresentationPaused: action["presentation"] as? Bool)
    case "defaultMute":
        try context.updateDefaultParticipantsAreMuted(isMuted: callContextRead(action["muted"]))
    case "messages":
        try context.updateMessagesEnabled(isEnabled: callContextRead(action["enabled"]), sendPaidMessageStars: action["price"] as? Int64)
    case "resetLinks":
        context.resetInviteLinks()
    case "subscribe":
        try context.toggleScheduledSubscription(callContextRead(action["subscribed"]))
    case "record":
        try context.updateShouldBeRecording(callContextRead(action["recording"]), title: action["title"] as? String,
            videoOrientation: action["portrait"] as? Bool)
    default:
        throw CocoaError(.featureUnsupported)
    }
    return nil
}

func observeLinkedCallContext(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: CallFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try callContextRead(input["users"])
        if !users.isEmpty { try host.seedUsers(users, in: account) }
        let replies: [String: [Any]] = try callContextRead(input["replies"])
        for (method, values) in replies {
            engine.enqueue(method, try values.map { value in
                if let error = value as? String { return .error(error) }
                let bytes: [UInt8] = try callContextRead(value)
                return .value(Data(bytes))
            })
        }
        let id: Int64 = try callContextRead(input["id"])
        let hash: Int64 = try callContextRead(input["hash"])
        let myPeer: Int64 = try callContextRead(input["myPeer"])
        let state = try callContextState(callContextRead(input["state"]), host: host)
        let context = CallContext(account: account, peerId: (input["peer"] as? Int64).map { PeerId($0) },
            myPeerId: PeerId(myPeer), id: id, reference: .id(id: id, accessHash: hash), state: state,
            previousServiceState: nil, e2eContext: nil)
        let events = Atomic<[[Any]]>(value: [])
        let states = Atomic<[CallFields]>(value: [])
        let listeners = DisposableSet()
        defer { listeners.dispose() }
        if input["watchEvents"] as? Bool == true {
            listeners.add(context.memberEvents.start(next: { event in
                _ = events.modify { $0 + [[event.peerId.toInt64(), event.joined, event.canUnmute]] }
            }))
        }
        if let fields = input["watchStates"] as? [String] {
            let members: [String] = try callContextRead(input["watchMembers"])
            let keys = Set(fields)
            let memberKeys = Set(members)
            listeners.add(context.state.start(next: { state in
                _ = states.modify { $0 + [callContextStateValue(state, fields: keys, memberFields: memberKeys)] }
            }))
        }
        let actions: [CallFields] = try callContextRead(input["actions"])
        let trace = try actions.compactMap { try callContextObserve($0, context: context, engine: engine, host: host) }
        let methods: [String] = try callContextRead(input["methods"])
        result = ["trace": trace, "events": events.with { $0 }, "states": states.with { $0 },
            "payloads": Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { Array($0) }) })]
    }
    return result
}
#endif
