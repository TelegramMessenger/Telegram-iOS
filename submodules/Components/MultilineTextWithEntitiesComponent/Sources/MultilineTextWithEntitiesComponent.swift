import Foundation
import UIKit
import ComponentFlow
import Display
import Markdown
import TextNodeWithEntities
import TextFormat
import AccountContext
import AnimationCache
import MultiAnimationRenderer

public final class MultilineTextWithEntitiesComponent: Component {
    public final class External {
        public fileprivate(set) var layout: TextNodeLayout?
        
        public init() {
        }
    }
    
    public enum TextContent: Equatable {
        case plain(NSAttributedString)
        case markdown(text: String, attributes: MarkdownAttributes)
    }
    
    public let external: External?
    public let context: AccountContext?
    public let animationCache: AnimationCache?
    public let animationRenderer: MultiAnimationRenderer?
    public let placeholderColor: UIColor?
    
    public let text: TextContent
    public let horizontalAlignment: NSTextAlignment
    public let verticalAlignment: TextVerticalAlignment
    public let truncationType: CTLineTruncationType
    public let maximumNumberOfLines: Int
    public let lineSpacing: CGFloat
    public let cutout: TextNodeCutout?
    public let insets: UIEdgeInsets
    public let spoilerColor: UIColor
    public let textShadowColor: UIColor?
    public let textStroke: (UIColor, CGFloat)?
    public let highlightColor: UIColor?
    public let highlightInset: UIEdgeInsets
    public let handleSpoilers: Bool
    /// Lays out the spoilers' dust, which a tap reveals with `handleSpoilers` (the News feed's rows). Off, the text's
    /// layout (`updateLayoutFullInfo`) makes no dust, and a concealed spoiler is a gap: so it has been for every client
    /// since 2025-10-21, and turning it on elsewhere needs that screen's dust colour and taps checked.
    public let spoilerDust: Bool
    public let manualVisibilityControl: Bool
    public let resetAnimationsOnVisibilityChange: Bool
    public let enableLooping: Bool
    public let displaysAsynchronously: Bool
    public let maxWidth: CGFloat?
    public let highlightAction: (([NSAttributedString.Key: Any]) -> NSAttributedString.Key?)?
    public let tapAction: (([NSAttributedString.Key: Any], Int) -> Void)?
    public let longTapAction: (([NSAttributedString.Key: Any], Int) -> Void)?
    /// The colours of the text's roles (`TextTintRoles.roleKey`, 0 when absent), which animate as layer properties through
    /// the update's transition: each role is drawn in a layer of its own, white and tinted, and the emoji and custom
    /// emoji in the text's own node, untinted. The text's colours are then ignored (a role beyond the list takes its last
    /// colour); a template custom emoji takes its role's colour at once. The text's node and `external.layout` hold the
    /// white text without its decorations. Nil: the text draws in its colours. With `handleSpoilers`, the role layers hide
    /// the spoilers' text, and the revealed text's node draws in the roles' colours (at once: it shows only revealed).
    /// Not with a block quote (drawn in its own colours in every layer): such a text draws in its colours.
    public let tintColors: [UIColor]?

    public init(
        external: External? = nil,
        context: AccountContext?,
        animationCache: AnimationCache?,
        animationRenderer: MultiAnimationRenderer?,
        placeholderColor: UIColor?,
        text: TextContent,
        horizontalAlignment: NSTextAlignment = .natural,
        verticalAlignment: TextVerticalAlignment = .top,
        truncationType: CTLineTruncationType = .end,
        maximumNumberOfLines: Int = 1,
        lineSpacing: CGFloat = 0.0,
        cutout: TextNodeCutout? = nil,
        insets: UIEdgeInsets = UIEdgeInsets(),
        spoilerColor: UIColor = .black,
        textShadowColor: UIColor? = nil,
        textStroke: (UIColor, CGFloat)? = nil,
        highlightColor: UIColor? = nil,
        highlightInset: UIEdgeInsets = .zero,
        handleSpoilers: Bool = false,
        spoilerDust: Bool = false,
        manualVisibilityControl: Bool = false,
        resetAnimationsOnVisibilityChange: Bool = false,
        enableLooping: Bool = true,
        displaysAsynchronously: Bool = true,
        maxWidth: CGFloat? = nil,
        highlightAction: (([NSAttributedString.Key: Any]) -> NSAttributedString.Key?)? = nil,
        tapAction: (([NSAttributedString.Key: Any], Int) -> Void)? = nil,
        longTapAction: (([NSAttributedString.Key: Any], Int) -> Void)? = nil,
        tintColors: [UIColor]? = nil
    ) {
        self.external = external
        self.context = context
        self.animationCache = animationCache
        self.animationRenderer = animationRenderer
        self.placeholderColor = placeholderColor
        self.text = text
        self.horizontalAlignment = horizontalAlignment
        self.verticalAlignment = verticalAlignment
        self.truncationType = truncationType
        self.maximumNumberOfLines = maximumNumberOfLines
        self.lineSpacing = lineSpacing
        self.cutout = cutout
        self.insets = insets
        self.spoilerColor = spoilerColor
        self.textShadowColor = textShadowColor
        self.textStroke = textStroke
        self.highlightColor = highlightColor
        self.highlightInset = highlightInset
        self.highlightAction = highlightAction
        self.handleSpoilers = handleSpoilers
        self.spoilerDust = spoilerDust
        self.manualVisibilityControl = manualVisibilityControl
        self.resetAnimationsOnVisibilityChange = resetAnimationsOnVisibilityChange
        self.enableLooping = enableLooping
        self.displaysAsynchronously = displaysAsynchronously
        self.maxWidth = maxWidth
        self.tapAction = tapAction
        self.longTapAction = longTapAction
        self.tintColors = tintColors
    }
    
    public static func ==(lhs: MultilineTextWithEntitiesComponent, rhs: MultilineTextWithEntitiesComponent) -> Bool {
        if lhs.external !== rhs.external {
            return false
        }
        if lhs.text != rhs.text {
            return false
        }
        if lhs.horizontalAlignment != rhs.horizontalAlignment {
            return false
        }
        if lhs.verticalAlignment != rhs.verticalAlignment {
            return false
        }
        if lhs.truncationType != rhs.truncationType {
            return false
        }
        if lhs.maximumNumberOfLines != rhs.maximumNumberOfLines {
            return false
        }
        if lhs.lineSpacing != rhs.lineSpacing {
            return false
        }
        if lhs.cutout != rhs.cutout {
            return false
        }
        if lhs.insets != rhs.insets {
            return false
        }
        if lhs.handleSpoilers != rhs.handleSpoilers {
            return false
        }
        if lhs.spoilerDust != rhs.spoilerDust {
            return false
        }
        if lhs.manualVisibilityControl != rhs.manualVisibilityControl {
            return false
        }
        if lhs.resetAnimationsOnVisibilityChange != rhs.resetAnimationsOnVisibilityChange {
            return false
        }
        if lhs.enableLooping != rhs.enableLooping {
            return false
        }
        if lhs.displaysAsynchronously != rhs.displaysAsynchronously {
            return false
        }
        if lhs.maxWidth != rhs.maxWidth {
            return false
        }
        if let lhsTextShadowColor = lhs.textShadowColor, let rhsTextShadowColor = rhs.textShadowColor {
            if !lhsTextShadowColor.isEqual(rhsTextShadowColor) {
                return false
            }
        } else if (lhs.textShadowColor != nil) != (rhs.textShadowColor != nil) {
            return false
        }
        
        if let lhsTextStroke = lhs.textStroke, let rhsTextStroke = rhs.textStroke {
            if !lhsTextStroke.0.isEqual(rhsTextStroke.0) {
                return false
            }
            if lhsTextStroke.1 != rhsTextStroke.1 {
                return false
            }
        } else if (lhs.textShadowColor != nil) != (rhs.textShadowColor != nil) {
            return false
        }
        
        if let lhsHighlightColor = lhs.highlightColor, let rhsHighlightColor = rhs.highlightColor {
            if !lhsHighlightColor.isEqual(rhsHighlightColor) {
                return false
            }
        } else if (lhs.highlightColor != nil) != (rhs.highlightColor != nil) {
            return false
        }
        
        if lhs.tintColors != rhs.tintColors {
            return false
        }
        if lhs.highlightInset != rhs.highlightInset {
            return false
        }
        
        return true
    }
    
    public final class View: UIView {
        var spoilerTextNode: ImmediateTextNodeWithEntities?
        public let textNode: ImmediateTextNodeWithEntities
        /// `tintColors`: a layer per role, under `textNode` (which draws the emoji then). Text nodes with entities, laid out
        /// as `textNode` is (a custom emoji takes a fixed advance there), without arguments: they draw no custom emoji.
        private var roleNodes: [ImmediateTextNodeWithEntities] = []
        
        public override init(frame: CGRect) {
            self.textNode = ImmediateTextNodeWithEntities()
            
            
            super.init(frame: frame)
            
            self.addSubview(self.textNode.view)
        }
        
        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        public func attributes(at point: CGPoint) -> (Int, [NSAttributedString.Key: Any])? {
            if let result = self.textNode.attributesAtPoint(CGPoint(x: point.x - self.textNode.frame.minX, y: point.y - self.textNode.frame.minY)) {
                return result
            }
            return nil
        }
        
        public var isSpoilerConcealed: Bool {
            if let dustNode = self.textNode.dustNode, !dustNode.isRevealed {
                return true
            }
            return false
        }
        
        public var hasRTL: Bool {
            return self.textNode.cachedLayout?.hasRTL ?? false
        }
        
        public func updateVisibility(_ isVisible: Bool) {
            self.textNode.visibility = isVisible
        }
        
        public func update(component: MultilineTextWithEntitiesComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.textNode.displaysAsynchronously = component.displaysAsynchronously
            
            let attributedString: NSAttributedString
            switch component.text {
            case let .plain(string):
                attributedString = string
            case let .markdown(text, attributes):
                attributedString = parseMarkdownIntoAttributedString(text, attributes: attributes)
            }
            
            let previousText = self.textNode.attributedText?.string
            var hasBlockQuote = false
            attributedString.enumerateAttribute(NSAttributedString.Key("Attribute__Blockquote"), in: NSRange(location: 0, length: attributedString.length), options: []) { value, _, stop in
                if value != nil {
                    hasBlockQuote = true
                    stop.pointee = true
                }
            }
            let tintColors = hasBlockQuote ? nil : component.tintColors.flatMap { $0.isEmpty ? nil : $0 }

            // Tinted, the text's node draws only the emoji, white and without decorations (the role layers draw those),
            // a template custom emoji in its role's colour. It draws in the role layers' frame: synchronously, also on
            // the update that leaves the tints (else the text vanishes for a frame).
            if let tintColors {
                let emojiText = NSMutableAttributedString(attributedString: TextTintRoles.emojiText(attributedString))
                attributedString.enumerateAttribute(ChatTextInputAttributes.customEmoji, in: NSRange(location: 0, length: attributedString.length), options: []) { value, range, _ in
                    guard value != nil else {
                        return
                    }
                    let role = max(0, (attributedString.attribute(TextTintRoles.roleKey, at: range.location, effectiveRange: nil) as? Int) ?? 0)
                    emojiText.addAttribute(.foregroundColor, value: tintColors[min(role, tintColors.count - 1)], range: range)
                }
                self.textNode.attributedText = emojiText
            } else {
                self.textNode.attributedText = attributedString
            }
            if tintColors != nil || !self.roleNodes.isEmpty {
                self.textNode.displaysAsynchronously = false
            }
            self.textNode.renderContentTypes = tintColors != nil ? .emoji : .all
            self.textNode.maximumNumberOfLines = component.maximumNumberOfLines
            self.textNode.truncationType = component.truncationType
            self.textNode.textAlignment = component.horizontalAlignment
            self.textNode.verticalAlignment = component.verticalAlignment
            self.textNode.lineSpacing = component.lineSpacing
            self.textNode.cutout = component.cutout
            self.textNode.insets = component.insets
            self.textNode.textShadowColor = component.textShadowColor
            self.textNode.textStroke = component.textStroke
            self.textNode.linkHighlightColor = component.highlightColor
            self.textNode.linkHighlightInset = component.highlightInset
            self.textNode.highlightAttributeAction = component.highlightAction
            self.textNode.tapAttributeAction = component.tapAction
            self.textNode.longTapAttributeAction = component.longTapAction
            self.textNode.spoilerColor = component.spoilerColor
            self.textNode.enableLooping = component.enableLooping
            
            self.textNode.resetEmojiToFirstFrameAutomatically = component.resetAnimationsOnVisibilityChange
                                    
            // Not tinted: a tinted text's transition carries its colours, and a cross-fade is what the tints replace.
            if tintColors == nil, case let .curve(duration, _) = transition.animation, let previousText = previousText, previousText != attributedString.string {
                if let snapshotView = self.snapshotContentTree() {
                    snapshotView.center = self.center
                    self.superview?.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                    self.layer.animateAlpha(from: 0.0, to: 1.0, duration: duration)
                }
            }
            
            if !component.manualVisibilityControl {
                self.textNode.visibility = true
            }
            if let context = component.context, let animationCache = component.animationCache, let animationRenderer = component.animationRenderer, let placeholderColor = component.placeholderColor {
                self.textNode.arguments = TextNodeWithEntities.Arguments(
                    context: context,
                    cache: animationCache,
                    renderer: animationRenderer,
                    placeholderColor: placeholderColor,
                    attemptSynchronous: false
                )
            }
            
            var constrainedSize = availableSize
            if let maxWidth = component.maxWidth {
                constrainedSize.width = maxWidth
            }
            
            // With `spoilerDust` the spoilers get their dust, which a tap reveals (`dustNode`, linked below to the revealed
            // text with `handleSpoilers`); the full-info layout makes none by itself. A dust already made is laid out
            // too, so it goes once the text has no spoiler left.
            let layoutInfo = self.textNode.updateLayoutFullInfo(constrainedSize, layoutsSpoilerEffect: component.spoilerDust || self.textNode.dustNode != nil)
            self.textNode.frame = CGRect(origin: .zero, size: layoutInfo.size)

            if let tintColors {
                let roleCount = TextTintRoles.roleCount(attributedString)
                while self.roleNodes.count > roleCount {
                    self.roleNodes.removeLast().view.removeFromSuperview()
                }
                // Nodes made in this update (not read from the layer: a multiply colour is opaque white until set, and
                // white is a real tint).
                let firstNewRoleNode = self.roleNodes.count
                while self.roleNodes.count < roleCount {
                    let node = ImmediateTextNodeWithEntities()
                    // With the emoji's node, in the same frame.
                    node.displaysAsynchronously = false
                    node.isUserInteractionEnabled = false
                    node.renderContentTypes = TextNode.RenderContentTypes.all.subtracting(.emoji)
                    self.insertSubview(node.view, belowSubview: self.textNode.view)
                    self.roleNodes.append(node)
                }
                for (role, node) in self.roleNodes.enumerated() {
                    // A node made now takes its colour at once, not fading in from white.
                    let isNew = role >= firstNewRoleNode
                    node.attributedText = TextTintRoles.roleText(attributedString, role: role)
                    node.maximumNumberOfLines = component.maximumNumberOfLines
                    node.truncationType = component.truncationType
                    node.textAlignment = component.horizontalAlignment
                    node.verticalAlignment = component.verticalAlignment
                    node.lineSpacing = component.lineSpacing
                    node.cutout = component.cutout
                    node.insets = component.insets
                    let size = node.updateLayoutFullInfo(constrainedSize).size
                    node.frame = CGRect(origin: .zero, size: size)
                    (isNew ? .immediate : transition).setTintColor(layer: node.layer, color: tintColors[min(role, tintColors.count - 1)])
                }
            } else {
                for node in self.roleNodes {
                    node.view.removeFromSuperview()
                }
                self.roleNodes.removeAll()
            }

            if component.handleSpoilers {
                let spoilerTextNode: ImmediateTextNodeWithEntities
                if let current = self.spoilerTextNode {
                    spoilerTextNode = current
                } else {
                    spoilerTextNode = ImmediateTextNodeWithEntities()
                    spoilerTextNode.alpha = 0.0
                    self.spoilerTextNode = spoilerTextNode
                    
                    self.textNode.dustNode?.textNode = spoilerTextNode
                }
                
                spoilerTextNode.displaysAsynchronously = component.displaysAsynchronously
                spoilerTextNode.displaySpoilers = true
                spoilerTextNode.displaySpoilerEffect = false
                if let tintColors {
                    // The revealed text in the roles' colours.
                    let colored = NSMutableAttributedString(attributedString: attributedString)
                    attributedString.enumerateAttribute(TextTintRoles.roleKey, in: NSRange(location: 0, length: attributedString.length), options: []) { value, range, _ in
                        let role = max(0, (value as? Int) ?? 0)
                        colored.addAttribute(.foregroundColor, value: tintColors[min(role, tintColors.count - 1)], range: range)
                    }
                    spoilerTextNode.attributedText = colored
                } else {
                    spoilerTextNode.attributedText = attributedString
                }
                spoilerTextNode.maximumNumberOfLines = component.maximumNumberOfLines
                spoilerTextNode.truncationType = component.truncationType
                spoilerTextNode.textAlignment = component.horizontalAlignment
                spoilerTextNode.verticalAlignment = component.verticalAlignment
                spoilerTextNode.lineSpacing = component.lineSpacing
                spoilerTextNode.cutout = component.cutout
                spoilerTextNode.insets = component.insets
                spoilerTextNode.textShadowColor = component.textShadowColor
                spoilerTextNode.textStroke = component.textStroke
                spoilerTextNode.isUserInteractionEnabled = false
                
                let size = spoilerTextNode.updateLayout(constrainedSize)
                spoilerTextNode.frame = CGRect(origin: .zero, size: size)
                
                if spoilerTextNode.view.superview == nil {
                    self.addSubview(spoilerTextNode.view)
                }
                // The dust reveals this node's text. A layout makes the dust when the text first has a spoiler (a wider
                // layout, a new text), after this node was made: linked only then, a later dust's reveal blanked the text.
                self.textNode.dustNode?.textNode = spoilerTextNode
            } else if let spoilerTextNode = self.spoilerTextNode {
                self.spoilerTextNode = nil
                spoilerTextNode.view.removeFromSuperview()
                
                self.textNode.dustNode?.textNode = nil
            }
            
            if let external = component.external {
                external.layout = layoutInfo
            }
            
            return layoutInfo.size
        }
    }
    
    public func makeView() -> View {
        return View()
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
