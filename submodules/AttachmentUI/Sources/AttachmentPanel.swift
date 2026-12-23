import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import AccountContext
import AttachmentTextInputPanelNode
import ChatPresentationInterfaceState
import ChatSendMessageActionUI
import PhotoResources
import AnimatedStickerComponent
import SemanticStatusNode
import MediaResources
import MultilineTextComponent
import ShimmerEffect
import TextFormat
import LegacyMessageInputPanel
import LegacyMessageInputPanelInputView
import ReactionSelectionNode
import TopMessageReactions
import GlassBackgroundComponent
import LiquidLens
import UniversalMediaPlayer
import TelegramBaseController
import OverlayStatusController
import UndoUI
import TabSelectionRecognizer
import EmojiTextAttachmentView

private let legacyButtonSize = CGSize(width: 88.0, height: 49.0)
private let glassButtonSize = CGSize(width: 72.0, height: 62.0)
private let smallGlassButtonSize = CGSize(width: 72.0, height: 62.0)
private let smallButtonWidth: CGFloat = 69.0
private let iconSize = CGSize(width: 30.0, height: 30.0)
private let glassPanelInset: CGFloat = 22.0
private let glassTextPanelInset: CGFloat = 28.0
private let smallPanelWidth: CGFloat = 240.0
// Two tabs (e.g. gallery + file while editing a message) keep the 3-tab spacing: 3 + 72 + 82 + 3.
private let twoButtonPanelWidth: CGFloat = 160.0

// A drag that starts on the caption panel (a selection handle, the loupe, a long caption's scroll) belongs to its text
// view, so the window's interactive keyboard drag must not arm from it: it moved the keyboard and the panel on it with
// the finger (#287). A drag on the media grid above still drags the keyboard. The panel's view spans only the panel.
func attachmentPanelConfigureCaptionPanelView(_ view: UIView) {
    view.disablesInteractiveKeyboardGestureRecognizer = true
}

private func glassTabBarFrame(layout: ContainerViewLayout, buttonCount: Int) -> CGRect {
    // The bottom tab bar spans iPhone Duo's side strip; it keeps clear only of a corner block at the bottom.
    let bottomInsets = layout.bottomEdgeSideInsets()
    let availableWidth = layout.size.width - bottomInsets.left - bottomInsets.right
    let width: CGFloat
    if buttonCount == 2 {
        width = twoButtonPanelWidth
    } else if buttonCount == 3 {
        width = smallPanelWidth
    } else if buttonCount == 4 {
        width = 300.0
    } else {
        width = availableWidth - glassPanelInset * 2.0
    }
    return CGRect(x: bottomInsets.left + floorToScreenPixels((availableWidth - width) * 0.5), y: 0.0, width: width, height: glassButtonSize.height)
}

private final class IconComponent: Component {
    public let account: Account
    public let name: String
    public let fileReference: FileMediaReference?
    public let animationName: String?
    public let tintColor: UIColor?

    public init(account: Account, name: String, fileReference: FileMediaReference?, animationName: String?, tintColor: UIColor?) {
        self.account = account
        self.name = name
        self.fileReference = fileReference
        self.animationName = animationName
        self.tintColor = tintColor
    }

    public static func ==(lhs: IconComponent, rhs: IconComponent) -> Bool {
        if lhs.account !== rhs.account {
            return false
        }
        if lhs.name != rhs.name {
            return false
        }
        if lhs.fileReference?.media != rhs.fileReference?.media {
            return false
        }
        if lhs.animationName != rhs.animationName {
            return false
        }
        if lhs.tintColor != rhs.tintColor {
            return false
        }
        return false
    }

    public final class View: UIImageView {
        private var component: IconComponent?
        private var disposable: Disposable?

        override init(frame: CGRect) {
            super.init(frame: frame)
        }

        required public init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        deinit {
            self.disposable?.dispose()
        }

        func update(component: IconComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            if self.component?.name != component.name || self.component?.fileReference?.media.fileId != component.fileReference?.media.fileId || self.component?.tintColor != component.tintColor {
                if let fileReference = component.fileReference {
                    let previousName = self.component?.name ?? ""
                    if !previousName.isEmpty {
                        self.image = nil
                    }

                    self.disposable = (svgIconImageFile(account: component.account, fileReference: fileReference)
                    |> runOn(Queue.concurrentDefaultQueue())
                    |> deliverOnMainQueue).startStrict(next: { [weak self] transform in
                        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: availableSize, boundingSize: availableSize, intrinsicInsets: UIEdgeInsets())
                        let drawingContext = transform(arguments)
                        let image = drawingContext?.generateImage()?.withRenderingMode(.alwaysTemplate)
                        if let tintColor = component.tintColor {
                            self?.image = generateTintedImage(image: image, color: tintColor, backgroundColor: nil)
                        } else {
                            self?.image = image
                        }
                    }).strict()
                } else {
                    if let tintColor = component.tintColor {
                        self.image = generateTintedImage(image: UIImage(bundleImageName: component.name), color: tintColor, backgroundColor: nil)
                    } else {
                        self.image = UIImage(bundleImageName: component.name)
                    }
                }
            }
            self.component = component

            return availableSize
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}


private final class AttachButtonComponent: CombinedComponent {
    enum Style {
        case glass
        case legacy
    }
    let context: AccountContext
    let style: Style
    let type: AttachmentButtonType
    let isFirstOrLast: Bool
    let isSelected: Bool
    let isAnimating: Bool
    let strings: PresentationStrings
    let theme: PresentationTheme
    let action: () -> Void
    let longPressAction: () -> Void

    init(
        context: AccountContext,
        style: Style,
        type: AttachmentButtonType,
        isFirstOrLast: Bool,
        isSelected: Bool,
        isAnimating: Bool,
        strings: PresentationStrings,
        theme: PresentationTheme,
        action: @escaping () -> Void,
        longPressAction: @escaping () -> Void
    ) {
        self.context = context
        self.style = style
        self.type = type
        self.isFirstOrLast = isFirstOrLast
        self.isSelected = isSelected
        self.isAnimating = isAnimating
        self.strings = strings
        self.theme = theme
        self.action = action
        self.longPressAction = longPressAction
    }

    static func ==(lhs: AttachButtonComponent, rhs: AttachButtonComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.style != rhs.style {
            return false
        }
        if lhs.type != rhs.type {
            return false
        }
        if lhs.isFirstOrLast != rhs.isFirstOrLast {
            return false
        }
        if lhs.isSelected != rhs.isSelected {
            return false
        }
        if lhs.isAnimating != rhs.isAnimating {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        return true
    }

    static var body: Body {
        let icon = Child(IconComponent.self)
        let animatedIcon = Child(AnimatedStickerComponent.self)
        let title = Child(MultilineTextComponent.self)
        let button = Child(Rectangle.self)

        return { context in
            let name: String
            let imageName: String
            var imageFile: TelegramMediaFile?
            var animationName: String?
            var animationScale: CGFloat = 1.0
            var animationOffset: CGFloat = 0.0
            var animationFile: TelegramMediaFile?
            var botPeer: EnginePeer?

            let component = context.component
            let strings = component.strings

            switch component.type {
            case .gallery:
                name = strings.Attachment_Gallery
                animationName = "TabPhoto"
                imageName = ""
            case .file:
                name = strings.Attachment_File
                animationName = "TabFile"
                imageName = ""
            case .money:
                name = strings.Attachment_Money
                animationName = "TabMoney"
                imageName = ""
            case .location:
                name = strings.Attachment_Location
                animationName = "TabLocation"
                imageName = ""
            case .todo:
                name = strings.Attachment_Todo
                animationName = "TabTodo"
                imageName = ""
            case .contact:
                name = strings.Attachment_Contact
                animationName = "TabContacts"
                animationScale = 1.78
                animationOffset = UIScreenPixel
                imageName = ""
            case .poll:
                name = strings.Attachment_Poll
                animationName = "TabPoll"
                imageName = ""
            case .gift:
                name = strings.Attachment_Gift
                animationName = "TabGift"
                imageName = ""
            case .sticker:
                name = strings.Attachment_Sticker
                animationName = "TabSticker"
                imageName = ""
            case .emoji:
                name = "Emoji"
                imageName = "Chat/Attach Menu/Emoji"
            case .audio:
                name = strings.Attachment_Audio
                animationName = "TabAudio"
                imageName = ""
            case .link:
                name = strings.Attachment_Link
                imageName = "Chat/Attach Menu/Link"
            case let .app(bot):
                botPeer = bot.peer
                name = bot.shortName
                imageName = ""
                if let file = bot.icons[.iOSAnimated] {
                    animationFile = file
                } else if let file = bot.icons[.iOSStatic] {
                    imageFile = file
                } else if let file = bot.icons[.default] {
                    imageFile = file
                }
            case .standalone:
                name = ""
                imageName = ""
                imageFile = nil
            case .quickReply:
                name = strings.Attachment_Reply
                animationName = "TabReply"
                imageName = ""
            case .richText:
                name = strings.Attachment_Article
                animationName = "TabArticle"
                imageName = ""
            }

            let tintColor: UIColor
            switch component.style {
            case .glass:
                tintColor = component.isSelected ? component.theme.rootController.tabBar.selectedTextColor : component.theme.rootController.tabBar.textColor
            case .legacy:
                tintColor = component.isSelected ? component.theme.rootController.tabBar.selectedIconColor : component.theme.rootController.tabBar.iconColor
            }

            let iconSize = CGSize(width: 30.0, height: 30.0)
            var topInset: CGFloat = 4.0 + UIScreenPixel
            var spacing: CGFloat = 15.0 + UIScreenPixel
            if case .glass = component.style {
                topInset += 5.0
                spacing += UIScreenPixel
            }

            let iconFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((context.availableSize.width - iconSize.width) / 2.0), y: topInset + animationOffset), size: iconSize)
            if let animationName {
                let icon = animatedIcon.update(
                    component: AnimatedStickerComponent(
                        account: component.context.account,
                        animation: AnimatedStickerComponent.Animation(
                            source: .bundle(name: animationName),
                            scale: UIScreenScale,
                            loop: false
                        ),
                        tintColor: tintColor,
                        isAnimating: component.isAnimating,
                        size: CGSize(width: iconSize.width * animationScale, height: iconSize.height * animationScale)
                    ),
                    availableSize: iconSize,
                    transition: context.transition
                )
                context.add(icon
                    .position(CGPoint(x: iconFrame.midX, y: iconFrame.midY))
                )
            } else if let animationFile = animationFile {
                let icon = animatedIcon.update(
                    component: AnimatedStickerComponent(
                        account: component.context.account,
                        animation: AnimatedStickerComponent.Animation(
                            source: .file(media: animationFile),
                            scale: UIScreenScale,
                            loop: false
                        ),
                        tintColor: tintColor,
                        isAnimating: component.isAnimating,
                        size: CGSize(width: iconSize.width * animationScale, height: iconSize.height * animationScale)
                    ),
                    availableSize: iconSize,
                    transition: context.transition
                )
                context.add(icon
                    .position(CGPoint(x: iconFrame.midX, y: iconFrame.midY))
                )
            } else {
                var fileReference: FileMediaReference?
                if let peer = botPeer.flatMap({ PeerReference($0)}), let imageFile = imageFile {
                    fileReference = .attachBot(peer: peer, media: imageFile)
                }

                let icon = icon.update(
                    component: IconComponent(
                        account: component.context.account,
                        name: imageName,
                        fileReference: fileReference,
                        animationName: nil,
                        tintColor: tintColor
                    ),
                    availableSize: iconSize,
                    transition: context.transition
                )
                context.add(icon
                    .position(CGPoint(x: iconFrame.midX, y: iconFrame.midY))
                )
            }

            let titleFont: UIFont
            switch component.style {
            case .glass:
                titleFont = Font.medium(10.0)
            case .legacy:
                titleFont = Font.regular(10.0)
            }

            let title = title.update(
                component: MultilineTextComponent(
                    text: .plain(NSAttributedString(
                        string: name,
                        font: titleFont,
                        textColor: context.component.isSelected ? component.theme.rootController.tabBar.selectedTextColor : component.theme.rootController.tabBar.textColor,
                        paragraphAlignment: .center)),
                    horizontalAlignment: .center,
                    truncationType: .end,
                    maximumNumberOfLines: 1
                ),
                availableSize: CGSize(width: 64.0, height: context.availableSize.height),
                transition: .immediate
            )

            let size = CGSize(width: max(component.isFirstOrLast ? context.availableSize.width : 64.0, title.size.width + 24.0), height: context.availableSize.height)

            let button = button.update(
                component: Rectangle(
                    color: .clear,
                    width: context.availableSize.width,
                    height: context.availableSize.height
                ),
                availableSize: context.availableSize,
                transition: .immediate
            )

            let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((context.availableSize.width - title.size.width) / 2.0), y: iconFrame.midY + spacing), size: title.size)
            context.add(title
                .position(CGPoint(x: titleFrame.midX, y: titleFrame.midY))
            )

            context.add(button
                .position(CGPoint(x: context.availableSize.width / 2.0, y: context.availableSize.height / 2.0))
                .gesture(.tap {
                    component.action()
                })
                .gesture(.longPress({ state in
                    if case .began = state {
                        component.longPressAction()
                    }
                }))
            )

            return size
        }
    }
}

private final class LoadingProgressNode: ASDisplayNode {
    var color: UIColor {
        didSet {
            self.foregroundNode.backgroundColor = self.color
        }
    }

    private let foregroundNode: ASDisplayNode

    init(color: UIColor) {
        self.color = color

        self.foregroundNode = ASDisplayNode()
        self.foregroundNode.backgroundColor = color

        super.init()

        self.addSubnode(self.foregroundNode)
    }

    private var _progress: CGFloat = 0.0
    func updateProgress(_ progress: CGFloat, animated: Bool = false) {
        if self._progress == progress && animated {
            return
        }

        var animated = animated
        if (progress < self._progress && animated) {
            animated = false
        }

        let size = self.bounds.size

        self._progress = progress

        let transition: ContainedViewLayoutTransition
        if animated && progress > 0.0 {
            transition = .animated(duration: 0.7, curve: .spring)
        } else {
            transition = .immediate
        }

        let alpaTransition: ContainedViewLayoutTransition
        if animated {
            alpaTransition = .animated(duration: 0.3, curve: .easeInOut)
        } else {
            alpaTransition = .immediate
        }

        transition.updateFrame(node: self.foregroundNode, frame: CGRect(x: -2.0, y: 0.0, width: (size.width + 4.0) * progress, height: size.height))

        let alpha: CGFloat = progress < 0.001 || progress > 0.999 ? 0.0 : 1.0
        alpaTransition.updateAlpha(node: self.foregroundNode, alpha: alpha)
    }

    override func layout() {
        super.layout()

        self.foregroundNode.cornerRadius = self.frame.height / 2.0
    }
}

private final class BadgeNode: ASDisplayNode {
    private var fillColor: UIColor
    private var strokeColor: UIColor
    private var textColor: UIColor

    private let textNode: ImmediateTextNode
    private let backgroundNode: ASImageNode

    private let font: UIFont = Font.with(size: 15.0, design: .round, weight: .bold)

    var text: String = "" {
        didSet {
            self.textNode.attributedText = NSAttributedString(string: self.text, font: self.font, textColor: self.textColor)
            self.invalidateCalculatedLayout()
        }
    }

    init(fillColor: UIColor, strokeColor: UIColor, textColor: UIColor) {
        self.fillColor = fillColor
        self.strokeColor = strokeColor
        self.textColor = textColor

        self.textNode = ImmediateTextNode()
        self.textNode.isUserInteractionEnabled = false
        self.textNode.displaysAsynchronously = false

        self.backgroundNode = ASImageNode()
        self.backgroundNode.isLayerBacked = true
        self.backgroundNode.displayWithoutProcessing = true
        self.backgroundNode.displaysAsynchronously = false
        self.backgroundNode.image = generateStretchableFilledCircleImage(diameter: 18.0, color: fillColor, strokeColor: nil, strokeWidth: 1.0)

        super.init()

        self.addSubnode(self.backgroundNode)
        self.addSubnode(self.textNode)

        self.isUserInteractionEnabled = false
    }

    func updateTheme(fillColor: UIColor, strokeColor: UIColor, textColor: UIColor) {
        self.fillColor = fillColor
        self.strokeColor = strokeColor
        self.textColor = textColor
        self.backgroundNode.image = generateStretchableFilledCircleImage(diameter: 18.0, color: fillColor, strokeColor: strokeColor, strokeWidth: 1.0)
        self.textNode.attributedText = NSAttributedString(string: self.text, font: self.font, textColor: self.textColor)
    }

    func animateBump(incremented: Bool) {
        if incremented {
            let firstTransition = ContainedViewLayoutTransition.animated(duration: 0.1, curve: .easeInOut)
            firstTransition.updateTransformScale(layer: self.backgroundNode.layer, scale: 1.2)
            firstTransition.updateTransformScale(layer: self.textNode.layer, scale: 1.2, completion: { finished in
                if finished {
                    let secondTransition = ContainedViewLayoutTransition.animated(duration: 0.1, curve: .easeInOut)
                    secondTransition.updateTransformScale(layer: self.backgroundNode.layer, scale: 1.0)
                    secondTransition.updateTransformScale(layer: self.textNode.layer, scale: 1.0)
                }
            })
        } else {
            let firstTransition = ContainedViewLayoutTransition.animated(duration: 0.1, curve: .easeInOut)
            firstTransition.updateTransformScale(layer: self.backgroundNode.layer, scale: 0.8)
            firstTransition.updateTransformScale(layer: self.textNode.layer, scale: 0.8, completion: { finished in
                if finished {
                    let secondTransition = ContainedViewLayoutTransition.animated(duration: 0.1, curve: .easeInOut)
                    secondTransition.updateTransformScale(layer: self.backgroundNode.layer, scale: 1.0)
                    secondTransition.updateTransformScale(layer: self.textNode.layer, scale: 1.0)
                }
            })
        }
    }

    func animateOut() {
        let timingFunction = CAMediaTimingFunctionName.easeInEaseOut.rawValue
        self.backgroundNode.layer.animateScale(from: 1.0, to: 0.1, duration: 0.3, delay: 0.0, timingFunction: timingFunction, removeOnCompletion: true, completion: nil)
        self.textNode.layer.animateScale(from: 1.0, to: 0.1, duration: 0.3, delay: 0.0, timingFunction: timingFunction, removeOnCompletion: true, completion: nil)
    }

    func update(_ constrainedSize: CGSize) -> CGSize {
        let badgeSize = self.textNode.updateLayout(constrainedSize)
        let backgroundSize = CGSize(width: max(18.0, badgeSize.width + 8.0), height: 18.0)
        let backgroundFrame = CGRect(origin: CGPoint(), size: backgroundSize)
        self.backgroundNode.frame = backgroundFrame
        self.textNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(backgroundFrame.midX - badgeSize.width / 2.0), y: floorToScreenPixels((backgroundFrame.size.height - badgeSize.height) / 2.0) - UIScreenPixel), size: badgeSize)

        return backgroundSize
    }
}

private final class MainButtonNode: HighlightTrackingButtonNode {
    private var state: AttachmentMainButtonState
    private var panelStyle: AttachmentPanel.Style?
    private var size: CGSize?
    private var isDark: Bool = false

    private var glassBackgroundView: GlassBackgroundView?
    private let backgroundAnimationNode: ASImageNode
    private var iconNode: ASImageNode?
    private var iconLayer: InlineStickerItemLayer?
    fileprivate let textNode: ImmediateTextNode
    private var badgeNode: BadgeNode?
    private let statusNode: SemanticStatusNode
    private var progressNode: ASImageNode?

    private var shimmerView: ShimmerEffectForegroundView?
    private var borderView: UIView?
    private var borderMaskView: UIView?
    private var borderShimmerView: ShimmerEffectForegroundView?

    private var context: AccountContext?

    override init(pointerStyle: PointerStyle? = nil) {
        self.state = AttachmentMainButtonState.initial

        self.backgroundAnimationNode = ASImageNode()
        self.backgroundAnimationNode.displaysAsynchronously = false

        self.textNode = ImmediateTextNode()
        self.textNode.textAlignment = .center
        self.textNode.displaysAsynchronously = false

        self.statusNode = SemanticStatusNode(backgroundNodeColor: .clear, foregroundNodeColor: .white)

        super.init(pointerStyle: pointerStyle)

        self.isExclusiveTouch = true
        self.clipsToBounds = true

        self.addSubnode(self.backgroundAnimationNode)
        self.addSubnode(self.textNode)
        self.addSubnode(self.statusNode)

        self.highligthedChanged = { [weak self] highlighted in
            if let self, self.state.isEnabled {
                if highlighted {
                    self.layer.removeAnimation(forKey: "opacity")
                    self.alpha = 0.65
                } else {
                    self.alpha = 1.0
                    self.layer.animateAlpha(from: 0.65, to: 1.0, duration: 0.2)
                }
            }
        }
    }

    override func didLoad() {
        super.didLoad()

        if #available(iOS 13.0, *) {
            self.layer.cornerCurve = .continuous
        }
    }

    public func transitionToProgress() {
        guard self.progressNode == nil, let size = self.size else {
            return
        }

        self.isUserInteractionEnabled = false

        let rotationAnimation = CABasicAnimation(keyPath: "transform.rotation.z")
        rotationAnimation.timingFunction = CAMediaTimingFunction(name: CAMediaTimingFunctionName.easeInEaseOut)
        rotationAnimation.duration = 1.0
        rotationAnimation.fromValue = NSNumber(value: Float(0.0))
        rotationAnimation.toValue = NSNumber(value: Float.pi * 2.0)
        rotationAnimation.repeatCount = Float.infinity
        rotationAnimation.timingFunction = CAMediaTimingFunction(name: CAMediaTimingFunctionName.linear)
        rotationAnimation.beginTime = 1.0

        let buttonOffset: CGFloat = 0.0
        let buttonWidth = size.width

        let progressNode = ASImageNode()

        let diameter: CGFloat = size.height - 22.0
        let progressFrame = CGRect(origin: CGPoint(x: floorToScreenPixels(buttonOffset + (buttonWidth - diameter) / 2.0), y: floorToScreenPixels((size.height - diameter) / 2.0)), size: CGSize(width: diameter, height: diameter))
        progressNode.frame = progressFrame
        progressNode.image = generateIndefiniteActivityIndicatorImage(color: self.state.textColor, diameter: diameter, lineWidth: 3.0)

        self.addSubnode(progressNode)

        progressNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        progressNode.layer.add(rotationAnimation, forKey: "progressRotation")
        self.progressNode = progressNode

        self.textNode.alpha = 0.0
        self.textNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)

        self.iconLayer?.opacity = 0.0
        self.iconLayer?.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)

        self.shimmerView?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
        self.borderShimmerView?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)
    }

    public func transitionFromProgress() {
        guard let progressNode = self.progressNode else {
            return
        }
        self.progressNode = nil

        progressNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak progressNode, weak self] _ in
            progressNode?.removeFromSupernode()
            self?.isUserInteractionEnabled = true
        })

        self.textNode.alpha = 1.0
        self.textNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)

        self.iconLayer?.opacity = 1.0
        self.iconLayer?.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)

        self.shimmerView?.layer.removeAllAnimations()
        self.shimmerView?.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
        self.borderShimmerView?.layer.removeAllAnimations()
        self.borderShimmerView?.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
    }

    private func setupShimmering() {
        if self.state.hasShimmer {
            if self.shimmerView == nil {
                let shimmerView = ShimmerEffectForegroundView()
                shimmerView.isUserInteractionEnabled = false
                self.shimmerView = shimmerView

                shimmerView.layer.cornerRadius = 12.0
                if #available(iOS 13.0, *) {
                    shimmerView.layer.cornerCurve = .continuous
                }

                let borderView = UIView()
                borderView.isUserInteractionEnabled = false
                self.borderView = borderView

                let borderMaskView = UIView()
                borderMaskView.layer.borderWidth = 1.0 + UIScreenPixel
                borderMaskView.layer.borderColor = UIColor.white.cgColor
                borderMaskView.layer.cornerRadius = 12.0
                borderView.mask = borderMaskView
                self.borderMaskView = borderMaskView

                let borderShimmerView = ShimmerEffectForegroundView()
                self.borderShimmerView = borderShimmerView
                borderView.addSubview(borderShimmerView)

                self.view.addSubview(shimmerView)
                self.view.addSubview(borderView)

                self.updateShimmerParameters()

                if let size = self.size, let context = self.context, let style = self.panelStyle {
                    self.updateLayout(size: size, context: context, style: style, isDark: self.isDark, state: state, transition: .immediate)
                }
            }
        } else if self.shimmerView != nil {
            self.shimmerView?.removeFromSuperview()
            self.borderView?.removeFromSuperview()
            self.borderMaskView?.removeFromSuperview()
            self.borderShimmerView?.removeFromSuperview()

            self.shimmerView = nil
            self.borderView = nil
            self.borderMaskView = nil
            self.borderShimmerView = nil
        }
    }

    func updateShimmerParameters() {
        guard let shimmerView = self.shimmerView, let borderShimmerView = self.borderShimmerView else {
            return
        }

        let color = UIColor.white
        let alpha: CGFloat
        let borderAlpha: CGFloat
        let compositingFilter: String?
        if color.lightness > 0.5 {
            alpha = 0.5
            borderAlpha = 0.75
            compositingFilter = "overlayBlendMode"
        } else {
            alpha = 0.2
            borderAlpha = 0.3
            compositingFilter = nil
        }

        shimmerView.update(backgroundColor: .clear, foregroundColor: color.withAlphaComponent(alpha), gradientSize: 70.0, globalTimeOffset: false, duration: 4.0, horizontal: true)
        borderShimmerView.update(backgroundColor: .clear, foregroundColor: color.withAlphaComponent(borderAlpha), gradientSize: 70.0, globalTimeOffset: false, duration: 4.0, horizontal: true)

        shimmerView.layer.compositingFilter = compositingFilter
        borderShimmerView.layer.compositingFilter = compositingFilter
    }

    private func setupGradientAnimations() {
        if let _ = self.backgroundAnimationNode.layer.animation(forKey: "movement") {
        } else {
            let offset = (self.backgroundAnimationNode.frame.width - self.frame.width) / 2.0
            let previousValue = self.backgroundAnimationNode.position.x
            var newValue: CGFloat = offset
            if offset - previousValue < self.backgroundAnimationNode.frame.width * 0.25 {
                newValue -= self.backgroundAnimationNode.frame.width * 0.35
            }
            self.backgroundAnimationNode.position = CGPoint(x: newValue, y: self.backgroundAnimationNode.bounds.size.height / 2.0)

            CATransaction.begin()

            let animation = CABasicAnimation(keyPath: "position.x")
            animation.duration = 4.5
            animation.fromValue = previousValue
            animation.toValue = newValue
            animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)

            CATransaction.setCompletionBlock { [weak self] in
                self?.setupGradientAnimations()
            }

            self.backgroundAnimationNode.layer.add(animation, forKey: "movement")
            CATransaction.commit()
        }
    }

    func updateLayout(size: CGSize, context: AccountContext, style: AttachmentPanel.Style, isDark: Bool, state: AttachmentMainButtonState, animateBackground: Bool = false, transition: ContainedViewLayoutTransition) {
        let previousState = self.state
        self.context = context
        self.state = state
        self.panelStyle = style
        self.size = size
        self.isDark = isDark

        switch style {
        case .glass:
            self.cornerRadius = size.height * 0.5
        case .legacy:
            self.cornerRadius = 12.0
        }

        var hasGlassBackground = false
        if case .glass = style, case let .color(backgroundColor) = state.background, backgroundColor.alpha.isZero {
            hasGlassBackground = true
        }
        if hasGlassBackground {
            let glassBackgroundView: GlassBackgroundView
            var glassTransition = ComponentTransition(transition)
            if let current = self.glassBackgroundView {
                glassBackgroundView = current
            } else {
                glassTransition = .immediate
                glassBackgroundView = GlassBackgroundView()
                glassBackgroundView.isUserInteractionEnabled = false
                self.glassBackgroundView = glassBackgroundView
                self.view.insertSubview(glassBackgroundView, at: 0)
            }
            glassBackgroundView.update(size: size, cornerRadius: size.height * 0.5, isDark: isDark, tintColor: .init(kind: .panel), transition: glassTransition)
            glassTransition.setFrame(view: glassBackgroundView, frame: CGRect(origin: .zero, size: size))
        } else if let glassBackgroundView = self.glassBackgroundView {
            self.glassBackgroundView = nil
            glassBackgroundView.removeFromSuperview()
        }
        self.clipsToBounds = !hasGlassBackground

        self.isUserInteractionEnabled = state.isVisible

        self.setupShimmering()

        let colorUpdated = previousState.textColor != state.textColor
        if let progressNode = self.progressNode, colorUpdated {
            let diameter: CGFloat = size.height - 22.0
            progressNode.image = generateIndefiniteActivityIndicatorImage(color: state.textColor, diameter: diameter, lineWidth: 3.0)
        }

        var textFrame: CGRect = .zero
        if let text = state.text {
            let font: UIFont
            switch state.font {
            case .regular:
                font = Font.regular(17.0)
            case .bold:
                font = Font.semibold(17.0)
            }
            self.textNode.attributedText = NSAttributedString(string: text, font: font, textColor: state.textColor)

            let textSize = self.textNode.updateLayout(size)
            textFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - textSize.width) / 2.0), y: floorToScreenPixels((size.height - textSize.height) / 2.0)), size: textSize)

            switch state.background {
            case let .color(backgroundColor):
                self.backgroundAnimationNode.image = nil
                self.backgroundAnimationNode.layer.removeAllAnimations()
                if animateBackground {
                    ContainedViewLayoutTransition.animated(duration: 0.2, curve: .linear).updateBackgroundColor(node: self, color: backgroundColor)
                } else {
                    self.backgroundColor = backgroundColor
                }
            case .premium:
                if self.backgroundAnimationNode.image == nil {
                    let backgroundColors = [
                        UIColor(rgb: 0x0077ff),
                        UIColor(rgb: 0x6b93ff),
                        UIColor(rgb: 0x8878ff),
                        UIColor(rgb: 0xe46ace)
                    ]
                    var locations: [CGFloat] = []
                    let delta = 1.0 / CGFloat(backgroundColors.count - 1)
                    for i in 0 ..< backgroundColors.count {
                        locations.append(delta * CGFloat(i))
                    }
                    self.backgroundAnimationNode.image = generateGradientImage(size: CGSize(width: 200.0, height: 50.0), colors: backgroundColors, locations: locations, direction: .horizontal)

                    self.backgroundAnimationNode.bounds = CGRect(origin: CGPoint(), size: CGSize(width: size.width * 2.4, height: size.height))
                    if self.backgroundAnimationNode.layer.animation(forKey: "movement") == nil {
                        self.backgroundAnimationNode.position = CGPoint(x: size.width * 2.4 / 2.0 - self.backgroundAnimationNode.frame.width * 0.35, y: size.height / 2.0)
                    }
                    self.setupGradientAnimations()
                }
                self.backgroundColor = UIColor(rgb: 0x8878ff)
            }
        }

        if let badge = state.badge {
            let badgeNode: BadgeNode
            var badgeTransition = transition
            if let current = self.badgeNode {
                badgeNode = current
            } else {
                badgeTransition = .immediate
                var textColor: UIColor
                switch state.background {
                case let .color(backgroundColor):
                    textColor = backgroundColor
                case .premium:
                    textColor = UIColor(rgb: 0x0077ff)
                }
                badgeNode = BadgeNode(fillColor: state.textColor, strokeColor: .clear, textColor: textColor)
                self.badgeNode = badgeNode
                self.addSubnode(badgeNode)
            }
            badgeNode.text = badge
            let badgeSize = badgeNode.update(CGSize(width: 100.0, height: 100.0))
            textFrame.origin.x -= badgeSize.width / 2.0
            badgeTransition.updateFrame(node: badgeNode, frame: CGRect(origin: CGPoint(x: textFrame.maxX + 6.0, y: textFrame.minY + floorToScreenPixels((textFrame.height - badgeSize.height) * 0.5)), size: badgeSize))
        } else if let badgeNode = self.badgeNode {
            self.badgeNode = nil
            badgeNode.removeFromSupernode()
        }

        if let iconName = state.iconName {
            let iconNode: ASImageNode
            if let current = self.iconNode {
                iconNode = current
            } else {
                iconNode = ASImageNode()
                iconNode.displaysAsynchronously = false
                iconNode.image = generateTintedImage(image: UIImage(bundleImageName: iconName), color: state.textColor)
                self.iconNode = iconNode
                self.addSubnode(iconNode)
            }
            if let iconSize = iconNode.image?.size {
                textFrame.origin.x += (iconSize.width + 6.0) / 2.0
                iconNode.frame = CGRect(origin: CGPoint(x: textFrame.minX - iconSize.width - 6.0, y: textFrame.minY + floorToScreenPixels((textFrame.height - iconSize.height) * 0.5)), size: iconSize)
            }
        } else if let iconNode = self.iconNode {
            self.iconNode = nil
            iconNode.removeFromSupernode()
        }

        if let iconCustomEmojiId = state.iconCustomEmojiId {
            let iconLayer: InlineStickerItemLayer
            if let current = self.iconLayer {
                iconLayer = current
            } else {
                iconLayer = InlineStickerItemLayer(
                    context: context,
                    userLocation: .other,
                    attemptSynchronousLoad: false,
                    emoji: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: iconCustomEmojiId, file: nil),
                    file: nil,
                    cache: context.animationCache,
                    renderer: context.animationRenderer,
                    placeholderColor: UIColor(white: 1.0, alpha: 0.1),
                    pointSize: CGSize(width: 48.0, height: 48.0),
                    dynamicColor: state.textColor
                )
                self.layer.addSublayer(iconLayer)
                self.iconLayer = iconLayer

                if transition.isAnimated {
                    iconLayer.animateScale(from: 0.01, to: 1.0, duration: 0.2)
                    iconLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
            let iconSize = CGSize(width: 24.0, height: 24.0)
            textFrame.origin.x += (iconSize.width + 6.0) / 2.0
            iconLayer.frame = CGRect(origin: CGPoint(x: textFrame.minX - iconSize.width - 6.0, y: textFrame.minY + floorToScreenPixels((textFrame.height - iconSize.height) * 0.5)), size: iconSize)
        } else if let iconLayer = self.iconLayer {
            self.iconLayer = nil

            if transition.isAnimated {
                iconLayer.animateScale(from: 1.0, to: 0.1, duration: 0.2, removeOnCompletion: false)
                iconLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    iconLayer.removeFromSuperlayer()
                })
            } else {
                iconLayer.removeFromSuperlayer()
            }
        }

        if self.textNode.frame.width.isZero {
            self.textNode.frame = textFrame
        } else {
            self.textNode.bounds = CGRect(origin: .zero, size: textFrame.size)
            transition.updatePosition(node: self.textNode, position: textFrame.center)
        }

        if previousState.progress != state.progress {
            if state.progress == .center {
                self.transitionToProgress()
            } else {
                self.transitionFromProgress()
            }
        }

        if let shimmerView = self.shimmerView, let borderView = self.borderView, let borderMaskView = self.borderMaskView, let borderShimmerView = self.borderShimmerView {
            let buttonFrame = CGRect(origin: .zero, size: size)
            let buttonWidth = size.width
            let buttonHeight = size.height
            transition.updateFrame(view: shimmerView, frame: buttonFrame)
            transition.updateFrame(view: borderView, frame: buttonFrame)
            transition.updateFrame(view: borderMaskView, frame: buttonFrame)
            transition.updateFrame(view: borderShimmerView, frame: buttonFrame)

            shimmerView.updateAbsoluteRect(CGRect(origin: CGPoint(x: buttonWidth * 4.0, y: 0.0), size: size), within: CGSize(width: buttonWidth * 9.0, height: buttonHeight))
            borderShimmerView.updateAbsoluteRect(CGRect(origin: CGPoint(x: buttonWidth * 4.0, y: 0.0), size: size), within: CGSize(width: buttonWidth * 9.0, height: buttonHeight))
        }

        let statusSize = CGSize(width: 20.0, height: 20.0)
        transition.updateFrame(node: self.statusNode, frame: CGRect(origin: CGPoint(x: size.width - statusSize.width - 15.0, y: floorToScreenPixels((size.height - statusSize.height) / 2.0)), size: statusSize))

        self.statusNode.foregroundNodeColor = state.textColor
        self.statusNode.transitionToState(state.progress == .side ? .progress(value: nil, cancelEnabled: false, appearance: SemanticStatusNodeState.ProgressAppearance(inset: 0.0, lineWidth: 2.0), animateRotation: true) : .none)
    }
}

/// One tab of the attachment menu's tab row for VoiceOver: activation selects it, as a tap does.
private final class AttachmentPanelTabAccessibilityElement: UIAccessibilityElement {
    var activate: (() -> Bool)?

    override func accessibilityActivate() -> Bool {
        return self.activate?() ?? false
    }
}

/// The tab row's scroll view lists the tabs (`ASScrollView` asks its node for its elements), so VoiceOver scrolls the row to
/// a focused tab itself.
private final class AttachmentPanelScrollNode: ASScrollNode {
    var tabAccessibilityElements: [Any] = []

    override var accessibilityElements: [Any]? {
        get {
            return self.tabAccessibilityElements
        } set(value) {
        }
    }
}

final class AttachmentPanel: ASDisplayNode, ASScrollViewDelegate, ASGestureRecognizerDelegate {
    enum Style {
        case glass
        case legacy
    }

    private let panelStyle: Style

    private weak var controller: AttachmentController?
    private let context: AccountContext
    private let isScheduledMessages: Bool
    // While a message is being edited the result replaces that message's media, so the long-press
    // send options (schedule, silent, effects) do not apply and the sheet is never offered.
    private let isEditingMessage: Bool
    private var presentationData: PresentationData
    private var updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?
    private var presentationDataDisposable: Disposable?
    private var peerDisposable: Disposable?
    private var mediaStatusDisposable: Disposable?
    private var playlistPreloadDisposable: Disposable?

    private var iconDisposables: [EngineMedia.Id: Disposable] = [:]
    private var playlistStateAndType: (SharedMediaPlaylistItem, SharedMediaPlaylistItem?, SharedMediaPlaylistItem?, MusicPlaybackSettingsOrder, MediaManagerPlayerType, Account)?
    private var playlistLocation: SharedMediaPlaylistLocation?
    private var mediaAccessoryPanel: (MediaNavigationAccessoryPanel, MediaManagerPlayerType)?
    private var dismissingMediaAccessoryPanel: ASDisplayNode?

    private var presentationInterfaceState: ChatPresentationInterfaceState
    private var interfaceInteraction: ChatPanelInterfaceInteraction?
    private let customEmojiAvailable: Bool

    private let containerNode: ASDisplayNode
    private var backgroundView: GlassBackgroundView?
    private var liquidLensView: LiquidLensView?
    private let backgroundNode: NavigationBackgroundNode
    private let scrollNode: AttachmentPanelScrollNode
    private let separatorNode: ASDisplayNode

    private let selectionNode: ASImageNode

    private var itemsContainer = UIView()
    private var itemViews: [AnyHashable: ComponentHostView<Empty>] = [:]
    private var selectedItemsContainer = UIView()
    private var selectedItemViews: [AnyHashable: ComponentHostView<Empty>] = [:]
    private var itemSizes: [AnyHashable: CGSize] = [:]
    private var tabAccessibilityElements: [AnyHashable: AttachmentPanelTabAccessibilityElement] = [:]

    private var tabSelectionRecognizer: TabSelectionRecognizer?
    private var selectionGestureState: (startX: CGFloat, currentX: CGFloat, itemId: AnyHashable, isLifted: Bool)?
    private var lensIsLifted = false

    private var textInputPanelNode: AttachmentTextInputPanelNode?
    private var progressNode: LoadingProgressNode?
    private var mainButtonNode: MainButtonNode
    private var secondaryButtonNode: MainButtonNode

    private var loadingProgress: CGFloat?
    private var mainButtonState: AttachmentMainButtonState = .initial
    private var secondaryButtonState: AttachmentMainButtonState = .initial
    private var customBottomPanelBackgroundColor: UIColor?

    private var hideButtons: Bool = false
    private var elevateProgress: Bool = false
    private var buttons: [AttachmentButtonType] = []
    private var selectedIndex: Int = 0
    private var selectionOverrideIndex: Int?
    private(set) var isSelecting: Bool = false
    private var selectionCount: Int = 0

    private var _isButtonVisible: Bool = false
    var isButtonVisible: Bool {
        return self.mainButtonState.isVisible || self.secondaryButtonState.isVisible
    }
    private var peerMessagesPlaylistLocation: PeerMessagesPlaylistLocation? {
        return self.playlistLocation as? PeerMessagesPlaylistLocation
    }
    private var currentButtonType: AttachmentButtonType? {
        let selectedIndex = self.selectionOverrideIndex ?? self.selectedIndex
        guard selectedIndex >= 0 && selectedIndex < self.buttons.count else {
            return nil
        }
        return self.buttons[selectedIndex]
    }
    private var shouldDisplayMediaAccessoryPanel: Bool {
        guard case .glass = self.panelStyle, self.playlistStateAndType != nil else {
            return false
        }
        guard let playlistLocation = self.peerMessagesPlaylistLocation, case .custom = playlistLocation else {
            return false
        }
        guard let currentButtonType = self.currentButtonType, case .audio = currentButtonType else {
            return false
        }
        return true
    }
    var hasMediaAccessoryPanel: Bool {
        return self.shouldDisplayMediaAccessoryPanel
    }

    private var validLayout: ContainerViewLayout?
    private var scrollLayout: (width: CGFloat, contentSize: CGSize)?

    var fromMenu: Bool = false
    var isStandalone: Bool = false

    var selectionChanged: (AttachmentButtonType) -> Bool = { _ in return false }
    var longPressed: (AttachmentButtonType) -> Void = { _ in }

    var beganTextEditing: () -> Void = {}
    var textUpdated: (NSAttributedString) -> Void = { _ in }
    var sendMessagePressed: (AttachmentTextInputPanelSendMode, ChatSendMessageActionSheetController.SendParameters?) -> Void = { _, _ in }
    var invokeAICompose: () -> Void = {}
    var requestLayout: () -> Void = {}
    var present: (ViewController) -> Void = { _ in }
    var presentInGlobalOverlay: (ViewController) -> Void = { _ in }
    var getNavigationController: () -> NavigationController? = { nil }

    var getCurrentSendMessageContextMediaPreview: (() -> ChatSendMessageContextScreenMediaPreview?)?

    var onMainButtonPressed: () -> Void = { }
    var onSecondaryButtonPressed: () -> Void = { }

    init(controller: AttachmentController, style: Style, context: AccountContext, chatLocation: ChatLocation?, isScheduledMessages: Bool, isEditingMessage: Bool = false, customEmojiAvailable: Bool, updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)?) {
        self.controller = controller
        self.context = context
        self.panelStyle = style
        self.updatedPresentationData = updatedPresentationData
        self.presentationData = updatedPresentationData?.initial ?? context.sharedContext.currentPresentationData.with { $0 }
        self.isScheduledMessages = isScheduledMessages
        self.isEditingMessage = isEditingMessage
        self.customEmojiAvailable = customEmojiAvailable

        self.presentationInterfaceState = ChatPresentationInterfaceState(chatWallpaper: .builtin(WallpaperSettings()), theme: self.presentationData.theme, preferredGlassType: .default, strings: self.presentationData.strings, dateTimeFormat: self.presentationData.dateTimeFormat, nameDisplayOrder: self.presentationData.nameDisplayOrder, limitsConfiguration: self.context.currentLimitsConfiguration.with { $0 }, fontSize: self.presentationData.chatFontSize, bubbleCorners: self.presentationData.chatBubbleCorners, accountPeerId: self.context.account.peerId, mode: .standard(.default), chatLocation: chatLocation ?? .peer(id: context.account.peerId), subject: nil, greetingData: nil, pendingUnpinnedAllMessages: false, activeGroupCallInfo: nil, hasActiveGroupCall: false, threadData: nil, isGeneralThreadClosed: nil, replyMessage: nil, accountPeerColor: nil, businessIntro: nil).updatedCustomEmojiAvailable(customEmojiAvailable)

        self.containerNode = ASDisplayNode()
        self.containerNode.clipsToBounds = false

        self.scrollNode = AttachmentPanelScrollNode()
        self.scrollNode.clipsToBounds = true

        self.selectionNode = ASImageNode()

        self.backgroundNode = NavigationBackgroundNode(color: self.presentationData.theme.rootController.tabBar.backgroundColor)
        self.separatorNode = ASDisplayNode()
        self.separatorNode.backgroundColor = self.presentationData.theme.rootController.tabBar.separatorColor

        self.mainButtonNode = MainButtonNode()
        self.secondaryButtonNode = MainButtonNode()

        super.init()

        self.addSubnode(self.containerNode)

        switch style {
        case .glass:
            self.scrollNode.cornerRadius = glassButtonSize.height * 0.5
        case .legacy:
            self.containerNode.addSubnode(self.backgroundNode)
            self.containerNode.addSubnode(self.separatorNode)
            self.containerNode.addSubnode(self.scrollNode)
        }

        self.addSubnode(self.secondaryButtonNode)
        self.addSubnode(self.mainButtonNode)

        self.mainButtonNode.addTarget(self, action: #selector(self.mainButtonPressed), forControlEvents: .touchUpInside)
        self.secondaryButtonNode.addTarget(self, action: #selector(self.secondaryButtonPressed), forControlEvents: .touchUpInside)

        self.interfaceInteraction = ChatPanelInterfaceInteraction(setupReplyMessage: { _, _, _  in
        }, setupEditMessage: { _, _ in
        }, beginMessageSelection: { _, _ in
        }, cancelMessageSelection: { _ in
        }, deleteSelectedMessages: { _ in
        }, reportSelectedMessages: {
        }, reportMessages: { _, _ in
        }, blockMessageAuthor: { _, _ in
        }, deleteMessages: { _, _, f in
            f(.default)
        }, forwardSelectedMessages: {
        }, forwardCurrentForwardMessages: {
        }, forwardMessages: { _ in
        }, updateForwardOptionsState: { [weak self] value in
            if let strongSelf = self {
                strongSelf.updateChatPresentationInterfaceState(animated: true, { $0.updatedInterfaceState({ $0.withUpdatedForwardOptionsState($0.forwardOptionsState) }) })
            }
        }, presentForwardOptions: { _ in
        }, presentReplyOptions: { _ in
        }, presentLinkOptions: { _ in
        }, presentSuggestPostOptions: {
        }, shareSelectedMessages: {
        }, updateTextInputStateAndMode: { [weak self] f in
            if let strongSelf = self {
                strongSelf.updateChatPresentationInterfaceState(animated: true, { state in
                    let (updatedState, updatedMode) = f(state.interfaceState.effectiveInputState, state.inputMode)
                    return state.updatedInterfaceState { interfaceState in
                        return interfaceState.withUpdatedEffectiveInputState(updatedState)
                    }.updatedInputMode({ _ in updatedMode })
                })
            }
        }, updateInputModeAndDismissedButtonKeyboardMessageId: { [weak self] f in
            if let strongSelf = self {
                strongSelf.updateChatPresentationInterfaceState(animated: true, {
                    let (updatedInputMode, updatedClosedButtonKeyboardMessageId) = f($0)
                    return $0.updatedInputMode({ _ in return updatedInputMode }).updatedInterfaceState({
                        $0.withUpdatedMessageActionsState({ value in
                            var value = value
                            value.closedButtonKeyboardMessageId = updatedClosedButtonKeyboardMessageId
                            return value
                        })
                    })
                })
            }
        }, openStickers: {
        }, editMessage: {
        }, beginMessageSearch: { _, _ in
        }, dismissMessageSearch: {
        }, updateMessageSearch: { _ in
        }, openSearchResults: {
        }, navigateMessageSearch: { _ in
        }, openCalendarSearch: {
        }, toggleMembersSearch: { _ in
        }, navigateToMessage: { _, _, _, _ in
        }, navigateToChat: { _ in
        }, navigateToProfile: { _ in
        }, openPeerInfo: {
        }, togglePeerNotifications: {
        }, sendContextResult: { _, _, _, _ in
            return false
        }, sendBotCommand: { _, _ in
        }, sendShortcut: { _ in
        }, openEditShortcuts: {
        }, sendBotStart: { _ in
        }, botSwitchChatWithPayload: { _, _ in
        }, beginMediaRecording: { _ in
        }, finishMediaRecording: { _ in
        }, stopMediaRecording: {
        }, stopIncomingStreamingMessage: {
        }, lockMediaRecording: {
        }, resumeMediaRecording: {
        }, deleteRecordedMedia: {
        }, sendRecordedMedia: { _, _ in
        }, displayRestrictedInfo: { _, _ in
        }, displayVideoUnmuteTip: { _ in
        }, switchMediaRecordingMode: {
        }, setupMessageAutoremoveTimeout: {
        }, sendSticker: { _, _, _, _, _, _ in
            return false
        }, editSticker: { _ in
        }, unblockPeer: {
        }, pinMessage: { _, _ in
        }, unpinMessage: { _, _, _ in
        }, unpinAllMessages: {
        }, openPinnedList: { _ in
        }, shareAccountContact: {
        }, reportPeer: {
        }, presentPeerContact: {
        }, dismissReportPeer: {
        }, deleteChat: {
        }, beginCall: { _ in
        }, toggleMessageStickerStarred: { _ in
        }, presentController: { _, _ in
        }, presentControllerInCurrent: { _, _ in
        }, getNavigationController: { [weak self] in
            return self?.getNavigationController()
        }, presentGlobalOverlayController: { [weak self] controller, _ in
            self?.presentInGlobalOverlay(controller)
        }, navigateFeed: {
        }, openGrouping: {
        }, toggleSilentPost: {
        }, requestUnvoteInMessage: { _ in
        }, requestStopPollInMessage: { _ in
        }, updateInputLanguage: { _ in
        }, unarchiveChat: {
        }, openLinkEditing: { [weak self] in
            if let strongSelf = self {
                var selectionRange: Range<Int>?
                var text: NSAttributedString?
                var inputMode: ChatInputMode?

                strongSelf.updateChatPresentationInterfaceState(animated: true, { state in
                    selectionRange = state.interfaceState.effectiveInputState.selectionRange
                    if let selectionRange = selectionRange {
                        text = state.interfaceState.effectiveInputState.inputText.attributedSubstring(from: NSRange(location: selectionRange.startIndex, length: selectionRange.count))
                    }
                    inputMode = state.inputMode
                    return state
                })

                var link: String?
                if let text {
                    text.enumerateAttributes(in: NSMakeRange(0, text.length)) { attributes, _, _ in
                        if let linkAttribute = attributes[ChatTextInputAttributes.textUrl] as? ChatTextInputTextUrlAttribute {
                            link = linkAttribute.url
                        }
                    }
                }

                let presentationData = strongSelf.context.sharedContext.currentPresentationData.with { $0 }
                let controller = strongSelf.context.sharedContext.makeLinkEditController(context: strongSelf.context, updatedPresentationData: (presentationData, .never()), text: text?.string ?? "", link: link, apply: { [weak self] link, _ in
                    if let strongSelf = self, let inputMode = inputMode, let selectionRange = selectionRange {
                        if let link = link {
                            strongSelf.updateChatPresentationInterfaceState(animated: true, { state in
                                return state.updatedInterfaceState({
                                    $0.withUpdatedEffectiveInputState(chatTextInputAddLinkAttribute($0.effectiveInputState, selectionRange: selectionRange, url: link))
                                })
                            })
                        }
                        if let textInputPanelNode = strongSelf.textInputPanelNode {
                            textInputPanelNode.ensureFocused()
                        }
                        strongSelf.updateChatPresentationInterfaceState(animated: true, { state in
                            return state.updatedInputMode({ _ in return inputMode }).updatedInterfaceState({
                                $0.withUpdatedEffectiveInputState(ChatTextInputState(inputText: $0.effectiveInputState.inputText, selectionRange: selectionRange.endIndex ..< selectionRange.endIndex))
                            })
                        })
                    }
                })
                strongSelf.present(controller)
            }
        }, openDateEditing: {

        }, displaySlowmodeTooltip: { _, _ in
        }, displaySendMessageOptions: { [weak self] node, gesture in
            guard let strongSelf = self, let textInputPanelNode = strongSelf.textInputPanelNode else {
                return
            }
            if strongSelf.isEditingMessage {
                return
            }
            textInputPanelNode.loadTextInputNodeIfNeeded()
            guard let textInputNode = textInputPanelNode.textInputNode, let peerId = chatLocation?.peerId else {
                return
            }

            var hasEntityKeyboard = false
            if case .media = strongSelf.presentationInterfaceState.inputMode {
                hasEntityKeyboard = true
            }

            let effectItems: Signal<[ReactionItem]?, NoError>
            if strongSelf.presentationInterfaceState.chatLocation.peerId != strongSelf.context.account.peerId && strongSelf.presentationInterfaceState.chatLocation.peerId?.namespace == Namespaces.Peer.CloudUser {
                effectItems = effectMessageReactions(context: strongSelf.context)
                |> map(Optional.init)
            } else {
                effectItems = .single(nil)
            }

            let availableMessageEffects = strongSelf.context.availableMessageEffects |> take(1)
            let hasPremium = strongSelf.context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: strongSelf.context.account.peerId))
            |> map { peer -> Bool in
                guard case let .user(user) = peer else {
                    return false
                }
                return user.isPremium
            }

            let _ = (combineLatest(
                strongSelf.context.account.viewTracker.peerView(peerId) |> take(1),
                effectItems,
                availableMessageEffects,
                hasPremium
            )
            |> deliverOnMainQueue).startStandalone(next: { [weak self] peerView, effectItems, availableMessageEffects, hasPremium in
                guard let strongSelf = self, let peer = peerViewMainPeer(peerView) else {
                    return
                }
                var sendWhenOnlineAvailable = false
                if let presence = peerView.peerPresences[peer.id] as? TelegramUserPresence, case let .present(until) = presence.status {
                    let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                    if currentTime > until {
                        sendWhenOnlineAvailable = true
                    }
                }
                if peer.id.isTelegramNotifications {
                    sendWhenOnlineAvailable = false
                }

                let mediaPreview = strongSelf.getCurrentSendMessageContextMediaPreview?()
                let isReady: Signal<Bool, NoError>
                if let mediaPreview {
                    isReady = mediaPreview.isReady
                    |> filter { $0 }
                    |> take(1)
                    |> timeout(0.5, queue: .mainQueue(), alternate: .single(true))
                } else {
                    isReady = .single(true)
                }

                var captionIsAboveMedia: Signal<Bool, NoError> = .single(false)
                var canMakePaidContent = false
                var currentPrice: Int64?
                var hasTimers = false
                if let controller = strongSelf.controller, let mediaPickerContext = controller.mediaPickerContext {
                    captionIsAboveMedia = mediaPickerContext.captionIsAboveMedia
                    canMakePaidContent = mediaPickerContext.canMakePaidContent
                    currentPrice = mediaPickerContext.price
                    hasTimers = mediaPickerContext.hasTimers
                }

                let _ = (combineLatest(
                    isReady,
                    captionIsAboveMedia |> take(1),
                    ChatSendMessageContextScreen.initialData(context: strongSelf.context, currentMessageEffectId: nil)
                )
                |> deliverOnMainQueue).start(next: { [weak strongSelf, textInputPanelNode] _, captionIsAboveMedia, initialData in
                    guard let strongSelf else {
                        return
                    }

                    let controller = makeChatSendMessageActionSheetController(
                        initialData: initialData,
                        context: strongSelf.context,
                        updatedPresentationData: strongSelf.updatedPresentationData,
                        peerId: strongSelf.presentationInterfaceState.chatLocation.peerId,
                        params: .sendMessage(SendMessageActionSheetControllerParams.SendMessage(
                            isScheduledMessages: false,
                            mediaPreview: mediaPreview,
                            mediaCaptionIsAbove: (captionIsAboveMedia, { [weak strongSelf] value in
                                guard let strongSelf, let controller = strongSelf.controller, let mediaPickerContext = controller.mediaPickerContext else {
                                    return
                                }
                                mediaPickerContext.setCaptionIsAboveMedia(value)
                            }),
                            messageEffect: nil,
                            attachment: true,
                            canSendWhenOnline: sendWhenOnlineAvailable,
                            forwardMessageIds: strongSelf.presentationInterfaceState.interfaceState.forwardMessageIds ?? [],
                            canMakePaidContent: canMakePaidContent,
                            currentPrice: currentPrice,
                            hasTimers: hasTimers,
                            sendPaidMessageStars: strongSelf.presentationInterfaceState.sendPaidMessageStars,
                            isMonoforum: strongSelf.presentationInterfaceState.renderedPeer?.peer?.isMonoForum ?? false
                        )),
                        hasEntityKeyboard: hasEntityKeyboard,
                        gesture: gesture,
                        sourceSendButton: node.view,
                        textInputSource: textInputNode.textView,
                        emojiViewProvider: textInputPanelNode.emojiViewProvider,
                        completion: {
                        },
                        sendMessage: { [weak textInputPanelNode] mode, messageEffect in
                            switch mode {
                            case .generic:
                                textInputPanelNode?.sendMessage(.generic, messageEffect)
                            case .silently:
                                textInputPanelNode?.sendMessage(.silent, messageEffect)
                            case .whenOnline:
                                textInputPanelNode?.sendMessage(.whenOnline, messageEffect)
                            }
                        },
                        schedule: { [weak textInputPanelNode] messageEffect in
                            textInputPanelNode?.sendMessage(.schedule, messageEffect)
                        },
                        editPrice: { [weak strongSelf] price in
                            guard let strongSelf, let controller = strongSelf.controller, let mediaPickerContext = controller.mediaPickerContext else {
                                return
                            }
                            mediaPickerContext.setPrice(price)
                        },
                        openPremiumPaywall: { [weak self] c in
                            guard let self else {
                                return
                            }
                            self.controller?.push(c)
                        },
                        reactionItems: effectItems,
                        availableMessageEffects: availableMessageEffects,
                        isPremium: hasPremium
                    )
                    strongSelf.presentInGlobalOverlay(controller)
                })
            })
        }, openScheduledMessages: {
        }, displaySearchResultsTooltip: { _, _ in
        }, unarchivePeer: {
        }, scrollToTop: {
        }, viewReplies: { _, _ in
        }, activatePinnedListPreview: { _, _ in
        }, joinGroupCall: { _ in
        }, presentInviteMembers: {
        }, presentGigagroupHelp: {
        }, openMonoforum: {
        }, editMessageMedia: { _, _ in
        }, updateShowCommands: { _ in
        }, updateShowSendAsPeers: { _ in
        }, openInviteRequests: {
        }, openSendAsPeer: { _, _ in
        }, presentChatRequestAdminInfo: {
        }, displayCopyProtectionTip: { _, _ in
        }, openWebView: { _, _, _, _ in
        }, updateShowWebView: { _ in
        }, insertText: { _ in
        }, backwardsDeleteText: {
        }, restartTopic: {
        }, toggleTranslation: { _ in
        }, changeTranslationLanguage: { _ in
        }, addDoNotTranslateLanguage: { _ in
        }, hideTranslationPanel: {
        }, openPremiumGift: {
        }, openSuggestPost: { _, _ in
        }, openPremiumRequiredForMessaging: {
        }, openStarsPurchase: { _ in
        }, openMessagePayment: {
        }, openBoostToUnrestrict: {
        }, updateRecordingTrimRange: { _, _, _, _ in
        }, dismissAllTooltips: {
        }, editTodoMessage: { _, _, _ in
        }, dismissUrlPreview: {
        }, dismissForwardMessages: {
        }, dismissSuggestPost: {
        }, displayUndo: { _ in
        }, presentInputTextTranslation: { _, _ in
        }, sendEmoji: { _, _, _ in
        }, openAICompose: {
        }, openExpandedInput: {
        }, openSetPeerAvatar: {
        }, updateHistoryFilter: { _ in
        }, updateChatLocationThread: { _, _ in
        }, toggleChatSidebarMode: {
        }, updateDisplayHistoryFilterAsList: { _ in
        }, requestLayout: { _ in
        }, chatController: {
            return nil
        }, statuses: nil)

        if case .glass = style {
            self.mediaStatusDisposable = (context.sharedContext.mediaManager.globalMediaPlayerState
            |> mapToSignal { playlistStateAndType -> Signal<(Account, SharedMediaPlayerItemPlaybackState, MediaManagerPlayerType)?, NoError> in
                guard let (account, stateOrLoading, type) = playlistStateAndType, type == .music else {
                    return .single(nil) |> delay(0.2, queue: .mainQueue())
                }
                switch stateOrLoading {
                case let .state(state):
                    return .single((account, state, type))
                case .loading:
                    return .single(nil) |> delay(0.2, queue: .mainQueue())
                }
            }
            |> deliverOnMainQueue).startStrict(next: { [weak self] playlistStateAndType in
                guard let strongSelf = self else {
                    return
                }
                let hadMediaAccessoryPanel = strongSelf.hasMediaAccessoryPanel
                let updatedPeerMessagesPlaylistLocation = playlistStateAndType?.1.playlistLocation as? PeerMessagesPlaylistLocation
                if !arePlaylistItemsEqual(strongSelf.playlistStateAndType?.0, playlistStateAndType?.1.item) ||
                    !arePlaylistItemsEqual(strongSelf.playlistStateAndType?.1, playlistStateAndType?.1.previousItem) ||
                    !arePlaylistItemsEqual(strongSelf.playlistStateAndType?.2, playlistStateAndType?.1.nextItem) ||
                    strongSelf.playlistStateAndType?.3 != playlistStateAndType?.1.order ||
                    strongSelf.playlistStateAndType?.4 != playlistStateAndType?.2 ||
                    strongSelf.peerMessagesPlaylistLocation != updatedPeerMessagesPlaylistLocation {

                    if let playlistStateAndType {
                        strongSelf.playlistStateAndType = (
                            playlistStateAndType.1.item,
                            playlistStateAndType.1.previousItem,
                            playlistStateAndType.1.nextItem,
                            playlistStateAndType.1.order,
                            playlistStateAndType.2,
                            playlistStateAndType.0
                        )
                        strongSelf.playlistLocation = playlistStateAndType.1.playlistLocation
                    } else {
                        strongSelf.playlistStateAndType = nil
                        strongSelf.playlistLocation = nil
                    }

                    if hadMediaAccessoryPanel != strongSelf.hasMediaAccessoryPanel {
                        strongSelf.requestLayout()
                    } else if let layout = strongSelf.validLayout {
                        let _ = strongSelf.update(
                            layout: layout,
                            buttons: strongSelf.buttons,
                            isSelecting: strongSelf.isSelecting,
                            selectionCount: strongSelf.selectionCount,
                            elevateProgress: strongSelf.elevateProgress,
                            hideButtons: strongSelf.hideButtons,
                            transition: .animated(duration: 0.4, curve: .spring)
                        )
                    }
                }
            })
        }

        self.presentationDataDisposable = ((updatedPresentationData?.signal ?? context.sharedContext.presentationData)
        |> deliverOnMainQueue).startStrict(next: { [weak self] presentationData in
            if let strongSelf = self {
                strongSelf.presentationData = presentationData

                strongSelf.backgroundNode.updateColor(color: strongSelf.customBottomPanelBackgroundColor ?? presentationData.theme.rootController.tabBar.backgroundColor, transition: .immediate)
                strongSelf.separatorNode.backgroundColor = presentationData.theme.rootController.tabBar.separatorColor
                strongSelf.selectionNode.backgroundColor = presentationData.theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.05)
                if let (mediaAccessoryPanel, _) = strongSelf.mediaAccessoryPanel {
                    strongSelf.mediaAccessoryPanel = nil
                    mediaAccessoryPanel.removeFromSupernode()
                }
                if let dismissingMediaAccessoryPanel = strongSelf.dismissingMediaAccessoryPanel {
                    strongSelf.dismissingMediaAccessoryPanel = nil
                    dismissingMediaAccessoryPanel.removeFromSupernode()
                }

                strongSelf.updateChatPresentationInterfaceState({ $0.updatedTheme(presentationData.theme) })

                if let layout = strongSelf.validLayout {
                    let _ = strongSelf.update(layout: layout, buttons: strongSelf.buttons, isSelecting: strongSelf.isSelecting, selectionCount: strongSelf.selectionCount, elevateProgress: strongSelf.elevateProgress, hideButtons: strongSelf.hideButtons, transition: .immediate)
                }
            }
        }).strict()

        if let peerId = chatLocation?.peerId {
            self.peerDisposable = ((self.context.account.viewTracker.peerView(peerId)
            |> map { view -> StarsAmount? in
                if let data = view.cachedData as? CachedUserData {
                    return data.sendPaidMessageStars
                } else if let channel = peerViewMainPeer(view) as? TelegramChannel {
                    if channel.isMonoForum {
                        if let linkedMonoforumId = channel.linkedMonoforumId, let mainChannel = view.peers[linkedMonoforumId] as? TelegramChannel, mainChannel.hasPermission(.manageDirect) {
                            return nil
                        } else if let cachedData = view.cachedData as? CachedChannelData, let value = cachedData.sendPaidMessageStars, value == .zero {
                            return nil
                        } else {
                            return channel.sendPaidMessageStars
                        }
                    } else {
                        if channel.flags.contains(.isCreator) || channel.adminRights != nil {
                            return nil
                        } else if let cachedData = view.cachedData as? CachedChannelData, let value = cachedData.sendPaidMessageStars {
                            return value == .zero ? nil : value
                        } else {
                            return channel.sendPaidMessageStars
                        }
                    }
                } else {
                    return nil
                }
            }
            |> distinctUntilChanged
            |> deliverOnMainQueue).start(next: { [weak self] amount in
                guard let self else {
                    return
                }
                self.updateChatPresentationInterfaceState({ $0.updatedSendPaidMessageStars(amount) })
            }))
        }
    }

    deinit {
        self.presentationDataDisposable?.dispose()
        self.peerDisposable?.dispose()
        self.mediaStatusDisposable?.dispose()
        self.playlistPreloadDisposable?.dispose()
        for (_, disposable) in self.iconDisposables {
            disposable.dispose()
        }
    }

    override func didLoad() {
        super.didLoad()
        if #available(iOS 13.0, *) {
            self.containerNode.layer.cornerCurve = .continuous
        }

        self.scrollNode.view.scrollsToTop = false
        self.scrollNode.view.delegate = self.wrappedScrollViewDelegate
        self.scrollNode.view.showsHorizontalScrollIndicator = false
        self.scrollNode.view.showsVerticalScrollIndicator = false

        // VoiceOver reads the tabs as elements of the tab row's scroll view (`updateViews`), so it scrolls the row to a
        // focused tab itself; the drawn buttons, and their selected-state copies under the lens, are hidden.
        self.scrollNode.accessibilityTraits = .tabBar
        self.itemsContainer.accessibilityElementsHidden = true
        self.selectedItemsContainer.accessibilityElementsHidden = true
    }

    private func selectButton(at index: Int, type: AttachmentButtonType, buttonCount: Int) -> Bool {
        var result = false
        self.selectionOverrideIndex = index
        if self.selectionChanged(type) {
            result = true
            self.selectedIndex = index
            self.updateViews(transition: .init(animation: .curve(duration: 0.2, curve: .spring)))

            if buttonCount > 5, let button = self.itemViews[type.key] {
                self.scrollNode.view.scrollRectToVisible(button.frame.insetBy(dx: -35.0, dy: 0.0), animated: true)
            }
        }
        self.selectionOverrideIndex = nil
        return result
    }

    func requestLayout(transition: ContainedViewLayoutTransition) {
        if let layout = self.validLayout {
            let _ = self.update(layout: layout, buttons: self.buttons, isSelecting: self.isSelecting, selectionCount: self.selectionCount, elevateProgress: self.elevateProgress, hideButtons: self.hideButtons, transition: transition)
        }
    }

    @objc private func mainButtonPressed() {
        self.onMainButtonPressed()
    }

    @objc private func secondaryButtonPressed() {
        self.onSecondaryButtonPressed()
    }

    private func mediaPlaybackStatusSignal() -> Signal<MediaPlayerStatus, NoError> {
        let delayedStatus = self.context.sharedContext.mediaManager.globalMediaPlayerState
        |> mapToSignal { value -> Signal<(Account, SharedMediaPlayerItemPlaybackStateOrLoading, MediaManagerPlayerType)?, NoError> in
            guard let value, value.2 == .music else {
                return .single(nil)
            }
            switch value.1 {
            case .state:
                return .single(value)
            case .loading:
                return .single(value) |> delay(0.1, queue: .mainQueue())
            }
        }

        return delayedStatus
        |> map { state -> MediaPlayerStatus in
            if let stateOrLoading = state?.1, case let .state(state) = stateOrLoading {
                return state.status
            } else {
                return MediaPlayerStatus(generationTimestamp: 0.0, duration: 0.0, dimensions: CGSize(), timestamp: 0.0, baseRate: 1.0, seekId: 0, status: .paused, soundEnabled: true)
            }
        }
    }

    private func dismissMediaAccessoryPanel(transition: ContainedViewLayoutTransition) {
        guard let (mediaAccessoryPanel, _) = self.mediaAccessoryPanel else {
            return
        }
        self.mediaAccessoryPanel = nil
        self.dismissingMediaAccessoryPanel = mediaAccessoryPanel
        mediaAccessoryPanel.animateOut(transition: transition, completion: { [weak self, weak mediaAccessoryPanel] in
            mediaAccessoryPanel?.removeFromSupernode()
            if let self, self.dismissingMediaAccessoryPanel === mediaAccessoryPanel {
                self.dismissingMediaAccessoryPanel = nil
            }
        })
    }

    private func presentAudioRateTooltip(baseRate: AudioPlaybackRate, changeType: MediaNavigationAccessoryPanel.ChangeType) {
        guard let controller = self.controller else {
            return
        }

        var hasTooltip = false
        controller.forEachController({ controller in
            if let controller = controller as? UndoOverlayController {
                hasTooltip = true
                controller.dismissWithCommitAction()
            }
            return true
        })

        let presentationData = self.context.sharedContext.currentPresentationData.with { $0 }
        let text: String?
        let rate: CGFloat?
        if case let .sliderCommit(previousValue, newValue) = changeType {
            let value = String(format: "%0.1f", baseRate.doubleValue)
            if baseRate == .x1 {
                text = presentationData.strings.Conversation_AudioRateTooltipNormal
            } else {
                text = presentationData.strings.Conversation_AudioRateTooltipCustom(value).string
            }
            if newValue > previousValue {
                rate = .infinity
            } else if newValue < previousValue {
                rate = -.infinity
            } else {
                rate = nil
            }
        } else if baseRate == .x1 {
            text = presentationData.strings.Conversation_AudioRateTooltipNormal
            rate = 1.0
        } else if baseRate == .x1_5 {
            text = presentationData.strings.Conversation_AudioRateTooltip15X
            rate = 1.5
        } else if baseRate == .x2 {
            text = presentationData.strings.Conversation_AudioRateTooltipSpeedUp
            rate = 2.0
        } else {
            text = nil
            rate = nil
        }

        var showTooltip = true
        if case .sliderChange = changeType {
            showTooltip = false
        }

        if let rate, let text, showTooltip {
            controller.present(
                UndoOverlayController(
                    presentationData: presentationData,
                    content: .audioRate(
                        rate: rate,
                        text: text
                    ),
                    elevatedLayout: false,
                    animateInAsReplacement: hasTooltip,
                    action: { _ in
                        return true
                    }
                ),
                in: .current
            )
        }
    }

    private func makeMediaAccessoryPanel() -> MediaNavigationAccessoryPanel {
        let mediaAccessoryPanel = MediaNavigationAccessoryPanel(context: self.context, presentationData: self.presentationData, displayBackground: false, customTintColor: self.presentationData.theme.rootController.tabBar.textColor)
        mediaAccessoryPanel.getController = { [weak self] in
            return self?.controller
        }
        mediaAccessoryPanel.presentInGlobalOverlay = { [weak self] controller in
            self?.presentInGlobalOverlay(controller)
        }
        mediaAccessoryPanel.close = { [weak self] in
            if let self, let (_, _, _, _, type, _) = self.playlistStateAndType {
                self.context.sharedContext.mediaManager.setPlaylist(nil, type: type, control: SharedMediaPlayerControlAction.playback(.pause))
            }
        }
        mediaAccessoryPanel.setRate = { [weak self] rate, changeType in
            guard let self else {
                return
            }
            let _ = (self.context.sharedContext.accountManager.transaction { transaction -> AudioPlaybackRate in
                let settings = transaction.getSharedData(ApplicationSpecificSharedDataKeys.musicPlaybackSettings)?.get(MusicPlaybackSettings.self) ?? MusicPlaybackSettings.defaultSettings

                transaction.updateSharedData(ApplicationSpecificSharedDataKeys.musicPlaybackSettings, { _ in
                    return EnginePreferencesEntry(settings.withUpdatedVoicePlaybackRate(rate))
                })
                return rate
            }
            |> deliverOnMainQueue).startStandalone(next: { [weak self] baseRate in
                guard let self, let (_, _, _, _, type, _) = self.playlistStateAndType else {
                    return
                }
                self.context.sharedContext.mediaManager.playlistControl(.setBaseRate(baseRate), type: type)
                self.presentAudioRateTooltip(baseRate: baseRate, changeType: changeType)
            })
        }
        mediaAccessoryPanel.togglePlayPause = { [weak self] in
            if let self, let (_, _, _, _, type, _) = self.playlistStateAndType {
                self.context.sharedContext.mediaManager.playlistControl(.playback(.togglePlayPause), type: type)
            }
        }
        mediaAccessoryPanel.playPrevious = { [weak self] in
            if let self, let (_, _, _, _, type, _) = self.playlistStateAndType {
                self.context.sharedContext.mediaManager.playlistControl(.next, type: type)
            }
        }
        mediaAccessoryPanel.playNext = { [weak self] in
            if let self, let (_, _, _, _, type, _) = self.playlistStateAndType {
                self.context.sharedContext.mediaManager.playlistControl(.previous, type: type)
            }
        }
        mediaAccessoryPanel.tapAction = {
        }
        return mediaAccessoryPanel
    }

    private func updateMediaAccessoryPanel(frame: CGRect?, transition: ContainedViewLayoutTransition) {
        guard case .glass = self.panelStyle, self.hasMediaAccessoryPanel, let frame, let (item, previousItem, nextItem, order, type, _) = self.playlistStateAndType else {
            self.dismissMediaAccessoryPanel(transition: transition)
            return
        }

        let mediaAccessoryPanel: MediaNavigationAccessoryPanel
        let isNewPanel: Bool
        if let (currentPanel, currentType) = self.mediaAccessoryPanel, currentType == type {
            mediaAccessoryPanel = currentPanel
            isNewPanel = false
        } else {
            self.dismissMediaAccessoryPanel(transition: transition)
            mediaAccessoryPanel = self.makeMediaAccessoryPanel()
            mediaAccessoryPanel.frame = frame
            if let dismissingMediaAccessoryPanel = self.dismissingMediaAccessoryPanel {
                self.containerNode.insertSubnode(mediaAccessoryPanel, aboveSubnode: dismissingMediaAccessoryPanel)
            } else {
                self.containerNode.addSubnode(mediaAccessoryPanel)
            }
            self.mediaAccessoryPanel = (mediaAccessoryPanel, type)
            isNewPanel = true
        }

        mediaAccessoryPanel.containerNode.headerNode.displayScrubber = item.playbackData?.type != .instantVideo
        mediaAccessoryPanel.containerNode.headerNode.playbackStatus = self.mediaPlaybackStatusSignal()
        switch order {
        case .regular:
            mediaAccessoryPanel.containerNode.headerNode.playbackItems = (item, previousItem, nextItem)
        case .reversed:
            mediaAccessoryPanel.containerNode.headerNode.playbackItems = (item, nextItem, previousItem)
        case .random:
            mediaAccessoryPanel.containerNode.headerNode.playbackItems = (item, nil, nil)
        }

        let inset: CGFloat = self.hideButtons ? 19.0 : 0.0
        if isNewPanel {
            mediaAccessoryPanel.updateLayout(size: frame.size, leftInset: inset, rightInset: inset, isHidden: false, transition: .immediate)
            mediaAccessoryPanel.animateIn(transition: transition)
        } else {
            transition.updateFrame(node: mediaAccessoryPanel, frame: frame)
            mediaAccessoryPanel.updateLayout(size: frame.size, leftInset: inset, rightInset: inset, isHidden: false, transition: transition)
        }

        transition.updateAlpha(node: mediaAccessoryPanel.containerNode.headerNode.separatorNode, alpha: self.hideButtons ? 0.0 : 1.0)
    }

    func updateBackgroundAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition) {
        transition.updateAlpha(node: self.separatorNode, alpha: alpha)
        transition.updateAlpha(node: self.backgroundNode, alpha: alpha)
    }

    func updateCaption(_ caption: NSAttributedString) {
        if !caption.string.isEmpty {
            self.loadTextNodeIfNeeded()
        }
        self.updateChatPresentationInterfaceState(animated: false, { $0.updatedInterfaceState { $0.withUpdatedComposeInputState(ChatTextInputState(inputText: caption))} })
    }

    private func updateChatPresentationInterfaceState(animated: Bool = true, _ f: (ChatPresentationInterfaceState) -> ChatPresentationInterfaceState, completion: @escaping (ContainedViewLayoutTransition) -> Void = { _ in }) {
        self.updateChatPresentationInterfaceState(transition: animated ? .animated(duration: 0.4, curve: .spring) : .immediate, f, completion: completion)
    }

    private func updateChatPresentationInterfaceState(update: Bool = true, transition: ContainedViewLayoutTransition, _ f: (ChatPresentationInterfaceState) -> ChatPresentationInterfaceState, completion externalCompletion: @escaping (ContainedViewLayoutTransition) -> Void = { _ in }) {
        let presentationInterfaceState = f(self.presentationInterfaceState)

        let updateInputTextState = self.presentationInterfaceState.interfaceState.effectiveInputState != presentationInterfaceState.interfaceState.effectiveInputState

        self.presentationInterfaceState = presentationInterfaceState

        if update {
            if let textInputPanelNode = self.textInputPanelNode, updateInputTextState {
                textInputPanelNode.updateInputTextState(presentationInterfaceState.interfaceState.effectiveInputState, animated: transition.isAnimated)

                self.textUpdated(presentationInterfaceState.interfaceState.effectiveInputState.inputText)
            }
        }
    }

    func updateSelectedIndex(_ index: Int) {
        let hadMediaAccessoryPanel = self.hasMediaAccessoryPanel
        self.selectedIndex = index
        self.updateViews(transition: .init(animation: .curve(duration: 0.2, curve: .spring)))
        if hadMediaAccessoryPanel != self.hasMediaAccessoryPanel {
            self.requestLayout(transition: .immediate)
        }
    }

    var buttonSize: CGSize {
        switch self.panelStyle {
        case .glass:
            return glassButtonSize
        case .legacy:
            return legacyButtonSize
        }
    }

    private func item(at point: CGPoint) -> AnyHashable? {
        let contentOffset = self.scrollNode.view.contentOffset.x
        let point = point.offsetBy(dx: contentOffset, dy: 0.0)
        var closestItem: (AnyHashable, CGFloat)?
        for (id, itemView) in self.itemViews {
            if itemView.frame.contains(point) {
                return id
            } else {
                let distance = abs(point.x - itemView.center.x)
                if let closestItemValue = closestItem {
                    if closestItemValue.1 > distance {
                        closestItem = (id, distance)
                    }
                } else {
                    closestItem = (id, distance)
                }
            }
        }
        return closestItem?.0
    }

    @objc private func onTabSelectionGesture(_ recognizer: TabSelectionRecognizer) {
        guard let liquidLensView = self.liquidLensView else {
            return
        }
        let location = recognizer.location(in: liquidLensView.contentView)
        switch recognizer.state {
        case .began:
            if let itemId = self.item(at: location), let itemView = self.itemViews[itemId] {
                let startX = itemView.frame.minX
                self.selectionGestureState = (startX, startX, itemId, !self.scrollNode.view.isScrollEnabled)

                self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
            }
        case .changed:
            if var selectionGestureState = self.selectionGestureState {
                selectionGestureState.currentX = selectionGestureState.startX + recognizer.translation(in: self.view).x
                if let itemId = self.item(at: location) {
                    selectionGestureState.itemId = itemId
                }
                self.selectionGestureState = selectionGestureState
                self.requestLayout(transition: .immediate)
            }
        case .ended, .cancelled:
            if let selectionGestureState = self.selectionGestureState {
                if !selectionGestureState.isLifted {
                    self.lensIsLifted = true
                    self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))

                    self.liquidLensView?.clipsToBounds = false

                    Queue.mainQueue().after(0.1, {
                        self.lensIsLifted = false
                        self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
                        Queue.mainQueue().after(0.4, {
                            self.liquidLensView?.clipsToBounds = true
                        })
                    })
                }

                self.selectionGestureState = nil
                if case .ended = recognizer.state {
                    guard let index = self.buttons.firstIndex(where: { AnyHashable($0.key) == selectionGestureState.itemId }) else {
                        return
                    }
                    let button = self.buttons[index]
                    self.skipLensUpdate = true
                    self.selectionOverrideIndex = index
                    if self.selectionChanged(button) {
                        self.selectedIndex = index
                        if self.buttons.count > 5, let button = self.itemViews[button.key] {
                            let transition = ComponentTransition.spring(duration: 0.4)

                            let scrollView = self.scrollNode.view
                            let targetRect = button.frame.insetBy(dx: -35.0, dy: 0.0)

                            var newBounds = scrollView.bounds
                            if targetRect.minX < scrollView.bounds.minX {
                                newBounds.origin.x = targetRect.minX
                            }
                            else if targetRect.maxX > scrollView.bounds.maxX {
                                newBounds.origin.x = targetRect.maxX - scrollView.bounds.width
                            }
                            let minX = 0.0
                            let maxX = scrollView.contentSize.width - scrollView.bounds.width
                            newBounds.origin.x = max(minX, min(newBounds.origin.x, maxX))

                            transition.setBounds(view: scrollView, bounds: newBounds)
                            self.updateItemContainers(contentOffset: newBounds.minX, transition: transition)
                        }
                    }
                    self.selectionOverrideIndex = nil
                    self.skipLensUpdate = false
                }
                self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
            }
        default:
            break
        }
    }

    func updateViews(transition: ComponentTransition) {
        guard let layout = self.validLayout else {
            return
        }

        var buttons = self.buttons
        if buttons.count == 1 {
            buttons.removeAll()
        }

        var width = layout.size.width
        if buttons.count == 3 {
            width = smallPanelWidth
        } else if buttons.count == 4 {
            width = 300
        }

        var panelSideInset: CGFloat
        switch self.panelStyle {
        case .glass:
            width = glassTabBarFrame(layout: layout, buttonCount: buttons.count).width
            panelSideInset = 3.0
        case .legacy:
            panelSideInset = 3.0
        }

        var distanceBetweenNodes = floorToScreenPixels((width - panelSideInset * 2.0 - self.buttonSize.width) / CGFloat(max(1, buttons.count - 1)))
        if self.panelStyle == .legacy && (buttons.count == 3 || buttons.count == 4) {
            distanceBetweenNodes = floorToScreenPixels((width - panelSideInset * 2.0 - 32.0) / CGFloat(max(1, buttons.count - 1)))
        }
        let internalWidth = distanceBetweenNodes * CGFloat(max(0, buttons.count - 1))
        var buttonWidth = self.buttonSize.width
        var leftNodeOriginX: CGFloat
        var maxButtonsToFit = 5
        switch self.panelStyle {
        case .glass:
            leftNodeOriginX = buttonWidth / 2.0
            if layout.size.width < 420.0 {
                maxButtonsToFit = 5
            }
        case .legacy:
            leftNodeOriginX = (width - internalWidth) / 2.0
        }
        if self.panelStyle == .legacy && (buttons.count == 3 || buttons.count == 4) {
            leftNodeOriginX = floor((layout.size.width - width) / 2.0) + 16.0
        }

        if buttons.count > maxButtonsToFit && layout.size.width < layout.size.height {
            switch self.panelStyle {
            case .glass:
                buttonWidth = smallGlassButtonSize.width
                distanceBetweenNodes = 62.0
            case .legacy:
                buttonWidth = smallButtonWidth
                distanceBetweenNodes = 60.0
            }
            leftNodeOriginX = (self.panelStyle == .glass ? 0.0 : layout.safeInsets.left) + buttonWidth / 2.0
        }

        var validIds = Set<AnyHashable>()
        var tabAccessibilityElements: [AttachmentPanelTabAccessibilityElement] = []

        var selectionFrame = CGRect()
        var mostRightX = 0.0
        for i in 0 ..< buttons.count {
            let originX = floorToScreenPixels(leftNodeOriginX + CGFloat(i) * distanceBetweenNodes - buttonWidth / 2.0)
            let buttonFrame = CGRect(origin: CGPoint(x: originX, y: -3.0), size: CGSize(width: buttonWidth, height: self.buttonSize.height))
            mostRightX = buttonFrame.maxX

            let type = buttons[i]
            let _ = validIds.insert(type.key)

            var buttonTransition = transition
            let buttonView: ComponentHostView<Empty>
            let selectedButtonView: ComponentHostView<Empty>
            if let current = self.itemViews[type.key], let currentSelected = self.selectedItemViews[type.key] {
                buttonView = current
                selectedButtonView = currentSelected
            } else {
                buttonTransition = .immediate
                buttonView = ComponentHostView<Empty>()
                self.itemViews[type.key] = buttonView
                self.itemsContainer.addSubview(buttonView)

                selectedButtonView = ComponentHostView<Empty>()
                self.selectedItemViews[type.key] = selectedButtonView
                self.selectedItemsContainer.addSubview(selectedButtonView)
            }

            if case let .app(bot) = type {
                for (name, file) in bot.icons {
                    if [.default, .iOSAnimated, .iOSSettingsStatic, .placeholder].contains(name) {
                        if self.iconDisposables[file.fileId] == nil, let peer = PeerReference(bot.peer) {
                            if case .placeholder = name {
                                let account = self.context.account
                                let path = TelegramEngine(account: account).resources.cachedRepresentationCompletePath(id: EngineMediaResource.Id(file.resource.id), representation: CachedPreparedSvgRepresentation())
                                if !FileManager.default.fileExists(atPath: path) {
                                    let accountFullSizeData = Signal<(Data?, Bool), NoError> { subscriber in
                                        let accountResource = TelegramEngine(account: account).resources.cachedRepresentation(resource: EngineMediaResource(file.resource), representation: CachedPreparedSvgRepresentation(), complete: false, fetch: true)

                                        let fetchedFullSize = TelegramEngine(account: account).resources.fetch(reference: .media(media: .attachBot(peer: peer, media: file), resource: file.resource), userLocation: .other, userContentType: MediaResourceUserContentType(file: file))
                                        let fetchedFullSizeDisposable = fetchedFullSize.start()
                                        let fullSizeDisposable = accountResource.start()

                                        return ActionDisposable {
                                            fetchedFullSizeDisposable.dispose()
                                            fullSizeDisposable.dispose()
                                        }
                                    }
                                    self.iconDisposables[file.fileId] = accountFullSizeData.start()
                                }
                            } else {
                                self.iconDisposables[file.fileId] = freeMediaFileInteractiveFetched(account: self.context.account, userLocation: .other, fileReference: .attachBot(peer: peer, media: file)).startStrict()
                            }
                        }
                    }
                }
            }
            let actualButtonSize = buttonView.update(
                transition: buttonTransition,
                component: AnyComponent(AttachButtonComponent(
                    context: self.context,
                    style: self.panelStyle == .glass ? .glass : .legacy,
                    type: type,
                    isFirstOrLast: i == 0 || i == buttons.count - 1,
                    isSelected: false,
                    isAnimating: i == self.selectedIndex,
                    strings: self.presentationData.strings,
                    theme: self.presentationData.theme,
                    action: { [weak self] in
                        let _ = self?.selectButton(at: i, type: type, buttonCount: buttons.count)
                    }, longPressAction: { [weak self] in
                        if let strongSelf = self, i == strongSelf.selectedIndex {
                            strongSelf.longPressed(type)
                        }
                    })
                ),
                environment: {},
                containerSize: CGSize(width: buttonWidth, height: self.buttonSize.height)
            )
            self.itemSizes[type.key] = actualButtonSize

            let _ = selectedButtonView.update(
                transition: buttonTransition,
                component: AnyComponent(AttachButtonComponent(
                    context: self.context,
                    style: self.panelStyle == .glass ? .glass : .legacy,
                    type: type,
                    isFirstOrLast: i == 0 || i == buttons.count - 1,
                    isSelected: true,
                    isAnimating: i == self.selectedIndex,
                    strings: self.presentationData.strings,
                    theme: self.presentationData.theme,
                    action: {
                    },
                    longPressAction: {
                    })
                ),
                environment: {},
                containerSize: CGSize(width: buttonWidth, height: self.buttonSize.height)
            )

            if i == self.selectedIndex {
                selectionFrame = CGRect(origin: CGPoint(x: buttonFrame.midX - actualButtonSize.width * 0.5, y: buttonFrame.minY), size: actualButtonSize)
            }
            buttonTransition.setFrame(view: buttonView, frame: buttonFrame)
            buttonTransition.setFrame(view: selectedButtonView, frame: buttonFrame)
            var accessibilityTitle = ""
            switch type {
            case .gallery:
                accessibilityTitle = self.presentationData.strings.Attachment_Gallery
            case .file:
                accessibilityTitle = self.presentationData.strings.Attachment_File
            case .money:
                accessibilityTitle = self.presentationData.strings.Attachment_Money
            case .location:
                accessibilityTitle = self.presentationData.strings.Attachment_Location
            case .todo:
                accessibilityTitle = self.presentationData.strings.Attachment_Todo
            case .contact:
                accessibilityTitle = self.presentationData.strings.Attachment_Contact
            case .poll:
                accessibilityTitle = self.presentationData.strings.Attachment_Poll
            case .gift:
                accessibilityTitle = self.presentationData.strings.Attachment_Gift
            case .sticker:
                accessibilityTitle = self.presentationData.strings.Attachment_Sticker
            case .emoji:
                accessibilityTitle = "Emoji"
            case .audio:
                accessibilityTitle = self.presentationData.strings.Attachment_Audio
            case .link:
                accessibilityTitle = self.presentationData.strings.Attachment_Link
            case let .app(bot):
                accessibilityTitle = bot.shortName
            case .standalone:
                accessibilityTitle = ""
            case .quickReply:
                accessibilityTitle = self.presentationData.strings.Attachment_Reply
            case .richText:
                accessibilityTitle = self.presentationData.strings.Attachment_Article
            }
            let tabElement: AttachmentPanelTabAccessibilityElement
            if let current = self.tabAccessibilityElements[type.key] {
                tabElement = current
            } else {
                tabElement = AttachmentPanelTabAccessibilityElement(accessibilityContainer: self.scrollNode.view)
                self.tabAccessibilityElements[type.key] = tabElement
            }
            tabElement.accessibilityLabel = accessibilityTitle
            tabElement.accessibilityTraits = i == self.selectedIndex ? [.button, .selected] : .button
            tabElement.activate = { [weak self] in
                return self?.selectButton(at: i, type: type, buttonCount: buttons.count) ?? false
            }
            tabAccessibilityElements.append(tabElement)
        }
        var removeIds: [AnyHashable] = []
        for (id, itemView) in self.itemViews {
            if !validIds.contains(id) {
                removeIds.append(id)
                itemView.removeFromSuperview()
            }
        }
        for id in removeIds {
            self.itemViews.removeValue(forKey: id)
            self.tabAccessibilityElements.removeValue(forKey: id)
        }
        // In the scroll view's content space (the drawn row follows its offset through a sublayer transform).
        for i in 0 ..< min(buttons.count, tabAccessibilityElements.count) {
            if let buttonView = self.itemViews[buttons[i].key] {
                tabAccessibilityElements[i].accessibilityFrameInContainerSpace = buttonView.convert(buttonView.bounds, to: self.scrollNode.view)
            }
        }
        self.scrollNode.tabAccessibilityElements = self.hideButtons ? [] : tabAccessibilityElements

        selectionFrame = selectionFrame.insetBy(dx: 1.0, dy: 4.0)
        self.selectionNode.cornerRadius = selectionFrame.height * 0.5
        transition.setFrame(view: self.selectionNode.view, frame: selectionFrame)

        if case .legacy = self.panelStyle {
            mostRightX += layout.safeInsets.right + 3.0
        }

        let contentSize = CGSize(width: mostRightX, height: self.buttonSize.height)
        if self.scrollNode.view.bounds.width > 0.0 {
            if contentSize != self.scrollNode.view.contentSize {
                self.scrollNode.view.contentSize = contentSize
            }
            self.scrollNode.view.isScrollEnabled = contentSize.width - self.scrollNode.view.bounds.width > 1.0
            self.liquidLensView?.clipsToBounds = self.scrollNode.view.isScrollEnabled
        }

        if !self.hideButtons && self.itemsContainer.isHidden {
            Queue.mainQueue().after(0.3, {
                self.itemsContainer.isHidden = false
                self.selectedItemsContainer.isHidden = false
            })
        } else {
            self.itemsContainer.isHidden = self.hideButtons
            self.selectedItemsContainer.isHidden = self.hideButtons
        }
    }

    private func loadTextNodeIfNeeded() {
        if let _ = self.textInputPanelNode {
        } else {
            let textInputPanelNode = AttachmentTextInputPanelNode(context: self.context, presentationInterfaceState: self.presentationInterfaceState, glass: self.panelStyle == .glass, isAttachment: true, isScheduledMessages: self.isScheduledMessages, customEmojiAvailable: self.customEmojiAvailable, presentController: { [weak self] c in
                if let strongSelf = self {
                    strongSelf.present(c)
                }
            }, presentInGlobalOverlay: { [weak self] c in
                self?.presentInGlobalOverlay(c)
            }, getNavigationController: { [weak self] in
                return self?.getNavigationController()
            }, inputPanelBottomSpacing: self.panelStyle == .glass ? glassTextPanelInset : nil)
            if let data = self.context.currentAppConfiguration.with({ $0 }).data, let value = data["ios_disable_ai_chat"] as? Double, value == 1.0 {
            } else if let peerId = self.presentationInterfaceState.chatLocation.peerId, peerId.namespace != Namespaces.Peer.SecretChat {
                textInputPanelNode.isAIEnabled = true
            }
            textInputPanelNode.interfaceInteraction = self.interfaceInteraction
            textInputPanelNode.sendMessage = { [weak self] mode, messageEffect in
                if let strongSelf = self {
                    strongSelf.sendMessagePressed(mode, messageEffect)
                }
            }
            textInputPanelNode.invokeAICompose = { [weak self] in
                if let strongSelf = self {
                    strongSelf.invokeAICompose()
                }
            }
            textInputPanelNode.focusUpdated = { [weak self] focus in
                if let strongSelf = self {
                    if focus {
                        strongSelf.beganTextEditing()
                    }
                    if strongSelf.panelStyle == .glass && strongSelf.isSelecting {
                        strongSelf.requestLayout()
                    }
                }
            }
            textInputPanelNode.updateHeight = { [weak self] _ in
                if let strongSelf = self {
                    strongSelf.requestLayout()
                }
            }
            self.addSubnode(textInputPanelNode)
            self.textInputPanelNode = textInputPanelNode
            attachmentPanelConfigureCaptionPanelView(textInputPanelNode.view)

            textInputPanelNode.alpha = self.isSelecting ? 1.0 : 0.0
            textInputPanelNode.isUserInteractionEnabled = self.isSelecting
        }
    }

    func updateLoadingProgress(_ progress: CGFloat?) {
        self.loadingProgress = progress
    }

    func updateMainButtonState(_ mainButtonState: AttachmentMainButtonState?) {
        var currentButtonState = self.mainButtonState
        if mainButtonState == nil {
            currentButtonState = AttachmentMainButtonState(text: currentButtonState.text, font: currentButtonState.font, background: currentButtonState.background, textColor: currentButtonState.textColor, isVisible: false, progress: .none, isEnabled: currentButtonState.isEnabled, hasShimmer: currentButtonState.hasShimmer)
        }
        self.mainButtonState = mainButtonState ?? currentButtonState
    }

    func updateSecondaryButtonState(_ secondaryButtonState: AttachmentMainButtonState?) {
        var currentButtonState = self.secondaryButtonState
        if secondaryButtonState == nil {
            currentButtonState = AttachmentMainButtonState(text: currentButtonState.text, font: currentButtonState.font, background: currentButtonState.background, textColor: currentButtonState.textColor, isVisible: false, progress: .none, isEnabled: currentButtonState.isEnabled, hasShimmer: currentButtonState.hasShimmer)
        }
        self.secondaryButtonState = secondaryButtonState ?? currentButtonState
    }

    func updateCustomBottomPanelBackgroundColor(_ color: UIColor?) {
        self.customBottomPanelBackgroundColor = color
        self.backgroundNode.updateColor(color: self.customBottomPanelBackgroundColor ?? presentationData.theme.rootController.tabBar.backgroundColor, transition: .animated(duration: 0.2, curve: .linear))
    }

    let animatingTransitionPromise = ValuePromise<Bool>(false)
    private(set) var animatingTransition = false {
        didSet {
            self.animatingTransitionPromise.set(self.animatingTransition)
        }
    }

    func animateTransitionIn(inputTransition: AttachmentController.InputPanelTransition, transition: ContainedViewLayoutTransition) {
        guard !self.animatingTransition, let inputNodeSnapshotView = inputTransition.inputNode.view.snapshotView(afterScreenUpdates: false) else {
            return
        }
        guard let menuIconSnapshotView = inputTransition.menuIconNode.view.snapshotView(afterScreenUpdates: false), let menuTextSnapshotView = inputTransition.menuTextNode.view.snapshotView(afterScreenUpdates: false) else {
            return
        }
        self.animatingTransition = true

        let targetButtonColor = self.mainButtonNode.backgroundColor
        self.mainButtonNode.backgroundColor = inputTransition.menuButtonBackgroundView.backgroundColor
        transition.updateBackgroundColor(node: self.mainButtonNode, color: targetButtonColor ?? .clear)

        transition.animateFrame(layer: self.mainButtonNode.layer, from: inputTransition.menuButtonNode.frame)
        transition.animatePosition(node: self.mainButtonNode.textNode, from: CGPoint(x: inputTransition.menuButtonNode.frame.width / 2.0, y: inputTransition.menuButtonNode.frame.height / 2.0))

        let targetButtonCornerRadius = self.mainButtonNode.cornerRadius
        self.mainButtonNode.cornerRadius = inputTransition.menuButtonNode.cornerRadius
        transition.updateCornerRadius(node: self.mainButtonNode, cornerRadius: targetButtonCornerRadius)
        self.mainButtonNode.subnodeTransform = CATransform3DMakeScale(0.2, 0.2, 1.0)
        transition.updateSublayerTransformScale(node: self.mainButtonNode, scale: 1.0)
        self.mainButtonNode.textNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)

        let menuContentDelta = (self.mainButtonNode.frame.width - inputTransition.menuButtonNode.frame.width) / 2.0
        menuIconSnapshotView.frame = inputTransition.menuIconNode.frame.offsetBy(dx: inputTransition.menuButtonNode.frame.minX, dy: inputTransition.menuButtonNode.frame.minY)
        self.view.addSubview(menuIconSnapshotView)
        menuIconSnapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak menuIconSnapshotView] _ in
            menuIconSnapshotView?.removeFromSuperview()
        })
        transition.updatePosition(layer: menuIconSnapshotView.layer, position: CGPoint(x: menuIconSnapshotView.center.x + menuContentDelta, y: self.mainButtonNode.position.y))

        menuTextSnapshotView.frame = inputTransition.menuTextNode.frame.offsetBy(dx: inputTransition.menuButtonNode.frame.minX + 19.0, dy: inputTransition.menuButtonNode.frame.minY)
        self.view.addSubview(menuTextSnapshotView)
        menuTextSnapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak menuTextSnapshotView] _ in
            menuTextSnapshotView?.removeFromSuperview()
        })
        transition.updatePosition(layer: menuTextSnapshotView.layer, position: CGPoint(x: menuTextSnapshotView.center.x + menuContentDelta, y: self.mainButtonNode.position.y))

        inputNodeSnapshotView.clipsToBounds = true
        inputNodeSnapshotView.contentMode = .right
        inputNodeSnapshotView.frame = CGRect(x: inputTransition.menuButtonNode.frame.maxX, y: 0.0, width: inputNodeSnapshotView.frame.width - inputTransition.menuButtonNode.frame.maxX, height: inputNodeSnapshotView.frame.height)
        self.view.addSubview(inputNodeSnapshotView)

        let targetInputPosition = CGPoint(x: inputNodeSnapshotView.center.x + inputNodeSnapshotView.frame.width, y: self.mainButtonNode.position.y)
        transition.updatePosition(layer: inputNodeSnapshotView.layer, position: targetInputPosition, completion: { [weak inputNodeSnapshotView, weak self] _ in
            inputNodeSnapshotView?.removeFromSuperview()
            self?.animatingTransition = false
        })
    }

    private var dismissed = false
    func animateTransitionOut(inputTransition: AttachmentController.InputPanelTransition, dismissed: Bool, transition: ContainedViewLayoutTransition) {
        guard !self.animatingTransition, let inputNodeSnapshotView = inputTransition.inputNode.view.snapshotView(afterScreenUpdates: false) else {
            return
        }
        if dismissed {
            inputTransition.prepareForDismiss()
        }

        self.animatingTransition = true
        self.dismissed = dismissed

        let action = { [self, inputNodeSnapshotView] in
            guard let menuIconSnapshotView = inputTransition.menuIconNode.view.snapshotView(afterScreenUpdates: false), let menuTextSnapshotView = inputTransition.menuTextNode.view.snapshotView(afterScreenUpdates: false) else {
                return
            }

            let sourceButtonColor = self.mainButtonNode.backgroundColor
            transition.updateBackgroundColor(node: self.mainButtonNode, color: inputTransition.menuButtonBackgroundView.backgroundColor ?? .clear)

            let sourceButtonFrame = self.mainButtonNode.frame
            transition.updateFrame(node: self.mainButtonNode, frame: inputTransition.menuButtonNode.frame)
            let sourceButtonTextPosition = self.mainButtonNode.textNode.position
            transition.updatePosition(node: self.mainButtonNode.textNode, position: CGPoint(x: inputTransition.menuButtonNode.frame.width / 2.0, y: inputTransition.menuButtonNode.frame.height / 2.0))

            let sourceButtonCornerRadius = self.mainButtonNode.cornerRadius
            transition.updateCornerRadius(node: self.mainButtonNode, cornerRadius: inputTransition.menuButtonNode.cornerRadius)
            transition.updateSublayerTransformScale(node: self.mainButtonNode, scale: 0.2)
            self.mainButtonNode.textNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false)

            let menuContentDelta = (sourceButtonFrame.width - inputTransition.menuButtonNode.frame.width) / 2.0
            var menuIconSnapshotViewFrame = inputTransition.menuIconNode.frame.offsetBy(dx: inputTransition.menuButtonNode.frame.minX + menuContentDelta, dy: inputTransition.menuButtonNode.frame.minY)
            menuIconSnapshotViewFrame.origin.y = self.mainButtonNode.position.y - menuIconSnapshotViewFrame.height / 2.0
            menuIconSnapshotView.frame = menuIconSnapshotViewFrame
            self.view.addSubview(menuIconSnapshotView)
            menuIconSnapshotView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            transition.updatePosition(layer: menuIconSnapshotView.layer, position: CGPoint(x: menuIconSnapshotView.center.x - menuContentDelta, y: inputTransition.menuButtonNode.position.y))

            var menuTextSnapshotViewFrame = inputTransition.menuTextNode.frame.offsetBy(dx: inputTransition.menuButtonNode.frame.minX + 19.0 + menuContentDelta, dy: inputTransition.menuButtonNode.frame.minY)
            menuTextSnapshotViewFrame.origin.y = self.mainButtonNode.position.y - menuTextSnapshotViewFrame.height / 2.0
            menuTextSnapshotView.frame = menuTextSnapshotViewFrame
            self.view.addSubview(menuTextSnapshotView)
            menuTextSnapshotView.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
            transition.updatePosition(layer: menuTextSnapshotView.layer, position: CGPoint(x: menuTextSnapshotView.center.x - menuContentDelta, y: inputTransition.menuButtonNode.position.y))

            inputNodeSnapshotView.clipsToBounds = true
            inputNodeSnapshotView.contentMode = .right
            let targetInputFrame = CGRect(x: inputTransition.menuButtonNode.frame.maxX, y: 0.0, width: inputNodeSnapshotView.frame.width - inputTransition.menuButtonNode.frame.maxX, height: inputNodeSnapshotView.frame.height)
            inputNodeSnapshotView.frame = targetInputFrame.offsetBy(dx: targetInputFrame.width, dy: self.mainButtonNode.position.y - inputNodeSnapshotView.frame.height / 2.0)
            self.view.addSubview(inputNodeSnapshotView)
            transition.updateFrame(layer: inputNodeSnapshotView.layer, frame: targetInputFrame, completion: { [weak inputNodeSnapshotView, weak menuIconSnapshotView, weak menuTextSnapshotView, weak self] _ in
                inputNodeSnapshotView?.removeFromSuperview()
                self?.animatingTransition = false

                if !dismissed {
                    menuIconSnapshotView?.removeFromSuperview()
                    menuTextSnapshotView?.removeFromSuperview()

                    self?.mainButtonNode.backgroundColor = sourceButtonColor
                    self?.mainButtonNode.frame = sourceButtonFrame
                    self?.mainButtonNode.textNode.position = sourceButtonTextPosition
                    self?.mainButtonNode.textNode.layer.removeAllAnimations()
                    self?.mainButtonNode.cornerRadius = sourceButtonCornerRadius
                }
            })
        }

        if dismissed {
            Queue.mainQueue().after(0.01, action)
        } else {
            action()
        }
    }

    func update(layout: ContainerViewLayout, buttons: [AttachmentButtonType], isSelecting: Bool, selectionCount: Int, elevateProgress: Bool, hideButtons: Bool, transition: ContainedViewLayoutTransition) -> (height: CGFloat, bottomOffset: CGFloat) {
        self.validLayout = layout
        self.buttons = buttons
        self.elevateProgress = elevateProgress
        self.hideButtons = hideButtons

        if selectionCount != self.selectionCount {
            self.selectionCount = selectionCount
            self.updateChatPresentationInterfaceState(update: false, transition: .immediate, { state in
                var selectedMessages: [EngineMessage.Id] = []
                for i in 0 ..< selectionCount {
                    selectedMessages.append(EngineMessage.Id(peerId: EnginePeer.Id(0), namespace: Namespaces.Message.Local, id: Int32(i)))
                }
                return state.updatedInterfaceState { state in
                    return state.withUpdatedForwardMessageIds(selectedMessages)
                }
            })
        }

        let isButtonVisibleUpdated = self._isButtonVisible != self.mainButtonState.isVisible
        self._isButtonVisible = self.mainButtonState.isVisible

        let isSelectingUpdated = self.isSelecting != isSelecting
        self.isSelecting = isSelecting

        self.scrollNode.isUserInteractionEnabled = !isSelecting

        // A main button that keeps the tab row (AttachmentMainButtonState.keepsTabRow) is laid out above the
        // tabs rather than replacing them, so for the rest of the layout it does not count as a visible button.
        // Once the user selects something the tab row goes away anyway and the button follows the normal rules.
        let inlineMainButton = self.mainButtonState.isVisible && self.mainButtonState.keepsTabRow && !isSelecting
        let isAnyButtonVisible = (self.mainButtonState.isVisible && !inlineMainButton) || self.secondaryButtonState.isVisible
        let isNarrowButton = isAnyButtonVisible && self.mainButtonState.font == .regular

        let isTwoVerticalButtons = self.mainButtonState.isVisible && self.secondaryButtonState.isVisible && [.top, .bottom].contains(self.secondaryButtonState.position)
        let isTwoHorizontalButtons = self.mainButtonState.isVisible && self.secondaryButtonState.isVisible && [.left, .right].contains(self.secondaryButtonState.position)

        var insets = layout.insets(options: [])
        if let inputHeight = layout.inputHeight, inputHeight > 0.0 && (isSelecting || isAnyButtonVisible) {
            insets.bottom = inputHeight
        } else if layout.intrinsicInsets.bottom > 0.0 {
            insets.bottom = layout.intrinsicInsets.bottom
        }

        let bottomOffset: CGFloat
        if case .glass = self.panelStyle {
            if isAnyButtonVisible {
                bottomOffset = layout.metrics.isTablet ? 18.0 : 8.0
            } else {
                bottomOffset = 0.0
                // The caption includes its own bottom spacing, including above the emoji keyboard.
                insets.bottom = isSelecting ? max(0.0, layout.inputHeight ?? 0.0) : glassPanelInset
            }
        } else {
            bottomOffset = 0.0
        }

        let mediaAccessoryHeight: CGFloat
        if self.hasMediaAccessoryPanel {
            mediaAccessoryHeight = MediaNavigationAccessoryHeaderNode.minimizedHeight
        } else {
            mediaAccessoryHeight = 0.0
        }
        // The inline main button occupies the top of the panel; everything else (media accessory, tab pill,
        // lens) is pushed down by its height, the same way the media accessory pushes the tab pill down.
        let inlineButtonHeight: CGFloat = inlineMainButton ? (self.panelStyle == .glass ? 52.0 : 50.0) + 8.0 : 0.0
        let topAccessoryHeight: CGFloat = inlineButtonHeight + mediaAccessoryHeight

        if isSelecting {
            self.loadTextNodeIfNeeded()
        } else {
            self.textInputPanelNode?.ensureUnfocused()
        }

        let isTextInputFocused = isSelecting && self.textInputPanelNode?.isFocused == true
        let textPanelSideInset: CGFloat = self.panelStyle == .glass && !isTextInputFocused ? glassTextPanelInset : 16.0
        let textInputSideInset = textPanelSideInset - 16.0
        let defaultPanelSideInset: CGFloat = self.panelStyle == .glass ? glassPanelInset : 20.0
        // The caption panel and the main button span iPhone Duo's side strip; they keep clear only of a corner block at the bottom.
        let bottomInsets = layout.bottomEdgeSideInsets()
        let panelSideInset: CGFloat = (isSelecting ? textPanelSideInset : defaultPanelSideInset) + bottomInsets.left
        let panelRightInset: CGFloat = (isSelecting ? textPanelSideInset : defaultPanelSideInset) + bottomInsets.right
        var textPanelHeight: CGFloat = 0.0
        var visualTextPanelHeight: CGFloat = 0.0
        var textPanelWidth: CGFloat = 0.0
        if let textInputPanelNode = self.textInputPanelNode {
            textInputPanelNode.isUserInteractionEnabled = isSelecting
            if self.panelStyle == .glass {
                textInputPanelNode.inputPanelBottomSpacing = isTextInputFocused ? 8.0 : glassTextPanelInset
            }

            var panelTransition = transition
            if textInputPanelNode.frame.width.isZero {
                panelTransition = .immediate
            }
            let panelHeight = textInputPanelNode.updateLayout(width: layout.size.width, leftInset: insets.left + bottomInsets.left + textInputSideInset, rightInset: insets.right + bottomInsets.right + textInputSideInset, bottomInset: layout.safeInsets.bottom, keyboardHeight: layout.inputHeight ?? 0.0, additionalSideInsets: UIEdgeInsets(), textFieldMaxHeight: layout.size.height / 2.0, availableHeight: layout.size.height, isSecondary: false, transition: panelTransition, interfaceState: self.presentationInterfaceState, metrics: layout.metrics, isMediaInputExpanded: false)
            let panelFrame = CGRect(x: 0.0, y: topAccessoryHeight, width: layout.size.width, height: panelHeight)
            if textInputPanelNode.frame.width.isZero {
                textInputPanelNode.frame = panelFrame
            }
            transition.updateFrame(node: textInputPanelNode, frame: panelFrame)
            if panelFrame.height > 0.0 {
                textPanelHeight = panelFrame.height
                visualTextPanelHeight = max(0.0, textPanelHeight - textInputPanelNode.additionalInputHeight)
            } else {
                textPanelHeight = self.panelStyle == .glass ? 40.0 + textInputPanelNode.inputPanelBottomSpacing : 45.0
                visualTextPanelHeight = textPanelHeight
            }
            textPanelWidth = layout.size.width - panelSideInset - panelRightInset
        }

        let tabBarFrame = glassTabBarFrame(layout: layout, buttonCount: buttons.count)
        if case .glass = self.panelStyle {
            let scrollFrame = CGRect(origin: CGPoint(x: tabBarFrame.minX + 3.0, y: topAccessoryHeight + (isSelecting ? -11.0 : 0.0)), size: CGSize(width: tabBarFrame.width - 3.0 * 2.0, height: self.buttonSize.height))
            transition.updatePosition(node: self.scrollNode, position: scrollFrame.center)
            transition.updateBounds(node: self.scrollNode, bounds: CGRect(origin: CGPoint(x: self.scrollNode.view.contentOffset.x, y: 0.0), size: scrollFrame.size))
        }
        self.updateViews(transition: .immediate)

        let glassPanelHeight: CGFloat = 62.0
        let shouldCollapseTabRow = buttons.count == 1 || hideButtons
        var bounds = CGRect(origin: CGPoint(), size: CGSize(width: layout.size.width, height: topAccessoryHeight + self.buttonSize.height + insets.bottom))
        // With a single tab the button chips are removed entirely (see updateViews), so the button row is
        // dead space. Keep its layout height while an action button is visible, since the action button uses
        // that space even though the tab row itself remains hidden.
        if shouldCollapseTabRow && !isAnyButtonVisible {
            bounds.size.height -= self.buttonSize.height
        }
        var mediaAccessoryPanelFrame: CGRect?
        if case .glass = self.panelStyle {
            let backgroundView: GlassBackgroundView
            let liquidLensView: LiquidLensView
            if let currentBackground = self.backgroundView, let currentLens = self.liquidLensView {
                backgroundView = currentBackground
                liquidLensView = currentLens
            } else {
                backgroundView = GlassBackgroundView()
                self.backgroundView = backgroundView

                liquidLensView = LiquidLensView(kind: .noContainer)
                liquidLensView.clipsToBounds = true
                liquidLensView.layer.cornerRadius = 28.0

                self.containerNode.view.addSubview(backgroundView)
                self.containerNode.view.addSubview(liquidLensView)
                self.containerNode.view.addSubview(self.scrollNode.view)
                self.liquidLensView = liquidLensView

                liquidLensView.contentView.addSubview(self.itemsContainer)
                liquidLensView.selectedContentView.addSubview(self.selectedItemsContainer)

                self.itemsContainer.clipsToBounds = true
                self.itemsContainer.layer.cornerRadius = 28.0
                self.selectedItemsContainer.clipsToBounds = true
                self.selectedItemsContainer.layer.cornerRadius = 28.0

                let tabSelectionRecognizer = TabSelectionRecognizer(target: self, action: #selector(self.onTabSelectionGesture(_:)))
                tabSelectionRecognizer.delegate = self.wrappedGestureRecognizerDelegate
                self.tabSelectionRecognizer = tabSelectionRecognizer
                self.scrollNode.view.addGestureRecognizer(tabSelectionRecognizer)
            }

            let basePanelHeight = isSelecting ? max(0.0, visualTextPanelHeight - (self.textInputPanelNode?.inputPanelBottomSpacing ?? glassTextPanelInset)) : glassPanelHeight
            var panelSize = CGSize(width: isSelecting ? textPanelWidth : tabBarFrame.width, height: basePanelHeight + mediaAccessoryHeight)
            if !isSelecting && shouldCollapseTabRow {
                // Collapse the empty button row to the accessory height (zero when there's no accessory panel),
                // so a single-tab picker doesn't render an empty glass bar.
                panelSize.height = mediaAccessoryHeight
            }

            let cornerRadius: CGFloat
            if isSelecting {
                cornerRadius = min(20.0, basePanelHeight * 0.5)
            } else if self.hasMediaAccessoryPanel {
                cornerRadius = 18.5
            } else {
                cornerRadius = glassPanelHeight * 0.5
            }
            let backgroundOriginX: CGFloat = isSelecting ? panelSideInset : tabBarFrame.minX

            backgroundView.update(size: panelSize, cornerRadius: cornerRadius, isDark: self.presentationData.theme.overallDarkAppearance, tintColor: .init(kind: .panel), isInteractive: true, transition: ComponentTransition(transition))

            let lensPanelSize = CGSize(width: tabBarFrame.width, height: glassPanelHeight)
            self.lensParams = (lensPanelSize, cornerRadius)
            self.updateLiquidLens(transition: ComponentTransition(transition))

            transition.updatePosition(layer: liquidLensView.layer, position: CGPoint(x: backgroundOriginX + panelSize.width * 0.5, y: topAccessoryHeight + lensPanelSize.height * 0.5))
            transition.updateBounds(layer: liquidLensView.layer, bounds: CGRect(origin: .zero, size: CGSize(width: lensPanelSize.width - 3.0 * 2.0, height: lensPanelSize.height - 3.0 * 2.0)))

            transition.updatePosition(layer: backgroundView.layer, position: CGPoint(x: backgroundOriginX + panelSize.width * 0.5, y: inlineButtonHeight + panelSize.height * 0.5))
            transition.updateBounds(layer: backgroundView.layer, bounds: CGRect(origin: .zero, size: panelSize))

            let itemsContainerFrame = CGRect(origin: .zero, size: CGSize(width: lensPanelSize.width - 3.0 * 2.0, height: lensPanelSize.height - 3.0 * 2.0))
            transition.updateBounds(layer: self.itemsContainer.layer, bounds: CGRect(origin: .zero, size: itemsContainerFrame.size))
            transition.updateBounds(layer: self.selectedItemsContainer.layer, bounds: CGRect(origin: .zero, size: itemsContainerFrame.size))
            transition.updatePosition(layer: self.itemsContainer.layer, position: itemsContainerFrame.center)
            transition.updatePosition(layer: self.selectedItemsContainer.layer, position: itemsContainerFrame.center)

            if mediaAccessoryHeight > 0.0 {
                mediaAccessoryPanelFrame = CGRect(origin: CGPoint(x: backgroundOriginX, y: inlineButtonHeight), size: CGSize(width: panelSize.width, height: mediaAccessoryHeight))
            }
        }
        self.updateMediaAccessoryPanel(frame: mediaAccessoryPanelFrame, transition: transition)

        var containerTransition: ContainedViewLayoutTransition
        var containerFrame: CGRect

        let buttonSideInset: CGFloat
        let buttonSpacing: CGFloat = 16.0
        let buttonHeight: CGFloat
        switch self.panelStyle {
        case .glass:
            buttonHeight = 52.0
            buttonSideInset = 25.0
        case .legacy:
            buttonHeight = 50.0
            buttonSideInset = 16.0
        }

        if self.mainButtonState.hidesPanelBackground {
            self.backgroundView?.isHidden = true
        }

        let effectiveBottomInset: CGFloat
        if let textInputPanelNode = self.textInputPanelNode, textInputPanelNode.additionalInputHeight > 0.0 {
            effectiveBottomInset = 0.0
        } else {
            effectiveBottomInset = insets.bottom
        }

        if isAnyButtonVisible {
            var height: CGFloat
            if layout.intrinsicInsets.bottom > 0.0 && (layout.inputHeight ?? 0.0).isZero {
                height = bounds.height
                if case .regular = layout.metrics.widthClass {
                    if self.isStandalone {
                        height -= 3.0
                    } else {
                        height += 6.0
                    }
                }
            } else {
                height = bounds.height + 8.0
            }
            if isTwoVerticalButtons && self.secondaryButtonState.smallSpacing {

            } else if !isNarrowButton {
                if case .glass = self.panelStyle {
                } else {
                    height += 9.0
                }
            }
            if isTwoVerticalButtons {
                height += buttonHeight + buttonSpacing
            }
            containerFrame = CGRect(origin: CGPoint(), size: CGSize(width: bounds.width, height: height))
        } else if isSelecting {
            containerFrame = CGRect(origin: CGPoint(), size: CGSize(width: bounds.width, height: textPanelHeight + effectiveBottomInset + topAccessoryHeight))
        } else {
            containerFrame = bounds
        }
        let containerBounds = CGRect(origin: CGPoint(), size: containerFrame.size)
        if isSelectingUpdated || isButtonVisibleUpdated {
            if case .glass = self.panelStyle {
                containerTransition = transition
            } else {
                containerTransition = .animated(duration: 0.25, curve: .easeInOut)
            }
        } else {
            containerTransition = transition
        }
        let alphaTransition = ContainedViewLayoutTransition.animated(duration: isSelecting ? 0.1 : 0.25, curve: .easeInOut)
        alphaTransition.updateAlpha(node: self.scrollNode, alpha: isSelecting || isAnyButtonVisible ? 0.0 : 1.0)
        containerTransition.updateTransformScale(node: self.scrollNode, scale: isSelecting || isAnyButtonVisible ? 0.85 : 1.0)

        if let liquidLensView = self.liquidLensView {
            alphaTransition.updateAlpha(layer: liquidLensView.layer, alpha: isSelecting || isAnyButtonVisible ? 0.0 : 1.0)
            containerTransition.updateTransformScale(layer: liquidLensView.layer, scale: isSelecting || isAnyButtonVisible ? 0.85 : 1.0)
        }

        if isSelectingUpdated {
            if isSelecting {
                self.loadTextNodeIfNeeded()
                if let textInputPanelNode = self.textInputPanelNode {
                    textInputPanelNode.isUserInteractionEnabled = true
                    if case .glass = self.panelStyle {
                        var textInputPanelHeight = visualTextPanelHeight
                        if textInputPanelNode.frame.height < 1.0 {
                            textInputPanelHeight = 40.0 + textInputPanelNode.inputPanelBottomSpacing
                        }
                        let heightDelta = glassPanelHeight - textInputPanelHeight

                        let alphaTransition = ContainedViewLayoutTransition.animated(duration: 0.25, curve: .easeInOut)
                        alphaTransition.updateAlpha(node: textInputPanelNode, alpha: 1.0)

                        let componentTransition = ComponentTransition.easeInOut(duration: 0.25)
                        if let liquidLensView = self.liquidLensView {
                            componentTransition.animateBlur(layer: liquidLensView.layer, fromRadius: 0.0, toRadius: 10.0)
                            transition.animatePositionAdditive(layer: liquidLensView.layer, offset: .zero, to: CGPoint(x: -27.0, y: 0.0))
                        }

                        let blurTransition = ComponentTransition.easeInOut(duration: 0.18)
                        transition.animateTransformScale(node: textInputPanelNode.opaqueActionButtons, from: 0.01)
                        blurTransition.animateBlur(layer: textInputPanelNode.opaqueActionButtons.layer, fromRadius: 4.0, toRadius: 0.0)
                        textInputPanelNode.opaqueActionButtons.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                        transition.animatePosition(node: textInputPanelNode.opaqueActionButtons, from: CGPoint(x: textInputPanelNode.opaqueActionButtons.position.x, y: textInputPanelNode.opaqueActionButtons.position.y + heightDelta))

                        blurTransition.animateBlur(layer: textInputPanelNode.inputModeView.layer, fromRadius: 4.0, toRadius: 0.0)
                        componentTransition.animateAlpha(view: textInputPanelNode.inputModeView, from: 0.0, to: 1.0)

                        transition.animatePositionAdditive(layer: textInputPanelNode.textPlaceholderNode.layer, offset: CGPoint(x: 6.0, y: heightDelta))
                        transition.animatePositionAdditive(layer: textInputPanelNode.inputModeView.layer, offset: CGPoint(x: 64.0, y: heightDelta))

                        textInputPanelNode.animateIn(transition: transition)
                    } else {
                        textInputPanelNode.alpha = 1.0
                        textInputPanelNode.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                        textInputPanelNode.layer.animatePosition(from: CGPoint(x: 0.0, y: 44.0), to: CGPoint(), duration: 0.25, additive: true)
                    }
                }
            } else {
                if let textInputPanelNode = self.textInputPanelNode {
                    textInputPanelNode.isUserInteractionEnabled = false
                    if case .glass = self.panelStyle {
                        var textInputPanelHeight = visualTextPanelHeight
                        if textInputPanelNode.frame.height < 1.0 {
                            textInputPanelHeight = 40.0 + textInputPanelNode.inputPanelBottomSpacing
                        }
                        let heightDelta = glassPanelHeight - textInputPanelHeight

                        let alphaTransition = ContainedViewLayoutTransition.animated(duration: 0.25, curve: .easeInOut)
                        alphaTransition.updateAlpha(node: textInputPanelNode, alpha: 0.0)

                        let componentTransition = ComponentTransition.easeInOut(duration: 0.25)
                        if let liquidLensView = self.liquidLensView {
                            componentTransition.animateBlur(layer: liquidLensView.layer, fromRadius: 10.0, toRadius: 0.0)
                            transition.animatePositionAdditive(layer: liquidLensView.layer, offset: CGPoint(x: -27.0, y: 0.0))
                        }

                        let blurTransition = ComponentTransition.easeInOut(duration: 0.18)
                        transition.animateTransformScale(layer: textInputPanelNode.opaqueActionButtons.layer, from: CGPoint(x: 1.0, y: 1.0), to: CGPoint(x: 0.01, y: 0.01))
                        blurTransition.animateBlur(layer: textInputPanelNode.opaqueActionButtons.layer, fromRadius: 0.0, toRadius: 4.0)
                        textInputPanelNode.opaqueActionButtons.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2)
                        transition.animatePosition(node: textInputPanelNode.opaqueActionButtons, to: CGPoint(x: textInputPanelNode.opaqueActionButtons.position.x, y: textInputPanelNode.opaqueActionButtons.position.y + heightDelta))

                        blurTransition.animateBlur(layer: textInputPanelNode.inputModeView.layer, fromRadius: 0.0, toRadius: 4.0)
                        componentTransition.animateAlpha(view: textInputPanelNode.inputModeView, from: 1.0, to: 0.0)

                        transition.animatePositionAdditive(layer: textInputPanelNode.textPlaceholderNode.layer, offset: .zero, to: CGPoint(x: 6.0, y: heightDelta))
                        transition.animatePositionAdditive(layer: textInputPanelNode.inputModeView.layer, offset: .zero, to: CGPoint(x: 64.0, y: heightDelta))
                    } else {
                        textInputPanelNode.alpha = 0.0
                        textInputPanelNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25)
                        textInputPanelNode.layer.animatePosition(from: CGPoint(), to: CGPoint(x: 0.0, y: 44.0), duration: 0.25, additive: true)
                    }
                }
            }
        }

        if self.containerNode.frame.size.width.isZero {
            containerTransition = .immediate
        }

        containerTransition.updateFrame(node: self.containerNode, frame: containerFrame)
        containerTransition.updateFrame(node: self.backgroundNode, frame: containerBounds)
        self.backgroundNode.update(size: containerBounds.size, transition: transition)
        containerTransition.updateFrame(node: self.separatorNode, frame: CGRect(origin: CGPoint(), size: CGSize(width: bounds.width, height: UIScreenPixel)))

        if let progress = self.loadingProgress {
            let loadingProgressNode: LoadingProgressNode
            if let current = self.progressNode {
                loadingProgressNode = current
            } else {
                loadingProgressNode = LoadingProgressNode(color: self.presentationData.theme.rootController.tabBar.selectedIconColor)
                self.addSubnode(loadingProgressNode)
                self.progressNode = loadingProgressNode
            }
            let loadingProgressHeight: CGFloat = 2.0
            let loadingProgressY: CGFloat = elevateProgress ? -loadingProgressHeight : -loadingProgressHeight / 2.0
            transition.updateFrame(node: loadingProgressNode, frame: CGRect(origin: CGPoint(x: 0.0, y: loadingProgressY), size: CGSize(width: layout.size.width, height: loadingProgressHeight)))

            loadingProgressNode.updateProgress(progress, animated: true)
        } else if let progressNode = self.progressNode {
            self.progressNode = nil
            progressNode.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak progressNode] _ in
                progressNode?.removeFromSupernode()
            })
        }

        var buttonSize = CGSize(width: layout.size.width - buttonSideInset * 2.0 - bottomInsets.left - bottomInsets.right, height: buttonHeight)
        if isTwoHorizontalButtons {
            buttonSize = CGSize(width: (buttonSize.width - buttonSideInset) / 2.0, height: buttonSize.height)
        }
        let buttonTopInset: CGFloat
        switch self.panelStyle {
        case .glass:
            buttonTopInset = 5.0
        case .legacy:
            buttonTopInset = isNarrowButton ? 2.0 : 8.0
        }

        if !self.animatingTransition {
            let buttonOriginX = bottomInsets.left + buttonSideInset
            let buttonOriginY: CGFloat
            if inlineMainButton {
                buttonOriginY = 0.0
            } else if isAnyButtonVisible || self.fromMenu {
                buttonOriginY = topAccessoryHeight + buttonTopInset
            } else {
                buttonOriginY = containerFrame.height
            }
            var mainButtonFrame: CGRect?
            var secondaryButtonFrame: CGRect?
            if self.secondaryButtonState.isVisible && self.mainButtonState.isVisible, let position = self.secondaryButtonState.position {
                switch position {
                case .top:
                    secondaryButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY), size: buttonSize)
                    mainButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY + buttonSpacing + buttonSize.height), size: buttonSize)
                case .bottom:
                    mainButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY), size: buttonSize)
                    let effectiveButtonSpacing = self.secondaryButtonState.smallSpacing ? 8.0 : buttonSpacing
                    secondaryButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY + effectiveButtonSpacing + buttonSize.height), size: buttonSize)
                case .left:
                    secondaryButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY), size: buttonSize)
                    mainButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX + buttonSize.width + buttonSideInset, y: buttonOriginY), size: buttonSize)
                case .right:
                    mainButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY), size: buttonSize)
                    secondaryButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX + buttonSize.width + buttonSideInset, y: buttonOriginY), size: buttonSize)
                }
            } else {
                if self.mainButtonState.isVisible {
                    mainButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY), size: buttonSize)
                }
                if self.secondaryButtonState.isVisible {
                    secondaryButtonFrame = CGRect(origin: CGPoint(x: buttonOriginX, y: buttonOriginY), size: buttonSize)
                }
            }

            if let mainButtonFrame {
                if !self.dismissed {
                    self.mainButtonNode.updateLayout(size: buttonSize, context: self.context, style: self.panelStyle, isDark: self.presentationData.theme.overallDarkAppearance, state: self.mainButtonState, animateBackground: self.mainButtonState.background.colorValue == self.backgroundNode.color && transition.isAnimated, transition: transition)
                }
                if self.mainButtonNode.frame.width.isZero {
                    self.mainButtonNode.frame = mainButtonFrame
                } else {
                    transition.updateFrame(node: self.mainButtonNode, frame: mainButtonFrame)
                }
                transition.updateAlpha(node: self.mainButtonNode, alpha: 1.0)
            } else {
                transition.updateAlpha(node: self.mainButtonNode, alpha: 0.0)
            }
            if let secondaryButtonFrame {
                if !self.dismissed {
                    self.secondaryButtonNode.updateLayout(size: buttonSize, context: self.context, style: self.panelStyle, isDark: self.presentationData.theme.overallDarkAppearance, state: self.secondaryButtonState, animateBackground: self.secondaryButtonState.background.colorValue == self.backgroundNode.color && transition.isAnimated, transition: transition)
                }
                if self.secondaryButtonNode.frame.width.isZero {
                    self.secondaryButtonNode.frame = secondaryButtonFrame
                } else {
                    transition.updateFrame(node: self.secondaryButtonNode, frame: secondaryButtonFrame)
                }
                transition.updateAlpha(node: self.secondaryButtonNode, alpha: 1.0)
            } else {
                transition.updateAlpha(node: self.secondaryButtonNode, alpha: 0.0)
            }
        }

        return (containerFrame.height, bottomOffset)
    }

    func updateItemContainers(contentOffset: CGFloat, transition: ComponentTransition) {
        let transform = CATransform3DMakeTranslation(-contentOffset, 0.0, 0.0)
        transition.setSublayerTransform(view: self.itemsContainer, transform: transform)
        transition.setSublayerTransform(view: self.selectedItemsContainer, transform: transform)
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        if self.selectionGestureState != nil {
            self.selectionGestureState = nil
            self.requestLayout(transition: .animated(duration: 0.4, curve: .spring))
        }
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        self.updateItemContainers(contentOffset: scrollView.contentOffset.x, transition: .immediate)
        self.updateViews(transition: .immediate)
        self.updateLiquidLens(transition: .immediate)
    }

    private var skipLensUpdate = false
    private var lensParams: (panelSize: CGSize, cornerRadius: CGFloat)?
    func updateLiquidLens(transition: ComponentTransition) {
        guard !self.skipLensUpdate, let liquidLensView = self.liquidLensView, let (panelSize, _) = self.lensParams else {
            return
        }

        let inset: CGFloat = 3.0
        var selectionFrame = CGRect()
        if self.selectedIndex >= 0 && self.selectedIndex < self.buttons.count, let itemView = self.itemViews[self.buttons[self.selectedIndex].key], let itemSize = self.itemSizes[self.buttons[self.selectedIndex].key] {
            let contentOffset = self.scrollNode.view.contentOffset.x
            selectionFrame = CGRect(origin: CGPoint(x: itemView.center.x - itemSize.width / 2.0 - contentOffset, y: itemView.frame.minY), size: itemSize)
        }

        var lensSelection: (x: CGFloat, width: CGFloat)
        if let selectionGestureState = self.selectionGestureState, selectionGestureState.isLifted {
            lensSelection = (selectionGestureState.currentX, selectionFrame.width)
        } else {
            lensSelection = (selectionFrame.minX, selectionFrame.width)
        }

        if !self.scrollNode.view.isScrollEnabled {
            lensSelection.x = max(0.0, min(lensSelection.x, panelSize.width - inset * 2.0 - lensSelection.width))
        }

        var isLifted = self.selectionGestureState?.isLifted == true || self.lensIsLifted
        if let widthClass = self.validLayout?.metrics.widthClass, case .regular = widthClass {
            isLifted = false
        }

        liquidLensView.update(size: CGSize(width: panelSize.width - inset * 2.0, height: panelSize.height - inset * 2.0), cornerRadius: 28.0, selectionOrigin: CGPoint(x: lensSelection.x, y: 0.0), selectionSize: CGSize(width: lensSelection.width, height: panelSize.height - inset * 2.0), inset: 0.0, isDark: self.presentationData.theme.overallDarkAppearance, isLifted: isLifted, isCollapsed: self.isSelecting || self.buttons.count < 2 || self.hideButtons, transition: transition)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer == self.tabSelectionRecognizer {
            return true
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        return true
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
}
