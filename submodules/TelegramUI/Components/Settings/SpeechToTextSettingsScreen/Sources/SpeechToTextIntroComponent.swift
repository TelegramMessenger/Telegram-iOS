import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import AppBundle

/// `image` in `color`, drawn into a bitmap whatever it holds: the design's icons are SVG and its chevrons SF Symbols,
/// which an image view shows in their own colour (the designer's patch of 2026-11-25).
func speechToTextTintedImage(_ image: UIImage?, color: UIColor) -> UIImage? {
    guard let image else {
        return nil
    }
    return generateImage(image.size, rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        UIGraphicsPushContext(context)
        image.draw(in: bounds)
        UIGraphicsPopContext()
        context.setBlendMode(.sourceIn)
        context.setFillColor(color.cgColor)
        context.fill(bounds)
    })
}

/// The 60-point tile of the screen's first block: the red of the design with its light from above, and the white
/// microphone (the designer's patch of 2026-11-25, Figma "Speech to Text · iOS").
private func speechToTextIntroTile() -> UIImage? {
    let size = CGSize(width: 60.0, height: 60.0)
    return generateImage(size, rotatedContext: { size, context in
        let bounds = CGRect(origin: CGPoint(), size: size)
        context.clear(bounds)
        context.addPath(UIBezierPath(roundedRect: bounds, cornerRadius: 16.0).cgPath)
        context.clip()
        context.setFillColor(UIColor(rgb: 0xff453a).cgColor)
        context.fill(bounds)
        // White from 14% to nothing, top to bottom, added on (the design's plus-lighter layer).
        context.setBlendMode(.plusLighter)
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(white: 1.0, alpha: 0.14).cgColor, UIColor(white: 1.0, alpha: 0.0).cgColor] as CFArray, locations: [0.0, 1.0]) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: 0.0, y: size.height), options: [])
        }
        context.setBlendMode(.normal)
        // The glass edge.
        context.addPath(UIBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 15.5).cgPath)
        context.setStrokeColor(UIColor(white: 1.0, alpha: 0.18).cgColor)
        context.setLineWidth(1.0)
        context.strokePath()
        if let icon = UIImage(bundleImageName: "Settings/Dictation/Microphone") {
            // The design's "icon white", inset 17.92% from the top and 26.67% from the sides.
            UIGraphicsPushContext(context)
            icon.draw(in: CGRect(x: 16.0, y: 10.75, width: 28.0, height: 38.5))
            UIGraphicsPopContext()
        }
    })
}

/// The Dictation screen's first block (the designer's patch of 2026-11-25, Figma "Speech to Text · iOS", the
/// "Dictation" island): the red microphone tile, the title, what it does and a "Learn More" link that opens the info
/// sheet. The design's sizes at the default text size (17), scaled with it (`fontSize`). The design's letter spacing is
/// left out: the system font's own tracking (the user's rule, profile v2).
final class SpeechToTextIntroComponent: Component {
    let title: String
    let text: String
    let linkTitle: String
    let fontSize: CGFloat
    let titleColor: UIColor
    let textColor: UIColor
    let accentColor: UIColor
    let learnMore: () -> Void

    init(title: String, text: String, linkTitle: String, fontSize: CGFloat, titleColor: UIColor, textColor: UIColor, accentColor: UIColor, learnMore: @escaping () -> Void) {
        self.title = title
        self.text = text
        self.linkTitle = linkTitle
        self.fontSize = fontSize
        self.titleColor = titleColor
        self.textColor = textColor
        self.accentColor = accentColor
        self.learnMore = learnMore
    }

    static func ==(lhs: SpeechToTextIntroComponent, rhs: SpeechToTextIntroComponent) -> Bool {
        return lhs.title == rhs.title && lhs.text == rhs.text && lhs.linkTitle == rhs.linkTitle && lhs.fontSize == rhs.fontSize && lhs.titleColor.isEqual(rhs.titleColor) && lhs.textColor.isEqual(rhs.textColor) && lhs.accentColor.isEqual(rhs.accentColor)
    }

    final class View: UIView {
        private let tileView = UIImageView()
        private let title = ComponentView<Empty>()
        private let text = ComponentView<Empty>()
        private let linkButton = HighlightTrackingButton()
        private let linkTitle = ComponentView<Empty>()
        private let linkArrowView = UIImageView()
        private var linkArrow: (image: UIImage?, color: UIColor)?
        private var component: SpeechToTextIntroComponent?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.tileView.image = speechToTextIntroTile()
            self.addSubview(self.tileView)
            self.addSubview(self.linkButton)
            self.linkArrowView.isUserInteractionEnabled = false
            self.linkButton.addSubview(self.linkArrowView)
            self.linkButton.addTarget(self, action: #selector(self.linkPressed), for: .touchUpInside)
            self.linkButton.highligthedChanged = { [weak self] highlighted in
                self?.linkButton.alpha = highlighted ? 0.6 : 1.0
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func linkPressed() {
            self.component?.learnMore()
        }

        /// Places a view by the anchor-point technique: anchored at its top-left corner, so a new size (the text
        /// re-wrapped on a rotation or a fold) takes the bounds at once while only the position animates (AGENTS.md,
        /// "Animated text: anchor it, never animate its size"; the review of phase 5).
        private func place(_ view: UIView, in container: UIView, frame: CGRect, transition: ComponentTransition) {
            if view.superview == nil {
                view.layer.anchorPoint = CGPoint()
                container.addSubview(view)
                view.bounds = CGRect(origin: CGPoint(), size: frame.size)
                view.layer.position = frame.origin
                return
            }
            view.bounds = CGRect(origin: CGPoint(), size: frame.size)
            transition.setPosition(view: view, position: frame.origin)
        }

        func update(component: SpeechToTextIntroComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component
            let scale = component.fontSize / 17.0
            let sideInset: CGFloat = 20.0
            let topInset: CGFloat = 20.0
            let bottomInset: CGFloat = 18.0
            let tileSize = CGSize(width: 60.0, height: 60.0)
            let tileSpacing: CGFloat = 14.0
            let textWidth = max(1.0, availableSize.width - sideInset * 2.0)

            let titleParagraph = NSMutableParagraphStyle()
            titleParagraph.minimumLineHeight = floor(28.0 * scale)
            titleParagraph.maximumLineHeight = floor(28.0 * scale)
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.title, attributes: [.font: Font.bold(floor(22.0 * scale)), .foregroundColor: component.titleColor, .paragraphStyle: titleParagraph])), maximumNumberOfLines: 0)),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 1000.0)
            )

            let textParagraph = NSMutableParagraphStyle()
            textParagraph.minimumLineHeight = floor(22.0 * scale)
            textParagraph.maximumLineHeight = floor(22.0 * scale)
            let textFont = Font.regular(component.fontSize)
            let textSize = self.text.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.text, attributes: [.font: textFont, .foregroundColor: component.textColor, .paragraphStyle: textParagraph])), maximumNumberOfLines: 0)),
                environment: {},
                containerSize: CGSize(width: textWidth, height: 1000.0)
            )

            let linkSize = self.linkTitle.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.linkTitle, attributes: [.font: textFont, .foregroundColor: component.accentColor, .paragraphStyle: textParagraph])), maximumNumberOfLines: 1)),
                environment: {},
                containerSize: CGSize(width: textWidth - 16.0, height: 1000.0)
            )
            if self.linkArrow == nil || self.linkArrow?.color.isEqual(component.accentColor) != true {
                // The design's chevron.right (14 points, medium) after the link.
                let configuration = UIImage.SymbolConfiguration(pointSize: 14.0, weight: .medium)
                self.linkArrow = (speechToTextTintedImage(UIImage(systemName: "chevron.right", withConfiguration: configuration), color: component.accentColor), component.accentColor)
                self.linkArrowView.image = self.linkArrow?.image
            }

            let titleY = topInset + tileSize.height + tileSpacing
            let textY = titleY + titleSize.height + 2.0
            let linkY = textY + textSize.height

            transition.setFrame(view: self.tileView, frame: CGRect(origin: CGPoint(x: sideInset, y: topInset), size: tileSize))
            if let titleView = self.title.view {
                titleView.isUserInteractionEnabled = false
                self.place(titleView, in: self, frame: CGRect(origin: CGPoint(x: sideInset, y: titleY), size: titleSize), transition: transition)
            }
            if let textView = self.text.view {
                textView.isUserInteractionEnabled = false
                self.place(textView, in: self, frame: CGRect(origin: CGPoint(x: sideInset, y: textY), size: textSize), transition: transition)
            }
            let arrowSize = self.linkArrowView.image?.size ?? CGSize()
            let buttonSize = CGSize(width: linkSize.width + 4.0 + arrowSize.width, height: linkSize.height)
            self.linkButton.bounds = CGRect(origin: CGPoint(), size: buttonSize)
            transition.setPosition(view: self.linkButton, position: CGPoint(x: sideInset + buttonSize.width * 0.5, y: linkY + buttonSize.height * 0.5))
            if let linkTitleView = self.linkTitle.view {
                if linkTitleView.superview == nil {
                    linkTitleView.isUserInteractionEnabled = false
                    self.linkButton.insertSubview(linkTitleView, at: 0)
                }
                linkTitleView.frame = CGRect(origin: CGPoint(), size: linkSize)
            }
            self.linkArrowView.frame = CGRect(origin: CGPoint(x: linkSize.width + 4.0, y: floorToScreenPixels((linkSize.height - arrowSize.height) * 0.5) + 1.0), size: arrowSize)
            self.linkButton.accessibilityLabel = component.linkTitle
            self.linkButton.accessibilityTraits = .link

            return CGSize(width: availableSize.width, height: linkY + linkSize.height + bottomInset)
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
