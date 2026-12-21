import Foundation
import UIKit
import Display
import ComponentFlow
import MultilineTextComponent

/// A row title on one line, with an optional icon 5 pt after it, centred on the text and 1 pt up
/// (`ItemListDisclosureItem.swift:828`), such as the Premium star; and the row's value text, right-aligned at the end of
/// the space. The title is laid out first and the value gets what is left, 10 pt after the title, and is left out when
/// nothing is (`itemListDisclosureLabelConstrainedWidth`), so a long title at a large text size is never covered. An
/// optional detail text lies 2 pt under the title, on as many lines as it needs, across the width the value leaves (10
/// pt short of it, as the old screens' subtitles were narrowed by their value). The value is centred on the whole
/// height, title and detail, so it stays on the arrow's line, which the row centres (ItemList centred its value on the
/// row too). An optional badge, a pill 5 pt after the title or its icon (ItemList's `titleBadge`), takes its room from
/// the title, which truncates first: the badge is never cut.
final class FormTitleComponent: Component {
    /// Text in medium 11 on a rounded rect of radius 5 (ItemList's stretchable 16 pt image), with 5 pt of padding at the
    /// sides and 2 above and below.
    struct Badge: Equatable {
        let text: String
        let textColor: UIColor
        let fillColor: UIColor
    }

    let text: String
    let font: UIFont
    let color: UIColor
    let icon: UIImage?
    let value: String
    let valueColor: UIColor
    let detail: String
    let detailFont: UIFont?
    let detailColor: UIColor
    /// 0: as many lines as the detail needs; a switch's subtitle takes one.
    let detailMaximumNumberOfLines: Int
    let badge: Badge?

    init(text: String, font: UIFont, color: UIColor, icon: UIImage?, value: String = "", valueColor: UIColor = .clear, detail: String = "", detailFont: UIFont? = nil, detailColor: UIColor = .clear, detailMaximumNumberOfLines: Int = 0, badge: Badge? = nil) {
        self.text = text
        self.font = font
        self.color = color
        self.icon = icon
        self.value = value
        self.valueColor = valueColor
        self.detail = detail
        self.detailFont = detailFont
        self.detailColor = detailColor
        self.detailMaximumNumberOfLines = detailMaximumNumberOfLines
        self.badge = badge
    }

    static func ==(lhs: FormTitleComponent, rhs: FormTitleComponent) -> Bool {
        return lhs.text == rhs.text && lhs.font == rhs.font && lhs.color == rhs.color && lhs.icon === rhs.icon && lhs.value == rhs.value && lhs.valueColor == rhs.valueColor && lhs.detail == rhs.detail && lhs.detailFont == rhs.detailFont && lhs.detailColor == rhs.detailColor && lhs.detailMaximumNumberOfLines == rhs.detailMaximumNumberOfLines && lhs.badge == rhs.badge
    }

    final class View: UIView {
        private let title = ComponentView<Empty>()
        private var iconView: UIImageView?
        private var value: ComponentView<Empty>?
        private var detail: ComponentView<Empty>?
        private var badgeBackgroundView: UIImageView?
        private var badgeFillColor: UIColor?
        private var badgeText: ComponentView<Empty>?
        /// The component last drawn (what tests read a title's colour from).
        private(set) var component: FormTitleComponent?

        /// The value text, which a context menu opens from; nil when the row has no value or no room for it.
        var valueView: UIView? {
            return self.value?.view
        }

        /// The detail text under the title; nil when the row has none.
        var detailView: UIView? {
            return self.detail?.view
        }

        /// The badge after the title, its text as its one subview; nil when the row has none.
        var badgeView: UIView? {
            return self.badgeBackgroundView
        }

        func update(component: FormTitleComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component

            let iconSpacing: CGFloat = 5.0
            let iconWidth = component.icon.flatMap { iconSpacing + $0.size.width } ?? 0.0

            // The badge is measured first: the title gives up its room.
            let badgeSideInset: CGFloat = 5.0
            let badgeVerticalInset: CGFloat = 2.0
            var badgeTextSize = CGSize()
            var badgeWidth: CGFloat = 0.0
            if let badge = component.badge {
                let badgeText: ComponentView<Empty>
                if let current = self.badgeText {
                    badgeText = current
                } else {
                    badgeText = ComponentView()
                    self.badgeText = badgeText
                }
                badgeTextSize = badgeText.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: badge.text, font: Font.medium(11.0), textColor: badge.textColor)),
                        maximumNumberOfLines: 1
                    )),
                    environment: {},
                    containerSize: CGSize(width: max(1.0, availableSize.width), height: availableSize.height)
                )
                badgeWidth = iconSpacing + badgeTextSize.width + badgeSideInset * 2.0
            }

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.text, font: component.font, textColor: component.color)),
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - iconWidth - badgeWidth), height: availableSize.height)
            )
            let titleFrame = CGRect(origin: CGPoint(), size: titleSize)
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                titleView.frame = titleFrame
            }

            if let icon = component.icon {
                let iconView: UIImageView
                if let current = self.iconView {
                    iconView = current
                } else {
                    iconView = UIImageView()
                    self.iconView = iconView
                    self.addSubview(iconView)
                }
                iconView.image = icon
                iconView.frame = CGRect(
                    origin: CGPoint(x: titleFrame.maxX + iconSpacing, y: floor((titleFrame.height - icon.size.height) / 2.0) - 1.0),
                    size: icon.size
                )
            } else if let iconView = self.iconView {
                self.iconView = nil
                iconView.removeFromSuperview()
            }

            if let badge = component.badge, let badgeText = self.badgeText {
                let badgeBackgroundView: UIImageView
                if let current = self.badgeBackgroundView {
                    badgeBackgroundView = current
                } else {
                    badgeBackgroundView = UIImageView()
                    self.badgeBackgroundView = badgeBackgroundView
                    self.addSubview(badgeBackgroundView)
                }
                if self.badgeFillColor != badge.fillColor {
                    self.badgeFillColor = badge.fillColor
                    badgeBackgroundView.image = generateFilledRoundedRectImage(size: CGSize(width: 16.0, height: 16.0), cornerRadius: 5.0, color: badge.fillColor)?.stretchableImage(withLeftCapWidth: 6, topCapHeight: 6)
                }
                let badgeSize = CGSize(width: badgeTextSize.width + badgeSideInset * 2.0, height: badgeTextSize.height + badgeVerticalInset * 2.0)
                badgeBackgroundView.frame = CGRect(
                    origin: CGPoint(x: titleFrame.maxX + iconWidth + iconSpacing, y: floorToScreenPixels((titleFrame.height - badgeSize.height) * 0.5)),
                    size: badgeSize
                )
                if let badgeTextView = badgeText.view {
                    if badgeTextView.superview !== badgeBackgroundView {
                        badgeBackgroundView.addSubview(badgeTextView)
                    }
                    badgeTextView.frame = CGRect(origin: CGPoint(x: badgeSideInset, y: badgeVerticalInset), size: badgeTextSize)
                }
            } else {
                if let badgeBackgroundView = self.badgeBackgroundView {
                    self.badgeBackgroundView = nil
                    self.badgeFillColor = nil
                    badgeBackgroundView.removeFromSuperview()
                }
                if let badgeText = self.badgeText {
                    self.badgeText = nil
                    badgeText.view?.removeFromSuperview()
                }
            }

            var size = CGSize(width: titleSize.width + iconWidth + badgeWidth, height: titleSize.height)

            // Narrower than an ellipsis, the value would be a sliver; ItemList's text node drew nothing there.
            let valueSpacing: CGFloat = 10.0
            let valueMaxWidth = availableSize.width - size.width - valueSpacing
            let ellipsisWidth = ceil(NSAttributedString(string: "\u{2026}", attributes: [.font: component.font]).size().width)
            // Placed once the height is known, centred on the title and the detail together.
            var placedValue: (view: UIView, size: CGSize)?
            if !component.value.isEmpty && valueMaxWidth >= ellipsisWidth {
                let value: ComponentView<Empty>
                if let current = self.value {
                    value = current
                } else {
                    value = ComponentView()
                    self.value = value
                }
                let valueSize = value.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: component.value, font: component.font, textColor: component.valueColor)),
                        maximumNumberOfLines: 1
                    )),
                    environment: {},
                    containerSize: CGSize(width: valueMaxWidth, height: availableSize.height)
                )
                size.width = availableSize.width
                size.height = max(size.height, valueSize.height)
                if let valueView = value.view {
                    if valueView.superview == nil {
                        self.addSubview(valueView)
                    }
                    placedValue = (valueView, valueSize)
                }
            } else if let value = self.value {
                self.value = nil
                value.view?.removeFromSuperview()
            }

            // Laid out at once and placed directly, as the title: a text's size never animates.
            if !component.detail.isEmpty {
                let detail: ComponentView<Empty>
                if let current = self.detail {
                    detail = current
                } else {
                    detail = ComponentView()
                    self.detail = detail
                }
                let detailSize = detail.update(
                    transition: .immediate,
                    component: AnyComponent(MultilineTextComponent(
                        text: .plain(NSAttributedString(string: component.detail, font: component.detailFont ?? component.font, textColor: component.detailColor)),
                        maximumNumberOfLines: component.detailMaximumNumberOfLines
                    )),
                    environment: {},
                    containerSize: CGSize(width: max(1.0, availableSize.width - (placedValue.map { $0.size.width + valueSpacing } ?? 0.0)), height: 10000.0)
                )
                let detailFrame = CGRect(origin: CGPoint(x: 0.0, y: size.height + 2.0), size: detailSize)
                if let detailView = detail.view {
                    if detailView.superview == nil {
                        self.addSubview(detailView)
                    }
                    detailView.frame = detailFrame
                }
                size.width = max(size.width, detailSize.width)
                size.height = detailFrame.maxY
            } else if let detail = self.detail {
                self.detail = nil
                detail.view?.removeFromSuperview()
            }

            if let (valueView, valueSize) = placedValue {
                valueView.frame = CGRect(origin: CGPoint(x: availableSize.width - valueSize.width, y: floor((size.height - valueSize.height) / 2.0)), size: valueSize)
            }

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
