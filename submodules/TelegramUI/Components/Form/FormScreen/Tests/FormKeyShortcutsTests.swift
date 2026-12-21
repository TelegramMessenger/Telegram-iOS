import XCTest
import UIKit
@testable import Display
@testable import FormScreen

/// A hardware keyboard's Escape, as `ItemListController.keyShortcuts` handled it: the form goes back, unless it is a
/// tab's root. A form pushed from the Settings tab has no other Escape (the tab's root offers none; the chat list's
/// closes what covers it, which is why Escape over the Chats tab worked without this).
final class FormKeyShortcutsTests: XCTestCase {
    func test_escapeGoesBack() {
        var backs = 0
        let shortcuts = formKeyShortcuts(isTabRoot: { false }, back: { backs += 1 })
        XCTAssertEqual(shortcuts, [KeyShortcut(input: UIKeyCommand.inputEscape, modifiers: [])])
        shortcuts.first?.action()
        XCTAssertEqual(backs, 1)
    }

    func test_escapeOnATabsRootDoesNothing() {
        var backs = 0
        let shortcuts = formKeyShortcuts(isTabRoot: { true }, back: { backs += 1 })
        shortcuts.first?.action()
        XCTAssertEqual(backs, 0)
    }
}
