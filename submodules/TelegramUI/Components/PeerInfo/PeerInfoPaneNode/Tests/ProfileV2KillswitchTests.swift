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

    /// Profile v2 is off by default (the user, 2026-11-17): Debug Settings ▸ "Profile v2" turns it on, and the server's
    /// killswitch still switches it off.
    func test_v2OnlyWithTheDebugFlag() {
        XCTAssertFalse(ProfileV2Killswitch.opensProfileV2(debugFlag: false, botHasProfileWidget: false, appConfigurationValue: { _ in nil }))
        XCTAssertTrue(ProfileV2Killswitch.opensProfileV2(debugFlag: true, botHasProfileWidget: false, appConfigurationValue: { _ in nil }))
        XCTAssertFalse(ProfileV2Killswitch.opensProfileV2(debugFlag: true, botHasProfileWidget: false, appConfigurationValue: { key in
            return key == "ios_killswitch_disable_profile_v2" ? true : nil
        }))
    }

    /// A bot whose profile is its widget opens on v2 with the flag off: the widget page lives there (the user,
    /// 2026-11-18). The killswitch still switches it off.
    func test_aBotsWidgetPageOpensOnV2() {
        XCTAssertTrue(ProfileV2Killswitch.opensProfileV2(debugFlag: false, botHasProfileWidget: true, appConfigurationValue: { _ in nil }))
        XCTAssertFalse(ProfileV2Killswitch.opensProfileV2(debugFlag: false, botHasProfileWidget: true, appConfigurationValue: { key in
            return key == "ios_killswitch_disable_profile_v2" ? true : nil
        }))
    }
}
