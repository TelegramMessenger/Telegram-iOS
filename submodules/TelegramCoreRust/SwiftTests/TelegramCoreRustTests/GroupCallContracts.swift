import Foundation
import Postbox
@testable import TelegramCore
import XCTest

final class GroupCallContracts: XCTestCase {
    private typealias Participant = GroupCallParticipantsContext.Participant
    private typealias Participants = GroupCallParticipantsContext.State
    private typealias ChatMessage = GroupCallMessagesContext.Message
    private typealias TopStars = GroupCallMessagesContext.TopStarsItem

    func testParticipantOrderingUsesUnmutePermissionBeforeActivityAndHandRank() {
        let locked = participant(.peer(PeerId(1)), join: 1, rank: 0, activity: 900, hand: 900, mute: .init(canUnmute: false, mutedByYou: true))
        let ranked = participant(.peer(PeerId(2)), join: 90, rank: 4, activity: 20, hand: 1, mute: .init(canUnmute: true, mutedByYou: false))
        let active = participant(.peer(PeerId(3)), join: 70, activity: 60, hand: 70)
        let earlier = participant(.peer(PeerId(4)), join: 80, activity: 40, hand: 80)
        let hand = participant(.peer(PeerId(5)), join: 60, hand: 50)
        let lowerHand = participant(.peer(PeerId(6)), join: 50, hand: 30)
        let idle = participant(.peer(PeerId(7)), join: 40)
        let input = [locked, idle, earlier, active, lowerHand, hand, ranked]
        let ordered = input.sorted { Participant.compare(lhs: $0, rhs: $1, sortAscending: true) }

        XCTAssertEqual(ordered.map(\.id), [2, 3, 4, 5, 6, 7, 1].map { Participant.Id.peer(PeerId(Int64($0))) })
        XCTAssertFalse(Participant.compare(lhs: locked, rhs: ranked, sortAscending: false))
        XCTAssertTrue(Participant.compare(lhs: ranked, rhs: locked, sortAscending: false))
    }

    func testParticipantOrderingUsesJoinDirectionAndStableIdentifiers() {
        let late = participant(.peer(PeerId(1)), join: 70)
        let early = participant(.peer(PeerId(4)), join: 20)
        let peer = Participant.Id.peer(PeerId(2))
        let guestA = Participant.Id.blockchain("a")
        let guestZ = Participant.Id.blockchain("z")
        let values = [participant(guestZ, join: 30), early, participant(peer, join: 30), late, participant(guestA, join: 30)]

        let ascending = values.sorted { Participant.compare(lhs: $0, rhs: $1, sortAscending: true) }
        let descending = values.sorted { Participant.compare(lhs: $0, rhs: $1, sortAscending: false) }

        XCTAssertEqual(ascending.map(\.id), [.peer(PeerId(4)), peer, guestA, guestZ, .peer(PeerId(1))])
        XCTAssertEqual(descending.map(\.id), [.peer(PeerId(1)), peer, guestA, guestZ, .peer(PeerId(4))])
        XCTAssertEqual(guestA.description, "a")
        XCTAssertFalse(Participant.compare(lhs: early, rhs: early, sortAscending: true))
    }

    func testActivityRankAndTimeBreakTiesInOppositeDirections() {
        let a = participant(.peer(PeerId(1)), join: 89, rank: 3, activity: 9, hand: 1)
        let b = participant(.peer(PeerId(2)), join: 50, rank: 1, activity: 1, hand: 1)
        let c = participant(.peer(PeerId(3)), join: 40, rank: 3, activity: 7, hand: 9)
        let d = participant(.peer(PeerId(4)), join: 30, rank: 3, activity: 7, hand: 2)
        let ordered = [a, b, c, d].sorted { Participant.compare(lhs: $0, rhs: $1, sortAscending: true) }

        XCTAssertEqual(ordered.map(\.id), [.peer(PeerId(2)), .peer(PeerId(1)), .peer(PeerId(3)), .peer(PeerId(4))])
    }

    func testParticipantActivityMergeUpdatesRankAndOptionallyClearsTimestamp() {
        var current = participant(.peer(PeerId(8)), join: 30, rank: 2, activity: 10, hand: 99, mute: .init(canUnmute: false, mutedByYou: true))
        let incoming = participant(.peer(PeerId(8)), join: 91, rank: 8)

        current.mergeActivity(from: incoming, mergeActivityTimestamp: false)
        XCTAssertEqual(current.activityRank, 8)
        XCTAssertEqual(current.activityTimestamp, 10)
        current.mergeActivity(from: incoming, mergeActivityTimestamp: true)
        XCTAssertNil(current.activityTimestamp)
        XCTAssertEqual(current.joinTimestamp, 30)
        XCTAssertEqual(current.raiseHandRating, 99)
        XCTAssertEqual(current.muteState?.mutedByYou, true)
    }

    func testStateMergeUsesPeerIdentityAndOnlyCurrentAndPreviousSelfGetNewJoinTimes() {
        let me = makePeer(1)
        let previousMe = makePeer(2)
        let peer = makePeer(3)
        let guest = participant(.blockchain("guest"), join: 14)
        var current = participantState([
            participant(.peer(me.id), peer: me, join: 11, activity: 10),
            participant(.peer(previousMe.id), peer: previousMe, join: 12, activity: 20),
            participant(.peer(peer.id), peer: peer, join: 13, activity: 30),
            guest
        ])
        let incoming = participantState([
            participant(.peer(peer.id), peer: peer, join: 93, rank: 2, activity: 222),
            participant(.peer(me.id), peer: me, join: 91, rank: 4, activity: 444),
            participant(.blockchain("guest"), join: 94, rank: 0, activity: 999),
            participant(.peer(previousMe.id), peer: previousMe, join: 92, rank: 1, activity: 333)
        ])

        current.mergeActivity(from: incoming, myPeerId: me.id, previousMyPeerId: previousMe.id, mergeActivityTimestamps: false)
        XCTAssertEqual(current.participants.map(\.id), [.peer(previousMe.id), .peer(peer.id), .peer(me.id), .blockchain("guest")])
        XCTAssertEqual(current.participants.map(\.joinTimestamp), [92, 13, 91, 14])
        XCTAssertEqual(current.participants.map(\.activityRank), [1, 2, 4, nil])
        XCTAssertEqual(current.participants.map(\.activityTimestamp), [20, 30, 10, nil])
        XCTAssertEqual(current.nextParticipantsFetchOffset, "cursor")
        XCTAssertEqual(current.totalCount, 99)
        XCTAssertEqual(current.version, 12)

        current.mergeActivity(from: incoming, myPeerId: me.id, previousMyPeerId: previousMe.id, mergeActivityTimestamps: true)
        XCTAssertEqual(current.participants.map(\.activityTimestamp), [333, 222, 444, nil])
    }

    func testParticipantEqualityObservesMediaMuteAndStarsFields() {
        let peer = makePeer(4)
        let original = participant(.peer(peer.id), peer: peer, join: 60)
        let video = Participant.VideoDescription(endpointId: "cam", ssrcGroups: [.init(semantics: "SIM", ssrcs: [1, UInt32.max])], audioSsrc: 7, isPaused: true)
        let changes: [(String, (inout Participant) -> Void)] = [
            ("id", { $0.id = .peer(PeerId(40)) }), ("peer", { $0.peer = nil }),
            ("ssrc", { $0.ssrc = UInt32.max }), ("video", { $0.videoDescription = video }),
            ("presentation", { $0.presentationDescription = video }), ("join", { $0.joinTimestamp = 61 }),
            ("hand rating", { $0.raiseHandRating = 8 }), ("hand", { $0.hasRaiseHand = true }),
            ("activity", { $0.activityTimestamp = 60 }), ("rank", { $0.activityRank = 1 }),
            ("mute", { $0.muteState = .init(canUnmute: true, mutedByYou: false) }),
            ("volume", { $0.volume = 500 }), ("about", { $0.about = "New" }),
            ("stars", { $0.paidStarsTotal = 9_007_199_254_740_993 })
        ]

        XCTAssertEqual(video.endpointId, "cam")
        XCTAssertEqual(video.ssrcGroups.first?.semantics, "SIM")
        XCTAssertEqual(video.ssrcGroups.first?.ssrcs, [1, UInt32.max])
        XCTAssertEqual(video.audioSsrc, 7)
        XCTAssertTrue(video.isPaused)
        for (field, change) in changes {
            var changed = original
            change(&changed)
            XCTAssertNotEqual(original, changed, field)
        }
        XCTAssertEqual(original, participant(.peer(peer.id), peer: peer, join: 60))
    }

    func testCallSummaryRetainsFlagsScheduleAndPaidMessageConfiguration() {
        let info = GroupCallInfo(
            id: 9_007_199_254_740_993, accessHash: -98, participantCount: 70, streamDcId: 4, title: "Talk",
            scheduleTimestamp: 110, subscribedToScheduled: true, recordingStartTimestamp: 130,
            sortAscending: false, defaultParticipantsAreMuted: .init(isMuted: true, canChange: false),
            messagesAreEnabled: .init(isEnabled: true, canChange: false, sendPaidMessagesStars: 12),
            isVideoEnabled: false, unmutedVideoLimit: 8, isStream: true, isCreator: false, defaultSendAs: PeerId(73)
        )
        let speaker = participant(.peer(PeerId(73)), join: 54)
        let summary = GroupCallSummary(info: info, topParticipants: [speaker])

        XCTAssertEqual(summary.info.id, 9_007_199_254_740_993)
        XCTAssertEqual(summary.info.accessHash, -98)
        XCTAssertEqual(summary.info.participantCount, 70)
        XCTAssertEqual(summary.info.streamDcId, 4)
        XCTAssertEqual(summary.info.scheduleTimestamp, 110)
        XCTAssertTrue(summary.info.subscribedToScheduled)
        XCTAssertEqual(summary.info.recordingStartTimestamp, 130)
        XCTAssertEqual(summary.info.defaultParticipantsAreMuted?.isMuted, true)
        XCTAssertEqual(summary.info.defaultParticipantsAreMuted?.canChange, false)
        XCTAssertEqual(summary.info.messagesAreEnabled?.isEnabled, true)
        XCTAssertEqual(summary.info.messagesAreEnabled?.sendPaidMessagesStars, 12)
        XCTAssertEqual(summary.info.defaultSendAs, PeerId(73))
        XCTAssertFalse(summary.info.isVideoEnabled)
        XCTAssertTrue(summary.info.isStream)
        XCTAssertEqual(summary.topParticipants.map(\.joinTimestamp), [54])
        var changed = summary
        changed.info.messagesAreEnabled?.sendPaidMessagesStars = 13
        XCTAssertNotEqual(summary, changed)
    }

    func testChatMessageCopiesPreserveStableIdentityAndContentWhenRemoteIDArrives() {
        let author = makePeer(13)
        let bold = MessageTextEntity(range: 0 ..< 2, type: .Bold)
        let original = chatMessage(author: author, entities: [bold])
        let acknowledged = original.withId(.init(space: .remote, id: 78)).withDate(91)

        XCTAssertEqual(original.id, .init(space: .local, id: 78))
        XCTAssertEqual(original.date, 90)
        XCTAssertEqual(acknowledged.id, .init(space: .remote, id: 78))
        XCTAssertEqual(acknowledged.date, 91)
        XCTAssertFalse(acknowledged === original)
        XCTAssertEqual(acknowledged.stableId, 42)
        XCTAssertFalse(acknowledged.isIncoming)
        XCTAssertEqual(acknowledged.author?.id, PeerId(13))
        XCTAssertTrue(acknowledged.isFromAdmin)
        XCTAssertEqual(acknowledged.text, "Hi")
        XCTAssertEqual(acknowledged.entities, [bold])
        XCTAssertEqual(acknowledged.lifetime, 40)
        XCTAssertEqual(acknowledged.paidStars, 9_007_199_254_740_993)
    }

    func testLiveChatMessageAndLeaderboardEqualityObserveVisibleChanges() {
        let original = chatMessage()
        for changed in [
            original.withId(.init(space: .remote, id: 78)), chatMessage(stableId: 43),
            chatMessage(isIncoming: true), chatMessage(author: makePeer(13)), chatMessage(isFromAdmin: false),
            chatMessage(text: "Bye"), chatMessage(entities: [.init(range: 0 ..< 2, type: .Bold)]),
            original.withDate(91), chatMessage(lifetime: 41), chatMessage(paidStars: nil)
        ] {
            XCTAssertNotEqual(original, changed)
        }
        XCTAssertEqual(original, original)
        XCTAssertEqual(original, chatMessage())

        let top = TopStars(peerId: PeerId(3), amount: 90, isTop: true, isMy: false, isAnonymous: true)
        for changed in [
            TopStars(peerId: nil, amount: 90, isTop: true, isMy: false, isAnonymous: true),
            TopStars(peerId: PeerId(3), amount: 91, isTop: true, isMy: false, isAnonymous: true),
            TopStars(peerId: PeerId(3), amount: 90, isTop: false, isMy: false, isAnonymous: true),
            TopStars(peerId: PeerId(3), amount: 90, isTop: true, isMy: true, isAnonymous: true),
            TopStars(peerId: PeerId(3), amount: 90, isTop: true, isMy: false, isAnonymous: false)
        ] {
            XCTAssertNotEqual(top, changed)
        }
        let state = GroupCallMessagesContext.State(messages: [original], pinnedMessages: [], topStars: [top], totalStars: 100, pendingMyStars: 10)
        XCTAssertEqual(state.totalStars, 100)
        XCTAssertEqual(state.pendingMyStars, 10)
        XCTAssertEqual(state.topStars.first?.amount, 90)
        XCTAssertTrue(state.pinnedMessages.isEmpty)
    }

    func testDefaultStarTiersAndExactPriceThresholds() {
        let defaults = LiveChatMessageParams(appConfig: .defaultValue)
        XCTAssertEqual(defaults.paramSets.map(\.minStars), [0, 1, 50, 100, 250, 500, 2000, 10000])
        XCTAssertEqual(defaults.paramSets.map(\.pinPeriod), [nil, 60, 120, 300, 600, 900, 1800, 3600])
        XCTAssertEqual(defaults.paramSets.map(\.maxMessageLength), [30, 60, 80, 110, 150, 200, 280, 400])
        XCTAssertEqual(defaults.paramSets.map(\.maxEmojiCount), [0, 1, 2, 3, 4, 7, 10, 20])
        let free = GroupCallMessagesContext.getStarAmountParamMapping(params: defaults, value: 0)
        let below = GroupCallMessagesContext.getStarAmountParamMapping(params: defaults, value: 49)
        let exact = GroupCallMessagesContext.getStarAmountParamMapping(params: defaults, value: 50)
        let fallback = GroupCallMessagesContext.getStarAmountParamMapping(params: defaults, value: -1)

        XCTAssertEqual(free.period, 0)
        XCTAssertNil(free.color)
        XCTAssertEqual(below.period, 60)
        XCTAssertEqual(below.maxLength, 60)
        XCTAssertEqual(below.emojiCount, 1)
        XCTAssertEqual(below.color?.rawValue, 0x985FDC)
        XCTAssertEqual(exact.period, 120)
        XCTAssertEqual(exact.maxLength, 80)
        XCTAssertEqual(exact.emojiCount, 2)
        XCTAssertEqual(exact.color?.rawValue, 0x3E9CDF)
        XCTAssertEqual(fallback.period, 30)
        XCTAssertEqual(fallback.maxLength, 30)
        XCTAssertEqual(fallback.emojiCount, 0)
        XCTAssertNil(fallback.color)
    }

    func testCachedDisplayPeersCodecPreservesOrderDuplicatesAndPackedIDs() throws {
        let input = Data(#"{"peerIds":[72057602627862529,15,72057602627862529],"timestamp":-7}"#.utf8)
        let cache = try JSONDecoder().decode(CachedDisplayAsPeers.self, from: input)
        let channel = PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(9_007_199_254_740_993))

        XCTAssertEqual(cache.peerIds, [channel, PeerId(15), channel])
        XCTAssertEqual(cache.timestamp, -7)
        let stored = try JSONEncoder().encode(CachedDisplayAsPeers(peerIds: [PeerId(15), channel], timestamp: 36))
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: stored) as? [String: Any])
        XCTAssertEqual((fields["peerIds"] as? [NSNumber])?.map(\.int64Value), [15, 72_057_602_627_862_529])
        XCTAssertEqual(fields["timestamp"] as? Int, 36)
    }

    private func participant(
        _ id: Participant.Id, peer: EnginePeer? = nil, join: Int32, rank: Int? = nil, activity: Double? = nil,
        hand: Int64? = nil, mute: Participant.MuteState? = nil
    ) -> Participant {
        Participant(id: id, peer: peer, ssrc: nil, videoDescription: nil, presentationDescription: nil, joinTimestamp: join,
                    raiseHandRating: hand, hasRaiseHand: hand != nil, activityTimestamp: activity, activityRank: rank,
                    muteState: mute, volume: nil, about: nil, joinedVideo: false, paidStarsTotal: nil)
    }

    private func participantState(_ participants: [Participant]) -> Participants {
        Participants(participants: participants, nextParticipantsFetchOffset: "cursor", adminIds: [], isCreator: false,
                     defaultParticipantsAreMuted: .init(isMuted: false, canChange: true),
                     messagesAreEnabled: .init(isEnabled: true, canChange: true, sendPaidMessagesStars: nil),
                     sortAscending: true, recordingStartTimestamp: nil, title: "Call", scheduleTimestamp: nil,
                     subscribedToScheduled: false, totalCount: 99, isVideoEnabled: true, unmutedVideoLimit: 5,
                     isStream: false, sendPaidMessagesStars: nil, defaultSendAs: nil, version: 12)
    }

    private func makePeer(_ id: Int64) -> EnginePeer {
        .user(TelegramUser(id: PeerId(id), accessHash: nil, firstName: "Caller", lastName: nil, username: nil,
                           phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                           usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                           profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil))
    }

    private func chatMessage(
        stableId: Int = 42, isIncoming: Bool = false, author: EnginePeer? = nil, isFromAdmin: Bool = true,
        text: String = "Hi", entities: [MessageTextEntity] = [], lifetime: Int32 = 40, paidStars: Int64? = 9_007_199_254_740_993
    ) -> ChatMessage {
        ChatMessage(id: .init(space: .local, id: 78), stableId: stableId, isIncoming: isIncoming, author: author,
                    isFromAdmin: isFromAdmin, text: text, entities: entities, date: 90, lifetime: lifetime, paidStars: paidStars)
    }
}
