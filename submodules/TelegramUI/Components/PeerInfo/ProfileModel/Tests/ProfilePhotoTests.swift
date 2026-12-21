import XCTest
import CoreGraphics
@testable import ProfileModel

/// The expanded photo's pose against the prototype's numbers on a 402 × 874 iPhone (row 86): the avatar's circle grows
/// into the band's square, its bottom corners square off and its top ones meet the screen's, the content below moves
/// 170 pt (`ProfileMorph.swift:1466-1602`).
final class ProfilePhotoTests: XCTestCase {
    private func input(expand: CGFloat, scroll: CGFloat = 0.0, restAvatarFrame: CGRect = CGRect(x: 141.0, y: 76.0, width: 120.0, height: 120.0), scrolledAvatarFrame: CGRect? = nil, bandMinX: CGFloat = 0.0, bandWidth: CGFloat = 402.0) -> ProfilePhotoInput {
        return ProfilePhotoInput(expand: expand, scroll: scroll, restAvatarFrame: restAvatarFrame, scrolledAvatarFrame: scrolledAvatarFrame, bandMinX: bandMinX, bandWidth: bandWidth, screenCornerRadius: 62.0, restStatusCenterY: 251.0)
    }

    // Closing while the page scrolls (one pan: open, close, scroll on): the circle is the round avatar where the page
    // draws it, drawn toward the island, and the square rides the page up.
    func test_photo_closingOnAScrolledPage_landsOnTheRoundAvatar() {
        let avatar = CGRect(x: 171.0, y: 30.0, width: 60.0, height: 60.0)
        XCTAssertEqual(profilePhoto(input(expand: 0.0, scroll: 100.0, scrolledAvatarFrame: avatar)).photoRect, avatar)
        XCTAssertEqual(profilePhoto(input(expand: 1.0, scroll: 100.0, scrolledAvatarFrame: avatar)).photoRect, CGRect(x: 0.0, y: -100.0, width: 402.0, height: 402.0))
    }

    // The suction shows only over the last quarter of the photo's growth, where the photo's circle is close to the
    // avatar's and fits the suction's area (Simulator B: a half-visible suction drew a second circle inside the larger photo).
    // On a page scrolling on, the close's undershoot is not drawn: the photo would shrink below the round avatar's
    // circle, inside the suction's (review of 71bdc6b122).
    func test_photo_closingOnAScrolledPage_noUndershoot() {
        let avatar = CGRect(x: 171.0, y: 30.0, width: 60.0, height: 60.0)
        XCTAssertEqual(profilePhoto(input(expand: -0.05, scroll: 100.0, scrolledAvatarFrame: avatar)).photoRect, avatar)
        // At rest the undershoot stays (`test_photo_collapseOvershoot_isSmallerThanTheAvatar`).
    }

    func test_suctionVisibility_fadesInOverTheLastQuarter() {
        XCTAssertEqual(profileSuctionVisibility(photoGrowth: 1.0, isPhotoShown: true), 0.0)
        XCTAssertEqual(profileSuctionVisibility(photoGrowth: 0.25, isPhotoShown: true), 0.0)
        XCTAssertEqual(profileSuctionVisibility(photoGrowth: 0.125, isPhotoShown: true), 0.5, accuracy: 0.0001)
        XCTAssertEqual(profileSuctionVisibility(photoGrowth: -0.1, isPhotoShown: true), 1.0)
        XCTAssertEqual(profileSuctionVisibility(photoGrowth: 0.0, isPhotoShown: false), 1.0)
    }

    func test_photo_402Portrait_atRest_isTheAvatar() {
        let p = profilePhoto(input(expand: 0.0))
        XCTAssertEqual(p.photoRect, CGRect(x: 141.0, y: 76.0, width: 120.0, height: 120.0))
        XCTAssertEqual(p.bottomRadius, 60.0)
        XCTAssertEqual(p.topRadius, 60.0)
        XCTAssertEqual(p.tail, 0.0)
        XCTAssertEqual(p.overPhoto, 0.0)
        XCTAssertEqual(p.contentShift, 0.0)
        XCTAssertFalse(p.isShown)
    }

    func test_photo_expanded_isTheBandsSquare() {
        let p = profilePhoto(input(expand: 1.0))
        XCTAssertEqual(p.photoRect, CGRect(x: 0.0, y: 0.0, width: 402.0, height: 402.0))
        XCTAssertEqual(p.bottomRadius, 0.0)
        XCTAssertEqual(p.topRadius, 62.0)
        XCTAssertEqual(p.tail, 1.0)
        XCTAssertEqual(p.overPhoto, 1.0)
        XCTAssertEqual(p.contentShift, 170.0, accuracy: 0.001)
        XCTAssertTrue(p.isShown)
    }

    func test_photo_halfway_leadsTheSides() {
        let p = profilePhoto(input(expand: 0.5))   // photoGrowth = profilePhotoGrowth(expand: 0.5) = 0.7
        XCTAssertEqual(p.photoGrowth, 0.7, accuracy: 0.0001)
        XCTAssertEqual(p.photoRect.minX, 42.3, accuracy: 0.001)
        XCTAssertEqual(p.photoRect.minY, 22.8, accuracy: 0.001)
        XCTAssertEqual(p.photoRect.width, 317.4, accuracy: 0.001)
        XCTAssertEqual(p.bottomRadius, 79.35, accuracy: 0.001)
        XCTAssertEqual(p.topRadius, 110.35, accuracy: 0.001)
        XCTAssertEqual(p.tail, 0.972, accuracy: 0.0001)
        XCTAssertEqual(p.overPhoto, 0.0)
        XCTAssertEqual(p.contentShift, 85.0, accuracy: 0.001)
    }

    func test_photo_collapseOvershoot_isSmallerThanTheAvatar() {
        let p = profilePhoto(input(expand: -0.1))  // photoGrowth −0.08
        XCTAssertEqual(p.photoRect.width, 97.44, accuracy: 0.001)
        XCTAssertEqual(p.photoRect.midX, 201.0, accuracy: 0.001)
        XCTAssertEqual(p.contentShift, -17.0, accuracy: 0.001)
        XCTAssertEqual(p.bottomRadius, 48.72, accuracy: 0.001)
        XCTAssertEqual(p.tail, 0.0)
        XCTAssertTrue(p.isShown)
    }

    func test_photo_stretch60_atRest_matchesG() {
        // G's stretch-60 still measures x 129…272.67, y 100…243.67.
        let p = profilePhoto(input(expand: 0.0, scroll: -60.0))
        XCTAssertEqual(p.photoRect, CGRect(x: 129.0, y: 100.0, width: 144.0, height: 144.0))
    }

    func test_photo_stretchedWhileExpanded_growsFromTheTop() {
        XCTAssertEqual(profilePhoto(input(expand: 1.0, scroll: -60.0)).photoRect, CGRect(x: -30.0, y: 0.0, width: 462.0, height: 462.0))
    }

    func test_photo_insetBand_isTheBandsSquare() {
        // The folded Duo's portrait band: x 0…318, the avatar centred in it at (99, 76, 120, 120).
        let p = profilePhoto(input(expand: 1.0, restAvatarFrame: CGRect(x: 99.0, y: 76.0, width: 120.0, height: 120.0), bandMinX: 0.0, bandWidth: 318.0))
        XCTAssertEqual(p.photoRect, CGRect(x: 0.0, y: 0.0, width: 318.0, height: 318.0))
        XCTAssertEqual(p.contentShift, 86.0, accuracy: 0.001)
    }

    func test_photoFits_portraitPhone() {
        XCTAssertTrue(profilePhotoExpansionFits(containerSize: CGSize(width: 402.0, height: 874.0), bandWidth: 402.0))
    }

    func test_photoFits_landscape_no() {
        XCTAssertFalse(profilePhotoExpansionFits(containerSize: CGSize(width: 874.0, height: 402.0), bandWidth: 674.0))
    }

    func test_photoFits_shortPortrait_no() {
        XCTAssertFalse(profilePhotoExpansionFits(containerSize: CGSize(width: 540.0, height: 620.0), bandWidth: 540.0))
    }

    func test_photoGesture_horizontalOnShownPhoto_pages() {
        XCTAssertEqual(profilePhotoGesture(velocity: CGPoint(x: 300.0, y: 120.0), isPhotoShown: true), .pager)
    }

    func test_photoGesture_vertical_goesToThePage() {
        XCTAssertEqual(profilePhotoGesture(velocity: CGPoint(x: 120.0, y: -300.0), isPhotoShown: true), .page)
    }

    func test_photoGesture_diagonalTie_goesToThePage() {
        XCTAssertEqual(profilePhotoGesture(velocity: CGPoint(x: 200.0, y: 200.0), isPhotoShown: true), .page)
    }

    func test_photoGesture_noPhoto_goesToThePage() {
        XCTAssertEqual(profilePhotoGesture(velocity: CGPoint(x: 300.0, y: 0.0), isPhotoShown: false), .page)
    }

    // The header is at rest only at scroll 0 with no photo shift: a stretch or an expanding photo moves the titles, so an
    // animated layout must not run them back to their rest places (final review C1).
    func test_headerAtRest_onlyAtTheRestPose() {
        XCTAssertTrue(profileHeaderIsAtRest(scroll: 0.0, photoShift: 0.0))
        XCTAssertTrue(profileHeaderIsAtRest(scroll: -0.3, photoShift: 0.2))
        XCTAssertFalse(profileHeaderIsAtRest(scroll: 0.0, photoShift: 85.0))
        XCTAssertFalse(profileHeaderIsAtRest(scroll: -20.0, photoShift: 0.0))
        XCTAssertFalse(profileHeaderIsAtRest(scroll: 30.0, photoShift: 0.0))
    }

    // The look over the photo depends on the expansion alone, so a layout knows it before it builds its colours (the
    // chat's photo-path open lays out once, already expanded): it agrees with the pose's own overPhoto ≥ 0.5.
    func test_overPhoto_fromTheExpansionAlone() {
        XCTAssertFalse(profilePhotoIsOver(expand: 0.0))
        XCTAssertFalse(profilePhotoIsOver(expand: 0.66))
        XCTAssertTrue(profilePhotoIsOver(expand: 0.69))
        XCTAssertTrue(profilePhotoIsOver(expand: 1.0))
        for expand in stride(from: -0.1, through: 1.1, by: 0.01) {
            XCTAssertEqual(profilePhotoIsOver(expand: CGFloat(expand)), profilePhoto(input(expand: CGFloat(expand))).overPhoto >= 0.5, "\(expand)")
        }
    }

    // Collapsing from a later page, the round avatar's photo fades in over it in the first third of the collapse, while
    // the photo is still large, not over the whole collapse (a long double exposure).
    func test_collapseOverlay_fadesInEarly() {
        XCTAssertEqual(profileCollapseOverlayAlpha(expand: 1.0), 0.0)
        XCTAssertEqual(profileCollapseOverlayAlpha(expand: 0.825), 0.5, accuracy: 0.0001)
        XCTAssertEqual(profileCollapseOverlayAlpha(expand: 0.65), 1.0)
        XCTAssertEqual(profileCollapseOverlayAlpha(expand: 0.0), 1.0)
        XCTAssertEqual(profileCollapseOverlayAlpha(expand: -0.08), 1.0)
    }

    /// A forum's avatar is a rounded square, a quarter of its side (today's `cornerFraction`, 0.25): its photo starts its
    /// expansion there, not at a circle, and ends as everyone's: the screen's corners at the top, square at the bottom.
    func test_photo_forum_startsAsTheRoundedSquare() {
        var forum = self.input(expand: 0.0)
        forum.cornerFraction = 0.25
        let start = profilePhoto(forum)
        XCTAssertEqual(start.topRadius, start.photoRect.width * 0.25, accuracy: 1e-9)
        XCTAssertEqual(start.bottomRadius, start.photoRect.width * 0.25, accuracy: 1e-9)
        forum.expand = 1.0
        let end = profilePhoto(forum)
        XCTAssertEqual(end.topRadius, 62.0, accuracy: 1e-9)
        XCTAssertEqual(end.bottomRadius, 0.0, accuracy: 1e-9)
        // Everyone else's stays the circle.
        let round = profilePhoto(self.input(expand: 0.0))
        XCTAssertEqual(round.topRadius, round.photoRect.width * 0.5, accuracy: 1e-9)
    }

    // MARK: - The stand-in under the photo list hands over to the page (the user, 2026-11-20)

    // Before the list has a page (its photos still loading; the chat's expansion lends the square at once), the stand-in
    // is all there is.
    func test_standIn_showsBeforeThereIsAPage() {
        XCTAssertTrue(profilePhotoStandInShows(currentPageIndex: nil, currentPageHasPicture: false))
    }

    func test_standIn_showsUnderTheFirstPageUntilItHasAPicture() {
        XCTAssertTrue(profilePhotoStandInShows(currentPageIndex: 0, currentPageHasPicture: false))
        // The page draws its own picture from here (its thumbnail, then the full photo): the stand-in goes, so a page the
        // gallery hides leaves a hole, not a lower-quality copy.
        XCTAssertFalse(profilePhotoStandInShows(currentPageIndex: 0, currentPageHasPicture: true))
    }

    // The stand-in is the main photo: never under another page, loaded or not.
    func test_standIn_neverUnderALaterPage() {
        XCTAssertFalse(profilePhotoStandInShows(currentPageIndex: 2, currentPageHasPicture: false))
        XCTAssertFalse(profilePhotoStandInShows(currentPageIndex: 2, currentPageHasPicture: true))
    }
}
