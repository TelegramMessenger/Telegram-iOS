import XCTest
import ObjectiveC
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import ListItemSliderSelectorComponent
@testable import FormScreen

/// The slider row (ItemList's three settings sliders): `ListItemSliderSelectorComponent` with a native slider, its title
/// as wide as the end labels allow, its enabled state, and what `formRowComponent` makes of a `FormSlider`. Hosted: a
/// native slider in a process with no app traps UIKit on the next run loop turn (`docs/app-unit-tests.md`).
final class FormSliderTests: XCTestCase {
    private let theme = defaultPresentationTheme
    private let width: CGFloat = 370.0

    /// Power Saving's 21 stops: "Off" and "On" at the ends, nothing between.
    private let thresholdLabels = ["Off"] + Array(repeating: "", count: 19) + ["On"]

    private func render(_ host: ComponentView<Empty>, _ component: ListItemSliderSelectorComponent) -> UIView {
        let _ = host.update(transition: .immediate, component: AnyComponent(component), environment: {}, containerSize: CGSize(width: self.width, height: 1000.0))
        guard let view = host.view else {
            XCTFail("no view")
            return UIView()
        }
        view.frame = CGRect(origin: CGPoint(), size: CGSize(width: self.width, height: 88.0))
        return view
    }

    private func thresholdSlider(title: String, isEnabled: Bool = true) -> ListItemSliderSelectorComponent {
        return ListItemSliderSelectorComponent(
            theme: self.theme,
            content: .discrete(ListItemSliderSelectorComponent.Discrete(values: self.thresholdLabels, markPositions: false, selectedIndex: 3, title: title, selectedIndexUpdated: { _ in })),
            preferNative: true,
            isEnabled: isEnabled,
            accessibilityLabel: "Power Saving"
        )
    }

    private func subviews<T: UIView>(of type: T.Type, in view: UIView) -> [T] {
        var result: [T] = []
        for subview in view.subviews {
            if let found = subview as? T {
                result.append(found)
            }
            result.append(contentsOf: self.subviews(of: type, in: subview))
        }
        return result
    }

    private func textView(_ text: String, in view: UIView) -> UIView? {
        return self.subviews(of: ImmediateTextView.self, in: view).first(where: { $0.attributedText?.string == text })
    }

    func test_aSliderTitleIsNotCut() {
        let title = "When Below 15%"
        let view = self.render(ComponentView<Empty>(), self.thresholdSlider(title: title))
        guard let titleView = self.textView(title, in: view) else {
            return XCTFail("no title view")
        }
        let naturalWidth = ceil((title as NSString).size(withAttributes: [.font: Font.regular(16.0)]).width)
        XCTAssertGreaterThanOrEqual(titleView.bounds.width, naturalWidth - 0.5)
    }

    func test_aLongSliderTitleStaysClearOfTheEndLabels() {
        let title = String(repeating: "W", count: 60)
        let view = self.render(ComponentView<Empty>(), self.thresholdSlider(title: title))
        guard let titleView = self.textView(title, in: view), let offView = self.textView("Off", in: view), let onView = self.textView("On", in: view) else {
            return XCTFail("missing texts")
        }
        XCTAssertGreaterThanOrEqual(titleView.frame.minX, offView.frame.maxX + 8.0 - 0.5)
        XCTAssertLessThanOrEqual(titleView.frame.maxX, onView.frame.minX - 8.0 + 0.5)
    }

    func test_aDisabledSliderTurnsItsSliderOff() {
        let host = ComponentView<Empty>()
        let view = self.render(host, self.thresholdSlider(title: "When Below 15%", isEnabled: false))
        guard let slider = self.subviews(of: UISlider.self, in: view).first else {
            return XCTFail("no slider")
        }
        XCTAssertFalse(slider.isEnabled)

        let _ = self.render(host, self.thresholdSlider(title: "When Below 15%", isEnabled: true))
        XCTAssertTrue(self.subviews(of: UISlider.self, in: view).first === slider)
        XCTAssertTrue(slider.isEnabled)
    }

    /// A dimmed slider takes no touches, and VoiceOver must read it as dimmed too (Auto-Download's data usage while
    /// auto-download is off). SliderComponent writes the trait itself, so UIKit's own reading of a disabled slider does
    /// not count.
    func test_aDisabledSliderReadsAsDimmed() {
        let host = ComponentView<Empty>()
        let view = self.render(host, self.thresholdSlider(title: "When Below 15%", isEnabled: false))
        guard let slider = self.subviews(of: UISlider.self, in: view).first else {
            return XCTFail("no slider")
        }
        XCTAssertTrue(slider.accessibilityTraits.contains(.notEnabled))

        let _ = self.render(host, self.thresholdSlider(title: "When Below 15%", isEnabled: true))
        XCTAssertFalse(slider.accessibilityTraits.contains(.notEnabled))
    }

    /// UIKit gives a `UISlider` its adjustable trait from its accessibility bundle, which loads when an assistive
    /// technology starts. Traits stored on the slider before then replace it for good (VoiceOver turned on with the
    /// screen open found a slider it could not adjust; axe read it as a plain element), so the native slider never has
    /// traits stored on it: its dimmed state is added on each read.
    func test_theNativeSliderNeverStoresItsTraits() {
        let host = ComponentView<Empty>()
        let view = self.render(host, self.thresholdSlider(title: "When Below 15%", isEnabled: true))
        guard let slider = self.subviews(of: UISlider.self, in: view).first else {
            return XCTFail("no slider")
        }
        let sliderClass: AnyClass = type(of: slider)
        let selector = NSSelectorFromString("setAccessibilityTraits:")
        typealias Setter = @convention(c) (AnyObject, Selector, UInt64) -> Void
        let inherited = class_getMethodImplementation(class_getSuperclass(sliderClass), selector)
        var stored: [UInt64] = []
        let recorder: @convention(block) (AnyObject, UInt64) -> Void = { object, traits in
            stored.append(traits)
            if let inherited {
                unsafeBitCast(inherited, to: Setter.self)(object, selector, traits)
            }
        }
        let previous = class_replaceMethod(sliderClass, selector, imp_implementationWithBlock(recorder), "v@:Q")
        defer {
            if let restored = previous ?? inherited {
                class_replaceMethod(sliderClass, selector, restored, "v@:Q")
            }
        }

        let _ = self.render(host, self.thresholdSlider(title: "When Below 15%", isEnabled: false))
        let _ = self.render(host, self.thresholdSlider(title: "When Below 15%", isEnabled: true))
        // A host that turns the slider component's touches off (ItemList's disabled slider rows).
        slider.superview?.isUserInteractionEnabled = false
        slider.superview?.isUserInteractionEnabled = true
        XCTAssertEqual(stored, [])
    }

    func test_sliderComponentEqualitySeesIsEnabled() {
        XCTAssertNotEqual(self.thresholdSlider(title: "T", isEnabled: true), self.thresholdSlider(title: "T", isEnabled: false))
        XCTAssertEqual(self.thresholdSlider(title: "T", isEnabled: false), self.thresholdSlider(title: "T", isEnabled: false))
    }

    // MARK: - The row kind

    private func component(_ slider: FormSlider) -> ListItemSliderSelectorComponent {
        return formRowComponent(.slider(slider), theme: self.theme, fontSize: .regular, event: { _ in }).wrapped as! ListItemSliderSelectorComponent
    }

    func test_aSliderRowIsTheSliderComponent() {
        let stops = self.component(FormSlider(content: .stops(labels: ["Low", "Medium", "High"], selectedIndex: 1, markPositions: true), title: nil, isEnabled: false, accessibilityLabel: "Data Usage", updated: { _ in }))
        XCTAssertTrue(stops.preferNative)
        XCTAssertFalse(stops.isEnabled)
        XCTAssertEqual(stops.accessibilityLabel, "Data Usage")
        guard case let .discrete(discrete) = stops.content else {
            return XCTFail("not discrete")
        }
        XCTAssertEqual(discrete.values, ["Low", "Medium", "High"])
        XCTAssertEqual(discrete.selectedIndex, 1)
        XCTAssertTrue(discrete.markPositions)
        XCTAssertNil(discrete.title)

        let continuous = self.component(FormSlider(content: .continuous(position: 0.25, lowerBoundLabel: "512 KB", upperBoundLabel: "1.5 GB"), title: "Up to 1 MB", accessibilityLabel: "Maximum Video Size", updated: { _ in }))
        XCTAssertTrue(continuous.preferNative)
        XCTAssertTrue(continuous.isEnabled)
        XCTAssertEqual(continuous.accessibilityLabel, "Maximum Video Size")
        guard case let .continuous(track) = continuous.content else {
            return XCTFail("not continuous")
        }
        XCTAssertEqual(track.value, 0.25)
        XCTAssertEqual(track.lowerBoundTitle, "512 KB")
        XCTAssertEqual(track.upperBoundTitle, "1.5 GB")
        XCTAssertEqual(track.title, "Up to 1 MB")
    }

    /// Auto-Download's Custom preset without custom categories asks for stop 3 of three (ItemList's picker index).
    func test_aStopPastTheEndShowsTheLastStop() {
        let component = self.component(FormSlider(content: .stops(labels: ["Low", "Medium", "High"], selectedIndex: 3, markPositions: true), title: nil, accessibilityLabel: "Data Usage", updated: { _ in }))
        guard case let .discrete(discrete) = component.content else {
            return XCTFail("not discrete")
        }
        XCTAssertEqual(discrete.selectedIndex, 2)
        let view = self.render(ComponentView<Empty>(), component)
        guard let slider = self.subviews(of: UISlider.self, in: view).first else {
            return XCTFail("no slider")
        }
        // The system slider is the one VoiceOver element: its adjustable trait comes from UIKit's accessibility bundle,
        // which loads only when an assistive technology connects (never in a test process); axe checks it on a simulator.
        XCTAssertEqual(slider.accessibilityLabel, "Data Usage")
        XCTAssertEqual(slider.accessibilityValue, "High")
    }

    /// Auto-Download's data usage gains its Custom stop while the screen is open (a category customised on the screen
    /// above it). The slider must then snap to and show four stops, or a drag snaps to the old three under four labels
    /// and writes a preset the thumb is not on. UIKit draws a native slider's ticks once (a new track configuration
    /// changes where it snaps, not the ticks it shows; Simulator A, iOS 26), so a new stop count takes a new slider, and the same
    /// count keeps it (a drag in progress survives content updates).
    func test_aSliderThatGainsAStopGainsItsTick() {
        let host = ComponentView<Empty>()
        func stops(_ labels: [String], _ index: Int) -> ListItemSliderSelectorComponent {
            return self.component(FormSlider(content: .stops(labels: labels, selectedIndex: index, markPositions: true), title: nil, accessibilityLabel: "Data Usage", updated: { _ in }))
        }
        let first = self.subviews(of: UISlider.self, in: self.render(host, stops(["Low", "Medium", "High"], 2))).first
        let kept = self.subviews(of: UISlider.self, in: self.render(host, stops(["Low", "Medium", "High"], 1))).first
        XCTAssertNotNil(first)
        XCTAssertTrue(kept === first)

        let sliders = self.subviews(of: UISlider.self, in: self.render(host, stops(["Low", "Custom", "Medium", "High"], 3)))
        guard sliders.count == 1, let slider = sliders.first else {
            return XCTFail("\(sliders.count) sliders")
        }
        XCTAssertFalse(slider === first)
        XCTAssertEqual(slider.maximumValue, 3.0)
        XCTAssertEqual(slider.value, 3.0)
        XCTAssertEqual(slider.accessibilityLabel, "Data Usage")
        XCTAssertEqual(slider.frame, first?.frame)
        if #available(iOS 26.0, *) {
            XCTAssertEqual(slider.trackConfiguration?.ticks.count, 4)
        } else {
            XCTFail("the native slider needs iOS 26")
        }
    }

    func test_formSliderEqualityIgnoresItsClosure() {
        func slider(title: String? = "T", isEnabled: Bool = true, index: Int = 1, updated: @escaping (FormSlider.Value) -> Void = { _ in }) -> FormSlider {
            return FormSlider(content: .stops(labels: ["A", "B", "C"], selectedIndex: index, markPositions: true), title: title, isEnabled: isEnabled, accessibilityLabel: "L", updated: updated)
        }
        XCTAssertEqual(slider(updated: { _ in }), slider(updated: { _ in print("other") }))
        XCTAssertNotEqual(slider(title: "T"), slider(title: "U"))
        XCTAssertNotEqual(slider(isEnabled: true), slider(isEnabled: false))
        XCTAssertNotEqual(slider(index: 1), slider(index: 2))
    }
}
