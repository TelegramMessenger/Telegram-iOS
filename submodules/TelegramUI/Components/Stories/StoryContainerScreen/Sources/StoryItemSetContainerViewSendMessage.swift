import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import Display
import ComponentFlow
import MessageInputPanelComponent
import UndoUI
import AttachmentUI
import TelegramUIPreferences
import MediaPickerUI
import LegacyMediaPickerUI
import LocationUI
import ChatEntityKeyboardInputNode
import ChatScheduleTimeController
import TextFormat
import PhoneNumberFormat
import TelegramIntents
import LegacyUI
import ChatTimerScreen
import PremiumUI
import ICloudResources
import LegacyComponents
import LegacyCamera
import Camera
import StoryFooterPanelComponent
import TelegramPresentationData
import LegacyInstantVideoController
import TelegramPresentationData
import ChatPresentationInterfaceState
import OverlayStatusController
import PresentationDataUtils
import TextFieldComponent
import StickerPackPreviewUI
import OpenInExternalAppUI
import SafariServices
import WebPBinding
import ContextUI
import ChatScheduleTimeController
import StoryStealthModeSheetScreen
import Speak
import TranslateUI
import TextProcessingScreen
import Pasteboard
import ChatRichTextEditorComposer
import TelegramNotices
import ObjectiveC
import LocationUI
import ReactionSelectionNode
import StoryQualityUpgradeSheetScreen
import AudioWaveform
import ChatMessagePaymentAlertController
import ChatSendStarsScreen
import AnimatedTextComponent
import ChatSendAsContextMenu
import ShareWithPeersScreen
import UrlEscaping
import AlertComponent
import ShareController
import UrlWhitelist
import ChatMediaSend

private var ObjCKey_DeinitWatcher: Int?

final class StoryItemSetContainerSendMessage: @unchecked(Sendable) {
    enum InputMode {
        case text
        case media
    }

    private var context: AccountContext?
    private weak var view: StoryItemSetContainerComponent.View?
    private var inputPanelExternalState: MessageInputPanelComponent.ExternalState?

    weak var attachmentController: AttachmentController?
    weak var shareController: ViewController?
    weak var tooltipScreen: ViewController?
    weak var actionSheet: ViewController?
    weak var statusController: ViewController?
    weak var lookupController: UIViewController?
    weak var menuController: ViewController?
    var progressPauseContext = StoryProgressPauseContext()
    var isViewingAttachedStickers = false

    var currentTooltipUpdateTimer: Foundation.Timer?

    var currentInputMode: InputMode = .text
    private var needsInputActivation = false

    var audioRecorderValue: ManagedAudioRecorder?
    var audioRecorder = Promise<ManagedAudioRecorder?>()
    var recordedAudioPreview: ChatRecordedMediaPreview?

    var videoRecorderValue: InstantVideoController?
    var videoRecorder = Promise<InstantVideoController?>()
    var hasRecordedVideoPreview = false

    var inputMediaNodeData: ChatEntityKeyboardInputNode.InputData?
    var inputMediaNodeDataDisposable: Disposable?
    var inputMediaNodeStateContext = ChatEntityKeyboardInputNode.StateContext()
    var inputMediaInteraction: ChatEntityKeyboardInputNode.Interaction?
    var inputMediaNode: ChatEntityKeyboardInputNode?

    let controllerNavigationDisposable = MetaDisposable()
    let enqueueMediaMessageDisposable = MetaDisposable()
    let navigationActionDisposable = MetaDisposable()
    let resolvePeerByNameDisposable = MetaDisposable()

    var currentSpeechHolder: SpeechSynthesizerHolder?

    var currentLiveStreamMessageStars: StarsAmount?
    weak var currentSendStarsUndoController: UndoOverlayController?
    var currentLiveStreamStarsIsActive: Bool = false
    var currentLiveStreamStarsIsActiveTimer: Foundation.Timer?

    struct SendAsData: Equatable {
        var isPremium: Bool
        var availablePeers: [SendAsPeer]

        init(isPremium: Bool, availablePeers: [SendAsPeer]) {
            self.isPremium = isPremium
            self.availablePeers = availablePeers
        }
    }

    var sendAsData: SendAsData?
    var currentSendAsPeer: SendAsPeer?
    var isSelectingSendAsPeer: Bool = false
    var sendAsDisposable: Disposable?

    private(set) var isMediaRecordingLocked: Bool = false
    var wasRecordingDismissed: Bool = false

    init() {
    }

    deinit {
        self.controllerNavigationDisposable.dispose()
        self.enqueueMediaMessageDisposable.dispose()
        self.navigationActionDisposable.dispose()
        self.resolvePeerByNameDisposable.dispose()
        self.inputMediaNodeDataDisposable?.dispose()
        self.currentTooltipUpdateTimer?.invalidate()
        self.sendAsDisposable?.dispose()
    }

    func setup(component: StoryItemSetContainerComponent, view: StoryItemSetContainerComponent.View, inputPanelExternalState: MessageInputPanelComponent.ExternalState, keyboardInputData: Signal<ChatEntityKeyboardInputNode.InputData, NoError>) {
        self.context = component.context
        self.inputPanelExternalState = inputPanelExternalState
        self.view = view

        if self.inputMediaNodeDataDisposable == nil {
            self.inputMediaNodeDataDisposable = (keyboardInputData
            |> deliverOnMainQueue).start(next: { [weak self] value in
                guard let self else {
                    return
                }
                self.inputMediaNodeData = value
            })
        }

        self.inputMediaInteraction = ChatEntityKeyboardInputNode.Interaction(
            sendSticker: { [weak self] fileReference, _, _, _, _, _, _, _, _ in
                if let self, let view = self.view {
                    self.performSendStickerAction(view: view, fileReference: fileReference)
                }
                return false
            },
            sendEmoji: { [weak self] text, attribute, _ in
                if let self {
                    let _ = self
                }
            },
            sendGif: { [weak self] fileReference, _, _, _, _ in
                if let self, let view = self.view {
                    self.performSendStickerAction(view: view, fileReference: fileReference)
                }
                return false
            },
            sendBotContextResultAsGif: { [weak self] results, result, _, _, _, _ in
                if let self, let view = self.view {
                    self.performSendContextResultAction(view: view, results: results, result: result)
                }
                return false
            },
            editGif: { _, _ in
            },
            updateChoosingSticker: { _ in },
            switchToTextInput: { [weak self] in
                if let self {
                    self.currentInputMode = .text
                    if let view = self.view, !hasFirstResponder(view) {
                        let _ = view.activateInput()
                    } else {
                        self.view?.state?.updated(transition: .immediate)
                    }
                }
            },
            dismissTextInput: {

            },
            insertText: { [weak self] text in
                if let self {
                    self.inputPanelExternalState?.insertText(text)
                }
            },
            backwardsDeleteText: { [weak self] in
                if let self {
                    self.inputPanelExternalState?.deleteBackward()
                }
            },
            openStickerEditor: {},
            presentController: { [weak self] c, a in
                if let self {
                    self.view?.component?.controller()?.present(c, in: .window(.root), with: a)
                }
            },
            presentGlobalOverlayController: { [weak self] c, a in
                if let self {
                    self.view?.component?.controller()?.presentInGlobalOverlay(c, with: a)
                }
            },
            getNavigationController: { [weak self] in
                if let self {
                    return self.view?.component?.controller()?.navigationController as? NavigationController
                } else {
                    return nil
                }
            },
            requestLayout: { [weak self] transition in
                if let self {
                    self.view?.state?.updated(transition: ComponentTransition(transition))
                }
            }
        )
        self.inputMediaInteraction?.forceTheme = defaultDarkColorPresentationTheme

        if let peerId = component.slice.item.peerId {
            self.sendAsDisposable = combineLatest(
                queue: Queue.mainQueue(),
                component.context.engine.data.subscribe(
                    TelegramEngine.EngineData.Item.Peer.Peer(id: component.context.account.peerId)
                ),
                component.context.engine.peers.liveStorySendAsAvailablePeers(peerId: peerId)
            ).startStrict(next: { [weak self, weak view] accountPeer, peers in
                guard let self, let view, let accountPeer else {
                    return
                }

                let isPremium = accountPeer.isPremium

                var availablePeers: [SendAsPeer] = []
                availablePeers.append(SendAsPeer(
                    peer: accountPeer,
                    subscribers: nil,
                    isPremiumRequired: false
                ))
                for peer in peers {
                    if peer.peer.id == accountPeer.id {
                        continue
                    }
                    availablePeers.append(peer)
                }

                let sendAsData = SendAsData(
                    isPremium: isPremium,
                    availablePeers: availablePeers
                )
                if self.sendAsData != sendAsData {
                    self.sendAsData = sendAsData
                    if !view.isUpdatingComponent {
                        view.state?.updated(transition: .spring(duration: 0.4))
                    }
                }
            })
        }
    }

    func toggleInputMode() {
        guard let view = self.view else {
            return
        }
        if case .text = self.currentInputMode {
            if !hasFirstResponder(view) {
                self.needsInputActivation = true
            }
            self.currentInputMode = .media
        } else {
            self.currentInputMode = .text
        }
    }

    func updateInputMediaNode(view: StoryItemSetContainerComponent.View, availableSize: CGSize, bottomInset: CGFloat, bottomContainerInset: CGFloat, inputHeight: CGFloat, effectiveInputHeight: CGFloat, metrics: LayoutMetrics, deviceMetrics: DeviceMetrics, transition: ComponentTransition) -> CGFloat {
        guard let context = self.context, let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
            return 0.0
        }

        var height: CGFloat = 0.0
        if let component = self.view?.component, case .media = self.currentInputMode, let inputData = self.inputMediaNodeData {
            var updatedInputData = inputData
            var isLiveStream = false
            if case .liveStream = component.slice.item.storyItem.media {
                isLiveStream = true
            }

            if isLiveStream {
                updatedInputData = ChatEntityKeyboardInputNode.InputData(
                    emoji: updatedInputData.emoji,
                    stickers: nil,
                    gifs: nil,
                    availableGifSearchEmojies: []
                )
            }

            var animateIn = false
            let inputMediaNode: ChatEntityKeyboardInputNode
            if let current = self.inputMediaNode {
                inputMediaNode = current
            } else {
                animateIn = true
                inputMediaNode = ChatEntityKeyboardInputNode(
                    context: context,
                    currentInputData: updatedInputData,
                    updatedInputData: component.keyboardInputData |> map { inputData in
                        if isLiveStream {
                            return ChatEntityKeyboardInputNode.InputData(
                                emoji: inputData.emoji,
                                stickers: nil,
                                gifs: nil,
                                availableGifSearchEmojies: []
                            )
                        } else {
                            return inputData
                        }
                    },
                    defaultToEmojiTab: self.inputPanelExternalState?.hasText ?? false,
                    opaqueTopPanelBackground: false,
                    interaction: self.inputMediaInteraction,
                    chatPeerId: nil,
                    stateContext: self.inputMediaNodeStateContext
                )
                inputMediaNode.externalTopPanelContainerImpl = nil
                inputMediaNode.useExternalSearchContainer = true
                if inputMediaNode.view.superview == nil {
                    view.inputPanelContainer.addSubview(inputMediaNode.view)
                }
                self.inputMediaNode = inputMediaNode
            }

            let presentationData = context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkColorPresentationTheme)
            let presentationInterfaceState = ChatPresentationInterfaceState(
                chatWallpaper: .builtin(WallpaperSettings()),
                theme: presentationData.theme,
                preferredGlassType: .default,
                strings: presentationData.strings,
                dateTimeFormat: presentationData.dateTimeFormat,
                nameDisplayOrder: presentationData.nameDisplayOrder,
                limitsConfiguration: context.currentLimitsConfiguration.with { $0 },
                fontSize: presentationData.chatFontSize,
                bubbleCorners: presentationData.chatBubbleCorners,
                accountPeerId: context.account.peerId,
                mode: .standard(.default),
                chatLocation: .peer(id: context.account.peerId),
                subject: nil,
                greetingData: nil,
                pendingUnpinnedAllMessages: false,
                activeGroupCallInfo: nil,
                hasActiveGroupCall: false,
                threadData: nil,
                isGeneralThreadClosed: nil,
                replyMessage: nil,
                accountPeerColor: nil,
                businessIntro: nil
            )

            let heightAndOverflow = inputMediaNode.updateLayout(width: availableSize.width, leftInset: 0.0, rightInset: 0.0, bottomInset: bottomInset, standardInputHeight: deviceMetrics.standardInputHeight(inLandscape: false), inputHeight: inputHeight < 100.0 ? inputHeight - bottomContainerInset : inputHeight, maximumHeight: availableSize.height, inputPanelHeight: 0.0, transition: .immediate, interfaceState: presentationInterfaceState, layoutMetrics: metrics, deviceMetrics: deviceMetrics, isVisible: true, isExpanded: false)
            let inputNodeHeight = heightAndOverflow.0
            let inputNodeFrame = CGRect(origin: CGPoint(x: 0.0, y: availableSize.height - inputNodeHeight), size: CGSize(width: availableSize.width, height: inputNodeHeight))

            if animateIn {
                let inputNodeFrame = inputNodeFrame.offsetBy(dx: 0.0, dy: inputNodeHeight)
                ComponentTransition.immediate.setFrame(layer: inputMediaNode.layer, frame: inputNodeFrame)
            }

            transition.setFrame(layer: inputMediaNode.layer, frame: inputNodeFrame)

            height = heightAndOverflow.0
        } else if let inputMediaNode = self.inputMediaNode {
            self.inputMediaNode = nil

            var targetFrame = inputMediaNode.frame
            targetFrame.origin.y = availableSize.height
            transition.setFrame(view: inputMediaNode.view, frame: targetFrame, completion: { [weak inputMediaNode] _ in
                if let inputMediaNode {
                    Queue.mainQueue().after(0.3) { [inputMediaNode] in
                        inputMediaNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.35, removeOnCompletion: false, completion: { [weak inputMediaNode] _ in
                            inputMediaNode?.view.removeFromSuperview()
                        })
                    }
                }
            })
        }

        if self.needsInputActivation {
            self.needsInputActivation = false
            Queue.mainQueue().justDispatch {
                inputPanelView.activateInput()
            }
        }

        return height
    }

    func animateOut(bounds: CGRect) {
        if let inputMediaNode = self.inputMediaNode {
            inputMediaNode.layer.animatePosition(
                from: CGPoint(),
                to: CGPoint(x: 0.0, y: bounds.height - inputMediaNode.frame.minY),
                duration: 0.3,
                timingFunction: kCAMediaTimingFunctionSpring,
                removeOnCompletion: false,
                additive: true
            )
            inputMediaNode.layer.animateAlpha(from: inputMediaNode.alpha, to: 0.0, duration: 0.3, removeOnCompletion: false)
        }
    }

    private func presentMessageSentTooltip(view: StoryItemSetContainerComponent.View, peer: EnginePeer, messageId: EngineMessage.Id?, isScheduled: Bool = false) {
        guard let component = view.component, let controller = component.controller() as? StoryContainerScreen else {
            return
        }

        if let tooltipScreen = self.tooltipScreen {
            tooltipScreen.dismiss(animated: true)
        }

        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }

        let text = isScheduled ? presentationData.strings.Story_TooltipMessageScheduled : presentationData.strings.Story_TooltipMessageSent

        let tooltipScreen = UndoOverlayController(
            presentationData: presentationData,
            content: .actionSucceeded(title: "", text: text, cancel: messageId != nil ? presentationData.strings.Story_ToastViewInChat : "", destructive: false),
            elevatedLayout: false,
            animateInAsReplacement: false,
            action: { [weak view, weak self] action in
                if case .undo = action, let messageId {
                    view?.navigateToPeer(peer: peer, chat: true, subject: isScheduled ? .scheduledMessages : .message(id: .id(messageId), highlight: nil, timecode: nil, setupReply: false))
                }
                self?.tooltipScreen = nil
                view?.updateIsProgressPaused()
                return false
            }
        )
        controller.present(tooltipScreen, in: .current)
        self.tooltipScreen = tooltipScreen
        view.updateIsProgressPaused()

        HapticFeedback().success()
    }

    func presentSendMessageOptions(view: StoryItemSetContainerComponent.View, sourceView: UIView, gesture: ContextGesture?) {
        guard let component = view.component, let controller = component.controller() as? StoryContainerScreen else {
            return
        }

        view.dismissAllTooltips()

        let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: component.theme)
        var items: [ContextMenuItem] = []

        if case .liveStream = component.slice.item.storyItem.media {
            items.append(.action(ContextMenuActionItem(text: self.currentLiveStreamMessageStars != nil ? presentationData.strings.LiveStream_InputContextMenuEditStars : presentationData.strings.LiveStream_InputContextMenuAddStars, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Text/AccessoryIconSuggestPost"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self, weak view] _, a in
                a(.default)

                guard let self, let view else {
                    return
                }
                self.performPaidMessageAction(view: view)
            })))

            var canRemoveStars = self.currentLiveStreamMessageStars != nil
            if let visibleItemView = view.visibleItems[component.slice.item.id]?.view.view as? StoryItemContentComponent.View {
                if let liveChatStateValue = visibleItemView.liveChatState {
                    if let minMessagePrice = liveChatStateValue.minMessagePrice, minMessagePrice > 1 {
                        canRemoveStars = false
                    }
                }
            }

            if canRemoveStars {
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.LiveStream_InputContextMenuRemoveStars, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/RemovePrice"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self, weak view] _, a in
                    a(.default)

                    guard let self, let view else {
                        return
                    }
                    self.currentLiveStreamMessageStars = nil
                    view.state?.updated(transition: .spring(duration: 0.4))
                })))
            }
        } else {
            var sendWhenOnlineAvailable = false
            if let presence = component.slice.additionalPeerData.presence, case .present = presence.status {
                sendWhenOnlineAvailable = true
            }

            items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_SendMessage_SendSilently, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Menu/SilentIcon"), color: theme.contextMenu.primaryColor)
            }, action: { [weak self, weak view] _, a in
                a(.default)

                guard let self, let view else {
                    return
                }
                self.performSendMessageAction(view: view, silentPosting: true)
            })))

            if sendWhenOnlineAvailable {
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_SendMessage_SendWhenOnline, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Menu/WhenOnlineIcon"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self, weak view] _, a in
                    a(.default)

                    guard let self, let view else {
                        return
                    }
                    self.performSendMessageAction(view: view, scheduleTime: scheduleWhenOnlineTimestamp)
                })))
            }

            if component.slice.additionalPeerData.sendPaidMessageStars == nil {
                items.append(.action(ContextMenuActionItem(text: presentationData.strings.Conversation_SendMessage_ScheduleMessage, icon: { theme in return generateTintedImage(image: UIImage(bundleImageName: "Chat/Input/Menu/ScheduleIcon"), color: theme.contextMenu.primaryColor)
                }, action: { [weak self, weak view] _, a in
                    a(.default)

                    guard let self, let view else {
                        return
                    }
                    self.presentScheduleTimePicker(view: view)
                })))
            }
        }

        let contextItems = ContextController.Items(content: .list(items))

        let contextController = makeContextController(presentationData: presentationData, source: .reference(HeaderContextReferenceContentSource(controller: controller, sourceView: sourceView, position: .top)), items: .single(contextItems), gesture: gesture)
        contextController.dismissed = { [weak view] in
            guard let view else {
                return
            }
            view.contextController = nil
            view.updateIsProgressPaused()
        }
        view.contextController = contextController
        view.updateIsProgressPaused()
        controller.present(contextController, in: .window(.root))
    }

    func presentScheduleTimePicker(
        view: StoryItemSetContainerComponent.View
    ) {
        guard let component = view.component else {
            return
        }
        let focusedItem = component.slice.item
        guard let peerId = focusedItem.peerId else {
            return
        }
        let _ = peerId
        let controller = component.controller() as? StoryContainerScreen

        var sendWhenOnlineAvailable = false
        if let presence = component.slice.additionalPeerData.presence, case .present = presence.status {
            sendWhenOnlineAvailable = true
        }

        let timeController = ChatScheduleTimeController(context: component.context, updatedPresentationData: nil, mode: .scheduledMessages(sendWhenOnlineAvailable: sendWhenOnlineAvailable), style: .media, currentTime: nil, minimalTime: nil, dismissByTapOutside: true, completion: { [weak self, weak view] time in
            guard let self, let view else {
                return
            }
            self.performSendMessageAction(view: view, scheduleTime: time)
        })
        timeController.dismissed = { [weak self, weak view] in
            guard let self, let view else {
                return
            }
            self.actionSheet = nil
            view.updateIsProgressPaused()
        }
        view.endEditing(true)
        controller?.present(timeController, in: .window(.root))

        self.actionSheet = timeController
        view.updateIsProgressPaused()
    }

    func presentPaidMessageAlertIfNeeded(view: StoryItemSetContainerComponent.View, completion: @escaping () -> Void) {
        guard let component = view.component, let sendPaidMessageStars = component.slice.additionalPeerData.sendPaidMessageStars else {
            completion()
            return
        }
        let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: defaultDarkColorPresentationTheme)

        let controller = chatMessagePaymentAlertController(
            context: component.context,
            presentationData: presentationData,
            updatedPresentationData: nil,
            peers: [EngineRenderedPeer(peer: component.slice.effectivePeer)],
            count: 1,
            amount: sendPaidMessageStars,
            totalAmount: nil,
            hasCheck: false,
            navigationController: component.controller()?.navigationController as? NavigationController,
            completion: { [weak view] _ in
                guard let view, let component = view.component, let starsContext = component.context.starsContext else {
                    return
                }
                let peerId = component.slice.effectivePeer.id
                let totalAmount = sendPaidMessageStars.value
                if let currentState = starsContext.currentState, currentState.balance.value < totalAmount {
                    let _ = (component.context.engine.payments.starsTopUpOptions()
                    |> take(1)
                    |> deliverOnMainQueue).startStandalone(next: { [weak view] options in
                        guard let view, let component = view.component, let navigationController = component.controller()?.navigationController as? NavigationController else {
                            return
                        }
                        let controller = component.context.sharedContext.makeStarsPurchaseScreen(context: component.context, starsContext: starsContext, options: options, purpose: .sendMessage(peerId: peerId, requiredStars: totalAmount), targetPeerId: nil, customTheme: component.theme, completion: { stars in
                            starsContext.add(balance: StarsAmount(value: stars, nanos: 0))
                            let _ = (starsContext.onUpdate
                            |> take(1)
                            |> deliverOnMainQueue).startStandalone(next: {
                                completion()
                            })
                        })
                        navigationController.pushViewController(controller)
                    })
                } else {
                    completion()
                }
            }
        )
        component.controller()?.present(controller, in: .window(.root))
    }

    func performWithPossibleStealthModeConfirmation(view: StoryItemSetContainerComponent.View, action: @escaping () -> Void) {
        guard let component = view.component, component.stealthModeTimeout != nil else {
            action()
            return
        }

        let _ = (combineLatest(
            component.context.engine.data.get(
                TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState()
            ),
            ApplicationSpecificNotice.storyStealthModeReplyCount(accountManager: component.context.sharedContext.accountManager)
        )
        |> deliverOnMainQueue).start(next: { [weak self, weak view] data, noticeCount in
            let config = data

            guard let self, let view, let component = view.component else {
                return
            }

            let timestamp = Int32(Date().timeIntervalSince1970)
            if noticeCount < 1, let activeUntilTimestamp = config.stealthModeState.actualizedNow().activeUntilTimestamp, activeUntilTimestamp > timestamp {
                let theme = component.theme
                let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })

                let alertController = AlertScreen(
                    title: component.strings.Story_AlertStealthModeActiveTitle,
                    text: component.strings.Story_AlertStealthModeActiveText,
                    actions: [
                        .init(title: component.strings.Common_Cancel, type: .default),
                        .init(title: component.strings.Story_AlertStealthModeActiveAction, type: .generic, action: {
                            action()
                        })
                    ],
                    updatedPresentationData: updatedPresentationData
                )
                alertController.dismissed = { [weak self, weak view] _ in
                    guard let self, let view else {
                        return
                    }
                    self.actionSheet = nil
                    view.updateIsProgressPaused()
                }
                self.actionSheet = alertController
                view.updateIsProgressPaused()

                component.controller()?.presentInGlobalOverlay(alertController)

                #if DEBUG
                #else
                let _ = ApplicationSpecificNotice.incrementStoryStealthModeReplyCount(accountManager: component.context.sharedContext.accountManager).start()
                #endif
            } else {
                action()
            }
        })
    }

    func performSendMessageAction(
        view: StoryItemSetContainerComponent.View,
        silentPosting: Bool = false,
        scheduleTime: Int32? = nil
    ) {
        guard let component = view.component else {
            return
        }
        if case .liveStream = component.slice.item.storyItem.media {
            if let visibleItem = view.visibleItems[component.slice.item.id], let itemView = visibleItem.view.view as? StoryItemContentComponent.View {

                var sendPaidMessageStars = self.currentLiveStreamMessageStars
                var isAdmin = false
                var sendAsPeer: SendAsPeer?
                if let visibleItemView = view.visibleItems[component.slice.item.id]?.view.view as? StoryItemContentComponent.View {
                    if let liveChatStateValue = visibleItemView.liveChatState {
                        if let minMessagePrice = liveChatStateValue.minMessagePrice {
                            if let current = sendPaidMessageStars {
                                if current < StarsAmount(value: minMessagePrice, nanos: 0) {
                                    sendPaidMessageStars = StarsAmount(value: minMessagePrice, nanos: 0)
                                }
                            } else {
                                sendPaidMessageStars = StarsAmount(value: minMessagePrice, nanos: 0)
                            }
                        }

                        if let currentSendAsPeer = self.currentSendAsPeer {
                            sendAsPeer = currentSendAsPeer
                        } else {
                            sendAsPeer = liveChatStateValue.defaultSendAs.flatMap { defaultSendAs in
                                return self.sendAsData?.availablePeers.first(where: { $0.peer.id == defaultSendAs })
                            }
                        }

                        if liveChatStateValue.isAdmin {
                            if let sendAsPeer {
                                isAdmin = sendAsPeer.peer.id == component.context.account.peerId
                            } else {
                                isAdmin = true
                            }
                        }
                    }
                }

                if let call = itemView.mediaStreamCall {
                    let focusedItem = component.slice.item
                    guard let peerId = focusedItem.peerId else {
                        return
                    }
                    guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
                        return
                    }

                    switch inputPanelView.getSendMessageInput() {
                    case let .text(text):
                        if !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            var maxInputLength: Int?
                            var maxEmojiCount: Int?
                            let paramSets = LiveChatMessageParams(appConfig: component.context.currentAppConfiguration.with({ $0 }))
                            let params = GroupCallMessagesContext.getStarAmountParamMapping(params: paramSets, value: isAdmin ? 1000000000 : sendPaidMessageStars?.value ?? 0)
                            maxInputLength = params.maxLength
                            maxEmojiCount = params.emojiCount

                            var sendDisabledMinStars: Int64?
                            if let maxInputLength, text.string.count > maxInputLength {
                                sendDisabledMinStars = paramSets.paramSets.sorted(by: { $0.minStars < $1.minStars }).first(where: { $0.maxMessageLength >= text.string.count })?.minStars ?? 1000000000
                            }
                            if let maxEmojiCount {
                                var emojiCount = 0
                                let nsString = text.string as NSString
                                var processedRanges = Set<Range<Int>>()
                                nsString.enumerateSubstrings(in: NSRange(location: 0, length: nsString.length), options: .byComposedCharacterSequences, using: {
                                    substring, range, _, _ in
                                    if let substring, substring.isSingleEmoji {
                                        emojiCount += 1
                                        processedRanges.insert(range.lowerBound ..< range.upperBound)
                                    }
                                })
                                let entities = generateChatInputTextEntities(text, generateLinks: false)
                                for entity in entities {
                                    if case .CustomEmoji = entity.type {
                                        if !processedRanges.contains(entity.range) {
                                            emojiCount += 1
                                        }
                                    }
                                }
                                if emojiCount > maxEmojiCount {
                                    let absMaxEmojiCount = paramSets.paramSets.max(by: { $0.minStars < $1.minStars })?.maxEmojiCount ?? 10
                                    if emojiCount > absMaxEmojiCount {
                                        let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: component.theme)
                                        view.component?.controller()?.present(textAlertController(context: component.context, updatedPresentationData: (presentationData, .single(presentationData)), title: nil, text: presentationData.strings.LiveStream_ErrorMaxAllowedEmoji_Text(Int32(absMaxEmojiCount)), actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))

                                        return
                                    }

                                    sendDisabledMinStars = paramSets.paramSets.sorted(by: { $0.minStars < $1.minStars }).first(where: { $0.maxEmojiCount >= emojiCount })?.minStars ?? 1000000000
                                }
                            }

                            if let sendDisabledMinStars {
                                self.performPaidMessageAction(view: view, minStars: Int(sendDisabledMinStars))
                                return
                            }

                            if let visibleItemView = view.visibleItems[component.slice.item.id]?.view.view as? StoryItemContentComponent.View {
                                if !(visibleItemView.liveChatState?.isExpanded ?? true) {
                                    visibleItemView.toggleLiveChatExpanded()
                                }
                                visibleItemView.scheduleScrollLiveChatToBottom()
                            }

                            let entities = generateChatInputTextEntities(text)

                            call.sendMessage(fromId: sendAsPeer?.peer.id, isAdmin: isAdmin, text: text.string, entities: entities, paidStars: sendPaidMessageStars?.value)

                            component.storyItemSharedState.replyDrafts.removeValue(forKey: EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id))
                            inputPanelView.clearSendMessageInput(updateState: true)

                            self.currentLiveStreamMessageStars = nil
                            view.state?.updated(transition: .spring(duration: 0.4))

                            let controller = component.controller() as? StoryContainerScreen
                            controller?.requestLayout(forceUpdate: true, transition: .animated(duration: 0.3, curve: .spring))
                        }
                    }
                }
            }
            return
        }

        self.performWithPossibleStealthModeConfirmation(view: view, action: { [weak self, weak view] in
            guard let self, let view else {
                return
            }
            guard let component = view.component else {
                return
            }

            let focusedItem = component.slice.item
            guard let peerId = focusedItem.peerId else {
                return
            }
            let focusedStoryId = EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id)
            guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
                return
            }
            let peer = component.slice.effectivePeer

            let controller = component.controller() as? StoryContainerScreen

            self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, weak view] in
                guard let self, let view else {
                    return
                }
                if let recordedAudioPreview = self.recordedAudioPreview, case let .audio(audio) = recordedAudioPreview {
                    self.recordedAudioPreview = nil

                    let waveformBuffer = audio.waveform.makeBitstream()

                    var messageAttributes: [EngineMessage.Attribute] = []
                    if let sendPaidMessageStars = component.slice.additionalPeerData.sendPaidMessageStars {
                        messageAttributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
                    }

                    let messages: [EnqueueMessage] = [.message(text: "", attributes: messageAttributes, inlineStickers: [:], mediaReference: .standalone(media: TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: audio.resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: Int64(audio.fileSize), attributes: [.Audio(isVoice: true, duration: Int(audio.duration), title: nil, performer: nil, waveform: waveformBuffer)], alternativeRepresentations: [])), threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])]

                    let _ = enqueueMessages(account: component.context.account, peerId: peerId, messages: messages).start()

                    view.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.3, curve: .spring)))
                } else if self.hasRecordedVideoPreview, let videoRecorderValue = self.videoRecorderValue {
                    videoRecorderValue.send()
                    self.hasRecordedVideoPreview = false
                    self.videoRecorder.set(.single(nil))
                    view.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.3, curve: .spring)))
                } else {
                    switch inputPanelView.getSendMessageInput() {
                    case let .text(text):
                        if !text.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            let entities = generateChatInputTextEntities(text)
                            let _ = (component.context.engine.messages.enqueueOutgoingMessage(
                                to: peerId,
                                replyTo: nil,
                                storyId: focusedStoryId,
                                content: .text(text.string, entities),
                                silentPosting: silentPosting,
                                scheduleTime: scheduleTime,
                                sendPaidMessageStars: component.slice.additionalPeerData.sendPaidMessageStars
                            ) |> deliverOnMainQueue).start(next: { [weak self, weak view] messageIds in
                                Queue.mainQueue().after(0.3) {
                                    if let self, let view {
                                        self.presentMessageSentTooltip(view: view, peer: peer, messageId: messageIds.first.flatMap { $0 }, isScheduled: scheduleTime != nil)
                                    }
                                }
                            })
                            component.storyItemSharedState.replyDrafts.removeValue(forKey: EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id))
                            inputPanelView.clearSendMessageInput(updateState: true)

                            self.currentInputMode = .text
                            if hasFirstResponder(view) {
                                view.endEditing(true)
                            } else {
                                view.state?.updated(transition: .spring(duration: 0.4))
                            }
                            controller?.requestLayout(forceUpdate: true, transition: .animated(duration: 0.3, curve: .spring))
                        }
                    }
                }
            })
        })
    }

    func performSendStickerAction(view: StoryItemSetContainerComponent.View, fileReference: FileMediaReference) {
        self.performWithPossibleStealthModeConfirmation(view: view, action: { [weak self, weak view] in
            guard let self, let view else {
                return
            }
            guard let component = view.component else {
                return
            }
            let focusedItem = component.slice.item
            guard let peerId = focusedItem.peerId else {
                return
            }
            let focusedStoryId = EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id)
            let peer = component.slice.effectivePeer

            let controller = component.controller() as? StoryContainerScreen

            if let navigationController = controller?.navigationController as? NavigationController {
                var controllers = navigationController.viewControllers
                for controller in controllers.reversed() {
                    if !(controller is StoryContainerScreen) {
                        controllers.removeLast()
                    } else {
                        break
                    }
                }
                navigationController.setViewControllers(controllers, animated: true)

                controller?.window?.forEachController({ controller in
                    if let controller = controller as? StickerPackScreenImpl {
                        controller.dismiss()
                    }
                })
            }

            self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, weak view] in
                guard let self, let view else {
                    return
                }
                let _ = (component.context.engine.messages.enqueueOutgoingMessage(
                    to: peerId,
                    replyTo: nil,
                    storyId: focusedStoryId,
                    content: .file(fileReference),
                    sendPaidMessageStars: component.slice.additionalPeerData.sendPaidMessageStars
                ) |> deliverOnMainQueue).start(next: { [weak self, weak view] messageIds in
                    Queue.mainQueue().after(0.3) {
                        if let self, let view {
                            self.presentMessageSentTooltip(view: view, peer: peer, messageId: messageIds.first.flatMap { $0 })
                        }
                    }
                })

                self.currentInputMode = .text
                if hasFirstResponder(view) {
                    view.endEditing(true)
                } else {
                    view.state?.updated(transition: .spring(duration: 0.4))
                }
                controller?.requestLayout(forceUpdate: true, transition: .animated(duration: 0.3, curve: .spring))
            })
        })
    }

    func performSendContextResultAction(view: StoryItemSetContainerComponent.View, results: ChatContextResultCollection, result: ChatContextResult, silentPosting: Bool = false, scheduleTime: Int32? = nil) {
        guard let component = view.component else {
            return
        }
        let focusedItem = component.slice.item
        guard let peerId = focusedItem.peerId else {
            return
        }
        let focusedStoryId = EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id)
        let peer = component.slice.effectivePeer

        let controller = component.controller() as? StoryContainerScreen

        if let navigationController = controller?.navigationController as? NavigationController {
            var controllers = navigationController.viewControllers
            for controller in controllers.reversed() {
                if !(controller is StoryContainerScreen) {
                    controllers.removeLast()
                } else {
                    break
                }
            }
            navigationController.setViewControllers(controllers, animated: true)

            controller?.window?.forEachController({ controller in
                if let controller = controller as? StickerPackScreenImpl {
                    controller.dismiss()
                }
            })
        }

        self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, weak view] in
            guard let self, let view else {
                return
            }
            let _ = (component.context.engine.messages.enqueueOutgoingMessage(
                to: peerId,
                replyTo: nil,
                storyId: focusedStoryId,
                content: .contextResult(results, result),
                silentPosting: silentPosting,
                scheduleTime: scheduleTime,
                sendPaidMessageStars: component.slice.additionalPeerData.sendPaidMessageStars
            ) |> deliverOnMainQueue).start(next: { [weak self, weak view] messageIds in
                Queue.mainQueue().after(0.3) {
                    if let self, let view {
                        self.presentMessageSentTooltip(view: view, peer: peer, messageId: messageIds.first.flatMap { $0 })
                    }
                }
            })

            self.currentInputMode = .text
            if hasFirstResponder(view) {
                view.endEditing(true)
            } else {
                view.state?.updated(transition: .spring(duration: 0.4))
            }
            controller?.requestLayout(forceUpdate: true, transition: .animated(duration: 0.3, curve: .spring))
        })
    }

    func enqueueGifData(view: StoryItemSetContainerComponent.View, data: Data) {
        guard let component = view.component else {
            return
        }
        self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, view] in
            guard let self else {
                return
            }
            let peer = component.slice.effectivePeer
            let _ = (legacyEnqueueGifMessage(account: component.context.account, data: data) |> deliverOnMainQueue).start(next: { [weak self, weak view] message in
                if let self, let view {
                    self.sendMessages(view: view, peer: peer, messages: [message])
                }
            })
        })
    }

    func enqueueStickerImage(view: StoryItemSetContainerComponent.View, image: UIImage, isMemoji: Bool) {
        guard let component = view.component else {
            return
        }
        let peer = component.slice.effectivePeer

        let size = image.size.aspectFitted(CGSize(width: 512.0, height: 512.0))

        func scaleImage(_ image: UIImage, size: CGSize, boundiingSize: CGSize) -> UIImage? {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: size, format: format)
            return renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: size))
            }
        }

        func convertToWebP(image: UIImage, targetSize: CGSize?, targetBoundingSize: CGSize?, quality: CGFloat) -> Signal<Data, NoError> {
            var image = image
            if let targetSize = targetSize, let scaledImage = scaleImage(image, size: targetSize, boundiingSize: targetSize) {
                image = scaledImage
            }

            return Signal { subscriber in
                if let data = try? WebP.convert(toWebP: image, quality: quality * 100.0) {
                    subscriber.putNext(data)
                }
                subscriber.putCompletion()

                return EmptyDisposable
            } |> runOn(Queue.concurrentDefaultQueue())
        }

        let _ = (convertToWebP(image: image, targetSize: size, targetBoundingSize: size, quality: 0.9) |> deliverOnMainQueue).start(next: { [weak self, weak view] data in
            if let self, let view, !data.isEmpty {
                let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max))
                component.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data)

                var fileAttributes: [TelegramMediaFileAttribute] = []
                fileAttributes.append(.FileName(fileName: "sticker.webp"))
                fileAttributes.append(.Sticker(displayText: "", packReference: nil, maskData: nil))
                fileAttributes.append(.ImageSize(size: PixelDimensions(size)))

                let media = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: Int64.random(in: Int64.min ... Int64.max)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: Int64(data.count), attributes: fileAttributes, alternativeRepresentations: [])
                let message = EnqueueMessage.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])

                self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.sendMessages(view: view, peer: peer, messages: [message], silentPosting: false)
                })
            }
        })
    }

    func setMediaRecordingActive(
        view: StoryItemSetContainerComponent.View,
        isActive: Bool,
        isVideo: Bool,
        sendAction: Bool
    ) {
        self.isMediaRecordingLocked = false

        guard let component = view.component else {
            return
        }
        let focusedItem = component.slice.item
        guard let peerId = focusedItem.peerId else {
            return
        }
        let focusedStoryId = EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id)
        let _ = (component.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
        )
        |> deliverOnMainQueue).start(next: { [weak view, weak self] peer in
            guard let self else {
                return
            }

            guard let view, let component = view.component, let peer else {
                return
            }

            if isActive {
                if isVideo {
                    if self.videoRecorderValue == nil {
                        if let currentInputPanelFrame = view.inputPanel.view?.frame {
                            self.videoRecorder.set(.single(legacyInstantVideoController(theme: defaultDarkPresentationTheme, forStory: true, panelFrame: view.convert(currentInputPanelFrame, to: nil), context: component.context, peerId: peer.id, slowmodeState: nil, hasSchedule: true, send: { [weak self, weak view] videoController, message in
                                guard let self, let view else {
                                    return
                                }
                                guard let message = message else {
                                    self.videoRecorder.set(.single(nil))
                                    return
                                }

                                let correlationId = Int64.random(in: 0 ..< Int64.max)
                                let updatedMessage = message
                                    .withUpdatedCorrelationId(correlationId)

                                self.videoRecorder.set(.single(nil))

                                self.performWithPossibleStealthModeConfirmation(view: view, action: { [weak self, weak view] in
                                    guard let self, let view else {
                                        return
                                    }
                                    self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, weak view] in
                                        guard let self, let view else {
                                            return
                                        }
                                        self.sendMessages(view: view, peer: peer, messages: [updatedMessage])
                                    })
                                })
                            }, displaySlowmodeTooltip: { [weak self] view, rect in
                                //self?.interfaceInteraction?.displaySlowmodeTooltip(view, rect)
                                let _ = self
                            }, presentSchedulePicker: { [weak self, weak view] done in
                                guard let self, let view else {
                                    return
                                }
                                self.presentScheduleTimePicker(view: view, peer: peer, completion: { time, repeatPeriod, silentPosting in
                                    done(time, silentPosting)
                                })
                            })))
                        }
                    }
                } else {
                    if self.audioRecorderValue == nil {
                        self.audioRecorder.set(component.context.sharedContext.mediaManager.audioRecorder(resumeData: nil, beginWithTone: false, pauseMusicOnRecording: component.context.sharedContext.currentMediaInputSettings.with({ $0.pauseMusicOnRecording }), applicationBindings: component.context.sharedContext.applicationBindings, beganWithTone: { _ in
                        }))
                    }
                }
            } else {
                if let audioRecorderValue = self.audioRecorderValue {
                    let _ = (audioRecorderValue.takenRecordedData()
                    |> deliverOnMainQueue).start(next: { [weak self, weak view] data in
                        guard let self, let view, let component = view.component else {
                            return
                        }

                        self.wasRecordingDismissed = !sendAction
                        self.audioRecorder.set(.single(nil))

                        guard let data else {
                            return
                        }

                        if data.duration < 0.5 || !sendAction {
                            HapticFeedback().error()
                        } else {
                            let randomId = Int64.random(in: Int64.min ... Int64.max)

                            let resource = LocalFileMediaResource(fileId: randomId)
                            component.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data.compressedData)

                            let waveformBuffer: Data? = data.waveform

                            self.performWithPossibleStealthModeConfirmation(view: view, action: { [weak self, weak view] in
                                guard let self, let view else {
                                    return
                                }
                                self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, weak view] in
                                    guard let self, let view else {
                                        return
                                    }
                                    self.sendMessages(view: view, peer: peer, messages: [.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: randomId), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "audio/ogg", size: Int64(data.compressedData.count), attributes: [.Audio(isVoice: true, duration: Int(data.duration), title: nil, performer: nil, waveform: waveformBuffer)], alternativeRepresentations: [])), threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])

                                    HapticFeedback().tap()
                                })
                            })
                        }
                    })
                } else if let videoRecorderValue = self.videoRecorderValue {
                    self.wasRecordingDismissed = !sendAction

                    if sendAction {
                        videoRecorderValue.completeVideo()
                    } else {
                        self.videoRecorder.set(.single(nil))
                    }
                    self.hasRecordedVideoPreview = false

                    view.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.3, curve: .spring)))
                }
            }
        })
    }

    func lockMediaRecording() {
        self.isMediaRecordingLocked = true
    }

    func stopMediaRecording(view: StoryItemSetContainerComponent.View) {
        if let audioRecorderValue = self.audioRecorderValue {
            let _ = (audioRecorderValue.takenRecordedData() |> deliverOnMainQueue).start(next: { [weak self, weak view] data in
                guard let self, let view, let component = view.component else {
                    return
                }
                self.audioRecorder.set(.single(nil))

                guard let data else {
                    return
                }
                if data.duration < 0.5 {
                    HapticFeedback().error()
                } else if let waveform = data.waveform {
                    let resource = LocalFileMediaResource(fileId: Int64.random(in: Int64.min ... Int64.max), size: Int64(data.compressedData.count))

                    component.context.engine.resources.storeResourceData(id: EngineMediaResource.Id(resource.id), data: data.compressedData)
                    self.recordedAudioPreview = .audio(ChatRecordedMediaPreview.Audio(resource: resource, fileSize: Int32(data.compressedData.count), duration: Int32(data.duration), waveform: AudioWaveform(bitstream: waveform, bitsPerSample: 5)))
                    view.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.3, curve: .spring)))
                }
            })
        } else if let videoRecorderValue = self.videoRecorderValue {
            if videoRecorderValue.stopVideo() {
                self.hasRecordedVideoPreview = true
                view.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.3, curve: .spring)))
            } else {
                self.videoRecorder.set(.single(nil))
            }
        }
    }

    func discardMediaRecordingPreview(view: StoryItemSetContainerComponent.View) {
        if self.recordedAudioPreview != nil {
            self.recordedAudioPreview = nil
            self.wasRecordingDismissed = true
            view.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.3, curve: .spring)))
        } else if self.hasRecordedVideoPreview {
            self.videoRecorder.set(.single(nil))
            self.hasRecordedVideoPreview = false
            self.wasRecordingDismissed = true
            view.state?.updated(transition: ComponentTransition(animation: .curve(duration: 0.3, curve: .spring)))
        }
    }

    func performShareAction(view: StoryItemSetContainerComponent.View) {
        guard let component = view.component else {
            return
        }
        guard let controller = component.controller() else {
            return
        }
        let focusedItem = component.slice.item
        guard let peerId = focusedItem.peerId else {
            return
        }

        if focusedItem.storyItem.isForwardingDisabled {
            let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: component.theme)
            let actionSheet = ActionSheetController(presentationData: presentationData)

            actionSheet.setItemGroups([
                ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: presentationData.strings.Story_Context_CopyLink, color: .accent, action: { [weak self, weak view, weak actionSheet] in
                        actionSheet?.dismissAnimated()

                        guard let self, let view else {
                            return
                        }
                        self.performCopyLinkAction(view: view)
                    })
                ]),
                ActionSheetItemGroup(items: [
                    ActionSheetButtonItem(title: presentationData.strings.Common_Cancel, color: .accent, font: .bold, action: { [weak actionSheet] in
                        actionSheet?.dismissAnimated()
                    })
                ])
            ])

            actionSheet.dismissed = { [weak self, weak view] _ in
                guard let self, let view else {
                    return
                }
                self.actionSheet = nil
                view.updateIsProgressPaused()
            }
            self.actionSheet = actionSheet
            view.updateIsProgressPaused()

            component.presentController(actionSheet, nil)
        } else {
            var preferredAction: ShareControllerPreferredAction?
            if focusedItem.storyItem.isPublic && !component.slice.effectivePeer.isService {
                preferredAction = .custom(action: ShareControllerAction(title: component.strings.Story_Context_CopyLink, action: {
                    let _ = ((component.context.engine.messages.exportStoryLink(peerId: peerId, id: focusedItem.storyItem.id))
                             |> deliverOnMainQueue).start(next: { link in
                        if let link {
                            UIPasteboard.general.string = link

                            let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: component.theme)
                            component.presentController(UndoOverlayController(
                                presentationData: presentationData,
                                content: .linkCopied(title: nil, text: presentationData.strings.Story_ToastLinkCopied),
                                elevatedLayout: false,
                                animateInAsReplacement: false,
                                action: { _ in return false }
                            ), nil)
                        }
                    })
                }))
            }

            let shareController = component.context.sharedContext.makeShareScreen(context: component.context, params: ShareControllerParams(
                subject: .media(AnyMediaReference.standalone(media: TelegramMediaStory(storyId: EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id), isMention: false)), nil),
                preferredAction: preferredAction ?? .default,
                externalShare: false,
                forceTheme: defaultDarkColorPresentationTheme,
                dismissed: { [weak self, weak view] _ in
                    guard let self, let view else {
                        return
                    }
                    self.shareController = nil
                    view.updateIsProgressPaused()
                },
                completed: { [weak view] peerIds in
                    guard let view, let component = view.component else {
                        return
                    }

                    let _ = (component.context.engine.data.get(
                        EngineDataList(
                            peerIds.map(TelegramEngine.EngineData.Item.Peer.Peer.init)
                        )
                    )
                    |> deliverOnMainQueue).start(next: { [weak view] peerList in
                        guard let view, let component = view.component else {
                            return
                        }

                        let peers = peerList.compactMap { $0 }
                        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                        let text: String
                        var savedMessages = false
                        if peerIds.count == 1, let peerId = peerIds.first, peerId == component.context.account.peerId {
                            text = presentationData.strings.Conversation_StoryForwardTooltip_SavedMessages_One
                            savedMessages = true
                        } else {
                            if peers.count == 1, let peer = peers.first {
                                var peerName = peer.id == component.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                peerName = peerName.replacingOccurrences(of: "**", with: "")
                                text = presentationData.strings.Conversation_StoryForwardTooltip_Chat_One(peerName).string
                            } else if peers.count == 2, let firstPeer = peers.first, let secondPeer = peers.last {
                                var firstPeerName = firstPeer.id == component.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : firstPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                firstPeerName = firstPeerName.replacingOccurrences(of: "**", with: "")
                                var secondPeerName = secondPeer.id == component.context.account.peerId ? presentationData.strings.DialogList_SavedMessages : secondPeer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                secondPeerName = secondPeerName.replacingOccurrences(of: "**", with: "")
                                text = presentationData.strings.Conversation_StoryForwardTooltip_TwoChats_One(firstPeerName, secondPeerName).string
                            } else if let peer = peers.first {
                                var peerName = peer.displayTitle(strings: presentationData.strings, displayOrder: presentationData.nameDisplayOrder)
                                peerName = peerName.replacingOccurrences(of: "**", with: "")
                                text = presentationData.strings.Conversation_StoryForwardTooltip_ManyChats_One(peerName, "\(peers.count - 1)").string
                            } else {
                                text = ""
                            }
                        }

                        if let controller = component.controller() {
                            let context = component.context
                            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                            controller.present(UndoOverlayController(
                                presentationData: presentationData,
                                content: .forward(savedMessages: savedMessages, text: text),
                                elevatedLayout: false,
                                animateInAsReplacement: false,
                                action: { [weak controller] action in
                                    if savedMessages, action == .info {
                                        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: context.account.peerId))
                                        |> deliverOnMainQueue).start(next: { peer in
                                            guard let controller, let peer else {
                                                return
                                            }
                                            guard let navigationController = controller.navigationController as? NavigationController else {
                                                return
                                            }
                                            context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peer), forceOpenChat: true))
                                        })
                                    }
                                    return false
                                }
                            ), in: .current)
                        }
                    })
                },
                shareStory: { [weak view] in
                    guard let view else {
                        return
                    }
                    view.openStoryEditing(repost: true)
                }
            ))

            self.shareController = shareController
            view.updateIsProgressPaused()

            controller.present(shareController, in: .window(.root))
        }
    }

    func performPaidMessageAction(view: StoryItemSetContainerComponent.View, minStars: Int? = nil) {
        Task { @MainActor [weak view, weak self] in
            guard let self else {
                return
            }

            guard let view else {
                return
            }
            guard let component = view.component else {
                return
            }
            guard let controller = component.controller() else {
                return
            }
            guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
                return
            }
            let focusedItem = component.slice.item
            guard let peerId = focusedItem.peerId else {
                return
            }

            var inputText = NSAttributedString(string: "")
            switch inputPanelView.getSendMessageInput() {
            case let .text(text):
                inputText = text
            }

            guard let visibleItemView = view.visibleItems[component.slice.item.id]?.view.view as? StoryItemContentComponent.View else {
                return
            }

            var minAmount: Int64 = 1
            if let minMessagePrice = visibleItemView.liveChatState?.minMessagePrice {
                minAmount = minMessagePrice
            }

            var currentAmount: Int? = (self.currentLiveStreamMessageStars?.value).flatMap { Int($0) }
            if let minStars {
                if let currentAmountValue = currentAmount {
                    currentAmount = max(currentAmountValue, minStars)
                } else {
                    currentAmount = minStars
                }
            }

            let initialData = await ChatSendStarsScreen.initialDataLiveStreamMessage(
                context: component.context,
                peerId: peerId,
                text: inputText,
                minAmount: Int(minAmount),
                currentAmount: currentAmount,
                completion: { [weak self, weak view] amount, _ in
                    guard let self, let view else {
                        return
                    }

                    self.currentLiveStreamMessageStars = StarsAmount(value: amount, nanos: 0)
                    view.state?.updated(transition: .spring(duration: 0.4))
                }
            ).get()
            if let initialData {
                controller.push(ChatSendStarsScreen(
                    context: component.context,
                    initialData: initialData,
                    theme: component.theme
                ))
            }
        }
    }

    func performShareTextAction(view: StoryItemSetContainerComponent.View, text: String) {
        guard let component = view.component else {
            return
        }
        guard let controller = component.controller() else {
            return
        }

        let theme = component.theme
        let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })

        let shareController = component.context.sharedContext.makeShareScreen(context: component.context, params: ShareControllerParams(subject: .text(text), externalShare: true, updatedPresentationData: updatedPresentationData, dismissed: { [weak self, weak view] _ in
            guard let self, let view else {
                return
            }
            self.shareController = nil
            view.updateIsProgressPaused()
        }))

        self.shareController = shareController
        view.updateIsProgressPaused()

        controller.present(shareController, in: .window(.root))
    }

    func performTranslateTextAction(view: StoryItemSetContainerComponent.View, text: String, entities: [MessageTextEntity]) {
        guard let component = view.component else {
            return
        }

        let _ = (component.context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self, weak view] sharedData in
            guard let self, let view else {
                return
            }
            let peer = component.slice.effectivePeer

            let _ = self

            let translationSettings: TranslationSettings
            if let current = sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) {
                translationSettings = current
            } else {
                translationSettings = TranslationSettings.defaultSettings
            }

            var showTranslateIfTopical = false
            if case let .channel(channel) = peer, !(channel.addressName ?? "").isEmpty {
                showTranslateIfTopical = true
            }

            let (_, language) = canTranslateText(context: component.context, text: text, showTranslate: translationSettings.showTranslate, showTranslateIfTopical: showTranslateIfTopical, ignoredLanguages: translationSettings.ignoredLanguages)

            let _ = ApplicationSpecificNotice.incrementTranslationSuggestion(accountManager: component.context.sharedContext.accountManager, timestamp: Int32(Date().timeIntervalSince1970)).start()

            Task { @MainActor [weak self, weak view] in
                guard let self, let view, let component = view.component else {
                    return
                }
                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                let translateController = await TextProcessingScreen(
                    context: component.context,
                    theme: defaultDarkPresentationTheme,
                    mode: .translate(fromLanguage: language, applyResult: nil),
                    inputText: .plain(text: text, entities: entities),
                    copyResult: { [weak view] text in
                        guard let component = view?.component else {
                            return
                        }
                        storeComposedRichMessageInPasteboard(text)
                        component.controller()?.present(UndoOverlayController(presentationData: presentationData, content: .copy(text: presentationData.strings.Conversation_TextCopied), elevatedLayout: true, animateInAsReplacement: false, action: { _ in return false }), in: .window(.root))
                    },
                    translateChat: nil
                )

                self.actionSheet = translateController
                view.updateIsProgressPaused()

                translateController.wasDismissed = { [weak self, weak view] in
                    guard let self, let view else {
                        return
                    }
                    self.actionSheet = nil
                    view.updateIsProgressPaused()
                }

                component.controller()?.present(translateController, in: .window(.root))
            }
        })
    }

    func performLookupTextAction(view: StoryItemSetContainerComponent.View, text: String) {
        guard let component = view.component else {
            return
        }
        let controller = UIReferenceLibraryViewController(term: text)
        if let window = component.controller()?.view.window {
            controller.popoverPresentationController?.sourceView = window
            controller.popoverPresentationController?.sourceRect = CGRect(origin: CGPoint(x: window.bounds.width / 2.0, y: window.bounds.size.height - 1.0), size: CGSize(width: 1.0, height: 1.0))
            window.rootViewController?.present(controller, animated: true)

            final class DeinitWatcher: NSObject {
                let f: () -> Void

                init(_ f: @escaping () -> Void) {
                    self.f = f
                }

                deinit {
                    f()
                }
            }

            self.lookupController = controller
            view.updateIsProgressPaused()

            objc_setAssociatedObject(controller, &ObjCKey_DeinitWatcher, DeinitWatcher { [weak self, weak view] in
                guard let self, let view else {
                    return
                }

                self.lookupController = nil
                view.updateIsProgressPaused()
            }, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }

    func performCopyLinkAction(view: StoryItemSetContainerComponent.View) {
        guard let component = view.component else {
            return
        }

        let _ = (component.context.engine.messages.exportStoryLink(peerId: component.slice.effectivePeer.id, id: component.slice.item.storyItem.id)
        |> deliverOnMainQueue).start(next: { [weak view] link in
            guard let view, let component = view.component else {
                return
            }
            if let link {
                UIPasteboard.general.string = link

                let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: component.theme)
                component.presentController(UndoOverlayController(
                    presentationData: presentationData,
                    content: .linkCopied(title: nil, text: presentationData.strings.Story_ToastLinkCopied),
                    elevatedLayout: false,
                    animateInAsReplacement: false,
                    action: { _ in return false }
                ), nil)
            }
        })
    }

    private func clearInputText(view: StoryItemSetContainerComponent.View) {
        guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
            return
        }
        inputPanelView.clearSendMessageInput(updateState: true)

        guard let component = view.component else {
            return
        }
        let focusedItem = component.slice.item
        guard let peerId = focusedItem.peerId else {
            return
        }
        component.storyItemSharedState.replyDrafts.removeValue(forKey: EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id))
    }

    enum AttachMenuSubject {
        case `default`
    }

    func presentAttachmentMenu(
        view: StoryItemSetContainerComponent.View,
        subject: AttachMenuSubject
    ) {
        guard let component = view.component else {
            return
        }
        let focusedItem = component.slice.item
        guard let peerId = focusedItem.peerId else {
            return
        }
        let focusedStoryId = EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id)
        guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
            return
        }

        var inputText = NSAttributedString(string: "")
        switch inputPanelView.getSendMessageInput() {
        case let .text(text):
            inputText = text
        }

        let _ = (component.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)
        )
        |> deliverOnMainQueue).start(next: { [weak self, weak view] peer in
            guard let self, let view, let component = view.component else {
                return
            }
            guard let peer else {
                return
            }

            let inputIsActive = !"".isEmpty

            self.currentInputMode = .text
            view.endEditing(true)

            var banSendText: (Int32, Bool)?
            var bannedSendPhotos: (Int32, Bool)?
            var bannedSendVideos: (Int32, Bool)?
            var bannedSendFiles: (Int32, Bool)?

            let _ = bannedSendFiles

            var canSendPolls = true
            if case let .user(peer) = peer, peer.botInfo == nil {
                canSendPolls = false
            } else if case .secretChat = peer {
                canSendPolls = false
            } else if case let .channel(channel) = peer {
                if let value = channel.hasBannedPermission(.banSendPhotos) {
                    bannedSendPhotos = value
                }
                if let value = channel.hasBannedPermission(.banSendVideos) {
                    bannedSendVideos = value
                }
                if let value = channel.hasBannedPermission(.banSendFiles) {
                    bannedSendFiles = value
                }
                if let value = channel.hasBannedPermission(.banSendText) {
                    banSendText = value
                }
                if channel.hasBannedPermission(.banSendPolls) != nil {
                    canSendPolls = false
                }
            } else if case let .legacyGroup(group) = peer {
                if group.hasBannedPermission(.banSendPhotos) {
                    bannedSendPhotos = (Int32.max, false)
                }
                if group.hasBannedPermission(.banSendVideos) {
                    bannedSendVideos = (Int32.max, false)
                }
                if group.hasBannedPermission(.banSendFiles) {
                    bannedSendFiles = (Int32.max, false)
                }
                if group.hasBannedPermission(.banSendText) {
                    banSendText = (Int32.max, false)
                }
                if group.hasBannedPermission(.banSendPolls) {
                    canSendPolls = false
                }
            }

            var availableButtons: [AttachmentButtonType] = [.gallery, .file]
            if banSendText == nil {
                availableButtons.append(.location)
                availableButtons.append(.contact)
            }
            if canSendPolls {
                availableButtons.insert(.poll, at: max(0, availableButtons.count - 1))
            }

            let isScheduledMessages = !"".isEmpty

            var peerType: AttachMenuBots.Bot.PeerFlags = []
            if case let .user(user) = peer {
                if let _ = user.botInfo {
                    peerType.insert(.bot)
                } else {
                    peerType.insert(.user)
                }
            } else if case .legacyGroup = peer {
                peerType = .group
            } else if case let .channel(channel) = peer {
                if case .broadcast = channel.info {
                    peerType = .channel
                } else {
                    peerType = .group
                }
            }

            let buttons: Signal<([AttachmentButtonType], [AttachmentButtonType], AttachmentButtonType?), NoError>
            if !isScheduledMessages {
                buttons = component.context.engine.messages.attachMenuBots()
                |> map { attachMenuBots in
                    var buttons = availableButtons
                    var allButtons = availableButtons
                    var initialButton: AttachmentButtonType?
                    switch subject {
                    case .default:
                        initialButton = .gallery
                    /*case .edit:
                        break
                    case .gift:
                        initialButton = .gift*/
                    }

                    if !"".isEmpty {
                        for bot in attachMenuBots.reversed() {
                            var peerType = peerType
                            if bot.peer.id == peer.id {
                                peerType.insert(.sameBot)
                                peerType.remove(.bot)
                            }
                            let button: AttachmentButtonType = .app(bot)
                            if !bot.peerTypes.intersection(peerType).isEmpty {
                                buttons.insert(button, at: 1)

                                /*if case let .bot(botId, _, _) = subject {
                                 if initialButton == nil && bot.peer.id == botId {
                                 initialButton = button
                                 }
                                 }*/
                            }
                            allButtons.insert(button, at: 1)
                        }
                    }

                    return (buttons, allButtons, initialButton)
                }
            } else {
                buttons = .single((availableButtons, availableButtons, .gallery))
            }

            let dataSettings = component.context.sharedContext.accountManager.transaction { transaction -> GeneratedMediaStoreSettings in
                let entry = transaction.getSharedData(ApplicationSpecificSharedDataKeys.generatedMediaStoreSettings)?.get(GeneratedMediaStoreSettings.self)
                return entry ?? GeneratedMediaStoreSettings.defaultSettings
            }

            let premiumConfiguration = PremiumConfiguration.with(appConfiguration: component.context.currentAppConfiguration.with { $0 })
            let premiumGiftOptions: [CachedPremiumGiftOption]
            if !premiumConfiguration.isPremiumDisabled && premiumConfiguration.showPremiumGiftInAttachMenu, case let .user(user) = peer, !user.isPremium && !user.isDeleted && user.botInfo == nil && !user.flags.contains(.isSupport) {
                premiumGiftOptions = []//self.presentationInterfaceState.premiumGiftOptions
                //TODO:premium gift options
            } else {
                premiumGiftOptions = []
            }

            let _ = combineLatest(queue: Queue.mainQueue(), buttons, dataSettings).start(next: { [weak self, weak view] buttonsAndInitialButton, dataSettings in
                guard let self, let view, let component = view.component else {
                    return
                }

                var (buttons, allButtons, initialButton) = buttonsAndInitialButton
                if !premiumGiftOptions.isEmpty {
                    buttons.insert(.gift, at: 1)
                }
                let _ = allButtons

                guard let initialButton = initialButton else {
                    return
                }

                let currentMediaController = Atomic<MediaPickerScreenImpl?>(value: nil)
                let currentFilesController = Atomic<AttachmentFileController?>(value: nil)
                let currentLocationController = Atomic<LocationPickerController?>(value: nil)

                let theme = component.theme
                let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })

                let attachmentController = AttachmentController(
                    context: component.context,
                    updatedPresentationData: updatedPresentationData,
                    style: .glass,
                    chatLocation: .peer(id: peer.id),
                    buttons: buttons,
                    initialButton: initialButton
                )
                attachmentController.didDismiss = { [weak self, weak view] in
                    guard let self, let view else {
                        return
                    }
                    self.attachmentController = nil
                    view.updateIsProgressPaused()
                }
                attachmentController.getSourceRect = { [weak view] in
                    guard let view else {
                        return nil
                    }
                    guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
                        return nil
                    }
                    guard let attachmentButtonView = inputPanelView.getAttachmentButtonView() else {
                        return nil
                    }
                    return attachmentButtonView.convert(attachmentButtonView.bounds, to: nil)
                }
                attachmentController.requestController = { [weak self, weak view, weak attachmentController] type, completion in
                    guard let self, let view, let component = view.component else {
                        return true
                    }
                    switch type {
                    case .gallery:
                        self.controllerNavigationDisposable.set(nil)
                        let existingController = currentMediaController.with { $0 }
                        if let controller = existingController {
                            completion(controller, controller.mediaPickerContext)
                            controller.prepareForReuse()
                            return true
                        }
                        self.presentMediaPicker(
                            view: view,
                            peer: peer,
                            replyToMessageId: nil,
                            replyToStoryId: focusedStoryId,
                            saveEditedPhotos: dataSettings.storeEditedPhotos,
                            bannedSendPhotos: bannedSendPhotos,
                            bannedSendVideos: bannedSendVideos,
                            present: { controller, mediaPickerContext in
                                let _ = currentMediaController.swap(controller)
                                if !inputText.string.isEmpty {
                                    mediaPickerContext?.setCaption(inputText)
                                }
                                completion(controller, mediaPickerContext)
                            }, updateMediaPickerContext: { [weak attachmentController] mediaPickerContext in
                                attachmentController?.mediaPickerContext = mediaPickerContext
                            }, completion: { [weak self, weak view] signals, silentPosting, scheduleTime, parameters, getAnimatedTransitionSource, completion in
                                guard let self, let view else {
                                    return
                                }
                                if !inputText.string.isEmpty {
                                    self.clearInputText(view: view)
                                }
                                self.enqueueMediaMessages(view: view, peer: peer, replyToMessageId: nil, replyToStoryId: focusedStoryId, signals: signals, silentPosting: silentPosting, scheduleTime: scheduleTime, parameters: parameters, getAnimatedTransitionSource: getAnimatedTransitionSource, completion: completion)
                            }, preparedCompletion: { [weak self, weak view] messages, silentPosting, scheduleTime, parameters, getAnimatedTransitionSource, completion in
                                guard let self, let view else {
                                    return
                                }
                                if !inputText.string.isEmpty {
                                    self.clearInputText(view: view)
                                }
                                self.enqueuePreparedMediaMessages(view: view, peer: peer, replyToMessageId: nil, replyToStoryId: focusedStoryId, messages: messages, silentPosting: silentPosting, scheduleTime: scheduleTime, parameters: parameters, getAnimatedTransitionSource: getAnimatedTransitionSource, completion: completion)
                            }
                        )
                        return true
                    case .file:
                        self.controllerNavigationDisposable.set(nil)
                        let existingController = currentFilesController.with { $0 }
                        if let controller = existingController as? AttachmentContainable, let mediaPickerContext = controller.mediaPickerContext {
                            completion(controller, mediaPickerContext)
                            controller.prepareForReuse()
                            return true
                        }
                        let theme = component.theme
                        let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })

                        let controller = component.context.sharedContext.makeAttachmentFileController(context: component.context, updatedPresentationData: updatedPresentationData, audio: false, bannedSendMedia: bannedSendFiles, presentGallery: { [weak self, weak view, weak attachmentController] in
                            guard let self, let view else {
                                return
                            }
                            attachmentController?.dismiss(animated: true)
                            self.presentFileGallery(view: view, peer: peer, replyMessageId: nil, replyToStoryId: focusedStoryId)
                        }, presentFiles: { [weak self, weak view, weak attachmentController] in
                            guard let self, let view else {
                                return
                            }
                            attachmentController?.dismiss(animated: true)
                            self.presentICloudFileGallery(view: view, peer: peer, replyMessageId: nil, replyToStoryId: focusedStoryId)
                        }, presentDocumentScanner: nil, send: { [weak view, weak self] mediaReferences, _, _, _ in
                            guard let view, let component = view.component else {
                                return
                            }
                            var messageAttributes: [EngineMessage.Attribute] = []
                            if let sendPaidMessageStars = component.slice.additionalPeerData.sendPaidMessageStars {
                                messageAttributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
                            }
                            let message: EnqueueMessage = .message(text: "", attributes: messageAttributes, inlineStickers: [:], mediaReference: mediaReferences.first!, threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                            let _ = (enqueueMessages(account: component.context.account, peerId: peer.id, messages: [message.withUpdatedReplyToMessageId(nil)])
                            |> deliverOnMainQueue).start(next: { [weak self, weak view] messageIds in
                                if let self, let view {
                                    Queue.mainQueue().after(0.3) {
                                        self.presentMessageSentTooltip(view: view, peer: peer, messageId: messageIds.first.flatMap { $0 })
                                    }
                                }
                            })
                        })
                        let _ = currentFilesController.swap(controller)
                        if let controller = controller as? AttachmentContainable, let mediaPickerContext = controller.mediaPickerContext {
                            completion(controller, mediaPickerContext)
                        }
                        return true
                    case .location:
                        self.controllerNavigationDisposable.set(nil)
                        let existingController = currentLocationController.with { $0 }
                        if let controller = existingController {
                            completion(controller, controller.mediaPickerContext)
                            controller.prepareForReuse()
                            return true
                        }
                        let selfPeerId: EnginePeer.Id
                        if case let .channel(peer) = peer, case .broadcast = peer.info {
                            selfPeerId = peer.id
                        } else if case let .channel(peer) = peer, case .group = peer.info, peer.hasPermission(.canBeAnonymous) {
                            selfPeerId = peer.id
                        } else {
                            selfPeerId = component.context.account.peerId
                        }
                        let _ = (component.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: selfPeerId))
                        |> deliverOnMainQueue).start(next: { [weak self, weak view] selfPeer in
                            guard let self, let view, let component = view.component, let selfPeer else {
                                return
                            }
                            let hasLiveLocation = peer.id.namespace != Namespaces.Peer.SecretChat && peer.id != component.context.account.peerId
                            let theme = component.theme
                            let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })
                            let controller = LocationPickerController(context: component.context, style: .glass, updatedPresentationData: updatedPresentationData, mode: .share(peer: peer, selfPeer: selfPeer, hasLiveLocation: hasLiveLocation), completion: { [weak self, weak view] location, _, _, _, _ in
                                guard let self, let view else {
                                    return
                                }
                                let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: location), threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                                self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.sendMessages(view: view, peer: peer, messages: [message])
                                })
                            })
                            completion(controller, controller.mediaPickerContext)

                            let _ = currentLocationController.swap(controller)
                        })
                        return true
                    case .contact:
                        let theme = component.theme
                        let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })
                        let contactsController = component.context.sharedContext.makeContactSelectionController(ContactSelectionControllerParams(context: component.context, updatedPresentationData: updatedPresentationData, title: { $0.Contacts_Title }, displayDeviceContacts: true, multipleSelection: .always))
                        contactsController.presentScheduleTimePicker = { [weak self, weak view] completion in
                            guard let self, let view else {
                                return
                            }
                            self.presentScheduleTimePicker(view: view, peer: peer, completion: completion)
                        }
                        contactsController.navigationPresentation = .modal
                        if let contactsController = contactsController as? AttachmentContainable, let mediaPickerContext = contactsController.mediaPickerContext {
                            completion(contactsController, mediaPickerContext)
                        }
                        self.controllerNavigationDisposable.set((contactsController.result
                        |> deliverOnMainQueue).start(next: { [weak self, weak view] peers in
                            guard let self, let view, let (peers, _, silent, scheduleTime, text, _) = peers else {
                                return
                            }

                            let targetPeer = peer

                            var textEnqueueMessage: EnqueueMessage?
                            if let text = text, text.length > 0 {
                                var attributes: [EngineMessage.Attribute] = []
                                let entities = generateTextEntities(text.string, enabledTypes: .all, currentEntities: generateChatInputTextEntities(text))
                                if !entities.isEmpty {
                                    attributes.append(TextEntitiesMessageAttribute(entities: entities))
                                }
                                textEnqueueMessage = .message(text: text.string, attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                            }
                            if peers.count > 1 {
                                var enqueueMessages: [EnqueueMessage] = []
                                if let textEnqueueMessage = textEnqueueMessage {
                                    enqueueMessages.append(textEnqueueMessage)
                                }
                                for peer in peers {
                                    var media: TelegramMediaContact?
                                    switch peer {
                                    case let .peer(contact, _, _):
                                        guard case let .user(contact) = contact, let phoneNumber = contact.phone else {
                                            continue
                                        }
                                        let contactData = DeviceContactExtendedData(basicData: DeviceContactBasicData(firstName: contact.firstName ?? "", lastName: contact.lastName ?? "", phoneNumbers: [DeviceContactPhoneNumberData(label: "_$!<Mobile>!$_", value: phoneNumber)]), middleName: "", prefix: "", suffix: "", organization: "", jobTitle: "", department: "", emailAddresses: [], urls: [], addresses: [], birthdayDate: nil, socialProfiles: [], instantMessagingProfiles: [], note: "")

                                        let phone = contactData.basicData.phoneNumbers[0].value
                                        media = TelegramMediaContact(firstName: contactData.basicData.firstName, lastName: contactData.basicData.lastName, phoneNumber: phone, peerId: contact.id, vCardData: nil)
                                    case let .deviceContact(_, basicData):
                                        guard !basicData.phoneNumbers.isEmpty else {
                                            continue
                                        }
                                        let contactData = DeviceContactExtendedData(basicData: basicData, middleName: "", prefix: "", suffix: "", organization: "", jobTitle: "", department: "", emailAddresses: [], urls: [], addresses: [], birthdayDate: nil, socialProfiles: [], instantMessagingProfiles: [], note: "")

                                        let phone = contactData.basicData.phoneNumbers[0].value
                                        media = TelegramMediaContact(firstName: contactData.basicData.firstName, lastName: contactData.basicData.lastName, phoneNumber: phone, peerId: nil, vCardData: nil)
                                    }

                                    if let media = media {
                                        let message = EnqueueMessage.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                                        enqueueMessages.append(message)
                                    }
                                }

                                self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self] in
                                    guard let self else {
                                        return
                                    }
                                    self.sendMessages(view: view, peer: peer, messages: enqueueMessages, silentPosting: silent, scheduleTime: scheduleTime)
                                })
                            } else if let peer = peers.first {
                                let dataSignal: Signal<(EnginePeer?, DeviceContactExtendedData?), NoError>
                                switch peer {
                                case let .peer(contact, _, _):
                                    guard case let .user(contact) = contact, let phoneNumber = contact.phone else {
                                        return
                                    }
                                    let contactData = DeviceContactExtendedData(basicData: DeviceContactBasicData(firstName: contact.firstName ?? "", lastName: contact.lastName ?? "", phoneNumbers: [DeviceContactPhoneNumberData(label: "_$!<Mobile>!$_", value: phoneNumber)]), middleName: "", prefix: "", suffix: "", organization: "", jobTitle: "", department: "", emailAddresses: [], urls: [], addresses: [], birthdayDate: nil, socialProfiles: [], instantMessagingProfiles: [], note: "")
                                    let context = component.context
                                    dataSignal = (component.context.sharedContext.contactDataManager?.basicData() ?? .single([:]))
                                    |> take(1)
                                    |> mapToSignal { basicData -> Signal<(EnginePeer?,  DeviceContactExtendedData?), NoError> in
                                        var stableId: String?
                                        let queryPhoneNumber = formatPhoneNumber(context: context, number: phoneNumber)
                                        outer: for (id, data) in basicData {
                                            for phoneNumber in data.phoneNumbers {
                                                if formatPhoneNumber(context: context, number: phoneNumber.value) == queryPhoneNumber {
                                                    stableId = id
                                                    break outer
                                                }
                                            }
                                        }

                                        if let stableId = stableId {
                                            return (context.sharedContext.contactDataManager?.extendedData(stableId: stableId) ?? .single(nil))
                                            |> take(1)
                                            |> map { extendedData -> (EnginePeer?,  DeviceContactExtendedData?) in
                                                return (EnginePeer(contact), extendedData)
                                            }
                                        } else {
                                            return .single((EnginePeer(contact), contactData))
                                        }
                                    }
                                case let .deviceContact(id, _):
                                    dataSignal = (component.context.sharedContext.contactDataManager?.extendedData(stableId: id) ?? .single(nil))
                                    |> take(1)
                                    |> map { extendedData -> (EnginePeer?,  DeviceContactExtendedData?) in
                                        return (nil, extendedData)
                                    }
                                }
                                self.controllerNavigationDisposable.set((dataSignal
                                |> deliverOnMainQueue).start(next: { [weak self, weak view] peerAndContactData in
                                    guard let self, let view, let contactData = peerAndContactData.1, contactData.basicData.phoneNumbers.count != 0 else {
                                        return
                                    }
                                    if contactData.isPrimitive {
                                        let phone = contactData.basicData.phoneNumbers[0].value
                                        let media = TelegramMediaContact(firstName: contactData.basicData.firstName, lastName: contactData.basicData.lastName, phoneNumber: phone, peerId: peerAndContactData.0?.id, vCardData: nil)
                                        var enqueueMessages: [EnqueueMessage] = []
                                        if let textEnqueueMessage = textEnqueueMessage {
                                            enqueueMessages.append(textEnqueueMessage)
                                        }
                                        enqueueMessages.append(.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))

                                        self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self] in
                                            guard let self else {
                                                return
                                            }
                                            self.sendMessages(view: view, peer: targetPeer, messages: enqueueMessages, silentPosting: silent, scheduleTime: scheduleTime)
                                        })
                                    } else {
                                        let contactController = component.context.sharedContext.makeDeviceContactInfoController(context: ShareControllerAppAccountContext(context: component.context), environment: ShareControllerAppEnvironment(sharedContext: component.context.sharedContext), subject: .filter(peer: peerAndContactData.0, contactId: nil, contactData: contactData, completion: { [weak self, weak view] peer, contactData in
                                            guard let self, let view else {
                                                return
                                            }
                                            if contactData.basicData.phoneNumbers.isEmpty {
                                                return
                                            }
                                            let phone = contactData.basicData.phoneNumbers[0].value
                                            if let vCardData = contactData.serializedVCard() {
                                                let media = TelegramMediaContact(firstName: contactData.basicData.firstName, lastName: contactData.basicData.lastName, phoneNumber: phone, peerId: peer?.id, vCardData: vCardData)

                                                var enqueueMessages: [EnqueueMessage] = []
                                                if let textEnqueueMessage = textEnqueueMessage {
                                                    enqueueMessages.append(textEnqueueMessage)
                                                }
                                                enqueueMessages.append(.message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: media), threadId: nil, replyToMessageId: nil, replyToStoryId: focusedStoryId, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []))

                                                self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self] in
                                                    guard let self else {
                                                        return
                                                    }
                                                    self.sendMessages(view: view, peer: targetPeer, messages: enqueueMessages, silentPosting: silent, scheduleTime: scheduleTime)
                                                })
                                            }
                                        }), completed: nil, cancelled: nil)
                                        component.controller()?.push(contactController)
                                    }
                                }))
                            }
                        }))
                        return true
                    case .gift:
                        break
                    case let .app(bot):
                        let _ = bot
                    default:
                        break
                    }
                    return true
                }
                let present = { [weak self, weak view] in
                    guard let self, let view, let controller = view.component?.controller() else {
                        return
                    }
                    attachmentController.navigationPresentation = .flatModal
                    controller.push(attachmentController)
                    self.attachmentController = attachmentController
                    view.updateIsProgressPaused()
                }

                if inputIsActive {
                    Queue.mainQueue().after(0.15, {
                        present()
                    })
                } else {
                    present()
                }
            })
        })
    }

    private func presentMediaPicker(
        view: StoryItemSetContainerComponent.View,
        peer: EnginePeer,
        replyToMessageId: EngineMessage.Id?,
        replyToStoryId: EngineStoryId?,
        subject: MediaPickerScreenImpl.Subject = .assets(nil, .default),
        saveEditedPhotos: Bool,
        bannedSendPhotos: (Int32, Bool)?,
        bannedSendVideos: (Int32, Bool)?,
        present: @escaping (MediaPickerScreenImpl, AttachmentMediaPickerContext?) -> Void,
        updateMediaPickerContext: @escaping (AttachmentMediaPickerContext?) -> Void,
        completion: @escaping ([Any], Bool, Int32?, ChatSendMessageActionSheetController.SendParameters?, @escaping (String) -> UIView?, @escaping () -> Void) -> Void,
        preparedCompletion: ((Signal<[LegacyAssetPickerEnqueueMessage], Void>, Bool, Int32?, ChatSendMessageActionSheetController.SendParameters?, @escaping (String) -> UIView?, @escaping () -> Void) -> Void)? = nil
    ) {
        guard let component = view.component else {
            return
        }
        let theme = component.theme
        let controller = MediaPickerScreenImpl(context: component.context, updatedPresentationData: (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) }), style: .glass, peer: peer, threadTitle: nil, chatLocation: .peer(id: peer.id), bannedSendPhotos: bannedSendPhotos, bannedSendVideos: bannedSendVideos, subject: subject, saveEditedPhotos: saveEditedPhotos)
        let mediaPickerContext = controller.mediaPickerContext
        controller.opensChatCameraWithHolder = true
        controller.openCamera = { [weak self, weak view] cameraView in
            guard let self, let view else {
                (cameraView as? CameraHolder)?.restore()
                return
            }
            if let cameraView = cameraView as? TGAttachmentCameraView {
                self.openCamera(view: view, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, cameraView: cameraView)
            } else if let cameraHolder = cameraView as? CameraHolder {
                if view.component?.context.routesToChatMediaEditorV2(.storyReplyCamera) ?? false {
                    self.openCamera(view: view, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, cameraView: nil, cameraHolder: cameraHolder)
                } else {
                    cameraHolder.restore()
                    self.openCamera(view: view, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, cameraView: nil)
                }
            } else if cameraView == nil && (view.component?.context.routesToChatMediaEditorV2(.storyReplyCamera) ?? false) {
                self.openCamera(view: view, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, cameraView: nil)
            }
        }
        controller.presentSchedulePicker = { [weak self, weak view] media, done in
            guard let self, let view else {
                return
            }
            self.presentScheduleTimePicker(view: view, peer: peer, style: media ? .media : .default, completion: { time, repeatPeriod, silentPosting in
                done(time, silentPosting)
            })
        }
        controller.presentTimerPicker = { [weak self, weak view] done in
            guard let self, let view else {
                return
            }
            self.presentTimerPicker(view: view, peer: peer, style: .media, completion: { time in
                done(time)
            })
        }
        controller.getCaptionPanelView = { [weak self, weak controller, weak view] in
            guard let self, let view, let controller else {
                return nil
            }
            return self.getCaptionPanelView(view: view, peer: peer, mediaPicker: controller)
        }
        controller.legacyCompletion = { _, signals, silently, scheduleTime, messageEffect, getAnimatedTransitionSource, sendCompletion in
            completion(signals, silently, scheduleTime, messageEffect, getAnimatedTransitionSource, sendCompletion)
        }
        if let preparedCompletion {
            controller.preparedCompletion = { _, messages, _, silently, scheduleTime, messageEffect, getAnimatedTransitionSource, sendCompletion in
                preparedCompletion(messages, silently, scheduleTime, messageEffect, getAnimatedTransitionSource, sendCompletion)
            }
        }
        present(controller, mediaPickerContext)
    }

    private func presentFileMediaPicker(view: StoryItemSetContainerComponent.View, peer: EnginePeer, editingMedia: Bool, completion: @escaping ([Any], Bool, Int32, ChatSendMessageActionSheetController.SendParameters?) -> Void) {
        guard let component = view.component else {
            return
        }
        guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
            return
        }
        var inputText = NSAttributedString(string: "")
        switch inputPanelView.getSendMessageInput() {
        case let .text(text):
            inputText = text
        }

        let _ = (component.context.sharedContext.accountManager.transaction { transaction -> GeneratedMediaStoreSettings in
            return transaction.getSharedData(ApplicationSpecificSharedDataKeys.generatedMediaStoreSettings)?.get(GeneratedMediaStoreSettings.self) ?? GeneratedMediaStoreSettings.defaultSettings
        }
        |> deliverOnMainQueue).start(next: { [weak self, weak view] settings in
            guard let self, let view, let component = view.component, let parentController = component.controller() else {
                return
            }
            var slowModeEnabled = false
            if case let .channel(channel) = peer, channel.isRestrictedBySlowmode {
                slowModeEnabled = true
            }
            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
            let controller = fileMediaPickerController(
                context: component.context,
                updatedPresentationData: nil,
                peer: peer,
                threadTitle: nil,
                chatLocation: .peer(id: peer.id),
                isScheduledMessages: false,
                isEditingMessage: editingMedia,
                isSlowMode: slowModeEnabled,
                initialCaption: inputText,
                saveEditedPhotos: settings.storeEditedPhotos,
                customEmojiAvailable: true,
                presentSelectionLimitExceeded: { [weak view] in
                    guard let view, let component = view.component else {
                        return
                    }
                    let text: String
                    if slowModeEnabled {
                        text = presentationData.strings.Chat_SlowmodeAttachmentLimitReached
                    } else {
                        text = presentationData.strings.Chat_AttachmentLimitReached
                    }
                    component.controller()?.present(textAlertController(context: component.context, updatedPresentationData: (presentationData, .single(presentationData)), title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                },
                presentSchedulePicker: { [weak self, weak view] media, done in
                    guard let self, let view else {
                        return
                    }
                    self.presentScheduleTimePicker(view: view, peer: peer, style: media ? .media : .default, completion: { time, repeatPeriod, silentPosting in
                        done(time, silentPosting)
                    })
                },
                presentTimerPicker: { [weak self, weak view] done in
                    guard let self, let view else {
                        return
                    }
                    self.presentTimerPicker(view: view, peer: peer, style: .media, completion: { time in
                        done(time)
                    })
                },
                getCaptionPanelView: { [weak self, weak view] in
                    guard let self, let view else {
                        return nil
                    }
                    return self.getCaptionPanelView(view: view, peer: peer)
                },
                completion: completion
            )
            view.endEditing(true)
            parentController.push(controller)
        })
    }

    private func presentOldMediaPicker(view: StoryItemSetContainerComponent.View, peer: EnginePeer, replyMessageId: EngineMessage.Id?, replyToStoryId: EngineStoryId?, fileMode: Bool, editingMedia: Bool, push: @escaping (ViewController) -> Void, completion: @escaping ([Any], Bool, Int32) -> Void) {
        guard let component = view.component else {
            return
        }
        guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
            return
        }
        var inputText = NSAttributedString(string: "")
        switch inputPanelView.getSendMessageInput() {
        case let .text(text):
            inputText = text
        }

        let engine = component.context.engine
        let _ = (component.context.sharedContext.accountManager.transaction { transaction -> Signal<(GeneratedMediaStoreSettings, EngineConfiguration.SearchBots), NoError> in
            let entry = transaction.getSharedData(ApplicationSpecificSharedDataKeys.generatedMediaStoreSettings)?.get(GeneratedMediaStoreSettings.self)

            return engine.data.get(TelegramEngine.EngineData.Item.Configuration.SearchBots())
            |> map { configuration -> (GeneratedMediaStoreSettings, EngineConfiguration.SearchBots) in
                return (entry ?? GeneratedMediaStoreSettings.defaultSettings, configuration)
            }
        }
        |> switchToLatest
        |> deliverOnMainQueue).start(next: { [weak self, weak view] settings, searchBotsConfiguration in
            guard let self, let view, let component = view.component else {
                return
            }
            var selectionLimit: Int = 100
            var slowModeEnabled = false
            if case let .channel(channel) = peer, channel.isRestrictedBySlowmode {
                selectionLimit = 10
                slowModeEnabled = true
            }

            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }

            let _ = legacyAssetPicker(context: component.context, presentationData: presentationData, editingMedia: editingMedia, fileMode: fileMode, peer: peer._asPeer(), threadTitle: nil, saveEditedPhotos: settings.storeEditedPhotos, allowGrouping: true, selectionLimit: selectionLimit).start(next: { [weak self, weak view] generator in
                if let view, let component = view.component, let controller = component.controller() {
                    let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }

                    let legacyController = LegacyController(presentation: fileMode ? .navigation : .custom, theme: presentationData.theme, initialLayout: controller.currentlyAppliedLayout)
                    legacyController.navigationPresentation = .modal
                    legacyController.statusBar.statusBarStyle = presentationData.theme.rootController.statusBarStyle.style
                    legacyController.controllerLoaded = { [weak legacyController] in
                        legacyController?.view.disablesInteractiveTransitionGestureRecognizer = true
                        legacyController?.view.disablesInteractiveModalDismiss = true
                    }
                    let controller = generator(legacyController.context)

                    legacyController.bind(controller: controller)
                    legacyController.deferScreenEdgeGestures = [.top]

                    configureLegacyAssetPicker(controller, context: component.context, peer: peer._asPeer(), chatLocation: .peer(id: peer.id), initialCaption: inputText, hasSchedule: peer.id.namespace != Namespaces.Peer.SecretChat, presentWebSearch: nil, presentSelectionLimitExceeded: { [weak view] in
                        guard let view, let component = view.component else {
                            return
                        }
                        let text: String
                        if slowModeEnabled {
                            text = presentationData.strings.Chat_SlowmodeAttachmentLimitReached
                        } else {
                            text = presentationData.strings.Chat_AttachmentLimitReached
                        }
                        component.controller()?.present(textAlertController(context: component.context, updatedPresentationData: (presentationData, .single(presentationData)), title: nil, text: text, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
                    }, presentSchedulePicker: { [weak view] media, done in
                        if let strongSelf = self, let view {
                            strongSelf.presentScheduleTimePicker(view: view, peer: peer, style: media ? .media : .default, completion: { time, repeatPeriod, silentPosting in
                                 done(time, silentPosting)
                            })
                        }
                    }, presentTimerPicker: { [weak view] done in
                        if let strongSelf = self, let view {
                            strongSelf.presentTimerPicker(view: view, peer: peer, style: .media, completion: { time in
                                done(time)
                            })
                        }
                    }, getCaptionPanelView: { [weak view] in
                        guard let self, let view else {
                            return nil
                        }
                        return self.getCaptionPanelView(view: view, peer: peer)
                    })
                    controller.descriptionGenerator = legacyAssetPickerItemGenerator()
                    controller.completionBlock = { [weak legacyController] signals, silentPosting, scheduleTime in
                        if let legacyController = legacyController {
                            legacyController.dismiss(animated: true)
                            completion(signals!, silentPosting, scheduleTime)
                        }
                    }
                    controller.dismissalBlock = { [weak legacyController] in
                        if let legacyController = legacyController {
                            legacyController.dismiss(animated: true)
                        }
                    }
                    view.endEditing(true)
                    push(legacyController)
                }
            })
        })
    }

    private func presentFileGallery(view: StoryItemSetContainerComponent.View, peer: EnginePeer, replyMessageId: EngineMessage.Id?, replyToStoryId: EngineStoryId?, editingMessage: Bool = false) {
        if view.component?.context.routesToChatMediaEditorV2(.filePicker) ?? false {
            self.presentFileMediaPicker(view: view, peer: peer, editingMedia: editingMessage, completion: { [weak self, weak view] signals, silentPosting, scheduleTime, parameters in
                guard let self, let view else {
                    return
                }
                if editingMessage {
                    self.editMessageMediaWithLegacySignals(view: view, signals: signals)
                } else {
                    self.enqueueMediaMessages(view: view, peer: peer, replyToMessageId: replyMessageId, replyToStoryId: replyToStoryId, signals: signals, silentPosting: silentPosting, scheduleTime: scheduleTime > 0 ? scheduleTime : nil, parameters: parameters)
                }
            })
            return
        }
        self.presentOldMediaPicker(view: view, peer: peer, replyMessageId: replyMessageId, replyToStoryId: replyToStoryId, fileMode: true, editingMedia: editingMessage, push: { [weak view] c in
            view?.component?.controller()?.push(c)
        }, completion: { [weak self, weak view] signals, silentPosting, scheduleTime in
            guard let self, let view else {
                return
            }
            if editingMessage {
                self.editMessageMediaWithLegacySignals(view: view, signals: signals)
            } else {
                self.enqueueMediaMessages(view: view, peer: peer, replyToMessageId: replyMessageId, replyToStoryId: replyToStoryId, signals: signals, silentPosting: silentPosting, scheduleTime: scheduleTime > 0 ? scheduleTime : nil)
            }
        })
    }

    private func presentICloudFileGallery(view: StoryItemSetContainerComponent.View, peer: EnginePeer, replyMessageId: EngineMessage.Id?, replyToStoryId: EngineStoryId?) {
        guard let component = view.component else {
            return
        }
        let _ = (component.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Peer(id: component.context.account.peerId),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: false),
            TelegramEngine.EngineData.Item.Configuration.UserLimits(isPremium: true)
        )
        |> deliverOnMainQueue).start(next: { [weak self, weak view] result in
            guard let self, let view, let component = view.component else {
                return
            }
            let (accountPeer, limits, premiumLimits) = result
            let isPremium = accountPeer?.isPremium ?? false

            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }

            component.controller()?.present(legacyICloudFilePicker(theme: presentationData.theme, hasMultiselection: true, completion: { [weak self, weak view] urls in
                if let strongSelf = self, let view, !urls.isEmpty {
                    var signals: [Signal<ICloudFileDescription?, NoError>] = []
                    for url in urls {
                        signals.append(iCloudFileDescription(url))
                    }
                    strongSelf.enqueueMediaMessageDisposable.set((combineLatest(signals)
                    |> deliverOnMainQueue).start(next: { [weak view] results in
                        if let strongSelf = self, let view, let component = view.component {
                            for item in results {
                                if let item = item {
                                    if item.fileSize > Int64(premiumLimits.maxUploadFileParts) * 512 * 1024 {
                                        let controller = PremiumLimitScreen(context: component.context, subject: .files, count: 4, action: {
                                            return true
                                        })
                                        component.controller()?.push(controller)
                                        return
                                    } else if item.fileSize > Int64(limits.maxUploadFileParts) * 512 * 1024 && !isPremium {
                                        let context = component.context
                                        var replaceImpl: ((ViewController) -> Void)?
                                        let controller = PremiumLimitScreen(context: context, subject: .files, count: 2, action: {
                                            replaceImpl?(PremiumIntroScreen(context: context, source: .upload))
                                            return true
                                        })
                                        replaceImpl = { [weak controller] c in
                                            controller?.replace(with: c)
                                        }
                                        component.controller()?.push(controller)
                                        return
                                    }
                                }
                            }

                            var groupingKey: Int64?
                            var fileTypes: (music: Bool, other: Bool) = (false, false)
                            if results.count > 1 {
                                for item in results {
                                    if let item = item {
                                        let pathExtension = (item.fileName as NSString).pathExtension.lowercased()
                                        if ["mp3", "m4a"].contains(pathExtension) {
                                            fileTypes.music = true
                                        } else {
                                            fileTypes.other = true
                                        }
                                    }
                                }
                            }
                            if fileTypes.music != fileTypes.other {
                                groupingKey = Int64.random(in: Int64.min ... Int64.max)
                            }

                            var messages: [EnqueueMessage] = []
                            for item in results {
                                if let item = item {
                                    let fileId = Int64.random(in: Int64.min ... Int64.max)
                                    let mimeType = guessMimeTypeByFileExtension((item.fileName as NSString).pathExtension)
                                    var previewRepresentations: [TelegramMediaImageRepresentation] = []
                                    if mimeType.hasPrefix("image/") || mimeType == "application/pdf" || item.audioMetadata?.hasAudioArtwork == true {
                                        previewRepresentations.append(TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 320, height: 320), resource: ICloudFileResource(urlData: item.urlData, thumbnail: true), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false))
                                    }
                                    var attributes: [TelegramMediaFileAttribute] = []
                                    attributes.append(.FileName(fileName: item.fileName))
                                    if let audioMetadata = item.audioMetadata {
                                        attributes.append(.Audio(isVoice: false, duration: audioMetadata.duration, title: audioMetadata.title, performer: audioMetadata.performer, waveform: nil))
                                    }

                                    let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.LocalFile, id: fileId), partialReference: nil, resource: ICloudFileResource(urlData: item.urlData, thumbnail: false), previewRepresentations: previewRepresentations, videoThumbnails: [], immediateThumbnailData: nil, mimeType: mimeType, size: Int64(item.fileSize), attributes: attributes, alternativeRepresentations: [])
                                    let message: EnqueueMessage = .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: replyMessageId.flatMap { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }, replyToStoryId: replyToStoryId, localGroupingKey: groupingKey, correlationId: nil, bubbleUpEmojiOrStickersets: [])
                                    messages.append(message)
                                }
                                if let _ = groupingKey, messages.count % 10 == 0 {
                                    groupingKey = Int64.random(in: Int64.min ... Int64.max)
                                }
                            }

                            if !messages.isEmpty {
                                strongSelf.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self] in
                                    guard let strongSelf = self else {
                                        return
                                    }
                                    strongSelf.sendMessages(view: view, peer: peer, messages: messages)
                                })
                            }
                        }
                    }))
                }
            }), in: .window(.root))
        })
    }

    func presentMediaPasteboard(view: StoryItemSetContainerComponent.View, subjects: [MediaPickerScreenImpl.Subject.Media]) {
//        guard let component = view.component else {
//            return
//        }
//        let focusedItem = component.slice.item
//        guard let peerId = focusedItem.peerId else {
//            return
//        }
//        let focusedStoryId = EngineStoryId(peerId: peerId, id: focusedItem.storyItem.id)
//        guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
//            return
//        }
//
//        var inputText = NSAttributedString(string: "")
//        switch inputPanelView.getSendMessageInput() {
//        case let .text(text):
//            inputText = text
//        }
//
//        let peer = component.slice.effectivePeer
//        let theme = defaultDarkPresentationTheme
//        let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })
//        let controller = mediaPasteboardScreen(
//            context: component.context,
//            updatedPresentationData: updatedPresentationData,
//            peer: peer,
//            subjects: subjects,
//            presentMediaPicker: { [weak self] subject, saveEditedPhotos, bannedSendPhotos, bannedSendVideos, present in
//                if let self {
//                    self.presentMediaPicker(
//                        view: view,
//                        peer: peer,
//                        replyToMessageId: nil,
//                        replyToStoryId: focusedStoryId,
//                        subject: subject,
//                        saveEditedPhotos: saveEditedPhotos,
//                        bannedSendPhotos: bannedSendPhotos,
//                        bannedSendVideos: bannedSendVideos,
//                        present: { controller, mediaPickerContext in
//                            if !inputText.string.isEmpty {
//                                mediaPickerContext?.setCaption(inputText)
//                            }
//                            present(controller, mediaPickerContext)
//                        },
//                        updateMediaPickerContext: { _ in },
//                        completion: { [weak self, weak view] signals, silentPosting, scheduleTime, parameters, getAnimatedTransitionSource, completion in
//                            guard let self, let view else {
//                                return
//                            }
//                            if !inputText.string.isEmpty {
//                                self.clearInputText(view: view)
//                            }
//                            self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self] in
//                                guard let self else {
//                                    return
//                                }
//                                self.enqueueMediaMessages(view: view, peer: peer, replyToMessageId: nil, replyToStoryId: focusedStoryId, signals: signals, silentPosting: silentPosting, scheduleTime: scheduleTime, parameters: parameters, getAnimatedTransitionSource: getAnimatedTransitionSource, completion: completion)
//                            })
//                        }
//                    )
//                }
//            },
//            getSourceRect: nil
//        )
//        controller.navigationPresentation = .flatModal
//        component.controller()?.push(controller)
    }

    private func enqueueChatContextResult(view: StoryItemSetContainerComponent.View, peer: EnginePeer, replyMessageId: EngineMessage.Id?, storyId: EngineStoryId?, results: ChatContextResultCollection, result: ChatContextResult, hideVia: Bool = false, closeMediaInput: Bool = false, silentPosting: Bool = false, scheduleTime: Int32? = nil, resetTextInputState: Bool = true) {
        if !canSendMessagesToPeer(peer) {
            return
        }

        let sendMessage: (Int32?) -> Void = { [weak self, weak view] scheduleTime in
            guard let self, let view, let component = view.component else {
                return
            }
            if component.context.engine.messages.enqueueOutgoingMessageWithChatContextResult(
                to: peer.id,
                threadId: nil,
                botId: results.botId,
                result: result,
                replyToMessageId: replyMessageId.flatMap { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) },
                replyToStoryId: storyId,
                hideVia: hideVia,
                silentPosting: silentPosting,
                scheduleTime: scheduleTime,
                sendPaidMessageStars: component.slice.additionalPeerData.sendPaidMessageStars,
                postpone: false
            ) {
            }

            if let attachmentController = self.attachmentController {
                attachmentController.dismiss(animated: true)
            }
        }

        sendMessage(scheduleTime)
    }
    
    private func getCaptionPanelView(view: StoryItemSetContainerComponent.View, peer: EnginePeer, mediaPicker: MediaPickerScreenImpl? = nil) -> TGCaptionPanelView? {
        guard let component = view.component else {
            return nil
        }
        //TODO:self.presentationInterfaceState.customEmojiAvailable
        return component.context.sharedContext.makeGalleryCaptionPanelView(context: component.context, chatLocation: .peer(id: peer.id), isScheduledMessages: false, isFile: false, hasTimer: true, customEmojiAvailable: true, pushViewController: { [weak view] c in
            guard let view else {
                return
            }
            view.component?.controller()?.push(c)
        }, present: { [weak view] c in
            guard let view else {
                return
            }
            view.component?.controller()?.present(c, in: .window(.root))
        }, presentInGlobalOverlay: { [weak view] c in
            guard let view else {
                return
            }
            if let c = c as? PremiumIntroScreen {
                view.endEditing(true)
                if let mediaPicker {
                    mediaPicker.closeGalleryController()
                }
                if let attachmentController = self.attachmentController {
                    self.attachmentController = nil
                    attachmentController.dismiss(animated: false, completion: nil)
                }
                c.wasDismissed = { [weak view] in
                    guard let view else {
                        return
                    }
                    view.updateIsProgressPaused()
                }
                view.component?.controller()?.push(c)

                view.updateIsProgressPaused()
            } else {
                view.component?.controller()?.presentInGlobalOverlay(c)
            }
        }, getNavigationController: { [weak view] in
            guard let controller = view?.component?.controller() else {
                return nil
            }
            return controller.navigationController as? NavigationController
        }) as? TGCaptionPanelView
    }

    private func openCamera(view: StoryItemSetContainerComponent.View, peer: EnginePeer, replyToMessageId: EngineMessage.Id?, replyToStoryId: EngineStoryId?, cameraView: TGAttachmentCameraView? = nil, cameraHolder: CameraHolder? = nil) {
        guard let component = view.component else {
            cameraHolder?.restore()
            return
        }
        guard let inputPanelView = view.inputPanel.view as? MessageInputPanelComponent.View else {
            cameraHolder?.restore()
            return
        }
        let opensChatCamera = cameraView == nil && component.context.routesToChatMediaEditorV2(.storyReplyCamera)

        var inputText = NSAttributedString(string: "")
        switch inputPanelView.getSendMessageInput() {
        case let .text(text):
            inputText = text
        }

        let _ = (component.context.sharedContext.accountManager.transaction { transaction -> GeneratedMediaStoreSettings in
            let entry = transaction.getSharedData(ApplicationSpecificSharedDataKeys.generatedMediaStoreSettings)?.get(GeneratedMediaStoreSettings.self)
            return entry ?? GeneratedMediaStoreSettings.defaultSettings
        }
        |> deliverOnMainQueue).start(next: { [weak self, weak view] settings in
            guard let self, let view, let component = view.component, let parentController = component.controller() else {
                cameraHolder?.restore()
                return
            }

            var enablePhoto = true
            var enableVideo = true

            var hasActiveCall = false
            if let callManager = component.context.sharedContext.callManager, callManager.hasActiveCall {
                hasActiveCall = true
                enableVideo = false
            }

            var bannedSendPhotos: (Int32, Bool)?
            var bannedSendVideos: (Int32, Bool)?

            if case let .channel(channel) = peer {
                if let value = channel.hasBannedPermission(.banSendPhotos) {
                    bannedSendPhotos = value
                }
                if let value = channel.hasBannedPermission(.banSendVideos) {
                    bannedSendVideos = value
                }
            } else if case let .legacyGroup(group) = peer {
                if group.hasBannedPermission(.banSendPhotos) {
                    bannedSendPhotos = (Int32.max, false)
                }
                if group.hasBannedPermission(.banSendVideos) {
                    bannedSendVideos = (Int32.max, false)
                }
            }

            if bannedSendPhotos != nil {
                enablePhoto = false
            }
            if bannedSendVideos != nil {
                enableVideo = false
            }

            let storeCapturedMedia = peer.id.namespace != Namespaces.Peer.SecretChat

            if opensChatCamera {
                guard let modes = chatCameraModes(isPhotoBanned: bannedSendPhotos != nil, isVideoBanned: bannedSendVideos != nil, hasActiveCall: hasActiveCall) else {
                    cameraHolder?.restore()
                    self.presentChatCameraUnavailableAlert(view: view, hasActiveCall: hasActiveCall)
                    return
                }
                self.presentChatCamera(view: view, parentController: parentController, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, cameraHolder: cameraHolder, modes: modes, storeCapturedMedia: storeCapturedMedia, inputText: inputText)
                return
            }

            presentedLegacyCamera(context: component.context, peer: peer, chatLocation: .peer(id: peer.id), cameraView: cameraView, menuController: nil, parentController: parentController, attachmentController: self.attachmentController, editingMedia: false, saveCapturedPhotos: storeCapturedMedia, mediaGrouping: true, initialCaption: inputText, hasSchedule: peer.id.namespace != Namespaces.Peer.SecretChat, enablePhoto: enablePhoto, enableVideo: enableVideo, sendMessagesWithSignals: { [weak self, weak view] signals, silentPosting, scheduleTime, parameters in
                guard let self, let view else {
                    return
                }
                self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, weak view] in
                    guard let self, let view else {
                        return
                    }
                    self.enqueueMediaMessages(view: view, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, signals: signals, silentPosting: silentPosting, scheduleTime: scheduleTime > 0 ? scheduleTime : nil, parameters: parameters)
                    if !inputText.string.isEmpty {
                        self.clearInputText(view: view)
                    }
                })
            }, recognizedQRCode: { _ in
            }, presentSchedulePicker: { [weak self, weak view] _, done in
                guard let self, let view else {
                    return
                }
                self.presentScheduleTimePicker(view: view, peer: peer, style: .media, completion: { time, repeatPeriod, silentPosting in
                    done(time, silentPosting)
                })
            }, presentTimerPicker: { [weak self, weak view] done in
                guard let self, let view else {
                    return
                }
                self.presentTimerPicker(view: view, peer: peer, style: .media, completion: { time in
                    done(time)
                })
            }, getCaptionPanelView: { [weak self, weak view] in
                guard let self, let view else {
                    return nil
                }
                return self.getCaptionPanelView(view: view, peer: peer)
            }, photoToolbarView: { [context = component.context] backButton, doneButton, solidBackground, hasSendStarsButton in
                return makeMediaPickerPhotoToolbarView(context: context, backButton: backButton, doneButton: doneButton, solidBackground: solidBackground, hasSendStarsButton: hasSendStarsButton)
            }, dismissedWithResult: { [weak self] in
                guard let self else {
                    return
                }
                self.attachmentController?.dismiss(animated: false, completion: nil)
            }, finishedTransitionIn: { [weak self] in
                guard let self else {
                    return
                }
                self.attachmentController?.scrollToTop?()
            })
        })
    }

    private func presentChatCameraUnavailableAlert(view: StoryItemSetContainerComponent.View, hasActiveCall: Bool) {
        guard let component = view.component, let controller = component.controller() else {
            return
        }
        let presentationData = component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: defaultDarkColorPresentationTheme)
        let strings = presentationData.strings
        let title: String? = hasActiveCall ? strings.Call_CallInProgressTitle : nil
        let text = strings.Conversation_DefaultRestrictedMedia
        controller.present(textAlertController(context: component.context, updatedPresentationData: (presentationData, .single(presentationData)), title: title, text: text, actions: [TextAlertAction(type: .defaultAction, title: strings.Common_OK, action: {})]), in: .window(.root))
    }

    private func presentChatCamera(view: StoryItemSetContainerComponent.View, parentController: ViewController, peer: EnginePeer, replyToMessageId: EngineMessage.Id?, replyToStoryId: EngineStoryId?, cameraHolder: CameraHolder?, modes: ChatCameraModes, storeCapturedMedia: Bool, inputText: NSAttributedString) {
        guard let component = view.component else {
            cameraHolder?.restore()
            return
        }
        let options = chatCameraSessionOptions(entry: .storyReply, isEditingMessage: false)
        let parameters = ChatCameraScreenParameters(
            camera: ChatCameraParams(
                allowPhoto: modes.allowPhoto,
                allowVideo: modes.allowVideo,
                isSingleShot: options.isSingleShot,
                hasAudio: modes.hasAudio,
                saveCapturedMedia: storeCapturedMedia,
                recognizedQRCode: { _ in
                    return false
                }
            ),
            peer: peer,
            isEditingMessage: false,
            mediaGrouping: options.mediaGrouping,
            initialCaption: inputText,
            hasSchedule: peer.id.namespace != Namespaces.Peer.SecretChat,
            sendPaidMessageStars: 0,
            getCaptionPanelView: { [weak self, weak view] in
                guard let self, let view else {
                    return nil
                }
                return self.getCaptionPanelView(view: view, peer: peer)
            },
            presentSchedulePicker: { [weak self, weak view] done in
                guard let self, let view else {
                    return
                }
                self.presentScheduleTimePicker(view: view, peer: peer, style: .media, completion: { time, _, silentPosting in
                    done(time, silentPosting)
                })
            },
            presentTimerPicker: { [weak self, weak view] done in
                guard let self, let view else {
                    return
                }
                self.presentTimerPicker(view: view, peer: peer, style: .media, completion: { time in
                    done(time)
                })
            },
            completion: { [weak self, weak view] messages, _, silentPosting, scheduleTime, parameters, getAnimatedTransitionSource, completion in
                guard let self, let view, let messages = messages as? Signal<[LegacyAssetPickerEnqueueMessage], Void> else {
                    return
                }
                self.presentPaidMessageAlertIfNeeded(view: view, completion: { [weak self, weak view] in
                    guard let self, let view else {
                        return
                    }
                    self.enqueuePreparedMediaMessages(view: view, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, messages: messages, silentPosting: silentPosting, scheduleTime: scheduleTime, parameters: parameters, getAnimatedTransitionSource: getAnimatedTransitionSource, completion: completion)
                    if !inputText.string.isEmpty {
                        self.clearInputText(view: view)
                    }
                })
                self.attachmentController?.dismiss(animated: false, completion: nil)
            }
        )
        var transitionIn: CameraScreenTransitionIn?
        if let cameraHolder {
            transitionIn = CameraScreenTransitionIn(
                sourceView: cameraHolder.parentView,
                sourceRect: cameraHolder.parentView.bounds,
                sourceCornerRadius: 0.0,
                useFillAnimation: false
            )
        }
        let camera = component.context.sharedContext.makeChatCameraScreen(
            context: component.context,
            parameters: parameters,
            cameraHolder: cameraHolder,
            transitionIn: transitionIn,
            transitionOut: { [weak cameraHolder] _ in
                guard let cameraHolder, cameraHolder.parentView.window != nil else {
                    return nil
                }
                return CameraScreenTransitionOut(
                    destinationView: cameraHolder.parentView,
                    destinationRect: cameraHolder.parentView.bounds,
                    destinationCornerRadius: 0.0
                )
            },
            transitionedOut: cameraHolder.flatMap { cameraHolder in
                return { [weak cameraHolder] in
                    cameraHolder?.restore()
                }
            }
        )
        parentController.push(camera)
    }

    private func presentScheduleTimePicker(
        view: StoryItemSetContainerComponent.View,
        peer: EnginePeer,
        style: ChatScheduleTimeControllerStyle = .default,
        selectedTime: Int32? = nil,
        dismissByTapOutside: Bool = true,
        completion: @escaping (Int32, Int32?, Bool) -> Void
    ) {
        guard let component = view.component else {
            return
        }
        let _ = (component.context.engine.data.get(
            TelegramEngine.EngineData.Item.Peer.Presence(id: peer.id)
        )
        |> deliverOnMainQueue).start(next: { [weak view] presence in
            guard let view, let component = view.component else {
                return
            }

            var sendWhenOnlineAvailable = false
            if let presence, case .present = presence.status {
                sendWhenOnlineAvailable = true
            }
            if peer.id.namespace == Namespaces.Peer.CloudUser && peer.id.id._internalGetInt64Value() == 777000 {
                sendWhenOnlineAvailable = false
            }

            let mode: ChatScheduleTimeScreen.Mode //ChatScheduleTimeControllerMode
            if peer.id == component.context.account.peerId {
                mode = .reminders
            } else {
                mode = .scheduledMessages(peerId: peer.id, sendWhenOnlineAvailable: sendWhenOnlineAvailable)
            }
            let controller = ChatScheduleTimeScreen(
                context: component.context,
                mode: mode,
                currentTime: selectedTime,
                currentRepeatPeriod: nil,
                suggestedTime: nil,
                minimalTime: nil,
                silentPosting: false,
                isDark: style == .media,
                completion: { result in
                    completion(result.time, nil, result.silentPosting)
                }
            )
            view.endEditing(true)
            view.component?.controller()?.present(controller, in: .window(.root))
        })
    }

    private func presentTimerPicker(view: StoryItemSetContainerComponent.View, peer: EnginePeer, style: ChatTimerScreenStyle = .default, selectedTime: Int32? = nil, completion: @escaping (Int32) -> Void) {
        guard let component = view.component else {
            return
        }
        let theme = component.theme
        let controller = ChatTimerScreen(context: component.context, updatedPresentationData: (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) }), style: style, currentTime: selectedTime, completion: { time in
            completion(time)
        })
        view.endEditing(true)
        component.controller()?.present(controller, in: .window(.root))
    }

    private func transformEnqueueMessages(view: StoryItemSetContainerComponent.View, messages: [EnqueueMessage], silentPosting: Bool, scheduleTime: Int32? = nil) -> [EnqueueMessage] {
        var focusedStoryId: EngineStoryId?
        if let component = view.component, let peerId = component.slice.item.peerId {
            focusedStoryId = EngineStoryId(peerId: peerId, id: component.slice.item.storyItem.id)
        }

        return messages.map { message in
            var message = message

            if let focusedStoryId {
                switch message {
                case let .message(text, attributes, inlineStickers, mediaReference, threadId, replyToMessageId, _, localGroupingKey, correlationId, bubbleUpEmojiOrStickersets):
                    if replyToMessageId == nil {
                        message = .message(text: text, attributes: attributes, inlineStickers: inlineStickers, mediaReference: mediaReference, threadId: threadId, replyToMessageId: replyToMessageId, replyToStoryId: focusedStoryId, localGroupingKey: localGroupingKey, correlationId: correlationId, bubbleUpEmojiOrStickersets: bubbleUpEmojiOrStickersets)
                    }
                case .forward:
                    break
                }
            }

            return message.withUpdatedAttributes { attributes in
                var attributes = attributes
                if silentPosting || scheduleTime != nil {
                    for i in (0 ..< attributes.count).reversed() {
                        if attributes[i] is NotificationInfoMessageAttribute {
                            attributes.remove(at: i)
                        } else if let _ = scheduleTime, attributes[i] is OutgoingScheduleInfoMessageAttribute {
                            attributes.remove(at: i)
                        }
                    }
                    if silentPosting {
                        attributes.append(NotificationInfoMessageAttribute(flags: .muted))
                    }
                    if let scheduleTime = scheduleTime {
                         attributes.append(OutgoingScheduleInfoMessageAttribute(scheduleTime: scheduleTime, repeatPeriod: nil))
                    }
                }
                var messageAttributes: [EngineMessage.Attribute] = []
                if let component = view.component, let sendPaidMessageStars = component.slice.additionalPeerData.sendPaidMessageStars {
                    messageAttributes.append(PaidStarsMessageAttribute(stars: sendPaidMessageStars, postponeSending: false))
                }
                return attributes
            }
        }
    }

    private func sendMessages(view: StoryItemSetContainerComponent.View, peer: EnginePeer, messages: [EnqueueMessage], silentPosting: Bool = false, scheduleTime: Int32? = nil) {
        guard let component = view.component else {
            return
        }
        let _ = (enqueueMessages(account: component.context.account, peerId: peer.id, messages: self.transformEnqueueMessages(view: view, messages: messages, silentPosting: silentPosting, scheduleTime: scheduleTime))
        |> deliverOnMainQueue).start(next: { [weak self, weak view] messageIds in
            Queue.mainQueue().after(0.3) {
                if let view {
                    self?.presentMessageSentTooltip(view: view, peer: peer, messageId: messageIds.first.flatMap { $0 }, isScheduled: scheduleTime != nil)
                }
            }
        })

        donateSendMessageIntent(account: component.context.account, sharedContext: component.context.sharedContext, intentContext: .chat, peerIds: [peer.id])

        if let attachmentController = self.attachmentController {
            attachmentController.dismiss(animated: true)
        }
    }

    private func enqueueMediaMessages(view: StoryItemSetContainerComponent.View, peer: EnginePeer, replyToMessageId: EngineMessage.Id?, replyToStoryId: EngineStoryId?, signals: [Any]?, silentPosting: Bool, scheduleTime: Int32? = nil, parameters: ChatSendMessageActionSheetController.SendParameters? = nil, getAnimatedTransitionSource: ((String) -> UIView?)? = nil, completion: @escaping () -> Void = {}) {
        guard let component = view.component else {
            return
        }
        self.enqueuePreparedMediaMessages(view: view, peer: peer, replyToMessageId: replyToMessageId, replyToStoryId: replyToStoryId, messages: legacyAssetPickerEnqueueMessages(context: component.context, account: component.context.account, signals: signals!), silentPosting: silentPosting, scheduleTime: scheduleTime, parameters: parameters, getAnimatedTransitionSource: getAnimatedTransitionSource, completion: completion)
    }

    private func enqueuePreparedMediaMessages(view: StoryItemSetContainerComponent.View, peer: EnginePeer, replyToMessageId: EngineMessage.Id?, replyToStoryId: EngineStoryId?, messages: Signal<[LegacyAssetPickerEnqueueMessage], Void>, silentPosting: Bool, scheduleTime: Int32? = nil, parameters: ChatSendMessageActionSheetController.SendParameters? = nil, getAnimatedTransitionSource: ((String) -> UIView?)? = nil, completion: @escaping () -> Void = {}) {
        self.enqueueMediaMessageDisposable.set((messages
        |> deliverOnMainQueue).start(next: { [weak self, weak view] items in
            if let strongSelf = self, let view {
                var mappedMessages: [EnqueueMessage] = []
                var addedTransitions: [(Int64, [String], () -> Void)] = []

                var groupedCorrelationIds: [Int64: Int64] = [:]

                var skipAddingTransitions = false

                for item in items {
                    var message = item.message
                    if message.groupingKey != nil {
                        if items.count > 10 {
                            skipAddingTransitions = true
                        }
                    } else if items.count > 3 {
                        skipAddingTransitions = true
                    }

                    if let uniqueId = item.uniqueId, !item.isFile && !skipAddingTransitions {
                        let correlationId: Int64
                        var addTransition = scheduleTime == nil
                        if let groupingKey = message.groupingKey {
                            if let existing = groupedCorrelationIds[groupingKey] {
                                correlationId = existing
                                addTransition = false
                            } else {
                                correlationId = Int64.random(in: 0 ..< Int64.max)
                                groupedCorrelationIds[groupingKey] = correlationId
                            }
                        } else {
                            correlationId = Int64.random(in: 0 ..< Int64.max)
                        }
                        message = message.withUpdatedCorrelationId(correlationId)

                        if addTransition {
                            addedTransitions.append((correlationId, [uniqueId], addedTransitions.isEmpty ? completion : {}))
                        } else {
                            if let index = addedTransitions.firstIndex(where: { $0.0 == correlationId }) {
                                var (correlationId, uniqueIds, completion) = addedTransitions[index]
                                uniqueIds.append(uniqueId)
                                addedTransitions[index] = (correlationId, uniqueIds, completion)
                            }
                        }
                    }
                    if let parameters {
                        if let effect = parameters.effect {
                            message = message.withUpdatedAttributes { attributes in
                                var attributes = attributes
                                attributes.append(EffectMessageAttribute(id: effect.id))
                                return attributes
                            }
                        }
                        if parameters.textIsAboveMedia {
                            message = message.withUpdatedAttributes { attributes in
                                var attributes = attributes
                                attributes.append(InvertMediaMessageAttribute())
                                return attributes
                            }
                        }
                    }
                    mappedMessages.append(message)
                }

                strongSelf.sendMessages(view: view, peer: peer, messages: mappedMessages.map { $0.withUpdatedReplyToMessageId(replyToMessageId.flatMap { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }).withUpdatedReplyToStoryId(replyToStoryId) }, silentPosting: silentPosting, scheduleTime: scheduleTime)

                completion()
            }
        }))
    }

    private func editMessageMediaWithLegacySignals(view: StoryItemSetContainerComponent.View, signals: [Any]) {
        guard let component = view.component else {
            return
        }
        let _ = (legacyAssetPickerEnqueueMessages(context: component.context, account: component.context.account, signals: signals)
        |> deliverOnMainQueue).start()
    }

    func openResolved(view: StoryItemSetContainerComponent.View, result: ResolvedUrl, forceExternal: Bool = false, concealed: Bool = false, completion: (() -> Void)? = nil) {
        guard let component = view.component, let navigationController = component.controller()?.navigationController as? NavigationController else {
            return
        }

        self.progressPauseContext.update = { [weak self, weak view] controller in
            guard let self, let view else {
                return
            }
            self.progressPauseContext.externalController = controller
            view.updateIsProgressPaused()
        }

        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkColorPresentationTheme)
        let updatedPresentationData: (PresentationData, Signal<PresentationData, NoError>) = (presentationData, .single(presentationData))
        let peerId = component.slice.effectivePeer.id
        component.context.sharedContext.openResolvedUrl(
            result,
            context: component.context,
            urlContext: .chat(peerId: peerId, message: nil, updatedPresentationData: updatedPresentationData),
            navigationController: navigationController,
            forceExternal: forceExternal,
            forceUpdate: false,
            openPeer: { [weak view] peerId, navigation in
                guard let view, let component = view.component, let controller = component.controller() as? StoryContainerScreen, let navigationController = controller.navigationController as? NavigationController else {
                    return
                }
                let context = component.context
                switch navigation {
                case let .chat(_, subject, peekData):
                    if case let .channel(channel) = peerId, channel.isForumOrMonoForum {
                        controller.dismissWithoutTransitionOut()
                        context.sharedContext.navigateToForumChannel(context: context, peerId: peerId.id, navigationController: navigationController)
                    } else {
                        context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peerId), subject: subject, keepStack: .always, peekData: peekData, pushController: { [weak navigationController] chatController, animated, completion in
                            Queue.mainQueue().justDispatch {
                                navigationController?.pushViewController(chatController)
                            }
                        }))
                    }
                case .info:
                    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId.id))
                    |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
                        if let peer {
                            return .single(peer)
                        } else {
                            return .never()
                        }
                    }
                    |> take(1)
                    |> deliverOnMainQueue).start(next: { [weak navigationController, weak controller] peer in
                        if peer.restrictionText(platform: "ios", contentSettings: context.currentContentSettings.with { $0 }) == nil {
                            // This helper isn't on the main actor.
                            Task { @MainActor in
                                context.sharedContext.pushPeerInfoController(context: context, peer: peer, source: controller, push: { infoController in
                                    navigationController?.pushViewController(infoController)
                                })
                            }
                        }
                    })
                case let .withBotStartPayload(startPayload):
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peerId), botStart: startPayload, keepStack: .always))
                case let .withAttachBot(attachBotStart):
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peerId), attachBotStart: attachBotStart))
                case let .withBotApp(botAppStart):
                    context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: context, chatLocation: .peer(peerId), botAppStart: botAppStart))
                default:
                    break
                }
            },
            sendFile: nil,
            sendSticker: nil,
            sendEmoji: nil,
            requestMessageActionUrlAuth: nil,
            joinVoiceChat: nil,
            present: { [weak view] c, a in
                guard let view, let component = view.component, let controller = component.controller() else {
                    return
                }
                controller.present(c, in: .window(.root), with: a)
            },
            dismissInput: { [weak view] in
                guard let view else {
                    return
                }
                view.endEditing(true)
            },
            contentContext: self.progressPauseContext,
            progress: nil,
            completion: completion
        )
    }

    func navigateToMessage(view: StoryItemSetContainerComponent.View, messageId: EngineMessage.Id, completion: (() -> Void)?) {
        guard let component = view.component else {
            return
        }
        let _ = (component.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId))
        |> deliverOnMainQueue).start(next: { [weak view] peer in
            guard let view, let component = view.component, let controller = component.controller(), let peer = peer else {
                return
            }
            if let navigationController = controller.navigationController as? NavigationController {
                component.context.sharedContext.navigateToChatController(NavigateToChatControllerParams(navigationController: navigationController, context: component.context, chatLocation: .peer(peer), subject: .message(id: .id(messageId), highlight: ChatControllerSubject.MessageHighlight(quote: nil), timecode: nil, setupReply: false)))
            }
            completion?()
        })
    }

    func openPeerMention(view: StoryItemSetContainerComponent.View, name: String, sourceMessageId: EngineMessage.Id? = nil) {
        guard let component = view.component, let parentController = component.controller() else {
            return
        }
        let disposable = self.resolvePeerByNameDisposable
        var resolveSignal = component.context.engine.peers.resolvePeerByName(name: name, referrer: nil, ageLimit: 10)

        var cancelImpl: (() -> Void)?
        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
        let progressSignal = Signal<Never, NoError> { [weak self, weak view, weak parentController] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: {
                cancelImpl?()
            }))
            parentController?.present(controller, in: .window(.root))

            self?.statusController = controller
            view?.updateIsProgressPaused()

            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()

                    self?.statusController = nil
                    view?.updateIsProgressPaused()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.15, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()

        resolveSignal = resolveSignal
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        cancelImpl = { [weak self] in
            guard let self else {
                return
            }
            self.resolvePeerByNameDisposable.set(nil)
        }
        disposable.set((resolveSignal
        |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
            guard case let .result(result) = result else {
                return .complete()
            }
            return .single(result)
        }
        |> deliverOnMainQueue).start(next: { [weak view] enginePeer in
            guard let view, let component = view.component else {
                return
            }
            if let enginePeer = enginePeer {
                let peer = enginePeer._asPeer()
                var navigation: ChatControllerInteractionNavigateToPeer
                if case let .user(user) = enginePeer, user.botInfo == nil {
                    navigation = .info(nil)
                } else {
                    navigation = .chat(textInputState: nil, subject: nil, peekData: nil)
                }
                self.openResolved(view: view, result: .peer(peer, navigation))
            } else {
                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                component.controller()?.present(textAlertController(context: component.context, updatedPresentationData: nil, title: nil, text: presentationData.strings.Resolve_ErrorNotFound, actions: [TextAlertAction(type: .defaultAction, title: presentationData.strings.Common_OK, action: {})]), in: .window(.root))
            }
        }))
    }

    func openHashtag(view: StoryItemSetContainerComponent.View, hashtag: String, peerName: String?) {
        guard let component = view.component, let parentController = component.controller() else {
            return
        }

        let peerId = component.slice.effectivePeer.id

        var resolveSignal: Signal<EnginePeer?, NoError>
        if let peerName = peerName {
            resolveSignal = component.context.engine.peers.resolvePeerByName(name: peerName, referrer: nil)
            |> mapToSignal { result -> Signal<EnginePeer?, NoError> in
                guard case let .result(result) = result else {
                    return .complete()
                }
                return .single(result)
            }
        } else {
            resolveSignal = component.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
            |> mapToSignal { peer -> Signal<EnginePeer?, NoError> in
                if let peer {
                    return .single(peer)
                } else {
                    return .never()
                }
            }
        }
        var cancelImpl: (() -> Void)?
        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
        let progressSignal = Signal<Never, NoError> { [weak parentController, weak self, weak view] subscriber in
            let controller = OverlayStatusController(theme: presentationData.theme,  type: .loading(cancelled: {
                cancelImpl?()
            }))
            parentController?.present(controller, in: .window(.root))

            self?.statusController = controller
            view?.updateIsProgressPaused()

            return ActionDisposable { [weak controller] in
                Queue.mainQueue().async() {
                    controller?.dismiss()

                    self?.statusController = nil
                    view?.updateIsProgressPaused()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.15, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()

        resolveSignal = resolveSignal
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        cancelImpl = { [weak self] in
            guard let self else {
                return
            }
            self.resolvePeerByNameDisposable.set(nil)
        }
        self.resolvePeerByNameDisposable.set((resolveSignal
        |> deliverOnMainQueue).start(next: { [weak view] peer in
            guard let view, let component = view.component else {
                return
            }
            guard let navigationController = component.controller()?.navigationController as? NavigationController else {
                return
            }
            if !hashtag.isEmpty {
                if peerName == nil {
                    let searchController = component.context.sharedContext.makeStorySearchController(context: component.context, scope: .query(nil, hashtag), listContext: nil)
                    navigationController.pushViewController(searchController)
                } else {
                    let searchController = component.context.sharedContext.makeHashtagSearchController(context: component.context, peer: peer, query: hashtag, stories: true, forceDark: true)
                    navigationController.pushViewController(searchController)
                }
            }
        }))
    }

    func openPeerMention(view: StoryItemSetContainerComponent.View, peerId: EnginePeer.Id) {
        guard let component = view.component else {
            return
        }
        let _ = (component.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        |> deliverOnMainQueue).start(next: { [weak self, weak view] peer in
            guard let self, let view, let peer else {
                return
            }
            self.openPeer(view: view, peer: peer)
        })
    }

    func openPeer(view: StoryItemSetContainerComponent.View, peer: EnginePeer, expandAvatar: Bool = false, peerTypes: ReplyMarkupButtonAction.PeerTypes? = nil) {
        guard let component = view.component else {
            return
        }

        let peerSignal: Signal<EnginePeer?, NoError> = component.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peer.id))
        |> mapToSignal { peer -> Signal<EnginePeer, NoError> in
            if let peer {
                return .single(peer)
            } else {
                return .never()
            }
        }
        |> map(Optional.init)
        self.navigationActionDisposable.set((peerSignal |> take(1) |> deliverOnMainQueue).start(next: { [weak view] peer in
            guard let view, let component = view.component, let peer else {
                return
            }
            let mode: PeerInfoControllerMode = .generic
            var expandAvatar = expandAvatar
            if peer.smallProfileImage == nil {
                expandAvatar = false
            }
            if component.isCardLayout {
                expandAvatar = false
            }
            // This helper isn't on the main actor.
            let context = component.context
            let avatarInitiallyExpanded = expandAvatar
            let controller = component.controller()
            Task { @MainActor [weak controller] in
                context.sharedContext.pushPeerInfoController(context: context, peer: peer, mode: mode, avatarInitiallyExpanded: avatarInitiallyExpanded, source: controller, push: { infoController in
                    controller?.push(infoController)
                })
            }
        }))
    }

    func presentTextEntityActions(view: StoryItemSetContainerComponent.View, action: StoryContentCaptionComponent.Action, sourceView: UIView, sourceLocation: CGPoint, openUrl: @escaping (String, Bool) -> Void) {
        guard let component = view.component, let controller = component.controller() else {
            return
        }

        var canOpenIn = false

        let value: String
        var openAction: String? = component.strings.Conversation_LinkDialogOpen
        var openIcon = "Chat/Context Menu/Browser"
        var copyAction = component.strings.Conversation_ContextMenuCopy
        switch action {
        case let .url(url, _):
            value = url
            canOpenIn = availableOpenInOptions(context: component.context, item: .url(url: url)).count > 1
            if canOpenIn {
                openAction = component.strings.Conversation_FileOpenIn
            }
            copyAction = component.strings.Conversation_ContextMenuCopyLink
        case let .hashtag(_, hashtag):
            value = hashtag
            openIcon = "Chat/Context Menu/Search"
        case let .bankCard(bankCard):
            value = bankCard
            openAction = nil
        case let .peerMention(_, mention):
            value = mention
            openIcon = "Chat/Context Menu/User"
        case let .textMention(mention):
            value = mention
            openIcon = "Chat/Context Menu/User"
        case .customEmoji:
            return
        }

        var items: [ContextMenuItem] = []

        if let openAction {
            items.append(.action(ContextMenuActionItem(text: openAction, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: openIcon), color: theme.contextMenu.primaryColor)
            }, action: { [weak self, weak view] _, f in
                f(.default)
                if let self, let view {
                    switch action {
                    case let .url(url, concealed):
                        if canOpenIn {
                            let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }
                            let actionSheet = OpenInOptionsScreen(context: component.context, item: .url(url: url), openUrl: { url in
                                if let navigationController = component.controller()?.navigationController as? NavigationController {
                                    component.context.sharedContext.openExternalUrl(context: component.context, urlContext: .generic, url: url, forceExternal: true, presentationData: presentationData, navigationController: navigationController, dismissInput: {})
                                }
                            })
                            component.controller()?.push(actionSheet)
                        } else {
                            openUrl(url, concealed)
                        }
                    case let .hashtag(peerName, value):
                        self.openHashtag(view: view, hashtag: value, peerName: peerName)
                    case let .peerMention(peerId, _):
                        self.openPeerMention(view: view, peerId: peerId)
                    case let .textMention(mention):
                        self.openPeerMention(view: view, name: mention)
                    case .customEmoji, .bankCard:
                        return
                    }
                }
            })))
        }

        items.append(.action(ContextMenuActionItem(text: copyAction, icon: { theme in
            return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/Copy"), color: theme.contextMenu.primaryColor)
        }, action: { _, f in
            f(.default)
            UIPasteboard.general.string = value
        })))

        if case let .url(url, _) = action, let link = URL(string: url) {
            items.append(.action(ContextMenuActionItem(text: component.strings.Conversation_AddToReadingList, icon: { theme in
                return generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ReadingList"), color: theme.contextMenu.primaryColor)
            }, action: { _, f in
                f(.default)
                let _ = try? SSReadingList.default()?.addItem(with: link, title: nil, previewText: nil)
            })))
        }

        final class TextEntityLocationContentSource: ContextLocationContentSource {
            let location: CGPoint

            init(location: CGPoint) {
                self.location = location
            }

            func transitionInfo() -> ContextControllerLocationViewInfo? {
                return ContextControllerLocationViewInfo(location: self.location, contentAreaInScreenSpace: mainWindowScreenBounds)
            }
        }

        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: component.theme)
        let contextController = makeContextController(presentationData: presentationData, source: .location(TextEntityLocationContentSource(location: sourceView.convert(sourceLocation, to: nil))), items: .single(ContextController.Items(content: .list(items))), gesture: nil)
        contextController.dismissed = { [weak self, weak view] in
            guard let self, let view else {
                return
            }
            self.actionSheet = nil
            view.updateIsProgressPaused()
        }

        controller.presentInGlobalOverlay(contextController)

        self.actionSheet = contextController
        view.updateIsProgressPaused()
    }

    func openAttachedStickers(view: StoryItemSetContainerComponent.View, packs: Signal<[StickerPackReference], NoError>) {
        guard let component = view.component else {
            return
        }

        guard let parentController = component.controller() as? StoryContainerScreen else {
            return
        }
        let context = component.context
        let presentationData = context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkPresentationTheme)
        let progressSignal = Signal<Never, NoError> { [weak parentController, weak self, weak view] subscriber in
            let progressController = OverlayStatusController(theme: presentationData.theme, type: .loading(cancelled: nil))
            parentController?.present(progressController, in: .window(.root), with: nil)

            self?.statusController = progressController
            view?.updateIsProgressPaused()

            return ActionDisposable { [weak progressController] in
                Queue.mainQueue().async() {
                    progressController?.dismiss()

                    self?.statusController = nil
                    view?.updateIsProgressPaused()
                }
            }
        }
        |> runOn(Queue.mainQueue())
        |> delay(0.15, queue: Queue.mainQueue())
        let progressDisposable = progressSignal.start()

        let signal = packs
        |> afterDisposed {
            Queue.mainQueue().async {
                progressDisposable.dispose()
            }
        }
        let _ = (signal
        |> deliverOnMainQueue).start(next: { [weak parentController, view, weak self] packs in
            guard !packs.isEmpty else {
                return
            }
            let controller = StickerPackScreen(context: context, updatedPresentationData: (presentationData, .single(presentationData)), mainStickerPack: packs[0], stickerPacks: packs, sendSticker: nil, actionPerformed: { actions in
                if let (info, items, action) = actions.first {
                    let animateInAsReplacement = false
                    switch action {
                    case .add:
                        parentController?.present(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: presentationData.strings.StickerPackActionInfo_AddedTitle, text: presentationData.strings.StickerPackActionInfo_AddedText(info.title).string, undo: false, info: info, topItem: items.first, context: context), elevatedLayout: true, animateInAsReplacement: animateInAsReplacement, action: { _ in
                            return true
                        }), in: .window(.root))
                    case let .remove(positionInList):
                        parentController?.present(UndoOverlayController(presentationData: presentationData, content: .stickersModified(title: presentationData.strings.StickerPackActionInfo_RemovedTitle, text: presentationData.strings.StickerPackActionInfo_RemovedText(info.title).string, undo: true, info: info, topItem: items.first, context: context), elevatedLayout: true, animateInAsReplacement: animateInAsReplacement, action: { action in
                            if case .undo = action {
                                let _ = context.engine.stickers.addStickerPackInteractively(info: info, items: items, positionInList: positionInList).start()
                            }
                            return true
                        }), in: .window(.root))
                    }
                }
            }, dismissed: { [weak self, weak view] in
                guard let self, let view else {
                    return
                }
                self.isViewingAttachedStickers = false
                view.updateIsProgressPaused()
            })
            parentController?.present(controller, in: .window(.root), with: nil)
        })

        self.isViewingAttachedStickers = true
        view.updateIsProgressPaused()
    }

    func requestStealthMode(view: StoryItemSetContainerComponent.View) {
        guard let component = view.component else {
            return
        }

        let _ = (component.context.engine.data.get(
            TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState(),
            TelegramEngine.EngineData.Item.Configuration.App()
        )
        |> deliverOnMainQueue).start(next: { [weak self, weak view] config, appConfig in
            guard let self, let view, let component = view.component, let controller = component.controller() else {
                return
            }

            let timestamp = Int32(Date().timeIntervalSince1970)
            if let activeUntilTimestamp = config.stealthModeState.actualizedNow().activeUntilTimestamp, activeUntilTimestamp > timestamp {
                let remainingActiveSeconds = activeUntilTimestamp - timestamp

                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkPresentationTheme)
                let text = component.strings.Story_ToastStealthModeActiveText(timeIntervalString(strings: presentationData.strings, value: remainingActiveSeconds)).string
                let tooltipScreen = UndoOverlayController(
                    presentationData: presentationData,
                    content: .actionSucceeded(title: component.strings.Story_ToastStealthModeActiveTitle, text: text, cancel: "", destructive: false),
                    elevatedLayout: false,
                    animateInAsReplacement: false,
                    action: { _ in
                        return false
                    }
                )
                tooltipScreen.tag = "no_auto_dismiss"
                let tooltipScreenValue: UndoOverlayController? = tooltipScreen
                self.currentTooltipUpdateTimer?.invalidate()
                self.currentTooltipUpdateTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true, block: { [weak self, weak view, weak tooltipScreenValue] _ in
                    guard let self, let view, let component = view.component else {
                        return
                    }
                    guard let tooltipScreenValue else {
                        self.currentTooltipUpdateTimer?.invalidate()
                        self.currentTooltipUpdateTimer = nil
                        return
                    }

                    let timestamp = Int32(Date().timeIntervalSince1970)
                    let remainingActiveSeconds = max(1, activeUntilTimestamp - timestamp)

                    let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkPresentationTheme)
                    let text = component.strings.Story_ToastStealthModeActiveText(timeIntervalString(strings: presentationData.strings, value: remainingActiveSeconds)).string
                    tooltipScreenValue.content = .actionSucceeded(title: component.strings.Story_ToastStealthModeActiveTitle, text: text, cancel: "", destructive: false)
                })

                self.tooltipScreen?.dismiss(animated: true)
                self.tooltipScreen = tooltipScreen
                controller.present(tooltipScreen, in: .current)

                view.updateIsProgressPaused()

                return
            }

            let pastPeriod: Int32
            let futurePeriod: Int32
            if let data = appConfig.data, let futurePeriodF = data["stories_stealth_future_period"] as? Double, let pastPeriodF = data["stories_stealth_past_period"] as? Double {
                futurePeriod = Int32(futurePeriodF)
                pastPeriod = Int32(pastPeriodF)
            } else {
                pastPeriod = 5 * 60
                futurePeriod = 25 * 60
            }

            let sheet = StoryStealthModeSheetScreen(
                context: component.context,
                mode: .control(external: false, cooldownUntilTimestamp: config.stealthModeState.actualizedNow().cooldownUntilTimestamp),
                forceDark: true,
                backwardDuration: pastPeriod,
                forwardDuration: futurePeriod,
                buttonAction: { [weak self, weak view] in
                    guard let self, let view, let component = view.component else {
                        return
                    }

                    let _ = (component.context.engine.messages.enableStoryStealthMode()
                    |> deliverOnMainQueue).start(completed: { [weak self, weak view] in
                        guard let self, let view, let component = view.component, let controller = component.controller() else {
                            return
                        }

                        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkPresentationTheme)
                        let text = component.strings.Story_ToastStealthModeActivatedText(timeIntervalString(strings: presentationData.strings, value: pastPeriod), timeIntervalString(strings: presentationData.strings, value: futurePeriod)).string
                        let tooltipScreen = UndoOverlayController(
                            presentationData: presentationData,
                            content: .actionSucceeded(title: component.strings.Story_ToastStealthModeActivatedTitle, text: text, cancel: "", destructive: false),
                            elevatedLayout: false,
                            animateInAsReplacement: false,
                            action: { _ in
                                return false
                            }
                        )
                        self.tooltipScreen?.dismiss(animated: true)
                        self.tooltipScreen = tooltipScreen
                        controller.present(tooltipScreen, in: .current)

                        view.updateIsProgressPaused()

                        HapticFeedback().success()
                    })
                }
            )
            sheet.wasDismissed = { [weak self, weak view] in
                guard let self, let view else {
                    return
                }
                self.actionSheet = nil
                view.updateIsProgressPaused()
            }
            self.actionSheet = sheet
            view.updateIsProgressPaused()
            controller.push(sheet)
        })
    }

    func presentStealthModeUpgrade(view: StoryItemSetContainerComponent.View, action: @escaping () -> Void) {
        guard let component = view.component else {
            return
        }

        let _ = (component.context.engine.data.get(
            TelegramEngine.EngineData.Item.Configuration.StoryConfigurationState(),
            TelegramEngine.EngineData.Item.Configuration.App()
        )
        |> deliverOnMainQueue).start(next: { [weak self, weak view] config, appConfig in
            guard let self, let view, let component = view.component, let controller = component.controller() else {
                return
            }

            let pastPeriod: Int32
            let futurePeriod: Int32
            if let data = appConfig.data, let futurePeriodF = data["stories_stealth_future_period"] as? Double, let pastPeriodF = data["stories_stealth_past_period"] as? Double {
                futurePeriod = Int32(futurePeriodF)
                pastPeriod = Int32(pastPeriodF)
            } else {
                pastPeriod = 5 * 60
                futurePeriod = 25 * 60
            }

            let sheet = StoryStealthModeSheetScreen(
                context: component.context,
                mode: .upgrade,
                forceDark: true,
                backwardDuration: pastPeriod,
                forwardDuration: futurePeriod,
                buttonAction: {
                    action()
                }
            )
            sheet.wasDismissed = { [weak self, weak view] in
                guard let self, let view else {
                    return
                }
                self.actionSheet = nil
                view.updateIsProgressPaused()
            }
            self.actionSheet = sheet
            view.updateIsProgressPaused()
            controller.push(sheet)
        })
    }

    func presentQualityUpgrade(view: StoryItemSetContainerComponent.View, action: @escaping () -> Void) {
        guard let component = view.component, let controller = component.controller() else {
            return
        }

        let sheet = StoryQualityUpgradeSheetScreen(
            context: component.context,
            buttonAction: {
                action()
            }
        )
        sheet.wasDismissed = { [weak self, weak view] in
            guard let self, let view else {
                return
            }
            self.actionSheet = nil
            view.updateIsProgressPaused()
        }
        self.actionSheet = sheet
        view.updateIsProgressPaused()
        controller.push(sheet)
    }

    private var selectedMediaArea: MediaArea?
    func activateMediaArea(view: StoryItemSetContainerComponent.View, mediaArea: MediaArea, position: CGPoint? = nil, immediate: Bool = false) {
        guard let component = view.component, let controller = component.controller() else {
            return
        }

        let theme = defaultDarkColorPresentationTheme
        let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>) = (component.context.sharedContext.currentPresentationData.with({ $0 }).withUpdated(theme: theme), component.context.sharedContext.presentationData |> map { $0.withUpdated(theme: theme) })

        let context = component.context

        var useGesturePosition = false

        var actions: [ContextMenuAction] = []
        switch mediaArea {
        case let .venue(coordinates, venue):
            let action = { [weak controller] in
                let searchController = context.sharedContext.makeStorySearchController(context: context, scope: .location(coordinates: coordinates, venue: venue), listContext: nil)
                controller?.push(searchController)
            }
            if immediate {
                action()
                return
            }
            actions.append(ContextMenuAction(content: .textWithIcon(title: updatedPresentationData.initial.strings.Story_ViewLocation, icon: generateTintedImage(image: UIImage(bundleImageName: "Settings/TextArrowRight"), color: .white)), action: {
                action()
            }))
        case let .channelMessage(_, messageId):
            useGesturePosition = true
            let action = { [weak self, weak view, weak controller] in
                let _ = ((context.engine.messages.getMessagesLoadIfNecessary([messageId], strategy: .cloud(skipLocal: true))
                |> mapToSignal { result -> Signal<EngineMessage?, GetMessagesError> in
                    if case let .result(messages) = result {
                        return .single(messages.first.flatMap(EngineMessage.init))
                    } else {
                        return .complete()
                    }
                })
                |> deliverOnMainQueue).startStandalone(next: { [weak self, weak view, weak controller] message in
                    guard let self, let view else {
                        return
                    }
                    if let message, let peer = message.peers[message.id.peerId] {
                        self.openResolved(view: view, result: .channelMessage(peer: peer, messageId: message.id, timecode: nil))
                    } else {
                        controller?.present(UndoOverlayController(presentationData: updatedPresentationData.initial, content: .info(title: nil, text: updatedPresentationData.initial.strings.Conversation_MessageDoesntExist, timeout: nil, customUndoText: nil), elevatedLayout: false, position: .top, action: { _ in return true }), in: .current)
                    }
                }, error: { [weak self, weak view] error in
                    guard let self, let view else {
                        return
                    }
                    switch error {
                    case .privateChannel:
                        let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: messageId.peerId))
                        |> deliverOnMainQueue).startStandalone(next: { [weak self, weak view] peer in
                            guard let self, let view else {
                                return
                            }
                            if let peer {
                                self.openResolved(view: view, result: .peer(peer._asPeer(), .default))
                            }
                        })
                    }
                })
            }
            if immediate {
                action()
                return
            } else {
                if self.selectedMediaArea == mediaArea {
                    action()
                    return
                }
            }
            actions.append(ContextMenuAction(content: .textWithIcon(title: updatedPresentationData.initial.strings.Story_ViewMessage, icon: generateTintedImage(image: UIImage(bundleImageName: "Settings/TextArrowRight"), color: .white)), action: {
                action()
            }))
        case .reaction:
            return
        case let .link(_, url):
            let concealed = !doesUrlMatchText(url: url, text: url, fullText: url)
            let displayUrl = URL(string: url)?.absoluteString ?? url
            let action = { [controller, view, weak self] in
                let _ = component.context.sharedContext.openUserGeneratedUrl(context: component.context, peerId: component.slice.effectivePeer.id, url: url, webpage: nil, concealed: concealed, forceConcealed: false, skipUrlAuth: false, skipConcealedAlert: false, forceDark: true, present: { [weak controller] c in
                    controller?.present(c, in: .window(.root))
                }, openResolved: { [weak self, weak view] resolved in
                    guard let self, let view else {
                        return
                    }
                    self.openResolved(view: view, result: resolved, forceExternal: false, concealed: concealed)
                }, progress: nil, alertDisplayUpdated: { [weak self, weak view] alertController in
                    guard let self, let view else {
                        return
                    }
                    self.statusController = alertController
                    view.updateIsProgressPaused()
                }, concealedAlertOption: nil)
            }
            if immediate {
                action()
                return
            }
            actions.append(ContextMenuAction(content: .textWithSubtitleAndIcon(title: updatedPresentationData.initial.strings.Story_ViewLink, subtitle: displayUrl, icon: generateTintedImage(image: UIImage(bundleImageName: "Settings/TextArrowRight"), color: .white)), action: {
                action()
            }))
        case .weather:
            return
        case let .starGift(_, slug):
            useGesturePosition = true
            let action = { [controller, self, view] in
                let _ = component.context.sharedContext.openUserGeneratedUrl(context: component.context, peerId: nil, url: "https://t.me/nft/\(slug)", webpage: nil, concealed: false, forceConcealed: false, skipUrlAuth: false, skipConcealedAlert: false, forceDark: true, present: { [weak controller] c in
                    controller?.present(c, in: .window(.root))
                }, openResolved: { [weak self, weak view] resolved in
                    guard let self, let view else {
                        return
                    }
                    self.openResolved(view: view, result: resolved, forceExternal: false, concealed: false)
                }, progress: nil, alertDisplayUpdated: { [weak self, weak view] alertController in
                    guard let self, let view else {
                        return
                    }
                    self.statusController = alertController
                    view.updateIsProgressPaused()
                }, concealedAlertOption: nil)
            }
            if immediate {
                action()
                return
            }
            actions.append(ContextMenuAction(content: .textWithIcon(title: updatedPresentationData.initial.strings.Story_ViewGift, icon: generateTintedImage(image: UIImage(bundleImageName: "Settings/TextArrowRight"), color: .white)), action: {
                action()
            }))
        }

        self.selectedMediaArea =  mediaArea

        let referenceSize = view.controlsContainerView.frame.size
        let size = CGSize(width: 16.0, height: mediaArea.coordinates.height / 100.0 * referenceSize.height * 1.1)
        var frame = CGRect(x: mediaArea.coordinates.x / 100.0 * referenceSize.width - size.width / 2.0, y: mediaArea.coordinates.y / 100.0 * referenceSize.height - size.height / 2.0, width: size.width, height: size.height)
        frame = view.controlsContainerView.convert(frame, to: nil)

        if useGesturePosition, let position {
            frame = CGRect(origin: position.offsetBy(dx: 0.0, dy: 44.0), size: .zero)
        }

        let node = controller.displayNode
        let menuController = makeContextMenuController(actions: actions, blurred: true)
        menuController.centerHorizontally = true
        menuController.dismissed = { [weak self, weak view, weak menuController] in
            if let self, let view {
                if self.menuController === menuController {
                    self.selectedMediaArea = nil
                    Queue.mainQueue().after(0.1) {
                        if self.menuController === menuController {
                            self.menuController = nil
                            view.updateIsProgressPaused()
                        }
                    }
                }
            }
        }
        controller.present(
            menuController,
            in: .window(.root),
            with: ContextMenuControllerPresentationArguments(sourceNodeAndRect: { [weak node] in
                if let node {
                    return (node, frame, node, CGRect(origin: .zero, size: referenceSize).insetBy(dx: 0.0, dy: 64.0))
                } else {
                    return nil
                }
            })
        )
        self.menuController = menuController
        view.updateIsProgressPaused()
    }

    func activateInlineReaction(view: StoryItemSetContainerComponent.View, reactionView: UIView, reaction: MessageReaction.Reaction) {
        guard let component = view.component else {
            return
        }

        let animateWithReactionItem: (ReactionItem) -> Void = { [weak self, weak view] reactionItem in
            guard let self, let view else {
                return
            }

            self.performWithPossibleStealthModeConfirmation(view: view, action: { [weak view] in
                guard let view, let component = view.component else {
                    return
                }
                if component.slice.effectivePeer.id != component.context.account.peerId {
                    let _ = component.context.engine.messages.setStoryReaction(peerId: component.slice.effectivePeer.id, id: component.slice.item.storyItem.id, reaction: reaction).start()
                }

                let targetFrame = reactionView.convert(reactionView.bounds, to: view)

                let targetView = UIView(frame: targetFrame)
                targetView.isUserInteractionEnabled = false
                view.addSubview(targetView)

                let standaloneReactionAnimation = StandaloneReactionAnimation(genericReactionEffect: nil, useDirectRendering: false)
                view.componentContainerView.addSubview(standaloneReactionAnimation.view)

                if let standaloneReactionAnimation = view.standaloneReactionAnimation {
                    view.standaloneReactionAnimation = nil

                    let standaloneReactionAnimationView = standaloneReactionAnimation.view
                    standaloneReactionAnimation.view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak standaloneReactionAnimationView] _ in
                        standaloneReactionAnimationView?.removeFromSuperview()
                    })
                }
                view.standaloneReactionAnimation = standaloneReactionAnimation

                standaloneReactionAnimation.frame = view.bounds
                standaloneReactionAnimation.animateReactionSelection(
                    context: component.context,
                    theme: component.theme,
                    animationCache: component.context.animationCache,
                    reaction: reactionItem,
                    avatarPeers: [],
                    playHaptic: true,
                    isLarge: false,
                    hideCenterAnimation: true,
                    targetView: targetView,
                    addStandaloneReactionAnimation: { [weak view] standaloneReactionAnimation in
                        guard let view else {
                            return
                        }

                        if let standaloneReactionAnimation = view.standaloneReactionAnimation {
                            view.standaloneReactionAnimation = nil
                            standaloneReactionAnimation.view.removeFromSuperview()
                        }
                        view.standaloneReactionAnimation = standaloneReactionAnimation

                        standaloneReactionAnimation.frame = view.bounds
                        view.componentContainerView.addSubview(standaloneReactionAnimation.view)
                    },
                    completion: { [weak targetView, weak standaloneReactionAnimation] in
                        targetView?.removeFromSuperview()
                        standaloneReactionAnimation?.view.removeFromSuperview()
                    }
                )
            })
        }

        switch reaction {
        case .builtin:
            if let availableReactions = component.availableReactions {
                for reactionItem in availableReactions.reactionItems {
                    if reactionItem.reaction.rawValue == reaction {
                        animateWithReactionItem(reactionItem)
                        break
                    }
                }
            }
        case let .custom(fileId):
            let _ = (component.context.engine.stickers.resolveInlineStickers(fileIds: [fileId])
            |> deliverOnMainQueue).start(next: { files in
                if let itemFile = files[fileId] {
                    let itemFile = TelegramMediaFile.Accessor(itemFile)
                    let reactionItem = ReactionItem(
                        reaction: ReactionItem.Reaction(rawValue: .custom(itemFile.fileId.id)),
                        appearAnimation: itemFile,
                        stillAnimation: itemFile,
                        listAnimation: itemFile,
                        largeListAnimation: itemFile,
                        applicationAnimation: nil,
                        largeApplicationAnimation: nil,
                        isCustom: true
                    )
                    animateWithReactionItem(reactionItem)
                }
            })
        case .stars:
            if let availableReactions = component.availableReactions {
                for reactionItem in availableReactions.reactionItems {
                    if reactionItem.reaction.rawValue == reaction {
                        animateWithReactionItem(reactionItem)
                        break
                    }
                }
            }
        }
    }

    func openSendStars(view: StoryItemSetContainerComponent.View) {
        Task { @MainActor [weak view, weak self] in
            guard let self else {
                return
            }

            guard let view else {
                return
            }
            guard let component = view.component else {
                return
            }
            guard let controller = component.controller() else {
                return
            }
            let focusedItem = component.slice.item
            guard let peerId = focusedItem.peerId else {
                return
            }

            var topPeers: [ReactionsMessageAttribute.TopPeer] = []
            var minAmount: Int64 = 1
            var sendAsPeer: SendAsPeer?
            if let visibleItemView = view.visibleItems[component.slice.item.id]?.view.view as? StoryItemContentComponent.View {
                if let topItems = visibleItemView.liveChatState?.starStats?.topItems {
                    topPeers = topItems.map { item -> ReactionsMessageAttribute.TopPeer in
                        return ReactionsMessageAttribute.TopPeer(
                            peerId: item.peerId,
                            count: Int32(item.amount),
                            isTop: item.isTop,
                            isMy: item.isMy,
                            isAnonymous: item.isAnonymous
                        )
                    }
                }

                if let minMessagePrice = visibleItemView.liveChatState?.minMessagePrice {
                    minAmount = minMessagePrice
                }

                if let currentSendAsPeer = self.currentSendAsPeer {
                    sendAsPeer = currentSendAsPeer
                } else {
                    sendAsPeer = visibleItemView.liveChatState?.defaultSendAs.flatMap { defaultSendAs in
                        return self.sendAsData?.availablePeers.first(where: { $0.peer.id == defaultSendAs })
                    }
                }
            }

            let initialData = await ChatSendStarsScreen.initialData(
                context: component.context,
                peerId: peerId,
                myPeer: sendAsPeer?.peer,
                reactSubject: .liveStream(peerId: peerId, storyId: focusedItem.storyItem.id, minAmount: Int(minAmount), liveChatMessageParams: LiveChatMessageParams(appConfig: component.context.currentAppConfiguration.with({ $0 })), availableSendAsPeers: component.isEmbeddedInCamera ? [] : (self.sendAsData?.availablePeers.map({ $0.peer }) ?? []), isDisplayOnly: component.isEmbeddedInCamera),
                topPeers: topPeers,
                completion: { [weak self, weak view] amount, privacy, _, _ in
                    guard let self, let view else {
                        return
                    }
                    if case let .peer(peerId) = privacy {
                        if let peer = self.sendAsData?.availablePeers.first(where: { $0.peer.id == peerId }) {
                            if self.currentSendAsPeer?.peer.id != peer.peer.id {
                                self.currentSendAsPeer = peer
                                view.state?.updated(transition: .spring(duration: 0.4))
                            }
                        }
                    }
                    self.performSendStars(view: view, buttonView: nil, count: Int(amount), isFromExpandedView: true)
                }).get()
            if let initialData {
                controller.push(ChatSendStarsScreen(
                    context: component.context,
                    initialData: initialData,
                    theme: component.theme
                ))
            }
        }
    }

    func performSendStars(view: StoryItemSetContainerComponent.View, buttonView: UIView?, count: Int, isFromExpandedView: Bool) {
        Task { @MainActor [weak self, weak view] in
            guard let self, let view, let component = view.component else {
                return
            }

            guard let visibleItemView = view.visibleItems[component.slice.item.id]?.view.view as? StoryItemContentComponent.View else {
                return
            }

            if isFromExpandedView {
                if let currentSendStarsUndoController = self.currentSendStarsUndoController {
                    self.currentSendStarsUndoController = nil
                    currentSendStarsUndoController.dismiss()
                }

                self.commitSendStars(view: view, count: count, delay: false)
            } else {
                let starsContextState = await component.context.starsContext?.state.get()
                guard let balance = starsContextState?.balance else {
                    return
                }

                var totalExpectedStars = count
                if let pendingMyStars = visibleItemView.liveChatState?.starStats?.pendingMyStars, pendingMyStars > 0 {
                    totalExpectedStars += Int(pendingMyStars)
                }
                if Int64(totalExpectedStars) > balance.value {
                    guard let starsContext = component.context.starsContext, let navigationController = component.controller()?.navigationController as? NavigationController else {
                        return
                    }
                    guard let targetPeerId = component.slice.item.peerId else {
                        return
                    }

                    let customTheme = component.theme
                    let options = await component.context.engine.payments.starsTopUpOptions().get()
                    let controller = component.context.sharedContext.makeStarsPurchaseScreen(
                        context: component.context,
                        starsContext: starsContext,
                        options: options,
                        purpose: .generic,
                        targetPeerId: targetPeerId,
                        customTheme: customTheme,
                        completion: { _ in }
                    )
                    navigationController.pushViewController(controller)

                    return
                }

                var reactionItem: ReactionItem?
                if let availableReactions = await component.context.availableReactions.get() {
                    for item in availableReactions.reactions {
                        if item.value == .stars {
                            guard let centerAnimation = item.centerAnimation else {
                                continue
                            }
                            guard let aroundAnimation = item.aroundAnimation else {
                                continue
                            }

                            reactionItem = ReactionItem(
                                reaction: ReactionItem.Reaction(rawValue: item.value),
                                appearAnimation: item.appearAnimation,
                                stillAnimation: item.selectAnimation,
                                listAnimation: centerAnimation,
                                largeListAnimation: item.activateAnimation,
                                applicationAnimation: aroundAnimation,
                                largeApplicationAnimation: item.effectAnimation,
                                isCustom: false
                            )
                            break
                        }
                    }
                }

                if let reactionItem, let buttonView {
                    let targetFrame = buttonView.convert(buttonView.bounds, to: view)

                    let targetView = UIView(frame: targetFrame)
                    targetView.isUserInteractionEnabled = false
                    view.addSubview(targetView)

                    let standaloneReactionAnimation = StandaloneReactionAnimation(genericReactionEffect: nil, useDirectRendering: false)
                    view.componentContainerView.addSubview(standaloneReactionAnimation.view)

                    if let standaloneReactionAnimation = view.standaloneReactionAnimation {
                        view.standaloneReactionAnimation = nil

                        let standaloneReactionAnimationView = standaloneReactionAnimation.view
                        standaloneReactionAnimation.view.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.12, removeOnCompletion: false, completion: { [weak standaloneReactionAnimationView] _ in
                            standaloneReactionAnimationView?.removeFromSuperview()
                        })
                    }
                    view.standaloneReactionAnimation = standaloneReactionAnimation

                    standaloneReactionAnimation.frame = view.bounds
                    standaloneReactionAnimation.animateReactionSelection(
                        context: component.context,
                        theme: component.theme,
                        animationCache: component.context.animationCache,
                        reaction: reactionItem,
                        avatarPeers: [],
                        playHaptic: true,
                        isLarge: false,
                        hideCenterAnimation: true,
                        targetView: targetView,
                        addStandaloneReactionAnimation: { [weak view] standaloneReactionAnimation in
                            guard let view else {
                                return
                            }

                            if let standaloneReactionAnimation = view.standaloneReactionAnimation {
                                view.standaloneReactionAnimation = nil
                                standaloneReactionAnimation.view.removeFromSuperview()
                            }
                            view.standaloneReactionAnimation = standaloneReactionAnimation

                            standaloneReactionAnimation.frame = view.bounds
                            view.componentContainerView.addSubview(standaloneReactionAnimation.view)
                        },
                        completion: { [weak targetView, weak standaloneReactionAnimation] in
                            targetView?.removeFromSuperview()
                            standaloneReactionAnimation?.view.removeFromSuperview()
                        }
                    )
                }

                self.currentLiveStreamStarsIsActive = true
                self.currentLiveStreamStarsIsActiveTimer?.invalidate()
                self.currentLiveStreamStarsIsActiveTimer = Foundation.Timer.scheduledTimer(withTimeInterval: 5.0, repeats: false, block: { [weak self, weak view] _ in
                    guard let self, let view else {
                        return
                    }
                    self.currentLiveStreamStarsIsActive = false
                    view.state?.updated(transition: .spring(duration: 0.4))
                })

                var totalStars = 0
                if let pendingMyStars = visibleItemView.liveChatState?.starStats?.pendingMyStars, pendingMyStars > 0 {
                    totalStars += count
                    totalStars += Int(pendingMyStars)
                    self.commitSendStars(view: view, count: count, delay: true)
                } else {
                    let minAmount: Int64 = 1
                    var count = count
                    count = max(Int(minAmount), count)
                    totalStars += count

                    self.commitSendStars(view: view, count: count, delay: true)
                }

                let title: String
                /*if case .anonymous = privacy {
                 title = self.presentationData.strings.Chat_ToastStarsSent_AnonymousTitle(Int32(self.currentSendStarsUndoCount))
                 } else if case .peer = privacy, let privacyPeer {
                 let rawTitle = self.presentationData.strings.Chat_ToastStarsSent_TitleChannel(Int32(self.currentSendStarsUndoCount))
                 title = rawTitle.replacingOccurrences(of: "{name}", with: privacyPeer.compactDisplayTitle)
                 } else*/ do {
                     title = component.strings.Chat_ToastStarsSent_Title(Int32(totalStars))
                 }

                let textItems = AnimatedTextComponent.extractAnimatedTextString(string: component.strings.Chat_ToastStarsSent_Text("", ""), id: "text", mapping: [
                    0: .number(totalStars, minDigits: 1),
                    1: .text(component.strings.Chat_ToastStarsSent_TextStarAmount(Int32(totalStars)))
                ])

                if let current = self.currentSendStarsUndoController {
                    current.content = .starsSent(context: component.context, title: title, text: textItems, hasUndo: true)
                } else {
                    let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkColorPresentationTheme)
                    let controller = UndoOverlayController(presentationData: presentationData, content: .starsSent(context: component.context, title: title, text: textItems, hasUndo: true), elevatedLayout: false, position: .top, action: { [weak view] action in
                        guard let view else {
                            return false
                        }
                        if case .undo = action {
                            guard let component = view.component else {
                                return false
                            }
                            guard case .liveStream = component.slice.item.storyItem.media else {
                                return false
                            }
                            guard let visibleItem = view.visibleItems[component.slice.item.id], let itemView = visibleItem.view.view as? StoryItemContentComponent.View else {
                                return false
                            }
                            guard let call = itemView.mediaStreamCall else {
                                return false
                            }
                            call.cancelSendStars()
                        }
                        return false
                    })
                    self.currentSendStarsUndoController = controller
                    self.view?.component?.controller()?.present(controller, in: .current)
                }
            }
        }
    }

    private func commitSendStars(view: StoryItemSetContainerComponent.View, count: Int, delay: Bool) {
        guard let component = view.component else {
            return
        }
        guard case .liveStream = component.slice.item.storyItem.media else {
            return
        }
        var isAdmin = false
        guard let visibleItem = view.visibleItems[component.slice.item.id], let itemView = visibleItem.view.view as? StoryItemContentComponent.View else {
            return
        }
        guard let call = itemView.mediaStreamCall else {
            return
        }
        var sendAsPeer: SendAsPeer?
        if let liveChatStateValue = itemView.liveChatState {
            if let currentSendAsPeer = self.currentSendAsPeer {
                sendAsPeer = currentSendAsPeer
            } else {
                sendAsPeer = liveChatStateValue.defaultSendAs.flatMap { defaultSendAs in
                    return self.sendAsData?.availablePeers.first(where: { $0.peer.id == defaultSendAs })
                }
            }

            if liveChatStateValue.isAdmin {
                if let sendAsPeer {
                    isAdmin = sendAsPeer.peer.id == component.context.account.peerId
                } else {
                    isAdmin = true
                }
            }
        }

        call.sendStars(fromId: sendAsPeer?.peer.id, isAdmin: isAdmin, amount: Int64(count), delay: delay)
    }

    func openSendAsSelection(view: StoryItemSetContainerComponent.View, sourceView: UIView, gesture: ContextGesture?) {
        guard let component = view.component, let sendAsData = self.sendAsData, let controller = component.controller() else {
            return
        }
        guard let visibleItemView = view.visibleItems[component.slice.item.id]?.view.view as? StoryItemContentComponent.View else {
            return
        }

        var currentSendAsPeer: SendAsPeer?
        if let currentSendAsPeerValue = self.currentSendAsPeer {
            currentSendAsPeer = currentSendAsPeerValue
        } else {
            currentSendAsPeer = visibleItemView.liveChatState?.defaultSendAs.flatMap { defaultSendAs in
                return self.sendAsData?.availablePeers.first(where: { $0.peer.id == defaultSendAs })
            }
        }

        let focusedItem = component.slice.item
        guard let peerId = focusedItem.peerId else {
            return
        }
        let isPremium = sendAsData.isPremium

        var items: [ContextMenuItem] = []
        items.append(.custom(ChatSendAsPeerTitleContextItem(text: component.strings.Conversation_SendMesageAs.uppercased()), false))
        items.append(.custom(ChatSendAsPeerListContextItem(
            context: component.context,
            chatPeerId: peerId,
            peers: sendAsData.availablePeers,
            selectedPeerId: currentSendAsPeer?.peer.id,
            isPremium: isPremium,
            action: { [weak self, weak view] peer in
                guard let self, let view else {
                    return
                }
                if let foundPeer = self.sendAsData?.availablePeers.first(where: { $0.peer.id == peer.id }) {
                    self.currentSendAsPeer = foundPeer
                    view.state?.updated(transition: .spring(duration: 0.4))
                }
            },
            presentToast: { [weak view] peer in
                guard let view, let component = view.component, let controller = component.controller() else {
                    return
                }
                HapticFeedback().impact()

                let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkColorPresentationTheme)
                controller.present(UndoOverlayController(presentationData: presentationData, content: .invitedToVoiceChat(context: component.context, peer: peer, title: nil, text: presentationData.strings.Conversation_SendMesageAsPremiumInfo, action: presentationData.strings.EmojiInput_PremiumEmojiToast_Action, duration: 3), elevatedLayout: false, action: { [weak view] action in
                    guard let view, let component = view.component, let controller = component.controller() else {
                        return true
                    }
                    if case .undo = action {
                        view.endEditing(true)

                        let introScreen = PremiumIntroScreen(context: component.context, source: .settings)
                        controller.push(introScreen)
                    }
                    return true
                }), in: .current)
            }),
            false
        ))

        final class ReferenceSource: ContextReferenceContentSource {
            let controller: ViewController
            let sourceView: UIView
            let insets: UIEdgeInsets
            let contentInsets: UIEdgeInsets

            init(controller: ViewController, sourceView: UIView, insets: UIEdgeInsets, contentInsets: UIEdgeInsets = UIEdgeInsets()) {
                self.controller = controller
                self.sourceView = sourceView
                self.insets = insets
                self.contentInsets = contentInsets
            }

            func transitionInfo() -> ContextControllerReferenceViewInfo? {
                return ContextControllerReferenceViewInfo(referenceView: self.sourceView, contentAreaInScreenSpace: mainWindowScreenBounds.inset(by: self.insets), insets: self.contentInsets, actionsPosition: .top)
            }
        }

        let presentationData = component.context.sharedContext.currentPresentationData.with { $0 }.withUpdated(theme: defaultDarkColorPresentationTheme)
        let contextController = makeContextController(presentationData: presentationData, source: .reference(ReferenceSource(controller: controller, sourceView: sourceView, insets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 0.0), contentInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 0.0, right: 0.0))), items: .single(ContextController.Items(content: .list(items))), gesture: gesture, workaroundUseLegacyImplementation: false)
        contextController.dismissed = { [weak self, weak view] in
            guard let self, let view else {
                return
            }
            self.isSelectingSendAsPeer = false
            view.state?.updated(transition: .spring(duration: 0.4))
        }
        controller.presentInGlobalOverlay(contextController)

        self.isSelectingSendAsPeer = true
        view.state?.updated(transition: .spring(duration: 0.4))
    }

    func displayLiveStreamSettings(view: StoryItemSetContainerComponent.View) {
        Task { @MainActor [weak self, weak view] in
            guard let self, let view, let component = view.component, let controller = component.controller(), let mediaStreamCall = view.mediaStreamCall else {
                return
            }

            let callState = await (mediaStreamCall.state |> take(1)).get()

            let stateContext = LiveStreamSettingsScreen.StateContext(
                context: component.context,
                mode: .edit(
                    call: mediaStreamCall,
                    displayExternalStream: callState.isUnifiedStream,
                    allowComments: callState.messagesAreEnabled,
                    paidMessageStars: callState.sendPaidMessageStars ?? 0
                ),
                closeFriends: .single([]),
                adminedChannels: .single([]),
                blockedPeersContext: nil
            )
            let _ = await (stateContext.ready |> filter { $0 } |> take(1)).get()
            let settingsScreen = LiveStreamSettingsScreen(
                context: component.context,
                stateContext: stateContext,
                editCategory: { _, _, _, _, _ in
                },
                editBlockedPeers: { _, _, _, _, _ in
                },
                completion: { [weak self, weak view] result in
                    guard let self, let view, let call = view.mediaStreamCall else {
                        return
                    }
                    let _ = self
                    call.updateMessagesEnabled(isEnabled: result.allowComments, sendPaidMessageStars: result.paidMessageStars)
                }
            )
            controller.push(settingsScreen)
        }
    }
}

public class StoryProgressPauseContext {
    fileprivate weak var externalController: ViewController?
    public fileprivate(set) var update: (ViewController?) -> Void = { _ in }

    var hasExternalController: Bool {
        return self.externalController != nil
    }
}
