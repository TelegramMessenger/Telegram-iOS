import Foundation
import UIKit
import Display
import AccountContext
import ChatListUI
import ChatListV2Model

// The hardware keyboard's shortcuts, copied from `ChatListControllerImpl.keyShortcuts` (CLC:4784-4866): the chat above or
// below the open one (Alt+↑/↓), the nearest unread one (Alt+Shift+↑/↓), a new message (Cmd+N), the passcode lock (Cmd+L),
// search (Tab, Esc), a folder (Cmd+1…9), Saved Messages (Cmd+0) and the n-th chat from the top (Cmd+Alt+1…9).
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

        let selectChat: (ChatListSelectionOption) -> Void = { [weak self] option in
            self?.componentView?.keyboardPage?.selectChat(option)
        }

        let inputShortcuts: [KeyShortcut] = [
            KeyShortcut(title: strings.KeyCommand_JumpToPreviousChat, input: UIKeyCommand.inputUpArrow, modifiers: [.alternate], action: {
                selectChat(.previous(unread: false))
            }),
            KeyShortcut(title: strings.KeyCommand_JumpToNextChat, input: UIKeyCommand.inputDownArrow, modifiers: [.alternate], action: {
                selectChat(.next(unread: false))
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
            KeyShortcut(title: strings.KeyCommand_Find, input: "\t", modifiers: [], action: toggleSearch),
            KeyShortcut(input: UIKeyCommand.inputEscape, modifiers: [], action: toggleSearch)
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

        return inputShortcuts + folderShortcuts + chatShortcuts
    }
}
