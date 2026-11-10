import XCTest
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import ResizableSheetComponent

// Search locks the share sheet expanded (`locksExpansion`). A keyboard that comes or goes then must not move the
// sheet's content: moving it took two animations meant to cancel (the content's position from its model value, the
// scroll offset from a presentation value read earlier in a slow main-thread turn), and on a lagging device they
// did not, so the list dropped and slid back with the keyboard (#210). ResizableSheetComponent has no test target of
// its own, and the share sheet is the only screen that locks the expansion.
final class ShareScreenSheetKeyboardTests: XCTestCase {
    private struct TestEnvironment: Equatable, Sendable {}

    private final class Probe {
        var view: UIView?
    }

    private final class FixedHeightContent: Component {
        typealias EnvironmentType = TestEnvironment

        let height: CGFloat
        let probe: Probe

        init(height: CGFloat, probe: Probe) {
            self.height = height
            self.probe = probe
        }

        static func ==(lhs: FixedHeightContent, rhs: FixedHeightContent) -> Bool {
            return lhs.height == rhs.height && lhs.probe === rhs.probe
        }

        func makeView() -> UIView {
            let view = UIView()
            self.probe.view = view
            return view
        }

        func update(view: UIView, availableSize: CGSize, state: EmptyComponentState, environment: Environment<TestEnvironment>, transition: ComponentTransition) -> CGSize {
            return CGSize(width: availableSize.width, height: self.height)
        }
    }

    private typealias Sheet = ResizableSheetComponent<TestEnvironment>

    private let screenSize = CGSize(width: 402.0, height: 874.0)
    private var statusBarHeight: CGFloat = 54.0
    private let theme = makeDefaultPresentationTheme(reference: .dayClassic, serviceBackgroundColor: nil)
    private let probe = Probe()
    private let animateOut = ActionSlot<Action<()>>()
    private let sheet = ComponentView<(TestEnvironment, ResizableSheetComponentEnvironment)>()

    private var sheetView: Sheet.View {
        return self.sheet.view as! Sheet.View
    }

    private var contentMinY: CGFloat {
        let view = self.probe.view!
        return view.convert(view.bounds, to: self.sheetView).minY
    }

    private func update(inputHeight: CGFloat, locksExpansion: Bool, transition: ComponentTransition = .immediate) {
        // Search fills the sheet's height, as ShareScreenContentComponent does.
        let contentHeight = self.screenSize.height - self.statusBarHeight - 10.0
        let environment = ResizableSheetComponentEnvironment(
            theme: self.theme,
            statusBarHeight: self.statusBarHeight,
            safeInsets: UIEdgeInsets(top: self.statusBarHeight, left: 0.0, bottom: 34.0, right: 0.0),
            inputHeight: inputHeight,
            metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil),
            deviceMetrics: .iPhone16Pro,
            isDisplaying: true,
            isCentered: false,
            screenSize: self.screenSize,
            regularMetricsSize: nil,
            dismiss: { _ in }
        )
        let _ = self.sheet.update(
            transition: transition,
            component: AnyComponent(Sheet(
                content: AnyComponent(FixedHeightContent(height: contentHeight, probe: self.probe)),
                backgroundColor: .color(.white),
                locksExpansion: locksExpansion,
                animatesAppearance: false,
                defaultHeight: 540.0,
                animateOut: self.animateOut
            )),
            environment: {
                TestEnvironment()
                environment
            },
            containerSize: self.screenSize
        )
    }

    private func assertNoMoveAnimations(file: StaticString = #filePath, line: UInt = #line) {
        let scrollContentView = self.probe.view!.superview!
        let scrollView = scrollContentView.superview!
        XCTAssertNil(scrollContentView.layer.animation(forKey: "position"), file: file, line: line)
        XCTAssertNil(scrollView.layer.animation(forKey: "bounds"), file: file, line: line)
        XCTAssertNil(scrollView.layer.animation(forKey: "bounds.origin"), file: file, line: line)
    }

    func testKeyboardDoesNotMoveSearchSheet() {
        self.update(inputHeight: 0.0, locksExpansion: true)
        self.sheetView.setExpansionFraction(1.0, transition: .immediate)
        let expandedMinY = self.contentMinY

        self.update(inputHeight: 328.0, locksExpansion: true, transition: .spring(duration: 0.4))

        XCTAssertEqual(self.contentMinY, expandedMinY, accuracy: 0.01)
        XCTAssertEqual(self.sheetView.contentScrollOffset, 0.0, accuracy: 0.01)
        self.assertNoMoveAnimations()
    }

    func testKeyboardHidingDoesNotMoveSearchSheet() {
        self.update(inputHeight: 328.0, locksExpansion: true)
        self.sheetView.setExpansionFraction(1.0, transition: .immediate)
        let expandedMinY = self.contentMinY

        self.update(inputHeight: 0.0, locksExpansion: true, transition: .spring(duration: 0.4))

        XCTAssertEqual(self.contentMinY, expandedMinY, accuracy: 0.01)
        XCTAssertEqual(self.sheetView.contentScrollOffset, 0.0, accuracy: 0.01)
        self.assertNoMoveAnimations()
    }

    func testStatusBarChangeKeepsSearchListScrolledToTop() {
        self.update(inputHeight: 0.0, locksExpansion: true)
        self.sheetView.setExpansionFraction(1.0, transition: .immediate)
        self.update(inputHeight: 328.0, locksExpansion: true)
        let expandedMinY = self.contentMinY

        self.statusBarHeight = 74.0
        self.update(inputHeight: 328.0, locksExpansion: true)

        XCTAssertEqual(self.sheetView.contentScrollOffset, 0.0, accuracy: 0.01)
        XCTAssertEqual(self.contentMinY, expandedMinY + 20.0, accuracy: 0.01)
    }

    func testUnlockedSheetStillRisesWithKeyboard() {
        self.update(inputHeight: 0.0, locksExpansion: false)
        let collapsedMinY = self.contentMinY

        self.update(inputHeight: 328.0, locksExpansion: false)

        XCTAssertLessThan(self.contentMinY, collapsedMinY - 100.0)
    }
}
