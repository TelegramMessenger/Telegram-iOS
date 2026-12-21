import XCTest
import UIKit
@testable import Display

// What NavigationBackgroundNode and BlurredBackgroundView paint, with and without Reduce Transparency (#304: the
// context menu's dim, `contextMenu.dimColor`, turned into an opaque #000a26 / #000000 sheet that hid everything).
final class BlurredBackgroundFillTests: XCTestCase {
    private let dayDim = UIColor(rgb: 0x000a26, alpha: 0.2)
    private let nightDim = UIColor(rgb: 0x000000, alpha: 0.6)
    private let barColor = UIColor(rgb: 0xf7f7f7, alpha: 0.8)

    func test_bar_reduceTransparency_turnsOpaque() {
        let fill = blurredBackgroundFillColor(self.barColor, reduceTransparency: true, opaqueWithReducedTransparency: true)
        XCTAssertEqual(fill.alpha, 1.0, accuracy: 0.001)
        XCTAssertEqual(fill.rgb, 0xf7f7f7)
    }

    func test_bar_noReduceTransparency_keepsColor() {
        let fill = blurredBackgroundFillColor(self.barColor, reduceTransparency: false, opaqueWithReducedTransparency: true)
        XCTAssertEqual(fill.alpha, 0.8, accuracy: 0.001)
    }

    func test_dim_reduceTransparency_keepsAlpha() {
        let day = blurredBackgroundFillColor(self.dayDim, reduceTransparency: true, opaqueWithReducedTransparency: false)
        XCTAssertEqual(day.alpha, 0.2, accuracy: 0.001)
        XCTAssertEqual(day.rgb, 0x000a26)

        let night = blurredBackgroundFillColor(self.nightDim, reduceTransparency: true, opaqueWithReducedTransparency: false)
        XCTAssertEqual(night.alpha, 0.6, accuracy: 0.001)
    }

    func test_dim_noReduceTransparency_keepsAlpha() {
        let fill = blurredBackgroundFillColor(self.nightDim, reduceTransparency: false, opaqueWithReducedTransparency: false)
        XCTAssertEqual(fill.alpha, 0.6, accuracy: 0.001)
    }

    func test_blur_forcedDim_blursUnlessReduceTransparency() {
        XCTAssertTrue(blurredBackgroundWantsBlur(color: self.nightDim, enableBlur: true, forceKeepBlur: true, reduceTransparency: false))
        XCTAssertFalse(blurredBackgroundWantsBlur(color: self.nightDim, enableBlur: true, forceKeepBlur: true, reduceTransparency: true))
    }

    func test_blur_translucentColor_blurs() {
        XCTAssertTrue(blurredBackgroundWantsBlur(color: self.barColor, enableBlur: true, forceKeepBlur: false, reduceTransparency: false))
        XCTAssertFalse(blurredBackgroundWantsBlur(color: self.barColor, enableBlur: false, forceKeepBlur: false, reduceTransparency: false))
    }

    func test_blur_opaqueOrClearColor_noBlurUnlessForced() {
        XCTAssertFalse(blurredBackgroundWantsBlur(color: UIColor(rgb: 0xffffff), enableBlur: true, forceKeepBlur: false, reduceTransparency: false))
        XCTAssertFalse(blurredBackgroundWantsBlur(color: .clear, enableBlur: true, forceKeepBlur: false, reduceTransparency: false))
        XCTAssertTrue(blurredBackgroundWantsBlur(color: .clear, enableBlur: true, forceKeepBlur: true, reduceTransparency: false))
    }
}
