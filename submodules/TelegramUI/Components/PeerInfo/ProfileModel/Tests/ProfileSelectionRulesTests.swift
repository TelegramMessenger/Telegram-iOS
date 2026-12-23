import XCTest
@testable import ProfileModel

/// Message selection's toggle and the selection panel's copy-protection tip (report K §5.1, §5.3).
final class ProfileSelectionRulesTests: XCTestCase {
    private let a = ProfileMessageRef(peerId: 42, namespace: 0, id: 1)
    private let b = ProfileMessageRef(peerId: 42, namespace: 0, id: 2)
    private let c = ProfileMessageRef(peerId: 42, namespace: 0, id: 3)

    // MARK: Toggle

    func test_toggle_deselectWithoutSelection_isEmptySelection() {
        // Today's toggle: with no selection a deselect still enters selection mode, empty (Review Focus 2).
        XCTAssertEqual(profileToggledSelection(nil, ids: [self.a], value: false), [])
        // Selecting the first item of an empty selection works.
        XCTAssertEqual(profileToggledSelection([], ids: [self.a], value: true), [self.a])
    }

    func test_toggle_insertsAndRemoves() {
        XCTAssertEqual(profileToggledSelection(nil, ids: [self.a, self.b], value: true), [self.a, self.b])
        XCTAssertEqual(profileToggledSelection([self.a], ids: [self.b, self.c], value: true), [self.a, self.b, self.c])
        XCTAssertEqual(profileToggledSelection([self.a, self.b], ids: [self.a], value: false), [self.b])
        XCTAssertEqual(profileToggledSelection([self.a, self.b], ids: [self.a, self.b], value: false), [])
        // Removing an id that is not selected changes nothing; inserting a selected one neither.
        XCTAssertEqual(profileToggledSelection([self.a], ids: [self.c], value: false), [self.a])
        XCTAssertEqual(profileToggledSelection([self.a], ids: [self.a], value: true), [self.a])
    }

    // MARK: The copy-protection tip

    func test_tipPeer_plainUserIsSecret() {
        // Today's panel shows a plain user the secret-chat text.
        XCTAssertEqual(profileCopyProtectionTipPeer(firstAuthorIsBot: false, peerIsBot: false, isVerificationCodes: false, isUser: true, isBroadcastChannel: false), .secret)
        XCTAssertEqual(profileCopyProtectionTipPeer(firstAuthorIsBot: false, peerIsBot: false, isVerificationCodes: false, isUser: false, isBroadcastChannel: true), .channel)
        XCTAssertEqual(profileCopyProtectionTipPeer(firstAuthorIsBot: false, peerIsBot: false, isVerificationCodes: false, isUser: false, isBroadcastChannel: false), .group)
    }

    func test_tipPeer_botWins() {
        // A bot author among the messages, or the profile's own bot, names a bot, whatever the peer.
        XCTAssertEqual(profileCopyProtectionTipPeer(firstAuthorIsBot: true, peerIsBot: false, isVerificationCodes: false, isUser: false, isBroadcastChannel: true), .bot)
        XCTAssertEqual(profileCopyProtectionTipPeer(firstAuthorIsBot: true, peerIsBot: false, isVerificationCodes: false, isUser: true, isBroadcastChannel: false), .bot)
        XCTAssertEqual(profileCopyProtectionTipPeer(firstAuthorIsBot: false, peerIsBot: true, isVerificationCodes: false, isUser: true, isBroadcastChannel: false), .bot)
    }

    func test_tipPeer_verificationCodesIsNotBot() {
        // The verification-codes bot is not named a bot: the profile's peer is then a plain user.
        XCTAssertEqual(profileCopyProtectionTipPeer(firstAuthorIsBot: false, peerIsBot: true, isVerificationCodes: true, isUser: true, isBroadcastChannel: false), .secret)
    }
}
