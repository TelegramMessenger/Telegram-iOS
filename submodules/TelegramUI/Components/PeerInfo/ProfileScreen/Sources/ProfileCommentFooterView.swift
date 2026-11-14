import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import TextFormat
import MultilineTextWithEntitiesComponent

/// A comment under a card (slice 4a; today's `PeerInfoScreenCommentItem`): its text, links tappable, and an optional
/// icon before it (the managed bot's, 14 pt, the text 18 pt after its start). Insets as the verification footer's.
final class ProfileCommentFooterView: UIView {
    private let text = ComponentView<Empty>()
    private let iconView = ProfileTintImageView()
    /// The comment as one VoiceOver element, activation opening its first link.
    private let accessibilityArea = AccessibilityAreaNode()
    var onLink: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.iconView.isUserInteractionEnabled = false
        self.addSubview(self.iconView)
        self.addSubview(self.accessibilityArea.view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Lays the comment out for `width` and returns its height. `text` carries its fonts and links
    /// (`TelegramTextAttributes.URL`); it is drawn in `color`, its links in `linkColor`, as tinted layers whose colours
    /// animate through `transition` (the look switch). `icon` is white, drawn in `color`.
    func update(text attributed: NSAttributedString, icon: UIImage?, width: CGFloat, context: AccountContext, theme: PresentationTheme, color: UIColor, linkColor: UIColor, linkHighlightColor: UIColor, transition: ComponentTransition) -> CGFloat {
        let inset = ProfileInfoCardView.horizontalInset
        let verticalInset = ProfileVerificationFooterView.verticalInset
        let textShift: CGFloat = icon != nil ? 18.0 : 0.0
        let roles = NSMutableAttributedString(attributedString: attributed)
        attributed.enumerateAttribute(NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), in: NSRange(location: 0, length: attributed.length), options: []) { value, range, _ in
            roles.addAttribute(TextTintRoles.roleKey, value: value != nil ? 1 : 0, range: range)
        }
        let size = self.text.update(
            transition: transition,
            component: AnyComponent(MultilineTextWithEntitiesComponent(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                placeholderColor: theme.list.mediaPlaceholderColor,
                text: .plain(roles),
                maximumNumberOfLines: 0,
                lineSpacing: 0.12,
                highlightColor: linkHighlightColor,
                highlightAction: { attributes in
                    return attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] != nil ? NSAttributedString.Key(rawValue: TelegramTextAttributes.URL) : nil
                },
                tapAction: { [weak self] attributes, _ in
                    if let url = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] as? String {
                        self?.onLink?(url)
                    }
                },
                tintColors: [color, linkColor]
            )),
            environment: {},
            containerSize: CGSize(width: max(1.0, width - inset * 2.0 - textShift), height: 10000.0)
        )
        if let view = self.text.view {
            if view.superview == nil {
                self.addSubview(view)
            }
            view.frame = CGRect(x: inset + textShift, y: verticalInset, width: size.width, height: size.height)
            view.accessibilityElementsHidden = true
        }
        if let icon {
            self.iconView.update(image: icon, color: color, overlay: nil, transition: transition)
        }
        self.iconView.isHidden = icon == nil
        if let icon {
            self.iconView.frame = CGRect(x: inset, y: verticalInset + 1.0, width: icon.size.width, height: icon.size.height)
        }
        let height = size.height + verticalInset * 2.0
        self.accessibilityArea.frame = CGRect(x: 0.0, y: 0.0, width: width, height: height)
        self.accessibilityArea.applyAccessibilityText(attributed, linkAttribute: NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), open: { [weak self] value in
            if let url = value as? String {
                self?.onLink?(url)
            }
        })
        return height
    }
}
