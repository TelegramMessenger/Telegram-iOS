import Foundation
import UIKit
import ComponentFlow
import MultilineTextComponent

/// The recording screen's text: a `MultilineTextComponent` with the few properties of a label the ported screen sets
/// (text and font and colour, or an attributed text; alignment, line count), so its layout code keeps its shape. Like a
/// label it is sized by whoever lays it out (`sizeThatFits`, or `sizeToFit` when that is the caller), and draws its
/// text at the top left of its bounds (centred when `textAlignment` is `.center`).
@available(iOS 17.0, *)
final class DualVideoMessageTextView: UIView {
    private let content = ComponentView<Empty>()

    var text: String? {
        didSet {
            if self.text != oldValue {
                self.update()
            }
        }
    }
    var font: UIFont = UIFont.systemFont(ofSize: 17.0) {
        didSet {
            self.update()
        }
    }
    var textColor: UIColor = .white {
        didSet {
            self.update()
        }
    }
    /// When set, it is drawn instead of `text`, `font` and `textColor`.
    var attributedText: NSAttributedString? {
        didSet {
            if self.attributedText != oldValue {
                self.update()
            }
        }
    }
    var textAlignment: NSTextAlignment = .natural {
        didSet {
            self.update()
        }
    }
    var numberOfLines: Int = 1 {
        didSet {
            self.update()
        }
    }

    private var measured: (width: CGFloat, size: CGSize)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.registerForTraitChanges(UIView.themeTraits) { (self: DualVideoMessageTextView, _) in
            self.update()
        }
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private var string: NSAttributedString {
        if let attributedText = self.attributedText {
            return attributedText
        }
        return NSAttributedString(string: self.text ?? "", attributes: [.font: self.font, .foregroundColor: self.textColor])
    }

    /// The text in the colours this view shows now. It is drawn into a picture, off the main thread at times, where a
    /// colour that follows the theme would take the day's side.
    var drawnText: NSAttributedString {
        if self.attributedText == nil {
            // (A plain text has one colour: resolved at once. The timer's is drawn 30 times a second.)
            return NSAttributedString(string: self.text ?? "", attributes: [.font: self.font, .foregroundColor: self.textColor.resolvedColor(with: self.traitCollection)])
        }
        let string = self.string
        var result: NSMutableAttributedString?
        string.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: string.length), options: []) { value, range, _ in
            guard let color = value as? UIColor else {
                return
            }
            let resolved = color.resolvedColor(with: self.traitCollection)
            guard resolved !== color else {
                return
            }
            let mutable = result ?? NSMutableAttributedString(attributedString: string)
            mutable.addAttribute(.foregroundColor, value: resolved, range: range)
            result = mutable
        }
        return result ?? string
    }

    private func component() -> MultilineTextComponent {
        return MultilineTextComponent(text: .plain(self.drawnText), horizontalAlignment: self.textAlignment, maximumNumberOfLines: self.numberOfLines)
    }

    @discardableResult
    private func measure(width: CGFloat) -> CGSize {
        let size = self.content.update(transition: .immediate, component: AnyComponent(self.component()), environment: {}, containerSize: CGSize(width: width, height: 10000.0))
        self.measured = (width, size)
        return size
    }

    private func update() {
        self.measured = nil
        self.setNeedsLayout()
        self.invalidateIntrinsicContentSize()
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let width = size.width > 0.0 ? size.width : 10000.0
        let fitted = self.measure(width: width)
        return CGSize(width: ceil(fitted.width), height: ceil(fitted.height))
    }

    override func sizeToFit() {
        let size = self.sizeThatFits(CGSize(width: 10000.0, height: 10000.0))
        self.bounds.size = size
        self.layoutIfNeeded()
    }

    /// Its text as it draws it on screen, in a picture of the size it fits (`sizeToFit`, which it takes), at `scale`: its
    /// text view's own drawing, where that view lies, in the kind of bitmap the screen's view draws into (`traits`: of the
    /// view the picture is shown in; a plain sRGB bitmap differs from it by a level here and there). Nil for a text of no
    /// size.
    func picture(scale: CGFloat, traits: UITraitCollection) -> CGImage? {
        self.sizeToFit()
        guard self.content.view != nil, self.bounds.width > 0.0, self.bounds.height > 0.0 else {
            return nil
        }
        let format = UIGraphicsImageRendererFormat(for: traits)
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: self.bounds.size, format: format).image { _ in
            self.drawText(at: .zero)
        }.cgImage
    }

    /// Draws its text into the current context as its text view draws it on screen, its own bounds' origin at `origin`
    /// (laid out already: `sizeToFit`).
    func drawText(at origin: CGPoint) {
        guard let view = self.content.view, let context = UIGraphicsGetCurrentContext() else {
            return
        }
        context.saveGState()
        context.translateBy(x: origin.x + view.frame.minX, y: origin.y + view.frame.minY)
        view.draw(view.bounds)
        context.restoreGState()
    }

    override var intrinsicContentSize: CGSize {
        return self.sizeThatFits(CGSize(width: 10000.0, height: 10000.0))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = self.bounds.width > 0.0 ? self.bounds.width : 10000.0
        let size: CGSize
        if let measured = self.measured, measured.width == width {
            size = measured.size
        } else {
            size = self.measure(width: width)
        }
        guard let view = self.content.view else {
            return
        }
        if view.superview == nil {
            self.addSubview(view)
        }
        var origin = CGPoint(x: 0.0, y: floor((self.bounds.height - size.height) / 2.0))
        switch self.textAlignment {
        case .center:
            origin.x = floor((self.bounds.width - size.width) / 2.0)
        case .right:
            origin.x = self.bounds.width - size.width
        default:
            break
        }
        view.frame = CGRect(origin: origin, size: size)
    }
}
