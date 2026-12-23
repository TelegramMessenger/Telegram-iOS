import CoreGraphics
import XCTest
@testable import ProfileModel

final class ProfileCardStyleTests: XCTestCase {
    private func style(center: UInt32, edge: UInt32) -> ProfileCardStyle {
        guard let style = profileCardStyle(.colorful(ProfileBackdropColors(center: rgb(center), edge: rgb(edge), text: nil))) else {
            XCTFail("a coloured look has a card style")
            return ProfileCardStyle(darken: 0.0, shade: 0.0, lift: 0.0, label: .white, value: .white, separatorAlpha: 0.0)
        }
        return style
    }

    func test_cardStyle_standard_isNil() {
        XCTAssertNil(profileCardStyle(.standard))
    }

    func test_cardStyle_electricPurple() {
        // Edge L* ≈ 51.7, under the 52…66 ramp: black overlay 0.2 × 0.6 and black 0.1 × 0.6 (Info.swift:206-209).
        let s = self.style(center: 0xCA70C6, edge: 0x9662D4)
        XCTAssertEqual(s.darken, 0.12, accuracy: 1e-9)
        XCTAssertEqual(s.shade, 0.06, accuracy: 1e-9)
        XCTAssertEqual(s.lift, 0.0, accuracy: 1e-9)
        let edge = rgb(0x9662D4)
        let card = s.cardColor(over: edge)
        XCTAssertGreaterThanOrEqual(s.label.contrast(with: card), 3.5)
        XCTAssertLessThanOrEqual(s.label.saturation, 0.3 + 1e-9)
        XCTAssertEqual(s.value, .white)
        XCTAssertEqual(s.separatorAlpha, 0.15, accuracy: 1e-9)
        let darker = edge.lightness - card.lightness
        XCTAssertGreaterThanOrEqual(darker, 5.0)
        XCTAssertLessThanOrEqual(darker, 10.0)
    }

    func test_cardStyle_veryDarkBackdrop_usesWhite6() {
        // Onyx Black: edge L* < 26, the card is lighter than the page instead.
        let s = self.style(center: 0x464A4D, edge: 0x282C2E)
        XCTAssertEqual(s.darken, 0.0, accuracy: 1e-9)
        XCTAssertEqual(s.shade, 0.0, accuracy: 1e-9)
        XCTAssertEqual(s.lift, 0.06, accuracy: 1e-9)
        let edge = rgb(0x282C2E)
        XCTAssertGreaterThan(s.cardColor(over: edge).lightness, edge.lightness)
    }

    func test_cardStyle_lightBackdrop_labelContrastAtLeast3_5() {
        for (center, edge) in [(UInt32(0xBAB6B1), UInt32(0xA19D97)), (UInt32(0x60B195), UInt32(0x46ABB4))] {
            let s = self.style(center: center, edge: edge)
            let card = s.cardColor(over: rgb(edge))
            XCTAssertGreaterThanOrEqual(s.label.contrast(with: card), 3.5, "label on \(String(edge, radix: 16))")
            XCTAssertGreaterThanOrEqual(s.value.contrast(with: card), 3.7, "value on \(String(edge, radix: 16))")
        }
    }

    func test_actionRows_onEveryColouredCard_readAtLeast3_5_destructiveIncluded() {
        // Block User on a coloured card: the theme's red read 1.06:1 on Aquamarine and 1.52:1 on Electric Purple.
        for (center, edge) in [(UInt32(0xCA70C6), UInt32(0x9662D4)), (UInt32(0xBAB6B1), UInt32(0xA19D97)), (UInt32(0x60B195), UInt32(0x46ABB4)), (UInt32(0x464A4D), UInt32(0x282C2E))] {
            let s = self.style(center: center, edge: edge)
            let card = s.cardColor(over: rgb(edge))
            XCTAssertGreaterThanOrEqual(s.actionColor(isDestructive: false).contrast(with: card), 3.5, "action on \(String(edge, radix: 16))")
            XCTAssertGreaterThanOrEqual(s.actionColor(isDestructive: true).contrast(with: card), 3.5, "destructive on \(String(edge, radix: 16))")
        }
    }

    func test_colorMath_overlayAndContrast() {
        // Overlay of black at full strength halves a light channel's distance to black only below 0.5.
        let c = ProfileRGB(r: 0.25, g: 0.75, b: 1.0).overlay(ProfileRGB(r: 0.0, g: 0.0, b: 0.0), 1.0)
        XCTAssertEqual(c.r, 0.0, accuracy: 1e-9)
        XCTAssertEqual(c.g, 0.5, accuracy: 1e-9)
        XCTAssertEqual(c.b, 1.0, accuracy: 1e-9)
        XCTAssertEqual(ProfileRGB.white.contrast(with: ProfileRGB(r: 0.0, g: 0.0, b: 0.0)), 21.0, accuracy: 1e-6)
        XCTAssertEqual(ProfileRGB.white.lightness, 100.0, accuracy: 1e-3)
    }
}
