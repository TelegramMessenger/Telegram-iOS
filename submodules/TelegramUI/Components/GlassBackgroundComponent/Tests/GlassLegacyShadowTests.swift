import XCTest
import UIKit
@testable import GlassBackgroundComponent

/// The custom glass (below iOS 26, or `useCustomGlassImpl`) draws its shadow into an image with a 40 pt blur: it depends
/// on the shape alone, so a tint, a variant or a visibility change keeps the image (the user's decision of 2026-11-13:
/// the profile's tint steps redrew it every frame).
final class GlassLegacyShadowTests: XCTestCase {
    private func legacyGlass() -> GlassBackgroundView {
        let previous = GlassBackgroundView.useCustomGlassImpl
        GlassBackgroundView.useCustomGlassImpl = true
        defer {
            GlassBackgroundView.useCustomGlassImpl = previous
        }
        return GlassBackgroundView(frame: CGRect(x: 0.0, y: 0.0, width: 48.0, height: 48.0))
    }

    private func tint(_ color: UIColor) -> GlassBackgroundView.TintColor {
        return GlassBackgroundView.TintColor(kind: .custom(style: .default, color: color))
    }

    func testTintVariantAndVisibilityKeepTheShadowImage() {
        let glass = self.legacyGlass()
        let size = CGSize(width: 48.0, height: 48.0)
        glass.update(size: size, cornerRadius: 24.0, isDark: false, tintColor: self.tint(.red), transition: .immediate)
        guard let first = glass.shadowView?.image else {
            return XCTFail("no shadow image on the custom glass")
        }
        glass.update(size: size, cornerRadius: 24.0, isDark: false, tintColor: self.tint(.blue), transition: .immediate)
        XCTAssertTrue(glass.shadowView?.image === first, "a tint change redrew the shadow")
        glass.update(size: size, cornerRadius: 24.0, isDark: true, tintColor: self.tint(.blue), transition: .immediate)
        XCTAssertTrue(glass.shadowView?.image === first, "a variant change redrew the shadow")
        glass.update(size: size, cornerRadius: 24.0, isDark: true, tintColor: self.tint(.blue), isVisible: false, transition: .immediate)
        XCTAssertTrue(glass.shadowView?.image === first, "a visibility change redrew the shadow")
        XCTAssertEqual(glass.shadowView?.alpha ?? -1.0, 0.0, accuracy: 0.001, "the visibility still hides the shadow")
    }

    func testShapeChangeRedrawsTheShadowImage() {
        let glass = self.legacyGlass()
        let size = CGSize(width: 48.0, height: 48.0)
        glass.update(size: size, cornerRadius: 24.0, isDark: false, tintColor: self.tint(.red), transition: .immediate)
        let first = glass.shadowView?.image
        glass.update(size: size, cornerRadius: 12.0, isDark: false, tintColor: self.tint(.red), transition: .immediate)
        XCTAssertFalse(glass.shadowView?.image === first)
    }
}
