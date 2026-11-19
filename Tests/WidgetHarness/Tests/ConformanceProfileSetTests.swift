import XCTest
import UIKit
@testable import WidgetHarnessLib

/// Tier 1: widget-sandbox's bot-profile cases (`auto/46`–`48`, `"surface": "profile"`), through the app's widget path as
/// the reference runner's profile screen runs them (CLIENTS.md, "The bot's profile page": `REFERENCE_PROFILE`, 390 × 844,
/// the device's edges 47 / 34, the chrome 56 / 64, a page's 4000 pt ceiling), every check passing. On the app's own
/// profile screen they run through the debug path (`tg://debug/widget_profile?case=46` in a DEBUG build).
final class ConformanceProfileSetTests: XCTestCase {
    func testTheProfileSet() throws {
        let root = try XCTUnwrap(AppDelegate.widgetHarnessRootViewController)
        let deadline = Date(timeIntervalSinceNow: 30.0)
        while root.listHost == nil && Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        // An empty list, so the harness's own widgets do not run beside the set's.
        var options = WidgetHarnessLaunchOptions()
        options.set = .fixture
        options.postFilter = "no post matches this"
        root.reload(options: options)

        let tests = try ConformanceManifest.loadProfileSet()
        XCTAssertEqual(tests.map { $0.baseName }, ["46-profile-safe-area", "47-profile-page-height", "48-profile-before-start"])
        let runs = ConformanceRunner(host: root.view).runAll(tests)
        let pairs = zip(tests.flatMap { test in test.themes.map { _ in test } }, runs).map { (test: $0.0, run: $0.1) }
        XCTAssertEqual(pairs.count, 3)
        for pair in pairs {
            XCTAssertTrue(pair.run.loaded, pair.run.key)
            XCTAssertNil(pair.run.dead, pair.run.key)
            XCTAssertEqual(pair.run.status, "done", pair.run.key)
            let statuses = ConformanceBaseline.statuses(of: pair.run, test: pair.test)
            XCTAssertFalse(statuses.isEmpty, pair.run.key)
            for (check, status) in statuses.sorted(by: { $0.key < $1.key }) {
                XCTAssertTrue(ConformanceBaseline.passing.contains(status), "\(pair.run.key): \(check) is \(status)")
            }
        }
    }
}
