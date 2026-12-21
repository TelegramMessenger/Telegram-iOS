import UIKit
import XCTest
@testable import DualVideoMessageCamera

@available(iOS 17.0, *)
final class DualVideoMessageNightColorsTests: XCTestCase {
    private let day = UITraitCollection(userInterfaceStyle: .light)
    private let night = UITraitCollection(userInterfaceStyle: .dark)

    /// The resolved colour, as 24-bit RGB.
    private func hex(_ color: UIColor, _ traits: UITraitCollection) -> UInt32 {
        var (red, green, blue, alpha): (CGFloat, CGFloat, CGFloat, CGFloat) = (0.0, 0.0, 0.0, 0.0)
        color.resolvedColor(with: traits).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return UInt32((red * 255.0).rounded()) << 16 | UInt32((green * 255.0).rounded()) << 8 | UInt32((blue * 255.0).rounded())
    }

    private func alpha(_ color: UIColor, _ traits: UITraitCollection) -> CGFloat {
        var alpha: CGFloat = 0.0
        color.resolvedColor(with: traits).getRed(nil, green: nil, blue: nil, alpha: &alpha)
        return alpha
    }

    func testPanelColours() {
        XCTAssertEqual(hex(DualVideoMessageColors.primaryText, day), 0x404040)
        XCTAssertEqual(hex(DualVideoMessageColors.primaryText, night), 0xffffff)
        XCTAssertEqual(hex(DualVideoMessageColors.accent, day), 0x007aff)
        XCTAssertEqual(hex(DualVideoMessageColors.accent, night), 0x3e88f7)
        XCTAssertEqual(hex(DualVideoMessageColors.recordDot, day), 0xff2d55)
        XCTAssertEqual(hex(DualVideoMessageColors.recordDot, night), 0xeb5545)
    }

    /// White icons must not lie on the day's white tint (iOS 17 and 18).
    func testGlassStandInIsDarkAtNight() {
        XCTAssertEqual(hex(GlassBackgroundView.standInTint, day), 0xffffff)
        XCTAssertEqual(alpha(GlassBackgroundView.standInTint, day), 0.55, accuracy: 0.002)
        XCTAssertEqual(hex(GlassBackgroundView.standInTint, night), 0x1d1d1d)
        XCTAssertEqual(alpha(GlassBackgroundView.standInTint, night), 0.9, accuracy: 0.002)
    }

    /// A text is drawn off the main thread into a picture, where a colour that follows the theme takes the day's side:
    /// the view has to resolve it itself, and again when the theme changes. (No window: one made in this process, which has
    /// no app, traps in UIKit when its scene goes, in whatever test runs then.)
    @MainActor
    func testTextIsResolvedForItsView() {
        let text = DualVideoMessageTextView()
        text.text = "0:07"
        text.textColor = DualVideoMessageColors.primaryText
        for (style, expected) in [(UIUserInterfaceStyle.light, UInt32(0x404040)), (.dark, 0xffffff)] {
            text.sizeToFit()
            text.layoutIfNeeded()
            XCTAssertFalse(text.layer.needsLayout())
            text.traitOverrides.userInterfaceStyle = style
            text.updateTraitsIfNeeded()
            if style == .dark {
                XCTAssertTrue(text.layer.needsLayout(), "not drawn again at night")
            }
            guard let color = text.drawnText.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor else {
                return XCTFail("no colour")
            }
            // (Whatever traits it is drawn under.)
            XCTAssertEqual(hex(color, day), expected)
            XCTAssertEqual(hex(color, night), expected)
        }
    }

    /// A plain text (the timer's, 30 times a second) is drawn as its text in its font and its colour as the view resolves
    /// it, and nothing else.
    @MainActor
    func testAPlainTextIsDrawnInItsFontAndResolvedColour() {
        let text = DualVideoMessageTextView()
        text.font = UIFont.monospacedDigitSystemFont(ofSize: 15.0, weight: .regular)
        text.textColor = DualVideoMessageColors.primaryText
        text.text = "0:20,75"
        text.traitOverrides.userInterfaceStyle = .dark
        text.updateTraitsIfNeeded()
        let expected = NSAttributedString(string: "0:20,75", attributes: [.font: text.font, .foregroundColor: DualVideoMessageColors.primaryText.resolvedColor(with: self.night)])
        XCTAssertEqual(text.drawnText, expected)
        text.text = nil
        XCTAssertEqual(text.drawnText.string, "")
    }
}
