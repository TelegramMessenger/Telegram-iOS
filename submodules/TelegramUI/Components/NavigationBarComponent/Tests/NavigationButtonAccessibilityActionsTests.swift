import XCTest
import UIKit
import Display
import ComponentFlow
@testable import NavigationBarComponent

private final class FixedContentComponent: Component {
    typealias EnvironmentType = NavigationButtonEnvironment

    static func ==(lhs: FixedContentComponent, rhs: FixedContentComponent) -> Bool {
        return true
    }

    final class View: UIView {
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<NavigationButtonEnvironment>, transition: ComponentTransition) -> CGSize {
        return CGSize(width: 44.0, height: availableSize.height)
    }
}

/// A button's VoiceOver actions beside its tap (`Button.accessibilityActions`): News's Compact / Expanded switch carries
/// the tab bar item's long-press menu (Reload Feed, Mark All as Read), which VoiceOver cannot long-press. They are the
/// focused element's custom actions, in the row and in iPhone Duo's side column alike.
final class NavigationButtonAccessibilityActionsTests: XCTestCase {
    private func makeBar(buttons: [NavigationBarComponent.Button], sideColumnLength: CGFloat?) -> NavigationBarComponent.View {
        let bar = ComponentView<Empty>()
        let size = bar.update(
            transition: .immediate,
            component: AnyComponent(NavigationBarComponent(
                theme: NavigationBarTheme(overallDarkAppearance: false, buttonColor: .black, disabledButtonColor: .gray, primaryTextColor: .black, badgeBackgroundColor: .red, badgeTextColor: .white, accentButtonColor: .blue, accentDisabledButtonColor: .gray, accentForegroundColor: .white),
                strings: NavigationBarStrings(back: "Back", close: "Close", more: "More"),
                leftInset: 16.0,
                rightInset: 16.0,
                trailingButtonsInset: 0.0,
                primaryContent: NavigationBarComponent.Content(title: .text(""), back: nil, leftButton: nil, rightButtons: buttons, backPressed: {}),
                secondaryContent: nil,
                secondaryTransition: 0.0,
                sideColumnLength: sideColumnLength,
                openSideColumnOverflow: nil
            )),
            environment: {},
            containerSize: CGSize(width: 390.0, height: 44.0)
        )
        let view = bar.view as! NavigationBarComponent.View
        view.frame = CGRect(origin: CGPoint(), size: size)
        return view
    }

    private func switchButton(performed: @escaping (String) -> Void) -> NavigationBarComponent.Button {
        return NavigationBarComponent.Button(id: "switch", content: .custom(AnyComponent(FixedContentComponent())), action: { _ in }, accessibilityLabel: "Expand", accessibilityActions: [
            NavigationBarComponent.Button.AccessibilityAction(name: "Reload Feed", perform: {
                performed("reload")
            }),
            NavigationBarComponent.Button.AccessibilityAction(name: "Mark All as Read", perform: {
                performed("read")
            })
        ])
    }

    func test_actions_areTheFocusedButtonsCustomActions() {
        var performed: [String] = []
        let view = self.makeBar(buttons: [self.switchButton(performed: { performed.append($0) })], sideColumnLength: nil)
        guard let element = view.trailingAccessibilityElements.first else {
            XCTFail("no button element")
            return
        }
        XCTAssertEqual(element.accessibilityLabel, "Expand")
        let actions = element.accessibilityCustomActions ?? []
        XCTAssertEqual(actions.map(\.name), ["Reload Feed", "Mark All as Read"])
        for action in actions {
            XCTAssertTrue(action.actionHandler?(action) ?? false)
        }
        XCTAssertEqual(performed, ["reload", "read"])
    }

    func test_actions_reachTheSideColumnsButton() {
        var performed: [String] = []
        let view = self.makeBar(buttons: [self.switchButton(performed: { performed.append($0) })], sideColumnLength: 400.0)
        guard let element = view.rightButtonViews["switch"] else {
            XCTFail("no button view")
            return
        }
        XCTAssertTrue(element.isDescendant(of: view.sideColumnView), "the button is in the column")
        XCTAssertEqual((element.accessibilityCustomActions ?? []).map(\.name), ["Reload Feed", "Mark All as Read"])
    }

    func test_aButtonWithoutActions_hasNone() {
        let plain = NavigationBarComponent.Button(id: "plain", content: .custom(AnyComponent(FixedContentComponent())), action: { _ in }, accessibilityLabel: "Search")
        let view = self.makeBar(buttons: [plain], sideColumnLength: nil)
        XCTAssertTrue(view.trailingAccessibilityElements.first?.accessibilityCustomActions?.isEmpty ?? true)
    }

    // The overflow copy keeps them, and buttons that differ only in their actions' names are not equal.
    func test_overflowKeepsTheActions_andNamesAreCompared() {
        let button = self.switchButton(performed: { _ in })
        XCTAssertEqual(button.withOverflow(nil).accessibilityActions.map(\.name), ["Reload Feed", "Mark All as Read"])
        let renamed = NavigationBarComponent.Button(id: "switch", content: .custom(AnyComponent(FixedContentComponent())), action: { _ in }, accessibilityLabel: "Expand", accessibilityActions: [
            NavigationBarComponent.Button.AccessibilityAction(name: "Reload", perform: {})
        ])
        XCTAssertNotEqual(button, renamed)
        XCTAssertEqual(button, self.switchButton(performed: { _ in }))
    }
}
