import Foundation
import UIKit
import Display
import GlassBackgroundComponent

/// Ends a dictation and keeps its text. It takes the place of the field's accessory buttons and is drawn in their
/// color: a plain stop square.
public final class ChatInputDictationStopButton: HighlightTrackingButton {
    public var action: (() -> Void)?

    /// As the accessory buttons' glyphs: one that picks up the glass's monochromatic rendering where it applies.
    private let iconView: GlassBackgroundView.ContentImageView

    /// The stop glyph's side and corner radius, which the dictation target lands on (as
    /// `ChatTextInputDictationDropIsland` draws it).
    public static let glyphSide: CGFloat = 14.0
    public static let glyphCornerRadius: CGFloat = 3.5

    private static let iconImage: UIImage? = generateImage(CGSize(width: ChatInputDictationStopButton.glyphSide, height: ChatInputDictationStopButton.glyphSide), rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
        context.setFillColor(UIColor.white.cgColor)
        context.addPath(UIBezierPath(roundedRect: CGRect(origin: CGPoint(), size: size), cornerRadius: ChatInputDictationStopButton.glyphCornerRadius).cgPath)
        context.fillPath()
    })?.withRenderingMode(.alwaysTemplate)

    override public init(frame: CGRect) {
        self.iconView = GlassBackgroundView.ContentImageView()
        self.iconView.isUserInteractionEnabled = false
        self.iconView.image = ChatInputDictationStopButton.iconImage

        super.init(frame: frame)

        self.addSubview(self.iconView)

        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        // As the accessory buttons do.
        self.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            if highlighted {
                self.layer.removeAnimation(forKey: "opacity")
                self.alpha = 0.4
            } else {
                self.alpha = 1.0
                self.layer.animateAlpha(from: 0.4, to: 1.0, duration: 0.2)
            }
        }
    }

    required public init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @objc private func pressed() {
        self.action?()
    }

    /// `color` is the field's control color, alpha included.
    public func update(size: CGSize, color: UIColor) {
        self.iconView.tintColor = color.withAlphaComponent(1.0)
        self.iconView.alpha = self.isGlyphHidden ? 0.0 : color.alpha
        self.glyphAlpha = color.alpha
        if let image = self.iconView.image {
            self.iconView.frame = image.size.centered(in: CGRect(origin: CGPoint(), size: size))
        }
    }

    private var glyphAlpha: CGFloat = 1.0
    /// While the dictation target is on its way here the glyph waits for it.
    public var isGlyphHidden: Bool = false {
        didSet {
            if self.isGlyphHidden != oldValue {
                self.iconView.alpha = self.isGlyphHidden ? 0.0 : self.glyphAlpha
            }
        }
    }

    /// Where the glyph is drawn, in this button.
    public var glyphFrame: CGRect {
        return self.iconView.frame
    }

    public func animateIn() {
        self.iconView.layer.animateSpring(from: 0.2 as NSNumber, to: 1.0 as NSNumber, keyPath: "transform.scale", duration: 0.5, damping: 80.0)
        self.iconView.layer.animateAlpha(from: 0.0, to: self.iconView.alpha, duration: 0.2)
    }

    public func animateOut(completion: @escaping () -> Void) {
        self.isUserInteractionEnabled = false
        self.iconView.layer.animateScale(from: 1.0, to: 0.2, duration: 0.22, removeOnCompletion: false)
        self.iconView.layer.animateAlpha(from: self.iconView.alpha, to: 0.0, duration: 0.18, removeOnCompletion: false, completion: { _ in
            completion()
        })
    }
}
