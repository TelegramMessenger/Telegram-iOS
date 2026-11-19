import Foundation
import UIKit
import Display
import TelegramPresentationData
import AppBundle
import ComponentFlow
import GlassBackgroundComponent

/// A small pill in the header (today's subtitle badge and wallet balance): a row of texts and images on a rounded fill or
/// on the music island's glass (the balance, the user's call of 2026-11-16), a tap with a press highlight. It draws content scaled down when its frame is narrower than the content. Its colours (the
/// fill, each text's, each image's tint) animate as properties through the update's transition: the look switch never
/// cross-fades it.
final class ProfileHeaderPillView: UIView {
    /// The pill's row, as today's `HStack`: each item centred on the row's middle, `spacing` apart. One attributed line
    /// with image attachments sat low in the pill (the attachments' boxes made the line taller than its text: the user's
    /// report of 2026-11-13).
    struct Content {
        enum Item {
            /// A text in one colour, its first character's (`ProfileTintText`).
            case text(NSAttributedString)
            /// An image drawn white and tinted with `color`, with `overlay` above it untinted.
            case tintedImage(UIImage, color: UIColor, overlay: UIImage?)
        }

        var items: [Item]
        var spacing: CGFloat

        init(items: [Item], spacing: CGFloat) {
            self.items = items
            self.spacing = spacing
        }

        init(text: NSAttributedString) {
            self.items = [.text(text)]
            self.spacing = 0.0
        }
    }

    /// What the pill's content sits on.
    enum Background: Equatable {
        /// A rounded fill of a colour.
        case fill(UIColor)
        /// The music island's glass (`ProfileMusicIslandView`): a capsule tinted with `tint` (nil: untinted).
        case glass(tint: UIColor?, isDark: Bool)
    }

    struct Style: Equatable {
        /// Horizontal and vertical padding around the text.
        var padding: CGSize
        /// The least height.
        var minHeight: CGFloat
    }

    /// "when?" (today's `PeerInfoSubtitleBadgeView`: 11 pt), on glass (the user, 2026-11-16: "when? тоже стеклянная
    /// кнопка"): 8 × 4 padding.
    static let statusBadgeStyle = Style(padding: CGSize(width: 8.0, height: 4.0), minHeight: 0.0)
    /// Balance: 12 pt, in the music island's row (the user, 2026-11-16: "в один ряд с ней"), as tall as the island with
    /// its side inset.
    static let balanceStyle = Style(padding: CGSize(width: 12.0, height: 1.0), minHeight: 24.0)

    private let backgroundLayer = SimpleLayer()
    private var glassContainer: GlassBackgroundContainerView?
    private var glass: GlassBackgroundView?
    private var glassStyle: (tint: UIColor?, isDark: Bool)?
    private let contentView = UIView()
    private var itemViews: [UIView] = []
    private var itemSizes: [CGSize] = []
    private var content = Content(items: [], spacing: 0.0)
    private var naturalSize = CGSize()
    var action: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.addSublayer(self.backgroundLayer)
        self.contentView.isUserInteractionEnabled = false
        self.addSubview(self.contentView)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
        self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private static func itemSize(_ item: Content.Item) -> CGSize {
        switch item {
        case let .text(text):
            let bounds = text.boundingRect(with: CGSize(width: 10000.0, height: 100.0), options: [.usesLineFragmentOrigin], context: nil)
            return CGSize(width: ceil(bounds.width), height: ceil(bounds.height))
        case let .tintedImage(image, _, _):
            return image.size
        }
    }

    /// The row's size without the padding.
    private static func rowSize(_ sizes: [CGSize], spacing: CGFloat) -> CGSize {
        let width = sizes.reduce(0.0, { $0 + $1.width }) + spacing * CGFloat(max(0, sizes.count - 1))
        let height = sizes.reduce(0.0, { max($0, $1.height) })
        return CGSize(width: width, height: height)
    }

    static func measure(_ content: Content, style: Style) -> CGSize {
        let row = ProfileHeaderPillView.rowSize(content.items.map(ProfileHeaderPillView.itemSize), spacing: content.spacing)
        return CGSize(width: row.width + style.padding.width * 2.0, height: max(style.minHeight, row.height + style.padding.height * 2.0))
    }

    static func measure(_ text: NSAttributedString, style: Style) -> CGSize {
        return ProfileHeaderPillView.measure(Content(text: text), style: style)
    }

    /// The view's frame is set by its parent; this lays the content out in `self.bounds`. `transition` animates a change of
    /// colours (the first update applies at once).
    func update(content: Content, style: Style, fill: UIColor, accessibilityLabel: String, transition: ComponentTransition) {
        self.update(content: content, style: style, background: .fill(fill), accessibilityLabel: accessibilityLabel, transition: transition)
    }

    func update(content: Content, style: Style, background: Background, accessibilityLabel: String, transition: ComponentTransition) {
        let isFirst = self.backgroundLayer.backgroundColor == nil && self.glassStyle == nil
        let transition: ComponentTransition = isFirst ? .immediate : transition
        self.content = content
        // The views follow the items' kinds; a change of kinds builds them again.
        var views: [UIView] = []
        for (index, item) in content.items.enumerated() {
            let existing = index < self.itemViews.count ? self.itemViews[index] : nil
            switch item {
            case let .text(text):
                let textView = (existing as? ProfileTintText) ?? ProfileTintText()
                let color = text.length == 0 ? nil : text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
                textView.update(text: text, color: color ?? .white, transition: existing === textView ? transition : .immediate)
                views.append(textView)
            case let .tintedImage(image, color, overlay):
                let imageView = (existing as? ProfileTintImageView) ?? ProfileTintImageView()
                imageView.update(image: image, color: color, overlay: overlay, transition: existing === imageView ? transition : .immediate)
                views.append(imageView)
            }
        }
        for view in self.itemViews where !views.contains(where: { $0 === view }) {
            view.removeFromSuperview()
        }
        for view in views where view.superview !== self.contentView {
            self.contentView.addSubview(view)
        }
        self.itemViews = views
        self.itemSizes = content.items.map(ProfileHeaderPillView.itemSize)
        self.naturalSize = ProfileHeaderPillView.measure(content, style: style)
        switch background {
        case let .fill(fill):
            if let glassContainer = self.glassContainer {
                self.addSubview(self.contentView)
                glassContainer.removeFromSuperview()
                self.glassContainer = nil
                self.glass = nil
                self.glassStyle = nil
            }
            transition.setBackgroundColor(layer: self.backgroundLayer, color: fill)
        case let .glass(tint, isDark):
            self.backgroundLayer.backgroundColor = UIColor.clear.cgColor
            if self.glassContainer == nil {
                let glassContainer = GlassBackgroundContainerView()
                let glass = GlassBackgroundView()
                glassContainer.contentView.addSubview(glass)
                glass.contentView.addSubview(self.contentView)
                self.insertSubview(glassContainer, at: 0)
                self.glassContainer = glassContainer
                self.glass = glass
            }
            self.glassStyle = (tint, isDark)
            if !self.bounds.isEmpty {
                self.updateGlass(size: self.bounds.size, transition: transition)
            }
        }
        self.accessibilityLabel = accessibilityLabel
        self.setNeedsLayout()
    }

    /// The glass at `size`, as the music island lays its own out (`ProfileMusicIslandView.update`).
    private func updateGlass(size: CGSize, transition: ComponentTransition) {
        guard let glassContainer = self.glassContainer, let glass = self.glass, let glassStyle = self.glassStyle else {
            return
        }
        let bounds = CGRect(origin: CGPoint(), size: size)
        transition.setFrame(view: glassContainer, frame: bounds)
        glassContainer.update(size: size, isDark: glassStyle.isDark, transition: transition)
        transition.setFrame(view: glass, frame: bounds)
        let tintColor: GlassBackgroundView.TintColor
        if let tint = glassStyle.tint {
            tintColor = GlassBackgroundView.TintColor(kind: .custom(style: .default, color: tint))
        } else {
            tintColor = GlassBackgroundView.TintColor(kind: .untinted)
        }
        glass.update(size: size, cornerRadius: size.height / 2.0, isDark: glassStyle.isDark, tintColor: tintColor, isInteractive: true, transition: transition)
    }

    func update(text: NSAttributedString, style: Style, fill: UIColor, accessibilityLabel: String, transition: ComponentTransition) {
        self.update(content: Content(text: text), style: style, fill: fill, accessibilityLabel: accessibilityLabel, transition: transition)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let bounds = self.bounds
        self.backgroundLayer.frame = bounds
        self.backgroundLayer.cornerRadius = bounds.height / 2.0
        self.updateGlass(size: bounds.size, transition: .immediate)
        // A clamped frame (a narrow band) scales the content down rather than cutting it.
        let scale = min(1.0, bounds.width / max(1.0, self.naturalSize.width))
        let row = ProfileHeaderPillView.rowSize(self.itemSizes, spacing: self.content.spacing)
        self.contentView.transform = .identity
        self.contentView.bounds = CGRect(origin: CGPoint(), size: row)
        self.contentView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        self.contentView.transform = CGAffineTransform(scaleX: scale, y: scale)
        var x: CGFloat = 0.0
        for (view, size) in zip(self.itemViews, self.itemSizes) {
            view.frame = CGRect(x: x, y: floor((row.height - size.height) / 2.0 * UIScreenScale) / UIScreenScale, width: size.width, height: size.height)
            x += size.width + self.content.spacing
        }
    }

    /// The press: on glass, the interactive glass's own from iOS 26; a fill, and glass before iOS 26, dims.
    private var dimsOnPress: Bool {
        if self.glassStyle != nil, #available(iOS 26.0, *) {
            return false
        }
        return true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        if self.dimsOnPress {
            self.alpha = 0.7
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        if self.dimsOnPress {
            self.alpha = 1.0
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        if self.dimsOnPress {
            self.alpha = 1.0
        }
    }

    @objc private func tapped() {
        self.action?()
    }
}

/// An image whose colour animates as a property: drawn white and tinted (the layer's multiply colour), with an overlay
/// above it untinted.
final class ProfileTintImageView: UIView {
    private let tintLayer = SimpleLayer()
    private let overlayLayer = SimpleLayer()
    private var image: UIImage?
    private var overlay: UIImage?
    /// The tint layer holds a colour set here. Not read from the layer: a multiply colour is opaque white until set (never
    /// nil), and white is a real tint.
    private var hasTint = false
    /// The image at its own size, centred in the bounds (a centred image view's), rather than filling them.
    var centersImage = false {
        didSet {
            if self.centersImage != oldValue {
                self.setNeedsLayout()
            }
        }
    }

    /// Transparent contents for its own layer: a tappable icon (the QR code) takes touches on iOS 26/27 only when its
    /// layer renders something.
    private static let transparentContents: CGImage? = generateImage(CGSize(width: 1.0, height: 1.0), opaque: false, rotatedContext: { size, context in
        context.clear(CGRect(origin: CGPoint(), size: size))
    })?.cgImage

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.layer.contents = ProfileTintImageView.transparentContents
        self.layer.addSublayer(self.tintLayer)
        self.layer.addSublayer(self.overlayLayer)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func update(image: UIImage, color: UIColor, overlay: UIImage?, transition: ComponentTransition) {
        if self.image !== image {
            self.image = image
            self.tintLayer.contents = image.cgImage
            self.setNeedsLayout()
        }
        if self.overlay !== overlay {
            self.overlay = overlay
            self.overlayLayer.contents = overlay?.cgImage
        }
        // The first colour applies at once, not fading in from white.
        (self.hasTint ? transition : .immediate).setTintColor(layer: self.tintLayer, color: color)
        self.hasTint = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        var frame = self.bounds
        if self.centersImage, let image = self.image {
            frame = CGRect(x: floorToScreenPixels((self.bounds.width - image.size.width) / 2.0), y: floorToScreenPixels((self.bounds.height - image.size.height) / 2.0), width: image.size.width, height: image.size.height)
        }
        self.tintLayer.frame = frame
        self.overlayLayer.frame = frame
    }
}

/// Today's wallet icon, 14 pt, as two images: the TON mark in white, to tint, and its highlight, white above it untinted.
let profileWalletBalanceIconImages: (mark: UIImage, highlight: UIImage?)? = {
    let size = CGSize(width: 14.0, height: 14.0)
    func fitted(_ image: UIImage?) -> UIImage? {
        guard let image = image.flatMap({ generateTintedImage(image: $0, color: .white) }) else {
            return nil
        }
        return generateImage(size, rotatedContext: { size, context in
            context.clear(CGRect(origin: CGPoint(), size: size))
            UIGraphicsPushContext(context)
            let fitted = image.size.fitted(size)
            image.draw(in: CGRect(x: (size.width - fitted.width) / 2.0, y: (size.height - fitted.height) / 2.0, width: fitted.width, height: fitted.height))
            UIGraphicsPopContext()
        })
    }
    guard let mark = fitted(UIImage(bundleImageName: "Wallet/TopGram")) else {
        return nil
    }
    return (mark, fitted(UIImage(bundleImageName: "Wallet/TransactionGramHighlight")))
}()

/// The balance's arrow, white, to tint.
let profileBalanceArrowImage: UIImage? = UIImage(bundleImageName: "Item List/InlineTextRightArrow").flatMap { generateTintedImage(image: $0, color: .white) }
