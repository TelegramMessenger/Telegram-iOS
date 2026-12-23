import XCTest
@testable import ProfileModel

/// A contact's edit mode (slice 3a; today's `peerInfoCanEdit`, `editingItems`' user branch and Done's contact branch,
/// `PeerInfoData.swift:2866-2876`, `PeerInfoProfileItems.swift:1090-1169`, `PeerInfoScreen.swift:1903-2002`).
final class ProfileEditTests: XCTestCase {
    /// Slice 4b: today's `peerInfoCanEdit` gives a bot Edit when it is the account's own (`.canEdit`), whatever the
    /// contact status; a deleted account never.
    func test_canEdit_ownBotOnly() {
        XCTAssertTrue(profileCanEdit(isDeleted: false, isBot: true, isEditableBot: true, isContact: false))
        XCTAssertTrue(profileCanEdit(isDeleted: false, isBot: true, isEditableBot: true, isContact: nil))
        XCTAssertFalse(profileCanEdit(isDeleted: false, isBot: true, isEditableBot: false, isContact: true))
        XCTAssertFalse(profileCanEdit(isDeleted: true, isBot: true, isEditableBot: true, isContact: true))
    }

    func test_canEdit_contactOnly() {
        XCTAssertTrue(profileCanEdit(isDeleted: false, isBot: false, isEditableBot: false, isContact: true))
        // Today's: an unknown contact status counts as a contact.
        XCTAssertTrue(profileCanEdit(isDeleted: false, isBot: false, isEditableBot: false, isContact: nil))
        XCTAssertFalse(profileCanEdit(isDeleted: false, isBot: false, isEditableBot: false, isContact: false))
        XCTAssertFalse(profileCanEdit(isDeleted: true, isBot: false, isEditableBot: false, isContact: true))
        // Bots edit in slice 4.
        XCTAssertFalse(profileCanEdit(isDeleted: false, isBot: true, isEditableBot: false, isContact: true))
    }

    /// No suggestion, no personal photo: the data section is Set Photo and its comment (slice 3b).
    private let noPhoto = ProfileEditPhotoState(canSuggest: false, hasPersonalPhoto: false, isUploadingCustom: false, originalIsVideo: nil, personalIsVideo: false)

    func test_editSections_contact() {
        XCTAssertEqual(profileUserEditSections(isSupport: false, isContact: true, canSuggestBirthday: true, hasCachedData: true, photo: noPhoto), [[.note, .noteInfo], [.suggestBirthday, .customPhoto(isChange: false), .customPhotoInfo], [.deleteContact]])
        XCTAssertEqual(profileUserEditSections(isSupport: false, isContact: true, canSuggestBirthday: false, hasCachedData: true, photo: noPhoto), [[.note, .noteInfo], [.customPhoto(isChange: false), .customPhotoInfo], [.deleteContact]])
    }

    func test_editSections_support_deleteOnly() {
        XCTAssertEqual(profileUserEditSections(isSupport: true, isContact: true, canSuggestBirthday: true, hasCachedData: true, photo: noPhoto), [[.deleteContact]])
    }

    /// Today's note item exists only with the user's cached data (`PeerInfoProfileItems.swift:1093`).
    func test_editSections_noCachedData_noNote() {
        XCTAssertEqual(profileUserEditSections(isSupport: false, isContact: true, canSuggestBirthday: false, hasCachedData: false, photo: noPhoto), [[.customPhoto(isChange: false), .customPhotoInfo], [.deleteContact]])
    }

    /// Slice 3b: today's `.peerDataSettings` rows (`PeerInfoProfileItems.swift:1106-1160`).
    func test_photoRows_contactWithoutPersonalPhoto() {
        let photo = ProfileEditPhotoState(canSuggest: true, hasPersonalPhoto: false, isUploadingCustom: false, originalIsVideo: nil, personalIsVideo: false)
        XCTAssertEqual(profileUserEditSections(isSupport: false, isContact: true, canSuggestBirthday: true, hasCachedData: true, photo: photo)[1], [.suggestBirthday, .suggestPhoto, .customPhoto(isChange: false), .customPhotoInfo])
    }

    func test_photoRows_personalPhoto_changeAndReset() {
        let photo = ProfileEditPhotoState(canSuggest: true, hasPersonalPhoto: true, isUploadingCustom: false, originalIsVideo: false, personalIsVideo: false)
        XCTAssertEqual(profileUserEditSections(isSupport: false, isContact: true, canSuggestBirthday: false, hasCachedData: true, photo: photo)[1], [.suggestPhoto, .customPhoto(isChange: true), .resetPhoto(.resetPhoto), .customPhotoInfo])
    }

    func test_photoRows_uploading_changeAndReset() {
        let photo = ProfileEditPhotoState(canSuggest: false, hasPersonalPhoto: false, isUploadingCustom: true, originalIsVideo: nil, personalIsVideo: false)
        XCTAssertEqual(profileUserEditSections(isSupport: false, isContact: true, canSuggestBirthday: false, hasCachedData: true, photo: photo)[1], [.customPhoto(isChange: true), .resetPhoto(.removePhoto), .customPhotoInfo])
    }

    func test_photoRows_support_none() {
        let photo = ProfileEditPhotoState(canSuggest: true, hasPersonalPhoto: true, isUploadingCustom: false, originalIsVideo: nil, personalIsVideo: false)
        XCTAssertEqual(profileUserEditSections(isSupport: true, isContact: true, canSuggestBirthday: true, hasCachedData: true, photo: photo), [[.deleteContact]])
    }

    func test_photoRows_suggestNeedsCachedDataWithoutPaidMessages() {
        let photo = ProfileEditPhotoState(canSuggest: false, hasPersonalPhoto: false, isUploadingCustom: false, originalIsVideo: nil, personalIsVideo: false)
        XCTAssertFalse(profileUserEditSections(isSupport: false, isContact: true, canSuggestBirthday: false, hasCachedData: true, photo: photo)[1].contains(.suggestPhoto))
    }

    func test_photoResetTitle() {
        XCTAssertEqual(profilePhotoResetTitle(originalIsVideo: true, personalIsVideo: false), .resetVideo)
        XCTAssertEqual(profilePhotoResetTitle(originalIsVideo: false, personalIsVideo: true), .resetPhoto)
        XCTAssertEqual(profilePhotoResetTitle(originalIsVideo: nil, personalIsVideo: true), .removeVideo)
        XCTAssertEqual(profilePhotoResetTitle(originalIsVideo: nil, personalIsVideo: false), .removePhoto)
    }

    func test_pickerDelete_onlyWithPersonalPhoto() {
        XCTAssertTrue(profileAvatarPickerCanDelete(hasPersonalPhoto: true))
        XCTAssertFalse(profileAvatarPickerCanDelete(hasPersonalPhoto: false))
    }

    /// The note field follows the data's note whenever it changes, typed or not, as today's
    /// (`PeerInfoScreenNoteListItem.swift:72-75`): a cached record can come before the full user, and a draft typed in
    /// that window must not be saved over a note the user never saw.
    func test_noteTakesUpdate_first() {
        XCTAssertTrue(profileNoteTakesUpdate(applied: nil as String?, incoming: "n"))
    }

    func test_noteTakesUpdate_sameNote_no() {
        XCTAssertFalse(profileNoteTakesUpdate(applied: "n", incoming: "n"))
    }

    func test_noteTakesUpdate_changedNote_replacesEvenATypedDraft() {
        XCTAssertTrue(profileNoteTakesUpdate(applied: "", incoming: "n"))
    }

    /// A note's entities come out of a dictionary walk, so the same note can list them in another order: they compare
    /// as a multiset (the scoped review of 1d2f215179).
    func test_sameElements_ignoresOrder() {
        XCTAssertTrue(profileSameElements(["bold", "italic"], ["italic", "bold"]))
        XCTAssertTrue(profileSameElements([String](), []))
    }

    func test_sameElements_countsRepeats() {
        XCTAssertFalse(profileSameElements(["bold", "bold"], ["bold", "italic"]))
        XCTAssertFalse(profileSameElements(["bold"], ["bold", "bold"]))
        XCTAssertFalse(profileSameElements(["bold"], ["italic"]))
    }

    func test_contactSave_unchanged() {
        XCTAssertEqual(profileContactSave(firstName: "A", lastName: "B", originalFirstName: "A", originalLastName: "B", note: "n", originalNote: "n"), .unchanged)
        // A note never touched is not an edit.
        XCTAssertEqual(profileContactSave(firstName: "A", lastName: "B", originalFirstName: "A", originalLastName: "B", note: nil as String?, originalNote: "n"), .unchanged)
    }

    func test_contactSave_emptyNamesInvalid_onlyWhenChanged() {
        XCTAssertEqual(profileContactSave(firstName: "", lastName: "", originalFirstName: "A", originalLastName: "", note: nil as String?, originalNote: nil), .invalidName)
    }

    func test_contactSave_lastNameAloneSaves() {
        XCTAssertEqual(profileContactSave(firstName: "", lastName: "B", originalFirstName: "A", originalLastName: "", note: nil as String?, originalNote: nil), .save(name: ProfileContactName(first: "", last: "B"), note: nil))
    }

    func test_contactSave_noteOnly() {
        XCTAssertEqual(profileContactSave(firstName: "A", lastName: "", originalFirstName: "A", originalLastName: "", note: "x", originalNote: "n"), .save(name: nil, note: "x"))
    }

    /// Decision 3: the edit page does not collapse; past 0 the soft edge fades in over the collapsed header's 20 pt.
    func test_editPocketAlpha_fadesInOver20pt() {
        XCTAssertEqual(profileEditPocketAlpha(scroll: -30.0), 0.0)
        XCTAssertEqual(profileEditPocketAlpha(scroll: 0.0), 0.0)
        XCTAssertEqual(profileEditPocketAlpha(scroll: 10.0), 0.5, accuracy: 0.0001)
        XCTAssertEqual(profileEditPocketAlpha(scroll: 20.0), 1.0)
        XCTAssertEqual(profileEditPocketAlpha(scroll: 400.0), 1.0)
        XCTAssertLessThan(profileEditPocketAlpha(scroll: 5.0), 0.25)
    }

    /// Task 4: a focused field and 16 pt around it sit between the bar (top inset 100) and the keyboard (300) of an
    /// 874 pt page; nil when it already does.
    func test_editFocusOffset_visibleFieldStays() {
        XCTAssertNil(profileEditFocusOffset(offset: 0.0, fieldMinY: 300.0, fieldMaxY: 352.0, viewportHeight: 874.0, topInset: 100.0, keyboardHeight: 300.0, margin: 16.0, maxOffset: 600.0))
    }

    func test_editFocusOffset_fieldUnderKeyboardScrollsUp() {
        // Room ends at 874 − 300 = 574; the field's bottom plus 16 is 716: scroll 142.
        XCTAssertEqual(profileEditFocusOffset(offset: 0.0, fieldMinY: 650.0, fieldMaxY: 700.0, viewportHeight: 874.0, topInset: 100.0, keyboardHeight: 300.0, margin: 16.0, maxOffset: 600.0), 142.0)
    }

    func test_editFocusOffset_fieldUnderBarScrollsDown() {
        // Scrolled 300: the field at 320 is under the bar (300 + 100): its top less 16 comes to 100.
        XCTAssertEqual(profileEditFocusOffset(offset: 300.0, fieldMinY: 320.0, fieldMaxY: 372.0, viewportHeight: 874.0, topInset: 100.0, keyboardHeight: 300.0, margin: 16.0, maxOffset: 600.0), 204.0)
    }

    func test_editFocusOffset_tallFieldKeepsItsBottom() {
        // 500 pt tall, 474 pt of room: its end (the caret's while typing) wins.
        XCTAssertEqual(profileEditFocusOffset(offset: 0.0, fieldMinY: 200.0, fieldMaxY: 700.0, viewportHeight: 874.0, topInset: 100.0, keyboardHeight: 300.0, margin: 16.0, maxOffset: 600.0), 142.0)
    }

    func test_editFocusOffset_clampedToThePage() {
        XCTAssertEqual(profileEditFocusOffset(offset: 0.0, fieldMinY: 650.0, fieldMaxY: 700.0, viewportHeight: 874.0, topInset: 100.0, keyboardHeight: 300.0, margin: 16.0, maxOffset: 80.0), 80.0)
        XCTAssertEqual(profileEditFocusOffset(offset: 50.0, fieldMinY: 20.0, fieldMaxY: 72.0, viewportHeight: 874.0, topInset: 100.0, keyboardHeight: 0.0, margin: 16.0, maxOffset: 600.0), 0.0)
    }

    func test_contactSave_nameAndNote() {
        XCTAssertEqual(profileContactSave(firstName: "C", lastName: "", originalFirstName: "A", originalLastName: "", note: "x", originalNote: nil), .save(name: ProfileContactName(first: "C", last: ""), note: "x"))
    }
}
