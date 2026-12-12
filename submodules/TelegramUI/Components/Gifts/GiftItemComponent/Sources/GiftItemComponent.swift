import Foundation
import UIKit
import Display
import ComponentFlow
import GlassBackgroundComponent
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AppBundle
import AccountContext
import MultilineTextComponent
import MultilineTextWithEntitiesComponent
import EmojiTextAttachmentView
import TextFormat
import TelegramStringFormatting
import ItemShimmeringLoadingComponent
import AvatarNode
import PeerInfoCoverComponent
import Markdown
import CheckNode
import BundleIconComponent
import AnimatedTextComponent
import LottieBinding
import GZip

private func renderLastAnimationFrame(path: String, size: CGSize) -> UIImage? {
    guard var data = try? Data(contentsOf: URL(fileURLWithPath: path)) else {
        return nil
    }
    if let unpackedData = TGGUnzipData(data, 5 * 1024 * 1024) {
        data = unpackedData
    }
    guard let instance = makeLottieInstance(data: data, fitzModifier: .none, colorReplacements: nil), instance.frameCount > 0 else {
        return nil
    }
    guard let context = DrawingContext(size: size, scale: 1.0, opaque: false, clear: true) else {
        return nil
    }
    instance.renderFrame(with: instance.frameCount - 1, into: context.bytes.assumingMemoryBound(to: UInt8.self), width: Int32(context.scaledSize.width), height: Int32(context.scaledSize.height), bytesPerRow: Int32(context.bytesPerRow))
    return context.generateImage()
}

public final class GiftItemComponent: Component {
    public enum Style {
        case glass
        case legacy
    }
    
    public enum Subject: Equatable {
        case premium(months: Int32, price: String)
        case starGift(gift: StarGift.Gift, price: String)
        case uniqueGift(gift: StarGift.UniqueGift, price: String?)
        case auction(gift: StarGift.Gift, endTime: Int32)
        case preview(attributes: [StarGift.UniqueGift.Attribute], rarity: StarGift.UniqueGift.Attribute.Rarity?)
    }
    
    public enum SelectionStyle: Equatable {
        case inner
        case trimmedBackground(color: UIColor)
    }

    public struct Ribbon: Equatable {
        public enum Color: Equatable {
            case red
            case blue
            case purple
            case green
            case orange
            case custom(Int32, Int32)
            
            func colors(theme: PresentationTheme) -> [UIColor] {
                switch self {
                case .red:
                    if theme.overallDarkAppearance {
                        return [
                            UIColor(rgb: 0x522124),
                            UIColor(rgb: 0x653634)
                        ]
                    } else {
                        return [
                            UIColor(rgb: 0xed1c26),
                            UIColor(rgb: 0xff5c55)
                        ]
                    }
                case .blue:
                    if theme.overallDarkAppearance {
                        return [
                            UIColor(rgb: 0x142e42),
                            UIColor(rgb: 0x354f5b)
                        ]
                    } else {
                        return [
                            UIColor(rgb: 0x34a4fc),
                            UIColor(rgb: 0x6fd3ff)
                        ]
                    }
                case .purple:
                    return [
                        UIColor(rgb: 0x747bf6),
                        UIColor(rgb: 0xe367d8)
                    ]
                case .green:
                    return [
                        UIColor(rgb: 0x4bb121),
                        UIColor(rgb: 0x53d654)
                    ]
                case .orange:
                    return [
                        UIColor(rgb: 0xea8b01),
                        UIColor(rgb: 0xfab625)
                    ]
                case let .custom(topColor, _):
                    return [
                        UIColor(rgb: UInt32(bitPattern: topColor)).withMultiplied(hue: 0.97, saturation: 1.45, brightness: 0.89),
                        UIColor(rgb: UInt32(bitPattern: topColor)).withMultiplied(hue: 1.01, saturation: 1.22, brightness: 1.04)
                    ]
                }
            }
        }
        
        public enum Font {
            case generic
            case larger
            case monospaced
        }
        
        public let text: String
        public let font: Font
        public let color: Color
        public let outline: UIColor?
        
        public init(
            text: String,
            font: Font = .generic,
            color: Color,
            outline: UIColor? = nil
        ) {
            self.text = text
            self.font = font
            self.color = color
            self.outline = outline
        }
    }
    
    public enum Outline: Equatable {
        case orange
        
        func colors(theme: PresentationTheme) -> [UIColor] {
            switch self {
            case .orange:
                return [
                    UIColor(rgb: 0xfab625),
                    UIColor(rgb: 0xea8b01)
                ]
            }
        }
    }
    
    public enum Peer: Equatable {
        case peer(EnginePeer)
        case anonymous
    }
    
    public enum Mode: Equatable {
        case generic
        case profile
        case thumbnail
        case preview
        case grid
        case select
        case buttonIcon
        case tableIcon
        case header
        case upgradePreview
    }
    
    let context: AccountContext
    let style: Style
    let theme: PresentationTheme
    let strings: PresentationStrings
    let peer: GiftItemComponent.Peer?
    let subject: GiftItemComponent.Subject
    let title: String?
    let subtitle: String?
    let label: String?
    let ribbon: Ribbon?
    let outline: Outline?
    let badge: String?
    let resellPrice: Int64?
    let resellPriceCurrency: CurrencyAmount.Currency
    let isLoading: Bool
    let isHidden: Bool
    let isSoldOut: Bool
    let isSelected: Bool
    let isPinned: Bool
    let isEditing: Bool
    let isDateLocked: Bool
    let isPlaceholder: Bool
    let animateChanges: Bool
    let mode: Mode
    let cornerRadius: CGFloat?
    let allowAnimations: Bool
    let showsLastAnimationFrame: Bool
    let selectionStyle: SelectionStyle
    /// The colours that follow the theme animate through the update's transition (a theme update that must not
    /// cross-fade: Profile v2's look switch): the cell's background, the ribbon outline's colour (its image drawn white,
    /// its layer tinted); the ribbon is drawn again only when its colours change, the avatar draws with `baseTheme`.
    /// Off: as it always drew.
    let tintsColors: Bool
    /// With `tintsColors`: the theme every look derives from, for the sender's avatar (a new theme object reloads it).
    let baseTheme: PresentationTheme?
    /// Profile v2's Gifts tab (the user, 2026-11-16: "Сделай эти блоки стеклянными, как кнопки цветные в iOS 27"): the
    /// cell's background is glass, tinted with a collectible's backdrop (its pattern stays, on the glass) or, for a plain
    /// gift, lightly with the card colour. Off: the flat background, as it always drew.
    let glassBackground: Bool
    let action: (() -> Void)?
    let contextAction: ((UIView, ContextGesture) -> Void)?

    public init(
        context: AccountContext,
        style: Style = .legacy,
        theme: PresentationTheme,
        strings: PresentationStrings,
        peer: GiftItemComponent.Peer? = nil,
        subject: GiftItemComponent.Subject,
        title: String? = nil,
        subtitle: String? = nil,
        label: String? = nil,
        ribbon: Ribbon? = nil,
        outline: Outline? = nil,
        badge: String? = nil,
        resellPrice: Int64? = nil,
        resellPriceCurrency: CurrencyAmount.Currency = .stars,
        isLoading: Bool = false,
        isHidden: Bool = false,
        isSoldOut: Bool = false,
        isSelected: Bool = false,
        isPinned: Bool = false,
        isEditing: Bool = false,
        isDateLocked: Bool = false,
        isPlaceholder: Bool = false,
        animateChanges: Bool = false,
        mode: Mode = .generic,
        cornerRadius: CGFloat? = nil,
        allowAnimations: Bool = true,
        showsLastAnimationFrame: Bool = false,
        selectionStyle: SelectionStyle = .inner,
        tintsColors: Bool = false,
        baseTheme: PresentationTheme? = nil,
        glassBackground: Bool = false,
        action: (() -> Void)? = nil,
        contextAction: ((UIView, ContextGesture) -> Void)? = nil
    ) {
        self.tintsColors = tintsColors
        self.baseTheme = baseTheme
        self.glassBackground = glassBackground
        self.context = context
        self.style = style
        self.theme = theme
        self.strings = strings
        self.peer = peer
        self.subject = subject
        self.title = title
        self.subtitle = subtitle
        self.label = label
        self.ribbon = ribbon
        self.outline = outline
        self.badge = badge
        self.resellPrice = resellPrice
        self.resellPriceCurrency = resellPriceCurrency
        self.isLoading = isLoading
        self.isHidden = isHidden
        self.isSoldOut = isSoldOut
        self.isSelected = isSelected
        self.isPinned = isPinned
        self.isEditing = isEditing
        self.isDateLocked = isDateLocked
        self.isPlaceholder = isPlaceholder
        self.animateChanges = animateChanges
        self.mode = mode
        self.cornerRadius = cornerRadius
        self.selectionStyle = selectionStyle
        self.allowAnimations = allowAnimations
        self.showsLastAnimationFrame = showsLastAnimationFrame
        self.action = action
        self.contextAction = contextAction
    }

    public static func ==(lhs: GiftItemComponent, rhs: GiftItemComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.tintsColors != rhs.tintsColors {
            return false
        }
        if lhs.baseTheme !== rhs.baseTheme {
            return false
        }
        if lhs.glassBackground != rhs.glassBackground {
            return false
        }
        if lhs.style != rhs.style {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        if lhs.peer != rhs.peer {
            return false
        }
        if lhs.subject != rhs.subject {
            return false
        }
        if lhs.label != rhs.label {
            return false
        }
        if lhs.title != rhs.title {
            return false
        }
        if lhs.subtitle != rhs.subtitle {
            return false
        }
        if lhs.ribbon != rhs.ribbon {
            return false
        }
        if lhs.outline != rhs.outline {
            return false
        }
        if lhs.badge != rhs.badge {
            return false
        }
        if lhs.resellPrice != rhs.resellPrice {
            return false
        }
        if lhs.resellPriceCurrency != rhs.resellPriceCurrency {
            return false
        }
        if lhs.isLoading != rhs.isLoading {
            return false
        }
        if lhs.isHidden != rhs.isHidden {
            return false
        }
        if lhs.isSoldOut != rhs.isSoldOut {
            return false
        }
        if lhs.isSelected != rhs.isSelected {
            return false
        }
        if lhs.isPinned != rhs.isPinned {
            return false
        }
        if lhs.isEditing != rhs.isEditing {
            return false
        }
        if lhs.isDateLocked != rhs.isDateLocked {
            return false
        }
        if lhs.isPlaceholder != rhs.isPlaceholder {
            return false
        }
        if lhs.animateChanges != rhs.animateChanges {
            return false
        }
        if lhs.mode != rhs.mode {
            return false
        }
        if lhs.cornerRadius != rhs.cornerRadius {
            return false
        }
        if lhs.allowAnimations != rhs.allowAnimations {
            return false
        }
        if lhs.showsLastAnimationFrame != rhs.showsLastAnimationFrame {
            return false
        }
        if lhs.selectionStyle != rhs.selectionStyle {
            return false
        }
        if (lhs.contextAction == nil) != (rhs.contextAction == nil) {
            return false
        }
        return true
    }

    public final class View: ContextControllerSourceView {
        private var component: GiftItemComponent?
        private weak var componentState: EmptyComponentState?
        
        private let containerButton = HighlightTrackingButton()
        
        public let backgroundLayer = SimpleLayer()
        /// `glassBackground`: the glass under everything, the background layer clear above it.
        private var glassView: GlassBackgroundView?
        private var loadingBackground: ComponentView<Empty>?
        
        private let patternView = ComponentView<Empty>()
        
        private var avatarNode: AvatarNode?
        private let title = ComponentView<Empty>()
        private let subtitle = ComponentView<Empty>()
        private let button = ComponentView<Empty>()
        private let label = ComponentView<Empty>()
        private let ton = ComponentView<Empty>()
        
        private let badgeText = ComponentView<Empty>()
        private let badgeBackground = ComponentView<Empty>()
       
        private let ribbonOutline = UIImageView()
        /// `tintsColors`: the ribbon outline's layer holds a tint set here (a multiply colour is opaque white until set).
        private var ribbonOutlineHasTint = false
        private let ribbon = UIImageView()
        /// `tintsColors`: the colours the ribbon's image was drawn in.
        private var ribbonImageColors: [UIColor]?
        private let ribbonText = ComponentView<Empty>()
        
        private var animationLayer: InlineStickerItemLayer?
        private var lastFrameLayer: SimpleLayer?
        private let lastFrameDisposable = MetaDisposable()
        private var modelHidden = false

        public func setModelHidden(_ hidden: Bool) {
            self.modelHidden = hidden
            self.animationLayer?.isHidden = hidden
            self.lastFrameLayer?.isHidden = hidden
        }

        private func updateBackgroundTrim(isTrimmed: Bool, backgroundSize: CGSize, cornerRadius: CGFloat, inset: CGFloat, animated: Bool) {
            let wasTrimmed = self.isBackgroundTrimmed
            self.isBackgroundTrimmed = isTrimmed
            let bounds = CGRect(origin: CGPoint(), size: backgroundSize)
            let fullPath = CGPath(roundedRect: bounds, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
            let trimmedPath = CGPath(roundedRect: bounds.insetBy(dx: inset, dy: inset), cornerWidth: max(0.0, cornerRadius - inset), cornerHeight: max(0.0, cornerRadius - inset), transform: nil)
            let path = isTrimmed ? trimmedPath : fullPath

            var targets: [(CALayer, CAShapeLayer)] = []
            let backgroundMask: CAShapeLayer
            if let current = self.backgroundTrimMask {
                backgroundMask = current
            } else {
                backgroundMask = CAShapeLayer()
                self.backgroundTrimMask = backgroundMask
                self.backgroundLayer.mask = backgroundMask
            }
            targets.append((self.backgroundLayer, backgroundMask))
            if let patternView = self.patternView.view {
                let patternMask: CAShapeLayer
                if let current = self.patternTrimMask {
                    patternMask = current
                } else {
                    patternMask = CAShapeLayer()
                    self.patternTrimMask = patternMask
                    patternView.layer.mask = patternMask
                }
                targets.append((patternView.layer, patternMask))
            }
            for (_, mask) in targets {
                let previousPath = mask.presentation()?.path ?? mask.path
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                mask.frame = bounds
                mask.path = path
                CATransaction.commit()
                if animated, wasTrimmed != isTrimmed, let previousPath {
                    mask.animate(from: previousPath, to: path, keyPath: "path", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.2)
                }
            }
        }

        public func playModelOnce() {
            self.animationLayer?.playOnce()
        }

        public func setModelTransform(_ transform: CATransform3D) {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.animationLayer?.transform = transform
            self.lastFrameLayer?.transform = transform
            CATransaction.commit()
        }

        private var selectionLayer: SimpleShapeLayer?
        private var backgroundTrimMask: CAShapeLayer?
        private var patternTrimMask: CAShapeLayer?
        private var isBackgroundTrimmed = false
        private var checkLayer: CheckLayer?
        private var outlineLayer: SimpleLayer?
        private var outlineRenderState: OutlineRenderState?
        
        private var animationFile: TelegramMediaFile?
        private let premiumGiftStickersDisposable = MetaDisposable()
        private var premiumGiftStickersContextId: ObjectIdentifier?
        private let premiumGiftFetchDisposable = MetaDisposable()
        private var premiumGiftResourceId: String?
        
        private var disposables = DisposableSet()
        private var fetchedFiles = Set<Int64>()
        
        private var iconBackground: UIVisualEffectView?
        private var hiddenIcon: UIImageView?
        private var pinnedIcon: UIImageView?
        private var dateLockedIcon: UIImageView?
        
        private var resellBackground: BlurredBackgroundView?
        private var reselLabel = ComponentView<Empty>()
        /// The text view keys its inline glyph layers by file id, which is 0 for both the Stars and the TON glyph, so a
        /// label whose currency changes is made anew rather than keeping the previous currency's icon.
        private var reselLabelCurrency: CurrencyAmount.Currency?
        
        private var giftAuctionTimer: SwiftSignalKit.Timer?
        
        private struct OutlineRenderState: Equatable {
            let size: CGSize
            let cornerRadius: CGFloat
            let outline: GiftItemComponent.Outline
            let hasRibbon: Bool
            let themeId: ObjectIdentifier
        }
        
        public var pattern: UIView? {
            if let view = self.patternView.view {
                return view
            }
            return nil
        }
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.layer.addSublayer(self.backgroundLayer)
            
            if #available(iOS 13.0, *) {
                self.backgroundLayer.cornerCurve = .circular
            }
            self.backgroundLayer.masksToBounds = true
            
            self.activated = { [weak self] gesture, _ in
                guard let self, let component = self.component else {
                    gesture.cancel()
                    return
                }
                component.contextAction?(self, gesture)
            }
            
            self.containerButton.addTarget(self, action: #selector(self.buttonPressed), for: .touchUpInside)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        deinit {
            self.disposables.dispose()
            self.premiumGiftStickersDisposable.dispose()
            self.premiumGiftFetchDisposable.dispose()
            self.lastFrameDisposable.dispose()
            self.giftAuctionTimer?.invalidate()
        }
        
        @objc private func buttonPressed() {
            self.component?.action?()
        }

        override public func accessibilityActivate() -> Bool {
            guard let action = self.component?.action else {
                return false
            }
            action()
            return true
        }

        @objc private func accessibilityOpenContextMenu(_ action: UIAccessibilityCustomAction) -> Bool {
            guard self.isGestureEnabled, let contextGesture = self.contextGesture, let activated = self.activated else {
                return false
            }
            activated(contextGesture, CGPoint(x: self.bounds.midX, y: self.bounds.midY))
            return true
        }

        private func updateAccessibility(component: GiftItemComponent) {
            let exposesCard = component.mode == .generic || component.mode == .profile || component.mode == .select || component.mode == .thumbnail || component.mode == .grid
            self.isAccessibilityElement = exposesCard && !component.isPlaceholder
            self.containerButton.isAccessibilityElement = false

            guard self.isAccessibilityElement else {
                self.accessibilityLabel = nil
                self.accessibilityValue = nil
                self.accessibilityHint = nil
                self.accessibilityTraits = []
                self.accessibilityCustomActions = nil
                return
            }

            var label: String
            switch component.subject {
            case let .uniqueGift(gift, _):
                label = "\(gift.title) #\(gift.number)"
            default:
                label = component.title ?? component.strings.SharedMedia_GiftCount(1)
            }

            var values: [String] = []
            if let title = component.title, title != label {
                values.append(title)
            }
            if let subtitle = component.subtitle {
                values.append(subtitle)
            }
            if let ribbon = component.ribbon {
                values.append(ribbon.text)
            }
            switch component.subject {
            case let .premium(_, price), let .starGift(_, price):
                values.append(price)
            case let .uniqueGift(_, price):
                if let price {
                    values.append(price)
                }
            case .auction, .preview:
                break
            }
            if component.isPinned {
                values.append(component.strings.PeerInfo_Gifts_Context_Unpin)
            }
            if component.isHidden {
                values.append(component.strings.PeerInfo_Gifts_Hidden)
            }
            if component.isSelected {
                values.append(component.strings.VoiceOver_Chat_Selected)
            }

            self.accessibilityLabel = label
            self.accessibilityValue = values.isEmpty ? nil : values.joined(separator: ", ")
            self.accessibilityHint = nil
            self.accessibilityTraits = [.image]
            if component.action != nil {
                self.accessibilityTraits.insert(.button)
            }
            if component.isSelected {
                self.accessibilityTraits.insert(.selected)
            }
            if component.contextAction != nil {
                self.accessibilityCustomActions = [
                    UIAccessibilityCustomAction(
                        name: component.strings.VoiceOver_MessageContextOpenMessageMenu,
                        target: self,
                        selector: #selector(self.accessibilityOpenContextMenu(_:))
                    )
                ]
            } else {
                self.accessibilityCustomActions = nil
            }
        }
        
        func update(component: GiftItemComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let isFirstTime = self.component == nil
            let previousComponent = self.component
            self.component = component
            self.componentState = state

            if case .premium = component.subject {
                let contextId = ObjectIdentifier(component.context)
                if self.premiumGiftStickersContextId != contextId {
                    self.premiumGiftStickersContextId = contextId
                    self.premiumGiftResourceId = nil
                    self.premiumGiftFetchDisposable.set(nil)
                    self.premiumGiftStickersDisposable.set((component.context.premiumGiftStickers
                    |> deliverOnMainQueue).start(next: { [weak self] _ in
                        Queue.mainQueue().justDispatch { [weak self] in
                            guard let self, self.premiumGiftStickersContextId == contextId else {
                                return
                            }
                            self.componentState?.updated(transition: .immediate)
                        }
                    }))
                }
            } else if self.premiumGiftStickersContextId != nil {
                self.premiumGiftStickersContextId = nil
                self.premiumGiftStickersDisposable.set(nil)
                self.premiumGiftResourceId = nil
                self.premiumGiftFetchDisposable.set(nil)
            }
                        
            self.isGestureEnabled = component.contextAction != nil
            
            var themeUpdated = false
            if previousComponent?.theme !== component.theme {
                themeUpdated = true
            }
            
            var size: CGSize
            let iconSize: CGSize
            var cornerRadius: CGFloat
            switch component.mode {
            case .generic:
                size = CGSize(width: availableSize.width, height: component.title != nil ? 178.0 : 154.0)
                if let _ = component.label {
                    size.height += 23.0
                }
                iconSize = CGSize(width: 88.0, height: 88.0)
                switch component.style {
                case .glass:
                    cornerRadius = 16.0
                case .legacy:
                    cornerRadius = 10.0
                }
            case .profile, .select:
                size = availableSize
                let side = floor(88.0 * availableSize.height / 116.0)
                iconSize = CGSize(width: side, height: side)
                switch component.style {
                case .glass:
                    cornerRadius = 16.0
                case .legacy:
                    cornerRadius = 10.0
                }
            case .thumbnail:
                size = CGSize(width: availableSize.width, height: availableSize.width)
                iconSize = CGSize(width: floor(size.width * 0.7), height: floor(size.width * 0.7))
                cornerRadius = floor(availableSize.width * 0.2)
            case .grid:
                size = CGSize(width: availableSize.width, height: availableSize.width)
                iconSize = CGSize(width: floor(size.width * 0.7), height: floor(size.width * 0.7))
                switch component.style {
                case .glass:
                    cornerRadius = 16.0
                case .legacy:
                    cornerRadius = 10.0
                }
            case .preview:
                size = availableSize
                iconSize = CGSize(width: floor(size.width * 0.6), height: floor(size.width * 0.6))
                cornerRadius = 4.0
            case .buttonIcon:
                size = CGSize(width: 26.0, height: 26.0)
                iconSize = size
                cornerRadius = 0.0
            case .tableIcon:
                size = CGSize(width: 18.0, height: 18.0)
                iconSize = size
                cornerRadius = 0.0
            case .header:
                size = availableSize
                iconSize = CGSize(width: 106.0, height: 106.0)
                cornerRadius = 16.0
            case .upgradePreview:
                size = availableSize
                if case let .preview(attributes, _) = component.subject, attributes.count == 2 {
                    iconSize = CGSize(width: 60.0, height: 60.0)
                } else {
                    iconSize = CGSize(width: 72.0, height: 72.0)
                }
                cornerRadius = 16.0
            }
            var backgroundSize = size
            if case .grid = component.mode, component.cornerRadius == nil {
                backgroundSize = CGSize(width: backgroundSize.width - 4.0, height: backgroundSize.height - 4.0)
            }
            
            if let forcedCornerRadius = component.cornerRadius {
                cornerRadius = forcedCornerRadius
            }
            
            self.backgroundLayer.cornerRadius = cornerRadius
            
            if component.isLoading {
                let loadingBackground: ComponentView<Empty>
                if let current = self.loadingBackground {
                    loadingBackground = current
                } else {
                    loadingBackground = ComponentView<Empty>()
                    self.loadingBackground = loadingBackground
                }
                
                let _ = loadingBackground.update(
                    transition: transition,
                    component: AnyComponent(
                        ItemShimmeringLoadingComponent(color: component.theme.list.itemAccentColor, cornerRadius: cornerRadius)
                    ),
                    environment: {},
                    containerSize: size
                )
                if let loadingBackgroundView = loadingBackground.view {
                    if loadingBackgroundView.layer.superlayer == nil {
                        self.layer.insertSublayer(loadingBackgroundView.layer, above: self.backgroundLayer)
                    }
                    loadingBackgroundView.frame = CGRect(origin: .zero, size: size)
                }
            } else if let loadingBackground = self.loadingBackground {
                loadingBackground.view?.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    loadingBackground.view?.layer.removeFromSuperlayer()
                })
                self.loadingBackground = nil
            }
            
            var animationFile: TelegramMediaFile?
            var backgroundColor: UIColor?
            var secondBackgroundColor: UIColor?
            var patternColor: UIColor?
            var patternFile: TelegramMediaFile?
            var files: [Int64: TelegramMediaFile] = [:]
            
            var animatedBadgeItems: [AnimatedTextComponent.Item] = []
            
            var placeholderColor = component.theme.list.mediaPlaceholderColor
            
            let emoji: ChatTextInputTextCustomEmojiAttribute?
            var animationOffset: CGFloat = 0.0
            var explicitAnimationOffset: CGFloat = 0.0
            switch component.subject {
            case let .premium(months, _):
                animationFile = component.context.premiumGiftStickersValue[months]?.file._parse()
                if let animationFile {
                    emoji = ChatTextInputTextCustomEmojiAttribute(
                        interactivelySelectedFromPackId: nil,
                        fileId: animationFile.fileId.id,
                        file: animationFile
                    )
                } else {
                    emoji = nil
                }

                let resourceId = animationFile?.resource.id.stringRepresentation
                if self.premiumGiftResourceId != resourceId {
                    self.premiumGiftResourceId = resourceId
                    self.premiumGiftFetchDisposable.set(nil)
                    if let animationFile {
                        self.premiumGiftFetchDisposable.set(freeMediaFileResourceInteractiveFetched(postbox: component.context.account.postbox, userLocation: .other, fileReference: .stickerPack(stickerPack: .premiumGifts, media: animationFile), resource: animationFile.resource).start())
                    }
                }
            case let .starGift(gift, _):
                animationFile = gift.file
                emoji = ChatTextInputTextCustomEmojiAttribute(
                    interactivelySelectedFromPackId: nil,
                    fileId: gift.file.fileId.id,
                    file: gift.file
                )
                animationOffset = 16.0
            case let .uniqueGift(gift, _):
                animationOffset = 16.0
                for attribute in gift.attributes {
                    switch attribute {
                    case let .model(_, file, _, _):
                        animationFile = file
                        if !self.fetchedFiles.contains(file.fileId.id) {
                            self.disposables.add(freeMediaFileResourceInteractiveFetched(account: component.context.account, userLocation: .other, fileReference: .standalone(media: file), resource: file.resource).start())
                            self.fetchedFiles.insert(file.fileId.id)
                        }
                    case let .pattern(_, file, _):
                        patternFile = file
                        files[file.fileId.id] = file
                    case let .backdrop(_, _, innerColorValue, outerColorValue, patternColorValue, _, _):
                        backgroundColor = UIColor(rgb: UInt32(bitPattern: outerColorValue))
                        secondBackgroundColor = UIColor(rgb: UInt32(bitPattern: innerColorValue))
                        patternColor = UIColor(rgb: UInt32(bitPattern: patternColorValue))
                        if let backgroundColor {
                            placeholderColor = backgroundColor
                        }
                    default:
                        break
                    }
                }
                                
                if let animationFile {
                    emoji = ChatTextInputTextCustomEmojiAttribute(
                        interactivelySelectedFromPackId: nil,
                        fileId: animationFile.fileId.id,
                        file: animationFile
                    )
                } else {
                    emoji = nil
                }
            case let .auction(gift, endTime):
                animationOffset = 16.0
                explicitAnimationOffset = -16.0
                animationFile = gift.file
                
                if let background = gift.background {
                    backgroundColor = UIColor(rgb: UInt32(bitPattern: background.edgeColor))
                    secondBackgroundColor = UIColor(rgb: UInt32(bitPattern: background.centerColor))
                } else {
                    backgroundColor = UIColor.black
                    secondBackgroundColor = UIColor.black
                }
                
                emoji = ChatTextInputTextCustomEmojiAttribute(
                    interactivelySelectedFromPackId: nil,
                    fileId: gift.file.fileId.id,
                    file: gift.file
                )
                
                let currentTime = Int32(CFAbsoluteTimeGetCurrent() + kCFAbsoluteTimeIntervalSince1970)
                
                let endTimeout: Int32
                if let auctionStartDate = gift.auctionStartDate, currentTime < auctionStartDate {
                    endTimeout = max(0, auctionStartDate - currentTime)
                    animatedBadgeItems.append(AnimatedTextComponent.Item(id: "starts", content: .text(component.strings.Chat_Auction_StartsIn)))
                } else {
                    endTimeout = max(0, endTime - currentTime)
                }
                if endTimeout > 0 {
                    let hours = Int(endTimeout / 3600)
                    let minutes = Int((endTimeout % 3600) / 60)
                    let seconds = Int(endTimeout % 60)
                    
                    if hours > 0 {
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "h", content: .number(hours, minDigits: 1)))
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "colon1", content: .text(":")))
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "m", content: .number(minutes, minDigits: 2)))
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "colon2", content: .text(":")))
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "s", content: .number(seconds, minDigits: 2)))
                    } else {
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "m", content: .number(minutes, minDigits: 2)))
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "colon2", content: .text(":")))
                        animatedBadgeItems.append(AnimatedTextComponent.Item(id: "s", content: .number(seconds, minDigits: 2)))
                    }
                } else {
                    animatedBadgeItems.append(AnimatedTextComponent.Item(id: "finished", content: .text(component.strings.Chat_Auction_Finished)))
                }
                
                if self.giftAuctionTimer == nil {
                    self.giftAuctionTimer = SwiftSignalKit.Timer(timeout: 0.5, repeat: true, completion: { [weak self] in
                        self?.componentState?.updated()
                    }, queue: Queue.mainQueue())
                    self.giftAuctionTimer?.start()
                }
            case let .preview(attributes, _):
                animationOffset = 16.0
                if component.mode != .tableIcon {
                    explicitAnimationOffset = -4.0
                }
                for attribute in attributes {
                    switch attribute {
                    case let .model(_, file, _, _):
                        animationFile = file
                        if !self.fetchedFiles.contains(file.fileId.id) {
                            self.disposables.add(freeMediaFileResourceInteractiveFetched(account: component.context.account, userLocation: .other, fileReference: .standalone(media: file), resource: file.resource).start())
                            self.fetchedFiles.insert(file.fileId.id)
                        }
                    case let .pattern(_, file, _):
                        patternFile = file
                        files[file.fileId.id] = file
                    case let .backdrop(_, _, innerColorValue, outerColorValue, patternColorValue, _, _):
                        backgroundColor = UIColor(rgb: UInt32(bitPattern: outerColorValue))
                        secondBackgroundColor = UIColor(rgb: UInt32(bitPattern: innerColorValue))
                        patternColor = UIColor(rgb: UInt32(bitPattern: patternColorValue))
                        if let backgroundColor {
                            placeholderColor = backgroundColor
                        }
                    default:
                        break
                    }
                }
                
                if animationFile == nil, let patternFile {
                    animationFile = patternFile
                }
                                
                if let animationFile {
                    emoji = ChatTextInputTextCustomEmojiAttribute(
                        interactivelySelectedFromPackId: nil,
                        fileId: animationFile.fileId.id,
                        file: animationFile
                    )
                } else {
                    emoji = nil
                }
            }
            
            if [.buttonIcon, .tableIcon].contains(component.mode) {
                backgroundColor = nil
                secondBackgroundColor = nil
                patternColor = nil
                placeholderColor = component.theme.list.mediaPlaceholderColor
            }
            
            var animationTransition = transition
            var animateBackgroundChange = false
            // Premium gift stickers on screens that ask for it show the animation's last frame, never playing it.
            var showsLastFrame = false
            if case .premium = component.subject, component.showsLastAnimationFrame, animationFile?.isAnimatedSticker == true {
                showsLastFrame = true
            }
            let animationSourceUpdated = previousComponent?.context !== component.context
                || self.animationFile?.fileId != animationFile?.fileId
                || self.animationFile?.resource.id != animationFile?.resource.id
                || (self.lastFrameLayer != nil) != showsLastFrame
            if emoji == nil {
                self.animationFile = nil
                self.animationLayer?.removeFromSuperlayer()
                self.animationLayer = nil
                self.lastFrameLayer?.removeFromSuperlayer()
                self.lastFrameLayer = nil
                self.lastFrameDisposable.set(nil)
            } else if showsLastFrame, let animationFile {
                if self.lastFrameLayer == nil || animationSourceUpdated {
                    animationTransition = .immediate
                    self.animationFile = animationFile
                    self.animationLayer?.removeFromSuperlayer()
                    self.animationLayer = nil
                    self.lastFrameLayer?.removeFromSuperlayer()
                    
                    let lastFrameLayer = SimpleLayer()
                    lastFrameLayer.contentsGravity = .resizeAspect
                    self.lastFrameLayer = lastFrameLayer
                    if let patternView = self.patternView.view {
                        self.layer.insertSublayer(lastFrameLayer, above: patternView.layer)
                    } else {
                        self.layer.insertSublayer(lastFrameLayer, above: self.backgroundLayer)
                    }
                    
                    let renderSize = CGSize(width: iconSize.width * UIScreenScale, height: iconSize.height * UIScreenScale)
                    self.lastFrameDisposable.set((component.context.engine.resources.data(id: EngineMediaResource.Id(animationFile.resource.id))
                    |> filter { $0.isComplete }
                    |> take(1)
                    |> mapToSignal { data -> Signal<UIImage?, NoError> in
                        return Signal { subscriber in
                            subscriber.putNext(renderLastAnimationFrame(path: data.path, size: renderSize))
                            subscriber.putCompletion()
                            return EmptyDisposable
                        }
                        |> runOn(Queue.concurrentDefaultQueue())
                    }
                    |> deliverOnMainQueue).start(next: { [weak lastFrameLayer] image in
                        lastFrameLayer?.contents = image?.cgImage
                    }))
                }
            } else if self.animationLayer == nil || animationSourceUpdated, let emoji {
                self.lastFrameLayer?.removeFromSuperlayer()
                self.lastFrameLayer = nil
                self.lastFrameDisposable.set(nil)
                animationTransition = .immediate
                self.animationFile = animationFile
                var animateAppearance = false
                if let animationLayer = self.animationLayer {
                    self.animationLayer = nil
                    if component.animateChanges {
                        animateAppearance = true
                        animateBackgroundChange = true
                        animationLayer.animateAlpha(from: 1.0, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { _ in
                            animationLayer.removeFromSuperlayer()
                        })
                    } else {
                        animationLayer.removeFromSuperlayer()
                    }
                }
                let animationLayer = InlineStickerItemLayer(
                    context: .account(component.context),
                    userLocation: .other,
                    attemptSynchronousLoad: false,
                    emoji: emoji,
                    file: animationFile,
                    cache: component.context.animationCache,
                    renderer: component.context.animationRenderer,
                    unique: false,
                    placeholderColor: placeholderColor,
                    pointSize: CGSize(width: iconSize.width * 2.0, height: iconSize.height * 2.0),
                    loopCount: 1
                )
                animationLayer.isVisibleForAnimations = component.allowAnimations
                self.animationLayer = animationLayer
                
                if let patternView = self.patternView.view {
                    self.layer.insertSublayer(animationLayer, above: patternView.layer)
                } else {
                    self.layer.insertSublayer(animationLayer, above: self.backgroundLayer)
                }
                if animateAppearance {
                    animationLayer.animateAlpha(from: 0.0, to: 1.0, duration: 0.25)
                }
            }
            
            let animationFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - iconSize.width) / 2.0), y: component.mode == .generic ? animationOffset : (floorToScreenPixels((size.height - iconSize.height) / 2.0) + explicitAnimationOffset)), size: iconSize)
            if let animationLayer = self.animationLayer {
                animationLayer.isHidden = self.modelHidden
                animationTransition.setPosition(layer: animationLayer, position: CGPoint(x: animationFrame.midX, y: animationFrame.midY))
                animationTransition.setBounds(layer: animationLayer, bounds: CGRect(origin: .zero, size: animationFrame.size))
            }
            if let lastFrameLayer = self.lastFrameLayer {
                lastFrameLayer.isHidden = self.modelHidden
                animationTransition.setPosition(layer: lastFrameLayer, position: CGPoint(x: animationFrame.midX, y: animationFrame.midY))
                animationTransition.setBounds(layer: lastFrameLayer, bounds: CGRect(origin: .zero, size: animationFrame.size))
            }
            
            if let backgroundColor {
                if let backgroundView = self.patternView.view as? PeerInfoCoverComponent.View {
                    if animateBackgroundChange {
                        backgroundView.animateTransition(background: true, bounce: false)
                    }
                }
                let _ = self.patternView.update(
                    transition: .immediate,
                    component: AnyComponent(PeerInfoCoverComponent(
                        context: component.context,
                        // On glass the pattern alone: the glass carries the backdrop's colour.
                        subject: component.glassBackground ? .custom(nil, nil, patternColor, patternFile?.fileId.id) : .custom(backgroundColor, secondBackgroundColor, patternColor, patternFile?.fileId.id),
                        files: files,
                        isDark: false,
                        avatarCenter: CGPoint(x: backgroundSize.width / 2.0, y: animationFrame.midY),
                        avatarScale: 1.0,
                        defaultHeight: backgroundSize.height,
                        avatarTransitionFraction: 0.0,
                        patternTransitionFraction: 0.0
                    )),
                    environment: {},
                    containerSize: backgroundSize
                )
                if let backgroundView = self.patternView.view as? PeerInfoCoverComponent.View {
                    if backgroundView.superview == nil {
                        backgroundView.layer.cornerRadius = cornerRadius
                        if #available(iOS 13.0, *) {
                            backgroundView.layer.cornerCurve = .circular
                        }
                        backgroundView.clipsToBounds = true
                        self.insertSubview(backgroundView, at: 1)
                    }
                    backgroundView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - backgroundSize.width) / 2.0), y: floorToScreenPixels((size.height - backgroundSize.height) / 2.0)), size: backgroundSize)
                }
            }
                        
            if case .upgradePreview = component.mode, case let .preview(attributes, rarity) = component.subject, let rarity {
                let isColored = attributes.count > 1
                if let title = component.title {
                    let titleSize = self.title.update(
                        transition: transition,
                        component: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: title, font: Font.medium(13.0), textColor: isColored ? .white : component.theme.list.itemPrimaryTextColor)),
                                horizontalAlignment: .center
                            )
                        ),
                        environment: {},
                        containerSize: availableSize
                    )
                    let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - titleSize.width) / 2.0), y: size.height - 27.0), size: titleSize)
                    if let titleView = self.title.view {
                        if titleView.superview == nil {
                            self.addSubview(titleView)
                        }
                        transition.setFrame(view: titleView, frame: titleFrame)
                    }
                }
                
                func formatPercentage(_ value: Float) -> String {
                    return String(format: "%0.1f", value).replacingOccurrences(of: ".0", with: "").replacingOccurrences(of: ",0", with: "") + "%"
                }
                               
                let badgeString: String
                var badgeColor: UIColor?
                switch rarity {
                case let .permille(value):
                    if value == 0 {
                        badgeString = "<\(formatPercentage(0.1))"
                    } else {
                        badgeString = formatPercentage(Float(value) * 0.1)
                    }
                case .epic:
                    badgeString = component.strings.Gift_Attribute_Epic
                    badgeColor = UIColor(rgb: 0xaf52de)
                case .legendary:
                    badgeString = component.strings.Gift_Attribute_Legendary
                    badgeColor = UIColor(rgb: 0xd57e32)
                case .rare:
                    badgeString = component.strings.Gift_Attribute_Rare
                    badgeColor = UIColor(rgb: 0x25a3b9)
                case .uncommon:
                    badgeString = component.strings.Gift_Attribute_Uncommon
                    badgeColor = UIColor(rgb: 0x22b447)
                }
                
                var badgeTextColor = isColored ? .white : component.theme.list.itemSecondaryTextColor
                var badgeBackgroundColor = isColored ? UIColor(white: 0.0, alpha: 0.2) : component.theme.list.itemPrimaryTextColor.withMultipliedAlpha(0.06)
                if let badgeColor {
                    badgeTextColor = badgeColor
                    if let backgroundColor {
                        badgeBackgroundColor = badgeColor.mixedWith(backgroundColor, alpha: 0.9)
                    } else {
                        badgeBackgroundColor =  badgeColor.withMultipliedAlpha(0.1)
                    }
                }
                let badgeTextSize = self.badgeText.update(
                    transition: .spring(duration: 0.2),
                    component: AnyComponent(
                        MultilineTextComponent(text: .plain(NSAttributedString(string: badgeString, font: Font.with(size: 11.0, weight: .medium, traits: .monospacedNumbers), textColor: badgeTextColor)))
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                
                let badgeBackgroundSize = CGSize(width: badgeTextSize.width + 12.0, height: 18.0)
                let _ = self.badgeBackground.update(
                    transition: .spring(duration: 0.2),
                    component: AnyComponent(
                        RoundedRectangle(color: badgeBackgroundColor, cornerRadius: 9.0)
                    ),
                    environment: {},
                    containerSize: badgeBackgroundSize
                )
                
                if let badgeBackgroundView = self.badgeBackground.view, let badgeTextView = self.badgeText.view {
                    if badgeBackgroundView.superview == nil {
                        self.addSubview(badgeBackgroundView)
                        self.addSubview(badgeTextView)
                    }
                    badgeTextView.frame = CGRect(origin: CGPoint(x: size.width - 12.0 - badgeTextSize.width, y: 9.0), size: badgeTextSize)
                    badgeBackgroundView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(badgeTextView.frame.center.x - badgeBackgroundSize.width / 2.0), y: floorToScreenPixels(badgeTextView.frame.center.y - badgeBackgroundSize.height / 2.0)), size: badgeBackgroundSize)
                }
            } else if case .preview = component.mode {
                if let title = component.title {
                    let titleSize = self.title.update(
                        transition: transition,
                        component: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: title, font: Font.semibold(14.0), textColor: .white)),
                                horizontalAlignment: .center
                            )
                        ),
                        environment: {},
                        containerSize: availableSize
                    )
                    let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - titleSize.width) / 2.0), y: size.height - 52.0), size: titleSize)
                    if let titleView = self.title.view {
                        if titleView.superview == nil {
                            self.addSubview(titleView)
                        }
                        transition.setFrame(view: titleView, frame: titleFrame)
                    }
                }
                
                if let subtitle = component.subtitle {
                    let subtitleSize = self.subtitle.update(
                        transition: transition,
                        component: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: subtitle, font: Font.regular(14.0), textColor: .white.withAlphaComponent(0.5))),
                                horizontalAlignment: .center
                            )
                        ),
                        environment: {},
                        containerSize: availableSize
                    )
                    let subtitleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - subtitleSize.width) / 2.0), y: size.height - 33.0), size: subtitleSize)
                    if let subtitleView = self.subtitle.view {
                        if subtitleView.superview == nil {
                            self.addSubview(subtitleView)
                        }
                        transition.setFrame(view: subtitleView, frame: subtitleFrame)
                    }
                }
                
                if !animatedBadgeItems.isEmpty {
                    let badgeTextSize = self.badgeText.update(
                        transition: .spring(duration: 0.2),
                        component: AnyComponent(
                            AnimatedTextComponent(
                                font: Font.with(size: 11.0, weight: .regular, traits: .monospacedNumbers),
                                color: .white,
                                items: animatedBadgeItems,
                                noDelay: true
                            )
                        ),
                        environment: {},
                        containerSize: availableSize
                    )
                    
                    let badgeBackgroundSize = CGSize(width: badgeTextSize.width + 12.0, height: 18.0)
                    let _ = self.badgeBackground.update(
                        transition: .spring(duration: 0.2),
                        component: AnyComponent(
                            RoundedRectangle(color: UIColor(white: 0.0, alpha: 0.2), cornerRadius: 9.0)
                        ),
                        environment: {},
                        containerSize: badgeBackgroundSize
                    )
                    
                    if let badgeBackgroundView = self.badgeBackground.view, let badgeTextView = self.badgeText.view {
                        if badgeBackgroundView.superview == nil {
                            self.addSubview(badgeBackgroundView)
                            self.addSubview(badgeTextView)
                        }
                        badgeTextView.frame = CGRect(origin: CGPoint(x: 10.0, y: 10.0), size: badgeTextSize)
                        badgeBackgroundView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(badgeTextView.frame.center.x - badgeBackgroundSize.width / 2.0), y: floorToScreenPixels(badgeTextView.frame.center.y - badgeBackgroundSize.height / 2.0)), size: badgeBackgroundSize)
                    }
                }
            } else if case .generic = component.mode {
                if let title = component.title {
                    let titleSize = self.title.update(
                        transition: transition,
                        component: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: title, font: Font.semibold(15.0), textColor: component.theme.list.itemPrimaryTextColor)),
                                horizontalAlignment: .center
                            )
                        ),
                        environment: {},
                        containerSize: availableSize
                    )
                    let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - titleSize.width) / 2.0), y: 94.0), size: titleSize)
                    if let titleView = self.title.view {
                        if titleView.superview == nil {
                            self.addSubview(titleView)
                        }
                        transition.setFrame(view: titleView, frame: titleFrame)
                    }
                }
                
                if let subtitle = component.subtitle {
                    let subtitleSize = self.subtitle.update(
                        transition: transition,
                        component: AnyComponent(
                            MultilineTextComponent(
                                text: .plain(NSAttributedString(string: subtitle, font: Font.regular(13.0), textColor: component.theme.list.itemPrimaryTextColor)),
                                horizontalAlignment: .center
                            )
                        ),
                        environment: {},
                        containerSize: availableSize
                    )
                    let subtitleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - subtitleSize.width) / 2.0), y: 112.0), size: subtitleSize)
                    if let subtitleView = self.subtitle.view {
                        if subtitleView.superview == nil {
                            self.addSubview(subtitleView)
                        }
                        transition.setFrame(view: subtitleView, frame: subtitleFrame)
                    }
                }
                
                let buttonColor: UIColor
                var starsColor: UIColor?
                var tinted = false
                let price: String
                switch component.subject {
                case let .premium(_, priceValue), let .starGift(_, priceValue):
                    if case let .starGift(gift, priceValue) = component.subject, gift.flags.contains(.isAuction) {
                        buttonColor = component.theme.overallDarkAppearance ? UIColor(rgb: 0xffc337) : UIColor(rgb: 0xd3720a)
                        price = priceValue
                    } else {
                        if priceValue.contains("#") {
                            buttonColor = component.theme.overallDarkAppearance ? UIColor(rgb: 0xffc337) : UIColor(rgb: 0xd3720a)
                            if !component.isSoldOut {
                                starsColor = UIColor(rgb: 0xffbe27)
                            }
                        } else {
                            buttonColor = component.theme.list.itemAccentColor
                        }
                        price = priceValue
                    }
                case let .uniqueGift(_, priceValue):
                    if let ribbon = component.ribbon, case let .custom(bottomValue, topValue) = ribbon.color {
                        let topColor = UIColor(rgb: UInt32(bitPattern: topValue)).withMultiplied(hue: 1.01, saturation: 1.22, brightness: 1.04)
                        let bottomColor = UIColor(rgb: UInt32(bitPattern: bottomValue)).withMultiplied(hue: 0.97, saturation: 1.45, brightness: 0.89)
                        buttonColor = topColor.mixedWith(bottomColor, alpha: 0.8)
                    } else {
                        buttonColor = UIColor.white
                    }
                    price = priceValue ?? component.strings.Gift_Options_Gift_Transfer
                    tinted = true
                case .auction:
                    buttonColor = .clear
                    price = ""
                case .preview:
                    buttonColor = .clear
                    price = ""
                }
                
                let buttonSize = self.button.update(
                    transition: transition,
                    component: AnyComponent(
                        StarsButtonContentComponent(
                            context: component.context,
                            text: price,
                            color: buttonColor,
                            tinted: tinted,
                            starsColor: starsColor
                        )
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                var bottomOffset: CGFloat = 10.0
                if let _ = component.label {
                    bottomOffset += 23.0
                }
                let buttonFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - buttonSize.width) / 2.0), y: size.height - buttonSize.height - bottomOffset), size: buttonSize)
                if let buttonView = self.button.view {
                    if buttonView.superview == nil {
                        self.addSubview(buttonView)
                    }
                    transition.setFrame(view: buttonView, frame: buttonFrame)
                }
                
                if let label = component.label {
                    let labelColor = component.theme.overallDarkAppearance ? UIColor(rgb: 0xffc337) : UIColor(rgb: 0xd3720a)
                    let attributes = MarkdownAttributes(
                        body: MarkdownAttributeSet(font: Font.regular(11.0), textColor: labelColor),
                        bold: MarkdownAttributeSet(font: Font.semibold(11.0), textColor: labelColor),
                        link: MarkdownAttributeSet(font: Font.regular(11.0), textColor: labelColor),
                        linkAttribute: { contents in
                            return (TelegramTextAttributes.URL, contents)
                        }
                    )
                    let labelText = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString(label, attributes: attributes))
                    if let range = labelText.string.range(of: "#") {
                        labelText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: false)), range: NSRange(range, in: labelText.string))
                    }
                    
                    let labelSize = self.label.update(
                        transition: transition,
                        component: AnyComponent(
                            MultilineTextWithEntitiesComponent(
                                context: component.context,
                                animationCache: component.context.animationCache,
                                animationRenderer: component.context.animationRenderer,
                                placeholderColor: .white,
                                text: .plain(labelText),
                                horizontalAlignment: .center
                            )
                        ),
                        environment: {},
                        containerSize: availableSize
                    )
                    let labelFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - labelSize.width) / 2.0), y: 178.0), size: labelSize)
                    if let labelView = self.label.view {
                        if labelView.superview == nil {
                            self.addSubview(labelView)
                        }
                        transition.setFrame(view: labelView, frame: labelFrame)
                    }
                }
                
                if case let .uniqueGift(gift, _) = component.subject, gift.resellForTonOnly {
                    let tonSize = self.ton.update(
                        transition: .immediate,
                        component: AnyComponent(
                            ZStack([
                                AnyComponentWithIdentity(id: "background", component: AnyComponent(RoundedRectangle(color: buttonColor, cornerRadius: 12.0))),
                                AnyComponentWithIdentity(id: "icon", component: AnyComponent(BundleIconComponent(name: "Premium/TonGift", tintColor: .white)))
                            ])
                        ),
                        environment: {},
                        containerSize: CGSize(width: 24.0, height: 24.0)
                    )
                    let tonFrame = CGRect(origin: CGPoint(x: 4.0, y: 4.0), size: tonSize)
                    if let tonView = self.ton.view {
                        if tonView.superview == nil {
                            self.addSubview(tonView)
                        }
                        transition.setFrame(view: tonView, frame: tonFrame)
                    }
                } else if let tonView = self.ton.view, tonView.superview != nil {
                    tonView.removeFromSuperview()
                }
            }
            
            if let badgeString = component.badge {
                var badgeBackgroundColor = UIColor(white: 0.0, alpha: 0.2)
                if let ribbon = component.ribbon, case let .custom(bottomValue, topValue) = ribbon.color {
                    let topColor = UIColor(rgb: UInt32(bitPattern: topValue)).withMultiplied(hue: 1.01, saturation: 1.22, brightness: 1.04)
                    let bottomColor = UIColor(rgb: UInt32(bitPattern: bottomValue)).withMultiplied(hue: 0.97, saturation: 1.45, brightness: 0.89)
                    badgeBackgroundColor = topColor.mixedWith(bottomColor, alpha: 0.8)
                }
                
                let badgeTextSize = self.badgeText.update(
                    transition: .spring(duration: 0.2),
                    component: AnyComponent(
                        MultilineTextComponent(text: .plain(NSAttributedString(string: badgeString, font: Font.with(size: 11.0, weight: .medium, traits: .monospacedNumbers), textColor: .white)))
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                
                let badgeBackgroundSize = CGSize(width: badgeTextSize.width + 11.0, height: 18.0)
                let _ = self.badgeBackground.update(
                    transition: .spring(duration: 0.2),
                    component: AnyComponent(
                        RoundedRectangle(color: badgeBackgroundColor, cornerRadius: 9.0)
                    ),
                    environment: {},
                    containerSize: badgeBackgroundSize
                )
                
                if let badgeBackgroundView = self.badgeBackground.view, let badgeTextView = self.badgeText.view {
                    if badgeBackgroundView.superview == nil {
                        self.addSubview(badgeBackgroundView)
                        self.addSubview(badgeTextView)
                    }
                    badgeTextView.frame = CGRect(origin: CGPoint(x: 15.0, y: 12.0), size: badgeTextSize)
                    badgeBackgroundView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(badgeTextView.frame.center.x - badgeBackgroundSize.width / 2.0), y: floorToScreenPixels(badgeTextView.frame.center.y - badgeBackgroundSize.height / 2.0)), size: badgeBackgroundSize)
                }
            }
            
            if let ribbon = component.ribbon {
                let ribbonFontSize: CGFloat
                if case .profile = component.mode {
                    ribbonFontSize = 9.0
                } else {
                    ribbonFontSize = 10.0
                }
                let ribbonFont: UIFont
                switch ribbon.font {
                case .generic:
                    ribbonFont = Font.semibold(ribbonFontSize)
                case .larger:
                    ribbonFont = Font.semibold(10.0)
                case .monospaced:
                    ribbonFont = Font.with(size: 10.0, design: .monospace, weight: .semibold)
                }
                
                let ribbonTextSize = self.ribbonText.update(
                    transition: transition,
                    component: AnyComponent(
                        MultilineTextComponent(
                            text: .plain(NSAttributedString(string: ribbon.text, font: ribbonFont, textColor: .white)),
                            horizontalAlignment: .center
                        )
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                if let ribbonTextView = self.ribbonText.view {
                    if ribbonTextView.superview == nil {
                        self.addSubview(self.ribbon)
                        self.addSubview(ribbonTextView)
                    }
                    ribbonTextView.bounds = CGRect(origin: .zero, size: ribbonTextSize)
                    
                    if let outline = component.ribbon?.outline, component.tintsColors {
                        // White, its colour the layer's tint (the first at once). The outline is the page's colour: as the
                        // page's own surfaces do (`peerInfoApplyPageColor`), a colour growing more opaque holds the previous
                        // one until the transition ends, one growing clearer switches at once, between two opaque colours it
                        // animates (a ring fading over a page that fades too draws a band).
                        if self.ribbonOutline.image == nil {
                            self.ribbonOutline.image = ribbonOutlineImage
                        }
                        self.ribbonOutline.tintColor = .white
                        let outlineLayer = self.ribbonOutline.layer
                        if self.ribbonOutlineHasTint, self.ribbonOutline.superview != nil, let previous = outlineLayer.layerTintColor, previous != outline.cgColor, case let .curve(duration, _) = transition.animation {
                            if outline.alpha > previous.alpha + 0.001 {
                                outlineLayer.removeAnimation(forKey: "contentsMultiplyColor")
                                outlineLayer.layerTintColor = outline.cgColor
                                outlineLayer.animate(from: previous, to: previous, keyPath: "contentsMultiplyColor", timingFunction: CAMediaTimingFunctionName.linear.rawValue, duration: duration)
                            } else if outline.alpha < previous.alpha - 0.001 {
                                ComponentTransition.immediate.setTintColor(layer: outlineLayer, color: outline)
                            } else {
                                transition.setTintColor(layer: outlineLayer, color: outline)
                            }
                        } else {
                            ComponentTransition.immediate.setTintColor(layer: outlineLayer, color: outline)
                        }
                        self.ribbonOutlineHasTint = true
                        if self.ribbonOutline.superview == nil {
                            self.insertSubview(self.ribbonOutline, belowSubview: self.ribbon)
                        }
                    } else if let _ = component.ribbon?.outline {
                        if self.ribbonOutlineHasTint {
                            self.ribbonOutlineHasTint = false
                            self.ribbonOutline.layer.removeAnimation(forKey: "contentsMultiplyColor")
                            self.ribbonOutline.layer.layerTintColor = nil
                        }
                        if self.ribbonOutline.image == nil || themeUpdated || previousComponent?.ribbon?.outline != component.ribbon?.outline || previousComponent?.tintsColors == true {
                            self.ribbonOutline.image = ribbonOutlineImage
                            self.ribbonOutline.tintColor = component.ribbon?.outline
                            if self.ribbonOutline.superview == nil {
                                self.insertSubview(self.ribbonOutline, belowSubview: self.ribbon)
                            }
                        }
                    } else if self.ribbonOutline.superview != nil {
                        self.ribbonOutline.removeFromSuperview()
                        // An outline that comes back takes its first colour at once.
                        self.ribbonOutlineHasTint = false
                    }

                    // `tintsColors`: drawn again only when its colours change (a theme update alone keeps it).
                    let ribbonColors = ribbon.color.colors(theme: component.theme)
                    let ribbonNeedsImage = component.tintsColors ? (self.ribbon.image == nil || self.ribbonImageColors != ribbonColors) : (self.ribbon.image == nil || themeUpdated || previousComponent?.ribbon?.color != component.ribbon?.color)
                    if ribbonNeedsImage {
                        self.ribbonImageColors = ribbonColors
                        var direction: GradientImageDirection = .mirroredDiagonal
                        if case .custom = ribbon.color {
                            direction = .mirroredDiagonal
                        }
                        self.ribbon.image = generateGradientTintedImage(image: UIImage(bundleImageName: "Premium/GiftRibbon"), colors: ribbonColors, direction: direction)
                    }
                    
                    var ribbonOffset: CGPoint = CGPoint(x: 2.0, y: -2.0)
                    if case .grid = component.mode, component.cornerRadius == nil {
                        ribbonOffset = .zero
                    }
                    
                    if let ribbonImage = self.ribbon.image {
                        self.ribbon.frame = CGRect(origin: CGPoint(x: size.width - ribbonImage.size.width + ribbonOffset.x, y: ribbonOffset.y), size: ribbonImage.size)
                    }
                    if let ribbonOutlineImage = self.ribbonOutline.image {
                        self.ribbonOutline.frame = ribbonOutlineImage.size.centered(around: self.ribbon.center.offsetBy(dx: 0.0, dy: 2.0))
                    }
                    
                    ribbonTextView.transform = CGAffineTransform(rotationAngle: .pi / 4.0)
                    ribbonTextView.center = CGPoint(x: size.width - 22.0 + ribbonOffset.x, y: 22.0 + ribbonOffset.y)
                }
            } else {
                if self.ribbonText.view?.superview != nil {
                    self.ribbonOutline.removeFromSuperview()
                    self.ribbonOutlineHasTint = false
                    self.ribbon.removeFromSuperview()
                    self.ribbonText.view?.removeFromSuperview()
                }
            }
            
            if let peer = component.peer, !component.isPinned && component.mode != .select {
                let avatarNode: AvatarNode
                if let current = self.avatarNode {
                    avatarNode = current
                } else {
                    avatarNode = AvatarNode(font: avatarPlaceholderFont(size: 8.0))
                    self.addSubview(avatarNode.view)
                    self.avatarNode = avatarNode
                }
                
                switch peer {
                case let .peer(peer):
                    avatarNode.setPeer(context: component.context, theme: component.baseTheme ?? component.theme, peer: peer, displayDimensions: CGSize(width: 20.0, height: 20.0))
                case .anonymous:
                    avatarNode.setPeer(context: component.context, theme: component.baseTheme ?? component.theme, peer: nil, overrideImage: .anonymousSavedMessagesIcon(isColored: true))
                }
                
                avatarNode.frame = CGRect(origin: CGPoint(x: 5.0, y: 5.0), size: CGSize(width: 20.0, height: 20.0))
            } else if let avatarNode = self.avatarNode {
                self.avatarNode = nil
                avatarNode.view.removeFromSuperview()
            }
            
            // `tintsColors`: through the transition (a first colour at once: a layer's background colour is nil until set).
            // Off: assigned, as it always was.
            let backgroundLayer = self.backgroundLayer
            let backgroundTransition: ComponentTransition = backgroundLayer.backgroundColor != nil ? transition : .immediate
            func setBackground(_ color: UIColor) {
                if component.tintsColors {
                    backgroundTransition.setBackgroundColor(layer: backgroundLayer, color: color)
                } else {
                    backgroundLayer.backgroundColor = color.cgColor
                }
            }
            if component.glassBackground {
                backgroundLayer.backgroundColor = UIColor.clear.cgColor
            } else if let backgroundColor, let _ = secondBackgroundColor {
                setBackground(backgroundColor)
            } else {
                if [.buttonIcon, .tableIcon].contains(component.mode) {

                } else if case .upgradePreview = component.mode {
                    setBackground(component.theme.list.itemModalBlocksBackgroundColor)
                } else {
                    setBackground(component.theme.list.itemBlocksBackgroundColor)
                }
            }
            
            let backgroundFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - backgroundSize.width) / 2.0), y: floorToScreenPixels((size.height - backgroundSize.height) / 2.0)), size: backgroundSize)
            transition.setFrame(layer: self.backgroundLayer, frame: backgroundFrame)
            transition.setFrame(view: self.containerButton, frame: CGRect(origin: .zero, size: size))

            if component.glassBackground {
                let glassView: GlassBackgroundView
                if let current = self.glassView {
                    glassView = current
                } else {
                    glassView = GlassBackgroundView()
                    glassView.isUserInteractionEnabled = false
                    self.glassView = glassView
                    self.addSubview(glassView)
                }
                // Under everything, the background layer (not a view) included.
                if self.layer.sublayers?.first !== glassView.layer {
                    self.layer.insertSublayer(glassView.layer, at: 0)
                }
                // A collectible: its backdrop, the centre's colour leaning a third to the edge's, nearly opaque, as a
                // coloured glass button. A plain gift: the card's colour, lightly.
                let tint: UIColor
                if let backgroundColor, let secondBackgroundColor {
                    tint = secondBackgroundColor.mixedWith(backgroundColor, alpha: 0.35).withAlphaComponent(0.85)
                } else {
                    tint = component.theme.list.itemBlocksBackgroundColor.withAlphaComponent(0.5)
                }
                transition.setFrame(view: glassView, frame: backgroundFrame)
                glassView.update(size: backgroundFrame.size, cornerRadius: self.backgroundLayer.cornerRadius, isDark: component.theme.overallDarkAppearance, tintColor: GlassBackgroundView.TintColor(kind: .custom(style: .default, color: tint)), isInteractive: false, transition: transition)
            } else if let glassView = self.glassView {
                self.glassView = nil
                glassView.removeFromSuperview()
            }
            
            var iconBackgroundSize: CGSize?
            if component.isEditing {
                if !component.isPinned && backgroundColor != nil {
                    iconBackgroundSize = CGSize(width: 48.0, height: 48.0)
                }
            } else {
                if component.isHidden {
                    iconBackgroundSize = CGSize(width: 30.0, height: 30.0)
                }
            }
            
            if let iconBackgroundSize {
                let iconBackground: UIVisualEffectView
                var iconBackgroundTransition = transition
                if let currentBackground = self.iconBackground {
                    iconBackground = currentBackground
                } else {
                    iconBackgroundTransition = .immediate
                    
                    let blurEffect: UIBlurEffect
                    if #available(iOS 13.0, *) {
                        blurEffect = UIBlurEffect(style: .systemThinMaterialDark)
                    } else {
                        blurEffect = UIBlurEffect(style: .dark)
                    }
                    iconBackground = UIVisualEffectView(effect: blurEffect)
                    iconBackground.clipsToBounds = true
                    self.iconBackground = iconBackground
                    
                    self.addSubview(iconBackground)
                    
                    if !isFirstTime {
                        iconBackground.layer.animateScale(from: 0.01, to: 1.0, duration: 0.2)
                        iconBackground.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
                iconBackgroundTransition.containedViewLayoutTransition.animateView {
                    iconBackground.frame = iconBackgroundSize.centered(around: animationFrame.center)
                    iconBackground.layer.cornerRadius = iconBackgroundSize.width / 2.0
                }
            } else if let iconBackground = self.iconBackground {
                self.iconBackground = nil
                iconBackground.layer.animateAlpha(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    iconBackground.removeFromSuperview()
                })
                iconBackground.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false)
            }
            
            if component.isPinned || (component.isEditing && backgroundColor != nil) {
                let pinnedIcon: UIImageView
                if let currentIcon = self.pinnedIcon {
                    pinnedIcon = currentIcon
                } else {
                    pinnedIcon = UIImageView(image: UIImage(bundleImageName: !component.isPinned ? "Peer Info/PinnedLargeIcon" : "Peer Info/PinnedIcon")?.withRenderingMode(.alwaysTemplate))
                    self.pinnedIcon = pinnedIcon
                    self.addSubview(pinnedIcon)
                    
                    if !isFirstTime {
                        pinnedIcon.layer.animateScale(from: 0.01, to: 1.0, duration: 0.2)
                        pinnedIcon.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
                
                if component.isPinned {
                    pinnedIcon.frame = CGRect(origin: CGPoint(x: 3.0, y: 3.0), size: CGSize(width: 24.0, height: 24.0))
                    pinnedIcon.tintColor = backgroundColor == nil ? component.theme.list.itemSecondaryTextColor : .white
                } else {
                    let iconSize = CGSize(width: 48.0, height: 48.0)
                    pinnedIcon.frame = iconSize.centered(around: animationFrame.center)
                    pinnedIcon.tintColor = .white
                }
            } else if let pinnedIcon = self.pinnedIcon {
                self.pinnedIcon = nil
                pinnedIcon.layer.animateAlpha(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    pinnedIcon.removeFromSuperview()
                })
                pinnedIcon.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false)
            }
            
            if component.isDateLocked {
                let dateLockedIcon: UIImageView
                if let currentIcon = self.dateLockedIcon {
                    dateLockedIcon = currentIcon
                } else {
                    dateLockedIcon = UIImageView(image: UIImage(bundleImageName: "Peer Info/DateLockedIcon")?.withRenderingMode(.alwaysTemplate))
                    self.dateLockedIcon = dateLockedIcon
                    self.addSubview(dateLockedIcon)
                }
                dateLockedIcon.frame = CGRect(origin: CGPoint(x: 3.0, y: 3.0), size: CGSize(width: 24.0, height: 24.0))
                dateLockedIcon.tintColor = component.theme.list.itemDestructiveColor
            } else if let dateLockedIcon = self.dateLockedIcon {
                self.dateLockedIcon = nil
                dateLockedIcon.removeFromSuperview()
            }
                        
            if component.isHidden && !component.isEditing {
                let hiddenIcon: UIImageView
                if let currentIcon = self.hiddenIcon {
                    hiddenIcon = currentIcon
                } else {
                    hiddenIcon = UIImageView(image: generateTintedImage(image: UIImage(bundleImageName: "Peer Info/HiddenIcon"), color: .white))
                    self.hiddenIcon = hiddenIcon
                    self.addSubview(hiddenIcon)
                    
                    if !isFirstTime {
                        hiddenIcon.layer.animateScale(from: 0.01, to: 1.0, duration: 0.2)
                        hiddenIcon.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                    }
                }
                
                let iconSize = CGSize(width: 30.0, height: 30.0)
                hiddenIcon.frame = iconSize.centered(around: animationFrame.center)
            } else if let hiddenIcon = self.hiddenIcon {
                self.hiddenIcon = nil
                hiddenIcon.layer.animateAlpha(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false, completion: { _ in
                    hiddenIcon.removeFromSuperview()
                })
                hiddenIcon.layer.animateScale(from: 1.0, to: 0.01, duration: 0.2, removeOnCompletion: false)
            }

            if let resellPrice = component.resellPrice {
                let labelColor = UIColor.white
                let attributes = MarkdownAttributes(
                    body: MarkdownAttributeSet(font: Font.semibold(11.0), textColor: labelColor),
                    bold: MarkdownAttributeSet(font: Font.semibold(11.0), textColor: labelColor),
                    link: MarkdownAttributeSet(font: Font.regular(11.0), textColor: labelColor),
                    linkAttribute: { contents in
                        return (TelegramTextAttributes.URL, contents)
                    }
                )
                let dateTimeFormat = component.context.sharedContext.currentPresentationData.with { $0 }.dateTimeFormat
                let amountText: String
                switch component.resellPriceCurrency {
                case .stars:
                    amountText = presentationStringsFormattedNumber(Int32(clamping: resellPrice), dateTimeFormat.groupingSeparator)
                case .ton:
                    amountText = formatTonAmountText(resellPrice, dateTimeFormat: dateTimeFormat, maxDecimalPositions: 2)
                }
                let labelText = NSMutableAttributedString(attributedString: parseMarkdownIntoAttributedString("# \(amountText)", attributes: attributes))
                let range = (labelText.string as NSString).range(of: "#")
                if range.location != NSNotFound {
                    labelText.addAttribute(NSAttributedString.Key.font, value: Font.semibold(10.0), range: range)
                    let glyph: ChatTextInputTextCustomEmojiAttribute.Custom = component.resellPriceCurrency == .ton ? .ton(tinted: true) : .stars(tinted: true)
                    labelText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: glyph), range: range)
                    labelText.addAttribute(.kern, value: -1.5, range: NSRange(location: range.upperBound, length: 1))
                }
                
                if let reselLabelCurrency = self.reselLabelCurrency, reselLabelCurrency != component.resellPriceCurrency {
                    self.reselLabel.view?.removeFromSuperview()
                    self.reselLabel = ComponentView<Empty>()
                }
                self.reselLabelCurrency = component.resellPriceCurrency
                let resellSize = self.reselLabel.update(
                    transition: transition,
                    component: AnyComponent(
                        MultilineTextWithEntitiesComponent(
                            context: component.context,
                            animationCache: component.context.animationCache,
                            animationRenderer: component.context.animationRenderer,
                            placeholderColor: .white,
                            text: .plain(labelText),
                            horizontalAlignment: .center
                        )
                    ),
                    environment: {},
                    containerSize: availableSize
                )
                
                let resellFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - resellSize.width) / 2.0), y: size.height - 20.0), size: resellSize)
                
                let resellBackground: BlurredBackgroundView
                var resellBackgroundTransition = transition
                if let currentBackground = self.resellBackground {
                    resellBackground = currentBackground
                } else {
                    resellBackgroundTransition = .immediate
                    
                    resellBackground = BlurredBackgroundView(color: UIColor(rgb: 0x000000, alpha: 0.3), enableBlur: true)
                    resellBackground.clipsToBounds = true
                    self.resellBackground = resellBackground
                    
                    self.addSubview(resellBackground)
                }
                let resellBackgroundFrame = resellFrame.insetBy(dx: -6.0, dy: -4.0)
                resellBackgroundTransition.setFrame(view: resellBackground, frame: resellBackgroundFrame)
                resellBackground.update(size: resellBackgroundFrame.size, cornerRadius: resellBackgroundFrame.size.height / 2.0, transition: resellBackgroundTransition.containedViewLayoutTransition)
                
                if let resellLabelView = self.reselLabel.view {
                    if resellLabelView.superview == nil {
                        self.addSubview(resellLabelView)
                    }
                    transition.setFrame(view: resellLabelView, frame: resellFrame)
                }
            } else {
                self.reselLabel.view?.removeFromSuperview()
                if let resellBackground = self.resellBackground {
                    self.resellBackground = nil
                    resellBackground.removeFromSuperview()
                }
            }
            
            var drawsSelection = false
            switch component.mode {
            case .generic, .grid, .upgradePreview:
                drawsSelection = true
            case .profile:
                if case .trimmedBackground = component.selectionStyle {
                    drawsSelection = true
                }
            default:
                break
            }
            switch component.mode {
            case _ where drawsSelection:
                let lineWidth: CGFloat = 2.0
                var selectionFrame = backgroundFrame.insetBy(dx: 2.0, dy: 2.0)
                
                var cornerRadius: CGFloat
                switch component.style {
                case .glass:
                    cornerRadius = 14.0
                case .legacy:
                    cornerRadius = 6.0
                }
                if case .upgradePreview = component.mode {
                    cornerRadius = 13.0
                }
                
                var selectionColor = UIColor.white
                if case .upgradePreview = component.mode, case let .preview(attributes, _) = component.subject, attributes.count == 1 {
                    selectionColor = component.theme.list.itemAccentColor
                }
                if case let .trimmedBackground(color) = component.selectionStyle {
                    selectionFrame = backgroundFrame
                    cornerRadius = self.backgroundLayer.cornerRadius - lineWidth * 0.5
                    selectionColor = color
                    self.updateBackgroundTrim(isTrimmed: component.isSelected, backgroundSize: backgroundFrame.size, cornerRadius: self.backgroundLayer.cornerRadius, inset: lineWidth * 2.0, animated: !transition.animation.isImmediate)
                }
                
                if component.isSelected {
                    let selectionLayer: SimpleShapeLayer
                    if let current = self.selectionLayer {
                        selectionLayer = current
                        // The item can be resized while selected (a rotation, or iPhone Duo folding or unfolding),
                        // so the outline follows the background rather than keeping the size it was created at.
                        selectionLayer.strokeColor = selectionColor.cgColor
                        transition.setFrame(layer: selectionLayer, frame: selectionFrame)
                        transition.setShapeLayerPath(layer: selectionLayer, path: CGPath(roundedRect: CGRect(origin: .zero, size: selectionFrame.size).insetBy(dx: lineWidth / 2.0, dy: lineWidth / 2.0), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
                    } else {
                        selectionLayer = SimpleShapeLayer()
                        self.selectionLayer = selectionLayer
                        if self.ribbon.layer.superlayer != nil {
                            self.layer.insertSublayer(selectionLayer, below: self.ribbon.layer)
                        } else {
                            self.layer.addSublayer(selectionLayer)
                        }
                        
                        selectionLayer.fillColor = UIColor.clear.cgColor
                        selectionLayer.strokeColor = selectionColor.cgColor
                        selectionLayer.lineWidth = lineWidth
                        selectionLayer.frame = selectionFrame
                        selectionLayer.path = CGPath(roundedRect: CGRect(origin: .zero, size: selectionFrame.size).insetBy(dx: lineWidth / 2.0, dy: lineWidth / 2.0), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
                        
                        if !transition.animation.isImmediate {
                            let initialPath = CGPath(roundedRect: CGRect(origin: .zero, size: selectionFrame.size).insetBy(dx: 0.0, dy: 0.0), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
                            selectionLayer.animate(from: initialPath, to: selectionLayer.path as AnyObject, keyPath: "path", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.2)
                            selectionLayer.animateShapeLineWidth(from: 0.0, to: lineWidth, duration: 0.2)
                        }
                    }
                    
                } else if let selectionLayer = self.selectionLayer {
                    self.selectionLayer = nil
                    
                    let targetPath = CGPath(roundedRect: CGRect(origin: .zero, size: selectionFrame.size).insetBy(dx: 0.0, dy: 0.0), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)
                    selectionLayer.animate(from: selectionLayer.path, to: targetPath, keyPath: "path", timingFunction: CAMediaTimingFunctionName.easeInEaseOut.rawValue, duration: 0.2, removeOnCompletion: false)
                    selectionLayer.animateShapeLineWidth(from: selectionLayer.lineWidth, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        selectionLayer.removeFromSuperlayer()
                    })
                }
            default:
                break
            }
            
            if case .select = component.mode {
                var checkFrame = CGRect(origin: CGPoint(x: 4.0, y: 4.0), size: CGSize(width: 26.0, height: 26.0))
                let checkTheme: CheckNodeTheme
                if case .uniqueGift = component.subject {
                    checkTheme = CheckNodeTheme(theme: component.theme, style: .overlay)
                } else {
                    checkTheme = CheckNodeTheme(theme: component.theme, style: .plain)
                    checkFrame = checkFrame.insetBy(dx: 2.0, dy: 2.0)
                }
                
                var isAnimated = true
                let checkLayer: CheckLayer
                if let current = self.checkLayer {
                    checkLayer = current
                } else {
                    isAnimated = false
                    checkLayer = CheckLayer(theme: checkTheme)
                    self.checkLayer = checkLayer
                    self.layer.addSublayer(checkLayer)
                }
                
                checkLayer.theme = checkTheme
                checkLayer.frame = checkFrame
                checkLayer.setSelected(component.isSelected, animated: isAnimated)
            }
            
            if let outline = component.outline {
                let lineWidth: CGFloat = 2.0
                let outlineFrame = backgroundFrame
                let hasRibbon = self.ribbon.layer.superlayer != nil
                let outlineRenderState = OutlineRenderState(
                    size: outlineFrame.size,
                    cornerRadius: cornerRadius,
                    outline: outline,
                    hasRibbon: hasRibbon,
                    themeId: ObjectIdentifier(component.theme)
                )
                
                let outlineLayer: SimpleLayer
                if let current = self.outlineLayer {
                    outlineLayer = current
                } else {
                    outlineLayer = SimpleLayer()
                    self.outlineLayer = outlineLayer
                }
                
                if hasRibbon {
                    self.layer.insertSublayer(outlineLayer, below: self.ribbon.layer)
                } else if outlineLayer.superlayer == nil {
                    self.layer.addSublayer(outlineLayer)
                }
                
                if self.outlineRenderState != outlineRenderState {
                    let image = generateImage(outlineFrame.size, rotatedContext: { size, context in
                        context.clear(CGRect(origin: .zero, size: size))
                        
                        context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: outlineFrame.size), cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
                        context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: outlineFrame.size).insetBy(dx: lineWidth, dy: lineWidth), cornerWidth: cornerRadius - 2.0, cornerHeight: cornerRadius - 2.0, transform: nil))
                        
                        context.clip(using: .evenOdd)
                        
                        var locations: [CGFloat] = [0.0, 1.0]
                        let colors: [CGColor] = outline.colors(theme: component.theme).map { $0.cgColor }
                        
                        let colorSpace = CGColorSpaceCreateDeviceRGB()
                        let gradient = CGGradient(colorsSpace: colorSpace, colors: colors as CFArray, locations: &locations)!
                        
                        context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: CGGradientDrawingOptions())
                        
                        context.resetClip()
                        
                        if let _ = component.ribbon, let ribbonOutline = ribbonOutlineImage, let cgImage = ribbonOutline.cgImage {
                            context.saveGState()
                            
                            context.translateBy(x: 0.0, y: size.height)
                            context.scaleBy(x: 1.0, y: -1.0)
                            
                            var maskY = 91.0 - UIScreenPixel
                            if size.height < 121.0 {
                                maskY = 57.0 - UIScreenPixel
                            }
                            
                            context.clip(to: CGRect(origin: CGPoint(x: size.width - 58.0 - UIScreenPixel, y: maskY), size: ribbonOutline.size), mask: cgImage)
                            context.setBlendMode(.clear)
                            context.setFillColor(UIColor.clear.cgColor)
                            context.fill(CGRect(origin: .zero, size: size))
                            
                            context.restoreGState()
                        }
                    })
                    outlineLayer.contents = image?.cgImage
                    self.outlineRenderState = outlineRenderState
                }
                
                transition.setFrame(layer: outlineLayer, frame: outlineFrame)
            } else if let outlineLayer = self.outlineLayer {
                self.outlineLayer = nil
                self.outlineRenderState = nil
                outlineLayer.removeFromSuperlayer()
            }
            
            if let _ = component.action {
                self.addSubview(self.containerButton)
                self.containerButton.isUserInteractionEnabled = true
            } else {
                self.containerButton.isUserInteractionEnabled = false
            }
            
            // VoiceOver: a tile is one element, selected while it is the chosen one. A collectible reads "Title #number"
            // (the model picture and the ribbon number on screen); a Premium or Stars gift reads the gift (its emoji when
            // it has no title) and the texts on the tile, its ribbon ("-35%", "limited") last. A tappable tile is its
            // button; otherwise the tile itself is the element, which a wrapping button (PlainButtonComponent) reads.
            var accessibilityLabel: String?
            if case let .uniqueGift(gift, _) = component.subject {
                var label = gift.title
                if let ribbon = component.ribbon, !ribbon.text.isEmpty {
                    label += " \(ribbon.text)"
                } else {
                    label += " #\(gift.number)"
                }
                accessibilityLabel = label
            } else {
                var giftName: String?
                if case let .starGift(gift, _) = component.subject {
                    giftName = gift.title
                    if giftName == nil {
                        for case let .Sticker(displayText, _, _) in gift.file.attributes where !displayText.isEmpty {
                            giftName = displayText
                            break
                        }
                    }
                    if giftName == nil {
                        // A gift with neither a title nor an emoji: name what the tile gives.
                        giftName = component.strings.Gift_View_Title
                    }
                }
                // "#" in a price or label is where the Stars glyph is drawn.
                func shownText(_ text: String?) -> String? {
                    guard let text else {
                        return nil
                    }
                    let cleaned = text.replacingOccurrences(of: "**", with: "").replacingOccurrences(of: "#", with: "").split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
                    return cleaned.isEmpty ? nil : cleaned
                }
                var price: String?
                switch component.subject {
                case let .premium(_, priceValue), let .starGift(_, priceValue):
                    price = priceValue
                default:
                    break
                }
                let texts: [String] = [giftName, shownText(component.title), shownText(component.subtitle), shownText(price), shownText(component.label), shownText(component.ribbon?.text)].compactMap { $0 }
                accessibilityLabel = texts.isEmpty ? nil : texts.joined(separator: ", ")
            }
            let accessibilityTraits: UIAccessibilityTraits = component.isSelected ? [.button, .selected] : .button
            // Tiles of a grid are read on their own; a tile used as an icon beside text that already names the gift
            // (alerts, table rows, the auction panel) is not. `.thumbnail` and `.preview` are what message bubbles show:
            // the chat screen keeps its own accessibility (its pass is separate), so those keep their tree as it was.
            enum TileRole {
                case grid
                case icon
                case untouched
            }
            let role: TileRole
            switch component.mode {
            case .generic, .profile, .grid, .select, .upgradePreview:
                role = .grid
            case .buttonIcon, .tableIcon, .header:
                role = .icon
            case .thumbnail, .preview:
                role = component.action != nil ? .grid : .untouched
            }
            if role == .untouched {
                // As before this pass: nothing set here.
            } else if component.action != nil {
                self.containerButton.isAccessibilityElement = true
                self.containerButton.accessibilityLabel = accessibilityLabel
                self.containerButton.accessibilityTraits = accessibilityTraits
                self.isAccessibilityElement = false
                self.accessibilityElementsHidden = false
            } else if role == .grid {
                self.containerButton.isAccessibilityElement = false
                self.isAccessibilityElement = accessibilityLabel != nil
                self.accessibilityLabel = accessibilityLabel
                self.accessibilityTraits = component.isSelected ? [.staticText, .selected] : .staticText
                self.accessibilityElementsHidden = false
            } else {
                self.containerButton.isAccessibilityElement = false
                self.isAccessibilityElement = false
                self.accessibilityLabel = nil
                self.accessibilityElementsHidden = true
            }
            if role != .untouched {
                // The pin glyph on a pinned tile is read as the tile's value.
                let pinnedValue: String? = component.isPinned ? component.strings.VoiceOver_ChatList_Pinned : nil
                if component.action != nil {
                    self.containerButton.accessibilityValue = pinnedValue
                } else if role == .grid {
                    self.accessibilityValue = pinnedValue
                }
                self.pinnedIcon?.isAccessibilityElement = false
                self.pinnedIcon?.accessibilityElementsHidden = true
                // The ribbon's text is part of that label.
                self.ribbon.accessibilityElementsHidden = true
                self.ribbonOutline.accessibilityElementsHidden = true
                self.ribbonText.view?.isAccessibilityElement = false
                self.ribbonText.view?.accessibilityElementsHidden = true
            }
            
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

public final class StarsButtonContentComponent: Component {
    let context: AccountContext
    let text: String
    let color: UIColor
    let tinted: Bool
    let starsColor: UIColor?
    let font: UIFont
    let height: CGFloat
    
    public init(
        context: AccountContext,
        text: String,
        color: UIColor,
        tinted: Bool = false,
        starsColor: UIColor? = nil,
        font: UIFont = Font.semibold(11.0),
        height: CGFloat = 30.0
    ) {
        self.context = context
        self.text = text
        self.color = color
        self.tinted = tinted
        self.starsColor = starsColor
        self.font = font
        self.height = height
    }

    public static func ==(lhs: StarsButtonContentComponent, rhs: StarsButtonContentComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.color != rhs.color {
            return false
        }
        if lhs.tinted != rhs.tinted {
            return false
        }
        if lhs.starsColor != rhs.starsColor {
            return false
        }
        if lhs.font != rhs.font {
            return false
        }
        if lhs.height != rhs.height {
            return false
        }
        return true
    }

    public final class View: UIView {
        private var component: StarsButtonContentComponent?
        private weak var componentState: EmptyComponentState?
        
        private let backgroundLayer = SimpleLayer()
        private let title = ComponentView<Empty>()
        
        private var starsLayer: StarsButtonEffectLayer?
        
        override init(frame: CGRect) {
            super.init(frame: frame)
            
            self.layer.addSublayer(self.backgroundLayer)
            self.backgroundLayer.masksToBounds = true
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        func update(component: StarsButtonContentComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component
            self.componentState = state
            
            var textColor = component.color
            if component.tinted {
                textColor = .white
            }
                        
            let attributedText = NSMutableAttributedString(string: component.text, font: component.font, textColor: textColor)
            let range = (attributedText.string as NSString).range(of: "#")
            if range.location != NSNotFound {
                attributedText.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: 0, file: nil, custom: .stars(tinted: component.tinted)), range: range)
                attributedText.addAttribute(.font, value: Font.semibold(component.tinted ? 14.0 : 15.0), range: range)
                attributedText.addAttribute(.baselineOffset, value: -3.0, range: range)
                attributedText.addAttribute(.baselineOffset, value: 1.5, range: NSRange(location: range.upperBound + 1, length: attributedText.length - range.upperBound - 1))
                attributedText.addAttribute(.kern, value: -1.5, range: NSRange(location: range.upperBound, length: 1))
            }
        
            let titleSize = self.title.update(
                transition: transition,
                component: AnyComponent(
                    MultilineTextWithEntitiesComponent(
                        context: component.context,
                        animationCache: component.context.animationCache,
                        animationRenderer: component.context.animationRenderer,
                        placeholderColor: .white,
                        text: .plain(attributedText)
                    )
                ),
                environment: {},
                containerSize: availableSize
            )
            
            let padding: CGFloat = 9.0
            let size = CGSize(width: titleSize.width + padding * 2.0, height: component.height)
            
            if let starsColor = component.starsColor {
                let starsLayer: StarsButtonEffectLayer
                if let current = self.starsLayer {
                    starsLayer = current
                } else {
                    starsLayer = StarsButtonEffectLayer()
                    self.layer.addSublayer(starsLayer)
                    self.starsLayer = starsLayer
                }
                starsLayer.masksToBounds = true
                starsLayer.frame = CGRect(origin: .zero, size: size)
                starsLayer.update(color: starsColor, size: size)
                starsLayer.cornerRadius = size.height * 0.5
            } else {
                self.starsLayer?.removeFromSuperlayer()
                self.starsLayer = nil
            }
            
            let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - titleSize.width) / 2.0), y: floorToScreenPixels((size.height - titleSize.height) / 2.0)), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: titleFrame)
            }
            
            let backgroundColor: UIColor
            if component.color.rgb == 0xd3720a {
                backgroundColor = UIColor(rgb: 0xffc83d, alpha: 0.2)
            } else {
                if component.tinted {
                    backgroundColor = component.color
                } else {
                    backgroundColor = component.color.withAlphaComponent(0.1)
                }
            }
            
            transition.setBackgroundColor(layer: self.backgroundLayer, color: backgroundColor)
            transition.setFrame(layer: self.backgroundLayer, frame: CGRect(origin: .zero, size: size))
            self.backgroundLayer.cornerRadius = size.height / 2.0
                        
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}

private final class StarsButtonEffectLayer: SimpleLayer {
    let emitterLayer = CAEmitterLayer()
    
    override init() {
        super.init()
        
        self.addSublayer(self.emitterLayer)
    }
    
    override init(layer: Any) {
        super.init(layer: layer)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    private func setup(color: UIColor) {
        let emitter = CAEmitterCell()
        emitter.name = "emitter"
        emitter.contents = UIImage(bundleImageName: "Premium/Stars/Particle")?.cgImage
        emitter.birthRate = 14.0
        emitter.lifetime = 2.0
        emitter.velocity = 12.0
        emitter.velocityRange = 3
        emitter.scale = 0.1
        emitter.scaleRange = 0.08
        emitter.alphaRange = 0.1
        emitter.emissionRange = .pi * 2.0
        emitter.setValue(3.0, forKey: "mass")
        emitter.setValue(2.0, forKey: "massRange")
        
        let staticColors: [Any] = [
            color.withAlphaComponent(0.0).cgColor,
            color.cgColor,
            color.cgColor,
            color.withAlphaComponent(0.0).cgColor
        ]
        let staticColorBehavior = CAEmitterCell.createEmitterBehavior(type: "colorOverLife")
        staticColorBehavior.setValue(staticColors, forKey: "colors")
        emitter.setValue([staticColorBehavior], forKey: "emitterBehaviors")
        
        self.emitterLayer.emitterCells = [emitter]
    }
    
    func update(color: UIColor, size: CGSize) {
        if self.emitterLayer.emitterCells == nil {
            self.setup(color: color)
        }
        self.emitterLayer.emitterShape = .circle
        self.emitterLayer.emitterSize = CGSize(width: size.width * 0.7, height: size.height * 0.7)
        self.emitterLayer.emitterMode = .surface
        self.emitterLayer.frame = CGRect(origin: .zero, size: size)
        self.emitterLayer.emitterPosition = CGPoint(x: size.width / 2.0, y: size.height / 2.0)
    }
}

private var ribbonOutlineImage: UIImage? = {
    if let image = UIImage(bundleImageName: "Premium/GiftRibbon") {
        return generateScaledImage(image: image, size: CGSize(width: image.size.width + 8.0, height: image.size.height + 8.0), opaque: false)?.withRenderingMode(.alwaysTemplate)
    } else {
        return UIImage()
    }
}()
