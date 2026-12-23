import XCTest
@testable import ProfileModel

/// A profile opened from a chat's avatar starts on the expanded photo only when there is a photo and it fits; otherwise
/// it opens at rest (Review Focus 5).
final class ProfilePhotoStartTests: XCTestCase {
    func test_startsExpanded_withPhotoThatFits() {
        XCTAssertTrue(profileStartsExpanded(avatarInitiallyExpanded: true, hasPhoto: true, fits: true))
        XCTAssertFalse(profileStartsExpanded(avatarInitiallyExpanded: false, hasPhoto: true, fits: true))
    }

    func test_startsExpanded_noPhoto_atRest() {
        XCTAssertFalse(profileStartsExpanded(avatarInitiallyExpanded: true, hasPhoto: false, fits: true))
    }

    func test_startsExpanded_doesNotFit_atRest() {
        XCTAssertFalse(profileStartsExpanded(avatarInitiallyExpanded: true, hasPhoto: true, fits: false))
    }
}
