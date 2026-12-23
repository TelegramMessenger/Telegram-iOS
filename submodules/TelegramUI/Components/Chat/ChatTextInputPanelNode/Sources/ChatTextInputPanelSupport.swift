import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import AccountContext
import ChatInputTextNode
import ChatPresentationInterfaceState
import ChatRichTextEditorComposer
import ChatTextInputActionButtonsNode

extension ChatTextInputPanelNode {
    public func supportSetReturnKeyType(_ returnKeyType: UIReturnKeyType) {
        guard let richTextInputNode = self.richTextInputNode, richTextInputNode.returnKeyType != returnKeyType else {
            return
        }
        richTextInputNode.returnKeyType = returnKeyType
        if richTextInputNode.isInputFirstResponder {
            richTextInputNode.reloadInputViews()
        }
    }

    public func supportSendIfPossible() {
        if self.sendActionButtons.sendButton.supernode != nil && !self.sendActionButtons.sendButton.isHidden && !self.sendActionButtons.sendContainerNode.alpha.isZero {
            self.sendButtonPressed()
        }
    }

    public var supportComposerTextAndSelection: (text: String, selection: NSRange)? {
        guard let richTextInputNode = self.richTextInputNode else {
            return nil
        }
        return (richTextInputNode.currentInputContent().content.plainText, richTextInputNode.selectedRange)
    }

    public func supportInsertTemplateValue(_ value: String, replacing range: NSRange?) {
        if value.isEmpty {
            // The engine editor's insert ignores empty text, which would leave the key in place.
            if let range, let richTextInputNode = self.richTextInputNode {
                richTextInputNode.selectedRange = range
                richTextInputNode.deleteBackward()
            }
            return
        }
        let text = NSAttributedString(string: value)
        if let richTextInputNode = self.richTextInputNode {
            if let range {
                richTextInputNode.selectedRange = range
            }
            let contentBefore = richTextInputNode.currentInputContent().content
            if richTextInputNode.insertTextOnUsersBehalf(text), richTextInputNode.currentInputContent().content != contentBefore {
                return
            }
        }
        let apply: () -> Void = {
            self.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                return (supportTemplateInputState(current, inserting: text, replacing: range), inputMode)
            }
        }
        if let textView = self.richTextInputNode?.inputView as? ChatInputTextView {
            textView.performUndoableTextChange(apply)
        } else {
            apply()
        }
    }
}
