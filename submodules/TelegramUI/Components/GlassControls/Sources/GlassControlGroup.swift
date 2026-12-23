import Foundation
import UIKit
import Display
import TelegramPresentationData
import ComponentFlow
import GlassBackgroundComponent
import PlainButtonComponent
import BundleIconComponent
import MultilineTextComponent
import LottieComponent

public final class GlassControlGroupComponent: Component {
    public final class Item: Equatable {
        public enum Content: Equatable {
            case icon(String)
            case text(String)
            case animation(String)
            case customIcon(id: AnyHashable, component: AnyComponent<Empty>, insets: UIEdgeInsets)
            
            enum Id: Hashable {
                case icon(String)
                case text(String)
                case animation(String)
                case customIcon(AnyHashable)
            }
            
            var id: Id {
                switch self {
                case let .icon(icon):
                    return .icon(icon)
                case let .text(text):
                    return .text(text)
                case let .animation(animation):
                    return .animation(animation)
                case let .customIcon(id, _, _):
                    return .customIcon(id)
                }
            }
        }
        
        public let id: AnyHashable
        public let content: Content
        /// Overrides the group's foreground colour for this item's content (a destructive action's red, say).
        public let foregroundColor: UIColor?
        public let action: (() -> Void)?
        /// VoiceOver label of an item without text of its own (an icon, an animation); a text item reads its text.
        public let accessibilityLabel: String?

        public init(id: AnyHashable, content: Content, foregroundColor: UIColor? = nil, action: (() -> Void)?, accessibilityLabel: String? = nil) {
            self.id = id
            self.content = content
            self.foregroundColor = foregroundColor
            self.action = action
            self.accessibilityLabel = accessibilityLabel
        }
        
        public static func ==(lhs: Item, rhs: Item) -> Bool {
            if lhs.id != rhs.id {
                return false
            }
            if lhs.accessibilityLabel != rhs.accessibilityLabel {
                return false
            }
            if lhs.content != rhs.content {
                return false
            }
            if lhs.foregroundColor != rhs.foregroundColor {
                return false
            }
            if (lhs.action == nil) != (rhs.action == nil) {
                return false
            }
            return true
        }
    }

    public enum Background: Equatable {
        case panel
        case activeTint(inset: Bool)
        case color(UIColor)
    }

    public let theme: PresentationTheme
    public let preferClearGlass: Bool
    public let background: Background
    public let items: [Item]
    public let minWidth: CGFloat
    public let textHorizontalInset: CGFloat
    /// Blurs what shows through the glass (`GlassBackgroundView.nativeBlurRadius`); clear glass over a busy backdrop.
    public let glassBlurRadius: CGFloat?

    public init(
        theme: PresentationTheme,
        preferClearGlass: Bool,
        background: Background,
        items: [Item],
        minWidth: CGFloat,
        textHorizontalInset: CGFloat = 10.0,
        glassBlurRadius: CGFloat? = nil
    ) {
        self.theme = theme
        self.preferClearGlass = preferClearGlass
        self.background = background
        self.items = items
        self.minWidth = minWidth
        self.textHorizontalInset = textHorizontalInset
        self.glassBlurRadius = glassBlurRadius
    }

    public static func ==(lhs: GlassControlGroupComponent, rhs: GlassControlGroupComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.preferClearGlass != rhs.preferClearGlass {
            return false
        }
        if lhs.background != rhs.background {
            return false
        }
        if lhs.items != rhs.items {
            return false
        }
        if lhs.minWidth != rhs.minWidth {
            return false
        }
        if lhs.textHorizontalInset != rhs.textHorizontalInset {
            return false
        }
        if lhs.glassBlurRadius != rhs.glassBlurRadius {
            return false
        }
        return true
    }
    
    private struct ItemId: Hashable {
        let id: AnyHashable
        let contentId: AnyHashable
        
        init(id: AnyHashable, contentId: AnyHashable) {
            self.id = id
            self.contentId = contentId
        }
    }

    public final class View: UIView {
        private let backgroundView: GlassBackgroundView
        private var itemViews: [ItemId: ComponentView<Empty>] = [:]
        private var animations: [ItemId: ActionSlot<Void>] = [:]
        
        private var component: GlassControlGroupComponent?
        private weak var state: EmptyComponentState?
        private var isGlassHidden = false
        private var lastGlassParams: (size: CGSize, tintColor: GlassBackgroundView.TintColor, isDark: Bool)?

        public func setGlassHidden(_ isHidden: Bool, transition: ComponentTransition) {
            self.isGlassHidden = isHidden
            guard let params = self.lastGlassParams else {
                return
            }
            self.backgroundView.update(size: params.size, cornerRadius: params.size.height * 0.5, isDark: params.isDark, tintColor: params.tintColor, isInteractive: true, isVisible: !isHidden, transition: transition)
        }

        /// The source for a context menu one of the group's items opens: the group's glass, which morphs into the menu
        /// whole, as a navigation-bar pill of several buttons does.
        public var menuSourceView: UIView {
            return self.backgroundView
        }

        override public init(frame: CGRect) {
            self.backgroundView = GlassBackgroundView()
            self.backgroundView.morphsIntoContextMenu = true
            
            super.init(frame: frame)
            
            self.addSubview(self.backgroundView)
        }
        
        required public init(coder aDecoder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        public func itemView(id: AnyHashable) -> UIView? {
            for (itemId, itemView) in self.itemViews {
                if itemId.id == id {
                    return itemView.view
                }
            }
            return nil
        }
        
        func update(component: GlassControlGroupComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            let alphaTransition: ComponentTransition = transition.animation.isImmediate ? .immediate : .easeInOut(duration: 0.2)
            
            self.component = component
            self.state = state
            
            let foregroundColor: UIColor
            let tintColor: GlassBackgroundView.TintColor
            switch component.background {
            case .panel:
                foregroundColor = component.theme.chat.inputPanel.panelControlColor
                tintColor = .init(kind: component.preferClearGlass ? .clear : .panel)
            case let .activeTint(inset):
                foregroundColor = component.theme.list.itemCheckColors.foregroundColor
                if inset {
                    tintColor = .init(kind: component.preferClearGlass ? .clear : .panel, innerColor: component.theme.list.itemCheckColors.fillColor)
                } else {
                    tintColor = .init(kind: .custom(style: component.preferClearGlass ? .clear : .default, color: component.theme.list.itemCheckColors.fillColor))
                }
            case let .color(color):
                foregroundColor = .white
                tintColor = .init(kind: .custom(style: component.preferClearGlass ? .clear : .default, color: color))
            }
            
            var contentsWidth: CGFloat = 0.0
            var validIds: [AnyHashable] = []
            var isInteractive = false
            for item in component.items {
                let itemId = ItemId(id: item.id, contentId: item.content.id)
                
                validIds.append(itemId)
                
                let itemView: ComponentView<Empty>
                var itemTransition = transition
                if let current = self.itemViews[itemId] {
                    itemView = current
                } else {
                    itemView = ComponentView()
                    self.itemViews[itemId] = itemView
                    itemTransition = itemTransition.withAnimation(.none)
                }
                
                if item.action != nil {
                    isInteractive = true
                }
                
                let itemForegroundColor = item.foregroundColor ?? foregroundColor
                let content: AnyComponent<Empty>
                var itemInsets = UIEdgeInsets()
                switch item.content {
                case let .icon(name):
                    content = AnyComponent(BundleIconComponent(
                        name: name,
                        tintColor: itemForegroundColor
                    ))
                case let .text(string):
                    content = AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: string, font: Font.medium(17.0), textColor: itemForegroundColor))
                    ))
                    itemInsets.left = component.textHorizontalInset
                    itemInsets.right = itemInsets.left
                case let .animation(name):
                    let playOnce: ActionSlot<Void>
                    if let current = self.animations[itemId] {
                        playOnce = current
                    } else {
                        playOnce = ActionSlot()
                        self.animations[itemId] = playOnce
                    }
                    content = AnyComponent(LottieComponent(
                        content: LottieComponent.AppBundleContent(name: name),
                        color: itemForegroundColor,
                        size: CGSize(width: 32.0, height: 32.0),
                        playOnce: playOnce
                    ))
                case let .customIcon(_, customIcon, insets):
                    content = customIcon
                    itemInsets.left = insets.left
                    itemInsets.right = insets.right
                }
                
                var minItemWidth: CGFloat = availableSize.height
                if component.items.count == 1 {
                    minItemWidth = max(minItemWidth, component.minWidth)
                }
                
                let itemSize = itemView.update(
                    transition: itemTransition,
                    component: AnyComponent(PlainButtonComponent(
                        content: content,
                        minSize: CGSize(width: minItemWidth, height: availableSize.height),
                        contentInsets: itemInsets,
                        action: { [weak self] in
                            item.action?()
                            
                            if case .animation = item.content {
                                self?.animations[itemId]?.invoke(Void())
                            }
                        },
                        isEnabled: item.action != nil,
                        animateAlpha: false,
                        animateScale: false,
                        animateContents: false,
                        accessibility: glassControlItemAccessibilityLabel(item).map { ComponentAccessibility(label: $0) }
                    )),
                    environment: {},
                    containerSize: CGSize(width: availableSize.width, height: availableSize.height)
                )
                let itemFrame = CGRect(origin: CGPoint(x: contentsWidth, y: 0.0), size: itemSize)
                
                if let itemComponentView = itemView.view {
                    var animateIn = false
                    if itemComponentView.superview == nil {
                        animateIn = true
                        self.backgroundView.contentView.addSubview(itemComponentView)
                        itemComponentView.alpha = 0.0
                    }
                    itemTransition.setFrame(view: itemComponentView, frame: itemFrame)
                    alphaTransition.setAlpha(view: itemComponentView, alpha: item.action != nil ? 1.0 : 0.5)
                    
                    if animateIn {
                        alphaTransition.animateBlur(layer: itemComponentView.layer, fromRadius: 8.0, toRadius: 0.0)
                    }
                }
                
                contentsWidth += itemSize.width
            }
            
            var removeIds: [ItemId] = []
            for (id, itemView) in self.itemViews {
                if !validIds.contains(id) {
                    removeIds.append(id)
                    if let itemComponentView = itemView.view {
                        alphaTransition.setAlpha(view: itemComponentView, alpha: 0.0, completion: { [weak itemComponentView] _ in
                            itemComponentView?.removeFromSuperview()
                        })
                        alphaTransition.animateBlur(layer: itemComponentView.layer, fromRadius: 0.0, toRadius: 8.0, removeOnCompletion: false)
                    }
                    self.animations[id] = nil
                }
            }
            for id in removeIds {
                self.itemViews.removeValue(forKey: id)
            }
            
            let size = CGSize(width: contentsWidth, height: availableSize.height)
            transition.setFrame(view: self.backgroundView, frame: CGRect(origin: CGPoint(), size: size))
            
            self.lastGlassParams = (size, tintColor, component.theme.overallDarkAppearance)
            self.backgroundView.nativeBlurRadius = component.glassBlurRadius
            self.backgroundView.update(size: size, cornerRadius: size.height * 0.5, isDark: component.theme.overallDarkAppearance, tintColor: tintColor, isInteractive: true, isVisible: !self.isGlassHidden, transition: transition)
            self.backgroundView.isUserInteractionEnabled = isInteractive
            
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

/// The label VoiceOver reads for a control group item: the label given, else the text the item shows.
func glassControlItemAccessibilityLabel(_ item: GlassControlGroupComponent.Item) -> String? {
    if let accessibilityLabel = item.accessibilityLabel {
        return accessibilityLabel
    }
    switch item.content {
    case let .text(text):
        return text.isEmpty ? nil : text
    case let .icon(name):
        // A standard navigation glyph reads its name ("Close").
        return ComponentAccessibilityStrings.label(navigationIconName: name)
    case let .animation(name):
        // The animated "…" glyph opens a menu.
        return name == "anim_morewide" ? ComponentAccessibilityStrings.more : nil
    case .customIcon:
        return nil
    }
}
