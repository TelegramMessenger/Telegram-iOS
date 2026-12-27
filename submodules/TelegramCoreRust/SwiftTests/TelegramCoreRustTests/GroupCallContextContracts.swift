import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private let contextInputCall = wireWords(0xd8aa840f) + wireLong(83) + wireLong(94)
private let contextTrue = wireWords(0x997275b5)
private let contextFalse = wireWords(0xbc799737)
private let editMethod = "phone.editGroupCallParticipant"

private func contextString(_ value: String) -> Data {
    let data = Data(value.utf8)
    return Data([UInt8(data.count)]) + data + Data(count: 3 - data.count % 4)
}

private func contextMember(_ id: Int64, source: UInt32, flags: UInt32 = 0) -> Data {
    wireWords(0x2a3dc7ac, flags, 0x59511722) + wireLong(id) + wireWords(UInt32(id * 10), source)
}

private func contextUpdates(_ records: [Data]) -> Data {
    var result = wireWords(0x74ae4240) + wireVector(records)
    result += wireVector([]) + wireVector([])
    return result + wireWords(7200, 0)
}

private func contextMembers(_ version: UInt32, _ rows: [Data], call: Data = contextInputCall) -> Data {
    wireWords(0xf2ebdb4e) + call + wireVector(rows) + wireWords(version)
}

private func contextEdit(_ id: Int64, flags: UInt32) -> Data {
    let peer = wireWords(0xdde8a54c) + wireLong(id) + wireLong(id + 1000)
    return wireWords(0xa5273abf, flags) + contextInputCall + peer
}

final class GroupCallContextContracts: OfflineAccountCase {
    private typealias Context = GroupCallParticipantsContext
    private typealias Member = Context.Participant
    private typealias Change = Context.Update.StateUpdate.ParticipantUpdate

    private func member(_ id: Int64, hand: Int64? = nil, mute: Member.MuteState? = nil) -> Member {
        Member(id: .peer(PeerId(id)), peer: EnginePeer(fixtureUser(id)), ssrc: UInt32(id * 100),
            videoDescription: nil, presentationDescription: nil, joinTimestamp: Int32(id * 10),
            raiseHandRating: hand, hasRaiseHand: hand != nil, activityTimestamp: nil, activityRank: nil,
            muteState: mute, volume: nil, about: nil, joinedVideo: false, paidStarsTotal: nil)
    }

    private func context(_ account: Account, _ participants: [Member], peer: PeerId? = nil, creator: Bool = false) -> Context {
        let state = Context.State(participants: participants, nextParticipantsFetchOffset: "p1", adminIds: [], isCreator: creator,
            defaultParticipantsAreMuted: .init(isMuted: false, canChange: true),
            messagesAreEnabled: .init(isEnabled: true, canChange: true, sendPaidMessagesStars: 12),
            sortAscending: true, recordingStartTimestamp: 34, title: "Forum", scheduleTimestamp: 65,
            subscribedToScheduled: false, totalCount: participants.count, isVideoEnabled: true, unmutedVideoLimit: 4,
            isStream: false, sendPaidMessagesStars: 12, defaultSendAs: PeerId(7), version: 5)
        return Context(account: account, peerId: peer, myPeerId: PeerId(7), id: 83, reference: .id(id: 83, accessHash: 94),
            state: state, previousServiceState: nil, e2eContext: nil)
    }

    private func change(_ id: Int64, _ status: Change.ParticipationStatusChange, min: Bool = false, mute: Member.MuteState? = nil) -> Change {
        Change(peerId: PeerId(id), ssrc: UInt32(id * 100 + 1), videoDescription: nil, presentationDescription: nil,
            joinTimestamp: 400, activityTimestamp: 600, raiseHandRating: nil, muteState: mute,
            participationStatusChange: status, volume: 900, about: "updated", joinedVideo: true, paidStarsTotal: 50, isMin: min)
    }

    private func update(_ version: Int32, _ changes: [Change], clear: Set<PeerId> = []) -> Context.Update {
        .state(update: .init(participantUpdates: changes, version: version, removePendingMuteStates: clear))
    }

    private func page(_ engine: ScriptedEngine, rows: [Data], count: UInt32, offset: String, version: UInt32) {
        var call = wireWords(0x9e727aad, 0xefb2b617, 0) + wireLong(83) + wireLong(94)
        call += wireWords(count, 3, version) + wireVector([]) + contextString("")
        call += wireVector([]) + wireVector([])
        var participants = wireWords(0xf47751b6, count) + wireVector(rows) + contextString(offset)
        participants += wireVector([]) + wireVector([]) + wireWords(version)
        engine.enqueue("phone.getGroupCall", [.value(call)])
        engine.enqueue("phone.getGroupParticipants", [.value(participants)])
    }

    private func pageRequest(_ token: String, sources: [UInt32] = []) -> Data {
        var data = wireWords(0xc558d8ab) + contextInputCall + wireVector([])
        data += wireVector(sources.map { wireWords($0) })
        return data + contextString(token) + wireWords(100)
    }

    func testPaginationIgnoresStaleTokensAndKeepsLocalRowsAndVersion() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8, 9], in: account)
            let call = context(account, [member(8), member(7)])
            let rows = [contextMember(8, source: 99), contextMember(9, source: 900)]
            page(engine, rows: rows, count: 15, offset: "p2", version: 18)
            page(engine, rows: [], count: 2, offset: "ignored", version: 24)
            call.loadMore(token: "stale")
            call.loadMore(token: "p1")
            call.loadMore(token: "p1")
            let next = try first(call.state |> filter { $0.nextParticipantsFetchOffset == "p2" })
            XCTAssertEqual(next.participants.compactMap { $0.ssrc }, [700, 800, 900])
            XCTAssertEqual(next.totalCount, 15)
            XCTAssertEqual(next.version, 5)
            XCTAssertEqual(next.title, "Forum")
            call.loadMore(token: "p1")
            call.loadMore(token: "p2")
            let end = try first(call.state |> filter { $0.nextParticipantsFetchOffset == nil })
            XCTAssertEqual(end.participants, next.participants)
            XCTAssertEqual(end.totalCount, 15)
            XCTAssertEqual(end.version, 5)
            let expected: [Data] = [pageRequest("p1"), pageRequest("p2")]
            XCTAssertEqual(engine.payloads("phone.getGroupParticipants"), expected)
        }
    }

    func testMissingAudioSourcesAreQueuedAndNeverAdvancePagination() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8, 9], in: account)
            var local = member(7)
            local.presentationDescription = .init(endpointId: "desk", ssrcGroups: [], audioSsrc: 701, isPaused: false)
            let call = context(account, [local])
            page(engine, rows: [contextMember(8, source: 800)], count: 12, offset: "unused", version: 8)
            page(engine, rows: [contextMember(9, source: 900)], count: 9, offset: "", version: 9)
            call.ensureHaveParticipants(ssrcs: [700, 701])
            XCTAssertTrue(engine.payloads("phone.getGroupParticipants").isEmpty)
            call.ensureHaveParticipants(ssrcs: [800])
            call.ensureHaveParticipants(ssrcs: [800, 900])
            let state = try first(call.state |> filter { $0.participants.count == 3 })
            XCTAssertEqual(state.participants.compactMap { $0.ssrc }, [700, 800, 900])
            XCTAssertEqual(state.nextParticipantsFetchOffset, "p1")
            XCTAssertEqual(state.totalCount, 12)
            XCTAssertEqual(state.version, 5)
            call.ensureHaveParticipants(ssrcs: [700, 701, 800, 900])
            let expected: [Data] = [pageRequest("", sources: [800]), pageRequest("", sources: [900])]
            XCTAssertEqual(engine.payloads("phone.getGroupParticipants"), expected)
        }
    }

    func testVersionGapDuringPaginationReloadsRosterButKeepsLocalPermissions() throws {
        try withAccount { account, engine in
            try seedUsers([7, 8, 9], in: account)
            var local = member(7)
            local.activityRank = 5
            local.activityTimestamp = 1234
            let call = context(account, [local], creator: true)
            call.updateAdminIds([PeerId(8)])
            page(engine, rows: [contextMember(8, source: 800)], count: 10, offset: "p2", version: 6)
            page(engine, rows: [contextMember(9, source: 900), contextMember(7, source: 777)], count: 2, offset: "", version: 20)
            call.loadMore(token: "p1")
            call.addUpdates(updates: [update(10, [change(7, .left)])])
            let reset = try first(call.state |> filter { $0.version == 20 })
            XCTAssertEqual(reset.participants.compactMap { $0.ssrc }, [777, 900])
            XCTAssertEqual(reset.participants.first?.activityRank, 5)
            XCTAssertNil(reset.participants.first?.activityTimestamp)
            XCTAssertEqual(reset.adminIds, [PeerId(8)])
            XCTAssertTrue(reset.isCreator)
            XCTAssertEqual(reset.title, "Forum")
            XCTAssertEqual(reset.scheduleTimestamp, 65)
            XCTAssertEqual(reset.recordingStartTimestamp, 34)
            XCTAssertEqual(reset.messagesAreEnabled.sendPaidMessagesStars, 12)
            XCTAssertTrue(reset.defaultParticipantsAreMuted.canChange)
            XCTAssertEqual(reset.totalCount, 2)
            XCTAssertNil(reset.nextParticipantsFetchOffset)
            call.addUpdates(updates: [update(21, [change(9, .left)])])
            let resumed = try first(call.state |> filter { $0.version == 21 })
            XCTAssertEqual(resumed.participants.compactMap { $0.ssrc }, [777])
            XCTAssertEqual(engine.payloads("phone.getGroupParticipants"), [pageRequest("p1"), pageRequest("")])
        }
    }

    func testCallUpdatesRestrictHandRatingsAndPreserveCapabilitiesForMinimalUpdates() throws {
        try withAccount { account, engine in
            let locked = Member.MuteState(canUnmute: false, mutedByYou: false)
            let call = context(account, [member(9, hand: 70), member(8), member(7, mute: locked)])
            let hidden = try first(call.state)
            XCTAssertEqual(hidden.participants.compactMap { $0.ssrc }, [800, 900, 700])
            XCTAssertTrue(hidden.participants.compactMap { $0.raiseHandRating }.isEmpty)
            XCTAssertTrue(hidden.participants[1].hasRaiseHand)
            call.updateAdminIds([account.peerId])
            let visible = try first(call.state)
            XCTAssertEqual(visible.participants.compactMap { $0.raiseHandRating }, [70])
            call.addUpdates(updates: [.call(isTerminated: false, defaultParticipantsAreMuted: .init(isMuted: true, canChange: false),
                messagesAreEnabled: .init(isEnabled: false, canChange: false, sendPaidMessagesStars: nil), title: "Q&A",
                recordingStartTimestamp: 12, scheduleTimestamp: nil, isVideoEnabled: false, participantCount: 44, isMin: true)])
            let minimal = try first(call.state)
            XCTAssertEqual(minimal.defaultParticipantsAreMuted, .init(isMuted: true, canChange: true))
            XCTAssertEqual(minimal.messagesAreEnabled, .init(isEnabled: false, canChange: true, sendPaidMessagesStars: 12))
            XCTAssertTrue(minimal.isVideoEnabled)
            XCTAssertEqual(minimal.totalCount, 44)
            XCTAssertEqual(minimal.title, "Q&A")
            XCTAssertNil(minimal.scheduleTimestamp)
            call.addUpdates(updates: [.call(isTerminated: false, defaultParticipantsAreMuted: .init(isMuted: false, canChange: false),
                messagesAreEnabled: .init(isEnabled: true, canChange: false, sendPaidMessagesStars: 6), title: nil,
                recordingStartTimestamp: nil, scheduleTimestamp: 85, isVideoEnabled: false, participantCount: nil, isMin: false)])
            call.removeLocalPeerId()
            call.updateAdminIds([])
            call.toggleScheduledSubscription(true)
            let full = try first(call.state)
            XCTAssertEqual(full.messagesAreEnabled, .init(isEnabled: true, canChange: false, sendPaidMessagesStars: 6))
            XCTAssertFalse(full.defaultParticipantsAreMuted.canChange)
            XCTAssertFalse(full.isVideoEnabled)
            XCTAssertEqual(full.totalCount, 44)
            XCTAssertFalse(full.subscribedToScheduled)
            XCTAssertEqual(full.participants.compactMap { $0.ssrc }, [800, 900])
            XCTAssertTrue(engine.payloads("phone.toggleGroupCallStartSubscription").isEmpty)
        }
    }

    func testOrderedMembershipEventsIgnoreStaleUpdatesAndDuplicateJoins() throws {
        try withAccount { account, _ in
            try seedUsers([7, 8], in: account)
            let call = context(account, [member(7)])
            var events: [Context.MemberEvent] = []
            let listener = call.memberEvents.start(next: { events.append($0) })
            defer { listener.dispose() }
            let locked = Member.MuteState(canUnmute: false, mutedByYou: false)
            call.addUpdates(updates: [
                update(4, [change(7, .left)]),
                update(6, [change(8, .joined, mute: locked)]),
                update(6, [change(8, .joined), change(9, .left)]),
                update(7, [change(7, .left)])
            ])
            let state = try first(call.state |> filter { $0.version == 7 })
            XCTAssertEqual(events.map { $0.peerId }, [PeerId(8), PeerId(7)])
            XCTAssertEqual(events.map { $0.joined }, [true, false])
            XCTAssertEqual(events.map { $0.canUnmute }, [false, false])
            XCTAssertEqual(state.totalCount, 1)
            XCTAssertEqual(state.participants.compactMap { $0.peer?.id }, [PeerId(8)])
            let result = try XCTUnwrap(state.participants.first)
            XCTAssertEqual(result.activityTimestamp, 600)
            XCTAssertEqual(result.ssrc, 801)
            XCTAssertEqual(result.paidStarsTotal, 50)
            XCTAssertNil(result.muteState)
            XCTAssertTrue(result.joinedVideo)
            XCTAssertEqual(state.defaultSendAs, PeerId(7))
            XCTAssertEqual(state.sendPaidMessagesStars, 12)
        }
    }

    func testMinimalMemberChangesKeepPersonalMuteVolumeAndOriginalJoinTime() throws {
        try withAccount { account, _ in
            try seedUsers([7, 8], in: account)
            let personal = Member.MuteState(canUnmute: true, mutedByYou: true)
            var old = member(8, mute: personal)
            old.volume = 300
            old.activityRank = 4
            old.activityTimestamp = 750
            let call = context(account, [member(7), old])
            call.addUpdates(updates: [update(6, [change(8, .none, min: true)])])
            let retained = try first(call.state |> filter { $0.version == 6 })
            let peer = try XCTUnwrap(retained.participants.first { $0.id == .peer(PeerId(8)) })
            XCTAssertEqual(peer.muteState, personal)
            XCTAssertEqual(peer.volume, 300)
            XCTAssertEqual(peer.joinTimestamp, 80)
            XCTAssertEqual(peer.activityTimestamp, 750)
            XCTAssertEqual(peer.activityRank, 4)
            XCTAssertEqual(peer.about, "updated")
            let locked = Member.MuteState(canUnmute: false, mutedByYou: false)
            call.addUpdates(updates: [update(7, [change(8, .none, mute: locked)])])
            let full = try first(call.state |> filter { $0.version == 7 })
            let muted = try XCTUnwrap(full.participants.last)
            XCTAssertEqual(muted.muteState, locked)
            XCTAssertEqual(muted.volume, 900)
            XCTAssertNil(muted.activityRank)
            XCTAssertNil(muted.activityTimestamp)
            XCTAssertEqual(muted.joinTimestamp, 80)
        }
    }

    func testSpeakerReportsRankOnceAndDoNotRequestKnownSources() throws {
        try withAccount { account, engine in
            let call = context(account, [member(7), member(8)])
            XCTAssertFalse(try first(call.isFailedEvent))
            XCTAssertTrue(try first(call.activeSpeakers).isEmpty)
            call.reportSpeakingParticipants(ids: [:])
            call.reportSpeakingParticipants(ids: [PeerId(8): 800])
            let firstReport = try first(call.state)
            let initial = try XCTUnwrap(firstReport.participants.first)
            XCTAssertEqual(initial.id, .peer(PeerId(8)))
            XCTAssertEqual(initial.activityRank, 0)
            let timestamp = try XCTUnwrap(initial.activityTimestamp)
            call.reportSpeakingParticipants(ids: [PeerId(8): 800])
            call.reportSpeakingParticipants(ids: [PeerId(7): 700])
            let second = try first(call.state)
            XCTAssertEqual(second.participants.compactMap { $0.activityRank }, [0, 1])
            XCTAssertEqual(second.participants.compactMap { $0.ssrc }, [800, 700])
            let latest = try XCTUnwrap(second.participants.first?.activityTimestamp)
            XCTAssertGreaterThanOrEqual(latest, timestamp)
            XCTAssertTrue(engine.payloads("phone.getGroupParticipants").isEmpty)
        }
    }

    func testMuteOverlayCoalescesAndRestoresVolumeOnFailure() throws {
        try withAccount { account, engine in
            try seedUsers([8], in: account)
            var guest = member(8)
            guest.volume = 450
            let call = context(account, [guest])
            let mute = Member.MuteState(canUnmute: false, mutedByYou: true)
            engine.enqueue(editMethod, [.error("CHAT_ADMIN_REQUIRED")])
            var seen: [Member] = []
            let listener = call.state.start(next: { state in
                if let participant = state.participants.first { seen.append(participant) }
            })
            defer { listener.dispose() }
            call.updateMuteState(peerId: PeerId(8), muteState: nil, volume: 450, raiseHand: nil)
            call.updateMuteState(peerId: PeerId(8), muteState: mute, volume: 150, raiseHand: nil)
            call.updateMuteState(peerId: PeerId(8), muteState: mute, volume: 333, raiseHand: nil)
            let restored = try first(call.state |> filter { $0.participants.first?.muteState == nil })
            XCTAssertEqual(restored.participants, [guest])
            XCTAssertEqual(seen.map { $0.volume }, [450, 150, 450])
            XCTAssertEqual(seen.map { $0.muteState }, [nil, mute, nil])
            let expected: [Data] = [contextEdit(8, flags: 3) + contextTrue + wireWords(150)]
            XCTAssertEqual(engine.payloads(editMethod), expected)
        }
    }

    func testSuccessfulMuteReplacesOverlayWithServerVolumeAndFiltersUnrelatedCalls() throws {
        try withAccount { account, engine in
            try seedUsers([8], in: account)
            let call = context(account, [member(8)])
            let row = contextMember(8, source: 891, flags: 0x281) + wireWords(220)
            let other = wireWords(0xd8aa840f) + wireLong(99) + wireLong(94)
            let results: [Data] = [
                contextMembers(30, [], call: other),
                contextMembers(33, [], call: wireWords(0x8c10603f, 10)),
                contextMembers(6, [row])
            ]
            engine.enqueue(editMethod, [.value(contextUpdates(results))])
            let mute = Member.MuteState(canUnmute: false, mutedByYou: true)
            call.updateMuteState(peerId: PeerId(8), muteState: mute, volume: 100, raiseHand: nil)
            let updated = try first(call.state |> filter { $0.version == 6 })
            let guest = try XCTUnwrap(updated.participants.first)
            XCTAssertEqual(guest.volume, 220)
            XCTAssertEqual(guest.muteState, mute)
            XCTAssertEqual(guest.ssrc, 891)
            XCTAssertEqual(engine.payloads(editMethod), [contextEdit(8, flags: 3) + contextTrue + wireWords(100)])
            XCTAssertTrue(engine.payloads("phone.getGroupParticipants").isEmpty)
        }
    }

    func testRaiseLowerAndVideoChangesApplyServerVersionsAndSkipDuplicates() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let call = context(account, [member(7)])
            let raised = contextMember(7, source: 700, flags: 0x2000) + wireLong(345)
            let lowered = contextMember(7, source: 700)
            let video = contextMember(7, source: 701, flags: 0x8000)
            let paused = contextMember(7, source: 702, flags: 0x200)
            engine.enqueue(editMethod, [
                .value(contextUpdates([contextMembers(6, [raised])])),
                .value(contextUpdates([contextMembers(7, [lowered])])),
                .value(contextUpdates([contextMembers(8, [video])])),
                .value(contextUpdates([contextMembers(9, [paused])]))
            ])
            call.lowerHand()
            call.raiseHand()
            let up = try first(call.state |> filter { $0.version == 6 })
            XCTAssertEqual(up.participants.first?.raiseHandRating, 345)
            call.raiseHand()
            call.lowerHand()
            let down = try first(call.state |> filter { $0.version == 7 })
            XCTAssertEqual(down.participants.first?.hasRaiseHand, false)
            call.updateVideoState(peerId: PeerId(7), isVideoMuted: false, isVideoPaused: true, isPresentationPaused: false)
            call.updateVideoState(peerId: PeerId(7), isVideoMuted: false, isVideoPaused: true, isPresentationPaused: false)
            let started = try first(call.state |> filter { $0.version == 8 })
            XCTAssertEqual(started.participants.first?.joinedVideo, true)
            call.updateVideoState(peerId: PeerId(7), isVideoMuted: nil, isVideoPaused: true, isPresentationPaused: true)
            let stopped = try first(call.state |> filter { $0.version == 9 })
            XCTAssertEqual(stopped.participants.first?.muteState, .init(canUnmute: false, mutedByYou: true))
            XCTAssertEqual(stopped.participants.first?.ssrc, 702)
            let expected: [Data] = [
                contextEdit(7, flags: 5) + contextFalse + contextTrue,
                contextEdit(7, flags: 5) + contextFalse + contextFalse,
                contextEdit(7, flags: 56) + contextFalse + contextTrue + contextFalse,
                contextEdit(7, flags: 32) + contextTrue
            ]
            XCTAssertEqual(engine.payloads(editMethod), expected)
        }
    }

    func testAdministrativeChangesEncodeOnlyChangedSettingsAndPaidMessagePrices() throws {
        try withAccount { account, engine in
            let call = context(account, [member(7)], creator: true)
            let method = "phone.toggleGroupCallSettings"
            let arrived = expectation(description: "Distinct settings")
            arrived.expectedFulfillmentCount = 5
            engine.route(method) { _ in
                arrived.fulfill()
                return .value(contextUpdates([]))
            }
            call.updateDefaultParticipantsAreMuted(isMuted: false)
            call.updateMessagesEnabled(isEnabled: true, sendPaidMessageStars: 12)
            call.updateDefaultParticipantsAreMuted(isMuted: true)
            call.updateDefaultParticipantsAreMuted(isMuted: true)
            call.updateMessagesEnabled(isEnabled: true, sendPaidMessageStars: 55)
            let paid = try first(call.state)
            XCTAssertEqual(paid.defaultParticipantsAreMuted, .init(isMuted: true, canChange: true))
            XCTAssertEqual(paid.messagesAreEnabled, .init(isEnabled: true, canChange: true, sendPaidMessagesStars: 55))
            call.updateMessagesEnabled(isEnabled: true, sendPaidMessageStars: 55)
            call.updateMessagesEnabled(isEnabled: false, sendPaidMessageStars: nil)
            call.updateDefaultParticipantsAreMuted(isMuted: false)
            call.resetInviteLinks()
            wait(for: [arrived], timeout: 5)
            let disabled = try first(call.state)
            XCTAssertEqual(disabled.messagesAreEnabled, .init(isEnabled: false, canChange: true, sendPaidMessagesStars: nil))
            XCTAssertEqual(disabled.defaultParticipantsAreMuted, .init(isMuted: false, canChange: true))
            let expected: [Data] = [
                wireWords(0x974392f2, 1) + contextInputCall + contextTrue,
                wireWords(0x974392f2, 12) + contextInputCall + contextTrue + wireLong(55),
                wireWords(0x974392f2, 4) + contextInputCall + contextFalse,
                wireWords(0x974392f2, 1) + contextInputCall + contextFalse,
                wireWords(0x974392f2, 2) + contextInputCall
            ]
            XCTAssertEqual(engine.payloads(method), expected)
        }
    }

    func testRecordingOptionsAndScheduledSubscriptionUseIndependentControls() throws {
        try withAccount { account, engine in
            try seedUsers([7], in: account)
            let call = context(account, [member(7)], peer: PeerId(7), creator: true)
            let record = "phone.toggleGroupCallRecord"
            let subscribe = "phone.toggleGroupCallStartSubscription"
            let sent = expectation(description: "Subscription and recording controls")
            sent.expectedFulfillmentCount = 4
            engine.route(record) { _ in
                sent.fulfill()
                return .value(contextUpdates([]))
            }
            engine.route(subscribe) { _ in
                sent.fulfill()
                return .error("INVALID")
            }
            call.toggleScheduledSubscription(false)
            call.toggleScheduledSubscription(true)
            call.toggleScheduledSubscription(true)
            call.updateShouldBeRecording(true, title: "Panel", videoOrientation: true)
            call.updateShouldBeRecording(true, title: "", videoOrientation: false)
            call.updateShouldBeRecording(false, title: nil, videoOrientation: nil)
            wait(for: [sent], timeout: 5)
            let state = try first(call.state)
            XCTAssertTrue(state.subscribedToScheduled)
            XCTAssertEqual(state.recordingStartTimestamp, 34)
            let expected: [Data] = [
                wireWords(0xf128c708, 7) + contextInputCall + contextString("Panel") + contextTrue,
                wireWords(0xf128c708, 5) + contextInputCall + contextFalse,
                wireWords(0xf128c708, 0) + contextInputCall
            ]
            XCTAssertEqual(engine.payloads(record), expected)
            XCTAssertEqual(engine.payloads(subscribe), [wireWords(0x219c34e6) + contextInputCall + contextTrue])
        }
    }
}
