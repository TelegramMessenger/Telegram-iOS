import XCTest
import UIKit
import Display
import TelegramPresentationData
import ProgressNavigationButtonNode
import UIKitRuntimeUtils
@testable import FormScreen

/// The bar's buttons, as `ItemListController` made them: Close and Done as the bar's glass icons (the `___close` and
/// `___done` titles), text in the plain or bold style, the spinner; one item per side kept while its look stays, running
/// the latest content's action.
final class FormBarButtonsTests: XCTestCase {
    /// Fires the item as the bar does (`NavigationBarItemContent`): an item whose target is gone runs nothing.
    private func performAction(of item: UIBarButtonItem) {
        item.performActionOnTarget()
    }

    func test_aCloseButtonIsTheBarsCloseIcon() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        buttons.update(left: FormBarButton(content: .close, style: .regular, action: {}), right: nil, theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        XCTAssertEqual(navigationItem.leftBarButtonItem?.title, "___close")
    }

    func test_aBoldDoneButtonIsTheBarsDoneIcon() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        buttons.update(left: nil, right: FormBarButton(content: .done, style: .bold, action: {}), theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        XCTAssertEqual(navigationItem.rightBarButtonItem?.title, "___done")
        XCTAssertEqual(navigationItem.rightBarButtonItem?.style, .done)
    }

    func test_aTextButtonKeepsItsTitleAndStyle() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        buttons.update(left: nil, right: FormBarButton(content: .text("Test"), style: .regular, action: {}), theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        XCTAssertEqual(navigationItem.rightBarButtonItem?.title, "Test")
        XCTAssertEqual(navigationItem.rightBarButtonItem?.style, .plain)
    }

    func test_anActivityButtonIsASpinner() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        buttons.update(left: nil, right: .activity, theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        XCTAssertTrue(navigationItem.rightBarButtonItem?.customDisplayNode is ProgressNavigationButtonNode)
    }

    /// Content equal in everything but its action keeps the item (no flicker in the bar) and runs the latest action.
    func test_aButtonKeepsItsItemAndRunsTheLatestAction() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        var calls: [String] = []
        buttons.update(left: FormBarButton(content: .close, style: .regular, action: { calls.append("A") }), right: nil, theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        guard let first = navigationItem.leftBarButtonItem else {
            return XCTFail("no item")
        }
        buttons.update(left: FormBarButton(content: .close, style: .regular, action: { calls.append("B") }), right: nil, theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        XCTAssertTrue(navigationItem.leftBarButtonItem === first)
        self.performAction(of: first)
        XCTAssertEqual(calls, ["B"])
    }

    /// An item the bar may still show for a moment (a pop in progress) runs nothing once the content has dropped it.
    func test_aButtonDroppedByTheContentRunsNothing() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        var calls = 0
        buttons.update(left: FormBarButton(content: .close, style: .regular, action: { calls += 1 }), right: nil, theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        guard let kept = navigationItem.leftBarButtonItem else {
            return XCTFail("no item")
        }
        buttons.update(left: nil, right: nil, theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        XCTAssertNil(navigationItem.leftBarButtonItem)
        self.performAction(of: kept)
        XCTAssertEqual(calls, 0)
    }

    /// An item the content replaced with another look (Edit, then Done) may still be on the bar for a moment, mid
    /// transition: a tap on it runs nothing, not the new button's action.
    func test_aReplacedItemRunsNothing() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        var calls: [String] = []
        buttons.update(left: nil, right: FormBarButton(content: .text("Edit"), style: .regular, action: { calls.append("Edit") }), theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        guard let edit = navigationItem.rightBarButtonItem else {
            return XCTFail("no item")
        }
        buttons.update(left: nil, right: FormBarButton(content: .text("Done"), style: .bold, action: { calls.append("Done") }), theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        guard let done = navigationItem.rightBarButtonItem else {
            return XCTFail("no item")
        }
        XCTAssertFalse(done === edit)
        self.performAction(of: edit)
        XCTAssertEqual(calls, [])
        self.performAction(of: done)
        XCTAssertEqual(calls, ["Done"])
    }

    /// The spinner draws in the bar's control colour, so a theme change makes a new one.
    func test_aThemeChangeRebuildsTheSpinner() {
        let buttons = FormBarButtons()
        let navigationItem = UINavigationItem(title: "")
        buttons.update(left: nil, right: .activity, theme: defaultPresentationTheme, navigationItem: navigationItem, animated: false)
        let light = navigationItem.rightBarButtonItem
        buttons.update(left: nil, right: .activity, theme: defaultDarkColorPresentationTheme, navigationItem: navigationItem, animated: false)
        XCTAssertNotNil(navigationItem.rightBarButtonItem)
        XCTAssertFalse(navigationItem.rightBarButtonItem === light)
    }
}
