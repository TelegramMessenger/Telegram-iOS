import XCTest
@testable import CallVideoFilter

final class CallVideoFilterPresetTests: XCTestCase {
    private func resolve(_ preset: CallVideoFilterPreset, serverSharpening: Double?, serverSuperResolution: Double?) -> CallVideoFilterSettings {
        return CallVideoFilterSettings.resolve(
            serverSharpening: serverSharpening,
            serverSuperResolution: serverSuperResolution,
            sharpeningOverride: preset.sharpeningOverride,
            superResolutionOverride: preset.superResolutionOverride,
            strengthMultiplier: 1.0,
            isEnergySaving: false
        )
    }

    func testServerLeavesBothToTheServer() {
        XCTAssertNil(CallVideoFilterPreset.server.sharpeningOverride)
        XCTAssertNil(CallVideoFilterPreset.server.superResolutionOverride)
        let settings = self.resolve(.server, serverSharpening: 0.0, serverSuperResolution: 1.0)
        XCTAssertEqual(settings.sharpening, .off)
        XCTAssertTrue(settings.superResolution)
    }

    func testSharpenIsAdaptiveWithoutTheUpscaler() {
        let settings = self.resolve(.sharpen, serverSharpening: 0.0, serverSuperResolution: 1.0)
        XCTAssertEqual(settings.sharpening, .adaptive)
        XCTAssertFalse(settings.superResolution)
        XCTAssertFalse(settings.mayUseSuperResolution)
    }

    /// The default without the server's keys: the upscaler, nothing sharpened.
    func testSuperResolutionIsTheUpscalerWithoutSharpening() {
        let settings = self.resolve(.superResolution, serverSharpening: 1.0, serverSuperResolution: 0.0)
        XCTAssertEqual(settings.sharpening, .off)
        XCTAssertTrue(settings.superResolution)
        XCTAssertTrue(settings.mayUseSuperResolution)
    }

    func testSuperResolutionSharpenedIsAdaptiveWithTheUpscaler() {
        let settings = self.resolve(.superResolutionSharpened, serverSharpening: 0.0, serverSuperResolution: 0.0)
        XCTAssertEqual(settings.sharpening, .adaptive)
        XCTAssertTrue(settings.superResolution)
        XCTAssertTrue(settings.mayUseSuperResolution)
    }

    func testPresetIsReadBackFromTheOverrides() {
        for preset in CallVideoFilterPreset.allCases {
            XCTAssertEqual(CallVideoFilterPreset(sharpeningOverride: preset.sharpeningOverride, superResolutionOverride: preset.superResolutionOverride), preset)
        }
    }

    /// What the detailed rows set apart matches no preset.
    func testOtherOverridesMatchNoPreset() {
        XCTAssertNil(CallVideoFilterPreset(sharpeningOverride: 0, superResolutionOverride: nil))
        XCTAssertNil(CallVideoFilterPreset(sharpeningOverride: 0, superResolutionOverride: false))
        XCTAssertNil(CallVideoFilterPreset(sharpeningOverride: 1, superResolutionOverride: false))
        XCTAssertNil(CallVideoFilterPreset(sharpeningOverride: 2, superResolutionOverride: nil))
        XCTAssertNil(CallVideoFilterPreset(sharpeningOverride: nil, superResolutionOverride: true))
    }
}
