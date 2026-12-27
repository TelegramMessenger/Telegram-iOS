#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedGroupCallFields = [String: Any]

private func linkedGroupCallField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedGroupCallJSON<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedGroupCallPeer(_ value: Any?) throws -> PeerId {
    let packed: Int64 = try linkedGroupCallField(value)
    return PeerId(packed)
}

private func linkedGroupCallMessageId(_ fields: LinkedGroupCallFields) throws -> MessageId {
    try MessageId(peerId: linkedGroupCallPeer(fields["peer"]), namespace: linkedGroupCallField(fields["namespace"]),
        id: linkedGroupCallField(fields["message"]))
}

private func linkedGroupCallReference(_ fields: LinkedGroupCallFields) throws -> InternalGroupCallReference {
    let kind: String = try linkedGroupCallField(fields["kind"])
    switch kind {
    case "id": return try .id(id: linkedGroupCallField(fields["id"]), accessHash: linkedGroupCallField(fields["hash"]))
    case "link": return try .link(slug: linkedGroupCallField(fields["slug"]))
    case "message": return try .message(id: linkedGroupCallMessageId(fields))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedGroupCallActive(_ fields: LinkedGroupCallFields) throws -> CachedChannelData.ActiveCall {
    try CachedChannelData.ActiveCall(id: linkedGroupCallField(fields["id"]), accessHash: linkedGroupCallField(fields["hash"]),
        title: fields["title"] as? String, scheduleTimestamp: fields["schedule"] as? Int32,
        subscribedToScheduled: linkedGroupCallField(fields["subscribed"]), isStream: linkedGroupCallField(fields["stream"]))
}

private func linkedGroupCallSeedPeer(_ fields: LinkedGroupCallFields, tx: Transaction) throws {
    let kind: String = try linkedGroupCallField(fields["kind"])
    let id = try linkedGroupCallPeer(fields["peer"])
    let active = try (fields["active"] as? LinkedGroupCallFields).map(linkedGroupCallActive)
    let joinAs = (fields["joinAs"] as? Int64).map { PeerId($0) }
    let peer: Peer
    let cache: CachedPeerData
    switch kind {
    case "channel":
        peer = try TelegramChannel(id: id, accessHash: .personal(linkedGroupCallField(fields["hash"])),
            title: linkedGroupCallField(fields["title"]), username: nil, photo: [], creationDate: linkedGroupCallField(fields["date"]),
            version: linkedGroupCallField(fields["version"]), participationStatus: .member, info: .group(.init(flags: [])),
            flags: .init(rawValue: linkedGroupCallField(fields["flags"])), restrictionInfo: nil, adminRights: nil,
            bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
        cache = CachedChannelData().withUpdatedAbout(fields["about"] as? String).withUpdatedActiveCall(active)
            .withUpdatedCallJoinPeerId(joinAs).withUpdatedParticipantsSummary(.init(memberCount: fields["members"] as? Int32,
                adminCount: nil, bannedCount: nil, kickedCount: nil))
    case "group":
        peer = try TelegramGroup(id: id, title: linkedGroupCallField(fields["title"]), photo: [],
            participantCount: linkedGroupCallField(fields["members"]), role: .member, membership: .Member,
            flags: .init(rawValue: linkedGroupCallField(fields["flags"])), defaultBannedRights: nil, migrationReference: nil,
            creationDate: linkedGroupCallField(fields["date"]), version: linkedGroupCallField(fields["version"]))
        cache = CachedGroupData().withUpdatedAbout(fields["about"] as? String)
            .withUpdatedActiveCall(active).withUpdatedCallJoinPeerId(joinAs)
    default: throw CocoaError(.featureUnsupported)
    }
    updatePeersCustom(transaction: tx, peers: [peer], update: { _, value in value })
    tx.updatePeerCachedData(peerIds: [id], update: { _, _ in cache })
}

private func linkedGroupCallSeedRow(_ fields: LinkedGroupCallFields) throws -> StoreMessage {
    let items: [LinkedGroupCallFields] = try linkedGroupCallField(fields["media"])
    let media: [TelegramMediaAction] = try items.map { item in
        let kind: String = try linkedGroupCallField(item["kind"])
        switch kind {
        case "historyCleared": return TelegramMediaAction(action: .historyCleared)
        case "conference":
            let peers: [Int64] = try linkedGroupCallField(item["participants"])
            return try TelegramMediaAction(action: .conferenceCall(.init(callId: linkedGroupCallField(item["id"]),
                duration: item["duration"] as? Int32, flags: .init(rawValue: linkedGroupCallField(item["flags"])),
                otherParticipants: peers.map { PeerId($0) })))
        default: throw CocoaError(.featureUnsupported)
        }
    }
    let boldRanges: [[Int]] = try linkedGroupCallField(fields["bold"])
    let entities = boldRanges.map { MessageTextEntity(range: $0[0] ..< $0[1], type: .Bold) }
    return try StoreMessage(id: linkedGroupCallMessageId(fields), customStableId: nil, globallyUniqueId: nil,
        groupingKey: nil, threadId: nil, timestamp: linkedGroupCallField(fields["date"]), flags: [.Incoming],
        tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: linkedGroupCallPeer(fields["author"]),
        text: linkedGroupCallField(fields["text"]), attributes: [TextEntitiesMessageAttribute(entities: entities)], media: media)
}

private func linkedGroupCallRow(_ row: Message) -> LinkedGroupCallFields {
    let media: [Any] = row.media.map { value in
        guard let action = (value as? TelegramMediaAction)?.action else { return "otherMedia" }
        switch action {
        case .historyCleared: return ["historyCleared"]
        case let .conferenceCall(call):
            return ["conference", call.callId, linkedGroupCallJSON(call.duration), call.flags.rawValue,
                call.otherParticipants.map { $0.toInt64() }] as [Any]
        default: return "otherAction"
        }
    }
    let bold = row.attributes.compactMap { $0 as? TextEntitiesMessageAttribute }.flatMap(\.entities).compactMap { entity -> [Int]? in
        guard case .Bold = entity.type else { return nil }
        return [entity.range.lowerBound, entity.range.upperBound]
    }
    return ["media": media, "text": row.text, "date": row.timestamp, "author": linkedGroupCallJSON(row.author?.id.toInt64()), "bold": bold]
}

private func linkedGroupCallCache(_ tx: Transaction, peer: PeerId) -> Any {
    func observation(_ value: CachedChannelData.ActiveCall?, _ joinAs: PeerId?, _ about: String?, _ flags: Int32?) -> LinkedGroupCallFields {
        let call = value.map {
            [$0.id, $0.accessHash, linkedGroupCallJSON($0.title), linkedGroupCallJSON($0.scheduleTimestamp), $0.subscribedToScheduled, $0.isStream] as [Any]
        }
        return ["call": linkedGroupCallJSON(call), "joinAs": linkedGroupCallJSON(joinAs?.toInt64()),
            "about": linkedGroupCallJSON(about), "flags": linkedGroupCallJSON(flags)]
    }
    guard let value = tx.getPeerCachedData(peerId: peer) else { return NSNull() }
    switch value {
    case let value as CachedChannelData:
        return observation(value.activeCall, value.callJoinPeerId, value.about, (tx.getPeer(peer) as? TelegramChannel)?.flags.rawValue)
    case let value as CachedGroupData:
        return observation(value.activeCall, value.callJoinPeerId, value.about, (tx.getPeer(peer) as? TelegramGroup)?.flags.rawValue)
    default: return NSNull()
    }
}

private func linkedGroupCallInfo(_ info: GroupCallInfo) -> LinkedGroupCallFields {
    [
        "id": info.id, "hash": info.accessHash, "count": info.participantCount,
        "dc": linkedGroupCallJSON(info.streamDcId), "title": linkedGroupCallJSON(info.title),
        "schedule": linkedGroupCallJSON(info.scheduleTimestamp), "recording": linkedGroupCallJSON(info.recordingStartTimestamp),
        "videoLimit": info.unmutedVideoLimit, "sendAs": linkedGroupCallJSON(info.defaultSendAs?.toInt64()),
        "messages": linkedGroupCallJSON(info.messagesAreEnabled.map { [$0.isEnabled, $0.canChange, linkedGroupCallJSON($0.sendPaidMessagesStars)] as [Any] }),
        "muted": linkedGroupCallJSON(info.defaultParticipantsAreMuted.map { [$0.isMuted, $0.canChange] }),
        "ascending": info.sortAscending, "creator": info.isCreator, "stream": info.isStream,
        "video": info.isVideoEnabled, "subscribed": info.subscribedToScheduled
    ]
}

private func linkedGroupCallParticipant(_ value: GroupCallParticipantsContext.Participant) -> LinkedGroupCallFields {
    let video = value.videoDescription.map { item in
        [item.endpointId, linkedGroupCallJSON(item.audioSsrc), item.isPaused, item.ssrcGroups.map { [$0.semantics, $0.ssrcs] as [Any] }] as [Any]
    }
    return ["peer": linkedGroupCallJSON(value.peer?.id.toInt64()), "ssrc": linkedGroupCallJSON(value.ssrc),
        "mute": linkedGroupCallJSON(value.muteState.map { [$0.canUnmute, $0.mutedByYou] }),
        "joinedVideo": value.joinedVideo, "video": linkedGroupCallJSON(video)]
}

private func linkedGroupCallJoined(_ value: JoinGroupCallResult) -> LinkedGroupCallFields {
    let mode: [Any]
    switch value.connectionMode {
    case .rtc: mode = ["rtc"]
    case let .broadcast(external): mode = ["broadcast", external]
    }
    let chains = value.e2eState.map {
        [[$0.subChain0.offset, $0.subChain0.blocks.map { Array($0) }],
         [$0.subChain1.offset, $0.subChain1.blocks.map { Array($0) }]] as [[Any]]
    }
    return ["info": linkedGroupCallInfo(value.callInfo), "params": value.jsonParams, "mode": mode,
        "admins": value.state.adminIds.map { $0.toInt64() }.sorted(), "creator": value.state.isCreator,
        "title": linkedGroupCallJSON(value.state.title), "recording": linkedGroupCallJSON(value.state.recordingStartTimestamp),
        "stars": linkedGroupCallJSON(value.state.messagesAreEnabled.sendPaidMessagesStars),
        "participants": value.state.participants.compactMap { $0.peer?.id.toInt64() },
        "chains": linkedGroupCallJSON(chains)]
}

private func linkedGroupCallLinks(_ links: GroupCallInviteLinks) -> [Any] {
    [links.listenerLink, linkedGroupCallJSON(links.speakerLink)]
}

private func linkedGroupCallResult<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase,
    value: @escaping (T) -> Any, error: @escaping (E) -> Any = { String(describing: $0) }) throws -> LinkedGroupCallFields {
    try host.first(signal
        |> map { ["value": value($0)] }
        |> `catch` { failure -> Signal<LinkedGroupCallFields, NoError> in .single(["error": error(failure)]) })
}

private func linkedGroupCallAction(_ action: LinkedGroupCallFields, account: Account, host: OfflineAccountCase) throws -> Any {
    func peer() throws -> PeerId { try linkedGroupCallPeer(action["peer"]) }
    func call() throws -> Int64 { try linkedGroupCallField(action["call"]) }
    func hash() throws -> Int64 { try linkedGroupCallField(action["hash"]) }
    func ref() throws -> InternalGroupCallReference { try linkedGroupCallReference(linkedGroupCallField(action["ref"])) }
    let op: String = try linkedGroupCallField(action["op"])
    switch op {
    case "summary":
        return try linkedGroupCallResult(_internal_getCurrentGroupCall(account: account, reference: ref(),
            peerId: (action["peer"] as? Int64).map { PeerId($0) }), host: host, value: { summary in
                linkedGroupCallJSON(summary.map { ["info": linkedGroupCallInfo($0.info),
                    "peers": $0.topParticipants.compactMap { $0.peer?.id.toInt64() }] as LinkedGroupCallFields })
            })
    case "info":
        let result = try host.first(_internal_getCurrentGroupCallInfo(account: account, reference: ref()))
        return linkedGroupCallJSON(result.map {
            ["participants": $0.participants.map { $0.toInt64() }, "duration": linkedGroupCallJSON($0.duration)]
        })
    case "audioSource":
        return try host.first(_internal_getAudioBroadcastDataSource(account: account, callId: call(), accessHash: hash())) != nil
    case "participants":
        return try linkedGroupCallResult(_internal_getGroupCallParticipants(account: account, reference: ref(),
            offset: linkedGroupCallField(action["offset"]), ssrcs: linkedGroupCallField(action["sources"]),
            limit: linkedGroupCallField(action["limit"]), sortAscending: action["ascending"] as? Bool,
            isStream: linkedGroupCallField(action["stream"])), host: host, value: { value in
                ["next": linkedGroupCallJSON(value.nextParticipantsFetchOffset), "count": value.totalCount, "version": value.version,
                    "ascending": value.sortAscending, "schedule": linkedGroupCallJSON(value.scheduleTimestamp),
                    "participants": value.participants.map(linkedGroupCallParticipant)] as LinkedGroupCallFields
            })
    case "create":
        return try linkedGroupCallResult(_internal_createGroupCall(account: account, peerId: peer(),
            title: action["title"] as? String, scheduleDate: action["schedule"] as? Int32,
            isExternalStream: linkedGroupCallField(action["stream"])), host: host, value: linkedGroupCallInfo)
    case "subscribe":
        return try host.terminal(_internal_toggleScheduledGroupCallSubscription(account: account, peerId: peer(),
            reference: ref(), subscribe: linkedGroupCallField(action["subscribe"])))
    case "activate":
        return try linkedGroupCallResult(_internal_startScheduledGroupCall(account: account, peerId: peer(),
            callId: call(), accessHash: hash()), host: host, value: linkedGroupCallInfo)
    case "saveIdentity":
        return try host.terminal(_internal_updateGroupCallJoinAsPeer(account: account, peerId: peer(),
            joinAs: linkedGroupCallPeer(action["joinAs"])))
    case "discard":
        return try host.terminal(_internal_stopGroupCall(account: account, peerId: (action["peer"] as? Int64).map { PeerId($0) },
            callId: call(), accessHash: hash()))
    case "cache":
        let id = try peer()
        return try host.first(account.postbox.transaction { linkedGroupCallCache($0, peer: id) })
    case "join":
        let admins: [Int64] = try linkedGroupCallField(action["admins"])
        return try linkedGroupCallResult(_internal_joinGroupCall(account: account, peerId: (action["peer"] as? Int64).map { PeerId($0) },
            joinAs: (action["joinAs"] as? Int64).map { PeerId($0) }, callId: call(), reference: ref(),
            isStream: linkedGroupCallField(action["stream"]), streamPeerId: (action["streamPeer"] as? Int64).map { PeerId($0) },
            preferMuted: linkedGroupCallField(action["muted"]), joinPayload: linkedGroupCallField(action["params"]),
            peerAdminIds: .single(admins.map { PeerId($0) }), inviteHash: action["invite"] as? String, generateE2E: nil),
            host: host, value: linkedGroupCallJoined)
    case "createConference":
        return try linkedGroupCallResult(_internal_createConferenceCall(postbox: account.postbox, network: account.network,
            accountPeerId: account.peerId), host: host, value: { ["slug": $0.slug, "link": $0.link, "info": linkedGroupCallInfo($0.callInfo)] })
    case "revoke":
        return try linkedGroupCallResult(_internal_revokeConferenceInviteLink(account: account, reference: ref(),
            link: linkedGroupCallField(action["link"])), host: host, value: linkedGroupCallLinks)
    case "links":
        let value = try host.first(_internal_groupCallInviteLinks(account: account, reference: ref(),
            isConference: linkedGroupCallField(action["conference"])))
        return linkedGroupCallJSON(value.map(linkedGroupCallLinks))
    case "inviteConference":
        return try linkedGroupCallResult(_internal_inviteConferenceCallParticipant(account: account, reference: ref(),
            peerId: peer(), isVideo: linkedGroupCallField(action["video"])), host: host, value: {
                [$0.peerId.toInt64(), $0.namespace, $0.id] as [Any]
            }, error: {
                switch $0 {
                case .generic: return "generic"
                case let .privacy(peer): return ["privacy", linkedGroupCallJSON(peer?.id.toInt64())] as [Any]
                }
            })
    case "invite":
        return try host.terminal(_internal_inviteToGroupCall(account: account, callId: call(), accessHash: hash(), peerId: peer()))
    case "share":
        return try linkedGroupCallResult(_internal_joinGroupCallAsScreencast(account: account, callId: call(), accessHash: hash(),
            joinPayload: linkedGroupCallField(action["params"])), host: host, value: { [$0.endpointId, $0.jsonParams] })
    case "stopShare":
        return try host.terminal(_internal_leaveGroupCallAsScreencast(account: account, callId: call(), accessHash: hash()))
    case "leave":
        return try host.terminal(_internal_leaveGroupCall(account: account, callId: call(), accessHash: hash(), source: linkedGroupCallField(action["source"])))
    case "editTitle":
        return try host.terminal(_internal_editGroupCallTitle(account: account, callId: call(), accessHash: hash(), title: linkedGroupCallField(action["title"])))
    case "credentials":
        return try linkedGroupCallResult(_internal_getGroupCallStreamCredentials(account: account, peerId: peer(),
            isLiveStream: linkedGroupCallField(action["stream"]), revokePreviousCredentials: linkedGroupCallField(action["revoke"])),
            host: host, value: { [$0.url, $0.streamKey] })
    case "checkSources":
        return try host.first(_internal_checkGroupCall(account: account, callId: call(), accessHash: hash(), ssrcs: linkedGroupCallField(action["sources"])))
    case "poll":
        let value = try host.first(_internal_pollConferenceCallBlockchain(network: account.network, reference: ref(),
            subChainId: linkedGroupCallField(action["chain"]), offset: linkedGroupCallField(action["offset"]),
            limit: linkedGroupCallField(action["limit"])))
        return linkedGroupCallJSON(value.map { ["blocks": $0.blocks.map { Array($0) }, "offset": $0.nextOffset] as LinkedGroupCallFields })
    case "remove":
        let mode: String = try linkedGroupCallField(action["mode"])
        let selection: RemoveGroupCallBlockchainParticipantsMode
        switch mode {
        case "kick": selection = .kick
        case "cleanup": selection = .cleanup
        default: throw CocoaError(.featureUnsupported)
        }
        let bytes: [UInt8] = try linkedGroupCallField(action["block"])
        let value = try host.first(_internal_removeGroupCallBlockchainParticipants(account: account, callId: call(), accessHash: hash(),
            mode: selection, participantIds: linkedGroupCallField(action["ids"]), block: Data(bytes)))
        switch value {
        case .success: return "success"
        case .pollBlocksAndRetry: return "pollBlocksAndRetry"
        }
    case "broadcast":
        let bytes: [UInt8] = try linkedGroupCallField(action["block"])
        return try host.terminal(_internal_sendConferenceCallBroadcast(account: account, callId: call(), accessHash: hash(), block: Data(bytes)))
    case "refreshRow":
        return try host.terminal(_internal_refreshInlineGroupCall(account: account, messageId: linkedGroupCallMessageId(action)))
    case "row":
        let id = try linkedGroupCallMessageId(action)
        return try host.first(account.postbox.transaction { linkedGroupCallJSON($0.getMessage(id).map(linkedGroupCallRow)) })
    case "roster":
        let cached: Bool = try linkedGroupCallField(action["cached"])
        let id = try peer()
        let signal = cached ? _internal_cachedGroupCallDisplayAsAvailablePeers(account: account, peerId: id)
            : _internal_groupCallDisplayAsAvailablePeers(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, peerId: id)
        if action["terminal"] as? Bool == true {
            let values = Atomic<[[[Any]]]>(value: [])
            let completed = try host.terminal(signal |> afterNext { items in
                values.modify { $0 + [items.map { [$0.peer.id.toInt64(), linkedGroupCallJSON($0.subscribers)] as [Any] }] }
            })
            return ["completed": completed, "values": values.with { $0 }] as LinkedGroupCallFields
        }
        return try host.first(signal).map { [$0.peer.id.toInt64(), linkedGroupCallJSON($0.subscribers)] as [Any] }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedGroupCalls(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LinkedGroupCallFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try linkedGroupCallField(input["users"])
        try host.seedUsers(users, in: account)
        let peers: [LinkedGroupCallFields] = try linkedGroupCallField(input["peers"])
        let rowFields: [LinkedGroupCallFields] = try linkedGroupCallField(input["rows"])
        let rows = try rowFields.map(linkedGroupCallSeedRow)
        let rosterFields: [LinkedGroupCallFields] = try linkedGroupCallField(input["rosters"])
        let rosters = try rosterFields.map { fields in
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: try linkedGroupCallPeer(fields["peer"]).toInt64())
            let peers: [Int64] = try linkedGroupCallField(fields["peers"])
            let stamp: Int32 = try linkedGroupCallField(fields["timestamp"])
            let entry = CodableEntry(CachedDisplayAsPeers(peerIds: peers.map { PeerId($0) }, timestamp: stamp))
            return (ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupCallDisplayAsPeers, key: key), entry)
        }
        if !peers.isEmpty || !rows.isEmpty || !rosters.isEmpty {
            let error: Error? = try host.first(account.postbox.transaction { tx -> Error? in
                do {
                    for peer in peers { try linkedGroupCallSeedPeer(peer, tx: tx) }
                    if !rows.isEmpty { _ = tx.addMessages(rows, location: .Random) }
                    for (id, entry) in rosters {
                        if let entry { tx.putItemCacheEntry(id: id, entry: entry) }
                    }
                    return nil
                } catch {
                    return error
                }
            })
            if let error { throw error }
        }
        let scripts: [String: [Any]] = try linkedGroupCallField(input["replies"])
        for (method, replies) in scripts {
            engine.enqueue(method, try replies.map { value in
                if let text = value as? String { return .error(text) }
                let bytes: [UInt8] = try linkedGroupCallField(value)
                return .value(Data(bytes))
            })
        }
        let methods: [String] = try linkedGroupCallField(input["methods"])
        let actions: [LinkedGroupCallFields] = try linkedGroupCallField(input["actions"])
        let trace = try actions.map { try linkedGroupCallAction($0, account: account, host: host) }
        result = ["trace": trace, "payloads": Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })]
    }
    return result
}
#endif
