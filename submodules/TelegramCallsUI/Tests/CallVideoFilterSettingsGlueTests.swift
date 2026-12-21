import XCTest
import TelegramCore
import TelegramUIPreferences
import CallVideoFilter
@testable import TelegramCallsUI

// Call video sharpening and upscaling (docs/superpowers/specs/2026-12-08-call-video-adaptive-sharpening-design.md):
// the server's two keys, overridden by Debug Settings.
final class CallVideoFilterSettingsGlueTests: XCTestCase {
    private let serverOn = JSON(dictionary: [
        "ios_call_video_sharpening": 1.0,
        "ios_call_video_super_resolution": 1.0
    ])

    func testServerKeysTurnOnAdaptiveAndTheUpscaler() {
        let result = callVideoFilterSettings(appConfigurationData: self.serverOn, experimental: .defaultSettings, isEnergySaving: false)
        XCTAssertEqual(result.sharpening, .adaptive)
        XCTAssertTrue(result.superResolution)
        XCTAssertEqual(result.strengthMultiplier, 1.0)
    }

    func testDebugOverrideWins() {
        var experimental = ExperimentalUISettings.defaultSettings
        experimental.callVideoSharpeningOverride = 0
        experimental.callVideoSuperResolutionOverride = false
        experimental.callVideoSharpeningStrength = 2.0
        let result = callVideoFilterSettings(appConfigurationData: self.serverOn, experimental: experimental, isEnergySaving: true)
        XCTAssertEqual(result.sharpening, .off)
        XCTAssertFalse(result.superResolution)
        XCTAssertEqual(result.strengthMultiplier, 2.0)
        XCTAssertTrue(result.isEnergySaving)
    }

    /// Debug Settings writes these with every switch it saves; the decoder has no Float.
    func testExperimentalSettingsKeepTheCallVideoOverrides() throws {
        var settings = ExperimentalUISettings.defaultSettings
        settings.callVideoSharpeningOverride = 2
        settings.callVideoSharpeningStrength = 1.5
        settings.callVideoSuperResolutionOverride = false
        let decoded = try XCTUnwrap(SharedPreferencesEntry(settings)?.get(ExperimentalUISettings.self))
        XCTAssertEqual(decoded.callVideoSharpeningOverride, 2)
        XCTAssertEqual(decoded.callVideoSharpeningStrength, 1.5)
        XCTAssertEqual(decoded.callVideoSuperResolutionOverride, false)
    }

    func testNoConfigurationIsTheUpscalerWithoutSharpening() {
        let result = callVideoFilterSettings(appConfigurationData: nil, experimental: .defaultSettings, isEnergySaving: false)
        XCTAssertEqual(result.sharpening, .off)
        XCTAssertTrue(result.superResolution)
        XCTAssertTrue(result.mayUseSuperResolution)
    }

    func testServerZeroTurnsTheUpscalerOff() {
        let result = callVideoFilterSettings(appConfigurationData: JSON(dictionary: ["ios_call_video_super_resolution": 0.0]), experimental: .defaultSettings, isEnergySaving: false)
        XCTAssertEqual(result.sharpening, .off)
        XCTAssertFalse(result.superResolution)
        XCTAssertFalse(result.mayUseSuperResolution)
    }

    func testServerZeroTurnsSharpeningOff() {
        let result = callVideoFilterSettings(appConfigurationData: JSON(dictionary: ["ios_call_video_sharpening": 0.0]), experimental: .defaultSettings, isEnergySaving: false)
        XCTAssertEqual(result.sharpening, .off)
    }
}
