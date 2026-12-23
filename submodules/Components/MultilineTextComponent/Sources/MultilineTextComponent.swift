import Foundation
import UIKit
import ComponentFlow
import Display
import Markdown

public final class MultilineTextComponent: Component {
    public final class CrossfadeTransition {
        public init() {
        }
    }
    
    public enum TextContent: Equatable {
        case plain(NSAttributedString)
        case markdown(text: String, attributes: MarkdownAttributes)
    }
    
    public let text: TextContent
    public let horizontalAlignment: NSTextAlignment
    public let verticalAlignment: TextVerticalAlignment
    public let truncationType: CTLineTruncationType
    public let maximumNumberOfLines: Int
    public let lineSpacing: CGFloat
    public let cutout: TextNodeCutout?
    public let insets: UIEdgeInsets
    public let tintColor: UIColor?
    /// What it draws: the text, its emoji, or both. A text whose colour animates through `tintColor` draws `.text` in one
    /// component and `.emoji` in another, untinted, laid over it: a tint would darken the emoji as well.
    public let renderContentTypes: TextNode.RenderContentTypes
    public let textShadowColor: UIColor?
    public let textShadowBlur: CGFloat?
    public let textStroke: (UIColor, CGFloat)?
    public let highlightColor: UIColor?
    public let highlightInset: UIEdgeInsets
    public let highlightAction: (([NSAttributedString.Key: Any]) -> NSAttributedString.Key?)?
    public let tapAction: (([NSAttributedString.Key: Any], Int) -> Void)?
    public let longTapAction: (([NSAttributedString.Key: Any], Int) -> Void)?
    
    public init(
        text: TextContent,
        horizontalAlignment: NSTextAlignment = .natural,
        verticalAlignment: TextVerticalAlignment = .top,
        truncationType: CTLineTruncationType = .end,
        maximumNumberOfLines: Int = 1,
        lineSpacing: CGFloat = 0.0,
        cutout: TextNodeCutout? = nil,
        insets: UIEdgeInsets = UIEdgeInsets(),
        tintColor: UIColor? = nil,
        renderContentTypes: TextNode.RenderContentTypes = .all,
        textShadowColor: UIColor? = nil,
        textShadowBlur: CGFloat? = nil,
        textStroke: (UIColor, CGFloat)? = nil,
        highlightColor: UIColor? = nil,
        highlightInset: UIEdgeInsets = .zero,
        highlightAction: (([NSAttributedString.Key: Any]) -> NSAttributedString.Key?)? = nil,
        tapAction: (([NSAttributedString.Key: Any], Int) -> Void)? = nil,
        longTapAction: (([NSAttributedString.Key: Any], Int) -> Void)? = nil
    ) {
        self.text = text
        self.horizontalAlignment = horizontalAlignment
        self.verticalAlignment = verticalAlignment
        self.truncationType = truncationType
        self.maximumNumberOfLines = maximumNumberOfLines
        self.lineSpacing = lineSpacing
        self.cutout = cutout
        self.insets = insets
        self.tintColor = tintColor
        self.renderContentTypes = renderContentTypes
        self.textShadowColor = textShadowColor
        self.textShadowBlur = textShadowBlur
        self.textStroke = textStroke
        self.highlightColor = highlightColor
        self.highlightInset = highlightInset
        self.highlightAction = highlightAction
        self.tapAction = tapAction
        self.longTapAction = longTapAction
    }
    
    public static func ==(lhs: MultilineTextComponent, rhs: MultilineTextComponent) -> Bool {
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
        if lhs.tintColor != rhs.tintColor {
            return false
        }
        if lhs.renderContentTypes != rhs.renderContentTypes {
            return false
        }
        if let lhsTextShadowColor = lhs.textShadowColor, let rhsTextShadowColor = rhs.textShadowColor {
            if !lhsTextShadowColor.isEqual(rhsTextShadowColor) {
                return false
            }
        } else if (lhs.textShadowColor != nil) != (rhs.textShadowColor != nil) {
            return false
        }
        if lhs.textShadowBlur != rhs.textShadowBlur {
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
        
        if lhs.highlightInset != rhs.highlightInset {
            return false
        }
        
        return true
    }
    
    public final class View: ImmediateTextView {
        // VoiceOver: a visible text is a static-text element reading exactly what it shows, unless a call site
        // decides otherwise (anything it sets wins). A parent that is itself an element (a button, a merged row) hides
        // it as usual. Computed in the getters, so nothing runs while no accessibility client asks.
        private var explicitIsAccessibilityElement: Bool?
        private var explicitAccessibilityLabel: String??
        private var explicitAccessibilityTraits: UIAccessibilityTraits?
        
        override public var isAccessibilityElement: Bool {
            get {
                if let explicitIsAccessibilityElement = self.explicitIsAccessibilityElement {
                    return explicitIsAccessibilityElement
                }
                if self.isHidden || self.alpha < 0.01 {
                    return false
                }
                guard let label = self.accessibilityLabel, !label.isEmpty else {
                    return false
                }
                // Silent when an element drawn over it already speaks these words (a hand-labelled area beside it).
                return !accessibilityTextIsSpokenByCoveringElement(self, text: label)
            } set(value) {
                self.explicitIsAccessibilityElement = value
            }
        }
        
        override public var accessibilityLabel: String? {
            get {
                if let explicitAccessibilityLabel = self.explicitAccessibilityLabel {
                    return explicitAccessibilityLabel
                }
                if self.explicitIsAccessibilityElement == false {
                    // Turned off by the call site: nothing to announce from here either.
                    return nil
                }
                return self.attributedText != nil ? self.accessibilityDisplayedText : nil
            } set(value) {
                self.explicitAccessibilityLabel = .some(value)
            }
        }
        
        override public var accessibilityTraits: UIAccessibilityTraits {
            get {
                if let explicitAccessibilityTraits = self.explicitAccessibilityTraits {
                    return explicitAccessibilityTraits
                }
                if self.explicitIsAccessibilityElement == false {
                    return []
                }
                // A text with tappable links: activation follows the first one (ImmediateTextView), so it says so.
                return self.accessibilityLinks().isEmpty ? .staticText : [.staticText, .link]
            } set(value) {
                self.explicitAccessibilityTraits = value
            }
        }
        
        public func update(component: MultilineTextComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let attributedString: NSAttributedString
            switch component.text {
            case let .plain(string):
                attributedString = string
            case let .markdown(text, attributes):
                attributedString = parseMarkdownIntoAttributedString(text, attributes: attributes)
            }
            
            let previousText = self.attributedText?.string
                                        
            self.attributedText = attributedString
            self.maximumNumberOfLines = component.maximumNumberOfLines
            self.truncationType = component.truncationType
            self.textAlignment = component.horizontalAlignment
            self.verticalAlignment = component.verticalAlignment
            self.lineSpacing = component.lineSpacing
            self.cutout = component.cutout
            self.insets = component.insets
            self.renderContentTypes = component.renderContentTypes
            self.textShadowColor = component.textShadowColor
            self.textShadowBlur = component.textShadowBlur
            self.textStroke = component.textStroke
            self.linkHighlightColor = component.highlightColor
            self.linkHighlightInset = component.highlightInset
            self.highlightAttributeAction = component.highlightAction
            self.tapAttributeAction = component.tapAction
            self.longTapAttributeAction = component.longTapAction
                        
            if case let .curve(duration, _) = transition.animation, let _ = transition.userData(CrossfadeTransition.self), let previousText = previousText, previousText != attributedString.string {
                if let snapshotView = self.snapshotView(afterScreenUpdates: false) {
                    snapshotView.center = self.center
                    self.superview?.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: duration, removeOnCompletion: false, completion: { [weak snapshotView] _ in
                        snapshotView?.removeFromSuperview()
                    })
                    self.layer.animateAlpha(from: 0.0, to: 1.0, duration: duration)
                }
            }
            
            let size = self.updateLayout(availableSize)
                 
            if let tintColor = component.tintColor {
                transition.setTintColor(layer: self.layer, color: tintColor)
            } else {
                self.layer.layerTintColor = nil
            }
            
            return size
        }
    }
    
    public func makeView() -> View {
        return View()
    }
    
    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
