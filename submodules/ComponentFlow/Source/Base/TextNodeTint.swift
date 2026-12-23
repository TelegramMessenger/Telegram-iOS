import Foundation
import UIKit
import Display

/// A `TextNode` whose colour animates as a layer property (a list row's tint mode, for a theme change that must not
/// cross-fade: Profile v2's look switch). The text is laid out white (`white(_:enabled:)`) and its colour becomes the
/// layer's multiply colour, set through the transition. The multiply colour would tint emoji too, so they are drawn by
/// an untinted twin above it, laid out with the same arguments, which exists only while the text has emoji
/// (`TextNodeLayout.hasEmojiContent`). Off, a node is left as it always drew; leaving the mode puts its
/// `renderContentTypes` back to `.all` (a text node's default; a host that sets its own restores it).
///
/// Plain text only: `TextNode` does not split a string's decorations (underlines, strikethroughs, line backgrounds, block
/// quotes, shadow, stroke) by content type, so the twin would repaint them white and untinted over the tinted ones.
///
/// Use: before the layout pass take `twin` for the twin's `asyncLayout` (`TextNode.asyncLayout(tint.twin as? TextNode)`,
/// or `TextNodeWithEntities`'s, whose layout matches an entity text's); in the layout pass lay the twin out only when
/// enabled and the node's layout has emoji; in the apply, after the node's own apply, call `apply`.
public final class TextNodeTint {
    /// The twin last applied: a `TextNode`, or the owner of one (a `TextNodeWithEntities`).
    public private(set) var twin: AnyObject?
    private var twinTextNode: TextNode?
    private var isApplied = false
    /// Whether the node's layer holds a tint set here. Not read from the layer: a layer's multiply colour is opaque white
    /// until set (never nil), and white is a real tint.
    private var hasTint = false

    public init() {
    }

    /// The text as the tint mode lays it out: white, with its colour as the tint. A text without a colour, one in several
    /// colours (one tint cannot draw them), or off: as it is and untinted.
    public static func white(_ text: NSAttributedString?, enabled: Bool) -> (text: NSAttributedString?, tint: UIColor?) {
        guard enabled, let text, text.length != 0, let tint = text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor else {
            return (text, nil)
        }
        var isOneColour = true
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length), options: []) { value, _, stop in
            if !((value as? UIColor)?.isEqual(tint) ?? false) {
                isOneColour = false
                stop.pointee = true
            }
        }
        if !isOneColour {
            return (text, nil)
        }
        let white = NSMutableAttributedString(attributedString: text)
        white.addAttribute(.foregroundColor, value: UIColor.white, range: NSRange(location: 0, length: white.length))
        // A custom emoji keeps its colour: a template one is drawn by `TextNodeWithEntities` in a sublayer, which the
        // multiply colour does not reach, so it takes the text's colour as its embedded item colour; its range stays
        // white (a strikethrough through it is drawn in the range's colour, then tinted).
        text.enumerateAttribute(TextNodeTint.customEmojiKey, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            if value != nil {
                white.addAttribute(TextNode.embeddedItemColorKey, value: tint, range: range)
            }
        }
        return (white, tint)
    }

    /// `ChatTextInputAttributes.customEmoji` (TextFormat, which this module cannot import), the attribute
    /// `TextNodeWithEntities` reads.
    private static let customEmojiKey = NSAttributedString.Key(rawValue: "Attribute__CustomEmoji")

    /// The arguments the emoji twin lays out with: the node's, its string without underlines and strikethroughs, which
    /// `TextNode` draws whatever its `renderContentTypes` (a twin would paint them white over the tinted ones). They do not
    /// change the layout, so the twin's glyphs stay over the node's.
    public static func twinArguments(_ arguments: TextNodeLayoutArguments) -> TextNodeLayoutArguments {
        guard let text = arguments.attributedString, text.length != 0 else {
            return arguments
        }
        let range = NSRange(location: 0, length: text.length)
        var hasDecorations = false
        text.enumerateAttributes(in: range, options: []) { attributes, _, stop in
            if attributes[.underlineStyle] != nil || attributes[.strikethroughStyle] != nil {
                hasDecorations = true
                stop.pointee = true
            }
        }
        if !hasDecorations {
            return arguments
        }
        let stripped = NSMutableAttributedString(attributedString: text)
        stripped.removeAttribute(.underlineStyle, range: range)
        stripped.removeAttribute(.strikethroughStyle, range: range)
        return arguments.withAttributedString(stripped)
    }

    /// On the main thread, after the node's own apply. `twin` and `twinTextNode`: the twin laid out in this pass (nil when
    /// off or the text has no emoji). `tint` nil clears the tint, so that a text which comes back takes its tint at once
    /// rather than animating from a stale one. A first tint applies at once.
    public func apply(node: TextNode, twin: AnyObject?, twinTextNode: TextNode?, enabled: Bool, tint: UIColor?, size: CGSize, transition: ComponentTransition) {
        if let previous = self.twinTextNode, previous !== twinTextNode {
            previous.removeFromSupernode()
        }
        self.twin = twin
        self.twinTextNode = twinTextNode

        if enabled {
            node.renderContentTypes = TextNode.RenderContentTypes.all.subtracting(.emoji)
            if let twinTextNode {
                if twinTextNode.supernode !== node {
                    twinTextNode.isUserInteractionEnabled = false
                    twinTextNode.renderContentTypes = .emoji
                    node.addSubnode(twinTextNode)
                }
                twinTextNode.frame = CGRect(origin: CGPoint(), size: size)
            }
            if let tint {
                (self.hasTint ? transition : .immediate).setTintColor(layer: node.layer, color: tint)
                self.hasTint = true
            } else if self.hasTint {
                node.layer.removeAnimation(forKey: "contentsMultiplyColor")
                node.layer.layerTintColor = nil
                self.hasTint = false
            }
        } else if self.isApplied {
            node.renderContentTypes = .all
            node.layer.removeAnimation(forKey: "contentsMultiplyColor")
            node.layer.layerTintColor = nil
            self.hasTint = false
        }
        self.isApplied = enabled
    }
}
