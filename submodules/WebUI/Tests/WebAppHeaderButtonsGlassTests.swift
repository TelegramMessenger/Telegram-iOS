import Foundation
import UIKit
import XCTest
import Display
@testable import WebUI

// #301: over a header colour a Mini App sets (Walt's dark navy), the header's back and "…" buttons were light grey
// circles: the bar's glass stayed the light panel glass whatever the header's colour.
final class WebAppHeaderButtonsGlassTests: XCTestCase {
    private func components(_ color: UIColor) -> (r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat) {
        var r: CGFloat = 0.0
        var g: CGFloat = 0.0
        var b: CGFloat = 0.0
        var a: CGFloat = 0.0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a))
        return (r, g, b, a)
    }

    func testDarkHeaderGetsDarkGlassOfItsOwnColourAStepLighter() {
        let header = UIColor(rgb: 0x0b1630)
        let glass = webAppHeaderButtonsGlass(headerColor: header)
        XCTAssertTrue(glass.isDark)
        XCTAssertEqual(glass.glyphColor, UIColor(rgb: 0xffffff))

        let headerComponents = self.components(header)
        let tint = self.components(glass.tintColor)
        // Lighter than the header, every channel, and still the header's hue: far from the grey it was.
        XCTAssertGreaterThan(tint.r, headerComponents.r)
        XCTAssertGreaterThan(tint.g, headerComponents.g)
        XCTAssertGreaterThan(tint.b, headerComponents.b)
        XCTAssertGreaterThan(tint.b - tint.r, 0.1)
        XCTAssertLessThan(glass.tintColor.lightness, 0.25)
        XCTAssertEqual(tint.a, 1.0, accuracy: 0.001)
        // The glyph keeps the header text's contrast on it.
        XCTAssertGreaterThan(glass.glyphColor.contrastRatio(with: glass.tintColor), 4.5)
    }

    func testLightHeaderGetsLightGlassOfItsOwnColourAStepDarker() {
        let header = UIColor(rgb: 0xffd9a0)
        let glass = webAppHeaderButtonsGlass(headerColor: header)
        XCTAssertFalse(glass.isDark)
        XCTAssertEqual(glass.glyphColor, UIColor(rgb: 0x000000))

        let headerComponents = self.components(header)
        let tint = self.components(glass.tintColor)
        XCTAssertLessThan(tint.r, headerComponents.r)
        XCTAssertLessThan(tint.g, headerComponents.g)
        XCTAssertLessThan(tint.b, headerComponents.b)
        XCTAssertGreaterThan(glass.glyphColor.contrastRatio(with: glass.tintColor), 4.5)
    }

    func testDarknessFollowsTheHeaderTextColour() {
        // The title (`updateHeaderBackgroundColor` takes `glyphColor`) turns black above lightness 0.5, as it did
        // before the glass followed the header; the glass turns light with it.
        XCTAssertTrue(webAppHeaderButtonsGlass(headerColor: UIColor(white: 0.5, alpha: 1.0)).isDark)
        XCTAssertEqual(webAppHeaderButtonsGlass(headerColor: UIColor(white: 0.5, alpha: 1.0)).glyphColor, UIColor(rgb: 0xffffff))
        XCTAssertFalse(webAppHeaderButtonsGlass(headerColor: UIColor(white: 0.51, alpha: 1.0)).isDark)
        XCTAssertEqual(webAppHeaderButtonsGlass(headerColor: UIColor(white: 0.51, alpha: 1.0)).glyphColor, UIColor(rgb: 0x000000))
        XCTAssertTrue(webAppHeaderButtonsGlass(headerColor: .black).isDark)
        XCTAssertFalse(webAppHeaderButtonsGlass(headerColor: .white).isDark)
    }
}
