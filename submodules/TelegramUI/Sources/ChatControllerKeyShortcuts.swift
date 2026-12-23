import Foundation
import TelegramPresentationData
import AccountContext
import ChatInterfaceState
import TelegramCore
import SwiftSignalKit
import TextFormat
import UndoUI
import PresentationDataUtils
import UIKit
import Display
import ChatPresentationInterfaceState
import ChatControllerInteraction
import ChatTextInputPanelNode
import ChatListUI
import ContextUI

extension ChatControllerImpl {
    /// Whether the reply shortcuts may make `message` the reply: not an EphemeralLocal message whose bot is unknown,
    /// as a reply to it cannot be sent (`ephemeralReplyBotPeerId`).
    private func canReplyByShortcut(to message: EngineMessage) -> Bool {
        if message.id.namespace == Namespaces.Message.EphemeralLocal {
            return ephemeralReplyBotPeerId(message._asMessage(), accountPeerId: self.context.account.peerId) != nil
        }
        return true
    }

    private func replyableMessageInCurrentHistoryView(before messageId: EngineMessage.Id) -> EngineMessage? {
        var message = self.chatDisplayNode.historyNode.messageInCurrentHistoryView(before: messageId)
        while let current = message, !self.canReplyByShortcut(to: current) {
            message = self.chatDisplayNode.historyNode.messageInCurrentHistoryView(before: current.id)
        }
        return message
    }

    private func replyableMessageInCurrentHistoryView(after messageId: EngineMessage.Id) -> EngineMessage? {
        var message = self.chatDisplayNode.historyNode.messageInCurrentHistoryView(after: messageId)
        while let current = message, !self.canReplyByShortcut(to: current) {
            message = self.chatDisplayNode.historyNode.messageInCurrentHistoryView(after: current.id)
        }
        return message
    }

    var keyShortcutsInternal: [KeyShortcut] {
        if !isTopmostChatController(self) {
            return []
        }
        if self.attachmentController != nil {
            return []
        }
        
        let strings = self.presentationData.strings
        
        var inputShortcuts: [KeyShortcut] = []
        if self.chatDisplayNode.isInputViewFocused {
            // The format shortcuts ask the panel first: on the native rich-text engine they run the
            // editor's own command (`performNativeFormatShortcut`), which keeps the document's blocks
            // and records one undo step; on the legacy text view the panel applies the input-state
            // transform as one undoable step (`performLegacyFormatShortcut`), the Format menu's rule.
            // The bare input-state path below is only for a panel that is neither.
            inputShortcuts = [
                KeyShortcut(input: "B", modifiers: [.command], action: { [weak self] in
                    if let strongSelf = self {
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performNativeFormatShortcut(.bold) == true {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performLegacyFormatShortcut({ current in chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.bold, value: nil) }) == true {
                            return
                        }
                        strongSelf.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                            return (chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.bold, value: nil), inputMode)
                        }
                    }
                }),
                KeyShortcut(input: "I", modifiers: [.command], action: { [weak self] in
                    if let strongSelf = self {
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performNativeFormatShortcut(.italic) == true {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performLegacyFormatShortcut({ current in chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.italic, value: nil) }) == true {
                            return
                        }
                        strongSelf.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                            return (chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.italic, value: nil), inputMode)
                        }
                    }
                }),
                KeyShortcut(input: "M", modifiers: [.shift, .command], action: { [weak self] in
                    if let strongSelf = self {
                        if strongSelf.supportPerformsShortcut(insteadOfFormatKey: "M") {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performNativeFormatShortcut(.monospace) == true {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performLegacyFormatShortcut({ current in chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.monospace, value: nil) }) == true {
                            return
                        }
                        strongSelf.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                            return (chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.monospace, value: nil), inputMode)
                        }
                    }
                }),
                KeyShortcut(input: "U", modifiers: [.command], action: { [weak self] in
                    if let strongSelf = self {
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performNativeFormatShortcut(.underline) == true {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performLegacyFormatShortcut({ current in chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.underline, value: nil) }) == true {
                            return
                        }
                        strongSelf.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                            return (chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.underline, value: nil), inputMode)
                        }
                    }
                }),
                KeyShortcut(input: "X", modifiers: [.command, .shift], action: { [weak self] in
                    if let strongSelf = self {
                        if strongSelf.supportPerformsShortcut(insteadOfFormatKey: "X") {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performNativeFormatShortcut(.strikethrough) == true {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performLegacyFormatShortcut({ current in chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.strikethrough, value: nil) }) == true {
                            return
                        }
                        strongSelf.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                            return (chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.strikethrough, value: nil), inputMode)
                        }
                    }
                }),
                KeyShortcut(input: "P", modifiers: [.command, .shift], action: { [weak self] in
                    if let strongSelf = self {
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performNativeFormatShortcut(.spoiler) == true {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performLegacyFormatShortcut({ current in chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.spoiler, value: nil) }) == true {
                            return
                        }
                        strongSelf.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                            return (chatTextInputAddFormattingAttribute(current, attribute: ChatTextInputAttributes.spoiler, value: nil), inputMode)
                        }
                    }
                }),
                KeyShortcut(input: "K", modifiers: [.command], action: { [weak self] in
                    if let strongSelf = self {
                        strongSelf.interfaceInteraction?.openLinkEditing()
                    }
                }),
                KeyShortcut(input: "N", modifiers: [.shift, .command], action: { [weak self] in
                    if let strongSelf = self {
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performNativeFormatShortcut(.clearFormatting) == true {
                            return
                        }
                        if strongSelf.chatDisplayNode.textInputPanelNode?.performLegacyFormatShortcut({ current in chatTextInputClearFormattingAttributes(current) }) == true {
                            return
                        }
                        strongSelf.interfaceInteraction?.updateTextInputStateAndMode { current, inputMode in
                            return (chatTextInputClearFormattingAttributes(current), inputMode)
                        }
                    }
                })
            ]
            
            if self.context.sharedContext.currentChatSettings.with({ $0 }).sendWithCmdEnter {
                inputShortcuts.append(
                    KeyShortcut(title: strings.KeyCommand_SendMessage, input: "\r", modifiers: [.command], action: {})
                )
            } else {
                inputShortcuts.append(
                    KeyShortcut(title: strings.KeyCommand_SendMessage, input: "\r", action: {})
                )
            }
            if self.supportTemplatesAreAvailable {
                inputShortcuts.append(
                    KeyShortcut(input: "\t", action: { [weak self] in
                        self?.supportTemplatesHardwareTab()
                    })
                )
            }
        } else if UIResponder.currentFirst() == nil {
            inputShortcuts = [
                KeyShortcut(title: strings.KeyCommand_FocusOnInputField, input: "\r", action: { [weak self] in
                    if let strongSelf = self {
                        strongSelf.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                            return state.updatedInterfaceState { interfaceState in
                                return interfaceState.withUpdatedEffectiveInputState(interfaceState.effectiveInputState)
                                }.updatedInputMode({ _ in .text })
                            })
                    }
                }),
                KeyShortcut(input: "/", modifiers: [], action: { [weak self] in
                    if let strongSelf = self {
                        strongSelf.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                            if state.interfaceState.effectiveInputState.isEmpty {
                                return state.updatedInterfaceState { interfaceState in
                                    let effectiveInputState = ChatTextInputState(inputText: NSAttributedString(string: "/"))
                                    return interfaceState.withUpdatedEffectiveInputState(effectiveInputState)
                                }.updatedInputMode({ _ in .text })
                            } else {
                                return state
                            }
                        })
                    }
                }),
                KeyShortcut(input: "2", modifiers: [.shift], action: { [weak self] in
                    if let strongSelf = self {
                        strongSelf.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                            if state.interfaceState.effectiveInputState.isEmpty {
                                return state.updatedInterfaceState { interfaceState in
                                    let effectiveInputState = ChatTextInputState(inputText: NSAttributedString(string: "@"))
                                    return interfaceState.withUpdatedEffectiveInputState(effectiveInputState)
                                }.updatedInputMode({ _ in .text })
                            } else {
                                return state
                            }
                        })
                    }
                }),
                KeyShortcut(input: "3", modifiers: [.shift], action: { [weak self] in
                    if let strongSelf = self {
                        strongSelf.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                            if state.interfaceState.effectiveInputState.isEmpty {
                                return state.updatedInterfaceState { interfaceState in
                                    let effectiveInputState = ChatTextInputState(inputText: NSAttributedString(string: "#"))
                                    return interfaceState.withUpdatedEffectiveInputState(effectiveInputState)
                                }.updatedInputMode({ _ in .text })
                            } else {
                                return state
                            }
                        })
                    }
                })
            ]
        } else {
            inputShortcuts = []
        }
        
        inputShortcuts.append(
            KeyShortcut(
                input: "W",
                modifiers: [.command],
                action: { [weak self] in
                    self?.dismiss(animated: true, completion: nil)
                }
            )
        )
        
        if canReplyInChat(self.presentationInterfaceState, accountPeerId: self.context.account.peerId) {
            inputShortcuts.append(
                KeyShortcut(
                    input: UIKeyCommand.inputUpArrow,
                    modifiers: [.alternate, .command],
                    action: { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        
                        if let replyMessageSubject = strongSelf.presentationInterfaceState.interfaceState.replyMessageSubject {
                            if let message = strongSelf.replyableMessageInCurrentHistoryView(before: replyMessageSubject.messageId) {
                                strongSelf.updateChatPresentationInterfaceState(interactive: true, { state in
                                    var updatedState = state.updatedInterfaceState({ state in
                                        return state.withUpdatedReplyMessageSubject(ChatInterfaceState.ReplyMessageSubject(
                                            messageId: message.id,
                                            quote: nil,
                                            innerSubject: nil
                                        ))
                                    })
                                    if updatedState.inputMode == .none {
                                        updatedState = updatedState.updatedInputMode({ _ in .text })
                                    }
                                    return updatedState
                                })
                                
                                strongSelf.navigateToMessage(messageLocation: .id(message.id, NavigateToMessageParams(timestamp: nil, quote: nil)), animated: true)
                            }
                        } else {
                            strongSelf.scrollToEndOfHistory()
                            Queue.mainQueue().after(0.1, {
                                let lastMessage = strongSelf.chatDisplayNode.historyNode.latestMessageInCurrentHistoryView().flatMap { message in
                                    return strongSelf.canReplyByShortcut(to: message) ? message : strongSelf.replyableMessageInCurrentHistoryView(before: message.id)
                                }
                                strongSelf.updateChatPresentationInterfaceState(interactive: true, { state in
                                    var updatedState = state.updatedInterfaceState({ state in
                                        return state.withUpdatedReplyMessageSubject((lastMessage?.id).flatMap { id in
                                            return ChatInterfaceState.ReplyMessageSubject(
                                                messageId: id,
                                                quote: nil,
                                                innerSubject: nil
                                            )
                                        })
                                    })
                                    if updatedState.inputMode == .none {
                                        updatedState = updatedState.updatedInputMode({ _ in .text })
                                    }
                                    return updatedState
                                })
                                
                                if let lastMessage = lastMessage {
                                    strongSelf.navigateToMessage(messageLocation: .id(lastMessage.id, NavigateToMessageParams(timestamp: nil, quote: nil)), animated: true)
                                }
                            })
                        }
                    }
                )
            )
            
            inputShortcuts.append(
                KeyShortcut(
                    input: UIKeyCommand.inputDownArrow,
                    modifiers: [.alternate, .command],
                    action: { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                     
                        if let replyMessageSubject = strongSelf.presentationInterfaceState.interfaceState.replyMessageSubject {
                            let lastMessage = strongSelf.chatDisplayNode.historyNode.latestMessageInCurrentHistoryView()
                            var updatedReplyMessageSubject: ChatInterfaceState.ReplyMessageSubject?
                            if replyMessageSubject.messageId == lastMessage?.id {
                                updatedReplyMessageSubject = nil
                            } else if let message = strongSelf.replyableMessageInCurrentHistoryView(after: replyMessageSubject.messageId) {
                                updatedReplyMessageSubject = ChatInterfaceState.ReplyMessageSubject(messageId: message.id, quote: nil, innerSubject: nil)
                            }
                            
                            strongSelf.updateChatPresentationInterfaceState(interactive: true, { state in
                                var updatedState = state.updatedInterfaceState({ state in
                                    return state.withUpdatedReplyMessageSubject(updatedReplyMessageSubject)
                                })
                                if updatedState.inputMode == .none {
                                    updatedState = updatedState.updatedInputMode({ _ in .text })
                                } else if updatedReplyMessageSubject == nil {
                                    updatedState = updatedState.updatedInputMode({ _ in .none })
                                }
                                return updatedState
                            })
                            
                            if let updatedReplyMessageSubject {
                                strongSelf.navigateToMessage(messageLocation: .id(updatedReplyMessageSubject.messageId, NavigateToMessageParams(timestamp: nil, quote: nil)), animated: true)
                            }
                        }
                    }
                )
            )
        }
        
        var canEdit = false
        if self.presentationInterfaceState.interfaceState.effectiveInputState.isEmpty && self.presentationInterfaceState.interfaceState.editMessage == nil {
            canEdit = true
        }
                
        if canEdit, let message = self.chatDisplayNode.historyNode.firstMessageForEditInCurrentHistoryView() {
            inputShortcuts.append(KeyShortcut(input: UIKeyCommand.inputUpArrow, action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.interfaceInteraction?.setupEditMessage(message.id, { _ in })
                }
            }))
        }
        
        let otherShortcuts: [KeyShortcut] = [
            KeyShortcut(title: strings.KeyCommand_ChatInfo, input: "I", modifiers: [.command, .control], action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.interfaceInteraction?.openPeerInfo()
                }
            }),
            KeyShortcut(input: "/", modifiers: [.command], action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.updateChatPresentationInterfaceState(animated: true, interactive: true, { state in
                        return state.updatedInterfaceState { interfaceState in
                            return interfaceState.withUpdatedEffectiveInputState(interfaceState.effectiveInputState)
                        }.updatedInputMode({ _ in ChatInputMode.media(mode: .other, expanded: nil, focused: false) })
                    })
                }
            }),
            KeyShortcut(title: strings.KeyCommand_SearchInChat, input: "F", modifiers: [.command], action: { [weak self] in
                if let strongSelf = self {
                    strongSelf.beginMessageSearch("")
                }
            })
        ]
        
        var supportShortcuts: [KeyShortcut] = []
        if let supportContext = self.context.supportContext {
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
        }

        return inputShortcuts + otherShortcuts + supportShortcuts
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
