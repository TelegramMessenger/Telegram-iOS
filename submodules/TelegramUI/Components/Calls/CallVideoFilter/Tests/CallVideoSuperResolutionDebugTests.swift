import XCTest
@testable import CallVideoFilter

/// The call screens' upscaler button: what a tap does, and what it says.
final class CallVideoSuperResolutionDebugTests: XCTestCase {
    private func settings(_ sharpening: CallVideoSharpening.Mode, superResolution: Bool) -> CallVideoFilterSettings {
        return CallVideoFilterSettings(sharpening: sharpening, strengthMultiplier: 1.0, superResolution: superResolution, isEnergySaving: false)
    }

    /// Sharpen, the upscaler's key at 0, or Fixed: a tap turns the upscaler on, since bypassing an upscaler that cannot
    /// run would change nothing.
    func testTapTurnsTheUpscalerOnWhenItCannotRun() {
        XCTAssertEqual(CallVideoSuperResolutionDebug.tapAction(settings: self.settings(.adaptive, superResolution: false), isBypassed: false), .turnOn)
        XCTAssertEqual(CallVideoSuperResolutionDebug.tapAction(settings: self.settings(.off, superResolution: false), isBypassed: false), .turnOn)
        XCTAssertEqual(CallVideoSuperResolutionDebug.tapAction(settings: self.settings(.fixed, superResolution: true), isBypassed: true), .turnOn)
    }

    /// Off (the default: the upscaler unsharpened) and Adaptive both run it.
    func testTapBypassesAndResumes() {
        XCTAssertEqual(CallVideoSuperResolutionDebug.tapAction(settings: self.settings(.adaptive, superResolution: true), isBypassed: false), .bypass)
        XCTAssertEqual(CallVideoSuperResolutionDebug.tapAction(settings: self.settings(.adaptive, superResolution: true), isBypassed: true), .resume)
        XCTAssertEqual(CallVideoSuperResolutionDebug.tapAction(settings: self.settings(.off, superResolution: true), isBypassed: false), .bypass)
        XCTAssertEqual(CallVideoSuperResolutionDebug.tapAction(settings: self.settings(.off, superResolution: true), isBypassed: true), .resume)
    }

    /// The button shows what the main video gets, not the switch's position.
    func testTitleShowsTheEffectiveStateAndTheTap() {
        let on = self.settings(.adaptive, superResolution: true)
        XCTAssertEqual(CallVideoSuperResolutionDebug.title(settings: on, isBypassed: false, status: "SR 2× 640×360"), "SR 2× 640×360 · tap: bypass")
        XCTAssertEqual(CallVideoSuperResolutionDebug.title(settings: on, isBypassed: false, status: "SR off (notEnlarged)"), "SR off (notEnlarged) · tap: bypass")
        XCTAssertEqual(CallVideoSuperResolutionDebug.title(settings: on, isBypassed: true, status: "SR bypassed (2× 640×360 kept)"), "SR bypassed (2× 640×360 kept) · tap: resume")
        XCTAssertEqual(CallVideoSuperResolutionDebug.title(settings: on, isBypassed: false, status: nil), "SR waiting for video · tap: bypass")
        XCTAssertEqual(CallVideoSuperResolutionDebug.title(settings: self.settings(.adaptive, superResolution: false), isBypassed: false, status: "SR off (disabled)"), "SR off (disabled) · tap: turn on")
        XCTAssertEqual(CallVideoSuperResolutionDebug.title(settings: self.settings(.off, superResolution: false), isBypassed: false, status: nil), "SR off (disabled) · tap: turn on")
        XCTAssertEqual(CallVideoSuperResolutionDebug.title(settings: self.settings(.fixed, superResolution: true), isBypassed: false, status: nil), "SR off (fixedKernel) · tap: turn on")
    }
}
