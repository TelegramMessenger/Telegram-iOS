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

    /// Profile v2 is the default (the user, 2026-12-09): Debug Settings ▸ "Profile: legacy screen" keeps today's screen
    /// on one device, and the server's killswitch on every one.
    func test_v2ByDefault() {
        XCTAssertTrue(ProfileV2Killswitch.opensProfileV2(debugOptOut: false, botHasProfileWidget: false, appConfigurationValue: { _ in nil }))
        XCTAssertFalse(ProfileV2Killswitch.opensProfileV2(debugOptOut: true, botHasProfileWidget: false, appConfigurationValue: { _ in nil }))
        for value: Any in [true, false] {
            XCTAssertFalse(ProfileV2Killswitch.opensProfileV2(debugOptOut: false, botHasProfileWidget: false, appConfigurationValue: { key in
                return key == "ios_killswitch_disable_profile_v2" ? value : nil
            }), "\(value)")
        }
    }

    /// A bot whose profile is its widget opens on v2 on a device that keeps today's screen: the widget page lives there
    /// (the user, 2026-11-18). The killswitch still switches it off.
    func test_aBotsWidgetPageOpensOnV2() {
        XCTAssertTrue(ProfileV2Killswitch.opensProfileV2(debugOptOut: true, botHasProfileWidget: true, appConfigurationValue: { _ in nil }))
        XCTAssertFalse(ProfileV2Killswitch.opensProfileV2(debugOptOut: true, botHasProfileWidget: true, appConfigurationValue: { key in
            return key == "ios_killswitch_disable_profile_v2" ? true : nil
        }))
    }
}
