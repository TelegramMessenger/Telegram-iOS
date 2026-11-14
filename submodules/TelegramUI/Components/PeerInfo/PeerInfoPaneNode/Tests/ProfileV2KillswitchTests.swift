import XCTest
import PeerInfoPaneNode

/// The server switch back to today's profile screen (`ProfileV2Killswitch`): any value under its app configuration key
/// turns it on, as with the app's other killswitches.
final class ProfileV2KillswitchTests: XCTestCase {
    func test_key() {
        XCTAssertEqual(ProfileV2Killswitch.appConfigurationKey, "ios_killswitch_disable_profile_v2")
    }

    func test_noValue_v2() {
        XCTAssertFalse(ProfileV2Killswitch.isActive(appConfigurationValue: { _ in nil }))
    }

    func test_anyValue_v1() {
        for value: Any in [true, false, 1.0, 0.0, "", "1"] {
            XCTAssertTrue(ProfileV2Killswitch.isActive(appConfigurationValue: { key in
                return key == "ios_killswitch_disable_profile_v2" ? value : nil
            }), "\(value)")
        }
    }

    func test_otherKeys_v2() {
        XCTAssertFalse(ProfileV2Killswitch.isActive(appConfigurationValue: { key in
            return key == "ios_killswitch_disable_profile_v2" ? nil : true
        }))
    }
}
