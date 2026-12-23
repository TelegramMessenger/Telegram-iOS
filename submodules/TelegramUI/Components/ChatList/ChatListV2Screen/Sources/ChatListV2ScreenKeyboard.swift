import Foundation
import UIKit
import Display
import AccountContext
import ChatListUI
import ChatListV2Model

// The hardware keyboard's shortcuts, copied from `ChatListControllerImpl.keyShortcuts` (CLC:4784-4866): the chat above or
// below the open one (Alt+↑/↓), the nearest unread one (Alt+Shift+↑/↓), a new message (Cmd+N), the passcode lock (Cmd+L),
// search (Tab), Escape (`v2EscapePressed`), a folder (Cmd+1…9), Saved Messages (Cmd+0) and the n-th chat from the top
// (Cmd+Alt+1…9); a support account's configurable ones (`supportListKeyShortcuts`).
extension ChatListV2Screen {
    func v2KeyShortcuts() -> [KeyShortcut] {
        let strings = self.presentationData.strings

        let toggleSearch: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            if !self.isSearchActive {
                self.activateSearch(query: nil)
            } else {
                self.deactivateSearch(animated: true)
            }
        }

        let findAction: () -> Void = { [weak self] in
            guard let self else {
                return
            }
            if self.context.supportContext != nil, self.parent is TabBarController {
                self.supportToggleTabBarSearch()
            } else {
                toggleSearch()
            }
        }

        let selectChat: (ChatListSelectionOption) -> Void = { [weak self] option in
            self?.componentView?.keyboardPage?.selectChat(option)
        }

        let inputShortcuts: [KeyShortcut] = [
            KeyShortcut(title: strings.KeyCommand_JumpToPreviousChat, input: UIKeyCommand.inputUpArrow, modifiers: [.alternate], action: { [weak self] in
                if self?.supportSelectSearchResult(downward: false) != true {
                    selectChat(.previous(unread: false))
                }
            }),
            KeyShortcut(title: strings.KeyCommand_JumpToNextChat, input: UIKeyCommand.inputDownArrow, modifiers: [.alternate], action: { [weak self] in
                if self?.supportSelectSearchResult(downward: true) != true {
                    selectChat(.next(unread: false))
                }
            }),
            KeyShortcut(title: strings.KeyCommand_JumpToPreviousUnreadChat, input: UIKeyCommand.inputUpArrow, modifiers: [.alternate, .shift], action: {
                selectChat(.previous(unread: true))
            }),
            KeyShortcut(title: strings.KeyCommand_JumpToNextUnreadChat, input: UIKeyCommand.inputDownArrow, modifiers: [.alternate, .shift], action: {
                selectChat(.next(unread: true))
            }),
            KeyShortcut(title: strings.KeyCommand_NewMessage, input: "N", modifiers: [.command], action: { [weak self] in
                self?.composePressed()
            }),
            KeyShortcut(title: strings.KeyCommand_LockWithPasscode, input: "L", modifiers: [.command], action: { [weak self] in
                self?.context.sharedContext.appLockContext.lock()
            }),
            KeyShortcut(title: strings.KeyCommand_Find, input: "\t", modifiers: [], action: findAction),
            KeyShortcut(input: UIKeyCommand.inputEscape, modifiers: [], action: { [weak self] in
                self?.v2EscapePressed(toggleSearch: toggleSearch)
            })
        ]

        let openTab: (Int) -> Void = { [weak self] index in
            guard let self else {
                return
            }
            let order = self.shared.folders?.order ?? [.all]
            if index > order.count - 1 {
                return
            }
            switch order[index] {
            case .all:
                self.selectTab(id: .all)
            case let .filter(id):
                self.selectTab(id: .filter(id))
            }
        }

        let openChat: (Int) -> Void = { [weak self] index in
            guard let self else {
                return
            }
            if index == 0 {
                selectChat(.peerId(self.context.account.peerId))
            } else {
                selectChat(.index(index - 1))
            }
        }

        let folderShortcuts: [KeyShortcut] = (0 ... 9).map { index in
            return KeyShortcut(input: "\(index)", modifiers: [.command], action: {
                if index == 0 {
                    openChat(0)
                } else {
                    openTab(index - 1)
                }
            })
        }

        let chatShortcuts: [KeyShortcut] = (0 ... 9).map { index in
            return KeyShortcut(input: "\(index)", modifiers: [.command, .alternate], action: {
                openChat(index)
            })
        }

        return inputShortcuts + folderShortcuts + chatShortcuts + self.supportListKeyShortcuts()
    }

    /// Escape, when no screen in front registered its own: the screen on top closes, as on the old screen
    /// (`ChatListControllerImpl.escapePressed`; both resolve it in `chatListEscapeResolution`). A screen over the list
    /// closes through its Back, then an open search, then the screen beside the list (a split view's details column);
    /// then a forum open in place closes, or a pushed list (the Archive, a forum's topics, Saved Messages' chats) goes
    /// back; only the root list with nothing open opens its search. A list in no navigation stack only toggles search.
    func v2EscapePressed(toggleSearch: () -> Void) {
        guard let resolution = chatListEscapeResolution(list: self, isSearchActive: self.isSearchActive, hasInlineList: self.inlineData != nil) else {
            toggleSearch()
            return
        }
        switch resolution.action {
        case .closeScreen:
            if let controller = resolution.target {
                chatListCloseFromEscape(controller, navigationController: resolution.navigationController)
            }
        case .deactivateSearch:
            self.deactivateSearch(animated: true)
        case .leave:
            if self.inlineData != nil {
                // A forum opened in place in the list, closed as its Back does (the header's secondary back).
                self.setInlineChatList(location: nil, animated: true)
            } else {
                // The list itself leaves, as on the old screen (`navigationBackPressed`): in a split view a list in the
                // details column can have master-column screens above it, which a pop would take instead.
                self.dismiss()
            }
        case .activateSearch:
            self.activateSearch(query: nil)
        case .none:
            break
        }
    }
}
