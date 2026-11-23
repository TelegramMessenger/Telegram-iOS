import XCTest
import ContactListUI

/// The Contacts screen offered "Sort by Name" / "Sort by Last Seen" with no contacts in the list (#285): there is
/// nothing to sort, so the button waits for the first contact. The list's other rows ("Invite Friends", the
/// permission rows) are not contacts.
final class ContactsNavigationButtonsTests: XCTestCase {
    func test_tab_withContacts_sortsOnTheLeft() {
        let buttons = contactsNavigationButtons(mode: .tab, isSelecting: false, hasContacts: true)
        XCTAssertEqual(buttons.left, .sort)
        XCTAssertEqual(buttons.right, [.add])
    }

    func test_tab_withoutContacts_hasNoSort() {
        let buttons = contactsNavigationButtons(mode: .tab, isSelecting: false, hasContacts: false)
        XCTAssertNil(buttons.left)
        XCTAssertEqual(buttons.right, [.add])
    }

    func test_navigation_withContacts_sortsBesideAdd() {
        let buttons = contactsNavigationButtons(mode: .navigation, isSelecting: false, hasContacts: true)
        XCTAssertNil(buttons.left)
        XCTAssertEqual(buttons.right, [.sort, .add])
    }

    func test_navigation_withoutContacts_hasNoSort() {
        let buttons = contactsNavigationButtons(mode: .navigation, isSelecting: false, hasContacts: false)
        XCTAssertNil(buttons.left)
        XCTAssertEqual(buttons.right, [.add])
    }

    /// Before the list's first contents the button stays as it was, so an account with contacts sees no change.
    func test_contactsNotYetKnown_keepsSort() {
        XCTAssertEqual(contactsNavigationButtons(mode: .tab, isSelecting: false, hasContacts: nil).left, .sort)
        XCTAssertEqual(contactsNavigationButtons(mode: .navigation, isSelecting: false, hasContacts: nil).right, [.sort, .add])
    }

    func test_selecting_showsOnlyDone() {
        for mode in [ContactsControllerMode.tab, .navigation] {
            let buttons = contactsNavigationButtons(mode: mode, isSelecting: true, hasContacts: true)
            XCTAssertEqual(buttons.left, .done)
            XCTAssertEqual(buttons.right, [])
        }
    }
}
