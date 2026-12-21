import XCTest
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
@testable import FormScreen

/// A slider row in the form list: it keeps its slider across content updates, reports to the latest content's closure,
/// and turns off in place. Hosted (`FormSliderTests`' target): a native slider in a process with no app traps UIKit on
/// the next run loop turn (`docs/app-unit-tests.md`).
final class FormSliderListTests: XCTestCase {
    private let size = CGSize(width: 393.0, height: 600.0)
    private let insets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 34.0, right: 0.0)
    private let sideInsets = UIEdgeInsets(top: 0.0, left: 16.0, bottom: 0.0, right: 16.0)

    private func makeList() -> FormListView {
        let list = FormListView(frame: CGRect(origin: CGPoint(), size: self.size))
        list.focusScrollTransition = .immediate
        list.scrollToTopTransition = .immediate
        return list
    }

    private func update(_ list: FormListView, _ sections: [FormSection]) {
        list.update(sections: sections, theme: defaultPresentationTheme, fontSize: .regular, size: self.size, insets: self.insets, sideInsets: self.sideInsets, transition: .immediate)
    }

    private func firstSubview<T: UIView>(of type: T.Type, in view: UIView) -> T? {
        for subview in view.subviews {
            if let found = subview as? T {
                return found
            }
            if let found = self.firstSubview(of: type, in: subview) {
                return found
            }
        }
        return nil
    }

    private func sliderRow(index: Int, isEnabled: Bool = true, updated: @escaping (FormSlider.Value) -> Void) -> [FormSection] {
        let slider = FormSlider(content: .stops(labels: ["Low", "Medium", "High", "Custom"], selectedIndex: index, markPositions: true), title: nil, isEnabled: isEnabled, accessibilityLabel: "Data Usage", updated: updated)
        return [FormSection(id: AnyHashable("s"), header: nil, footer: nil, rows: [FormRow(id: AnyHashable("s"), tag: AnyHashable("s"), kind: .slider(slider))])]
    }

    /// A slider's value changed, as UIKit reports a drag: its `.valueChanged` targets are performed directly, as the
    /// hostless tests perform a button's.
    private func performValueChanged(_ slider: UISlider) {
        var performed = 0
        for target in slider.allTargets {
            guard let object = target.base as? NSObject else {
                continue
            }
            for action in slider.actions(forTarget: object, forControlEvent: .valueChanged) ?? [] {
                object.perform(Selector(action))
                performed += 1
            }
        }
        XCTAssertGreaterThan(performed, 0, "the slider has no value-changed action")
    }

    /// Each value a drag reports writes settings, and the screen emits new content while the finger is down: the row
    /// keeps its views, so the drag goes on, and the next value reaches the latest content's closure.
    func test_aSliderKeepsItsViewAndReportsToTheLatestContent() {
        let list = self.makeList()
        var calls: [String] = []
        self.update(list, self.sliderRow(index: 1, updated: { calls.append("A:\($0)") }))
        guard let block = list.blockView(tag: AnyHashable("s")), let rowView = block.rowView, let slider = self.firstSubview(of: UISlider.self, in: rowView) else {
            return XCTFail("no slider row")
        }
        self.update(list, self.sliderRow(index: 2, updated: { calls.append("B:\($0)") }))
        XCTAssertTrue(list.blockView(tag: AnyHashable("s")) === block)
        XCTAssertTrue(block.rowView === rowView)
        XCTAssertTrue(self.firstSubview(of: UISlider.self, in: rowView) === slider)

        slider.value = 3.0
        self.performValueChanged(slider)
        XCTAssertEqual(calls, ["B:stop(3)"])
    }

    /// Auto-Download's master switch turns its data usage slider off and on under the same id.
    func test_aSliderIsDisabledInPlace() {
        let list = self.makeList()
        self.update(list, self.sliderRow(index: 1, isEnabled: true, updated: { _ in }))
        guard let rowView = list.blockView(tag: AnyHashable("s"))?.rowView, let slider = self.firstSubview(of: UISlider.self, in: rowView) else {
            return XCTFail("no slider row")
        }
        XCTAssertTrue(slider.isEnabled)
        self.update(list, self.sliderRow(index: 1, isEnabled: false, updated: { _ in }))
        XCTAssertTrue(self.firstSubview(of: UISlider.self, in: rowView) === slider)
        XCTAssertFalse(slider.isEnabled)
    }

    /// The UIKit commit handler a native slider leaves runs on the next run loop turn: in this hosted process it must not
    /// trap (in a hostless one it does, which is why these tests are hosted).
    func test_aNativeSliderSurvivesARunLoopTurn() {
        let list = self.makeList()
        self.update(list, self.sliderRow(index: 1, updated: { _ in }))
        guard let rowView = list.blockView(tag: AnyHashable("s"))?.rowView, self.firstSubview(of: UISlider.self, in: rowView) != nil else {
            return XCTFail("no slider row")
        }
        let expectation = self.expectation(description: "a run loop turn")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            expectation.fulfill()
        }
        self.wait(for: [expectation], timeout: 2.3)
    }
}
