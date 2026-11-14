import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import ProfileModel

/// One line of the header (a line of the name, the title line, the status, the open tab's status, a pill's text) whose
/// colour animates as a property: a `MultilineTextComponent` drawing the text in white, given its colour by `tintColor`
/// (the layer's multiply colour), and, while the text has emoji, another above it drawing only the emoji, untinted, because
/// a tint would darken them too. A coloured profile's look switch (its tabs pinning) animates the colour without a
/// cross-fade or a snapshot (the user, 2026-11-14: "We should not do any snapshots in this transition at all … every item
/// should be able to do an animated theme transition"). A template image attachment (the status's hidden-community icon)
/// is drawn with the text and takes its colour.
///
/// Lays out as the label it replaced: one line, unwrapped and untruncated (the header clips an overflowing line with its
/// own gradient masks), its baseline on the pixel the label drew it on (`profileLabelBaseline`, measured on labels).
/// `TextNode` makes the line `floor(ascent + descent)` tall, with its baseline at the ascent rounded down to a pixel, so
/// centring its box drew the text up to 2 px higher.
final class ProfileTintText: UIView {
    /// Room above and below the line box, which is tighter than the font's glyphs (stacked marks, emoji).
    private static let insets = UIEdgeInsets(top: 4.0, left: 0.0, bottom: 4.0, right: 0.0)

    private let tintText = ComponentView<Empty>()
    private var emojiText: ComponentView<Empty>?
    private var textSize = CGSize()
    /// The first font: the label's baseline is placed from its metrics.
    private var font: UIFont?
    private var explicitIsAccessibilityElement = true
    private var alignment: NSTextAlignment = .natural

    /// The size a label shows `text` at, `width` wide, in `maximumNumberOfLines` (0: any): its frame for this view.
    static func labelSize(_ text: NSAttributedString, width: CGFloat, maximumNumberOfLines: Int = 1) -> CGSize {
        let bounds = text.boundingRect(with: CGSize(width: width, height: 10000.0), options: maximumNumberOfLines == 1 ? [] : [.usesLineFragmentOrigin], context: nil)
        var height = ceil(bounds.height)
        if maximumNumberOfLines > 1, text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont {
            height = min(height, ceil(font.lineHeight * CGFloat(maximumNumberOfLines)))
        }
        return CGSize(width: min(width, ceil(bounds.width)), height: height)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.accessibilityTraits = .staticText
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// One element reading the text, as a label is, while there is text (inside an element, such as the name's container,
    /// it is not reached).
    override var isAccessibilityElement: Bool {
        get {
            return self.explicitIsAccessibilityElement && !(self.accessibilityLabel ?? "").isEmpty
        } set(value) {
            self.explicitIsAccessibilityElement = value
        }
    }

    /// The text (its fonts; of its colours only their alpha relative to `color`'s is kept: a run in `color` at 0.65 of its
    /// alpha is drawn so) in `color`.
    /// `transition` animates a colour change and
    /// nothing else; the first update applies at once (a line made during the switch shows in its colour, not fading in
    /// from white). VoiceOver reads `accessibilityLabel`, the text when nil.
    /// `maxWidth`: a longer text is truncated at its end, as a label's is (nil: one line, never truncated).
    /// `maximumNumberOfLines` 0 or more than 1 wraps it at `maxWidth` (a multi-line label's); `alignment` aligns its lines.
    func update(text: NSAttributedString, color: UIColor, transition: ComponentTransition, accessibilityLabel: String? = nil, maxWidth: CGFloat? = nil, maximumNumberOfLines: Int = 1, alignment: NSTextAlignment = .natural) {
        let transition: ComponentTransition = self.tintText.view == nil ? .immediate : transition
        if self.alignment != alignment {
            self.alignment = alignment
            self.setNeedsLayout()
        }
        let white = NSMutableAttributedString(attributedString: text)
        // The tint carries `color`'s own alpha: a run keeps only what it has beyond it (else a run in `color` would be
        // drawn at its alpha twice).
        let tintAlpha = color.alpha
        text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length), options: []) { value, range, _ in
            let runAlpha = (value as? UIColor)?.alpha ?? tintAlpha
            let alpha = tintAlpha > 0.0 ? min(1.0, runAlpha / tintAlpha) : 1.0
            white.addAttribute(.foregroundColor, value: alpha < 0.999 ? UIColor.white.withAlphaComponent(alpha) : UIColor.white, range: range)
        }
        let availableSize = CGSize(width: maxWidth ?? 10000.0, height: 1000.0)
        let size = self.tintText.update(
            transition: transition,
            component: AnyComponent(MultilineTextComponent(
                text: .plain(white),
                horizontalAlignment: alignment,
                maximumNumberOfLines: maximumNumberOfLines,
                insets: ProfileTintText.insets,
                tintColor: color,
                renderContentTypes: TextNode.RenderContentTypes.all.subtracting(.emoji)
            )),
            environment: {},
            containerSize: availableSize
        )
        if let view = self.tintText.view as? MultilineTextComponent.View, view.superview == nil {
            view.isAccessibilityElement = false
            self.addSubview(view)
        }

        if ProfileTintText.hasOriginalImage(text) || self.hasEmoji(size: size) {
            let emojiText = self.emojiText ?? ComponentView<Empty>()
            self.emojiText = emojiText
            let _ = emojiText.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(white),
                    horizontalAlignment: alignment,
                    maximumNumberOfLines: maximumNumberOfLines,
                    insets: ProfileTintText.insets,
                    renderContentTypes: .emoji
                )),
                environment: {},
                containerSize: availableSize
            )
            if let view = emojiText.view as? MultilineTextComponent.View, view.superview == nil {
                view.isAccessibilityElement = false
                self.addSubview(view)
                self.setNeedsLayout()
            }
        } else if let emojiText = self.emojiText {
            // No emoji: no second backing store.
            emojiText.view?.removeFromSuperview()
            self.emojiText = nil
        }

        if self.textSize != size {
            self.textSize = size
            self.setNeedsLayout()
        }
        let font = text.length == 0 ? nil : text.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        if self.font != font {
            self.font = font
            self.setNeedsLayout()
        }
        self.accessibilityLabel = accessibilityLabel ?? text.string
    }

    /// The size a label would have for the text as drawn, from its laid-out lines (CoreText's wrapping, which TextKit's
    /// `labelSize` can differ from): its frame. After `update`.
    var drawnLabelSize: CGSize {
        guard let font = self.font, let textView = self.tintText.view as? MultilineTextComponent.View, let layout = textView.cachedLayout else {
            return CGSize()
        }
        var lineCount = 0
        layout.enumerateRenderedLines(in: CGRect(origin: CGPoint(), size: self.textSize), { _, _ in
            lineCount += 1
        })
        let width = max(0.0, self.textSize.width - ProfileTintText.insets.left - ProfileTintText.insets.right)
        return CGSize(width: ceil(width), height: ceil(font.lineHeight * CGFloat(max(1, lineCount))))
    }

    /// Whether the text holds an image attachment drawn as it is (`.alwaysOriginal`), which `TextNode` draws with the emoji.
    private static func hasOriginalImage(_ text: NSAttributedString) -> Bool {
        var result = false
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length), options: []) { value, _, stop in
            if let image = value as? UIImage, image.renderingMode == .alwaysOriginal {
                result = true
                stop.pointee = true
            }
        }
        return result
    }

    /// Whether the text draws emoji: a run in the emoji font, as `TextNode` splits them (`renderContentTypes`).
    private func hasEmoji(size: CGSize) -> Bool {
        guard let view = self.tintText.view as? MultilineTextComponent.View, let layout = view.cachedLayout else {
            return false
        }
        var result = false
        layout.enumerateRenderedLines(in: CGRect(origin: CGPoint(), size: size), { line, _ in
            guard !result, let runs = CTLineGetGlyphRuns(line) as? [CTRun] else {
                return
            }
            for run in runs {
                let attributes = CTRunGetAttributes(run) as NSDictionary
                if let font = attributes["NSFont"] as? UIFont, font.fontName.contains("ColorEmoji") {
                    result = true
                    return
                }
            }
        })
        return result
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var y = floorToScreenPixels((self.bounds.height - self.textSize.height) / 2.0)
        if let font = self.font, let textView = self.tintText.view as? MultilineTextComponent.View, let layout = textView.cachedLayout {
            var textBaseline: CGFloat?
            var lineCount = 0
            layout.enumerateRenderedLines(in: CGRect(origin: CGPoint(), size: self.textSize), { _, origin in
                if textBaseline == nil {
                    textBaseline = origin.y
                }
                lineCount += 1
            })
            if let textBaseline {
                // A label centres its lines' height (each a line height) in its bounds; the first baseline is placed as
                // its is. Later lines follow TextNode's spacing.
                y = profileLabelBaseline(boxHeight: self.bounds.height - font.lineHeight * CGFloat(max(0, lineCount - 1)), ascender: font.ascender, lineHeight: font.lineHeight, scale: UIScreenScale) - textBaseline
            }
        }
        // Aligned in the bounds as a label aligns its lines (the text is laid out at its own width).
        var x = -ProfileTintText.insets.left
        switch self.alignment {
        case .right:
            x = self.bounds.width - self.textSize.width + ProfileTintText.insets.right
        case .center:
            x = floorToScreenPixels((self.bounds.width - self.textSize.width) / 2.0)
        default:
            break
        }
        let frame = CGRect(origin: CGPoint(x: x, y: y), size: self.textSize)
        self.tintText.view?.frame = frame
        self.emojiText?.view?.frame = frame
    }
}
