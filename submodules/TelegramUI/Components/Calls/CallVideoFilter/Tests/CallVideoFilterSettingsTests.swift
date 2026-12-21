import XCTest
@testable import CallVideoFilter

final class CallVideoFilterSettingsTests: XCTestCase {
    private func resolve(
        serverSharpening: Double? = nil,
        serverSuperResolution: Double? = nil,
        sharpeningOverride: Int32? = nil,
        superResolutionOverride: Bool? = nil,
        strengthMultiplier: Float = 1.0,
        isEnergySaving: Bool = false
    ) -> CallVideoFilterSettings {
        return CallVideoFilterSettings.resolve(
            serverSharpening: serverSharpening,
            serverSuperResolution: serverSuperResolution,
            sharpeningOverride: sharpeningOverride,
            superResolutionOverride: superResolutionOverride,
            strengthMultiplier: strengthMultiplier,
            isEnergySaving: isEnergySaving
        )
    }

    /// Off and Adaptive may use the upscaler; Fixed never asks VideoToolbox anything, whatever the upscaler's key says.
    func testMayUseSuperResolutionInOffAndAdaptiveWithTheUpscalerOn() {
        XCTAssertTrue(self.resolve().mayUseSuperResolution)
        XCTAssertTrue(self.resolve(serverSharpening: 1.0, serverSuperResolution: 1.0).mayUseSuperResolution)
        XCTAssertTrue(self.resolve(serverSharpening: 0.0, serverSuperResolution: 1.0).mayUseSuperResolution)
        XCTAssertFalse(self.resolve(serverSharpening: 1.0, serverSuperResolution: 0.0).mayUseSuperResolution)
        XCTAssertFalse(self.resolve(serverSuperResolution: 0.0).mayUseSuperResolution)
        XCTAssertFalse(self.resolve(serverSuperResolution: 1.0, sharpeningOverride: 1).mayUseSuperResolution)
        XCTAssertFalse(CallVideoFilterSettings.off.mayUseSuperResolution)
    }

    /// Off by default; the server's key non-zero turns adaptive sharpening on, 0 keeps it off.
    func testSharpeningIsOffUnlessTheServerSaysNonZero() {
        XCTAssertEqual(self.resolve(serverSharpening: nil).sharpening, .off)
        XCTAssertEqual(self.resolve(serverSharpening: 1.0).sharpening, .adaptive)
        XCTAssertEqual(self.resolve(serverSharpening: 0.0).sharpening, .off)
    }

    /// Adaptive draws every video at screen resolution. Off draws there only a video the upscaler may enlarge, so every
    /// other video, and every device without the upscaler, keeps the size it always had.
    func testDrawsAtScreenResolution() {
        let off = self.resolve()
        XCTAssertTrue(off.drawsAtScreenResolution(isMainVideo: true, isScreenShare: false, isSuperResolutionAvailable: true))
        XCTAssertFalse(off.drawsAtScreenResolution(isMainVideo: false, isScreenShare: false, isSuperResolutionAvailable: true))
        XCTAssertFalse(off.drawsAtScreenResolution(isMainVideo: true, isScreenShare: true, isSuperResolutionAvailable: true))
        XCTAssertFalse(off.drawsAtScreenResolution(isMainVideo: true, isScreenShare: false, isSuperResolutionAvailable: false))
        XCTAssertFalse(self.resolve(serverSuperResolution: 0.0).drawsAtScreenResolution(isMainVideo: true, isScreenShare: false, isSuperResolutionAvailable: true))
        XCTAssertFalse(self.resolve(isEnergySaving: true).drawsAtScreenResolution(isMainVideo: true, isScreenShare: false, isSuperResolutionAvailable: true))

        let adaptive = self.resolve(serverSharpening: 1.0, serverSuperResolution: 0.0)
        XCTAssertTrue(adaptive.drawsAtScreenResolution(isMainVideo: false, isScreenShare: true, isSuperResolutionAvailable: false))

        let fixed = self.resolve(sharpeningOverride: 1)
        XCTAssertFalse(fixed.drawsAtScreenResolution(isMainVideo: true, isScreenShare: false, isSuperResolutionAvailable: true))
    }

    func testOverrideWins() {
        XCTAssertEqual(self.resolve(serverSharpening: 1.0, sharpeningOverride: 1).sharpening, .fixed)
        XCTAssertEqual(self.resolve(serverSharpening: 1.0, sharpeningOverride: 0).sharpening, .off)
        XCTAssertEqual(self.resolve(serverSharpening: nil, sharpeningOverride: 2).sharpening, .adaptive)
    }

    func testUnknownOverrideFallsBackToServer() {
        XCTAssertEqual(self.resolve(serverSharpening: 1.0, sharpeningOverride: 7).sharpening, .adaptive)
    }

    /// On by default; the server's key at 0 turns it off.
    func testSuperResolutionIsOnUnlessTheServerSaysZero() {
        XCTAssertTrue(self.resolve(serverSuperResolution: nil).superResolution)
        XCTAssertTrue(self.resolve(serverSuperResolution: 1.0).superResolution)
        XCTAssertFalse(self.resolve(serverSuperResolution: 0.0).superResolution)
        XCTAssertFalse(self.resolve(serverSuperResolution: 1.0, superResolutionOverride: false).superResolution)
        XCTAssertFalse(self.resolve(serverSuperResolution: nil, superResolutionOverride: false).superResolution)
        XCTAssertTrue(self.resolve(serverSuperResolution: 0.0, superResolutionOverride: true).superResolution)
    }

    func testMultiplierAndEnergySavingPassThrough() {
        let result = self.resolve(strengthMultiplier: 1.5, isEnergySaving: true)
        XCTAssertEqual(result.strengthMultiplier, 1.5)
        XCTAssertTrue(result.isEnergySaving)
    }

    func testOffIsEverythingOff() {
        XCTAssertEqual(CallVideoFilterSettings.off.sharpening, .off)
        XCTAssertFalse(CallVideoFilterSettings.off.superResolution)
        XCTAssertEqual(CallVideoFilterSettings.off.strengthMultiplier, 1.0)
    }
}
