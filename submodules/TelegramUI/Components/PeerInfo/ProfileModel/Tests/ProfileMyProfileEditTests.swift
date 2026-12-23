import XCTest
@testable import ProfileModel

/// My Profile's edit mode (slice 7b, O §6; today's `settingsEditingItems`, SI:372-574, without Add Account and Log Out).
final class ProfileMyProfileEditTests: XCTestCase {
    /// The page: the bio card with its privacy comment, Birthday (closed) with its privacy, then Phone, Username, Your
    /// Colour, Chat Automation and its comment. No Add Another Account, no Log Out.
    func test_myProfileEdit_sections() {
        let f = ProfileMyProfileEditFacts(phone: "+1 555", username: "@me", birthdayPrivacy: .contacts)
        XCTAssertEqual(profileMyProfileEditSections(f), [
            [.note, .myProfileBioPrivacy],
            [.myProfileBirthday(text: nil, isOpen: false), .myProfileBirthdayPrivacy],
            [.myProfilePhone("+1 555"), .myProfileUsername("@me"), .myProfileColor, .myProfileChatAutomation(botTitle: nil), .myProfileChatAutomationInfo]
        ])
    }

    /// The bio waits for the cached data; the birthday's privacy comment waits for the privacy settings.
    func test_myProfileEdit_waits() {
        let f = ProfileMyProfileEditFacts(hasCachedData: false)
        XCTAssertEqual(profileMyProfileEditSections(f).first, [.myProfileBirthday(text: nil, isOpen: false)])
    }

    /// An open birthday with a value shows the picker and Remove (SI:453-460); an open one without a value only the row.
    func test_myProfileEdit_birthdayOpen() {
        var f = ProfileMyProfileEditFacts(birthday: "1 Jan", isEditingBirthday: true)
        XCTAssertEqual(profileMyProfileEditSections(f)[1], [.myProfileBirthday(text: "1 Jan", isOpen: true), .myProfileBirthdayPicker, .myProfileBirthdayRemove])
        f.birthday = nil
        XCTAssertEqual(profileMyProfileEditSections(f)[1], [.myProfileBirthday(text: nil, isOpen: true)])
    }

    /// Personal Channel when one is set or the account has channels to pick from (SI:514-529).
    func test_myProfileEdit_personalChannel() {
        let f = ProfileMyProfileEditFacts(showsPersonalChannel: true, personalChannelTitle: "My Channel", automationBotTitle: "@bot")
        XCTAssertEqual(profileMyProfileEditSections(f).last, [.myProfilePhone(""), .myProfileUsername(""), .myProfileColor, .myProfilePersonalChannel(title: "My Channel"), .myProfileChatAutomation(botTitle: "@bot"), .myProfileChatAutomationInfo])
    }

    /// The bio's privacy comment (SI:419-433): the empty text for an empty bio or before the settings load, else the
    /// audience.
    func test_myProfileEdit_bioPrivacyComment() {
        XCTAssertEqual(profileBioPrivacyComment(bioIsEmpty: true, privacy: .everyone), .empty)
        XCTAssertEqual(profileBioPrivacyComment(bioIsEmpty: false, privacy: nil), .empty)
        XCTAssertEqual(profileBioPrivacyComment(bioIsEmpty: false, privacy: .contacts), .audience(.contacts))
    }

    /// What each row opens (today's `openSettings`, `editingOpen*`); the comments open nothing.
    func test_myProfileEdit_rowActions() {
        XCTAssertEqual(profileMyProfileEditRowAction(.myProfileBirthday(text: nil, isOpen: false)), .toggleBirthdayEditing)
        XCTAssertEqual(profileMyProfileEditRowAction(.myProfileBirthdayRemove), .removeBirthday)
        XCTAssertEqual(profileMyProfileEditRowAction(.myProfilePhone("")), .editPhoneNumber)
        XCTAssertEqual(profileMyProfileEditRowAction(.myProfileUsername("")), .editUsername)
        XCTAssertEqual(profileMyProfileEditRowAction(.myProfileColor), .openUserAppearance)
        XCTAssertEqual(profileMyProfileEditRowAction(.myProfilePersonalChannel(title: nil)), .openPersonalChannelSetup)
        XCTAssertEqual(profileMyProfileEditRowAction(.myProfileChatAutomation(botTitle: nil)), .openChatAutomation)
        XCTAssertNil(profileMyProfileEditRowAction(.myProfileChatAutomationInfo))
        XCTAssertNil(profileMyProfileEditRowAction(.myProfileBirthdayPicker))
    }

    /// Done (PIS:1760-1859): a bio over the limit shakes and stays; nothing changed leaves; an empty first name shakes and
    /// stays (today's sends it and fails silently, O §11 #16: not ported); otherwise what changed is saved.
    func test_myProfileSave() {
        func save(first: String = "A", last: String = "B", bio: String = "Bio", birthdayChanged: Bool = false) -> ProfileMyProfileSave {
            return profileMyProfileSave(firstName: first, lastName: last, bio: bio, bioLimit: 5, originalFirstName: "A", originalLastName: "B", originalBio: "Bio", birthdayChanged: birthdayChanged)
        }
        XCTAssertEqual(save(), .leave)
        XCTAssertEqual(save(bio: "Too long"), .invalidBio)
        XCTAssertEqual(save(first: ""), .invalidName)
        XCTAssertEqual(save(first: "C"), .save(name: true, bio: false, birthday: false))
        XCTAssertEqual(save(bio: "Hi"), .save(name: false, bio: true, birthday: false))
        XCTAssertEqual(save(birthdayChanged: true), .save(name: false, bio: false, birthday: true))
    }

    /// Today's checks the limit only on a bio the user typed in (`updatingBio`): a bio over a lowered limit (Premium
    /// lapsed) that was not touched never blocks renaming or the birthday (7b review I4).
    func test_myProfileSave_untouchedBioOverLimit_saves() {
        func save(first: String = "A", bio: String, birthdayChanged: Bool = false) -> ProfileMyProfileSave {
            return profileMyProfileSave(firstName: first, lastName: "B", bio: bio, bioLimit: 5, originalFirstName: "A", originalLastName: "B", originalBio: "Long bio", birthdayChanged: birthdayChanged)
        }
        XCTAssertEqual(save(first: "C", bio: "Long bio"), .save(name: true, bio: false, birthday: false))
        XCTAssertEqual(save(bio: "Long bio", birthdayChanged: true), .save(name: false, bio: false, birthday: true))
        XCTAssertEqual(save(bio: "Long bio"), .leave)
        XCTAssertEqual(save(bio: "Longer bio"), .invalidBio)
    }
}
