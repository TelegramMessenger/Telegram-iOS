import Foundation
import XCTest
import TelegramCore
import AccountContext
@testable import TelegramCallsUI

// Who a call's Picture in Picture window shows (spec "What the window shows"): a pin first, then someone else's screen
// share, then the speaker (camera on or off) with a 2 s hold, and before anyone else has spoken your own camera.
final class CallPictureInPictureSubjectRuleTests: XCTestCase {
    private func peer(_ n: Int64) -> GroupCallParticipantsContext.Participant.Id {
        return .peer(EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(n)))
    }

    private func p(_ n: Int64, isSelf: Bool = false, camera: Bool = false, share: Bool = false, speaking: Bool = false) -> CallPictureInPictureParticipant {
        return CallPictureInPictureParticipant(id: self.peer(n), isSelf: isSelf, hasCamera: camera, hasScreenShare: share, isSpeaking: speaking)
    }

    private func subject(_ n: Int64, share: Bool = false) -> CallPictureInPictureSubject {
        return CallPictureInPictureSubject(id: self.peer(n), isScreenShare: share)
    }

    func testPinnedWins() {
        var rule = CallPictureInPictureSubjectRule()
        let participants = [p(1, isSelf: true), p(2, camera: true), p(3, share: true), p(4, speaking: true)]
        let _ = rule.update(participants: participants, pinned: subject(2), ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(2))
    }

    func testPinnedOwnScreenShareIsIgnored() {
        var rule = CallPictureInPictureSubjectRule()
        let participants = [p(1, isSelf: true, share: true), p(4, speaking: true)]
        let _ = rule.update(participants: participants, pinned: subject(1, share: true), ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(4))
    }

    func testPinnedThatEndedFallsThrough() {
        var rule = CallPictureInPictureSubjectRule()
        let participants = [p(1, isSelf: true), p(2, camera: true), p(4, speaking: true)]
        let _ = rule.update(participants: participants, pinned: subject(2, share: true), ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(4))
    }

    func testOthersScreenShareBeatsSpeaker() {
        var rule = CallPictureInPictureSubjectRule()
        let participants = [p(1, isSelf: true), p(3, share: true), p(4, speaking: true)]
        let _ = rule.update(participants: participants, pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(3, share: true))
    }

    func testOwnScreenShareIsNeverShown() {
        var rule = CallPictureInPictureSubjectRule()
        let _ = rule.update(participants: [p(1, isSelf: true, share: true), p(4, speaking: true)], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(4))

        var alone = CallPictureInPictureSubjectRule()
        let _ = alone.update(participants: [p(1, isSelf: true, share: true), p(2)], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(alone.subject, subject(2))
    }

    func testSpeakerWithoutCameraIsShown() {
        var rule = CallPictureInPictureSubjectRule()
        let participants = [p(1, isSelf: true), p(2, camera: true), p(4, speaking: true)]
        let _ = rule.update(participants: participants, pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(4))
    }

    func testHoldReturnsReevaluationTime() {
        var rule = CallPictureInPictureSubjectRule()
        let first = rule.update(participants: [p(1, isSelf: true), p(2, speaking: true), p(3)], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(2))
        XCTAssertNil(first)

        let thirdSpeaks = [p(1, isSelf: true), p(2), p(3, speaking: true)]
        let held = rule.update(participants: thirdSpeaks, pinned: nil, ownCameraIsSending: true, timestamp: 1.0)
        XCTAssertEqual(rule.subject, subject(2))
        XCTAssertEqual(held, 2.0)

        let _ = rule.update(participants: thirdSpeaks, pinned: nil, ownCameraIsSending: true, timestamp: 2.0)
        XCTAssertEqual(rule.subject, subject(3))
    }

    func testNobodySpeakingKeepsCurrent() {
        var rule = CallPictureInPictureSubjectRule()
        let _ = rule.update(participants: [p(1, isSelf: true), p(2, speaking: true), p(3, camera: true)], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(2))
        let next = rule.update(participants: [p(1, isSelf: true), p(2), p(3, camera: true)], pinned: nil, ownCameraIsSending: true, timestamp: 5.0)
        XCTAssertEqual(rule.subject, subject(2))
        XCTAssertNil(next)
    }

    func testBeforeAnyoneSpokeShowsOwnCamera() {
        let participants = [p(1, isSelf: true, camera: true), p(2, camera: true)]

        var sending = CallPictureInPictureSubjectRule()
        let _ = sending.update(participants: participants, pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(sending.subject, subject(1))

        var notSending = CallPictureInPictureSubjectRule()
        let _ = notSending.update(participants: participants, pinned: nil, ownCameraIsSending: false, timestamp: 0.0)
        XCTAssertEqual(notSending.subject, subject(2))
    }

    func testBeforeAnyoneSpokeFallsBackToFirstOther() {
        var rule = CallPictureInPictureSubjectRule()
        let _ = rule.update(participants: [p(1, isSelf: true), p(2), p(3)], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(2))
    }

    func testOwnCameraNotChosenOnceSomeoneSpoke() {
        var rule = CallPictureInPictureSubjectRule()
        let _ = rule.update(participants: [p(1, isSelf: true, camera: true), p(2, speaking: true), p(3, camera: true)], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(2))
        let _ = rule.update(participants: [p(1, isSelf: true, camera: true), p(3, camera: true)], pinned: nil, ownCameraIsSending: true, timestamp: 5.0)
        XCTAssertEqual(rule.subject, subject(3))
    }

    func testSubjectLeavingIsReplacedWithoutHold() {
        var rule = CallPictureInPictureSubjectRule()
        let _ = rule.update(participants: [p(1, isSelf: true), p(2, speaking: true), p(3)], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertEqual(rule.subject, subject(2))
        let next = rule.update(participants: [p(1, isSelf: true), p(3, speaking: true), p(4)], pinned: nil, ownCameraIsSending: true, timestamp: 0.5)
        XCTAssertEqual(rule.subject, subject(3))
        XCTAssertNil(next)
    }

    func testEmptyParticipantsGiveNoSubject() {
        var rule = CallPictureInPictureSubjectRule()
        let next = rule.update(participants: [], pinned: nil, ownCameraIsSending: true, timestamp: 0.0)
        XCTAssertNil(rule.subject)
        XCTAssertNil(next)
    }

    func testAvailability() {
        XCTAssertTrue(CallPictureInPictureSubjectRule.isWindowAvailable(participants: [p(1, isSelf: true), p(2, camera: true)], ownCameraIsSending: true))
        XCTAssertTrue(CallPictureInPictureSubjectRule.isWindowAvailable(participants: [p(1, isSelf: true), p(2, share: true)], ownCameraIsSending: true))
        XCTAssertTrue(CallPictureInPictureSubjectRule.isWindowAvailable(participants: [p(1, isSelf: true, camera: true), p(2)], ownCameraIsSending: true))
        XCTAssertFalse(CallPictureInPictureSubjectRule.isWindowAvailable(participants: [p(1, isSelf: true, camera: true), p(2)], ownCameraIsSending: false))
        XCTAssertTrue(CallPictureInPictureSubjectRule.isWindowAvailable(participants: [p(1, isSelf: true, share: true), p(2)], ownCameraIsSending: true))
        XCTAssertFalse(CallPictureInPictureSubjectRule.isWindowAvailable(participants: [p(1, isSelf: true), p(2, speaking: true)], ownCameraIsSending: true))
    }

    // MARK: - Group calls: members in, video requests out

    private func peerId(_ n: Int64) -> EnginePeer.Id {
        return EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(n))
    }

    private func user(_ n: Int64) -> EnginePeer {
        return .user(TelegramUser(
            id: self.peerId(n), accessHash: nil, firstName: "U\(n)", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil
        ))
    }

    private func video(_ endpointId: String, isPaused: Bool = false) -> GroupCallParticipantsContext.Participant.VideoDescription {
        return GroupCallParticipantsContext.Participant.VideoDescription(endpointId: endpointId, ssrcGroups: [], audioSsrc: nil, isPaused: isPaused)
    }

    private func member(_ n: Int64, hasPeer: Bool = true, ssrc: UInt32? = 100, camera: String? = nil, share: String? = nil) -> GroupCallParticipantsContext.Participant {
        return GroupCallParticipantsContext.Participant(
            id: .peer(self.peerId(n)),
            peer: hasPeer ? self.user(n) : nil,
            ssrc: ssrc,
            videoDescription: camera.map { self.video($0) },
            presentationDescription: share.map { self.video($0) },
            joinTimestamp: 0,
            raiseHandRating: nil,
            hasRaiseHand: false,
            activityTimestamp: nil,
            activityRank: nil,
            muteState: nil,
            volume: nil,
            about: nil,
            joinedVideo: false,
            paidStarsTotal: nil
        )
    }

    func testParticipantsFromMembers() {
        let members = PresentationGroupCallMembers(
            participants: [member(1, camera: "c1"), member(2, share: "s2"), member(3), member(4, camera: "c4", share: "s4")],
            speakingParticipants: [self.peerId(3)],
            totalCount: 4,
            loadMoreToken: nil
        )
        let participants = CallPictureInPictureParticipant.participants(members: members, myPeerId: self.peerId(1))
        XCTAssertEqual(participants, [
            p(1, isSelf: true, camera: true),
            p(2, share: true),
            p(3, speaking: true),
            p(4, camera: true, share: true)
        ])
    }

    func testCameraRequestIsMedium() {
        let request = subject(7).videoRequest(participant: member(7, ssrc: 70, camera: "c7", share: "s7"))
        XCTAssertEqual(request?.endpointId, "c7")
        XCTAssertEqual(request?.audioSsrc, 70)
        XCTAssertEqual(request?.minQuality, .thumbnail)
        XCTAssertEqual(request?.maxQuality, .medium)
    }

    func testShareRequestIsFull() {
        let request = subject(7, share: true).videoRequest(participant: member(7, ssrc: 70, camera: "c7", share: "s7"))
        XCTAssertEqual(request?.endpointId, "s7")
        XCTAssertEqual(request?.minQuality, .thumbnail)
        XCTAssertEqual(request?.maxQuality, .full)
    }

    func testNoRequestWithoutSsrcOrPeer() {
        XCTAssertNil(subject(7).videoRequest(participant: member(7, ssrc: nil, camera: "c7")))
        XCTAssertNil(subject(7).videoRequest(participant: member(7, hasPeer: false, camera: "c7")))
        XCTAssertNil(subject(7, share: true).videoRequest(participant: member(7, camera: "c7")))
    }
}
