import XCTest
@testable import ProfileModel

/// A contact's avatar upload on the header (slice 3b; today's `PeerInfoEditingAvatarOverlayNode`): a custom photo
/// shows with its progress, a suggestion never does, and the overlay clears once the upload ends.
final class ProfileAvatarUploadTests: XCTestCase {
    func test_upload_suggestShowsNoOverlay() {
        XCTAssertNil(profileAvatarUploadOverlay(mode: .suggest, progress: .value(0.5), isEnded: false))
        XCTAssertNil(profileAvatarUploadOverlay(mode: .suggest, progress: nil, isEnded: false))
    }

    func test_upload_progressFloor() {
        XCTAssertEqual(profileAvatarUploadOverlay(mode: .custom, progress: .value(0.0), isEnded: false), ProfileAvatarUploadOverlay(progress: 0.027))
        XCTAssertEqual(profileAvatarUploadOverlay(mode: .custom, progress: nil, isEnded: false), ProfileAvatarUploadOverlay(progress: 0.027))
        XCTAssertEqual(profileAvatarUploadOverlay(mode: .custom, progress: .value(0.6), isEnded: false), ProfileAvatarUploadOverlay(progress: 0.6))
        XCTAssertEqual(profileAvatarUploadOverlay(mode: .custom, progress: .indefinite, isEnded: false), ProfileAvatarUploadOverlay(progress: nil))
    }

    /// Final review: today's avatar tap cancels a running custom upload (`PeerInfoScreen.swift:1627-1634`, edit mode
    /// `PeerInfoHeaderNode.swift:432-433`), whatever it would do otherwise; the ring's cancel mark means that.
    func test_avatarTap_cancelsARunningCustomUpload() {
        XCTAssertEqual(profileAvatarTapDuringUpload(isUploadingCustom: true, otherwise: .openGallery), .cancelUpload)
        XCTAssertEqual(profileAvatarTapDuringUpload(isUploadingCustom: true, otherwise: nil), .cancelUpload)
        XCTAssertEqual(profileAvatarTapDuringUpload(isUploadingCustom: false, otherwise: .expandPhoto), .expandPhoto)
        XCTAssertNil(profileAvatarTapDuringUpload(isUploadingCustom: false, otherwise: nil))
    }

    func test_upload_endedClears() {
        XCTAssertNil(profileAvatarUploadOverlay(mode: .custom, progress: .value(1.0), isEnded: true))
    }

    /// An own bot's photo (slice 4b) uploads on the avatar as a custom photo does (today's `setupProfilePhotoUpload`
    /// leaves out only a suggestion and a fallback), and the avatar's tap cancels it.
    func test_upload_genericShowsOverlay() {
        XCTAssertEqual(profileAvatarUploadOverlay(mode: .generic, progress: nil, isEnded: false), ProfileAvatarUploadOverlay(progress: ProfileAvatarUploadOverlay.minimumProgress))
        XCTAssertEqual(profileAvatarUploadOverlay(mode: .generic, progress: .value(0.5), isEnded: false), ProfileAvatarUploadOverlay(progress: 0.5))
        XCTAssertEqual(profileAvatarUploadOverlay(mode: .generic, progress: .indefinite, isEnded: false), ProfileAvatarUploadOverlay(progress: nil))
        XCTAssertTrue(ProfileAvatarEditMode.generic.showsUploadOnAvatar)
        XCTAssertTrue(ProfileAvatarEditMode.custom.showsUploadOnAvatar)
        XCTAssertFalse(ProfileAvatarEditMode.suggest.showsUploadOnAvatar)
    }

    /// Settings v2's modes (today's `setupProfilePhotoUpload`): an accepted suggestion uploads on the avatar, the public
    /// photo shows the global overlay only.
    func test_upload_acceptShowsOnAvatarFallbackDoesNot() {
        XCTAssertTrue(ProfileAvatarEditMode.accept.showsUploadOnAvatar)
        XCTAssertFalse(ProfileAvatarEditMode.fallback.showsUploadOnAvatar)
    }

    /// The public photo's emoji editor starts from the shown photo's emoji, as today's in every Settings mode
    /// (PeerInfoScreenAvatarSetup's header item, the review's minor 5).
    func test_publicPhotoEmojiEditor_startsFromTheShownPhoto() {
        XCTAssertTrue(profileEmojiEditorStartsFromCurrentPhoto(mode: .fallback))
    }
}
