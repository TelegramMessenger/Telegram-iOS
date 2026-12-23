import XCTest
import CoreGraphics
@testable import ProfileModel

/// The round avatar's tap, story ring and long-press menu (slice 2c; today's `PeerInfoScreen.swift:1622-1667`,
/// `:2410-2444`, `:2657-2730`, `PeerInfoAvatarTransformContainerNode.swift:127-196`, `AvatarNode.swift:1425-1500`).
final class ProfileAvatarTests: XCTestCase {
    func test_avatarTap_storiesFirst() {
        XCTAssertEqual(profileAvatarTap(hasStories: true, hasPhoto: true, fits: true, scroll: 0.0), .openStories)
        XCTAssertEqual(profileAvatarTap(hasStories: true, hasPhoto: false, fits: true, scroll: 0.0), .openStories)
    }

    func test_avatarTap_expandsWhereThePhotoFits() {
        XCTAssertEqual(profileAvatarTap(hasStories: false, hasPhoto: true, fits: true, scroll: 0.0), .expandPhoto)
    }

    func test_avatarTap_galleryWhereItDoesNotFit() {
        XCTAssertEqual(profileAvatarTap(hasStories: false, hasPhoto: true, fits: false, scroll: 0.0), .openGallery)
    }

    func test_avatarTap_nothingWithoutPhotoOrStories() {
        XCTAssertNil(profileAvatarTap(hasStories: false, hasPhoto: false, fits: true, scroll: 0.0))
    }

    func test_avatarTap_onlyUnscrolled() {
        XCTAssertNil(profileAvatarTap(hasStories: true, hasPhoto: true, fits: true, scroll: 10.0))
        XCTAssertEqual(profileAvatarTap(hasStories: false, hasPhoto: true, fits: true, scroll: -30.0), .expandPhoto)
    }

    func test_storyRing_noneWithoutItems() {
        XCTAssertNil(profileStoryRing(itemIds: [], maxReadId: 0, hasUnseenCloseFriends: false, hasLiveItems: false, isSelf: false))
    }

    func test_storyRing_countsThoseAfterMaxRead() {
        XCTAssertEqual(
            profileStoryRing(itemIds: [1, 2, 3, 4], maxReadId: 2, hasUnseenCloseFriends: true, hasLiveItems: true, isSelf: false),
            ProfileStoryRing(totalCount: 4, unseenCount: 2, hasUnseenCloseFriends: true, hasLiveItems: true)
        )
        XCTAssertEqual(profileStoryRing(itemIds: [1, 2], maxReadId: 2, hasUnseenCloseFriends: true, hasLiveItems: false, isSelf: true)?.hasUnseenCloseFriends, false)
    }

    func test_storyRing_metrics_120() {
        XCTAssertEqual(ProfileStoryRingMetrics.indicatorSide(avatarSide: 120.0), 108.0)
        XCTAssertEqual(ProfileStoryRingMetrics.avatarScale(avatarSide: 120.0), 0.9, accuracy: 0.0001)
    }

    // Report keeps the menu open: today's pushes the reasons into the same menu (`presentPeerReportOptions` with its
    // context controller).
    func test_avatarMenu_reportsThePhotoOrVideo() {
        XCTAssertEqual(profileAvatarMenu(hasPhoto: true, isPersonal: false, isVideo: false), [.item(ProfileMenuItem(kind: .reportProfilePhoto, action: .reportProfilePhoto, keepsMenuOpen: true))])
        XCTAssertEqual(profileAvatarMenu(hasPhoto: true, isPersonal: false, isVideo: true), [.item(ProfileMenuItem(kind: .reportProfileVideo, action: .reportProfilePhoto, keepsMenuOpen: true))])
    }

    func test_avatarMenu_noneForAPersonalPhotoOrNone() {
        XCTAssertEqual(profileAvatarMenu(hasPhoto: true, isPersonal: true, isVideo: false), [])
        XCTAssertEqual(profileAvatarMenu(hasPhoto: false, isPersonal: false, isVideo: false), [])
    }

    /// Final review I4: an own bot's emoji editor starts from its current photo's emoji markup, as today's; a contact's
    /// custom photo and a suggestion start empty (slice 3b's ruling).
    func test_emojiEditor_startsFromTheBotsOwnMarkup() {
        XCTAssertTrue(profileEmojiEditorStartsFromCurrentPhoto(mode: .generic))
        XCTAssertFalse(profileEmojiEditorStartsFromCurrentPhoto(mode: .custom))
        XCTAssertFalse(profileEmojiEditorStartsFromCurrentPhoto(mode: .suggest))
    }

    /// The editing avatar (today's `initiateAvatarExpansion(gallery: true)`): the gallery with photos; without, the
    /// photo setup where the profile can set one (an own bot), else nothing (a contact).
    func test_editAvatarTap_galleryWithPhotos_else_setup() {
        XCTAssertEqual(profileEditAvatarTap(hasPhotos: true, canSetPhoto: true), .openGallery)
        XCTAssertEqual(profileEditAvatarTap(hasPhotos: true, canSetPhoto: false), .openGallery)
        XCTAssertEqual(profileEditAvatarTap(hasPhotos: false, canSetPhoto: true), .openPhotoSetup)
        XCTAssertNil(profileEditAvatarTap(hasPhotos: false, canSetPhoto: false))
    }
}
