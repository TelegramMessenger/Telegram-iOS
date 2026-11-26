import XCTest
@testable import ProfileModel

/// The header buttons' animated icons (today's `PeerInfoHeaderButtonNode`): a mute button whose state flips plays the
/// new state's animation once; every other change, and a new button, shows the icon's last frame.
final class ProfileButtonIconTests: XCTestCase {
    func test_aFlipOfTheMuteStatePlays() {
        XCTAssertTrue(profileButtonIconPlays(from: .mute(isMuted: true), to: .mute(isMuted: false)))
        XCTAssertTrue(profileButtonIconPlays(from: .mute(isMuted: false), to: .mute(isMuted: true)))
    }

    func test_anUnchangedMuteStateDoesNotPlay() {
        // A relayout or a look switch (the ink) updates the icon without a change of state.
        XCTAssertFalse(profileButtonIconPlays(from: .mute(isMuted: true), to: .mute(isMuted: true)))
        XCTAssertFalse(profileButtonIconPlays(from: .mute(isMuted: false), to: .mute(isMuted: false)))
    }

    func test_aNewButtonOrAnotherKindDoesNotPlay() {
        XCTAssertFalse(profileButtonIconPlays(from: nil, to: .mute(isMuted: true)))
        XCTAssertFalse(profileButtonIconPlays(from: .more, to: .mute(isMuted: false)))
        XCTAssertFalse(profileButtonIconPlays(from: .mute(isMuted: true), to: .more))
        XCTAssertFalse(profileButtonIconPlays(from: .voiceChat, to: .liveStream))
    }
}
