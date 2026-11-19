import XCTest
@testable import ProfileModel

/// The account's media-only profiles (slice 7a, O §2, §8): Saved Messages and a Saved sub-chat.
final class ProfileSavedMessagesTests: XCTestCase {
    /// Today's title (`PeerInfoHeaderNode.swift:1282-1313`): Saved Messages; My Notes for the account's own thread; Author
    /// Hidden for the anonymous saved peer; otherwise the saved peer's title.
    func test_savedMessagesTitle_savedMessages() {
        XCTAssertEqual(profileSavedMessagesTitle(isAccount: true, isThread: false, isAnonymous: false), .savedMessages)
    }

    func test_savedMessagesTitle_myNotes() {
        XCTAssertEqual(profileSavedMessagesTitle(isAccount: true, isThread: true, isAnonymous: false), .myNotes)
    }

    func test_savedMessagesTitle_authorHidden() {
        XCTAssertEqual(profileSavedMessagesTitle(isAccount: false, isThread: true, isAnonymous: true), .authorHidden)
    }

    func test_savedMessagesTitle_savedPeer() {
        XCTAssertEqual(profileSavedMessagesTitle(isAccount: false, isThread: true, isAnonymous: false), .savedPeer)
    }

    /// A media-only page has no cards or rows (today's builders run only under `!isMediaOnly`, PIS:5748-5881).
    func test_mediaOnly_content_empty() {
        var s = ProfileSnapshot(
            title: "Saved Messages",
            statusText: "",
            level: nil,
            badge: nil,
            look: .standard,
            buttons: [],
            isContact: false,
            isSupport: false,
            isDeleted: false,
            isBot: false,
            isFake: false,
            isScam: false,
            isBlocked: false,
            phone: "+1 555 0100",
            usernames: ProfileUsernames(main: "me", additional: []),
            birthday: nil,
            about: "Bio",
            note: nil,
            headerHasMore: false,
            canReport: false,
            hasEncryptionKey: false
        )
        s.isMediaOnly = true
        let content = profileContent(s)
        XCTAssertEqual(content.leadingCards, [])
        XCTAssertEqual(content.infoRows, [])
        XCTAssertEqual(content.sections, [])
    }
}
