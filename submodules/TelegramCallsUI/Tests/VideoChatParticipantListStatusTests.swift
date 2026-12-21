import Foundation
import XCTest
import TelegramCore
@testable import TelegramCallsUI

/// Pins the status line of a participant row in the call's list: a participant you muted for yourself reads
/// "muted for you" (red, with a red crossed mic) over speaking, bio and "listening", as tdesktop and the old voice
/// chat list do.
final class VideoChatParticipantListStatusTests: XCTestCase {
    private typealias MuteState = GroupCallParticipantsContext.Participant.MuteState

    private func status(
        isMyPeer: Bool = false,
        muteState: MuteState? = nil,
        isSpeaking: Bool = false,
        volume: Int32? = nil,
        about: String? = nil
    ) -> VideoChatParticipantListStatus {
        return videoChatParticipantListStatus(isMyPeer: isMyPeer, muteState: muteState, isSpeaking: isSpeaking, volume: volume, about: about)
    }

    func testMutedForYouWinsOverListening() {
        XCTAssertEqual(status(muteState: MuteState(canUnmute: true, mutedByYou: true)), .mutedForYou)
    }

    func testMutedForYouWinsOverBio() {
        XCTAssertEqual(status(muteState: MuteState(canUnmute: true, mutedByYou: true), about: "Bio"), .mutedForYou)
    }

    func testMutedForYouWinsOverSpeaking() {
        XCTAssertEqual(status(muteState: MuteState(canUnmute: true, mutedByYou: true), isSpeaking: true, volume: 5000), .mutedForYou)
    }

    func testMutedForYouWinsOverAdminMute() {
        XCTAssertEqual(status(muteState: MuteState(canUnmute: false, mutedByYou: true)), .mutedForYou)
    }

    func testYouStaysYou() {
        XCTAssertEqual(status(isMyPeer: true, muteState: MuteState(canUnmute: true, mutedByYou: false), about: "Bio"), .you)
    }

    func testUnmutedForYouRestoresTheUsualStatus() {
        XCTAssertEqual(status(muteState: MuteState(canUnmute: true, mutedByYou: false)), .listening)
        XCTAssertEqual(status(muteState: MuteState(canUnmute: true, mutedByYou: false), about: "Bio"), .about("Bio"))
        XCTAssertEqual(status(muteState: nil, isSpeaking: true), .speaking(volumePercent: nil))
    }

    func testSpeakingShowsAVolumeOtherThanFullOnly() {
        XCTAssertEqual(status(isSpeaking: true, volume: 10000), .speaking(volumePercent: nil))
        XCTAssertEqual(status(isSpeaking: true, volume: 5000), .speaking(volumePercent: 50))
    }

    func testEmptyBioReadsListening() {
        XCTAssertEqual(status(about: ""), .listening)
    }

    func testMutedForYouIsNeverShownSpeaking() {
        XCTAssertFalse(videoChatParticipantListIsSpeaking(muteState: MuteState(canUnmute: true, mutedByYou: true), isSpeaking: true))
        XCTAssertTrue(videoChatParticipantListIsSpeaking(muteState: MuteState(canUnmute: true, mutedByYou: false), isSpeaking: true))
        XCTAssertTrue(videoChatParticipantListIsSpeaking(muteState: nil, isSpeaking: true))
        XCTAssertFalse(videoChatParticipantListIsSpeaking(muteState: nil, isSpeaking: false))
    }
}
