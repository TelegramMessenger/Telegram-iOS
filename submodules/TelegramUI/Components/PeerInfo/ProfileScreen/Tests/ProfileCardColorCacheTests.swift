import XCTest
import UIKit
import ProfileModel

/// The cards' colours over the coloured look's gradient (`ProfileCardColorCache`): a colour asked for again is the same
/// object, whose `CGColor` UIKit keeps, so a recording does not create one per stop per vertex (the cost of a fling's
/// header, 2026-11-21: creating a CGColor is about 0.3 µs, every constructor alike, and a fling's tail made ~24,000).
final class ProfileCardColorCacheTests: XCTestCase {
    func testTheSameColourIsTheSameObject() {
        let cache = ProfileCardColorCache()
        let rgb = ProfileRGB(r: 0.4, g: 0.3, b: 0.7)
        XCTAssertTrue(cache.color(rgb) === cache.color(rgb))
    }

    func testItIsTheColourUIColorWouldMake() {
        let cache = ProfileCardColorCache()
        let rgb = ProfileRGB(r: 0.4, g: 0.3, b: 0.7)
        let made = UIColor(red: 0.4, green: 0.3, blue: 0.7, alpha: 1.0).cgColor
        let cached = cache.color(rgb).cgColor
        XCTAssertEqual(cached.colorSpace?.name, made.colorSpace?.name)
        XCTAssertEqual(cached.components, made.components)
    }

    func testDifferentColoursAreDifferent() {
        let cache = ProfileCardColorCache()
        XCTAssertFalse(cache.color(ProfileRGB(r: 0.4, g: 0.3, b: 0.7)) === cache.color(ProfileRGB(r: 0.4, g: 0.3, b: 0.70001)))
    }

    func testItHoldsABoundedNumberOfColours() {
        // The band's colours change continuously with the scroll: they must not pile up.
        let cache = ProfileCardColorCache()
        for i in 0 ..< ProfileCardColorCache.limit * 3 {
            let _ = cache.color(ProfileRGB(r: CGFloat(i) / 10000.0, g: 0.0, b: 0.0))
        }
        XCTAssertLessThanOrEqual(cache.count, ProfileCardColorCache.limit)
    }
}
