import XCTest
import CoreGraphics
@testable import CallVideoFilter

final class CallVideoSharpeningTests: XCTestCase {
    private func parameters(
        transmitted: CGSize,
        input: CGSize? = nil,
        render: CGSize,
        isScreenShare: Bool = false,
        multiplier: Float = 1.0,
        sharpens: Bool = true
    ) -> CallVideoSharpening.Parameters {
        return CallVideoSharpening.parameters(
            transmittedSize: transmitted,
            inputSize: input ?? transmitted,
            renderSize: render,
            isScreenShare: isScreenShare,
            strengthMultiplier: multiplier,
            sharpens: sharpens
        )
    }

    /// Off at screen resolution (where the upscaler may run): resampled, never sharpened, at any enlargement.
    func testUnsharpenedHasNoStrength() {
        let source = CGSize(width: 640.0, height: 360.0)
        let result = self.parameters(transmitted: source, render: CGSize(width: 1280.0, height: 720.0), multiplier: 2.0, sharpens: false)
        XCTAssertEqual(result.enlargement, 2.0)
        XCTAssertEqual(result.strength, 0.0)
        let upscaled = self.parameters(transmitted: source, input: CGSize(width: 960.0, height: 540.0), render: CGSize(width: 1920.0, height: 1080.0), sharpens: false)
        XCTAssertEqual(upscaled.enlargement, 2.0)
        XCTAssertEqual(upscaled.strength, 0.0)
    }

    func testNoSharpeningAtOrBelowOwnSize() {
        let source = CGSize(width: 1920.0, height: 1080.0)
        XCTAssertEqual(self.parameters(transmitted: source, render: CGSize(width: 960.0, height: 540.0)).strength, 0.0)
        XCTAssertEqual(self.parameters(transmitted: source, render: source).strength, 0.0)
    }

    func testStrengthRampsBetweenOneAndTwo() {
        let source = CGSize(width: 640.0, height: 360.0)
        XCTAssertEqual(self.parameters(transmitted: source, render: CGSize(width: 960.0, height: 540.0)).strength, 0.5, accuracy: 0.001)
        XCTAssertEqual(self.parameters(transmitted: source, render: CGSize(width: 1280.0, height: 720.0)).strength, 1.0)
        XCTAssertEqual(self.parameters(transmitted: source, render: CGSize(width: 2560.0, height: 1440.0)).strength, 1.0)
        let slight = self.parameters(transmitted: source, render: CGSize(width: 704.0, height: 396.0)).strength
        XCTAssertGreaterThan(slight, 0.0)
        XCTAssertLessThan(slight, 0.1)
    }

    func testKnobFollowsTheTransmittedResolution() {
        let render = CGSize(width: 2560.0, height: 1440.0)
        XCTAssertEqual(self.parameters(transmitted: CGSize(width: 320.0, height: 180.0), render: render).knob, 0.0, accuracy: 0.001)
        XCTAssertEqual(self.parameters(transmitted: CGSize(width: 640.0, height: 360.0), render: render).knob, 0.4, accuracy: 0.001)
        XCTAssertEqual(self.parameters(transmitted: CGSize(width: 1280.0, height: 720.0), render: render).knob, 0.8, accuracy: 0.001)
        XCTAssertEqual(self.parameters(transmitted: CGSize(width: 480.0, height: 270.0), render: render).knob, 0.2, accuracy: 0.001)
        XCTAssertEqual(self.parameters(transmitted: CGSize(width: 960.0, height: 540.0), render: render).knob, 0.6, accuracy: 0.001)
    }

    func testKnobIgnoresTheUpscaler() {
        let result = self.parameters(
            transmitted: CGSize(width: 640.0, height: 360.0),
            input: CGSize(width: 1280.0, height: 720.0),
            render: CGSize(width: 2560.0, height: 1440.0)
        )
        XCTAssertEqual(result.knob, 0.4, accuracy: 0.001)
        XCTAssertEqual(result.enlargement, 2.0, accuracy: 0.001)
        XCTAssertEqual(result.strength, 1.0)
    }

    func testScreenShareUsesTheGentlestKnob() {
        let result = self.parameters(
            transmitted: CGSize(width: 836.0, height: 1192.0),
            render: CGSize(width: 1672.0, height: 2384.0),
            isScreenShare: true
        )
        XCTAssertEqual(result.knob, 0.0)
    }

    func testMultiplierScalesTheLobeOnly() {
        let result = self.parameters(
            transmitted: CGSize(width: 320.0, height: 180.0),
            render: CGSize(width: 960.0, height: 540.0),
            multiplier: 2.0
        )
        XCTAssertEqual(result.lobeScale, 2.0)
        XCTAssertEqual(result.strength, 1.0)
    }

    func testCoringFollowsTheTransmittedResolution() {
        let render = CGSize(width: 2560.0, height: 1440.0)
        let low = self.parameters(transmitted: CGSize(width: 320.0, height: 180.0), render: render)
        XCTAssertEqual(low.coringLow, 3.0 / 255.0, accuracy: 0.0001)
        XCTAssertEqual(low.coringHigh, 12.0 / 255.0, accuracy: 0.0001)
        let high = self.parameters(transmitted: CGSize(width: 1280.0, height: 720.0), render: render)
        XCTAssertEqual(high.coringLow, 2.0 / 255.0, accuracy: 0.0001)
        XCTAssertEqual(high.coringHigh, 8.0 / 255.0, accuracy: 0.0001)
        // 360 is a third of the way from 180 to 720.
        let middle = self.parameters(transmitted: CGSize(width: 640.0, height: 360.0), render: render)
        XCTAssertEqual(middle.coringLow, (3.0 - 1.0 / 3.0) / 255.0, accuracy: 0.0001)
        XCTAssertEqual(middle.coringHigh, (12.0 - 4.0 / 3.0) / 255.0, accuracy: 0.0001)
    }

    func testPortraitAndLandscapeGiveTheSameEnlargement() {
        let portrait = CallVideoSharpening.enlargement(
            inputSize: CGSize(width: 360.0, height: 640.0),
            renderSize: CGSize(width: 720.0, height: 1280.0)
        )
        let landscape = CallVideoSharpening.enlargement(
            inputSize: CGSize(width: 640.0, height: 360.0),
            renderSize: CGSize(width: 1280.0, height: 720.0)
        )
        XCTAssertEqual(portrait, 2.0, accuracy: 0.001)
        XCTAssertEqual(landscape, 2.0, accuracy: 0.001)
    }

    func testRenderSizeIsCappedAt4Mpx() {
        let display = CGSize(width: 2007.0, height: 2853.0)
        let result = CallVideoSharpening.adaptiveRenderSize(displayPixelSize: display, current: nil)
        XCTAssertLessThanOrEqual(Int(result.width) * Int(result.height), CallVideoSharpening.maxRenderPixelCount)
        XCTAssertEqual(CallVideoSharpening.maxRenderPixelCount, 2048 * 2048)
        let aspect = (result.width / result.height) / (display.width / display.height)
        XCTAssertEqual(aspect, 1.0, accuracy: 0.005)
    }

    func testRenderSizeKeepsTheCurrentAllocationUnderTenPercent() {
        let current = CGSize(width: 1206.0, height: 2144.0)
        XCTAssertEqual(
            CallVideoSharpening.adaptiveRenderSize(displayPixelSize: CGSize(width: 1100.0, height: 1950.0), current: current),
            current
        )
        XCTAssertEqual(
            CallVideoSharpening.adaptiveRenderSize(displayPixelSize: CGSize(width: 1206.0, height: 2622.0), current: current),
            CGSize(width: 1206.0, height: 2622.0)
        )
    }

    func testDedicatedSurfaceFrom1024() {
        XCTAssertFalse(CallVideoSharpening.prefersDedicatedSurface(renderSize: CGSize(width: 1023.0, height: 600.0)))
        XCTAssertTrue(CallVideoSharpening.prefersDedicatedSurface(renderSize: CGSize(width: 1024.0, height: 600.0)))
        XCTAssertTrue(CallVideoSharpening.prefersDedicatedSurface(renderSize: CGSize(width: 600.0, height: 1206.0)))
    }
}
