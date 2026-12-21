import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import TelegramPresentationData
import NewsFeedSupport

/// "Ad ⋮" after a sponsored post's name (the design of 2026-11-27): "Ad" and a vertical ellipsis in the accent colour on
/// its tint, 32 × 14 pt at the default text size, in both modes; its title and height follow the line's text size. A tap is the ad's menu (`NewsFeedPostComponent.adBadgeAction`); it takes its
/// own touches, so the row's tap leaves it.
final class NewsAdBadgeView: HighlightTrackingButton {
    private let backgroundLayer = SimpleLayer()
    private let title = ComponentView<Empty>()
    private let dotsLayer = SimpleLayer()
    private var dots: (color: UIColor, image: UIImage?)?

    var action: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.layer.addSublayer(self.backgroundLayer)
        self.layer.addSublayer(self.dotsLayer)
        self.isAccessibilityElement = true
        self.accessibilityTraits = .button
        self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
        self.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            if highlighted {
                self.layer.removeAnimation(forKey: "opacity")
                self.alpha = 0.6
            } else {
                self.alpha = 1.0
                self.layer.animateAlpha(from: 0.6, to: 1.0, duration: 0.2)
            }
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    @objc private func pressed() {
        self.action?()
    }

    /// Lays the badge out and returns its size; the caller places it.
    func update(title: String, theme: PresentationTheme, typography: NewsFeedTypography) -> CGSize {
        // Measured on the mockups at 402 pt: the title's glyphs 5 pt in, the dots' centre 6.5 pt before the end.
        let height: CGFloat = typography.lineMeasure(14.0)
        let leftInset: CGFloat = 5.0
        let dotsSpacing: CGFloat = 5.0
        let dotDiameter: CGFloat = 5.0 / 3.0
        let dotPitch: CGFloat = 10.0 / 3.0
        let rightInset: CGFloat = 6.0
        let color = theme.list.itemAccentColor

        let titleSize = self.title.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: title, font: Font.regular(typography.fontSize(11.0)), textColor: color)))),
            environment: {},
            containerSize: CGSize(width: 100.0, height: height)
        )
        if let titleView = self.title.view {
            if titleView.superview == nil {
                titleView.isUserInteractionEnabled = false
                self.addSubview(titleView)
            }
            titleView.frame = CGRect(origin: CGPoint(x: leftInset, y: floorToScreenPixels((height - titleSize.height) * 0.5)), size: titleSize)
        }

        if self.dots?.color.isEqual(color) != true {
            let image = generateImage(CGSize(width: dotDiameter, height: dotPitch * 2.0 + dotDiameter), rotatedContext: { size, context in
                context.clear(CGRect(origin: CGPoint(), size: size))
                context.setFillColor(color.cgColor)
                for index in 0 ..< 3 {
                    context.fillEllipse(in: CGRect(x: 0.0, y: CGFloat(index) * dotPitch, width: dotDiameter, height: dotDiameter))
                }
            })
            self.dots = (color, image)
            self.dotsLayer.contents = image?.cgImage
        }
        let dotsHeight = dotPitch * 2.0 + dotDiameter
        let dotsX = leftInset + titleSize.width + dotsSpacing
        self.dotsLayer.frame = CGRect(x: dotsX, y: floorToScreenPixels((height - dotsHeight) * 0.5), width: dotDiameter, height: dotsHeight)

        let size = CGSize(width: ceil(dotsX + dotDiameter + rightInset), height: height)
        self.backgroundLayer.backgroundColor = color.withMultipliedAlpha(0.1).cgColor
        self.backgroundLayer.cornerRadius = height * 0.5
        self.backgroundLayer.frame = CGRect(origin: CGPoint(), size: size)
        self.accessibilityLabel = title
        return size
    }

    /// A 44 pt target around the small badge.
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        return self.bounds.insetBy(dx: -8.0, dy: -15.0).contains(point)
    }
}
