import Foundation
import XCTest
import TelegramCore
import AccountContext
@testable import TelegramCallsUI

// A 1:1 call seen as two participants (you and the other person), so that whether its Picture in Picture window can
// start follows the same tested rule as a group call's (spec "Availability": anyone's camera or share, you included).
final class CallPictureInPicturePrivateCallTests: XCTestCase {
    private let me = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(1))
    private let other = EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(2))

    private func state(video: PresentationCallState.VideoState = .inactive, remoteVideo: PresentationCallState.RemoteVideoState = .inactive) -> PresentationCallState {
        return PresentationCallState(state: .active(0.0, nil, Data()), videoState: video, remoteVideoState: remoteVideo, remoteAudioState: .active, remoteBatteryLevel: .normal, supportsConferenceCalls: false)
    }

    private func isAvailable(_ state: PresentationCallState, ownCameraIsSending: Bool = true) -> Bool {
        let participants = CallPictureInPictureCoordinator.privateCallParticipants(state: state, accountPeerId: self.me, peerId: self.other)
        return CallPictureInPictureSubjectRule.isWindowAvailable(participants: participants, ownCameraIsSending: ownCameraIsSending)
    }

    func testParticipantsAreYouAndTheOtherPerson() {
        let participants = CallPictureInPictureCoordinator.privateCallParticipants(state: self.state(video: .active(isScreencast: false, endpointId: "l"), remoteVideo: .paused(endpointId: "r")), accountPeerId: self.me, peerId: self.other)
        XCTAssertEqual(participants, [
            CallPictureInPictureParticipant(id: .peer(self.me), isSelf: true, hasCamera: true, hasScreenShare: false, isSpeaking: false),
            CallPictureInPictureParticipant(id: .peer(self.other), isSelf: false, hasCamera: true, hasScreenShare: false, isSpeaking: false)
        ])
    }

    func testRemoteVideoMakesTheWindowAvailable() {
        XCTAssertTrue(self.isAvailable(self.state(remoteVideo: .active(endpointId: "r"))))
        XCTAssertTrue(self.isAvailable(self.state(remoteVideo: .paused(endpointId: "r"))))
    }

    func testOwnCameraCountsOnlyWhileSending() {
        XCTAssertTrue(self.isAvailable(self.state(video: .active(isScreencast: false, endpointId: "l"))))
        XCTAssertTrue(self.isAvailable(self.state(video: .paused(isScreencast: false, endpointId: "l"))))
        XCTAssertFalse(self.isAvailable(self.state(video: .active(isScreencast: false, endpointId: "l")), ownCameraIsSending: false))
    }

    func testOwnScreenShareCounts() {
        XCTAssertTrue(self.isAvailable(self.state(video: .active(isScreencast: true, endpointId: "l")), ownCameraIsSending: false))
    }

    func testNoVideoIsUnavailable() {
        XCTAssertFalse(self.isAvailable(self.state()))
        XCTAssertFalse(self.isAvailable(self.state(video: .notAvailable)))
    }
}
