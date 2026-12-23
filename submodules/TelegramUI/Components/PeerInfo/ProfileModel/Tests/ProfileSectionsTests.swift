import CoreGraphics
import XCTest
@testable import ProfileModel

/// The cards after the info card as sections (slice 4a; today's `InfoSection`, `PeerInfoProfileItems.swift:41-55`). A
/// user's page does not move: its action rows are one section, the verification footer under it, and nothing sits
/// under the info card.
final class ProfileSectionsTests: XCTestCase {
    private func snapshot(isContact: Bool, isBlocked: Bool = false, hasVerification: Bool = false) -> ProfileSnapshot {
        var s = ProfileSnapshot(
            title: "Peter",
            statusText: "online",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [.message, .mute(isMuted: false), .more],
            isContact: isContact,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: false,
            isScam: false,
            isBlocked: isBlocked,
            phone: nil,
            usernames: nil,
            birthday: nil,
            about: "Hello",
            note: nil,
            headerHasMore: true,
            canReport: true,
            hasEncryptionKey: false
        )
        s.hasVerification = hasVerification
        return s
    }

    func test_userSections_unchanged_nonContact() {
        let c = profileContent(snapshot(isContact: false))
        XCTAssertNil(c.infoFooter)
        XCTAssertEqual(c.sections, [ProfileSection(id: .actions, header: nil, rows: [.action(.addToContacts), .action(.block)], footer: nil)])
        XCTAssertEqual(c.actionRows, [.addToContacts, .block])
    }

    func test_userSections_unchanged_contactWithVerification() {
        let c = profileContent(snapshot(isContact: true, hasVerification: true))
        // No action rows: the verification footer alone, under the info card.
        XCTAssertEqual(c.sections, [ProfileSection(id: .actions, header: nil, rows: [], footer: .verification)])
        XCTAssertTrue(c.showsVerificationFooter)
    }

    func test_userSections_unchanged_contactWithoutAnything() {
        XCTAssertEqual(profileContent(snapshot(isContact: true)).sections, [])
    }
}
