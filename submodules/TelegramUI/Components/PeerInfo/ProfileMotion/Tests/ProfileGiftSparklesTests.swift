import XCTest
import CoreGraphics
@testable import ProfileMotion

/// The snow globe in a gift's drop (slice 8a Task 5, F §6.5): the prototype's `Gifts/Sparkles.swift`, ported.
final class ProfileGiftSparklesTests: XCTestCase {
    /// 16 stars, about 30 % large, every third behind the gift, every second kept in a held drop; one seed, one layout.
    func test_seed_layout() {
        let a = ProfileGiftSparkles()
        let b = ProfileGiftSparkles()
        XCTAssertEqual(a.stars.count, 16)
        XCTAssertEqual(a.stars.map(\.position), b.stars.map(\.position))
        XCTAssertEqual(a.stars.filter { !$0.front }.count, 6)
        XCTAssertEqual(a.stars.filter(\.keep).count, 8)
        for star in a.stars {
            let r = hypot(star.position.x, star.position.y)
            XCTAssertGreaterThanOrEqual(r, 0.15 - 1e-9)
            XCTAssertLessThanOrEqual(r, 0.77 + 1e-9)
        }
    }

    /// Shaking the drop stirs the globe; still, it settles over about three seconds.
    func test_shake_stirs_and_settles() {
        let sparkles = ProfileGiftSparkles()
        var center = CGPoint(x: 100.0, y: 100.0)
        sparkles.step(dt: 1.0 / 60.0, center: center, radius: 30.0)
        for i in 0 ..< 30 {
            center.x = 100.0 + (i % 2 == 0 ? 25.0 : -25.0)
            sparkles.step(dt: 1.0 / 60.0, center: center, radius: 30.0)
        }
        XCTAssertGreaterThan(sparkles.stir, 0.1)
        for _ in 0 ..< 600 {
            sparkles.step(dt: 1.0 / 60.0, center: center, radius: 30.0)
        }
        XCTAssertLessThan(sparkles.stir, 0.01)
    }

    /// The stars stay inside the glass, whatever the shaking.
    func test_stars_stayInside() {
        let sparkles = ProfileGiftSparkles()
        var center = CGPoint(x: 100.0, y: 100.0)
        for i in 0 ..< 240 {
            center.x = 100.0 + 60.0 * CGFloat(sin(Double(i) * 0.7))
            center.y = 100.0 + 60.0 * CGFloat(cos(Double(i) * 0.9))
            sparkles.step(dt: 1.0 / 60.0, center: center, radius: 30.0)
        }
        for star in sparkles.stars {
            XCTAssertLessThanOrEqual(hypot(star.position.x, star.position.y), 0.88 + 1e-6)
        }
    }

    /// Eight numbers a star for the shaders; a held drop keeps every second star; nothing left: one star far away.
    func test_packed() {
        let sparkles = ProfileGiftSparkles()
        XCTAssertEqual(sparkles.packed(radius: 30.0, time: 0.0, grow: 0.0, beat: 0.0).count, 16 * 8)
        XCTAssertEqual(sparkles.packed(radius: 30.0, time: 0.0, grow: 1.0, beat: 0.0).count, 8 * 8)
        let packed = sparkles.packed(radius: 30.0, time: 0.0, grow: 0.0, beat: 0.0)
        for i in stride(from: 0, to: packed.count, by: 8) {
            XCTAssertTrue(packed[i + 7] == 0.0 || packed[i + 7] == 1.0)
        }
    }
}
