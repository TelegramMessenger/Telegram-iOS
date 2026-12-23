import Foundation
import UIKit
import AccountContext
import ChatListUI
import ChatPresentationInterfaceState
import ChatTextInputPanelNode
import ContextUI
import Display
import TelegramCore
import TelegramPresentationData

extension ChatControllerImpl {
    func supportChatKeyShortcuts(strings: PresentationStrings) -> [KeyShortcut] {
        guard let supportContext = self.context.supportContext else {
            return []
        }
        var supportShortcuts: [KeyShortcut] = []
        let inputIsFocused = self.chatDisplayNode.isInputViewFocused
        for action in self.supportShortcutActions {
            var combos = supportContext.shortcutCombos(action)
            if inputIsFocused {
                combos = combos.filter { !supportKeyComboIsFormatKey($0) }
            }
            let isListWalk = action == .previousChat || action == .nextChat
            supportShortcuts.append(contentsOf: supportKeyShortcuts(combos: combos, title: (isListWalk || action == .closeChat) ? nil : supportShortcutTitle(action, strings: strings), wantsPriorityOverText: isListWalk, perform: { [weak self] in
                self?.supportPerformShortcut(action)
            }))
        }
        if let panel = self.chatDisplayNode.supportTemplatesPanel, panel.isSlashMode {
            for (input, delta) in [(UIKeyCommand.inputUpArrow, -1), (UIKeyCommand.inputDownArrow, 1)] where panel.canMoveSelection(delta) {
                supportShortcuts.append(KeyShortcut(input: input, wantsPriorityOverText: true, action: { [weak panel] in
                    panel?.moveSelection(delta)
                }))
            }
        }
        return supportShortcuts
    }
}

extension ChatControllerImpl: UnclaimedKeyPressResponder {
    public func handleUnclaimedKeyPress(_ key: UIKey) -> Bool {
        guard self.context.supportContext != nil, let navigationController = self.navigationController as? NavigationController, let textInputPanelNode = self.chatDisplayNode.textInputPanelNode, self.chatDisplayNode.inputPanelNode === textInputPanelNode else {
            return false
        }
        let interfaceState = self.presentationInterfaceState.interfaceState
        guard let text = supportTypedText(key, appending: interfaceState.effectiveInputState.inputText.length != 0) else {
            return false
        }
        guard isTopmostChatController(self), self.attachmentController == nil, interfaceState.selectionState == nil, navigationController.viewControllers.last === self, !navigationController.displayNode.accessibilityElementsHidden, !self.displayNode.accessibilityElementsHidden, !navigationController.globalOverlayControllers.contains(where: { $0 is ContextController }) else {
            return false
        }
        textInputPanelNode.ensureFocused()
        textInputPanelNode.supportInsertTemplateValue(text, replacing: nil)
        return true
    }
}
