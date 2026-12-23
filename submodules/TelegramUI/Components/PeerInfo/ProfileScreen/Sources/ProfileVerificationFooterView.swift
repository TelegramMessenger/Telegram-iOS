import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramCore
import TelegramPresentationData
import AccountContext
import TextFormat
import MultilineTextWithEntitiesComponent

/// Today's verification comment (item 9004): the verifier's custom emoji, then its description with its entities and
/// the URLs found in it, under the last card without a background. A link opens as today's (`openExternalUrl`).
final class ProfileVerificationFooterView: UIView {
    private let text = ComponentView<Empty>()
    /// The footer as one VoiceOver element: its text, activation opening the first link and an action per link when
    /// there are several (today's `PeerInfoScreenCommentItem`).
    private let accessibilityArea = AccessibilityAreaNode()
    var onLink: ((String) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.addSubview(self.accessibilityArea.view)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    static let verticalInset: CGFloat = 7.0

    /// Today's entities: the description's own, plus the URLs found in it that no link already covers
    /// (`peerVerificationDescriptionEntities`, private in PeerInfoScreen).
    static func entities(_ verification: PeerVerification) -> [MessageTextEntity] {
        var result = verification.descriptionEntities
        for entity in generateTextEntities(verification.description, enabledTypes: [.allUrl]) {
            let overlaps = result.contains(where: { current in
                switch current.type {
                case .Url, .TextUrl, .Email:
                    return current.range.overlaps(entity.range)
                default:
                    return false
                }
            })
            if !overlaps {
                result.append(entity)
            }
        }
        return result
    }

    /// Lays the text out for `width` and returns the footer's height. Its one colour is a tinted layer's, animating
    /// through `transition` (the look switch).
    func update(verification: PeerVerification, width: CGFloat, context: AccountContext, theme: PresentationTheme, fontSize: CGFloat, color: UIColor, transition: ComponentTransition) -> CGFloat {
        let font = Font.regular(fontSize)
        let prefix = "  "
        let shifted = ProfileVerificationFooterView.entities(verification).map { entity in
            MessageTextEntity(range: (entity.range.lowerBound + prefix.count) ..< (entity.range.upperBound + prefix.count), type: entity.type)
        }
        // Drawn in its tint (`tintColors`): the string itself is the same in every look, so a switch does not redraw it.
        // A block quote is drawn in the string's own colours (the component's fallback), so then it keeps `color`.
        let hasBlockQuote = shifted.contains(where: { entity in
            if case .BlockQuote = entity.type {
                return true
            }
            return false
        })
        let stringColor: UIColor = hasBlockQuote ? color : .white
        let attributed = NSMutableAttributedString(attributedString: stringWithAppliedEntities(prefix + verification.description, entities: shifted, baseColor: stringColor, linkColor: stringColor, baseFont: font, linkFont: font, boldFont: Font.semibold(fontSize), italicFont: Font.italic(fontSize), boldItalicFont: Font.semiboldItalic(fontSize), fixedFont: Font.monospace(fontSize), blockQuoteFont: font, message: nil))
        attributed.addAttribute(ChatTextInputAttributes.customEmoji, value: ChatTextInputTextCustomEmojiAttribute(interactivelySelectedFromPackId: nil, fileId: verification.iconFileId, file: nil), range: NSRange(location: 0, length: 1))

        let inset = ProfileInfoCardView.horizontalInset
        let size = self.text.update(
            transition: transition,
            component: AnyComponent(MultilineTextWithEntitiesComponent(
                context: context,
                animationCache: context.animationCache,
                animationRenderer: context.animationRenderer,
                placeholderColor: theme.list.mediaPlaceholderColor,
                text: .plain(attributed),
                maximumNumberOfLines: 0,
                lineSpacing: 0.12,
                highlightColor: color.withAlphaComponent(0.2),
                highlightAction: { attributes in
                    return attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] != nil ? NSAttributedString.Key(rawValue: TelegramTextAttributes.URL) : nil
                },
                tapAction: { [weak self] attributes, _ in
                    if let url = attributes[NSAttributedString.Key(rawValue: TelegramTextAttributes.URL)] as? String {
                        self?.onLink?(url)
                    }
                },
                tintColors: [color]
            )),
            environment: {},
            containerSize: CGSize(width: max(1.0, width - inset * 2.0), height: 10000.0)
        )
        if let view = self.text.view {
            if view.superview == nil {
                self.addSubview(view)
            }
            view.frame = CGRect(x: inset, y: ProfileVerificationFooterView.verticalInset, width: size.width, height: size.height)
            view.accessibilityElementsHidden = true
        }
        let height = size.height + ProfileVerificationFooterView.verticalInset * 2.0
        self.accessibilityArea.frame = CGRect(x: 0.0, y: 0.0, width: width, height: height)
        self.accessibilityArea.applyAccessibilityText(attributed, linkAttribute: NSAttributedString.Key(rawValue: TelegramTextAttributes.URL), open: { [weak self] value in
            if let url = value as? String {
                self?.onLink?(url)
            }
        })
        return height
    }
}
