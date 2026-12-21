import XCTest
@testable import CallVideoFilter

final class CallVideoSuperResolutionRuleTests: XCTestCase {
    /// Everything allowing it: 2× for a video drawn at 2.5×.
    private var allowed: CallVideoSuperResolutionRule.Input {
        return CallVideoSuperResolutionRule.Input(
            sharpening: .adaptive,
            isAvailable: true,
            isEnabled: true,
            isScreenShare: false,
            isMainVideo: true,
            isPictureInPicture: false,
            isAppActive: true,
            isLowPowerMode: false,
            isThermalSerious: false,
            isEnergySaving: false,
            enlargement: 2.5,
            supportedFactors: [1.5, 2.0, 4.0]
        )
    }

    private func decide(_ change: (inout CallVideoSuperResolutionRule.Input) -> Void) -> CallVideoSuperResolutionRule.Decision {
        var input = self.allowed
        change(&input)
        return CallVideoSuperResolutionRule.decide(input)
    }

    func testAllowedInput() {
        XCTAssertEqual(CallVideoSuperResolutionRule.decide(self.allowed), .upscale(factor: 2.0))
    }

    /// Off (the upscaler unsharpened) and Adaptive may upscale; Fixed draws at the video's own size.
    func testOffOrAdaptiveButNotFixed() {
        XCTAssertEqual(self.decide { $0.sharpening = .fixed }, .off(.fixedKernel))
        XCTAssertEqual(self.decide { $0.sharpening = .off }, .upscale(factor: 2.0))
    }

    func testUnavailableOrDisabled() {
        XCTAssertEqual(self.decide { $0.isAvailable = false }, .off(.unavailable))
        XCTAssertEqual(self.decide { $0.isEnabled = false }, .off(.disabled))
    }

    func testScreenShareIsNeverUpscaled() {
        XCTAssertEqual(self.decide { $0.isScreenShare = true }, .off(.screenShare))
    }

    func testOnlyTheMainVideo() {
        XCTAssertEqual(self.decide { $0.isMainVideo = false }, .off(.notMainVideo))
    }

    func testInactiveAppStopsIt() {
        XCTAssertEqual(self.decide { $0.isAppActive = false }, .off(.inactive))
    }

    func testLowPowerAndThermalAndEnergySaving() {
        XCTAssertEqual(self.decide { $0.isLowPowerMode = true }, .off(.lowPower))
        XCTAssertEqual(self.decide { $0.isThermalSerious = true }, .off(.thermal))
        XCTAssertEqual(self.decide { $0.isEnergySaving = true }, .off(.energySaving))
    }

    func testNotEnlargedEnough() {
        XCTAssertEqual(self.decide { $0.enlargement = 1.39 }, .off(.notEnlarged))
        XCTAssertEqual(self.decide { $0.enlargement = 1.4 }, .upscale(factor: 1.5))
        XCTAssertEqual(self.decide { $0.enlargement = 0.8 }, .off(.notEnlarged))
    }

    func testLargestFactorWithinSlack() {
        XCTAssertEqual(self.decide { $0.enlargement = 3.5 }, .upscale(factor: 4.0))
        XCTAssertEqual(self.decide { $0.enlargement = 3.4 }, .upscale(factor: 2.0))
        XCTAssertEqual(self.decide { $0.enlargement = 1.7 }, .upscale(factor: 1.5))
    }

    func testNoSupportedFactor() {
        XCTAssertEqual(self.decide { $0.supportedFactors = [] }, .off(.noSupportedFactor))
        XCTAssertEqual(self.decide { $0.supportedFactors = [4.0]; $0.enlargement = 2.0 }, .off(.noSupportedFactor))
    }

    func testReasonOrder() {
        XCTAssertEqual(self.decide { $0.sharpening = .fixed; $0.isAppActive = false }, .off(.fixedKernel))
        XCTAssertEqual(self.decide { $0.isScreenShare = true; $0.isMainVideo = false }, .off(.screenShare))
        XCTAssertEqual(self.decide { $0.isMainVideo = false; $0.isPictureInPicture = true }, .off(.notMainVideo))
        XCTAssertEqual(self.decide { $0.isPictureInPicture = true; $0.isAppActive = false }, .off(.pictureInPicture))
    }

    /// The call screen closed to its Picture in Picture window in the app: the app stays active, and the screen's video
    /// is hidden.
    func testPictureInPictureStopsIt() {
        XCTAssertEqual(self.decide { $0.isPictureInPicture = true }, .off(.pictureInPicture))
    }

    /// The device's factors are a VideoToolbox query: asked only once every other gate passes.
    func testFactorsAreQueriedOnlyWhenEverythingElseAllows() {
        var queries = 0
        let query: () -> [Float] = {
            queries += 1
            return [1.5, 2.0, 4.0]
        }
        let refused: [(inout CallVideoSuperResolutionRule.Input) -> Void] = [
            { $0.sharpening = .fixed },
            { $0.isAvailable = false },
            { $0.isEnabled = false },
            { $0.isScreenShare = true },
            { $0.isMainVideo = false },
            { $0.isPictureInPicture = true },
            { $0.isAppActive = false },
            { $0.isLowPowerMode = true },
            { $0.isThermalSerious = true },
            { $0.isEnergySaving = true },
            { $0.enlargement = 1.2 }
        ]
        for change in refused {
            var input = self.allowed
            change(&input)
            let decision = CallVideoSuperResolutionRule.decide(input, supportedFactors: query)
            XCTAssertEqual(decision, CallVideoSuperResolutionRule.decide(input))
        }
        XCTAssertEqual(queries, 0)

        var input = self.allowed
        input.supportedFactors = []
        XCTAssertEqual(CallVideoSuperResolutionRule.decide(input, supportedFactors: query), .upscale(factor: 2.0))
        XCTAssertEqual(queries, 1)
        XCTAssertEqual(CallVideoSuperResolutionRule.decide(input, supportedFactors: { [] }), .off(.noSupportedFactor))
    }
}
