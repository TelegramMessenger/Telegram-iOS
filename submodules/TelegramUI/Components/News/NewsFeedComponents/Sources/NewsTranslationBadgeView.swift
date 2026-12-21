import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent
import TelegramPresentationData
import NewsFeedSupport

/// What a translated For you post shows after its channel's name (layer 237): its languages, "RU → EN".
public struct NewsPostTranslationBadge: Equatable {
    /// "RU → EN": the post's language and the target's, as codes.
    public let title: String
    /// The badge as VoiceOver reads it with the row's name: "Translated from Russian to English".
    public let accessibilityLabel: String

    public init(title: String, accessibilityLabel: String) {
        self.title = title
        self.accessibilityLabel = accessibilityLabel
    }
}

/// "RU → EN" in the secondary colour on its light pill, as the "Ad" badge is drawn in the accent's; its height and title
/// follow the line's text size. It takes no touches: the row's tap and long press go on under it.
final class NewsTranslationBadgeView: UIView {
    private let backgroundLayer = SimpleLayer()
    private let title = ComponentView<Empty>()

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.isUserInteractionEnabled = false
        self.layer.addSublayer(self.backgroundLayer)
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    /// Lays the badge out and returns its size; the caller places it.
    func update(badge: NewsPostTranslationBadge, theme: PresentationTheme, typography: NewsFeedTypography) -> CGSize {
        let height: CGFloat = typography.lineMeasure(14.0)
        let sideInset: CGFloat = 5.0
        let color = theme.list.itemSecondaryTextColor
        let titleSize = self.title.update(
            transition: .immediate,
            component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: badge.title, font: Font.medium(typography.fontSize(11.0)), textColor: color)))),
            environment: {},
            containerSize: CGSize(width: 200.0, height: height)
        )
        if let titleView = self.title.view {
            if titleView.superview == nil {
                self.addSubview(titleView)
            }
            titleView.frame = CGRect(origin: CGPoint(x: sideInset, y: floorToScreenPixels((height - titleSize.height) * 0.5)), size: titleSize)
        }
        let size = CGSize(width: ceil(titleSize.width + sideInset * 2.0), height: height)
        self.backgroundLayer.backgroundColor = color.withMultipliedAlpha(0.1).cgColor
        self.backgroundLayer.cornerRadius = height * 0.5
        self.backgroundLayer.frame = CGRect(origin: CGPoint(), size: size)
        return size
    }
}
