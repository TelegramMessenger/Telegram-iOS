import XCTest
@testable import GalleryUI

final class UniversalVideoGalleryItemControlsTests: XCTestCase {
    func testRegularMessageVideoHasPictureInPictureAndSettings() {
        let controls = UniversalVideoGalleryItemControls(isSecret: false, isMessage: true, isAnimated: false, disablePlayerControls: false, disablePictureInPicture: false, forceEnablePictureInPicture: false)
        XCTAssertTrue(controls.pictureInPicture)
        XCTAssertTrue(controls.settings)
    }

    // View-once and timer media (SecretMediaPreviewController) must not leave the protected viewer.
    func testSecretVideoHasNeitherPictureInPictureNorSettings() {
        let controls = UniversalVideoGalleryItemControls(isSecret: true, isMessage: true, isAnimated: false, disablePlayerControls: false, disablePictureInPicture: false, forceEnablePictureInPicture: false)
        XCTAssertFalse(controls.pictureInPicture)
        XCTAssertFalse(controls.settings)
    }

    func testSecretVideoIgnoresForcedPictureInPicture() {
        let controls = UniversalVideoGalleryItemControls(isSecret: true, isMessage: true, isAnimated: false, disablePlayerControls: true, disablePictureInPicture: false, forceEnablePictureInPicture: true)
        XCTAssertFalse(controls.pictureInPicture)
        XCTAssertFalse(controls.settings)
    }

    func testAnimatedVideoHasNeither() {
        let controls = UniversalVideoGalleryItemControls(isSecret: false, isMessage: true, isAnimated: true, disablePlayerControls: false, disablePictureInPicture: false, forceEnablePictureInPicture: false)
        XCTAssertFalse(controls.pictureInPicture)
        XCTAssertFalse(controls.settings)
    }

    func testPictureInPictureDisabledKeepsSettings() {
        let controls = UniversalVideoGalleryItemControls(isSecret: false, isMessage: true, isAnimated: false, disablePlayerControls: false, disablePictureInPicture: true, forceEnablePictureInPicture: false)
        XCTAssertFalse(controls.pictureInPicture)
        XCTAssertTrue(controls.settings)
    }

    func testForcedPictureInPictureWithoutPlayerControls() {
        let controls = UniversalVideoGalleryItemControls(isSecret: false, isMessage: true, isAnimated: false, disablePlayerControls: true, disablePictureInPicture: false, forceEnablePictureInPicture: true)
        XCTAssertTrue(controls.pictureInPicture)
        XCTAssertFalse(controls.settings)
    }

    func testWebPageVideoHasNoSettings() {
        let controls = UniversalVideoGalleryItemControls(isSecret: false, isMessage: false, isAnimated: false, disablePlayerControls: false, disablePictureInPicture: false, forceEnablePictureInPicture: false)
        XCTAssertTrue(controls.pictureInPicture)
        XCTAssertFalse(controls.settings)
    }
}
