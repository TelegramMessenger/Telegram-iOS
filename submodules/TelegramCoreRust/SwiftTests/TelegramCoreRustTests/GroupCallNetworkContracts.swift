import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let reference = InternalGroupCallReference.id(id: 41, accessHash: 72)
private let inputCall = wireWords(0xd8aa840f) + wireLong(41) + wireLong(72)
private let inputPeer = wireWords(0xdde8a54c) + wireLong(7) + wireLong(1007)
private let discarded = wireWords(0x7780bcb4) + wireLong(41) + wireLong(72) + wireWords(93)

private func stringWire(_ text: String) -> Data {
    let bytes = Data(text.utf8)
    return Data([UInt8(bytes.count)]) + bytes + Data(count: (3 - bytes.count % 4))
}

private var active: Data {
    var result = wireWords(0xefb2b617, 0x3693fe) + wireLong(41) + wireLong(72)
    result += wireWords(8) + stringWire("Town Hall") + wireWords(2, 80, 90, 6, 10)
    return result + wireLong(57) + wireWords(0x59511722) + wireLong(7)
}

private func participant(_ id: Int64, muted: Bool = false) -> Data {
    let sources = wireWords(0xdcb118b7) + stringWire("SIM") + wireVector([wireWords(11), wireWords(12)])
    let video = wireWords(0x67753ac8, 3) + stringWire("cam") + wireVector([sources]) + wireWords(0xfffffffe)
    let head = wireWords(0x2a3dc7ac, muted ? 0x8240 : 0x8045, 0x59511722) + wireLong(id)
    return head + wireWords(7000, 0xffffffff) + video
}

private func callPage(_ call: Data, _ participants: [Data] = []) -> Data {
    wireWords(0x9e727aad) + call + wireVector(participants) + stringWire("") + wireVector([]) + wireVector([])
}

private func participantPage(_ participants: [Data] = []) -> Data {
    let head = wireWords(0xf47751b6, 9) + wireVector(participants) + stringWire("next")
    return head + wireVector([]) + wireVector([]) + wireWords(20)
}

private func updates(_ records: [Data] = []) -> Data {
    wireWords(0x74ae4240) + wireVector(records) + wireVector([]) + wireVector([]) + wireWords(7200, 0)
}

private var callUpdate: Data { wireWords(0x9d2216e0, 0) + active }

private func connection(_ json: String) -> Data {
    wireWords(0x0b783982, 0, 0x7d748d04) + stringWire(json)
}

private func chain(_ id: UInt32, _ body: String, _ offset: UInt32) -> Data {
    wireWords(0xa477288f) + inputCall + wireWords(id) + wireVector([stringWire(body)]) + wireWords(offset)
}

private func invite(_ link: String) -> ScriptedEngine.Reply {
    .value(wireWords(0x204bd158) + stringWire(link))
}

private enum CallResult<T, E> {
    case success(T)
    case failure(E)
}

final class GroupCallNetworkContracts: OfflineAccountCase {
    private func outcome<T, E>(_ signal: Signal<T, E>) throws -> CallResult<T, E> {
        try first(signal |> map { CallResult<T, E>.success($0) }
            |> `catch` { error -> Signal<CallResult<T, E>, NoError> in .single(.failure(error)) })
    }

    private func value<T, E>(_ signal: Signal<T, E>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        switch try outcome(signal) {
        case let .success(item): return item
        case let .failure(error): return try XCTUnwrap(Optional<T>.none, "Unexpected error \(error)", file: file, line: line)
        }
    }

    func testSummaryResolvesReferencesFiltersMissingPeersAndReportsDiscardDuration() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let invalid = [
                InternalGroupCallReference.message(id: .init(peerId: PeerId(7), namespace: Namespaces.Message.Local, id: 42)),
                .message(id: .init(peerId: .init(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(3)), namespace: Namespaces.Message.Cloud, id: 42))
            ]
            for ref in invalid {
                XCTAssertFalse(try terminal(_internal_getCurrentGroupCall(account: account, reference: ref)))
                XCTAssertNil(try first(_internal_getCurrentGroupCallInfo(account: account, reference: ref)))
            }
            XCTAssertTrue(engine.payloads("phone.getGroupCall").isEmpty)
            let page = callPage(active, [participant(7), participant(8)])
            let link = InternalGroupCallReference.link(slug: "room")
            let message = InternalGroupCallReference.message(id: .init(peerId: PeerId(7), namespace: Namespaces.Message.Cloud, id: 42))
            engine.enqueue("phone.getGroupCall", [.value(page), .value(callPage(discarded)), .error("INVALID"),
                .value(page), .value(callPage(discarded)), .error("INVALID"), .value(callPage(discarded)), .error("INVALID")])
            let summary = try XCTUnwrap(value(_internal_getCurrentGroupCall(account: account, reference: reference)))
            XCTAssertEqual(summary.topParticipants.compactMap { $0.peer?.id }, [PeerId(7)])
            let info = summary.info
            XCTAssertEqual(info.participantCount, 8)
            XCTAssertEqual(info.streamDcId, 2)
            XCTAssertEqual(info.title, "Town Hall")
            XCTAssertEqual(info.scheduleTimestamp, 90)
            XCTAssertEqual(info.recordingStartTimestamp, 80)
            XCTAssertEqual(info.unmutedVideoLimit, 6)
            XCTAssertEqual(info.defaultSendAs, PeerId(7))
            XCTAssertEqual(info.messagesAreEnabled, .init(isEnabled: true, canChange: true, sendPaidMessagesStars: 57))
            XCTAssertEqual(info.defaultParticipantsAreMuted, .init(isMuted: true, canChange: true))
            XCTAssertTrue(info.sortAscending && info.isCreator && info.isStream && info.isVideoEnabled && info.subscribedToScheduled)
            XCTAssertNil(try value(_internal_getCurrentGroupCall(account: account, reference: link)))
            XCTAssertFalse(try terminal(_internal_getCurrentGroupCall(account: account, reference: message)))
            let live = try XCTUnwrap(first(_internal_getCurrentGroupCallInfo(account: account, reference: message)))
            XCTAssertNil(live.duration)
            XCTAssertEqual(live.participants, [PeerId(7)])
            let ended = try XCTUnwrap(first(_internal_getCurrentGroupCallInfo(account: account, reference: link)))
            XCTAssertEqual(ended.duration, 93)
            XCTAssertTrue(ended.participants.isEmpty)
            XCTAssertNil(try first(_internal_getCurrentGroupCallInfo(account: account, reference: reference)))
            for _ in 0 ..< 2 {
                XCTAssertNil(try first(_internal_getAudioBroadcastDataSource(account: account, callId: 41, accessHash: 72)))
            }
            let slug = wireWords(0xfe06823f) + stringWire("room")
            let msg = wireWords(0x8c10603f, 42)
            let refs = [inputCall, slug, msg, msg, slug, inputCall, inputCall, inputCall]
            XCTAssertEqual(engine.payloads("phone.getGroupCall"), refs.map { wireWords(0x041845db) + $0 + wireWords(4) })
        }
    }

    func testParticipantsPagingMuteRulesAndStreamFallback() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8], in: account)
            let page = callPage(active, [participant(7)])
            engine.enqueue("phone.getGroupCall", Array(repeating: .value(page), count: 4))
            engine.enqueue("phone.getGroupParticipants", [.value(participantPage([participant(7), participant(8, muted: true)])),
                .value(participantPage()), .error("FAILED"), .error("FAILED")])
            func fetch(_ stream: Bool) -> Signal<GroupCallParticipantsContext.State, GetGroupCallParticipantsError> {
                _internal_getGroupCallParticipants(account: account, reference: reference, offset: "abc", ssrcs: [.max], limit: 30, sortAscending: false, isStream: stream)
            }
            let state = try value(fetch(false))
            XCTAssertEqual(state.nextParticipantsFetchOffset, "next")
            XCTAssertEqual(state.totalCount, 9)
            XCTAssertEqual(state.version, 20)
            XCTAssertFalse(state.sortAscending)
            XCTAssertEqual(state.scheduleTimestamp, 90)
            XCTAssertEqual(state.participants.count, 2)
            let firstPeer = try XCTUnwrap(state.participants.first { $0.peer?.id == PeerId(7) })
            XCTAssertEqual(firstPeer.ssrc, UInt32.max)
            XCTAssertEqual(firstPeer.muteState?.canUnmute, true)
            XCTAssertTrue(firstPeer.joinedVideo)
            let video = try XCTUnwrap(firstPeer.videoDescription)
            XCTAssertEqual(video.endpointId, "cam")
            XCTAssertEqual(video.audioSsrc, UInt32.max - 1)
            XCTAssertTrue(video.isPaused)
            XCTAssertEqual(video.ssrcGroups.first?.ssrcs, [11, 12])
            let secondPeer = try XCTUnwrap(state.participants.first { $0.peer?.id == PeerId(8) })
            XCTAssertEqual(secondPeer.muteState?.mutedByYou, true)
            XCTAssertNil(secondPeer.videoDescription)
            XCTAssertNil(try value(fetch(false)).nextParticipantsFetchOffset)
            let fallback = try value(fetch(true))
            XCTAssertEqual(fallback.participants.compactMap { $0.peer?.id }, [PeerId(7)])
            XCTAssertEqual(fallback.totalCount, 0)
            XCTAssertEqual(fallback.version, 0)
            XCTAssertNil(fallback.nextParticipantsFetchOffset)
            XCTAssertFalse(try terminal(fetch(false)))
            let prefix = wireWords(0xc558d8ab) + inputCall + wireVector([]) + wireVector([wireWords(.max)])
            XCTAssertEqual(engine.payloads("phone.getGroupParticipants"), Array(repeating: prefix + stringWire("abc") + wireWords(30), count: 4))
        }
    }

    func testCreationErrorsScheduledActivationAndDiscardUpdateGroupCache() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(51))
            let chat = wireWords(0x41cbf256, 0x01800001) + wireLong(51) + stringWire("Team") + wireWords(0x37c1011c, 32, 100, 1)
            let peers = wireWords(0xafe5623f) + wireVector([]) + wireVector([chat]) + wireVector([])
            engine.enqueue("phone.getGroupCallJoinAs", [.value(peers), .error("INVALID")])
            let load = _internal_groupCallDisplayAsAvailablePeers(accountPeerId: account.peerId, network: account.network, postbox: account.postbox, peerId: PeerId(7))
            let found = try first(load)
            XCTAssertEqual(found.first?.peer.id, group)
            XCTAssertEqual(found.first?.subscribers, 32)
            XCTAssertTrue(try first(load).isEmpty)
            _ = try first(account.postbox.transaction { transaction in
                transaction.updatePeerCachedData(peerIds: [group], update: { _, _ in CachedGroupData() })
            })
            func cache() throws -> CachedGroupData {
                try XCTUnwrap(first(account.postbox.transaction { $0.getPeerCachedData(peerId: group) as? CachedGroupData }))
            }
            let success = ScriptedEngine.Reply.value(updates([connection("{}"), callUpdate]))
            let noCall = ScriptedEngine.Reply.value(updates([connection("{}")]))
            let failed = ScriptedEngine.Reply.error("INVALID")
            engine.enqueue("phone.createGroupCall", [.error("ANONYMOUS_CALLS_DISABLED"), .error("SCHEDULE_DATE_TOO_LATE"), failed, noCall, success])
            func create(_ peer: PeerId) -> Signal<GroupCallInfo, CreateGroupCallError> {
                _internal_createGroupCall(account: account, peerId: peer, title: "Town Hall", scheduleDate: 90, isExternalStream: true)
            }
            guard case .failure(.generic) = try outcome(create(PeerId(999))) else { return XCTFail() }
            guard case .failure(.anonymousNotAllowed) = try outcome(create(group)) else { return XCTFail() }
            guard case .failure(.scheduledTooLate) = try outcome(create(group)) else { return XCTFail() }
            for _ in 0 ..< 2 {
                guard case .failure(.generic) = try outcome(create(group)) else { return XCTFail() }
            }
            XCTAssertNil(try cache().activeCall)
            XCTAssertEqual(try value(create(group)).id, 41)
            XCTAssertEqual(try cache().activeCall?.scheduleTimestamp, 90)
            XCTAssertEqual(try cache().activeCall?.subscribedToScheduled, true)
            let payloads = engine.payloads("phone.createGroupCall")
            XCTAssertEqual(payloads.count, 5)
            for payload in payloads {
                XCTAssertEqual(payload.prefix(8), wireWords(0x48cdc6d8, 7))
                XCTAssertEqual(payload.dropFirst(24), stringWire("Town Hall") + wireWords(90))
            }
            engine.enqueue("phone.toggleGroupCallStartSubscription", [failed, noCall, success])
            engine.enqueue("phone.startScheduledGroupCall", [failed, noCall, success])
            for ok in [false, false, true] {
                XCTAssertEqual(try terminal(_internal_toggleScheduledGroupCallSubscription(account: account, peerId: group, reference: reference, subscribe: ok)), ok)
                XCTAssertEqual(try terminal(_internal_startScheduledGroupCall(account: account, peerId: group, callId: 41, accessHash: 72)), ok)
            }
            XCTAssertEqual(try cache().activeCall?.id, 41)
            XCTAssertNil(try cache().activeCall?.scheduleTimestamp)
            XCTAssertEqual(try cache().activeCall?.subscribedToScheduled, false)
            engine.enqueue("phone.saveDefaultGroupCallJoinAs", [failed, .value(wireWords(0x997275b5))])
            XCTAssertFalse(try terminal(_internal_updateGroupCallJoinAsPeer(account: account, peerId: group, joinAs: PeerId(999))))
            for ok in [false, true] {
                XCTAssertEqual(try terminal(_internal_updateGroupCallJoinAsPeer(account: account, peerId: group, joinAs: PeerId(7))), ok)
                XCTAssertEqual(try cache().callJoinPeerId, ok ? PeerId(7) : nil)
            }
            engine.enqueue("phone.discardGroupCall", [failed, .value(updates())])
            for ok in [false, true] {
                XCTAssertEqual(try terminal(_internal_stopGroupCall(account: account, peerId: group, callId: 41, accessHash: 72)), ok)
                XCTAssertEqual(try cache().activeCall == nil, ok)
            }
            let updated = try XCTUnwrap(first(account.postbox.transaction { $0.getPeer(group) as? TelegramGroup }))
            XCTAssertFalse(updated.flags.contains(.hasVoiceChat))
            XCTAssertFalse(updated.flags.contains(.hasActiveVoiceChat))
        }
    }

    private func join(_ account: Account, as peer: PeerId? = nil) -> Signal<JoinGroupCallResult, JoinGroupCallError> {
        _internal_joinGroupCall(account: account, peerId: PeerId(7), joinAs: peer, callId: 41, reference: reference,
            isStream: false, streamPeerId: nil, preferMuted: true, joinPayload: "{}", peerAdminIds: .single([PeerId(7)]),
            inviteHash: "pass", generateE2E: nil)
    }

    func testJoinMapsErrorsAndRetriesChainConflictsWithoutFetchingParticipants() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            engine.enqueue("phone.joinGroupCall", [.error("GROUPCALL_ANONYMOUS_FORBIDDEN"), .error("GROUPCALL_PARTICIPANTS_TOO_MUCH"),
                .error("JOIN_AS_PEER_INVALID"), .error("GROUPCALL_INVALID"), .error("CONF_WRITE_CHAIN_INVALID_1"), .error("OTHER")])
            guard case .failure(.generic) = try outcome(join(account, as: PeerId(999))) else { return XCTFail() }
            guard case .failure(.anonymousNotAllowed) = try outcome(join(account)) else { return XCTFail() }
            guard case .failure(.tooManyParticipants) = try outcome(join(account)) else { return XCTFail() }
            guard case .failure(.invalidJoinAsPeer) = try outcome(join(account, as: PeerId(7))) else { return XCTFail() }
            for _ in 0 ..< 2 {
                guard case .failure(.generic) = try outcome(join(account)) else { return XCTFail() }
            }
            let prefix = wireWords(0x8fb53057, 7) + inputCall
            let suffix = stringWire("pass") + wireWords(0x7d748d04) + stringWire("{}")
            let normal = prefix + wireWords(0x7da07ec9) + suffix
            XCTAssertEqual(engine.payloads("phone.joinGroupCall"), [normal, normal, prefix + inputPeer + suffix, normal, normal, normal])
            XCTAssertTrue(engine.payloads("phone.getGroupParticipants").isEmpty)
        }
    }

    func testJoinMergesParticipantUpdatesAndSelectsConnectionMode() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8], in: account)
            let extra = wireWords(0xf2ebdb4e) + inputCall + wireVector([participant(7), participant(8, muted: true), participant(9)]) + wireWords(21)
            let modes = ["{}", "{\"stream\":true,\"rtmp\":true}", "bad"]
            engine.enqueue("phone.getGroupCall", Array(repeating: .value(callPage(active)), count: 4))
            engine.enqueue("phone.getGroupParticipants", Array(repeating: .value(participantPage([participant(7)])), count: 4))
            engine.enqueue("phone.joinGroupCall", [.value(updates([callUpdate]))])
            XCTAssertFalse(try terminal(join(account)))
            for (index, json) in modes.enumerated() {
                engine.enqueue("phone.joinGroupCall", [.value(updates([callUpdate, connection(json), extra, chain(0, "A", 5), chain(1, "B", 9)]))])
                let joined = try value(join(account))
                XCTAssertEqual(joined.jsonParams, json)
                XCTAssertEqual(joined.callInfo.accessHash, 72)
                XCTAssertEqual(joined.state.adminIds, [PeerId(7)])
                XCTAssertEqual(joined.state.title, "Town Hall")
                XCTAssertEqual(joined.state.recordingStartTimestamp, 80)
                XCTAssertEqual(joined.state.messagesAreEnabled.sendPaidMessagesStars, 57)
                XCTAssertEqual(joined.state.participants.compactMap { $0.peer?.id }.sorted(), [PeerId(7), PeerId(8)])
                XCTAssertEqual(joined.e2eState?.subChain0.offset, 5)
                XCTAssertEqual(joined.e2eState?.subChain1.blocks, [Data([66])])
                switch joined.connectionMode {
                case .rtc: XCTAssertEqual(index, 0)
                case let .broadcast(external):
                    XCTAssertNotEqual(index, 0)
                    XCTAssertEqual(external, index == 1)
                }
            }
        }
    }

    func testConferenceCreationAndRevocationRequireSpeakerInvite() throws {
        try withAccount { account, engine in
            let create = _internal_createConferenceCall(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)
            let success = ScriptedEngine.Reply.value(updates([callUpdate]))
            let failed = ScriptedEngine.Reply.error("INVALID")
            engine.enqueue("phone.createConferenceCall", [failed, .value(updates()), .value(updates([wireWords(0x9d2216e0, 0) + discarded])), success, success])
            engine.enqueue("phone.exportGroupCallInvite", [failed, invite("https://t.me/call/room"), failed, invite("replaced")])
            for _ in 0 ..< 4 { XCTAssertFalse(try terminal(create)) }
            let created = try value(create)
            XCTAssertEqual(created.slug, "room")
            XCTAssertEqual(created.link, "https://t.me/call/room")
            XCTAssertEqual(created.callInfo.id, 41)
            engine.enqueue("phone.toggleGroupCallSettings", [failed, .value(updates()), .value(updates())])
            let revoke = _internal_revokeConferenceInviteLink(account: account, reference: reference, link: created.link)
            XCTAssertFalse(try terminal(revoke))
            XCTAssertFalse(try terminal(revoke))
            let links = try value(revoke)
            XCTAssertEqual(links.listenerLink, "replaced")
            XCTAssertEqual(links.speakerLink, "replaced")
            XCTAssertEqual(engine.payloads("phone.exportGroupCallInvite"), Array(repeating: wireWords(0xe6aa647f, 1) + inputCall, count: 4))
            XCTAssertEqual(engine.payloads("phone.toggleGroupCallSettings"), Array(repeating: wireWords(0x974392f2, 2) + inputCall, count: 3))
        }
    }

    func testIndependentInvitePermissionsAndPrivacyFailures() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let failed = ScriptedEngine.Reply.error("INVALID")
            engine.enqueue("phone.exportGroupCallInvite", [invite("listen"), invite("speak"), invite("restricted"), failed, failed, invite("unused")])
            let fetch = _internal_groupCallInviteLinks(account: account, reference: .link(slug: "public"), isConference: false)
            let links = try XCTUnwrap(first(fetch))
            XCTAssertEqual(links.listenerLink, "listen")
            XCTAssertEqual(links.speakerLink, "speak")
            let restricted = try XCTUnwrap(first(fetch))
            XCTAssertEqual(restricted.listenerLink, "restricted")
            XCTAssertNil(restricted.speakerLink)
            XCTAssertNil(try first(fetch))
            engine.enqueue("phone.inviteConferenceCallParticipant", [.error("USER_PRIVACY_RESTRICTED"), failed, .value(updates())])
            let ref = InternalGroupCallReference.message(id: .init(peerId: PeerId(7), namespace: Namespaces.Message.Cloud, id: 91))
            let call = _internal_inviteConferenceCallParticipant(account: account, reference: ref, peerId: PeerId(7), isVideo: true)
            guard case let .failure(.privacy(peer)) = try outcome(call) else { return XCTFail() }
            XCTAssertEqual(peer?.id, PeerId(7))
            for _ in 0 ..< 2 {
                guard case .failure(.generic) = try outcome(call) else { return XCTFail() }
            }
            XCTAssertFalse(try terminal(_internal_inviteConferenceCallParticipant(account: account, reference: ref, peerId: PeerId(8), isVideo: false)))
            let user = wireWords(0xf21158c6) + wireLong(7) + wireLong(1007)
            XCTAssertEqual(engine.payloads("phone.inviteConferenceCallParticipant"), Array(repeating: wireWords(0xbcf22685, 1, 0x8c10603f, 91) + user, count: 3))
            engine.enqueue("phone.inviteToGroupCall", [failed, .value(updates())])
            for (peer, expected) in [(Int64(8), false), (7, false), (7, true)] {
                XCTAssertEqual(try terminal(_internal_inviteToGroupCall(account: account, callId: 41, accessHash: 72, peerId: PeerId(peer))), expected)
            }
            XCTAssertEqual(engine.payloads("phone.inviteToGroupCall"), Array(repeating: wireWords(0x7b393160) + inputCall + wireVector([user]), count: 2))
        }
    }

    func testScreenShareRejectsMissingEndpointAndLeavePropagatesErrors() throws {
        try withAccount { account, engine in
            let json = "{\"video\":{\"endpoint\":\"desk\"}}"
            let failed = ScriptedEngine.Reply.error("INVALID")
            let ok = ScriptedEngine.Reply.value(updates())
            engine.enqueue("phone.joinGroupCallPresentation", [failed, .value(updates([callUpdate])), .value(updates([connection("bad")])),
                .value(updates([connection("{\"video\":{}}")])), .value(updates([connection(json)]))])
            let share = _internal_joinGroupCallAsScreencast(account: account, callId: 41, accessHash: 72, joinPayload: "{}")
            for _ in 0 ..< 4 { XCTAssertFalse(try terminal(share)) }
            let screen = try value(share)
            XCTAssertEqual(screen.endpointId, "desk")
            XCTAssertEqual(screen.jsonParams, json)
            for method in ["phone.leaveGroupCallPresentation", "phone.leaveGroupCall", "phone.editGroupCallTitle"] {
                engine.enqueue(method, [failed, ok])
            }
            for success in [false, true] {
                XCTAssertEqual(try terminal(_internal_leaveGroupCallAsScreencast(account: account, callId: 41, accessHash: 72)), success)
                XCTAssertEqual(try terminal(_internal_leaveGroupCall(account: account, callId: 41, accessHash: 72, source: .max)), success)
                XCTAssertEqual(try terminal(_internal_editGroupCallTitle(account: account, callId: 41, accessHash: 72, title: "新")), success)
            }
            XCTAssertEqual(engine.payloads("phone.leaveGroupCall"), Array(repeating: wireWords(0x500377f9) + inputCall + wireWords(.max), count: 2))
            XCTAssertEqual(engine.payloads("phone.editGroupCallTitle"), Array(repeating: wireWords(0x1ca6ac0a) + inputCall + stringWire("新"), count: 2))
        }
    }

    func testStreamCredentialsRevokeFlagsAndUnsignedSourceChecks() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let failed = ScriptedEngine.Reply.error("INVALID")
            let result = wireWords(0x2dbf3432) + stringWire("rtmp://fixture") + stringWire("key")
            engine.enqueue("phone.getGroupCallStreamRtmpUrl", [failed, .value(result)])
            for id in [8, 7] as [Int64] {
                XCTAssertFalse(try terminal(_internal_getGroupCallStreamCredentials(account: account, peerId: PeerId(id), isLiveStream: false, revokePreviousCredentials: false)))
            }
            let credentials = try value(_internal_getGroupCallStreamCredentials(account: account, peerId: PeerId(7), isLiveStream: true, revokePreviousCredentials: true))
            XCTAssertEqual(credentials.url, "rtmp://fixture")
            XCTAssertEqual(credentials.streamKey, "key")
            XCTAssertEqual(engine.payloads("phone.getGroupCallStreamRtmpUrl"), [
                wireWords(0x5af4c73a, 0) + inputPeer + wireWords(0xbc799737), wireWords(0x5af4c73a, 1) + inputPeer + wireWords(0x997275b5)
            ])
            let sources = wireVector([wireWords(.max), wireWords(0x80000000), wireWords(0)])
            engine.enqueue("phone.checkGroupCall", [.value(sources), failed])
            let check = _internal_checkGroupCall(account: account, callId: 41, accessHash: 72, ssrcs: [.max, 0x80000000, 0])
            XCTAssertEqual(try first(check), [.max, 0x80000000, 0])
            XCTAssertEqual(try first(check), [])
            XCTAssertEqual(engine.payloads("phone.checkGroupCall"), Array(repeating: wireWords(0xb59cf977) + inputCall + sources, count: 2))
        }
    }

    func testConferencePollFiltersSubchainsAndRemovalDistinguishesRetry() throws {
        try withAccount { account, engine in
            let failed = ScriptedEngine.Reply.error("INVALID")
            let ok = ScriptedEngine.Reply.value(updates())
            let mixed = updates([chain(1, "a", 4), callUpdate, chain(0, "x", 5), chain(1, "b", 9)])
            engine.enqueue("phone.getGroupCallChainBlocks", [failed, .value(updates([chain(0, "x", 5)])), .value(mixed)])
            let poll = _internal_pollConferenceCallBlockchain(network: account.network, reference: reference, subChainId: 1, offset: -1, limit: 20)
            XCTAssertNil(try first(poll))
            XCTAssertNil(try first(poll))
            let page = try XCTUnwrap(first(poll))
            XCTAssertEqual(page.blocks, [Data([97]), Data([98])])
            XCTAssertEqual(page.nextOffset, 9)
            let request = wireWords(0xee9f88a6) + inputCall + wireWords(1, .max, 20)
            XCTAssertEqual(engine.payloads("phone.getGroupCallChainBlocks"), Array(repeating: request, count: 3))
            engine.enqueue("phone.deleteConferenceCallParticipants", [ok, failed])
            func remove(_ mode: RemoveGroupCallBlockchainParticipantsMode) throws -> RemoveGroupCallBlockchainParticipantsResult {
                try first(_internal_removeGroupCallBlockchainParticipants(account: account, callId: 41, accessHash: 72, mode: mode, participantIds: [8, 7], block: Data([65])))
            }
            guard case .success = try remove(.kick) else { return XCTFail() }
            guard case .pollBlocksAndRetry = try remove(.cleanup) else { return XCTFail() }
            let suffix = inputCall + wireVector([wireLong(8), wireLong(7)]) + stringWire("A")
            XCTAssertEqual(engine.payloads("phone.deleteConferenceCallParticipants"), [wireWords(0x8ca60525, 2) + suffix, wireWords(0x8ca60525, 1) + suffix])
            engine.enqueue("phone.sendConferenceCallBroadcast", [failed, ok])
            XCTAssertTrue(try terminal(_internal_sendConferenceCallBroadcast(account: account, callId: 41, accessHash: 72, block: Data([65]))))
            XCTAssertEqual(engine.payloads("phone.sendConferenceCallBroadcast"), Array(repeating: wireWords(0xc6701900) + inputCall + stringWire("A"), count: 2))
        }
    }

    func testInlineRefreshReplacesOnlyConferenceDurationsInStoredMessage() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8, 9], in: account)
            let id = MessageId(peerId: PeerId(7), namespace: Namespaces.Message.Cloud, id: 601)
            let first = TelegramMediaActionType.ConferenceCall(callId: 41, duration: 38, flags: [.isVideo, .isActive], otherParticipants: [PeerId(8), PeerId(9)])
            let second = TelegramMediaActionType.ConferenceCall(callId: 42, duration: 16, flags: [.isMissed], otherParticipants: [PeerId(9)])
            let message = StoreMessage(
                id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 7050,
                flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(8),
                text: "Meeting record", attributes: [TextEntitiesMessageAttribute(entities: [.init(range: 0 ..< 7, type: .Bold)])],
                media: [TelegramMediaAction(action: .conferenceCall(first)), TelegramMediaAction(action: .historyCleared),
                    TelegramMediaAction(action: .conferenceCall(second))]
            )
            _ = try self.first(account.postbox.transaction { $0.addMessages([message], location: .Random) })
            let method = "phone.getGroupCall"
            engine.enqueue(method, [.value(callPage(discarded)), .value(callPage(active)), .value(callPage(discarded)), .error("GROUPCALL_INVALID")])

            for duration in [93, nil, 93, nil] as [Int32?] {
                XCTAssertTrue(try terminal(_internal_refreshInlineGroupCall(account: account, messageId: id)))
                let stored = try XCTUnwrap(self.first(account.postbox.transaction { $0.getMessage(id) }))
                let actions = stored.media.compactMap { ($0 as? TelegramMediaAction)?.action }
                XCTAssertEqual(actions.count, 3)
                guard actions.count == 3, case .historyCleared = actions[1],
                      case let .conferenceCall(leading) = actions[0], case let .conferenceCall(trailing) = actions[2] else {
                    return XCTFail("Expected conference calls and the untouched service action")
                }
                XCTAssertEqual(leading, .init(callId: 41, duration: duration, flags: [.isVideo, .isActive], otherParticipants: [PeerId(8), PeerId(9)]))
                XCTAssertEqual(trailing, .init(callId: 42, duration: duration, flags: [.isMissed], otherParticipants: [PeerId(9)]))
                XCTAssertEqual(stored.text, "Meeting record")
                XCTAssertEqual(stored.timestamp, 7050)
                XCTAssertEqual(stored.author?.id, PeerId(8))
                XCTAssertEqual((stored.attributes.first as? TextEntitiesMessageAttribute)?.entities, [.init(range: 0 ..< 7, type: .Bold)])
            }
            XCTAssertEqual(engine.payloads(method), Array(repeating: wireWords(0x041845db, 0x8c10603f, 601, 4), count: 4))
        }
    }

    func testChannelCallCacheTracksSummarySubscriptionActivationAndDiscard() throws {
        try withAccount { account, engine in
            let channel = networkChannel(61, flags: [.isVerified, .hasVoiceChat, .hasActiveVoiceChat])
            let saveTitle = "Town Hall"
            let method = "phone.getGroupCall"
            let call = CachedChannelData.ActiveCall(id: 65, accessHash: 75, title: "Cached", scheduleTimestamp: 75, subscribedToScheduled: true, isStream: false)
            try seedNetworkChannel(channel, activeCall: call, joinAs: PeerId(7), in: account)
            engine.enqueue(method, [.value(callPage(active)), .value(callPage(discarded))])
            XCTAssertEqual(try value(_internal_getCurrentGroupCall(account: account, reference: reference, peerId: channel.id))?.info.title, saveTitle)
            let populated = try XCTUnwrap(channelCallCache(channel.id, in: account).activeCall)
            XCTAssertEqual(populated.id, 41)
            XCTAssertEqual(populated.accessHash, 72)
            XCTAssertEqual(populated.title, saveTitle)
            XCTAssertEqual(populated.scheduleTimestamp, 90)
            XCTAssertTrue(populated.subscribedToScheduled)
            XCTAssertEqual(populated.isStream, true)
            XCTAssertNil(try value(_internal_getCurrentGroupCall(account: account, reference: reference, peerId: channel.id)))
            XCTAssertEqual(try channelCallCache(channel.id, in: account).activeCall?.id, 41)

            let scheduledOff = wireWords(0xefb2b617, 0x80) + wireLong(41) + wireLong(72) + wireWords(2, 90, 4, 10)
            let updated = wireWords(0x9d2216e0, 0) + scheduledOff
            let subscriptionMethod = "phone.toggleGroupCallStartSubscription"
            engine.enqueue(subscriptionMethod, [.value(updates([updated]))])
            XCTAssertTrue(try terminal(_internal_toggleScheduledGroupCallSubscription(account: account, peerId: channel.id, reference: reference, subscribe: false)))
            XCTAssertEqual(try channelCallCache(channel.id, in: account).activeCall?.subscribedToScheduled, false)
            XCTAssertEqual(try channelCallCache(channel.id, in: account).activeCall?.scheduleTimestamp, 90)

            let activationMethod = "phone.startScheduledGroupCall"
            engine.enqueue(activationMethod, [.value(updates([callUpdate]))])
            XCTAssertEqual(try value(_internal_startScheduledGroupCall(account: account, peerId: channel.id, callId: 41, accessHash: 72)).id, 41)
            let live = try XCTUnwrap(channelCallCache(channel.id, in: account).activeCall)
            XCTAssertNil(live.scheduleTimestamp)
            XCTAssertFalse(live.subscribedToScheduled)
            engine.enqueue("phone.discardGroupCall", [.value(updates())])
            XCTAssertTrue(try terminal(_internal_stopGroupCall(account: account, peerId: channel.id, callId: 41, accessHash: 72)))
            let ended = try channelCallCache(channel.id, in: account)
            XCTAssertNil(ended.activeCall)
            XCTAssertNil(ended.callJoinPeerId)
            XCTAssertEqual(ended.about, "Channel about")
            let stored = try self.first(account.postbox.transaction { $0.getPeer(channel.id) as? TelegramChannel })
            XCTAssertEqual(stored?.flags, [.isVerified])
            XCTAssertEqual(engine.payloads(method), Array(repeating: wireWords(0x041845db) + inputCall + wireWords(4), count: 2))
            XCTAssertEqual(engine.payloads(subscriptionMethod), [wireWords(0x219c34e6) + inputCall + wireWords(0xbc799737)])
            XCTAssertEqual(engine.payloads(activationMethod), [wireWords(0x5680e342) + inputCall])
            XCTAssertEqual(engine.payloads("phone.discardGroupCall"), [wireWords(0x7a777135) + inputCall])
        }
    }

    func testChannelJoinFailureClearsOnlyRelevantCachedFieldsThenStreamJoinUsesCreatorPermissions() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8], in: account)
            let channel = networkChannel(71, flags: [.isCreator])
            let cached = CachedChannelData.ActiveCall(id: 41, accessHash: 72, title: "Cached", scheduleTimestamp: 80, subscribedToScheduled: false, isStream: false)
            try seedNetworkChannel(channel, activeCall: cached, joinAs: PeerId(7), in: account)
            let joinMethod = "phone.joinGroupCall"
            engine.enqueue(joinMethod, [.error("JOIN_AS_PEER_INVALID"), .error("GROUPCALL_INVALID"), .error("GROUPCALL_INVALID")])
            func open(call: Int64, joinAs: PeerId?, peer: PeerId?, streamPeer: PeerId? = nil) -> Signal<JoinGroupCallResult, JoinGroupCallError> {
                _internal_joinGroupCall(account: account, peerId: peer, joinAs: joinAs, callId: call,
                    reference: .id(id: call, accessHash: 72), isStream: streamPeer != nil, streamPeerId: streamPeer,
                    preferMuted: false, joinPayload: "{}", peerAdminIds: .single([PeerId(8)]), generateE2E: nil)
            }
            guard case .failure(.invalidJoinAsPeer) = try outcome(open(call: 41, joinAs: PeerId(7), peer: channel.id)) else {
                return XCTFail("Expected invalid join identity")
            }
            XCTAssertNil(try channelCallCache(channel.id, in: account).callJoinPeerId)
            XCTAssertEqual(try channelCallCache(channel.id, in: account).activeCall?.id, 41)
            XCTAssertFalse(try terminal(open(call: 99, joinAs: nil, peer: channel.id)))
            XCTAssertEqual(try channelCallCache(channel.id, in: account).activeCall?.id, 41)
            XCTAssertFalse(try terminal(open(call: 41, joinAs: nil, peer: channel.id)))
            XCTAssertNil(try channelCallCache(channel.id, in: account).activeCall)

            engine.enqueue(joinMethod, [.value(updates([callUpdate, connection("{\"stream\":true}")]))])
            engine.enqueue("phone.getGroupCall", [.value(callPage(active))])
            engine.enqueue("phone.getGroupParticipants", [.value(participantPage([participant(8)]))])
            let stream = try value(open(call: 41, joinAs: nil, peer: nil, streamPeer: channel.id))
            guard case .broadcast(isExternalStream: false) = stream.connectionMode else {
                return XCTFail("Expected an internal broadcast connection")
            }
            XCTAssertTrue(stream.state.isCreator)
            XCTAssertEqual(stream.state.adminIds, [PeerId(8), account.peerId])
            XCTAssertEqual(stream.state.participants.compactMap { $0.peer?.id }, [PeerId(8)])
            XCTAssertNil(try channelCallCache(channel.id, in: account).activeCall)

            let header = wireWords(0x8fb53057, 4)
            let payload = wireWords(0x7d748d04) + stringWire("{}")
            let own = wireWords(0x7da07ec9)
            let staleReference = wireWords(0xd8aa840f) + wireLong(99) + wireLong(72)
            let selected = header + inputCall + inputPeer + payload
            let stale = header + staleReference + own + payload
            let selfJoin = header + inputCall + own + payload
            XCTAssertEqual(engine.payloads(joinMethod), [selected, stale, selfJoin, selfJoin])
        }
    }

    func testSaveChannelJoinIdentityUsesSelectedPeerAndPreservesCacheOnRPCError() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let target = networkChannel(81, flags: [])
            let identity = networkChannel(82, flags: [])
            try seedNetworkChannel(target, activeCall: nil, joinAs: nil, in: account)
            try seedNetworkChannel(identity, activeCall: nil, joinAs: nil, in: account)
            let method = "phone.saveDefaultGroupCallJoinAs"
            engine.enqueue(method, [.value(wireWords(0xbc799737)), .error("JOIN_AS_PEER_INVALID"), .value(wireWords(0x997275b5))])
            XCTAssertTrue(try terminal(_internal_updateGroupCallJoinAsPeer(account: account, peerId: target.id, joinAs: identity.id)))
            XCTAssertEqual(try channelCallCache(target.id, in: account).callJoinPeerId, identity.id)
            XCTAssertFalse(try terminal(_internal_updateGroupCallJoinAsPeer(account: account, peerId: target.id, joinAs: PeerId(7))))
            XCTAssertEqual(try channelCallCache(target.id, in: account).callJoinPeerId, identity.id)
            XCTAssertTrue(try terminal(_internal_updateGroupCallJoinAsPeer(account: account, peerId: target.id, joinAs: PeerId(7))))
            XCTAssertEqual(try channelCallCache(target.id, in: account).callJoinPeerId, PeerId(7))
            let header = wireWords(0x575e1f8c, 0x27bcbbfc) + wireLong(81) + wireLong(1081)
            let identityInput = wireWords(0x27bcbbfc) + wireLong(82) + wireLong(1082)
            XCTAssertEqual(engine.payloads(method), [header + identityInput, header + inputPeer, header + inputPeer])
        }
    }

    func testConferenceInviteFetchRequestsOnlySpeakerLink() throws {
        try withAccount { account, engine in
            let method = "phone.exportGroupCallInvite"
            let query = _internal_groupCallInviteLinks(account: account, reference: .link(slug: "room"), isConference: true)
            engine.enqueue(method, [.error("GROUPCALL_INVALID"), invite("https://t.me/call/room")])
            XCTAssertNil(try first(query))
            let links = try XCTUnwrap(first(query))
            XCTAssertEqual(links.listenerLink, "https://t.me/call/room")
            XCTAssertEqual(links.speakerLink, "https://t.me/call/room")
            let expected = wireWords(0xe6aa647f, 1, 0xfe06823f) + stringWire("room")
            XCTAssertEqual(engine.payloads(method), [expected, expected])
        }
    }

    func testDisplayAsRefreshesExpiredRosterAndReadingCacheUsesMemberSummary() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let identity = networkChannel(91, flags: [])
            try seedNetworkChannel(identity, activeCall: nil, joinAs: nil, in: account)
            let key = ValueBoxKey(length: 8)
            key.setInt64(0, value: PeerId(7).toInt64())
            let cacheId = ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupCallDisplayAsPeers, key: key)
            let expired = try XCTUnwrap(CodableEntry(CachedDisplayAsPeers(peerIds: [PeerId(7)], timestamp: 1)))
            _ = try first(account.postbox.transaction { transaction in
                transaction.putItemCacheEntry(id: cacheId, entry: expired)
                transaction.updatePeerCachedData(peerIds: [identity.id]) { _, _ in
                    CachedChannelData().withUpdatedParticipantsSummary(.init(memberCount: 73, adminCount: nil, bannedCount: nil, kickedCount: nil))
                }
            })
            let identityWire = wireWords(0x7ad15240, 0x22100, 0) + wireLong(91) + wireLong(1091)
            let counted = identityWire + stringWire("Counted channel") + wireWords(0x37c1011c, 50, 74)
            let otherWire = wireWords(0x7ad15240, 0x2100, 0) + wireLong(92) + wireLong(1092)
            let noCount = otherWire + stringWire("No count") + wireWords(0x37c1011c, 50)
            let response = wireWords(0xafe5623f) + wireVector([]) + wireVector([counted, noCount]) + wireVector([])
            let method = "phone.getGroupCallJoinAs"
            engine.enqueue(method, [.value(response)])
            let available = _internal_cachedGroupCallDisplayAsAvailablePeers(account: account, peerId: PeerId(7))
            let fetched = try first(available)
            let other = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(92))
            XCTAssertEqual(fetched.map(\.peer.id), [identity.id, other])
            XCTAssertEqual(fetched.map(\.subscribers), [74, nil])
            let cached = try first(available)
            XCTAssertEqual(cached.map(\.peer.id), [identity.id, other])
            XCTAssertEqual(cached.map(\.subscribers), [73, nil])
            let missing = _internal_groupCallDisplayAsAvailablePeers(accountPeerId: account.peerId, network: account.network,
                postbox: account.postbox, peerId: PeerId(999))
            let emitted = Atomic<Int>(value: 0)
            XCTAssertTrue(try terminal(missing |> beforeNext { _ in _ = emitted.modify { $0 + 1 } }))
            XCTAssertEqual(emitted.with { $0 }, 0)
            XCTAssertEqual(engine.payloads(method), [wireWords(0xef7c213a) + inputPeer])
        }
    }

    private func networkChannel(_ id: Int64, flags: TelegramChannelFlags) -> TelegramChannel {
        TelegramChannel(
            id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
            accessHash: .personal(id + 1000), title: "Call channel", username: nil, photo: [],
            creationDate: 50, version: 0, participationStatus: .member, info: .group(.init(flags: [])),
            flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
            verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil
        )
    }

    private func seedNetworkChannel(_ peer: TelegramChannel, activeCall: CachedChannelData.ActiveCall?, joinAs: PeerId?, in account: Account) throws {
        _ = try first(account.postbox.transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: [peer], update: { _, updated in updated })
            transaction.updatePeerCachedData(peerIds: [peer.id]) { _, _ in
                CachedChannelData().withUpdatedAbout("Channel about").withUpdatedActiveCall(activeCall).withUpdatedCallJoinPeerId(joinAs)
            }
        })
    }

    private func channelCallCache(_ id: PeerId, in account: Account) throws -> CachedChannelData {
        try XCTUnwrap(first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) as? CachedChannelData }))
    }
}
