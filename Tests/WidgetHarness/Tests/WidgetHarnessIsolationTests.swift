import XCTest
import UIKit
@testable import MessageWidget
@testable import WidgetHarnessLib

/// Tier 1: the server's isolation switch (M7) flipping with a chat open moves its running widgets into the runtime
/// extension and back, each widget booted again once per flip, through the real widget bubble (its relayout on the
/// change); and `isolate-or-disable` where the extension is missing shows the pill, never an in-app widget.
@available(iOS 26.0, *)
final class WidgetHarnessIsolationTests: XCTestCase {
    override func setUp() {
        super.setUp()
        MessageWidgetExtensionSupervisor.shared.resetForTesting()
    }

    private func root() throws -> WidgetHarnessRootViewController {
        let root = try XCTUnwrap(AppDelegate.widgetHarnessRootViewController)
        root.view.frame = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 874.0)
        let deadline = Date(timeIntervalSinceNow: 30.0)
        while root.listHost == nil && Date() < deadline {
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
        }
        XCTAssertNotNil(root.listHost, "the harness account never opened")
        return root
    }

    private func instances(in view: UIView) -> [MessageWidgetInstance] {
        let own = (view as? MessageWidgetView)?.instance.map { [$0] } ?? []
        return own + view.subviews.flatMap { self.instances(in: $0) }
    }

    /// The live widgets once `ready` holds for them and the readout (or after 20 s).
    private func widgets(_ root: WidgetHarnessRootViewController, until ready: ([MessageWidgetInstance], [String]) -> Bool) -> [MessageWidgetInstance] {
        let deadline = Date(timeIntervalSinceNow: 20.0)
        var found: [MessageWidgetInstance] = []
        while Date() < deadline {
            root.view.layoutIfNeeded()
            found = self.instances(in: root.view)
            if ready(found, root.readoutLines().filter { $0.hasPrefix("bubble ") }) {
                break
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        return found
    }

    private func settled(inExtension: Bool) -> ([MessageWidgetInstance], [String]) -> Bool {
        return { instances, lines in
            instances.count == 1 && instances[0].runsInExtensionForTesting == inExtension && !lines.isEmpty
                && lines.allSatisfy { $0.contains(" widget") && !$0.contains("x160 ") }
        }
    }

    func testTheSwitchMovesRunningWidgetsBothWaysOnce() throws {
        let root = try self.root()
        defer {
            MessageWidgetIsolation.serverMode = .off
        }
        var options = WidgetHarnessLaunchOptions()
        options.set = .fixture
        options.postFilter = "box-240"
        root.reload(options: options)
        let inApp = self.widgets(root, until: self.settled(inExtension: false))
        XCTAssertTrue(self.settled(inExtension: false)(inApp, root.readoutLines().filter { $0.hasPrefix("bubble ") }), "the widget never ran in the app")

        MessageWidgetIsolation.serverMode = .isolate
        let isolated = self.widgets(root, until: self.settled(inExtension: true))
        XCTAssertEqual(isolated.count, 1)
        XCTAssertEqual(isolated.first?.runsInExtensionForTesting, true, "moved into the extension")
        XCTAssertEqual(inApp.first?.isDestroyedForTesting, true, "the in-app one ended")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 1.0))
        root.view.layoutIfNeeded()
        XCTAssertTrue(self.instances(in: root.view).first === isolated.first, "booted once")

        MessageWidgetIsolation.serverMode = .off
        let back = self.widgets(root, until: self.settled(inExtension: false))
        XCTAssertEqual(back.first?.runsInExtensionForTesting, false, "back in the app")
        XCTAssertEqual(isolated.first?.isDestroyedForTesting, true)
        XCTAssertFalse(back.first === inApp.first)
    }

    func testIsolateOrDisableWithoutTheExtensionShowsThePill() throws {
        let root = try self.root()
        defer {
            MessageWidgetIsolation.serverMode = .off
            MessageWidgetIsolation.extensionAvailableForTesting = nil
        }
        MessageWidgetIsolation.extensionAvailableForTesting = false
        MessageWidgetIsolation.serverMode = .isolateOrDisable
        var options = WidgetHarnessLaunchOptions()
        options.set = .fixture
        options.postFilter = "box-240"
        root.reload(options: options)
        let deadline = Date(timeIntervalSinceNow: 20.0)
        var lines: [String] = []
        while Date() < deadline {
            root.view.layoutIfNeeded()
            lines = root.readoutLines().filter { $0.hasPrefix("bubble ") }
            if !lines.isEmpty && lines.allSatisfy({ $0.contains(" pill") }) {
                break
            }
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        }
        XCTAssertTrue(!lines.isEmpty && lines.allSatisfy { $0.contains(" pill") }, lines.joined(separator: "\n"))
        XCTAssertTrue(self.instances(in: root.view).isEmpty, "no widget in the app")
    }
}
