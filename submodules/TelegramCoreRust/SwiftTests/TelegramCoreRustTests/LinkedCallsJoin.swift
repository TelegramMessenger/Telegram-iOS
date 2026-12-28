#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias JoinFields = [String: Any]

private func joinRead<T>(_ value: Any?) throws -> T {
    try XCTUnwrap(value as? T)
}

private func joinData(_ value: Any?) throws -> Data {
    let bytes: [UInt8] = try joinRead(value)
    return Data(bytes)
}

private func joinOptional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func joinPeerId(_ value: Any?) throws -> PeerId {
    let row: [Any] = try joinRead(value)
    let kind: String = try joinRead(row[0])
    let namespace: PeerId.Namespace
    switch kind {
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "group": namespace = Namespaces.Peer.CloudGroup
    default: namespace = Namespaces.Peer.CloudUser
    }
    let number: NSNumber = try joinRead(row[1])
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(number.int64Value))
}

private func joinActiveCall(_ value: CachedChannelData.ActiveCall?) -> Any {
    guard let value else { return NSNull() }
    return [value.id, value.accessHash, joinOptional(value.title), joinOptional(value.scheduleTimestamp), value.subscribedToScheduled, joinOptional(value.isStream)] as [Any]
}

private func joinSubChain(_ value: (offset: Int, blocks: [Data])) -> [Any] {
    [value.offset, value.blocks.map { [UInt8]($0) }]
}

private func joinParticipantId(_ id: GroupCallParticipantsContext.Participant.Id) -> Any {
    switch id {
    case let .peer(peerId): return peerId.toInt64()
    case let .blockchain(value): return value
    }
}

private func joinResult(_ result: JoinGroupCallResult) -> Any {
    let mode: String
    switch result.connectionMode {
    case .rtc: mode = "rtc"
    case let .broadcast(isExternalStream): mode = isExternalStream ? "external" : "broadcast"
    }
    let state = result.state
    let participants = state.participants.map { participant -> [Any] in
        [joinParticipantId(participant.id), joinOptional(participant.ssrc), participant.joinTimestamp,
            joinOptional(participant.muteState.map { [$0.canUnmute, $0.mutedByYou] }), participant.videoDescription?.endpointId ?? "",
            participant.presentationDescription?.endpointId ?? "", joinOptional(participant.activityTimestamp), participant.hasRaiseHand, participant.joinedVideo]
    }
    let fields: JoinFields = [
        "call": [result.callInfo.id, result.callInfo.accessHash, result.callInfo.participantCount] as [Any],
        "mode": mode, "params": result.jsonParams,
        "creator": state.isCreator, "admins": state.adminIds.map { $0.toInt64() }.sorted(),
        "title": joinOptional(state.title), "recording": joinOptional(state.recordingStartTimestamp),
        "schedule": joinOptional(state.scheduleTimestamp), "video": state.isVideoEnabled, "videoLimit": state.unmutedVideoLimit,
        "stream": state.isStream, "sendAs": joinOptional(state.defaultSendAs?.toInt64()), "sort": state.sortAscending,
        "muted": [state.defaultParticipantsAreMuted.isMuted, state.defaultParticipantsAreMuted.canChange],
        "messages": [state.messagesAreEnabled.isEnabled, state.messagesAreEnabled.canChange, joinOptional(state.messagesAreEnabled.sendPaidMessagesStars)] as [Any],
        "participants": participants,
        "e2e": joinOptional(result.e2eState.map { [joinSubChain($0.subChain0), joinSubChain($0.subChain1)] })
    ]
    return fields
}

private func joinError<E>(_ error: E) -> Any {
    if let error = error as? InviteConferenceCallParticipantError, case let .privacy(peer) = error {
        return ["error", "privacy", joinOptional(peer?.id.toInt64())] as [Any]
    }
    return ["error", String(describing: error)] as [Any]
}

private func joinStart<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> Any, events: Atomic<[Any]>, ended: Atomic<Bool>) -> Disposable {
    signal.start(next: { next in
        let observed = value(next)
        _ = events.modify { $0 + [observed] }
    }, error: { error in
        let observed = joinError(error)
        _ = events.modify { $0 + [observed] }
        _ = ended.swap(true)
    }, completed: {
        _ = events.modify { $0 + ["completed"] }
        _ = ended.swap(true)
    })
}

private func joinSnapshot(_ transaction: Transaction, _ peerId: PeerId) -> [Any] {
    let data = transaction.getPeerCachedData(peerId: peerId)
    let call: Any
    let joinAs: Any
    if let data = data as? CachedChannelData {
        call = joinActiveCall(data.activeCall)
        joinAs = joinOptional(data.callJoinPeerId?.toInt64())
    } else if let data = data as? CachedGroupData {
        call = joinActiveCall(data.activeCall)
        joinAs = joinOptional(data.callJoinPeerId?.toInt64())
    } else {
        call = "other"
        joinAs = "other"
    }
    var flags: Any = NSNull()
    if let channel = transaction.getPeer(peerId) as? TelegramChannel {
        flags = [channel.flags.contains(.hasVoiceChat), channel.flags.contains(.hasActiveVoiceChat)]
    } else if let group = transaction.getPeer(peerId) as? TelegramGroup {
        flags = [group.flags.contains(.hasVoiceChat), group.flags.contains(.hasActiveVoiceChat)]
    }
    return [call, joinAs, flags]
}

private func joinDrain(_ host: OfflineAccountCase, account: Account, network: ScriptedEngine) throws {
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

private func joinRefreshWait(_ ended: Atomic<Bool>) {
    let deadline = Date(timeIntervalSinceNow: 30)
    while !ended.with({ $0 }) && Date() < deadline {
        RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.005))
    }
}

private func joinScenario(_ input: [String: Any], host: OfflineAccountCase, account: Account, network: ScriptedEngine) throws -> [Any] {
    let users: [NSNumber] = input["users"] as? [NSNumber] ?? []
    try host.seedUsers(users.map { $0.int64Value }, in: account)
    let chats = try (input["chats"] as? [Any] ?? []).map { row -> Api.Chat in
        try XCTUnwrap(Api.parse(Buffer(data: try joinData(row))) as? Api.Chat)
    }
    let cached: [JoinFields] = input["cached"] as? [JoinFields] ?? []
    let presets = try cached.map { row -> (PeerId, String, Int64?, PeerId?) in
        let peer: [Any] = try joinRead(row["peer"])
        return (try joinPeerId(peer), try joinRead(peer[0]), (row["call"] as? NSNumber)?.int64Value, try row["joinAs"].map { try joinPeerId($0) })
    }
    let _: Bool = try host.first(account.postbox.transaction { transaction -> Bool in
        transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 0), invalidatedChannels: []))
        updatePeers(transaction: transaction, accountPeerId: account.peerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: []))
        for (peerId, kind, existing, joinAs) in presets {
            let call = existing.map { CachedChannelData.ActiveCall(id: $0, accessHash: $0 + 1, title: "old", scheduleTimestamp: nil, subscribedToScheduled: true, isStream: false) }
            transaction.updatePeerCachedData(peerIds: [peerId], update: { _, _ in
                if kind == "channel" {
                    return CachedChannelData().withUpdatedActiveCall(call).withUpdatedCallJoinPeerId(joinAs)
                }
                return CachedGroupData().withUpdatedActiveCall(call).withUpdatedCallJoinPeerId(joinAs)
            })
        }
        return true
    })

    var disposables: [Disposable] = []
    defer {
        disposables.forEach { $0.dispose() }
    }
    var trace: [Any] = []
    var seen: [String: Int] = [:]
    let ops: [JoinFields] = try joinRead(input["ops"])
    for op in ops {
        let name: String = try joinRead(op["do"])
        for reply in op["replies"] as? [[Any]] ?? [] {
            let method: String = try joinRead(reply[0])
            if let message = reply[1] as? String {
                network.enqueue(method, [.error(message)])
            } else {
                network.enqueue(method, [.value(try joinData(reply[1]))])
            }
        }
        let events = Atomic<[Any]>(value: [])
        let ended = Atomic<Bool>(value: false)
        let generated = Atomic<[Any]>(value: [])
        let id = (op["id"] as? NSNumber)?.int64Value ?? 0
        let hash = (op["hash"] as? NSNumber)?.int64Value ?? 0
        let reference = InternalGroupCallReference.id(id: id, accessHash: hash)
        let peerId = try op["peer"].map { try joinPeerId($0) }
        let joinAs = try op["joinAs"].map { try joinPeerId($0) }
        let flag = op["flag"] as? Bool ?? false
        switch name {
        case "current":
            disposables.append(joinStart(_internal_getCurrentGroupCall(account: account, reference: reference, peerId: peerId), { summary in
                joinOptional(summary.map { [$0.info.id, $0.topParticipants.count] as [Any] })
            }, events: events, ended: ended))
        case "create":
            disposables.append(joinStart(_internal_createGroupCall(account: account, peerId: try XCTUnwrap(peerId), title: nil, scheduleDate: nil, isExternalStream: false), { info in
                [info.id, info.accessHash] as [Any]
            }, events: events, ended: ended))
        case "startScheduled":
            disposables.append(joinStart(_internal_startScheduledGroupCall(account: account, peerId: try XCTUnwrap(peerId), callId: id, accessHash: hash), { info in
                [info.id, info.accessHash] as [Any]
            }, events: events, ended: ended))
        case "subscribe":
            disposables.append(joinStart(_internal_toggleScheduledGroupCallSubscription(account: account, peerId: try XCTUnwrap(peerId), reference: reference, subscribe: flag), { _ in
                "value"
            }, events: events, ended: ended))
        case "joinAs":
            disposables.append(joinStart(_internal_updateGroupCallJoinAsPeer(account: account, peerId: try XCTUnwrap(peerId), joinAs: try XCTUnwrap(joinAs)), { _ in
                "value"
            }, events: events, ended: ended))
        case "stop":
            disposables.append(joinStart(_internal_stopGroupCall(account: account, peerId: peerId, callId: id, accessHash: hash), { _ in
                "value"
            }, events: events, ended: ended))
        case "invite":
            disposables.append(joinStart(_internal_inviteConferenceCallParticipant(account: account, reference: reference, peerId: try XCTUnwrap(peerId), isVideo: flag), { message in
                [message.peerId.toInt64(), message.namespace, message.id] as [Any]
            }, events: events, ended: ended))
        case "join":
            var generate: ((Data?) -> JoinGroupCallE2E?)?
            if let e2e = op["e2e"] as? JoinFields {
                let key = try joinData(e2e["key"])
                let block = try joinData(e2e["block"])
                generate = { previous in
                    let observed: Any = joinOptional(previous.map { [UInt8]($0) })
                    _ = generated.modify { $0 + [observed] }
                    return TelegramPublicKey(data: key).map { JoinGroupCallE2E(publicKey: $0, block: block) }
                }
            }
            let admins: [Any] = op["admins"] as? [Any] ?? []
            let adminIds = try admins.map { try joinPeerId($0) }
            disposables.append(joinStart(_internal_joinGroupCall(account: account, peerId: peerId, joinAs: joinAs, callId: id, reference: reference, isStream: flag, streamPeerId: nil, preferMuted: false, joinPayload: "{}", peerAdminIds: .single(adminIds), inviteHash: nil, generateE2E: generate), joinResult, events: events, ended: ended))
        case "settle":
            try joinDrain(host, account: account, network: network)
            disposables.append(joinStart(Signal<Bool, NoError>.complete(), { _ in "value" }, events: events, ended: ended))
        case "inviteToCall":
            disposables.append(joinStart(_internal_inviteToGroupCall(account: account, callId: id, accessHash: hash, peerId: try XCTUnwrap(peerId)), { _ in
                "value"
            }, events: events, ended: ended))
        case "displayAs":
            disposables.append(joinStart(_internal_groupCallDisplayAsAvailablePeers(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, peerId: try XCTUnwrap(peerId)), { peers in
                peers.map { $0.peer.id.toInt64() }
            }, events: events, ended: ended))
        case "forwardedCall":
            let target = try XCTUnwrap(peerId)
            let messageId = MessageId(peerId: target, namespace: Namespaces.Message.Cloud, id: 31)
            let action = TelegramMediaAction(action: .conferenceCall(TelegramMediaActionType.ConferenceCall(callId: id, duration: nil, flags: [], otherParticipants: [])))
            let _: Bool = try host.first(account.postbox.transaction { transaction -> Bool in
                _ = transaction.addMessages([StoreMessage(id: .Id(messageId), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: StoreMessageForwardInfo(authorId: target, sourceId: nil, sourceMessageId: nil, date: 50, authorSignature: "sig", psaType: nil, flags: []), authorId: target, text: "", attributes: [], media: [action])], location: .Random)
                return true
            })
            disposables.append(joinStart(_internal_refreshInlineGroupCall(account: account, messageId: messageId) |> map { _ -> Bool in } |> then(account.postbox.transaction { transaction -> Bool in
                true
            }), { _ in
                "refreshed"
            }, events: events, ended: ended))
            joinRefreshWait(ended)
            let observed = try host.first(account.postbox.transaction { transaction -> [Any] in
                guard let message = transaction.getMessage(messageId) else {
                    return []
                }
                let duration = message.media.compactMap { media -> Int32? in
                    if let action = media as? TelegramMediaAction, case let .conferenceCall(call) = action.action {
                        return call.duration
                    }
                    return nil
                }.first
                return [joinOptional(message.forwardInfo?.author?.id.toInt64()), joinOptional(message.forwardInfo?.authorSignature), joinOptional(duration)]
            })
            _ = events.modify { $0 + [observed] }
        case "keys":
            let rows: [[[Any]]] = try joinRead(op["pairs"])
            let observed = try rows.map { row -> Any in
                let pairs = try row.map { pair -> TelegramKeyPair? in
                    let id: NSNumber = try joinRead(pair[0])
                    return TelegramPublicKey(data: try joinData(pair[1])).map { TelegramKeyPair(id: id.int64Value, publicKey: $0) }
                }
                guard let left = pairs[0], let right = pairs[1] else {
                    return NSNull()
                }
                return left == right
            }
            disposables.append(joinStart(Signal<[Any], NoError>.single(observed), { $0 }, events: events, ended: ended))
        case "cached":
            disposables.append(joinStart(account.postbox.transaction { transaction -> [Any] in
                presets.map { joinSnapshot(transaction, $0.0) }
            }, { $0 }, events: events, ended: ended))
        default:
            XCTFail(name)
        }
        joinRefreshWait(ended)
        var requests: [[Any]] = []
        for method in op["watch"] as? [String] ?? [] {
            let payloads = network.payloads(method)
            for payload in payloads.dropFirst(seen[method] ?? 0) {
                requests.append([method, [UInt8](payload)])
            }
            seen[method] = payloads.count
        }
        var row: [Any] = [events.with { $0 }, requests]
        if op["e2e"] != nil {
            row.append(generated.with { $0 })
        }
        trace.append(row)
    }
    return trace
}

func observeLinkedCallsJoin(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        trace = try joinScenario(input, host: host, account: account, network: network)
    }
    return trace
}
#endif
