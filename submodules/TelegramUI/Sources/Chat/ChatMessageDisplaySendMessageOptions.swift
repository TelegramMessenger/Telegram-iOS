import Foundation
import UIKit
import AsyncDisplayKit
import ContextUI
import Display
import SwiftSignalKit
import TelegramCore
import TelegramNotices
import ChatSendMessageActionUI
import AccountContext
import TopMessageReactions
import ReactionSelectionNode
import ChatControllerInteraction
import ChatSendAudioMessageContextPreview
import TelegramUIPreferences
import ChatTextInputPanelNode
import DualVideoMessageCamera

extension ChatSendMessageEffect {
    convenience init(_ effect: ChatSendMessageActionSheetController.SendParameters.Effect) {
        self.init(id: effect.id)
    }
}

// Builds the send-options rich preview when the composed/edited content will be sent as a rich
// message — mirrors the real send gates (ChatControllerNode.swift for new messages,
// ChatControllerLoadDisplayNode.swift for edits). A blockquote is entity-expressible but is also
// shown through the rich preview (`.quotesRequireRichContent`), so a quote-bearing message previews
// as a rich bubble. Returns nil for plain / quote-free entity-expressible content, empty content, or
// when a media preview is already shown (media-preview-wins).
private func makeRichTextSendPreview(context: AccountContext, content: ChatInputContent, mediaPreview: ChatSendMessageContextScreenMediaPreview?) -> ChatSendMessageContextScreenRichTextPreview? {
    guard mediaPreview == nil, !content.isEmpty, !content.isEntityExpressible(options: [.quotesRequireRichContent]) else {
        return nil
    }
    return ChatSendMessageRichTextPreview(context: context, instantPage: instantPage(from: content))
}

func chatMessageDisplaySendMessageOptions(selfController: ChatControllerImpl, node: ASDisplayNode, gesture: ContextGesture) {
    guard let peerId = selfController.chatLocation.peerId, let textInputView = selfController.chatDisplayNode.textInputView(), let layout = selfController.validLayout else {
        return
    }
    let previousSupportedOrientations = selfController.supportedOrientations
    if layout.size.width > layout.size.height {
        selfController.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .landscape)
    } else {
        selfController.supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .portrait)
    }
    
    let _ = ApplicationSpecificNotice.incrementChatMessageOptionsTip(accountManager: selfController.context.sharedContext.accountManager, count: 4).startStandalone()
    
    var hasEntityKeyboard = false
    if case .media = selfController.presentationInterfaceState.inputMode {
        hasEntityKeyboard = true
    }
    
    let effectItems: Signal<[ReactionItem]?, NoError>
    if peerId != selfController.context.account.peerId && peerId.namespace == Namespaces.Peer.CloudUser {
        effectItems = effectMessageReactions(context: selfController.context)
        |> map(Optional.init)
    } else {
        effectItems = .single(nil)
    }
    
    let availableMessageEffects = selfController.context.availableMessageEffects |> take(1)
    let hasPremium = selfController.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: selfController.context.account.peerId))
    |> map { peer -> Bool in
        guard case let .user(user) = peer else {
            return false
        }
        return user.isPremium
    }
    
    let editMessages: Signal<[EngineMessage], NoError>
    if let editMessage = selfController.presentationInterfaceState.interfaceState.editMessage {
        editMessages = selfController.context.engine.data.get(
            TelegramEngine.EngineData.Item.Messages.MessageGroup(id: editMessage.messageId)
        )
    } else {
        editMessages = .single([])
    }
    
    var currentMessageEffect: ChatSendMessageActionSheetControllerSendParameters.Effect?
    if selfController.presentationInterfaceState.interfaceState.editMessage == nil {
        if let sendMessageEffect = selfController.presentationInterfaceState.interfaceState.sendMessageEffect {
            currentMessageEffect = ChatSendMessageActionSheetControllerSendParameters.Effect(id: sendMessageEffect)
        }
    }
    
    let alwaysUseAI = selfController.context.engine.data.get(
        TelegramEngine.EngineData.Item.Peer.AiComposeStyle(id: peerId)
    )
    |> map { style -> TextProcessingAlwaysUseSettings? in
        return style.flatMap(TextProcessingAlwaysUseSettings.init(chatStyle:))
    }
    
    let _ = (combineLatest(
        selfController.context.account.viewTracker.peerView(peerId) |> take(1),
        effectItems,
        availableMessageEffects,
        hasPremium,
        editMessages,
        ChatSendMessageContextScreen.initialData(context: selfController.context, currentMessageEffectId: currentMessageEffect?.id),
        alwaysUseAI
    )
    |> deliverOnMainQueue).startStandalone(next: { [weak selfController] peerView, effectItems, availableMessageEffects, hasPremium, editMessages, initialData, alwaysUseAI in
        guard let selfController, let peer = peerViewMainPeer(peerView) else {
            return
        }
        
        if let editMessage = selfController.presentationInterfaceState.interfaceState.editMessage {
            if editMessages.isEmpty {
                return
            }
            
            var mediaPreview: ChatSendMessageContextScreenMediaPreview?
            if editMessages.contains(where: { message in
                return message.media.contains(where: { media in
                    if media is TelegramMediaImage {
                        return true
                    } else if let file = media as? TelegramMediaFile, file.isVideo {
                        return true
                    } else if media is TelegramMediaPaidContent {
                        return true
                    }
                    return false
                })
            }) {
                mediaPreview = ChatSendGroupMediaMessageContextPreview(
                    context: selfController.context,
                    presentationData: selfController.presentationData,
                    wallpaperBackgroundNode: selfController.chatDisplayNode.backgroundNode,
                    messages: editMessages
                )
            }
            
            let mediaCaptionIsAbove: Bool
            if let value = editMessage.mediaCaptionIsAbove {
                mediaCaptionIsAbove = value
            } else {
                mediaCaptionIsAbove = editMessages.contains(where: {
                    $0.attributes.contains(where: {
                        $0 is InvertMediaMessageAttribute
                    })
                })
            }
            
            let controller = makeChatSendMessageActionSheetController(
                initialData: initialData,
                context: selfController.context,
                updatedPresentationData: selfController.updatedPresentationData,
                peerId: selfController.presentationInterfaceState.chatLocation.peerId,
                params: .editMessage(SendMessageActionSheetControllerParams.EditMessage(
                    messages: editMessages,
                    mediaPreview: mediaPreview,
                    mediaCaptionIsAbove: (mediaCaptionIsAbove, { [weak selfController] updatedMediaCaptionIsAbove in
                        guard let selfController else {
                            return
                        }
                        selfController.updateChatPresentationInterfaceState(animated: false, interactive: false, { state in
                            return state.updatedInterfaceState { interfaceState in
                                guard var editMessage = interfaceState.editMessage else {
                                    return interfaceState
                                }
                                editMessage.mediaCaptionIsAbove = updatedMediaCaptionIsAbove
                                return interfaceState.withUpdatedEditMessage(editMessage)
                            }
                        })
                    })
                )),
                hasEntityKeyboard: hasEntityKeyboard,
                gesture: gesture,
                sourceSendButton: node.view,
                textInputSource: textInputView,
                emojiViewProvider: selfController.chatDisplayNode.textInputPanelNode?.emojiViewProvider,
                wallpaperBackgroundNode: selfController.chatDisplayNode.backgroundNode,
                completion: { [weak selfController] in
                    guard let selfController else {
                        return
                    }
                    selfController.supportedOrientations = previousSupportedOrientations
                },
                sendMessage: { [weak selfController] mode, parameters in
                    guard let selfController else {
                        return
                    }
                    selfController.interfaceInteraction?.editMessage()
                },
                schedule: { _ in
                },
                editPrice: { _ in
                }, openPremiumPaywall: { [weak selfController] c in
                    guard let selfController else {
                        return
                    }
                    selfController.push(c)
                },
                reactionItems: nil,
                availableMessageEffects: nil,
                isPremium: hasPremium,
                richTextPreview: makeRichTextSendPreview(context: selfController.context, content: editMessage.inputState.content, mediaPreview: mediaPreview)
            )
            selfController.sendMessageActionsController = controller
            if layout.isNonExclusive {
                selfController.present(controller, in: .window(.root))
            } else {
                selfController.presentInGlobalOverlay(controller, with: nil)
            }
        } else {
            var sendWhenOnlineAvailable = false
            if let presence = peerView.peerPresences[peer.id] as? TelegramUserPresence, case let .present(until) = presence.status {
                let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                if currentTime > until {
                    sendWhenOnlineAvailable = true
                }
            }
            if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id.id._internalGetInt64Value() == 777000 {
                sendWhenOnlineAvailable = false
            }
            
            if sendWhenOnlineAvailable {
                let _ = ApplicationSpecificNotice.incrementSendWhenOnlineTip(accountManager: selfController.context.sharedContext.accountManager, count: 4).startStandalone()
            }
            
            var mediaPreview: ChatSendMessageContextScreenMediaPreview?
            if let videoRecorderValue = selfController.videoRecorderValue {
                mediaPreview = videoRecorderValue.makeSendMessageContextPreview()
            }
            if let mediaDraftState = selfController.presentationInterfaceState.interfaceState.mediaDraftState {
                if case let .audio(audio) = mediaDraftState {
                    mediaPreview = ChatSendAudioMessageContextPreview(
                        context: selfController.context,
                        presentationData: selfController.presentationData,
                        wallpaperBackgroundNode: selfController.chatDisplayNode.backgroundNode,
                        waveform: audio.waveform
                    )
                }
            }

            // The chat's "Always use in this chat" AI rewrite, for a text the send button would rewrite: turned off here,
            // or set up in the AI Editor, the same one the composer's AI button opens.
            var aiRewrite: SendMessageActionSheetControllerParams.SendMessage.AIRewrite?
            if mediaPreview == nil, selfController.chatDisplayNode.textInputPanelNode?.isAIEnabled == true, !(textInputView.attributedText?.string ?? "").isEmpty {
                if case .customChatContents = selfController.presentationInterfaceState.subject {
                } else {
                    aiRewrite = SendMessageActionSheetControllerParams.SendMessage.AIRewrite(
                        isOn: alwaysUseAI?.mode != nil,
                        open: { [weak selfController] in
                            // Once the menu has put the text back into the field.
                            Queue.mainQueue().after(0.4) {
                                selfController?.chatDisplayNode.openAICompose()
                            }
                        },
                        turnOff: { [weak selfController] in
                            // The note says what changed once the menu is gone.
                            selfController?.chatDisplayNode.textInputPanelNode?.turnOffAlwaysAI(noticeDelay: 0.4)
                        }
                    )
                }
            }
            
            let controller = makeChatSendMessageActionSheetController(
                initialData: initialData,
                context: selfController.context,
                updatedPresentationData: selfController.updatedPresentationData,
                peerId: selfController.presentationInterfaceState.chatLocation.peerId,
                params: .sendMessage(SendMessageActionSheetControllerParams.SendMessage(
                    isScheduledMessages: false,
                    mediaPreview: mediaPreview,
                    mediaCaptionIsAbove: nil,
                    messageEffect: (currentMessageEffect, { [weak selfController] updatedEffect in
                        guard let selfController else {
                            return
                        }
                        selfController.updateChatPresentationInterfaceState(transition: .immediate, interactive: true, { presentationInterfaceState in
                            return presentationInterfaceState.updatedInterfaceState { interfaceState in
                                return interfaceState.withUpdatedSendMessageEffect(updatedEffect?.id)
                            }
                        })
                    }),
                    attachment: false,
                    canSendWhenOnline: sendWhenOnlineAvailable,
                    forwardMessageIds: selfController.presentationInterfaceState.interfaceState.forwardMessageIds ?? [],
                    canMakePaidContent: false,
                    currentPrice: nil,
                    hasTimers: false,
                    sendPaidMessageStars: selfController.presentationInterfaceState.sendPaidMessageStars,
                    isMonoforum: selfController.presentationInterfaceState.renderedPeer?.peer?.isMonoForum ?? false,
                    aiRewrite: aiRewrite
                )),
                hasEntityKeyboard: hasEntityKeyboard,
                gesture: gesture,
                sourceSendButton: node.view,
                textInputSource: textInputView,
                emojiViewProvider: selfController.chatDisplayNode.textInputPanelNode?.emojiViewProvider,
                wallpaperBackgroundNode: selfController.chatDisplayNode.backgroundNode,
                completion: { [weak selfController] in
                    guard let selfController else {
                        return
                    }
                    selfController.supportedOrientations = previousSupportedOrientations
                },
                sendMessage: { [weak selfController] mode, parameters in
                    guard let selfController else {
                        return
                    }
                    switch mode {
                    case .generic:
                        selfController.controllerInteraction?.sendCurrentMessage(false, parameters?.effect.flatMap(ChatSendMessageEffect.init))
                    case .silently:
                        selfController.controllerInteraction?.sendCurrentMessage(true, parameters?.effect.flatMap(ChatSendMessageEffect.init))
                    case .whenOnline:
                        selfController.chatDisplayNode.sendCurrentMessage(scheduleTime: scheduleWhenOnlineTimestamp, messageEffect: parameters?.effect.flatMap(ChatSendMessageEffect.init)) { [weak selfController] in
                            guard let selfController else {
                                return
                            }
                            selfController.updateChatPresentationInterfaceState(animated: true, interactive: false, saveInterfaceState: selfController.presentationInterfaceState.subject != .scheduledMessages, {
                                $0.updatedInterfaceState { $0.withUpdatedReplyMessageSubject(nil).withUpdatedSendMessageEffect(nil).withUpdatedPostSuggestionState(nil).withUpdatedForwardMessageIds(nil).withUpdatedForwardOptionsState(nil).withUpdatedComposeInputState(ChatTextInputState(inputText: NSAttributedString(string: ""))) }
                            })
                            selfController.openScheduledMessages()
                        }
                    }
                },
                schedule: { [weak selfController] params in
                    guard let selfController else {
                        return
                    }
                    selfController.controllerInteraction?.scheduleCurrentMessage(params)
                }, editPrice: { _ in
                }, openPremiumPaywall: { [weak selfController] c in
                    guard let selfController else {
                        return
                    }
                    selfController.push(c)
                },
                reactionItems: (!((textInputView.attributedText?.string ?? "").isEmpty) || mediaPreview != nil) ? effectItems : nil,
                availableMessageEffects: availableMessageEffects,
                isPremium: hasPremium,
                richTextPreview: {
                    if case .customChatContents = selfController.presentationInterfaceState.subject {
                        return nil
                    }
                    return makeRichTextSendPreview(context: selfController.context, content: selfController.presentationInterfaceState.interfaceState.composeInputState.content, mediaPreview: mediaPreview)
                }()
            )
            selfController.sendMessageActionsController = controller
            if layout.isNonExclusive {
                selfController.present(controller, in: .window(.root))
            } else {
                selfController.presentInGlobalOverlay(controller, with: nil)
            }
        }
    })
}

/// The dual video message recorder's Send held: the chat's send menu over the recorder, as the old recorder had it, with
/// the message playing in it (`DualVideoMessageCameraScreen.makeSendMessageContextPreview`). The recorder sends what it
/// chooses, as its Send does (`send(options:)`); an effect chosen is the chat's, as for any message.
func chatMessageDisplayDualVideoSendMessageOptions(selfController: ChatControllerImpl, screen: DualVideoMessageCameraScreen, sourceSendButton: UIView) {
    // (In the scheduled messages a message is scheduled anyway: no menu, as over the chat's own Send.)
    guard let peerId = selfController.chatLocation.peerId, selfController.presentationInterfaceState.subject != .scheduledMessages else {
        return
    }
    let context = selfController.context

    let effectItems: Signal<[ReactionItem]?, NoError>
    if peerId != context.account.peerId && peerId.namespace == Namespaces.Peer.CloudUser {
        effectItems = effectMessageReactions(context: context)
        |> map(Optional.init)
    } else {
        effectItems = .single(nil)
    }
    let availableMessageEffects = context.availableMessageEffects |> take(1)
    let hasPremium = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
    |> map { peer -> Bool in
        guard case let .user(user) = peer else {
            return false
        }
        return user.isPremium
    }
    var currentMessageEffect: ChatSendMessageActionSheetControllerSendParameters.Effect?
    if let sendMessageEffect = selfController.presentationInterfaceState.interfaceState.sendMessageEffect {
        currentMessageEffect = ChatSendMessageActionSheetControllerSendParameters.Effect(id: sendMessageEffect)
    }

    let _ = (combineLatest(
        context.account.viewTracker.peerView(peerId) |> take(1),
        effectItems,
        availableMessageEffects,
        hasPremium,
        ChatSendMessageContextScreen.initialData(context: context, currentMessageEffectId: currentMessageEffect?.id)
    )
    |> deliverOnMainQueue).startStandalone(next: { [weak selfController, weak screen] peerView, effectItems, availableMessageEffects, hasPremium, initialData in
        guard let selfController, let screen, selfController.dualVideoRecorderValue === screen, let peer = peerViewMainPeer(peerView) else {
            return
        }
        // (The preview left while the menu's data came: no menu.)
        guard let mediaPreview = screen.makeSendMessageContextPreview() else {
            return
        }

        var sendWhenOnlineAvailable = false
        if let presence = peerView.peerPresences[peer.id] as? TelegramUserPresence, case let .present(until) = presence.status {
            let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
            if currentTime > until {
                sendWhenOnlineAvailable = true
            }
        }
        if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id.id._internalGetInt64Value() == 777000 {
            sendWhenOnlineAvailable = false
        }

        let controller = makeChatSendMessageActionSheetController(
            initialData: initialData,
            context: context,
            updatedPresentationData: selfController.updatedPresentationData,
            peerId: peerId,
            params: .sendMessage(SendMessageActionSheetControllerParams.SendMessage(
                isScheduledMessages: false,
                mediaPreview: mediaPreview,
                mediaCaptionIsAbove: nil,
                messageEffect: (currentMessageEffect, { [weak selfController] updatedEffect in
                    guard let selfController else {
                        return
                    }
                    selfController.updateChatPresentationInterfaceState(transition: .immediate, interactive: true, { presentationInterfaceState in
                        return presentationInterfaceState.updatedInterfaceState { interfaceState in
                            return interfaceState.withUpdatedSendMessageEffect(updatedEffect?.id)
                        }
                    })
                }),
                attachment: false,
                canSendWhenOnline: sendWhenOnlineAvailable,
                forwardMessageIds: [],
                canMakePaidContent: false,
                currentPrice: nil,
                hasTimers: false,
                sendPaidMessageStars: selfController.presentationInterfaceState.sendPaidMessageStars,
                isMonoforum: selfController.presentationInterfaceState.renderedPeer?.peer?.isMonoForum ?? false
            )),
            hasEntityKeyboard: false,
            gesture: nil,
            sourceSendButton: sourceSendButton,
            textInputSource: nil,
            emojiViewProvider: nil,
            wallpaperBackgroundNode: selfController.chatDisplayNode.backgroundNode,
            completion: {
            },
            sendMessage: { [weak screen] mode, _ in
                screen?.send(options: DualVideoMessageSendOptions(menuMode: mode))
            },
            schedule: { [weak selfController, weak screen] _ in
                guard let selfController else {
                    return
                }
                selfController.dismissKeyboardUnderDualVideoRecorder()
                // (Over the recorder: `isVideoRecorderActive`.)
                selfController.presentScheduleTimePicker(completion: { [weak screen] result in
                    screen?.send(options: DualVideoMessageSendOptions(silentPosting: result.silentPosting, scheduleTime: result.time, repeatPeriod: result.repeatPeriod))
                })
            },
            editPrice: { _ in
            },
            openPremiumPaywall: { [weak selfController, weak screen] c in
                selfController?.dismissKeyboardUnderDualVideoRecorder()
                // (Over the recorder, which a pushed screen would be under.)
                screen?.presentPremiumScreen(c)
            },
            reactionItems: effectItems,
            availableMessageEffects: availableMessageEffects,
            isPremium: hasPremium
        )
        selfController.sendMessageActionsController = controller
        selfController.present(controller, in: .window(.root))
    })
}
