import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import TelegramUIPreferences
import MultilineTextComponent
import ListSectionComponent

/// An info row's card (`FormRowKind.info`), laid out as ItemList's `ItemListInfoItem` in a glass card, in the card's
/// coordinates: a destructive 22 pt "!" badge at (16, 19); the title, medium in the base size on at most two lines, at
/// (46, 20), stopping short of the close button; the text, regular at base × 16/17 in the primary colour, from x 16, 9 pt
/// under the title; 17 pt below the text. The optional close is a 32 × 32 button at (width − 42, 14).
///
/// It takes no tap and shows no highlight. VoiceOver reads one static text, "title\ntext", then the close button. As
/// ItemList's card, the text is a view over the whole card, under the close button, and there is no explicit element
/// list: UIKit then hit-tests by the view stack, so a touch on the close finds the close (an explicit list whose text
/// covered the card made VoiceOver's hit test over the close find the text), and reads in the order of the frames.
final class FormInfoComponent: Component {
    let info: FormInfo
    let theme: PresentationTheme
    let fontSize: PresentationFontSize
    /// The close button was pressed. The list runs the latest content's close (`FormListView`).
    let closePressed: () -> Void

    init(info: FormInfo, theme: PresentationTheme, fontSize: PresentationFontSize, closePressed: @escaping () -> Void) {
        self.info = info
        self.theme = theme
        self.fontSize = fontSize
        self.closePressed = closePressed
    }

    static func ==(lhs: FormInfoComponent, rhs: FormInfoComponent) -> Bool {
        return lhs.info == rhs.info && lhs.theme === rhs.theme && lhs.fontSize == rhs.fontSize
    }

    /// ItemList's close button reached 8 pt past its 32 pt frame.
    private final class CloseButton: UIButton {
        override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
            return self.bounds.insetBy(dx: -8.0, dy: -8.0).contains(point)
        }
    }

    final class View: UIView, ListSectionComponentChildView {
        var customUpdateIsHighlighted: ((Bool) -> Void)?
        var enumerateSiblings: (((UIView) -> Void) -> Void)?
        let separatorInset: CGFloat = 16.0

        let badgeView = UIImageView()
        /// The card's one text for VoiceOver, over the texts and under the close button.
        let textAccessibilityView = UIView()
        private let badgeLabel = ComponentView<Empty>()
        private let title = ComponentView<Empty>()
        private let text = ComponentView<Empty>()
        private(set) var closeButton: UIButton?
        private var component: FormInfoComponent?
        private var badgeTheme: PresentationTheme?
        private var closeIconTheme: PresentationTheme?

        var titleView: UIView? {
            return self.title.view
        }

        var textView: UIView? {
            return self.text.view
        }

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.addSubview(self.badgeView)
            self.textAccessibilityView.isAccessibilityElement = true
            self.textAccessibilityView.accessibilityTraits = .staticText
            self.addSubview(self.textAccessibilityView)
            self.isAccessibilityElement = false
        }

        /// Adds a text view under the text area, hidden from VoiceOver, which reads the texts through the area.
        private func addTextView(_ view: UIView) {
            view.accessibilityElementsHidden = true
            self.insertSubview(view, belowSubview: self.textAccessibilityView)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        @objc private func closeTapped() {
            self.component?.closePressed()
        }

        func update(component: FormInfoComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component
            let width = availableSize.width
            let baseFontSize = formBaseFontSize(component.fontSize)
            let hasClose = component.info.close != nil

            if self.badgeTheme !== component.theme {
                self.badgeTheme = component.theme
                self.badgeView.image = generateStretchableFilledCircleImage(diameter: 22.0, color: component.theme.list.itemDestructiveColor)
            }
            let badgeFrame = CGRect(x: 16.0, y: 19.0, width: 22.0, height: 22.0)
            self.badgeView.frame = badgeFrame

            let badgeLabelSize = self.badgeLabel.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: "!", font: Font.regular(15.0), textColor: component.theme.list.itemCheckColors.foregroundColor))
                )),
                environment: {},
                containerSize: CGSize(width: 100.0, height: 100.0)
            )
            if let badgeLabelView = self.badgeLabel.view {
                if badgeLabelView.superview == nil {
                    self.addTextView(badgeLabelView)
                }
                badgeLabelView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels(badgeFrame.midX - badgeLabelSize.width / 2.0), y: badgeFrame.minY + 2.0 + UIScreenPixel), size: badgeLabelSize)
            }

            // Texts are laid out at once and placed directly: a text's size never animates.
            let titleOrigin = CGPoint(x: badgeFrame.maxX + 8.0, y: 20.0)
            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.info.title, font: Font.medium(baseFontSize), textColor: component.theme.list.itemPrimaryTextColor)),
                    maximumNumberOfLines: 2
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, width - titleOrigin.x - (hasClose ? 42.0 : 16.0)), height: 10000.0)
            )
            let titleFrame = CGRect(origin: titleOrigin, size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addTextView(titleView)
                }
                titleView.frame = titleFrame
            }

            let textSize = self.text.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.info.text, font: Font.regular(floor(baseFontSize * 16.0 / 17.0)), textColor: component.theme.list.itemPrimaryTextColor)),
                    maximumNumberOfLines: 0
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, width - 32.0), height: 10000.0)
            )
            let textFrame = CGRect(origin: CGPoint(x: 16.0, y: titleFrame.maxY + 9.0), size: textSize)
            if let textView = self.text.view {
                if textView.superview == nil {
                    self.addTextView(textView)
                }
                textView.frame = textFrame
            }

            if let close = component.info.close {
                let closeButton: UIButton
                if let current = self.closeButton {
                    closeButton = current
                } else {
                    closeButton = CloseButton(type: .custom)
                    closeButton.addTarget(self, action: #selector(self.closeTapped), for: .touchUpInside)
                    self.closeButton = closeButton
                    self.addSubview(closeButton)
                    self.closeIconTheme = nil
                }
                if self.closeIconTheme !== component.theme {
                    self.closeIconTheme = component.theme
                    closeButton.setImage(PresentationResourcesItemList.itemListCloseIconImage(component.theme), for: [])
                }
                closeButton.frame = CGRect(x: width - 42.0, y: 14.0, width: 32.0, height: 32.0)
                closeButton.accessibilityLabel = close.accessibilityLabel
                closeButton.accessibilityTraits = .button
            } else if let closeButton = self.closeButton {
                self.closeButton = nil
                closeButton.removeFromSuperview()
            }

            let size = CGSize(width: width, height: textFrame.maxY + 17.0)

            self.textAccessibilityView.frame = CGRect(origin: CGPoint(), size: size)
            self.textAccessibilityView.accessibilityLabel = [component.info.title, component.info.text].filter { !$0.isEmpty }.joined(separator: "\n")

            return size
        }
    }

    func makeView() -> View {
        return View(frame: CGRect())
    }

    func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
