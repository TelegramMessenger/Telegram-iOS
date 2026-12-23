import Foundation

public enum ContactsNavigationButton: Equatable {
    case done
    case sort
    case add
}

/// The Contacts screen's navigation bar buttons; `right[0]` is the rightmost. Sorting waits for the list's first
/// contact (`hasContacts` is nil until the list has its contents, which keeps the button meanwhile).
public func contactsNavigationButtons(mode: ContactsControllerMode, isSelecting: Bool, hasContacts: Bool?) -> (left: ContactsNavigationButton?, right: [ContactsNavigationButton]) {
    if isSelecting {
        return (.done, [])
    }
    let displaysSort = hasContacts ?? true
    switch mode {
    case .navigation:
        return (nil, displaysSort ? [.sort, .add] : [.add])
    case .tab:
        return (displaysSort ? .sort : nil, [.add])
    }
}
