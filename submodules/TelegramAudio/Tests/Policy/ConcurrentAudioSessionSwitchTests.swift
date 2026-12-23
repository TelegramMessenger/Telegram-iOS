import XCTest

/// Which audio session the app runs: the concurrent one by default, the stack when Debug Settings or the server's
/// killswitch turn it off.
final class ConcurrentAudioSessionSwitchTests: XCTestCase {
    func testTheConcurrentSessionIsTheDefault() {
        XCTAssertTrue(ConcurrentAudioSessionSwitch.usesConcurrentSession(debugFlag: nil, rememberedKillswitch: nil))
        XCTAssertTrue(ConcurrentAudioSessionSwitch.usesConcurrentSession(debugFlag: nil, rememberedKillswitch: false))
    }

    func testDebugSettingsTurnItOff() {
        XCTAssertFalse(ConcurrentAudioSessionSwitch.usesConcurrentSession(debugFlag: false, rememberedKillswitch: nil))
        XCTAssertTrue(ConcurrentAudioSessionSwitch.usesConcurrentSession(debugFlag: true, rememberedKillswitch: false))
    }

    func testTheKillswitchTurnsItOffWhateverDebugSettingsSay() {
        XCTAssertFalse(ConcurrentAudioSessionSwitch.usesConcurrentSession(debugFlag: nil, rememberedKillswitch: true))
        XCTAssertFalse(ConcurrentAudioSessionSwitch.usesConcurrentSession(debugFlag: true, rememberedKillswitch: true))
    }

    /// Any value under the key is the killswitch, `false` too, as with the app's other killswitches.
    func testAnyValueUnderTheKeyIsTheKillswitch() {
        XCTAssertEqual(ConcurrentAudioSessionSwitch.appConfigurationKey, "ios_killswitch_disable_concurrent_audio_session")
        let key = ConcurrentAudioSessionSwitch.appConfigurationKey
        XCTAssertEqual(ConcurrentAudioSessionSwitch.serverKillswitch(hasServerConfiguration: true, appConfigurationValue: { $0 == key ? false : nil }), true)
        XCTAssertEqual(ConcurrentAudioSessionSwitch.serverKillswitch(hasServerConfiguration: true, appConfigurationValue: { $0 == key ? 1 : nil }), true)
        XCTAssertEqual(ConcurrentAudioSessionSwitch.serverKillswitch(hasServerConfiguration: true, appConfigurationValue: { _ in nil }), false)
    }

    /// The default configuration a fresh store has (a login, Clear Database) says nothing about the server's wish.
    func testADefaultConfigurationStatesNothing() {
        XCTAssertNil(ConcurrentAudioSessionSwitch.serverKillswitch(hasServerConfiguration: false, appConfigurationValue: { _ in true }))
    }

    /// The session is chosen at launch, before any configuration loads: the last value a server stated decides.
    func testTheKillswitchIsRememberedForTheNextLaunch() {
        let suiteName = "ConcurrentAudioSessionSwitchTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer {
            defaults.removePersistentDomain(forName: suiteName)
        }
        XCTAssertNil(ConcurrentAudioSessionSwitch.rememberedKillswitch(defaults: defaults))
        ConcurrentAudioSessionSwitch.rememberKillswitch(true, defaults: defaults)
        XCTAssertEqual(ConcurrentAudioSessionSwitch.rememberedKillswitch(defaults: defaults), true)
        ConcurrentAudioSessionSwitch.rememberKillswitch(false, defaults: defaults)
        XCTAssertEqual(ConcurrentAudioSessionSwitch.rememberedKillswitch(defaults: defaults), false)
    }
}
