import XCTest
@testable import ProfileModel

/// The name over the open photo: white or dark by the photo under it, except in the dark theme, where it stays white
/// (the user, 2026-12-01). The status line under it takes the same decision (the user, 2026-12-08).
final class ProfileNameOverPhotoTests: XCTestCase {
    private let colored = ProfileLook.colorful(ProfileBackdropColors(center: rgb(0xCA70C6), edge: rgb(0x9662D4), text: rgb(0xEBCEFF)))

    func test_lightThemeStandardProfile_followsThePhoto() {
        XCTAssertTrue(profileNameIsWhiteOverPhoto(nameOnDark: true, isDarkTheme: false, look: .standard))
        XCTAssertFalse(profileNameIsWhiteOverPhoto(nameOnDark: false, isDarkTheme: false, look: .standard))
    }

    func test_darkTheme_isWhiteOverALightPhoto() {
        XCTAssertTrue(profileNameIsWhiteOverPhoto(nameOnDark: false, isDarkTheme: true, look: .standard))
        XCTAssertTrue(profileNameIsWhiteOverPhoto(nameOnDark: true, isDarkTheme: true, look: .standard))
    }

    // A coloured profile's photo opens into the standard page: in the light theme the name follows the photo, black over
    // a light one (@durov, the user, 2026-12-01: "in this case the name should be black"); in the dark theme white.
    func test_coloredProfile_followsThePhotoInTheLightTheme() {
        XCTAssertFalse(profileNameIsWhiteOverPhoto(nameOnDark: false, isDarkTheme: false, look: self.colored))
        XCTAssertTrue(profileNameIsWhiteOverPhoto(nameOnDark: true, isDarkTheme: false, look: self.colored))
        XCTAssertTrue(profileNameIsWhiteOverPhoto(nameOnDark: false, isDarkTheme: true, look: self.colored))
    }
}
