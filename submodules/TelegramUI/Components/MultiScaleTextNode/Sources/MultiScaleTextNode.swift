import Foundation
import UIKit
import AsyncDisplayKit
import Display
import InvisibleInkDustNode

private final class MultiScaleTextStateNode: ASDisplayNode {
    let tintTextNode: ImmediateTextNode
    let noTintTextNode: ImmediateTextNode
    /// The dust over the text's spoilers (the text node leaves their glyphs out).
    var dustNode: InvisibleInkDustNode?
    var dustParams: (size: CGSize, color: UIColor, rects: [CGRect], wordRects: [CGRect])?
    
    var currentLayout: MultiScaleTextLayout?

    func updateDust(color: UIColor) {
        guard let dustNode = self.dustNode, let params = self.dustParams else {
            return
        }
        self.dustParams?.color = color
        dustNode.update(size: params.size, color: color, textColor: color, rects: params.rects, wordRects: params.wordRects)
    }
    
    override init() {
        self.tintTextNode = ImmediateTextNode()
        self.tintTextNode.displaysAsynchronously = false
        self.tintTextNode.renderContentTypes = TextNode.RenderContentTypes.all.subtracting(TextNode.RenderContentTypes.emoji)
        
        self.noTintTextNode = ImmediateTextNode()
        self.noTintTextNode.displaysAsynchronously = false
        self.noTintTextNode.renderContentTypes = .emoji
        
        super.init()
        
        self.addSubnode(self.tintTextNode)
        self.addSubnode(self.noTintTextNode)
    }
}

public final class MultiScaleTextState {
    public struct Attributes {
        public var font: UIFont
        public var color: UIColor
        public var shadowColor: UIColor?

        public init(font: UIFont, color: UIColor, shadowColor: UIColor? = nil) {
            self.font = font
            self.color = color
            self.shadowColor = shadowColor
        }
    }
    
    public let attributes: Attributes
    public let constrainedSize: CGSize
    
    public init(attributes: Attributes, constrainedSize: CGSize) {
        self.attributes = attributes
        self.constrainedSize = constrainedSize
    }
}

public struct MultiScaleTextLayout {
    public var size: CGSize

    public init(size: CGSize) {
        self.size = size
    }
}

public final class MultiScaleTextNode: ASDisplayNode {
    private let stateNodes: [AnyHashable: MultiScaleTextStateNode]
    /// The colour `updateTintColor` gave the text, which its spoilers' dust takes too.
    private var currentTintColor: UIColor?
    
    /// The traits of the text's VoiceOver element (`.header` for a screen's title).
    public var textAccessibilityTraits: UIAccessibilityTraits = .staticText {
        didSet {
            for (_, node) in self.stateNodes {
                node.tintTextNode.accessibilityTraits = self.textAccessibilityTraits
            }
        }
    }
    
    public init(stateKeys: [AnyHashable]) {
        self.stateNodes = Dictionary(stateKeys.map { ($0, MultiScaleTextStateNode()) }, uniquingKeysWith: { lhs, _ in lhs })
        
        super.init()
        
        for (_, node) in self.stateNodes {
            self.addSubnode(node)
        }
    }
    
    public func stateNode(forKey key: AnyHashable) -> ASDisplayNode? {
        return self.stateNodes[key]?.tintTextNode
    }
    
    public func updateTintColor(color: UIColor, transition: ContainedViewLayoutTransition) {
        self.currentTintColor = color
        for (_, node) in self.stateNodes {
            transition.updateTintColor(layer: node.tintTextNode.layer, color: color)
            node.updateDust(color: color)
        }
    }
    
    public func updateLayout(text: String, states: [AnyHashable: MultiScaleTextState], mainState: AnyHashable) -> [AnyHashable: MultiScaleTextLayout] {
        return self.updateLayout(attributedText: NSAttributedString(string: text), accessibilityText: text, states: states, mainState: mainState)
    }

    public func updateLayout(attributedText: NSAttributedString, accessibilityText: String? = nil, states: [AnyHashable: MultiScaleTextState], mainState: AnyHashable) -> [AnyHashable: MultiScaleTextLayout] {
        assert(Set(states.keys) == Set(self.stateNodes.keys))
        assert(states[mainState] != nil)
        
        let accessibilityText = accessibilityText ?? attributedText.string
        var result: [AnyHashable: MultiScaleTextLayout] = [:]
        var mainLayout: MultiScaleTextLayout?
        for (key, state) in states {
            if let node = self.stateNodes[key] {
                let stateAttributedText = NSMutableAttributedString(attributedString: attributedText)
                if stateAttributedText.length != 0 {
                    stateAttributedText.addAttributes([
                        .font: state.attributes.font,
                        .foregroundColor: state.attributes.color
                    ], range: NSRange(location: 0, length: stateAttributedText.length))
                }
                node.tintTextNode.attributedText = stateAttributedText
                node.noTintTextNode.attributedText = NSAttributedString(attributedString: stateAttributedText)
                if let shadowColor = state.attributes.shadowColor {
                    node.tintTextNode.textShadowColor = shadowColor
                    node.tintTextNode.textShadowBlur = 3.0
                    node.noTintTextNode.textShadowColor = shadowColor
                    node.noTintTextNode.textShadowBlur = 3.0
                } else {
                    node.tintTextNode.shadowColor = nil
                    node.noTintTextNode.shadowColor = nil
                }
                node.tintTextNode.isAccessibilityElement = true
                node.tintTextNode.accessibilityLabel = accessibilityText
                node.tintTextNode.accessibilityTraits = self.textAccessibilityTraits
                node.noTintTextNode.isAccessibilityElement = false
                let textLayout = node.tintTextNode.updateLayoutFullInfo(state.constrainedSize)
                let nodeSize = textLayout.size
                if !textLayout.spoilers.isEmpty {
                    // As `ImmediateTextNodeWithEntities` lays its dust out.
                    let dustNode: InvisibleInkDustNode
                    if let current = node.dustNode {
                        dustNode = current
                    } else {
                        dustNode = InvisibleInkDustNode(textNode: nil, enableAnimations: true)
                        dustNode.isUserInteractionEnabled = false
                        node.dustNode = dustNode
                        node.addSubnode(dustNode)
                    }
                    let dustSize = CGSize(width: nodeSize.width + 6.0, height: nodeSize.height + 6.0)
                    let color = self.currentTintColor ?? state.attributes.color
                    let rects = textLayout.spoilers.map { $0.1.offsetBy(dx: 3.0, dy: 3.0).insetBy(dx: 1.0, dy: 1.0) }
                    let wordRects = textLayout.spoilerWords.map { $0.1.offsetBy(dx: 3.0, dy: 3.0).insetBy(dx: 1.0, dy: 1.0) }
                    node.dustParams = (dustSize, color, rects, wordRects)
                    dustNode.update(size: dustSize, color: color, textColor: color, rects: rects, wordRects: wordRects)
                } else if let dustNode = node.dustNode {
                    // Revealed: the dust fades as the text's glyphs come back.
                    node.dustNode = nil
                    node.dustParams = nil
                    dustNode.layer.animateAlpha(from: dustNode.alpha, to: 0.0, duration: 0.25, removeOnCompletion: false, completion: { [weak dustNode] _ in
                        dustNode?.removeFromSupernode()
                    })
                }
                let _ = node.noTintTextNode.updateLayout(state.constrainedSize)
                let nodeLayout = MultiScaleTextLayout(size: nodeSize)
                if key == mainState {
                    mainLayout = nodeLayout
                }
                node.currentLayout = nodeLayout
                result[key] = nodeLayout
            }
        }
        if let mainLayout = mainLayout {
            let mainBounds = CGRect(origin: CGPoint(x: -mainLayout.size.width / 2.0, y: -mainLayout.size.height / 2.0), size: mainLayout.size)
            for (key, _) in states {
                if let node = self.stateNodes[key], let nodeLayout = result[key] {
                    let textFrame = CGRect(origin: CGPoint(x: mainBounds.minX, y: mainBounds.minY + floor((mainBounds.height - nodeLayout.size.height) / 2.0)), size: nodeLayout.size)
                    node.tintTextNode.frame = textFrame
                    node.noTintTextNode.frame = textFrame
                    node.dustNode?.frame = textFrame.insetBy(dx: -3.0, dy: -3.0)
                }
            }
        }
        return result
    }
    
    public func update(stateFractions: [AnyHashable: CGFloat], alpha: CGFloat = 1.0, transition: ContainedViewLayoutTransition) {
        var fractionSum: CGFloat = 0.0
        for (_, fraction) in stateFractions {
            fractionSum += fraction
        }
        for (key, fraction) in stateFractions {
            if let node = self.stateNodes[key], let _ = node.currentLayout {
                if !transition.isAnimated {
                    node.layer.removeAllAnimations()
                }
                transition.updateAlpha(node: node, alpha: fraction / fractionSum * alpha)
            }
        }
    }
}
