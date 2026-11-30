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

/// The Transcription screen's first block (the design of 2026-11-27): what on-device speech does, one icon line each
/// (Dictation, Captions, 100% Private), and a "Learn More" link after the last that opens the info sheet. The design's
/// sizes at the default text size (17; its lines are 15), scaled with it (`fontSize`); the icons keep their size. The
/// system font's own tracking (the user's rule, profile v2).
final class SpeechToTextFeaturesComponent: Component {
    struct Feature: Equatable {
        let id: String
        /// A template image of the bundle, drawn in the accent colour.
        let iconName: String
        let title: String
        let text: String
    }

    let features: [Feature]
    let linkTitle: String
    let fontSize: CGFloat
    let titleColor: UIColor
    let textColor: UIColor
    let accentColor: UIColor
    let learnMore: () -> Void

    init(features: [Feature], linkTitle: String, fontSize: CGFloat, titleColor: UIColor, textColor: UIColor, accentColor: UIColor, learnMore: @escaping () -> Void) {
        self.features = features
        self.linkTitle = linkTitle
        self.fontSize = fontSize
        self.titleColor = titleColor
        self.textColor = textColor
        self.accentColor = accentColor
        self.learnMore = learnMore
    }

    static func ==(lhs: SpeechToTextFeaturesComponent, rhs: SpeechToTextFeaturesComponent) -> Bool {
        return lhs.features == rhs.features && lhs.linkTitle == rhs.linkTitle && lhs.fontSize == rhs.fontSize && lhs.titleColor.isEqual(rhs.titleColor) && lhs.textColor.isEqual(rhs.textColor) && lhs.accentColor.isEqual(rhs.accentColor)
    }

    private final class FeatureViews {
        let iconView = UIImageView()
        let title = ComponentView<Empty>()
        let text = ComponentView<Empty>()
        let accessibilityElement: UIAccessibilityElement
        var icon: (name: String, color: UIColor)?

        init(container: UIView) {
            self.accessibilityElement = UIAccessibilityElement(accessibilityContainer: container)
            self.accessibilityElement.accessibilityTraits = .staticText
        }
    }

    final class View: UIView {
        private var featureViews: [String: FeatureViews] = [:]
        private let linkButton = HighlightTrackingButton()
        private let linkTitle = ComponentView<Empty>()
        private let linkArrowView = UIImageView()
        private var linkArrow: (image: UIImage?, color: UIColor, pointSize: CGFloat)?
        private var component: SpeechToTextFeaturesComponent?

        override init(frame: CGRect) {
            super.init(frame: frame)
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
        private func place(_ view: UIView, frame: CGRect, transition: ComponentTransition) {
            if view.superview == nil {
                view.layer.anchorPoint = CGPoint()
                self.addSubview(view)
                view.bounds = CGRect(origin: CGPoint(), size: frame.size)
                view.layer.position = frame.origin
                return
            }
            view.bounds = CGRect(origin: CGPoint(), size: frame.size)
            transition.setPosition(view: view, position: frame.origin)
        }

        func update(component: SpeechToTextFeaturesComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component
            let scale = component.fontSize / 17.0
            // The design of 2026-11-27 (a 402-point phone), measured on its mockup at the default text size: icons
            // centred 31 points in, text from 56, 16 on the right; 20-point lines (a text's box ends with its spacing),
            // a title's capitals 23 points below the block's top, the text's 21.7 below them, the next title's 42.3
            // below the text's last line; Learn More the text's next line, its capitals 34.7 above the block's foot.
            let iconCenterX: CGFloat = 31.0
            let textX: CGFloat = 56.0
            let rightInset: CGFloat = 16.0
            let topInset: CGFloat = floor(21.0 * scale)
            let bottomInset: CGFloat = floor(21.0 * scale)
            let titleSpacing: CGFloat = floor(1.0 * scale)
            let featureSpacing: CGFloat = floor(23.0 * scale)
            let textWidth = max(1.0, availableSize.width - textX - rightInset)
            let titleFont = Font.semibold(floor(15.0 * scale))
            let textFont = Font.regular(floor(15.0 * scale))
            // 17 + 3 points (`TextNode`: floor of the font's line height times this).
            let lineSpacing: CGFloat = 0.18

            var accessibilityElements: [Any] = []
            var validIds = Set<String>()
            var y = topInset
            var lastTextBottom = y
            for (index, feature) in component.features.enumerated() {
                validIds.insert(feature.id)
                let views: FeatureViews
                if let current = self.featureViews[feature.id] {
                    views = current
                } else {
                    views = FeatureViews(container: self)
                    views.iconView.isUserInteractionEnabled = false
                    self.addSubview(views.iconView)
                    self.featureViews[feature.id] = views
                }
                if views.icon?.name != feature.iconName || views.icon?.color.isEqual(component.accentColor) != true {
                    views.icon = (feature.iconName, component.accentColor)
                    views.iconView.image = speechToTextTintedImage(UIImage(bundleImageName: feature.iconName), color: component.accentColor)
                }

                let titleSize = views.title.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: feature.title, font: titleFont, textColor: component.titleColor)), maximumNumberOfLines: 0, lineSpacing: lineSpacing)),
                    environment: {},
                    containerSize: CGSize(width: textWidth, height: 1000.0)
                )
                let textSize = views.text.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: feature.text, font: textFont, textColor: component.textColor)), maximumNumberOfLines: 0, lineSpacing: lineSpacing)),
                    environment: {},
                    containerSize: CGSize(width: textWidth, height: 1000.0)
                )
                let titleFrame = CGRect(origin: CGPoint(x: textX, y: y), size: titleSize)
                let textFrame = CGRect(origin: CGPoint(x: textX, y: titleFrame.maxY + titleSpacing), size: textSize)
                if let titleView = views.title.view {
                    titleView.isUserInteractionEnabled = false
                    titleView.isAccessibilityElement = false
                    self.place(titleView, frame: titleFrame, transition: transition)
                }
                if let textView = views.text.view {
                    textView.isUserInteractionEnabled = false
                    textView.isAccessibilityElement = false
                    self.place(textView, frame: textFrame, transition: transition)
                }
                // The icon's centre about midway between the title's capitals and the text's first line (the design:
                // 15.6 points below the title's capitals, which sit 2.3 below its box's top).
                let iconSize = views.iconView.image?.size ?? CGSize()
                let iconCenterY = floorToScreenPixels(titleFrame.minY + 18.0 * scale)
                transition.setFrame(view: views.iconView, frame: CGRect(origin: CGPoint(x: floorToScreenPixels(iconCenterX - iconSize.width * 0.5), y: iconCenterY - floorToScreenPixels(iconSize.height * 0.5)), size: iconSize))

                views.accessibilityElement.accessibilityLabel = feature.title
                views.accessibilityElement.accessibilityValue = feature.text
                views.accessibilityElement.accessibilityFrameInContainerSpace = CGRect(x: 0.0, y: titleFrame.minY, width: availableSize.width, height: textFrame.maxY - titleFrame.minY)
                accessibilityElements.append(views.accessibilityElement)

                lastTextBottom = textFrame.maxY
                y = textFrame.maxY
                if index != component.features.count - 1 {
                    y += featureSpacing
                }
            }
            for (id, views) in self.featureViews where !validIds.contains(id) {
                views.iconView.removeFromSuperview()
                views.title.view?.removeFromSuperview()
                views.text.view?.removeFromSuperview()
                self.featureViews.removeValue(forKey: id)
            }

            // "Learn More ›" as the last text's next line.
            let linkSize = self.linkTitle.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.linkTitle, font: textFont, textColor: component.accentColor)), maximumNumberOfLines: 1)),
                environment: {},
                containerSize: CGSize(width: textWidth - 16.0, height: 1000.0)
            )
            let arrowPointSize = floor(12.0 * scale)
            if self.linkArrow == nil || self.linkArrow?.color.isEqual(component.accentColor) != true || self.linkArrow?.pointSize != arrowPointSize {
                // The design's chevron.right, 12 points semibold at the default text size.
                let configuration = UIImage.SymbolConfiguration(pointSize: arrowPointSize, weight: .semibold)
                self.linkArrow = (speechToTextTintedImage(UIImage(systemName: "chevron.right", withConfiguration: configuration), color: component.accentColor), component.accentColor, arrowPointSize)
                self.linkArrowView.image = self.linkArrow?.image
            }
            let linkY = lastTextBottom
            let arrowSize = self.linkArrowView.image?.size ?? CGSize()
            let buttonSize = CGSize(width: linkSize.width + 4.0 + arrowSize.width, height: linkSize.height)
            self.linkButton.bounds = CGRect(origin: CGPoint(), size: buttonSize)
            transition.setPosition(view: self.linkButton, position: CGPoint(x: textX + buttonSize.width * 0.5, y: linkY + buttonSize.height * 0.5))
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
            accessibilityElements.append(self.linkButton)
            self.accessibilityElements = accessibilityElements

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
