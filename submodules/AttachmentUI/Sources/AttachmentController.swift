import Foundation
import UIKit
import Display
import AsyncDisplayKit
import SwiftSignalKit
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import TelegramStringFormatting
import UIKitRuntimeUtils
import MediaResources
import LegacyMessageInputPanel
import LegacyMessageInputPanelInputView
import AttachmentTextInputPanelNode
import ChatSendMessageActionUI
import MinimizedContainer
import ComponentFlow
import GlassBackgroundComponent
import TextFormat

public enum AttachmentButtonType: Equatable {
    case gallery
    case file
    case money
    case location
    case todo
    case quickReply
    case contact
    case poll
    case app(AttachMenuBot)
    case gift
    case sticker
    case emoji
    case audio
    case link
    case richText
    case standalone

    public var key: String {
        switch self {
        case .gallery:
            return "gallery"
        case .file:
            return "file"
        case .money:
            return "money"
        case .location:
            return "location"
        case .todo:
            return "todo"
        case .quickReply:
            return "quickReply"
        case .contact:
            return "contact"
        case .poll:
            return "poll"
        case let .app(bot):
            return "app_\(bot.shortName)"
        case .gift:
            return "gift"
        case .sticker:
            return "sticker"
        case .emoji:
            return "emoji"
        case .audio:
            return "audio"
        case .link:
            return "link"
        case .richText:
            return "richText"
        case .standalone:
            return "standalone"
        }
    }

    public static func ==(lhs: AttachmentButtonType, rhs: AttachmentButtonType) -> Bool {
        switch lhs {
        case .gallery:
            if case .gallery = rhs {
                return true
            } else {
                return false
            }
        case .file:
            if case .file = rhs {
                return true
            } else {
                return false
            }
        case .money:
            if case .money = rhs {
                return true
            } else {
                return false
            }
        case .location:
            if case .location = rhs {
                return true
            } else {
                return false
            }
        case .todo:
            if case .todo = rhs {
                return true
            } else {
                return false
            }
        case .quickReply:
            if case .quickReply = rhs {
                return true
            } else {
                return false
            }
        case .contact:
            if case .contact = rhs {
                return true
            } else {
                return false
            }
        case .poll:
            if case .poll = rhs {
                return true
            } else {
                return false
            }
        case let .app(lhsBot):
            if case let .app(rhsBot) = rhs, lhsBot.peer.id == rhsBot.peer.id {
                return true
            } else {
                return false
            }
        case .gift:
            if case .gift = rhs {
                return true
            } else {
                return false
            }
        case .sticker:
            if case .sticker = rhs {
                return true
            } else {
                return false
            }
        case .emoji:
            if case .emoji = rhs {
                return true
            } else {
                return false
            }
        case .audio:
            if case .audio = rhs {
                return true
            } else {
                return false
            }
        case .link:
            if case .link = rhs {
                return true
            } else {
                return false
            }
        case .richText:
            if case .richText = rhs {
                return true
            } else {
                return false
            }
        case .standalone:
            if case .standalone = rhs {
                return true
            } else {
                return false
            }
        }
    }
}

public protocol AttachmentContainable: ViewController, MinimizableController {
    var requestAttachmentMenuExpansion: () -> Void { get set }
    var updateNavigationStack: (@escaping ([AttachmentContainable]) -> ([AttachmentContainable], AttachmentMediaPickerContext?)) -> Void { get set }
    var parentController: () -> ViewController? { get set }
    var updateTabBarAlpha: (CGFloat, ContainedViewLayoutTransition) -> Void { get set }
    var updateTabBarVisibility: (Bool, ContainedViewLayoutTransition) -> Void { get set }
    var cancelPanGesture: () -> Void { get set }
    var isContainerPanning: () -> Bool { get set }
    var isContainerExpanded: () -> Bool { get set }
    var allowsCollapsing: Bool { get }
    var isPanGestureEnabled: (() -> Bool)? { get }
    var isInnerPanGestureEnabled: (() -> Bool)? { get }
    var ignoresInputHeightInRegularLayout: Bool { get }
    var mediaPickerContext: AttachmentMediaPickerContext? { get }
    var getCurrentSendMessageContextMediaPreview: (() -> ChatSendMessageContextScreenMediaPreview?)? { get }

    func isContainerPanningUpdated(_ panning: Bool)

    func resetForReuse()
    func prepareForReuse()

    func requestDismiss(completion: @escaping () -> Void)
    func shouldDismissImmediately() -> Bool

    func beforeMaximize(navigationController: NavigationController, completion: @escaping () -> Void)
}

public extension AttachmentContainable {
    func isContainerPanningUpdated(_ panning: Bool) {

    }

    func resetForReuse() {

    }

    func prepareForReuse() {

    }

    func requestDismiss(completion: @escaping () -> Void) {
        completion()
    }

    func shouldDismissImmediately() -> Bool {
         return true
    }

    func beforeMaximize(navigationController: NavigationController, completion: @escaping () -> Void) {
        completion()
    }

    var minimizedBounds: CGRect? {
        return nil
    }

    var isFullscreen: Bool {
        return false
    }

    var minimizedTopEdgeOffset: CGFloat? {
        return nil
    }

    var minimizedIcon: UIImage? {
        return nil
    }

    var minimizedProgress: Float? {
        return nil
    }

    var allowsCollapsing: Bool {
        return true
    }

    var isPanGestureEnabled: (() -> Bool)? {
        return nil
    }

    var isInnerPanGestureEnabled: (() -> Bool)? {
        return nil
    }

    var ignoresInputHeightInRegularLayout: Bool {
        return false
    }

    var getCurrentSendMessageContextMediaPreview: (() -> ChatSendMessageContextScreenMediaPreview?)? {
        return nil
    }
}

public enum AttachmentMediaPickerSendMode {
    case generic
    case silently
    case whenOnline
}

public enum AttachmentMediaPickerAttachmentMode {
    case media
    case files
}

public protocol AttachmentMediaPickerContext {
    var selectionCount: Signal<Int, NoError> { get }
    var caption: Signal<NSAttributedString?, NoError> { get }

    var hasCaption: Bool { get }
    var captionIsAboveMedia: Signal<Bool, NoError> { get }
    func setCaptionIsAboveMedia(_ captionIsAboveMedia: Bool) -> Void

    var canMakePaidContent: Bool { get }
    var price: Int64? { get }
    func setPrice(_ price: Int64) -> Void

    var hasTimers: Bool { get }

    var loadingProgress: Signal<CGFloat?, NoError> { get }
    var mainButtonState: Signal<AttachmentMainButtonState?, NoError> { get }
    var secondaryButtonState: Signal<AttachmentMainButtonState?, NoError> { get }
    var bottomPanelBackgroundColor: Signal<UIColor?, NoError> { get }

    func mainButtonAction()
    func secondaryButtonAction()

    func setCaption(_ caption: NSAttributedString)
    func send(mode: AttachmentMediaPickerSendMode, attachmentMode: AttachmentMediaPickerAttachmentMode, parameters: ChatSendMessageActionSheetController.SendParameters?)
    func schedule(parameters: ChatSendMessageActionSheetController.SendParameters?)
}

public extension AttachmentMediaPickerContext {
    var selectionCount: Signal<Int, NoError> {
        return .single(0)
    }

    var caption: Signal<NSAttributedString?, NoError> {
        return .single(nil)
    }

    var captionIsAboveMedia: Signal<Bool, NoError> {
        return .single(false)
    }

    var hasCaption: Bool {
        return false
    }

    func setCaptionIsAboveMedia(_ captionIsAboveMedia: Bool) -> Void {
    }

    var canMakePaidContent: Bool {
        return false
    }

    var price: Int64? {
        return nil
    }

    func setPrice(_ price: Int64) -> Void {
    }

    var hasTimers: Bool {
        return false
    }

    var loadingProgress: Signal<CGFloat?, NoError> {
        return .single(nil)
    }

    var mainButtonState: Signal<AttachmentMainButtonState?, NoError> {
        return .single(nil)
    }

    var secondaryButtonState: Signal<AttachmentMainButtonState?, NoError> {
        return .single(nil)
    }

    var bottomPanelBackgroundColor: Signal<UIColor?, NoError> {
        return .single(nil)
    }

    func setCaption(_ caption: NSAttributedString) {
    }

    func send(mode: AttachmentMediaPickerSendMode, attachmentMode: AttachmentMediaPickerAttachmentMode, parameters: ChatSendMessageActionSheetController.SendParameters?) {
    }

    func schedule(parameters: ChatSendMessageActionSheetController.SendParameters?) {
    }

    func mainButtonAction() {
    }

    func secondaryButtonAction() {
    }
}

private func generateShadowImage(glass: Bool) -> UIImage? {
    let shadowInset: CGFloat = 60.0
    let middle: CGFloat = 10.0
    let innerSide = glass ? 62.0 * 2.0 : 10.0 * 2.0
    let side = innerSide + middle + shadowInset * 2.0
    return generateImage(CGSize(width: side, height: side), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))

        context.saveGState()
        context.setShadow(offset: CGSize(), blur: glass ? 80.0 : 60.0, color: UIColor(white: 0.0, alpha: glass ? 0.3 : 0.4).cgColor)

        if glass {
            let firstPath = UIBezierPath(roundedRect: CGRect(x: shadowInset, y: shadowInset, width: innerSide + middle, height: innerSide + middle), cornerRadius: 62.0).cgPath
            let secondPath = UIBezierPath(roundedRect: CGRect(x: shadowInset, y: shadowInset, width: innerSide + middle, height: innerSide * 0.65), cornerRadius: 38.0).cgPath
            context.addPath(firstPath)
            context.addPath(secondPath)
            context.fillPath()

            context.restoreGState()

            context.setBlendMode(.clear)
            context.addPath(firstPath)
            context.addPath(secondPath)
            context.fillPath()
        } else {
            let path = UIBezierPath(roundedRect: CGRect(x: shadowInset, y: shadowInset, width: innerSide, height: innerSide), cornerRadius: 10.0).cgPath
            context.addPath(path)
            context.fillPath()

            context.restoreGState()

            context.setBlendMode(.clear)
            context.addPath(path)
            context.fillPath()
        }
    })?.stretchableImage(withLeftCapWidth: Int(side / 2.0), topCapHeight: Int(side / 2.0))
}

private func generateMaskImage(glass: Bool) -> UIImage? {
    return generateImage(CGSize(width: 390.0, height: 220.0), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))

        context.setFillColor(UIColor.white.cgColor)

        if glass {
            let firstPath = UIBezierPath(roundedRect: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 209.0), cornerRadius: 62.0).cgPath
            let secondPath = UIBezierPath(roundedRect: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 130.0), cornerRadius: 38.0).cgPath
            context.addPath(firstPath)
            context.addPath(secondPath)
            context.fillPath()
        } else {
            let path = UIBezierPath(roundedRect: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 209.0), cornerRadius: 10.0).cgPath
            context.addPath(path)
            context.fillPath()
        }
        try? drawSvgPath(context, path: "M183.219,208.89 H206.781 C205.648,208.89 204.567,209.371 203.808,210.214 L197.23,217.523 C196.038,218.848 193.962,218.848 192.77,217.523 L186.192,210.214 C185.433,209.371 184.352,208.89 183.219,208.89 Z ")
    })?.stretchableImage(withLeftCapWidth: 195, topCapHeight: 110)
}

public class AttachmentController: ViewController, MinimizableController {
    public enum Style {
        case glass
        case legacy
    }

    private let context: AccountContext
    private let updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    private let style: Style
    private let chatLocation: ChatLocation?
    private let isScheduledMessages: Bool
    private let isEditingMessage: Bool
    private var buttons: [AttachmentButtonType]
    private let initialButton: AttachmentButtonType
    private let fromMenu: Bool
    private var hasTextInput: Bool
    private let isFullSize: Bool
    private let roundsTopCornersInRegularLayout: Bool
    private let customEmojiAvailable: Bool
    public var animateAppearance: Bool = false

    public var willDismiss: () -> Void = {}
    public var didDismiss: () -> Void = {}

    public var mediaPickerContext: AttachmentMediaPickerContext? {
        get {
            return self.node.mediaPickerContext
        }
        set {
            self.node.mediaPickerContext = newValue
        }
    }

    private let _ready = Promise<Bool>()
    override public var ready: Promise<Bool> {
        return self._ready
    }

    public private(set) var minimizedTopEdgeOffset: CGFloat?
    public private(set) var minimizedBounds: CGRect?
    public var minimizedIcon: UIImage? {
        return self.mainController.minimizedIcon
    }

    public var isFullscreen: Bool {
        return self.mainController.isFullscreen
    }

    public weak var attachmentButton: UIView?
    public var attachmentButtonContentSnapshot: (() -> UIView?)?

    private final class Node: ASDisplayNode {
        private weak var controller: AttachmentController?
        fileprivate let dim: ASDisplayNode
        private let shadowNode: ASImageNode
        fileprivate let container: AttachmentContainer
        let panel: AttachmentPanel

        fileprivate var currentType: AttachmentButtonType?
        fileprivate var currentControllers: [AttachmentContainable] = []

        private var validLayout: ContainerViewLayout?
        private var modalProgress: CGFloat = 0.0
        fileprivate var isDismissing = false
        /// The compact open's motion (the slide up, the attach-button morph) is running.
        private var isAppearing = false
        /// `minimize()` until the navigation controller marks the controller minimized, which it does after a layout.
        private var isStartingMinimize = false

        private let captionDisposable = MetaDisposable()
        private let mediaSelectionCountDisposable = MetaDisposable()

        private let loadingProgressDisposable = MetaDisposable()
        private let mainButtonStateDisposable = MetaDisposable()
        private let secondaryButtonStateDisposable = MetaDisposable()
        private let bottomPanelBackgroundColorDisposable = MetaDisposable()

        private var selectionCount: Int = 0

        var mediaPickerContext: AttachmentMediaPickerContext? {
            didSet {
                if let mediaPickerContext = self.mediaPickerContext {
                    self.captionDisposable.set((mediaPickerContext.caption
                    |> deliverOnMainQueue).startStrict(next: { [weak self] caption in
                        if let strongSelf = self {
                            strongSelf.panel.updateCaption(caption ?? NSAttributedString())
                        }
                    }))
                    self.mediaSelectionCountDisposable.set((mediaPickerContext.selectionCount
                    |> deliverOnMainQueue).startStrict(next: { [weak self] count in
                        if let strongSelf = self {
                            strongSelf.updateSelectionCount(count)
                        }
                    }))
                    self.loadingProgressDisposable.set((mediaPickerContext.loadingProgress
                    |> deliverOnMainQueue).startStrict(next: { [weak self] progress in
                        if let strongSelf = self {
                            strongSelf.panel.updateLoadingProgress(progress)
                            if let layout = strongSelf.validLayout {
                                strongSelf.containerLayoutUpdated(layout, transition: .animated(duration: 0.5, curve: .spring))
                            }
                        }
                    }))
                    self.mainButtonStateDisposable.set((mediaPickerContext.mainButtonState
                    |> deliverOnMainQueue).startStrict(next: { [weak self] mainButtonState in
                        if let strongSelf = self {
                            let _ = (strongSelf.panel.animatingTransitionPromise.get()
                            |> filter { value in
                                return !value
                            }
                            |> take(1)).startStandalone(next: { [weak self] _ in
                                if let strongSelf = self {
                                    strongSelf.panel.updateMainButtonState(mainButtonState)
                                    if let layout = strongSelf.validLayout {
                                        strongSelf.containerLayoutUpdated(layout, transition: .animated(duration: 0.5, curve: .spring))
                                    }
                                }
                            })
                        }
                    }))
                    self.secondaryButtonStateDisposable.set((mediaPickerContext.secondaryButtonState
                    |> deliverOnMainQueue).startStrict(next: { [weak self] mainButtonState in
                        if let strongSelf = self {
                            let _ = (strongSelf.panel.animatingTransitionPromise.get()
                            |> filter { value in
                                return !value
                            }
                            |> take(1)).startStandalone(next: { [weak self] _ in
                                if let strongSelf = self {
                                    strongSelf.panel.updateSecondaryButtonState(mainButtonState)
                                    if let layout = strongSelf.validLayout {
                                        strongSelf.containerLayoutUpdated(layout, transition: .animated(duration: 0.5, curve: .spring))
                                    }
                                }
                            })
                        }
                    }))
                    self.bottomPanelBackgroundColorDisposable.set((mediaPickerContext.bottomPanelBackgroundColor
                    |> deliverOnMainQueue).startStrict(next: { [weak self] color in
                        if let strongSelf = self {
                            let _ = (strongSelf.panel.animatingTransitionPromise.get()
                            |> filter { value in
                                return !value
                            }
                            |> take(1)).startStandalone(next: { [weak self] _ in
                                if let strongSelf = self {
                                    strongSelf.panel.updateCustomBottomPanelBackgroundColor(color)
                                }
                            })
                        }
                    }))
                } else {
                    self.updateSelectionCount(0)
                    self.mediaSelectionCountDisposable.set(nil)
                    self.loadingProgressDisposable.set(nil)
                    self.mainButtonStateDisposable.set(nil)
                    self.secondaryButtonStateDisposable.set(nil)
                    self.bottomPanelBackgroundColorDisposable.set(nil)
                }
            }
        }

        private let wrapperNode: ASDisplayNode

        private var presentationData: PresentationData
        private var presentationDataDisposable: Disposable?

        private var isMinimizing = false

        init(controller: AttachmentController) {
            self.controller = controller

            if let updatedPresentationData = controller.updatedPresentationData {
                self.presentationData = updatedPresentationData.initial
            } else {
                self.presentationData = controller.context.sharedContext.currentPresentationData.with { $0 }
            }

            self.dim = ASDisplayNode()
            self.dim.alpha = 0.0
            self.dim.backgroundColor = UIColor(white: 0.0, alpha: 0.25)

            self.shadowNode = ASImageNode()
            self.shadowNode.isUserInteractionEnabled = false

            self.wrapperNode = ASDisplayNode()
            self.wrapperNode.clipsToBounds = true

            self.container = AttachmentContainer(presentationData: self.presentationData, isFullSize: controller.isFullSize, glass: controller._hasGlassStyle, hasPill: controller.style == .glass, roundsTopCornersInRegularLayout: controller.roundsTopCornersInRegularLayout)
            self.container.canHaveKeyboardFocus = true

            let panelStyle: AttachmentPanel.Style
            switch controller.style {
            case .glass:
                panelStyle = .glass
            case .legacy:
                panelStyle = .legacy
            }

            self.panel = AttachmentPanel(controller: controller, style: panelStyle, context: controller.context, chatLocation: controller.chatLocation, isScheduledMessages: controller.isScheduledMessages, isEditingMessage: controller.isEditingMessage, customEmojiAvailable: controller.customEmojiAvailable, updatedPresentationData: controller.updatedPresentationData)
            self.panel.fromMenu = controller.fromMenu
            self.panel.isStandalone = controller.isStandalone

            super.init()

            self.clipsToBounds = false

            self.addSubnode(self.dim)
            self.addSubnode(self.shadowNode)
            self.addSubnode(self.wrapperNode)

            self.container.controllerRemoved = { [weak self] controller in
                if let strongSelf = self, let layout = strongSelf.validLayout, !strongSelf.isDismissing {
                    strongSelf.currentControllers = strongSelf.currentControllers.filter { $0 !== controller }
                    strongSelf.containerLayoutUpdated(layout, transition: .immediate)
                }
            }

            self.container.updateModalProgress = { [weak self] progress, topInset, bounds, transition in
                if let strongSelf = self, let controller = strongSelf.controller,  let layout = strongSelf.validLayout, !strongSelf.isDismissing {
                    var transition = transition
                    if strongSelf.container.supernode == nil {
                        transition = .animated(duration: 0.5, curve: .spring)
                    }

                    strongSelf.modalProgress = progress
                    strongSelf.controller?.minimizedTopEdgeOffset = topInset
                    strongSelf.controller?.minimizedBounds = bounds

                    if !strongSelf.isMinimizing {
                        if controller.style != .glass || strongSelf.didMaximizeOnce {
                            strongSelf.controller?.updateModalStyleOverlayTransitionFactor(progress, transition: transition)
                        }
                        strongSelf.containerLayoutUpdated(layout, transition: transition)
                    }
                }
            }
            self.container.isReadyUpdated = { [weak self] in
                if let strongSelf = self, let layout = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout, transition: .animated(duration: 0.5, curve: .spring))
                }
            }

            self.container.interactivelyDismissed = { [weak self] velocity in
                guard let self, let controller = self.controller, let layout = self.validLayout else {
                    return true
                }
                let damping: CGFloat = 180.0
                var delta = layout.size.height
                if let minimizedTopEdgeOffset = controller.minimizedTopEdgeOffset {
                    delta -= minimizedTopEdgeOffset
                }
                let initialVelocity: CGFloat = delta > 0.0 ? velocity / delta : 0.0

                if controller.shouldMinimizeOnSwipe?(self.currentType) == true {
                    self.minimize(damping: damping, initialVelocity: initialVelocity)
                    return false
                } else {
                    controller.willDismiss()
                    self.animateOut(damping: damping, initialVelocity: initialVelocity, completion: {
                        self.controller?.dismiss(animated: false)
                    })
                }
                return true
            }

            self.container.isPanningUpdated = { [weak self] value in
                if let strongSelf = self, let currentController = strongSelf.currentControllers.last, !value {
                    currentController.isContainerPanningUpdated(value)
                }
            }

            self.container.isPanGestureEnabled = { [weak self] in
                guard let self, let currentController = self.currentControllers.last else {
                    return true
                }
                if let isPanGestureEnabled = currentController.isPanGestureEnabled {
                    return isPanGestureEnabled()
                } else {
                    return true
                }
            }

            self.container.isInnerPanGestureEnabled = { [weak self] in
                guard let self, let currentController = self.currentControllers.last else {
                    return true
                }
                if let isInnerPanGestureEnabled = currentController.isInnerPanGestureEnabled {
                    return isInnerPanGestureEnabled()
                } else {
                    return true
                }
            }

            self.container.shouldCancelPanGesture = { [weak self] in
                if let strongSelf = self, let currentController = strongSelf.currentControllers.last {
                    if !currentController.shouldDismissImmediately() {
                        return true
                    } else {
                        return false
                    }
                } else {
                    return false
                }
            }

            self.container.requestDismiss = { [weak self] in
                if let strongSelf = self, let currentController = strongSelf.currentControllers.last {
                    currentController.requestDismiss { [weak self] in
                        if let strongSelf = self {
                            strongSelf.controller?.dismiss(animated: true)
                        }
                    }
                }
            }

            self.panel.selectionChanged = { [weak self] type in
                if let strongSelf = self {
                    return strongSelf.switchToController(type)
                } else {
                    return false
                }
            }

            self.panel.longPressed = { [weak self] _ in
                if let strongSelf = self, let currentController = strongSelf.currentControllers.last {
                    currentController.longTapWithTabBar?()
                }
            }

            self.panel.beganTextEditing = { [weak self] in
                if let strongSelf = self {
                    strongSelf.container.update(isExpanded: true, transition: .animated(duration: 0.5, curve: .spring))
                }
            }

            self.panel.textUpdated = { [weak self] text in
                if let strongSelf = self {
                    strongSelf.mediaPickerContext?.setCaption(text)
                }
            }

            self.panel.sendMessagePressed = { [weak self] mode, parameters in
                if let strongSelf = self {
                    switch mode {
                    case .generic:
                        strongSelf.mediaPickerContext?.send(mode: .generic, attachmentMode: .media, parameters: parameters)
                    case .silent:
                        strongSelf.mediaPickerContext?.send(mode: .silently, attachmentMode: .media, parameters: parameters)
                    case .schedule:
                        strongSelf.mediaPickerContext?.schedule(parameters: parameters)
                    case .whenOnline:
                        strongSelf.mediaPickerContext?.send(mode: .whenOnline, attachmentMode: .media, parameters: parameters)
                    }
                }
            }
            self.panel.invokeAICompose = { [weak self] in
                Task { @MainActor in
                    guard let self, let controller = self.controller, let mediaPickerContext = self.mediaPickerContext else {
                        return
                    }

                    guard let caption = await mediaPickerContext.caption.get() else {
                        return
                    }
                    if caption.length == 0 {
                        return
                    }

                    let textProcessingScreen = await controller.context.sharedContext.makeTextProcessingScreen(
                        context: controller.context,
                        theme: self.presentationData.theme,
                        mode: .edit(
                            saveRestoreStateId: nil,
                            completion: { [weak self] text in
                                guard let self, let mediaPickerContext = self.mediaPickerContext else {
                                    return
                                }
                                // Captions are plain text with entities; the API only returns a rich result for rich input.
                                guard case let .plain(text, entities) = text else {
                                    return
                                }
                                self.panel.updateCaption(chatInputStateStringWithAppliedEntities(text, entities: entities))
                                mediaPickerContext.setCaption(chatInputStateStringWithAppliedEntities(text, entities: entities))
                            },
                            send: { [weak self] text in
                                guard let self, let mediaPickerContext = self.mediaPickerContext else {
                                    return
                                }
                                // Captions are plain text with entities; the API only returns a rich result for rich input.
                                guard case let .plain(text, entities) = text else {
                                    return
                                }
                                mediaPickerContext.setCaption(chatInputStateStringWithAppliedEntities(text, entities: entities))
                                mediaPickerContext.send(mode: .generic, attachmentMode: .media, parameters: nil)
                            },
                            sendContextActions: nil
                        ),
                        inputText: .plain(text: caption.string, entities: []),
                        copyResult: nil,
                        translateChat: nil
                    )
                    self.controller?.push(textProcessingScreen)
                }
            }

            self.panel.onMainButtonPressed = { [weak self] in
                if let strongSelf = self {
                    strongSelf.mediaPickerContext?.mainButtonAction()
                }
            }

            self.panel.onSecondaryButtonPressed = { [weak self] in
                if let strongSelf = self {
                    strongSelf.mediaPickerContext?.secondaryButtonAction()
                }
            }

            self.panel.requestLayout = { [weak self] in
                if let strongSelf = self, let layout = strongSelf.validLayout {
                    strongSelf.containerLayoutUpdated(layout, transition: .animated(duration: 0.2, curve: .easeInOut))
                }
            }

            self.panel.present = { [weak self] c in
                if let strongSelf = self {
                    strongSelf.controller?.present(c, in: .window(.root))
                }
            }

            self.panel.presentInGlobalOverlay = { [weak self] c in
                if let strongSelf = self {
                    strongSelf.controller?.presentInGlobalOverlay(c, with: nil)
                }
            }
            self.panel.getNavigationController = { [weak self] in
                guard let controller = self?.controller else {
                    return nil
                }
                return controller.navigationController as? NavigationController
            }

            self.panel.getCurrentSendMessageContextMediaPreview = { [weak self] in
                guard let self, let currentController = self.currentControllers.last else {
                    return nil
                }

                return currentController.getCurrentSendMessageContextMediaPreview?()
            }

            if let updatedPresentationData = controller.updatedPresentationData {
                self.presentationDataDisposable = (updatedPresentationData.signal
                |> deliverOnMainQueue).start(next: { [weak self] presentationData in
                    guard let self else {
                        return
                    }
                    self.presentationData = presentationData
                    self.container.presentationData = presentationData
                })
            }
        }

        deinit {
            self.captionDisposable.dispose()
            self.mediaSelectionCountDisposable.dispose()
            self.loadingProgressDisposable.dispose()
            self.mainButtonStateDisposable.dispose()
            self.secondaryButtonStateDisposable.dispose()
            self.bottomPanelBackgroundColorDisposable.dispose()
            self.presentationDataDisposable?.dispose()
        }

        private var inputContainerHeight: CGFloat?
        private var inputContainerNode: ASDisplayNode?
        override func didLoad() {
            super.didLoad()

            self.view.disablesInteractiveModalDismiss = true

            self.dim.view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.dimTapGesture(_:))))

            if let controller = self.controller {
                let _ = self.switchToController(controller.initialButton)
                if case let .app(bot) = controller.initialButton {
                    if let index = controller.buttons.firstIndex(where: {
                        if case let .app(otherBot) = $0, otherBot.peer.id == bot.peer.id {
                            return true
                        } else {
                            return false
                        }
                    }) {
                        self.panel.updateSelectedIndex(index)
                    }
                } else if controller.initialButton != .standalone {
                    if let index = controller.buttons.firstIndex(where: {
                        if $0 == controller.initialButton {
                            return true
                        } else {
                            return false
                        }
                    }) {
                        self.panel.updateSelectedIndex(index)
                    }
                }
            }

            if let (inputContainerHeight, inputContainerNode, _) = self.controller?.getInputContainerNode() {
                self.inputContainerHeight = inputContainerHeight
                self.inputContainerNode = inputContainerNode
                self.addSubnode(inputContainerNode)
            }
        }

        private var didMaximizeOnce = false
        fileprivate func minimize(damping: CGFloat? = nil, initialVelocity: CGFloat? = nil) {
            guard let controller = self.controller, let navigationController = controller.navigationController as? NavigationController else {
                return
            }
            // The minimized card captures the sheet where it belongs, not half-grown inside the appearance's views.
            self.finishGlassAppearance()
            self.isStartingMinimize = true
            self.updateCornersHeldRounded(transition: .animated(duration: 0.3, curve: .easeInOut))
            navigationController.minimizeViewController(controller, damping: damping, velocity: initialVelocity, beforeMaximize: { [weak self, weak controller] navigationController, completion in
                self?.didMaximizeOnce = true
                controller?.mainController.beforeMaximize(navigationController: navigationController, completion: completion)
            }, setupContainer: { [weak self] current in
                let minimizedContainer: MinimizedContainerImpl?
                if let current = current as? MinimizedContainerImpl {
                    minimizedContainer = current
                } else if let context = self?.controller?.context {
                    minimizedContainer = MinimizedContainerImpl(sharedContext: context.sharedContext)
                } else {
                    minimizedContainer = nil
                }
                return minimizedContainer
            }, animated: true)
            // `isMinimized` holds the corners from here.
            self.isStartingMinimize = false
            self.updateCornersHeldRounded(transition: .animated(duration: 0.3, curve: .easeInOut))

            self.dim.isHidden = true

            self.isMinimizing = true
            self.container.update(isExpanded: true, force: true, transition: .immediate)
            self.isMinimizing = false

            Queue.mainQueue().after(0.45, {
                self.dim.isHidden = false
            })
        }

        fileprivate func updateSelectionCount(_ count: Int, animated: Bool = true) {
            self.selectionCount = count
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout, transition: animated ? .animated(duration: 0.5, curve: .spring) : .immediate)
            }
        }

        @objc func dimTapGesture(_ recognizer: UITapGestureRecognizer) {
            guard !self.isDismissing else {
                return
            }
            if case .ended = recognizer.state {
                if let lastController = self.currentControllers.last {
                    if let controller = self.controller, let layout = self.validLayout, !layout.metrics.isTablet, controller.shouldMinimizeOnSwipe?(self.currentType) == true {
                        self.minimize()
                        return
                    }
                    lastController.requestDismiss(completion: { [weak self] in
                        self?.controller?.dismiss(animated: true)
                    })
                } else {
                    self.controller?.dismiss(animated: true)
                }
            }
        }

        func switchToController(_ type: AttachmentButtonType, animated: Bool = true) -> Bool {
            guard self.currentType != type else {
                if self.isAnimating {
                    return false
                }
                if let controller = self.currentControllers.last {
                    controller.scrollToTopWithTabBar?()
                    controller.requestAttachmentMenuExpansion()
                }
                return true
            }
            let previousType = self.currentType
            let shouldSwitch = self.controller?.requestController(type, { [weak self] controller, mediaPickerContext in
                if let strongSelf = self {
                    if let controller = controller  {
                        if strongSelf.controller?._hasGlassStyle == true {
                            controller._hasGlassStyle = true
                        }
                        strongSelf.controller?._ready.set(controller.ready.get())
                        controller._presentedInModal = true
                        controller.navigation_setPresenting(strongSelf.controller)
                        controller.requestAttachmentMenuExpansion = { [weak self] in
                            if let strongSelf = self, !strongSelf.container.isTracking {
                                strongSelf.container.update(isExpanded: true, transition: .animated(duration: 0.5, curve: .spring))
                            }
                        }
                        controller.updateNavigationStack = { [weak self] f in
                            if let strongSelf = self {
                                let (controllers, mediaPickerContext) = f(strongSelf.currentControllers)
                                strongSelf.currentControllers = controllers
                                strongSelf.mediaPickerContext = mediaPickerContext
                                if let layout = strongSelf.validLayout {
                                    strongSelf.containerLayoutUpdated(layout, transition: .animated(duration: 0.5, curve: .spring))
                                }
                            }
                        }
                        controller.parentController = { [weak self] in
                            guard let self else {
                                return nil
                            }
                            return self.controller
                        }
                        controller.updateTabBarAlpha = { [weak self, weak controller] alpha, transition in
                            if let strongSelf = self, strongSelf.currentControllers.contains(where: { $0 === controller }) {
                                strongSelf.panel.updateBackgroundAlpha(alpha, transition: transition)
                            }
                        }
                        controller.updateTabBarVisibility = { [weak self, weak controller] isVisible, transition in
                            if let strongSelf = self, strongSelf.currentControllers.contains(where: { $0 === controller }) {
                                strongSelf.updateIsPanelVisible(isVisible, transition: transition)
                            }
                        }

                        controller.cancelPanGesture = { [weak self] in
                            if let strongSelf = self {
                                strongSelf.container.cancelPanGesture()
                            }
                        }

                        controller.isContainerPanning = { [weak self] in
                            if let strongSelf = self {
                                return strongSelf.container.isPanning
                            } else {
                                return false
                            }
                        }

                        controller.isContainerExpanded = { [weak self] in
                            if let strongSelf = self {
                                return strongSelf.container.isExpanded
                            } else {
                                return false
                            }
                        }

                        let previousController = strongSelf.currentControllers.last
                        strongSelf.currentControllers = [controller]

                        if previousType != nil && animated {
                            strongSelf.animateSwitchTransition(controller, previousController: previousController)
                        }

                        if let layout = strongSelf.validLayout {
                            strongSelf.switchingController = true
                            strongSelf.containerLayoutUpdated(layout, transition: animated ? .animated(duration: 0.3, curve: .spring) : .immediate)
                            strongSelf.switchingController = false
                        }
                    }
                    strongSelf.mediaPickerContext = mediaPickerContext
                }
            }) ?? true
            if shouldSwitch {
                self.currentType = type
            }
            return shouldSwitch
        }

        private func animateSwitchTransition(_ controller: AttachmentContainable, previousController: AttachmentContainable?) {
            guard let snapshotView = self.container.container.view.snapshotView(afterScreenUpdates: false) else {
                return
            }
            snapshotView.alpha = 0.0
            snapshotView.frame = self.container.container.frame
            self.container.bottomClipNode.view.insertSubview(snapshotView, at: self.container.bottomClipNode.view.subviews.count)

            let _ = (controller.ready.get()
            |> filter {
                $0
            }
            |> take(1)
            |> deliverOnMainQueue).startStandalone(next: { [weak self, weak snapshotView] _ in
                guard let strongSelf = self, let layout = strongSelf.validLayout else {
                    return
                }
                let _ = layout
                if case .compact = layout.metrics.widthClass {
                    let offset = 10.0

                    let initialPosition = strongSelf.container.wrappingNode.layer.position
                    let targetPosition = initialPosition.offsetBy(dx: 0.0, dy: offset)
                    var startPosition = initialPosition
                    if let presentation = strongSelf.container.wrappingNode.layer.presentation() {
                        startPosition = presentation.position
                    }

                    strongSelf.container.wrappingNode.layer.animatePosition(from: startPosition, to: targetPosition, duration: 0.2, removeOnCompletion: false, completion: { [weak self] finished in
                        if let strongSelf = self, finished {
                            strongSelf.container.wrappingNode.layer.animateSpring(from: NSValue(cgPoint: targetPosition), to: NSValue(cgPoint: initialPosition), keyPath: "position", duration: 0.3, delay: 0.0, initialVelocity: 0.0, damping: 70.0, removeOnCompletion: false, completion: { [weak self] finished in
                                if finished {
                                    self?.container.wrappingNode.layer.removeAllAnimations()
                                }
                            })
                        }
                    })
                }

                snapshotView?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.23, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                    snapshotView?.removeFromSuperview()
                    previousController?.resetForReuse()
                })
            })
        }

        private var isAnimating = false
        private var pendingRegularLayoutAnimateIn = false

        /// The attach-button morph of a glass appearance while it runs. Every dismissal that starts before it
        /// ends takes its views over (`takeOverGlassAppearance`) and moves them from where they are, instead of
        /// leaving them to finish growing to the full sheet on top of the dismissal.
        private final class GlassAppearanceTransition {
            let containerView: ClipContainerView
            let localGlassView: GlassBackgroundView
            let buttonIcon: UIView
            let sourceGlassView: GlassBackgroundView
            let targetFrame: CGRect
            let initialContainerBounds: CGRect
            let initialContainerFrame: CGRect
            let startTime: Double

            init(containerView: ClipContainerView, localGlassView: GlassBackgroundView, buttonIcon: UIView, sourceGlassView: GlassBackgroundView, targetFrame: CGRect, initialContainerBounds: CGRect, initialContainerFrame: CGRect, startTime: Double) {
                self.containerView = containerView
                self.localGlassView = localGlassView
                self.buttonIcon = buttonIcon
                self.sourceGlassView = sourceGlassView
                self.targetFrame = targetFrame
                self.initialContainerBounds = initialContainerBounds
                self.initialContainerFrame = initialContainerFrame
                self.startTime = startTime
            }
        }
        private var glassAppearanceTransition: GlassAppearanceTransition?

        // The glass appearance's curves, which a dismissal that takes it over reverses (`reversalSpringVelocity`).
        private static let glassAppearancePositionCurve: ContainedViewLayoutTransitionCurve = .customSpring(damping: 110.0, initialVelocity: 1.1)
        private static let glassAppearancePositionDuration: Double = 0.4
        private static let glassAppearanceScaleCurve: ContainedViewLayoutTransitionCurve = .customSpring(damping: 110.0, initialVelocity: 0.0)
        private static let glassAppearanceScaleDuration: Double = 0.45
        private static let glassAppearanceCornersCurve: ContainedViewLayoutTransitionCurve = .easeInOut
        private static let glassAppearanceCornersDuration: Double = 0.2
        
        // The glass dismissal's springs (`.customSpring(damping:initialVelocity:)`), whose initial velocity a reversal computes.
        private static let glassDismissalPositionDamping: CGFloat = 110.0
        private static let glassDismissalPositionDuration: Double = 0.4
        private static let glassDismissalCornersDamping: CGFloat = 124.0
        private static let glassDismissalCornersDuration: Double = 0.2
        private static let glassDismissalScaleDamping: CGFloat = 124.0
        private static let glassDismissalScaleDuration: Double = 0.3
        
        /// Stops a running glass appearance where it is on screen, for an animated dismissal: its completion no longer
        /// puts the sheet back and the attach button's own glass shows again. Its views hold the sheet until the
        /// dismissal ends (`restoreAfterGlassAppearance`). `elapsed` is how long it has been on screen.
        private func takeOverGlassAppearance() -> (transition: GlassAppearanceTransition, elapsed: Double)? {
            guard let appearanceTransition = self.glassAppearanceTransition else {
                return nil
            }
            self.glassAppearanceTransition = nil
            
            // Its animations begin at the commit after `animateIn`, which a heavy first layout delays.
            let layer = appearanceTransition.containerView.layer
            var elapsed = CACurrentMediaTime() - appearanceTransition.startTime
            for key in layer.animationKeys() ?? [] {
                if let animation = layer.animation(forKey: key), animation.beginTime > 0.0 {
                    elapsed = layer.convertTime(CACurrentMediaTime(), from: nil) - animation.beginTime
                    break
                }
            }
            
            self.container.suppressesBottomCorners = false
            // The dismissal holds the corners from here.
            self.isAppearing = false
            appearanceTransition.containerView.pinToPresentation()
            appearanceTransition.sourceGlassView.isHidden = false
            return (appearanceTransition, elapsed)
        }
        
        /// What a glass appearance's completion does: the sheet back in place at its full size, the appearance's views
        /// gone, the attach button's glass shown. A dismissal that ends with the sheet off screen does not put it back
        /// (`reattach`): the controller removes it, and the next layout adds it again.
        private func restoreAfterGlassAppearance(_ appearanceTransition: GlassAppearanceTransition, reattach: Bool = true) {
            self.container.suppressesBottomCorners = false
            self.container.bounds = appearanceTransition.initialContainerBounds
            self.container.frame = appearanceTransition.initialContainerFrame
            if reattach {
                self.wrapperNode.addSubnode(self.container)
            }
            appearanceTransition.containerView.removeFromSuperview()
            appearanceTransition.sourceGlassView.isHidden = false
            self.isAnimating = false
            self.isAppearing = false
            self.updateCornersHeldRounded(transition: .animated(duration: 0.3, curve: .easeInOut))
        }

        /// A full-screen child's corners are square only with the sheet at rest
        /// (`AttachmentContainer.setHoldsCornersRounded`): they stay rounded while it opens and closes, and while it is
        /// minimized.
        fileprivate func updateCornersHeldRounded(transition: ContainedViewLayoutTransition) {
            let holdsCornersRounded = self.isAppearing || self.isStartingMinimize || self.isDismissing || self.controller?.isMinimized == true
            self.container.setHoldsCornersRounded(holdsCornersRounded, transition: transition)
        }
        
        /// Ends a running glass appearance at once, as its completion would: for a minimize and a dismissal without
        /// animation, which both need the sheet where it belongs.
        fileprivate func finishGlassAppearance() {
            guard let appearanceTransition = self.glassAppearanceTransition else {
                return
            }
            self.glassAppearanceTransition = nil
            self.restoreAfterGlassAppearance(appearanceTransition)
        }

        override func didEnterHierarchy() {
            super.didEnterHierarchy()

            if self.pendingRegularLayoutAnimateIn {
                self.pendingRegularLayoutAnimateIn = false
                if !self.isDismissing {
                    self.animateIn()
                }
            }
        }

        func animateIn() {
            guard let layout = self.validLayout, let controller = self.controller else {
                return
            }

            if layout.metrics.widthClass == .regular, controller.animateAppearance, controller.roundsTopCornersInRegularLayout, !self.isInHierarchy {
                self.pendingRegularLayoutAnimateIn = true
                return
            }

            self.isAnimating = true
            self.container.isUserInteractionEnabled = true
            if case .regular = layout.metrics.widthClass {
                if controller.animateAppearance {
                    let transition = ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring)
                    if controller.roundsTopCornersInRegularLayout {
                        // Navigation owns the root node's frame. Animate the panel layers
                        // additively so subsequent layout updates preserve the entrance.
                        transition.animatePositionAdditive(node: self.wrapperNode, offset: layout.size.height, completion: { [weak self] _ in
                            self?.isAnimating = false
                        })
                        transition.animatePositionAdditive(node: self.shadowNode, offset: layout.size.height, completion: { _ in })
                    } else {
                        let targetPosition = self.position
                        let startPosition = targetPosition.offsetBy(dx: 0.0, dy: layout.size.height)

                        self.position = startPosition
                        transition.animateView(allowUserInteraction: true, {
                            self.position = targetPosition
                        }, completion: { _ in
                            self.isAnimating = false
                        })
                    }
                } else {
                    self.isAnimating = false
                }
                ContainedViewLayoutTransition.animated(duration: 0.3, curve: .linear).updateAlpha(node: self.dim, alpha: 0.1)
            } else {
                ContainedViewLayoutTransition.animated(duration: 0.3, curve: .linear).updateAlpha(node: self.dim, alpha: 1.0)

                if case .glass = controller.style, let attachmentButton = controller.attachmentButton {
                    let positionTransition: ContainedViewLayoutTransition = .animated(duration: Node.glassAppearancePositionDuration, curve: Node.glassAppearancePositionCurve)
                    let cornersTransition: ContainedViewLayoutTransition = .animated(duration: Node.glassAppearanceCornersDuration, curve: Node.glassAppearanceCornersCurve)
                    let scaleTransition: ContainedViewLayoutTransition = .animated(duration: Node.glassAppearanceScaleDuration, curve: Node.glassAppearanceScaleCurve)

                    let buttonTransition = ContainedViewLayoutTransition.animated(duration: 0.15, curve: .easeInOut)

                    let targetFrame = self.container.clipNode.view.convert(self.container.clipNode.view.bounds, to: self.view)

                    let sourceButtonFrame = attachmentButton.convert(attachmentButton.bounds, to: self.view)
                    let sourceButtonScale = sourceButtonFrame.width / targetFrame.width

                    if let sourceGlassView = findParentGlassBackgroundView(attachmentButton), let glassParams = sourceGlassView.params {
                        let containerView = ClipContainerView()
                        containerView.update(bounds: CGRect(origin: CGPoint(x: 0.0, y: (targetFrame.height - targetFrame.width) * 0.5), size: CGSize(width: targetFrame.width, height: targetFrame.width)), cornerRadii: CornerRadii(uniform: targetFrame.width * 0.5), boundsTransition: .immediate, cornersTransition: .immediate)
                        containerView.frame = targetFrame
                        self.view.addSubview(containerView)

                        let localGlassView = GlassBackgroundView()
                        localGlassView.update(
                            size: targetFrame.size,
                            cornerRadius: 0.0,
                            isDark: glassParams.isDark,
                            tintColor: glassParams.tintColor,
                            transition: .immediate
                        )
                        localGlassView.frame = CGRect(origin: .zero, size: targetFrame.size)
                        containerView.contentView.addSubview(localGlassView)

                        let initialContainerBounds = self.container.bounds
                        let initialContainerFrame = self.container.frame

                        let clipInnerFrame = self.container.container.view.convert(self.container.container.view.bounds, to: self.container.view)
                        self.container.bounds = CGRect(origin: .zero, size: self.container.bounds.size)
                        self.container.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((targetFrame.width - self.container.frame.width) / 2.0), y: -clipInnerFrame.minY), size: self.container.frame.size)
                        self.container.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                        self.container.suppressesBottomCorners = true
                        self.isAppearing = true
                        self.updateCornersHeldRounded(transition: .immediate)
                        containerView.contentView.addSubnode(self.container)

                        let buttonIcon = controller.attachmentButtonMorphContent(size: sourceButtonFrame.size)
                        buttonIcon.center = CGPoint(x: targetFrame.width * 0.5, y: targetFrame.height * 0.5)
                        buttonIcon.transform = CGAffineTransformMakeScale(1.0 / sourceButtonScale, 1.0 / sourceButtonScale)
                        localGlassView.contentView.addSubview(buttonIcon)
                        ComponentTransition(buttonTransition).animateBlur(layer: buttonIcon.layer, fromRadius: 0.0, toRadius: 10.0)

                        let appearanceTransition = GlassAppearanceTransition(containerView: containerView, localGlassView: localGlassView, buttonIcon: buttonIcon, sourceGlassView: sourceGlassView, targetFrame: targetFrame, initialContainerBounds: initialContainerBounds, initialContainerFrame: initialContainerFrame, startTime: CACurrentMediaTime())
                        self.glassAppearanceTransition = appearanceTransition

                        containerView.update(bounds: CGRect(origin: .zero, size: targetFrame.size), cornerRadii: self.container.sheetCornerRadii, boundsTransition: scaleTransition, cornersTransition: cornersTransition)
                        scaleTransition.animateBounds(layer: containerView.layer, from: CGRect(origin: .zero, size: CGSize(width: targetFrame.width, height: targetFrame.width)))
                        scaleTransition.animateTransformScale(view: containerView, from: sourceButtonScale)
                        positionTransition.animatePosition(layer: containerView.layer, from: sourceButtonFrame.center, to: containerView.center, completion: { _ in
                            guard self.glassAppearanceTransition === appearanceTransition else {
                                // A dismiss took the morph over (see animateOut).
                                return
                            }
                            self.glassAppearanceTransition = nil
                            self.restoreAfterGlassAppearance(appearanceTransition)
                        })
                        sourceGlassView.isHidden = true
                    }
                } else {
                    let targetPosition = self.container.position
                    let startPosition = targetPosition.offsetBy(dx: 0.0, dy: layout.size.height)

                    self.container.position = startPosition
                    self.isAppearing = true
                    self.updateCornersHeldRounded(transition: .immediate)
                    let transition = ContainedViewLayoutTransition.animated(duration: 0.4, curve: .spring)
                    transition.animateView(allowUserInteraction: true, {
                        self.container.position = targetPosition
                    }, completion: { _ in
                        self.isAnimating = false
                        self.isAppearing = false
                        self.updateCornersHeldRounded(transition: .animated(duration: 0.3, curve: .easeInOut))
                    })
                }
            }
        }

        func animateOut(damping: CGFloat? = nil, initialVelocity: CGFloat? = nil, completion: @escaping () -> Void = {}) {
            guard let controller = self.controller else {
                return
            }
            self.isDismissing = true
            // What the morph starts from: a full-screen sheet at rest is square.
            let presentedCornerRadii = self.container.presentedCornerRadii
            // Quicker than the 0.25s slide, so the corners are round while the sheet is still on screen.
            self.updateCornersHeldRounded(transition: .animated(duration: 0.15, curve: .easeInOut))

            guard let layout = self.validLayout else {
                return
            }

            self.isAnimating = true
            
            // A dismissal during the glass appearance moves the appearance's views, which hold the sheet, from
            // where they are, whichever way it goes.
            let takenOverAppearance = self.takeOverGlassAppearance()
            let appearanceTransition = takenOverAppearance?.transition

            switch layout.metrics.widthClass {
            case .regular:
                self.layer.allowsGroupOpacity = true
                self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.3, removeOnCompletion: false, completion: { [weak self] _ in
                    if let appearanceTransition {
                        self?.restoreAfterGlassAppearance(appearanceTransition, reattach: false)
                    }
                    let _ = self?.container.dismiss(transition: .immediate, completion: completion)
                    self?.isAnimating = false
                    self?.layer.removeAllAnimations()
                })
            case .compact:
                let alphaTransition: ContainedViewLayoutTransition = .animated(duration: 0.25, curve: .easeInOut)
                alphaTransition.updateAlpha(node: self.dim, alpha: 0.0, beginWithCurrentState: true)

                if case .glass = controller.style, let attachmentButton = controller.attachmentButton, let sourceGlassView = appearanceTransition?.sourceGlassView ?? findParentGlassBackgroundView(attachmentButton), let glassParams = sourceGlassView.params {
                    // Reversing an appearance goes on with its motion and unblurs the icon from where its blur got to;
                    // otherwise the morph starts at the gesture's velocity from the full sheet.
                    var positionVelocity = initialVelocity ?? 0.0
                    var cornersVelocity = initialVelocity ?? 0.0
                    var scaleVelocity = initialVelocity ?? 0.0
                    var buttonBlurRadius: CGFloat = 10.0
                    if let (appearanceTransition, elapsed) = takenOverAppearance {
                        positionVelocity = reversalSpringVelocity(interrupted: Node.glassAppearancePositionCurve, duration: Node.glassAppearancePositionDuration, elapsed: elapsed, damping: Node.glassDismissalPositionDamping, reversalDuration: Node.glassDismissalPositionDuration)
                        cornersVelocity = reversalSpringVelocity(interrupted: Node.glassAppearanceCornersCurve, duration: Node.glassAppearanceCornersDuration, elapsed: elapsed, damping: Node.glassDismissalCornersDamping, reversalDuration: Node.glassDismissalCornersDuration)
                        scaleVelocity = reversalSpringVelocity(interrupted: Node.glassAppearanceScaleCurve, duration: Node.glassAppearanceScaleDuration, elapsed: elapsed, damping: Node.glassDismissalScaleDamping, reversalDuration: Node.glassDismissalScaleDuration)
                        if let radius = appearanceTransition.buttonIcon.layer.presentation()?.value(forKeyPath: "filters.gaussianBlur.inputRadius") as? NSNumber {
                            buttonBlurRadius = CGFloat(radius.doubleValue)
                        }
                    }
                    
                    let positionTransition: ContainedViewLayoutTransition = .animated(duration: Node.glassDismissalPositionDuration, curve: .customSpring(damping: Node.glassDismissalPositionDamping, initialVelocity: positionVelocity))
                    let cornersTransition: ContainedViewLayoutTransition = .animated(duration: Node.glassDismissalCornersDuration, curve: .customSpring(damping: Node.glassDismissalCornersDamping, initialVelocity: cornersVelocity))
                    let scaleTransition: ContainedViewLayoutTransition = .animated(duration: Node.glassDismissalScaleDuration, curve: .customSpring(damping: Node.glassDismissalScaleDamping, initialVelocity: scaleVelocity))

                    let buttonTransition = ContainedViewLayoutTransition.animated(duration: 0.22, curve: .easeInOut)

                    let initialFrame = appearanceTransition?.targetFrame ?? self.container.clipNode.view.convert(self.container.clipNode.view.bounds, to: self.view)

                    let targetButtonFrame = attachmentButton.convert(attachmentButton.bounds, to: self.view)
                    let targetButtonScale = targetButtonFrame.width / initialFrame.width

                    let containerView: ClipContainerView
                    let localGlassView: GlassBackgroundView
                    if let appearanceTransition {
                        containerView = appearanceTransition.containerView
                        localGlassView = appearanceTransition.localGlassView
                        appearanceTransition.buttonIcon.removeFromSuperview()
                    } else {
                        containerView = ClipContainerView()
                        containerView.frame = initialFrame

                        containerView.update(bounds: CGRect(origin: .zero, size: initialFrame.size), cornerRadii: presentedCornerRadii, boundsTransition: .immediate, cornersTransition: .immediate)
                        self.view.addSubview(containerView)

                        localGlassView = GlassBackgroundView()
                        localGlassView.update(
                            size: initialFrame.size,
                            cornerRadius: 0.0,
                            isDark: glassParams.isDark,
                            tintColor: glassParams.tintColor,
                            transition: .immediate
                        )
                        localGlassView.frame = CGRect(origin: .zero, size: initialFrame.size)
                        containerView.contentView.addSubview(localGlassView)
                    }
                    // What the morph starts from on screen: the full sheet, or wherever an interrupted appearance had got to.
                    let startTransform = containerView.layer.transform
                    let startScale = sqrt((startTransform.m11 * startTransform.m11) + (startTransform.m12 * startTransform.m12) + (startTransform.m13 * startTransform.m13))
                    let startWidth = containerView.layer.bounds.width * startScale
                    let startCenter = containerView.layer.position

                    let clipInnerFrame = self.container.container.view.convert(self.container.container.view.bounds, to: self.container.view)
                    self.container.bounds = CGRect(origin: .zero, size: self.container.bounds.size)
                    self.container.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((initialFrame.width - self.container.frame.width) / 2.0), y: -clipInnerFrame.minY), size: self.container.frame.size)
                    self.container.isUserInteractionEnabled = false
                    self.container.view.layer.animateAlpha(from: CGFloat(self.container.view.layer.presentation()?.opacity ?? 1.0), to: 0.0, duration: 0.12, removeOnCompletion: false)
                    containerView.contentView.addSubnode(self.container)

                    let buttonIcon = controller.attachmentButtonMorphContent(size: targetButtonFrame.size)
                    buttonIcon.center = CGPoint(x: initialFrame.width * 0.5, y: initialFrame.height * 0.5)
                    buttonIcon.transform = CGAffineTransformMakeScale(1.0 / targetButtonScale, 1.0 / targetButtonScale)
                    localGlassView.contentView.addSubview(buttonIcon)
                    ComponentTransition(buttonTransition).animateBlur(layer: buttonIcon.layer, fromRadius: buttonBlurRadius, toRadius: 0.0)
                    ComponentTransition(buttonTransition).animateBlur(layer: sourceGlassView.contentView.layer, fromRadius: buttonBlurRadius, toRadius: 0.0)

                    containerView.update(bounds: CGRect(origin: CGPoint(x: 0.0, y: (initialFrame.height - initialFrame.width) * 0.5), size: CGSize(width: initialFrame.width, height: initialFrame.width)), cornerRadii: CornerRadii(uniform: initialFrame.width * 0.5), boundsTransition: scaleTransition, cornersTransition: cornersTransition)
                    scaleTransition.updateBounds(layer: containerView.layer, bounds: CGRect(origin: CGPoint(x: 0.0, y: 0.0), size: CGSize(width: initialFrame.width, height: initialFrame.width)))

                    scaleTransition.updateTransformScale(layer: containerView.layer, scale: targetButtonScale)
                    positionTransition.updatePosition(layer: containerView.layer, position: targetButtonFrame.center, completion: { [weak self] _ in
                        let _ = self?.container.dismiss(transition: .immediate, completion: completion)
                        self?.isAnimating = false
                    })

                    localGlassView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.15, delay: 0.2, timingFunction: CAMediaTimingFunctionName.linear.rawValue, removeOnCompletion: false)
                    scaleTransition.animateTransformScale(view: sourceGlassView, from: startWidth / targetButtonFrame.width)

                    positionTransition.animatePosition(layer: sourceGlassView.layer, from: self.view.convert(startCenter, to: sourceGlassView.superview), to: sourceGlassView.center)
                } else {
                    let positionTransition: ContainedViewLayoutTransition = .animated(duration: 0.25, curve: .easeInOut)
                    if let appearanceTransition {
                        // The sheet is inside the appearance's views: they go down together, from where they stopped.
                        let containerView = appearanceTransition.containerView
                        positionTransition.updatePosition(layer: containerView.layer, position: CGPoint(x: containerView.layer.position.x, y: self.bounds.height + containerView.frame.height / 2.0), completion: { [weak self] _ in
                            self?.restoreAfterGlassAppearance(appearanceTransition, reattach: false)
                            let _ = self?.container.dismiss(transition: .immediate, completion: completion)
                            self?.isAnimating = false
                        })
                    } else {
                        positionTransition.updatePosition(node: self.container, position: CGPoint(x: self.container.position.x, y: self.bounds.height + self.container.bounds.height / 2.0), completion: { [weak self] _ in
                            let _ = self?.container.dismiss(transition: .immediate, completion: completion)
                            self?.isAnimating = false
                        })
                    }

                    if controller.style != .glass || self.didMaximizeOnce {
                        self.controller?.updateModalStyleOverlayTransitionFactor(0.0, transition: positionTransition)
                    }

                    if controller.fromMenu && self.hasButton, let (_, _, getTransition) = controller.getInputContainerNode(), let inputTransition = getTransition() {
                        self.panel.animateTransitionOut(inputTransition: inputTransition, dismissed: true, transition: positionTransition)
                        // Not with the sheet still inside an appearance's views: laying it out would move it within them.
                        if appearanceTransition == nil {
                            self.containerLayoutUpdated(layout, transition: positionTransition)
                        }
                    }
                }
            }
        }

        func scrollToTop() {
            self.currentControllers.last?.scrollToTop?()
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            if let controller = self.controller, controller.isInteractionDisabled() {
                return self.view
            } else {
                let result = super.hitTest(point, with: event)
                if result == self.wrapperNode.view {
                    return self.dim.view
                }
                return result
            }
        }

        private var isUpdatingContainer = false
        private var switchingController = false

        private var hasButton = false

        private var isPanelVisible: Bool = true

        private func updateIsPanelVisible(_ isVisible: Bool, transition: ContainedViewLayoutTransition) {
            if self.isPanelVisible == isVisible {
                return
            }
            self.isPanelVisible = isVisible
            if let layout = self.validLayout {
                self.containerLayoutUpdated(layout, transition: transition)
            }
        }

        func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
            self.validLayout = layout

            guard let controller = self.controller else {
                return
            }

            var layout = layout
            if layout.metrics.widthClass == .regular, self.currentControllers.last?.ignoresInputHeightInRegularLayout == true {
                layout = layout.withUpdatedInputHeight(nil)
            }

            transition.updateFrame(node: self.dim, frame: CGRect(origin: CGPoint(x: 0.0, y: -layout.size.height), size: CGSize(width: layout.size.width, height: layout.size.height * 2.0)))

            let fromMenu = controller.fromMenu

            var containerLayout = layout
            let containerRect: CGRect
            if case .regular = layout.metrics.widthClass {
                if controller.isFullscreen {
                    containerRect = CGRect(origin: .zero, size: layout.size)
                    self.wrapperNode.cornerRadius = 0.0
                    self.wrapperNode.view.mask = nil
                    self.shadowNode.alpha = 0.0
                } else {
                    let inputHeight = layout.inputHeight ?? 0.0
                    let availableHeight = layout.size.height - inputHeight

                    let size = CGSize(width: 390.0, height: min(670.0, availableHeight))

                    let insets = layout.insets(options: [.input])
                    let masterWidth = splitMasterWidth(containerSize: layout.size, division: layout.division)

                    let position: CGPoint
                    let positionY = layout.size.height - size.height - insets.bottom - (inputHeight > 0.0 ? 0.0 : 54.0)
                    if let sourceRect = controller.getSourceRect?() {
                        position = CGPoint(x: min(layout.size.width - size.width - 28.0, floor(sourceRect.midX - size.width / 2.0) - 2.0), y: min(positionY, sourceRect.minY - size.height))
                    } else {
                        position = CGPoint(x: masterWidth - 174.0, y: positionY)
                    }

                    if controller.isStandalone && !controller.forceSourceRect {
                        var containerY = floorToScreenPixels((layout.size.height - size.height) / 2.0)
                        if let inputHeight = layout.inputHeight, inputHeight > 88.0 {
                            containerY = layout.size.height - inputHeight - size.height - 80.0
                        }
                        containerRect = CGRect(origin: CGPoint(x: floorToScreenPixels((layout.size.width - size.width) / 2.0), y: containerY), size: size)
                    } else {
                        containerRect = CGRect(origin: position, size: size)
                    }
                    containerLayout.size = containerRect.size
                    containerLayout.intrinsicInsets.bottom = 12.0
                    containerLayout.inputHeight = nil

                    if controller.isStandalone {
                        self.wrapperNode.cornerRadius = 10.0
                    } else if self.wrapperNode.view.mask == nil {
                        let maskView = UIImageView()
                        maskView.image = generateMaskImage(glass: controller.style == .glass)
                        maskView.contentMode = .scaleToFill
                        self.wrapperNode.view.mask = maskView
                    }

                    if let maskView = self.wrapperNode.view.mask {
                        transition.updateFrame(view: maskView, frame: CGRect(origin: CGPoint(), size: size))
                    }

                    self.shadowNode.alpha = 1.0
                    if self.shadowNode.image == nil {
                        self.shadowNode.image = generateShadowImage(glass: controller.style == .glass)
                    }
                }
            } else {
                let containerHeight: CGFloat
                if fromMenu {
                    if let inputContainerHeight = self.inputContainerHeight {
                        containerHeight = layout.size.height - inputContainerHeight
                    } else {
                        containerHeight = layout.size.height
                    }
                } else {
                    containerHeight = layout.size.height
                }
                containerRect = CGRect(origin: CGPoint(), size: CGSize(width: layout.size.width, height: containerHeight))

                self.wrapperNode.cornerRadius = 0.0
                self.shadowNode.alpha = 0.0

                self.wrapperNode.view.mask = nil
            }

            var containerInsets = containerLayout.intrinsicInsets
            var hasPanel = false
            let hasButton = self.panel.isButtonVisible && !self.isDismissing
            self.hasButton = hasButton
            if let controller = self.controller, controller.buttons.count > 1 || controller.hasTextInput || self.panel.hasMediaAccessoryPanel {
                hasPanel = true
            }
            if !self.isPanelVisible && !self.panel.hasMediaAccessoryPanel {
                hasPanel = false
            }

            let isEffecitvelyCollapsedUpdated = (self.selectionCount > 0) != (self.panel.isSelecting)
            let (panelHeight, panelOffset) = self.panel.update(layout: containerLayout, buttons: self.controller?.buttons ?? [], isSelecting: self.selectionCount > 0, selectionCount: self.selectionCount, elevateProgress: !hasPanel && !hasButton, hideButtons: !self.isPanelVisible && self.panel.hasMediaAccessoryPanel, transition: transition)

            if hasPanel || hasButton {
                containerInsets.bottom = panelHeight + panelOffset
            }

            var panelTransition = transition
            if isEffecitvelyCollapsedUpdated {
                if case .glass = controller.style {
                } else {
                    panelTransition = .animated(duration: 0.25, curve: .easeInOut)
                }
            }
            var panelY = containerRect.height - panelHeight
            if case .glass = controller.style {
                panelY -= panelOffset
            }
            if !hasPanel && !hasButton {
                panelY = containerRect.height
            }
            panelTransition.updateFrame(node: self.panel, frame: CGRect(origin: CGPoint(x: 0.0, y: panelY), size: CGSize(width: containerRect.width, height: panelHeight)))

            var shadowFrame = containerRect.insetBy(dx: -60.0, dy: -60.0)
            shadowFrame.size.height -= 12.0
            transition.updateFrame(node: self.shadowNode, frame: shadowFrame)
            transition.updateFrame(node: self.wrapperNode, frame: containerRect)

            if !self.isUpdatingContainer && !self.isDismissing {
                self.isUpdatingContainer = true

                let containerTransition: ContainedViewLayoutTransition
                if self.container.supernode == nil {
                    containerTransition = .immediate
                } else {
                    containerTransition = transition
                }

                let controllers = self.currentControllers
                if !self.isAnimating {
                    containerTransition.updateFrame(node: self.container, frame: CGRect(origin: CGPoint(), size: containerRect.size))
                }

                let containerLayout = containerLayout.withUpdatedIntrinsicInsets(containerInsets)

                self.container.update(layout: containerLayout, controllers: controllers, coveredByModalTransition: 0.0, transition: self.switchingController ? .immediate : transition)

                if self.container.supernode == nil, !controllers.isEmpty && self.container.isReady && !self.isDismissing && !self.isAnimating {
                    self.wrapperNode.addSubnode(self.container)

                    if fromMenu, let _ = controller.getInputContainerNode() {
                        self.addSubnode(self.panel)
                    } else {
                        self.container.addSubnode(self.panel)
                    }

                    self.animateIn()
                }

                self.isUpdatingContainer = false
            }
        }
    }

    public var requestController: (AttachmentButtonType, @escaping (AttachmentContainable?, AttachmentMediaPickerContext?) -> Void) -> Bool = { _, completion in
        completion(nil, nil)
        return true
    }

    public var getInputContainerNode: () -> (CGFloat, ASDisplayNode, () -> AttachmentController.InputPanelTransition?)? = { return nil }

    public var getSourceRect: (() -> CGRect?)?

    public var shouldMinimizeOnSwipe: ((AttachmentButtonType?) -> Bool)?

    public init(
        context: AccountContext,
        updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
        style: Style = .legacy,
        chatLocation: ChatLocation?,
        isScheduledMessages: Bool = false,
        /// The result replaces the media of a message being edited rather than sending a new message, so
        /// send options (schedule, silent, effects) are never offered.
        isEditingMessage: Bool = false,
        buttons: [AttachmentButtonType],
        initialButton: AttachmentButtonType = .gallery,
        fromMenu: Bool = false,
        hasTextInput: Bool = true,
        isFullSize: Bool = false,
        roundsTopCornersInRegularLayout: Bool = false,
        makeEntityInputView: @escaping () -> UIView? = { return nil },
        customEmojiAvailable: Bool = true)
    {
        self.context = context
        self.updatedPresentationData = updatedPresentationData
        self.style = style
        self.chatLocation = chatLocation
        self.isScheduledMessages = isScheduledMessages
        self.isEditingMessage = isEditingMessage
        self.buttons = buttons
        self.initialButton = initialButton
        self.fromMenu = fromMenu
        self.hasTextInput = hasTextInput
        self.isFullSize = isFullSize
        self.roundsTopCornersInRegularLayout = roundsTopCornersInRegularLayout
        self.customEmojiAvailable = customEmojiAvailable

        super.init(navigationBarPresentationData: nil)

        self._hasGlassStyle = true //style == .glass

        self.statusBar.statusBarStyle = .Ignore
        self.blocksBackgroundWhenInOverlay = true
        self.acceptsFocusWhenInOverlay = true

        self.navigationItem.backBarButtonItem = UIBarButtonItem(title: self.context.sharedContext.currentPresentationData.with { $0 }.strings.Common_Back, style: .plain, target: nil, action: nil)

        self.scrollToTop = { [weak self] in
            if let strongSelf = self {
                strongSelf.node.scrollToTop()
            }
        }
    }

    public required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public var forceSourceRect = false

    fileprivate var isStandalone: Bool {
        return self.buttons.contains(.standalone) || self.buttons.count == 1
    }

    public func convertToStandalone() {
        guard self.buttons != [.standalone] else {
            return
        }
        if case let .app(bot) = self.node.currentType {
            self.title = bot.peer.compactDisplayTitle
        }
        self.buttons = [.standalone]
        self.hasTextInput = false
        self.requestLayout(transition: .immediate)
    }

    public func minimizeIfNeeded() {
        if self.shouldMinimizeOnSwipe?(self.node.currentType) == true {
            self.node.minimize()
        }
    }

    public func updateSelectionCount(_ count: Int) {
        self.node.updateSelectionCount(count, animated: false)
    }

    public func updatePillIsLight(_ isLight: Bool, for controller: AttachmentContainable, transition: ContainedViewLayoutTransition) {
        guard self.isNodeLoaded else {
            return
        }
        self.node.container.updatePillIsLight(isLight, owner: controller, transition: transition)
    }

    private var node: Node {
        return self.displayNode as! Node
    }

    open override func loadDisplayNode() {
        self.displayNode = Node(controller: self)
        self.displayNodeDidLoad()
    }

    private var dismissedFlag = false
    public func _dismiss() {
        super.dismiss(animated: false, completion: {})
    }

    public var ensureUnfocused = true

    public func requestMinimize(topEdgeOffset: CGFloat?, initialVelocity: CGFloat?) {
        self.node.minimize()
    }

    public override func dismiss(animated flag: Bool, completion: (() -> Void)? = nil) {
        if self.ensureUnfocused {
            self.view.endEditing(true)
        }
        if flag {
            if !self.dismissedFlag {
                self.dismissedFlag = true
                self.willDismiss()
                self.node.animateOut(completion: { [weak self] in
                    self?.didDismiss()
                    self?._dismiss()
                    completion?()
                    self?.dismissedFlag = false
                    self?.node.isDismissing = false
                    self?.node.updateCornersHeldRounded(transition: .immediate)
                    self?.node.container.removeFromSupernode()
                })
            }
        } else {
            self.node.finishGlassAppearance()
            self.didDismiss()
            self._dismiss()
            completion?()
            self.node.isDismissing = false
            self.node.updateCornersHeldRounded(transition: .immediate)
            self.node.container.removeFromSupernode()
        }
    }

    private func isInteractionDisabled() -> Bool {
        return false
    }

    public var isMinimized: Bool = false {
        didSet {
            self.mainController.isMinimized = self.isMinimized
            if self.isMinimized != oldValue, self.isNodeLoaded {
                self.node.updateCornersHeldRounded(transition: .animated(duration: 0.3, curve: .easeInOut))
            }
        }
    }

    public var isMinimizable: Bool {
        return self.mainController.isMinimizable
    }

    public func shouldDismissImmediately() -> Bool {
        return self.mainController.shouldDismissImmediately()
    }

    private var validLayout: ContainerViewLayout?

    override public func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        // On a device without floating panels (iPhone Duo) the menu is the phone sheet, also when wide.
        let layout = layout.forOptionalFloatingPresentation
        let previousSize = self.validLayout?.size
        super.containerLayoutUpdated(layout, transition: transition)

        self.validLayout = layout
        if let previousSize, previousSize != layout.size {
            Queue.mainQueue().after(0.1) {
                self.node.containerLayoutUpdated(layout, transition: transition)
            }
        }
        self.node.containerLayoutUpdated(layout, transition: transition)
    }

    public var mainController: AttachmentContainable {
        return self.node.currentControllers.first!
    }

    public final class InputPanelTransition {
        let inputNode: ASDisplayNode
        let accessoryPanelNode: ASDisplayNode?
        let menuButtonNode: ASDisplayNode
        let menuButtonBackgroundView: UIView
        let menuIconNode: ASDisplayNode
        let menuTextNode: ASDisplayNode
        let prepareForDismiss: () -> Void

        public init(
            inputNode: ASDisplayNode,
            accessoryPanelNode: ASDisplayNode?,
            menuButtonNode: ASDisplayNode,
            menuButtonBackgroundView: UIView,
            menuIconNode: ASDisplayNode,
            menuTextNode: ASDisplayNode,
            prepareForDismiss: @escaping () -> Void
        ) {
            self.inputNode = inputNode
            self.accessoryPanelNode = accessoryPanelNode
            self.menuButtonNode = menuButtonNode
            self.menuButtonBackgroundView = menuButtonBackgroundView
            self.menuIconNode = menuIconNode
            self.menuTextNode = menuTextNode
            self.prepareForDismiss = prepareForDismiss
        }
    }

    public static func preloadAttachBotIcons(context: AccountContext) -> DisposableSet {
        let disposableSet = DisposableSet()
        let _ = (context.engine.messages.attachMenuBots()
        |> take(1)
        |> deliverOnMainQueue).startStandalone(next: { bots in
            for bot in bots {
                for (name, file) in bot.icons {
                    if [.iOSAnimated, .placeholder].contains(name), let peer = PeerReference(bot.peer) {
                        if case .placeholder = name {
                            let path = context.engine.resources.cachedRepresentationCompletePath(id: EngineMediaResource.Id(file.resource.id), representation: CachedPreparedSvgRepresentation())
                            if !FileManager.default.fileExists(atPath: path) {
                                let accountFullSizeData = Signal<(Data?, Bool), NoError> { subscriber in
                                    let accountResource = context.engine.resources.cachedRepresentation(resource: EngineMediaResource(file.resource), representation: CachedPreparedSvgRepresentation(), complete: false, fetch: true)

                                    let fetchedFullSize = context.engine.resources.fetch(reference: .media(media: .attachBot(peer: peer, media: file), resource: file.resource), userLocation: .other, userContentType: MediaResourceUserContentType(file: file))
                                    let fetchedFullSizeDisposable = fetchedFullSize.start()
                                    let fullSizeDisposable = accountResource.start()

                                    return ActionDisposable {
                                        fetchedFullSizeDisposable.dispose()
                                        fullSizeDisposable.dispose()
                                    }
                                }
                                disposableSet.add(accountFullSizeData.start())
                            }
                        } else {
                            disposableSet.add(freeMediaFileInteractiveFetched(account: context.account, userLocation: .other, fileReference: .attachBot(peer: peer, media: file)).start())
                        }
                    }
                }
            }
        })
        return disposableSet
    }

    public func makeContentSnapshotView() -> UIView? {
        let snapshotView = self.view.snapshotView(afterScreenUpdates: false)
        let navigationBarHeight = self.validLayout.flatMap { self.navigationLayout(layout: $0) }?.defaultContentHeight ?? 56.0
        if let contentSnapshotView = self.mainController.makeContentSnapshotView() {
            if !self.mainController.isFullscreen {
                if let layout = self.validLayout {
                    contentSnapshotView.frame = contentSnapshotView.frame.offsetBy(dx: 0.0, dy: (layout.statusBarHeight ?? 0.0) + 10.0 + navigationBarHeight)
                }
            }
            snapshotView?.addSubview(contentSnapshotView)
        }
        return snapshotView
    }
}

extension AttachmentController {
    func attachmentButtonMorphContent(size: CGSize) -> UIView {
        if let snapshot = self.attachmentButtonContentSnapshot?() {
            snapshot.bounds = CGRect(origin: .zero, size: size)
            snapshot.clipsToBounds = true
            snapshot.layer.cornerRadius = min(size.width, size.height) * 0.5
            return snapshot
        }
        let buttonIcon = GlassBackgroundView.ContentImageView()
        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        buttonIcon.image = PresentationResourcesChat.chatInputPanelAttachmentButtonImage(presentationData.theme)
        buttonIcon.tintColor = presentationData.theme.chat.inputPanel.panelControlColor
        if let image = buttonIcon.image {
            buttonIcon.bounds = CGRect(origin: .zero, size: image.size)
        }
        return buttonIcon
    }
}

private func findParentGlassBackgroundView(_ view: UIView) -> GlassBackgroundView? {
    if let view = view as? GlassBackgroundView {
        return view
    } else if let superview = view.superview {
        return findParentGlassBackgroundView(superview)
    }
    return nil
}

/// The attach-button morph's clip, with four independent corner radii: one layer's `cornerRadii` where
/// the OS has them, else two nested clips (one top radius, one bottom radius — the larger of each pair).
private final class ClipContainerView: UIView {
    private let clipView = UIView()
    let contentView = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)

        self.clipView.clipsToBounds = true
        self.clipView.layer.cornerCurve = .continuous

        self.contentView.clipsToBounds = true
        self.contentView.layer.cornerCurve = .continuous

        if !CALayer.cornerRadiiSupported {
            self.clipView.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            self.contentView.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }

        self.addSubview(self.clipView)
        self.clipView.addSubview(self.contentView)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    func update(bounds: CGRect, cornerRadii: CornerRadii, boundsTransition: ContainedViewLayoutTransition, cornersTransition: ContainedViewLayoutTransition) {
        if CALayer.cornerRadiiSupported {
            cornersTransition.updateCornerRadii(layer: self.clipView.layer, cornerRadii: cornerRadii)
        } else {
            cornersTransition.updateCornerRadius(layer: self.clipView.layer, cornerRadius: max(cornerRadii.topLeft, cornerRadii.topRight))
            cornersTransition.updateCornerRadius(layer: self.contentView.layer, cornerRadius: max(cornerRadii.bottomLeft, cornerRadii.bottomRight))
        }

        boundsTransition.updateFrame(view: self.clipView, frame: CGRect(origin: .zero, size: bounds.size))
        boundsTransition.updatePosition(layer: self.contentView.layer, position: CGPoint(x: bounds.size.width * 0.5, y: bounds.size.height * 0.5))
        boundsTransition.updateBounds(layer: self.contentView.layer, bounds: bounds)
    }

    /// Stops the running morph where it is on screen, so the next `update` and transitions start from there.
    func pinToPresentation() {
        for layer in [self.layer, self.clipView.layer, self.contentView.layer] {
            if let presentation = layer.presentation(), let keys = layer.animationKeys() {
                for key in keys {
                    // A value the presentation layer cannot give is left as it is, never cleared.
                    if let animation = layer.animation(forKey: key) as? CAPropertyAnimation, let keyPath = animation.keyPath, let value = presentation.value(forKeyPath: keyPath) {
                        layer.setValue(value, forKeyPath: keyPath)
                    }
                }
            }
            layer.removeAllAnimations()
        }
    }
}

/// The `initialVelocity` of a `.customSpring` that, over `reversalDuration`, sends a property back to where an
/// animation of it on `curve` over `duration` started, `elapsed` seconds into that animation: the reversal goes on
/// with the motion the property has, away from its target, instead of starting from rest.
///
/// `CALayer.makeAnimation` runs a custom spring for its `settlingDuration`, sped up to fit the duration asked for, and
/// `solve(at:)` samples that same normalized curve, so a speed converts through both durations.
private func reversalSpringVelocity(interrupted curve: ContainedViewLayoutTransitionCurve, duration: Double, elapsed: Double, damping: CGFloat, reversalDuration: Double) -> CGFloat {
    let durationFactor = Double(UIView.animationDurationFactor())
    let interruptedDuration = duration * durationFactor
    let t = elapsed / interruptedDuration
    if t <= 0.0 || t >= 1.0 {
        return 0.0
    }
    let progress = curve.solve(at: CGFloat(t))
    // Too short a way back to give it a speed.
    if progress < 0.02 {
        return 0.0
    }
    let step = 0.004
    let t0 = max(0.0, t - step)
    let t1 = min(1.0, t + step)
    // Of the interrupted animation's distance, per second.
    let speed = (curve.solve(at: CGFloat(t1)) - curve.solve(at: CGFloat(t0))) / CGFloat((t1 - t0) * interruptedDuration)
    // Of the reversal's distance (the `progress` covered so far), per second; negative is away from its target.
    let reversalSpeed = -speed / progress
    let realReversalDuration = reversalDuration * durationFactor
    // The settling duration depends on the velocity itself; a second pass makes it consistent.
    var velocity: CGFloat = 0.0
    for _ in 0 ..< 2 {
        let spring = CASpringAnimation()
        spring.mass = 5.0
        spring.stiffness = 900.0
        spring.damping = damping
        spring.initialVelocity = velocity
        velocity = reversalSpeed * CGFloat(realReversalDuration / spring.settlingDuration)
    }
    return velocity
}
