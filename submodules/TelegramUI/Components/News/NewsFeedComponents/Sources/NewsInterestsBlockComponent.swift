import Foundation
import UIKit
import Display
import ComponentFlow
import AccountContext
import TelegramCore
import TelegramPresentationData
import EmojiStatusComponent
import MultilineTextComponent

/// One category chip: emoji (or custom emoji) and title on an accent tint; filled accent when selected. The design of
/// 2026-11-27: 30 pt tall, 13 pt semibold titles.
public final class NewsInterestChipComponent: Component {
    public let context: AccountContext
    public let theme: PresentationTheme
    public let category: EngineInterestCategory
    public let isSelected: Bool
    public let action: () -> Void

    public init(context: AccountContext, theme: PresentationTheme, category: EngineInterestCategory, isSelected: Bool, action: @escaping () -> Void) {
        self.context = context
        self.theme = theme
        self.category = category
        self.isSelected = isSelected
        self.action = action
    }

    public static func ==(lhs: NewsInterestChipComponent, rhs: NewsInterestChipComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.category == rhs.category && lhs.isSelected == rhs.isSelected
    }

    public final class View: UIView {
        private let backgroundLayer = SimpleLayer()
        private let emoji = ComponentView<Empty>()
        private let title = ComponentView<Empty>()
        private var component: NewsInterestChipComponent?

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.layer.addSublayer(self.backgroundLayer)
            self.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(self.tapped)))
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        @objc private func tapped() {
            self.component?.action()
        }

        override public func accessibilityActivate() -> Bool {
            guard let component = self.component else {
                return false
            }
            component.action()
            return true
        }

        func update(component: NewsInterestChipComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component
            // VoiceOver: one button named by the category's title (the emoji is decoration), selected when picked.
            self.apply(accessibility: ComponentAccessibility(label: component.category.title, traits: component.isSelected ? .selected : []), defaultTraits: .button)
            let theme = component.theme
            let height: CGFloat = 30.0
            // The emoji's glyph starts about 9.5 pt in and the title 33 pt in; the title ends 12 pt before the edge.
            let leftInset: CGFloat = 8.0
            let rightInset: CGFloat = 12.0
            let emojiSize: CGFloat = 20.0
            let emojiSpacing: CGFloat = 5.0

            let textColor = component.isSelected ? theme.list.itemCheckColors.foregroundColor : theme.list.itemAccentColor
            self.backgroundLayer.backgroundColor = (component.isSelected ? theme.list.itemAccentColor : theme.list.itemAccentColor.withMultipliedAlpha(0.08)).cgColor
            self.backgroundLayer.cornerRadius = height * 0.5

            var emojiComponent: AnyComponent<Empty>?
            if let fileId = component.category.emojiFileId {
                emojiComponent = AnyComponent(EmojiStatusComponent(
                    context: component.context,
                    animationCache: component.context.animationCache,
                    animationRenderer: component.context.animationRenderer,
                    content: .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: emojiSize, height: emojiSize), placeholderColor: theme.list.mediaPlaceholderColor, themeColor: textColor, loopMode: .count(0)),
                    isVisibleForAnimations: false,
                    action: nil
                ))
            } else if let emoji = component.category.emoji {
                emojiComponent = AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: emoji, font: Font.regular(17.0), textColor: textColor))))
            }

            var x = leftInset
            if let emojiComponent {
                let size = self.emoji.update(transition: .immediate, component: emojiComponent, environment: {}, containerSize: CGSize(width: emojiSize + 4.0, height: emojiSize + 4.0))
                if let emojiView = self.emoji.view {
                    if emojiView.superview == nil {
                        self.addSubview(emojiView)
                    }
                    emojiView.isHidden = false
                    transition.setFrame(view: emojiView, frame: CGRect(origin: CGPoint(x: x + floor((emojiSize - size.width) * 0.5), y: floor((height - size.height) * 0.5)), size: size))
                }
                x += emojiSize + emojiSpacing
            } else {
                self.emoji.view?.isHidden = true
            }

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: component.category.title, font: Font.semibold(13.0), textColor: textColor)))),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - x - rightInset), height: height)
            )
            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.addSubview(titleView)
                }
                transition.setFrame(view: titleView, frame: CGRect(origin: CGPoint(x: x, y: floor((height - titleSize.height) * 0.5)), size: titleSize))
            }

            let size = CGSize(width: x + titleSize.width + rightInset, height: height)
            transition.setFrame(layer: self.backgroundLayer, frame: CGRect(origin: CGPoint(), size: size))
            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}

/// The "What are you interested in?" block (the design of 2026-11-27): the title centred, in the channel name's font,
/// over category chips in centred rows.
public final class NewsInterestsBlockComponent: Component {
    public let context: AccountContext
    public let theme: PresentationTheme
    public let title: String
    public let categories: [EngineInterestCategory]
    public let selectedIds: Set<Int32>
    public let toggle: (Int32) -> Void

    public init(context: AccountContext, theme: PresentationTheme, title: String, categories: [EngineInterestCategory], selectedIds: Set<Int32>, toggle: @escaping (Int32) -> Void) {
        self.context = context
        self.theme = theme
        self.title = title
        self.categories = categories
        self.selectedIds = selectedIds
        self.toggle = toggle
    }

    public static func ==(lhs: NewsInterestsBlockComponent, rhs: NewsInterestsBlockComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.title == rhs.title && lhs.categories == rhs.categories && lhs.selectedIds == rhs.selectedIds
    }

    public final class View: UIView {
        private let titleView = ComponentView<Empty>()
        private var chipViews: [Int32: ComponentView<Empty>] = [:]
        private let separatorLayer = SimpleLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.layer.addSublayer(self.separatorLayer)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        func update(component: NewsInterestsBlockComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let theme = component.theme
            // The design of 2026-11-27, measured at 402 pt: the title's capitals 12.3 pt under the block's top, the
            // chips 38 pt under it (11 under the title's 17 pt line), 6 pt apart both ways, 12 pt above the block's foot.
            let sideInset: CGFloat = 16.0
            let topInset: CGFloat = 10.0
            let bottomInset: CGFloat = 12.0
            let contentSpacing: CGFloat = 11.0
            let chipSpacing: CGFloat = 6.0

            let titleSize = self.titleView.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: component.title, font: Font.semibold(15.0), textColor: theme.list.itemPrimaryTextColor)),
                    horizontalAlignment: .center,
                    maximumNumberOfLines: 2
                )),
                environment: {},
                containerSize: CGSize(width: max(1.0, availableSize.width - sideInset * 2.0), height: 100.0)
            )
            let titleFrame = CGRect(origin: CGPoint(x: floorToScreenPixels((availableSize.width - titleSize.width) * 0.5), y: topInset), size: titleSize)
            if let view = self.titleView.view {
                if view.superview == nil {
                    // VoiceOver: the block's heading.
                    view.accessibilityTraits = [.staticText, .header]
                    self.addSubview(view)
                }
                transition.setFrame(view: view, frame: titleFrame)
            }

            // Every chip measured first, then wrapped into rows that are centred on the block.
            let maxRowWidth = max(1.0, availableSize.width - sideInset * 2.0)
            var validIds = Set<Int32>()
            var chips: [(view: ComponentView<Empty>, size: CGSize)] = []
            for category in component.categories {
                validIds.insert(category.id)
                let chip: ComponentView<Empty>
                if let current = self.chipViews[category.id] {
                    chip = current
                } else {
                    chip = ComponentView<Empty>()
                    self.chipViews[category.id] = chip
                }
                let toggle = component.toggle
                let chipSize = chip.update(
                    transition: transition,
                    component: AnyComponent(NewsInterestChipComponent(context: component.context, theme: theme, category: category, isSelected: component.selectedIds.contains(category.id), action: {
                        toggle(category.id)
                    })),
                    environment: {},
                    containerSize: CGSize(width: maxRowWidth, height: 34.0)
                )
                chips.append((chip, chipSize))
            }
            var rows: [[Int]] = []
            var rowWidth: CGFloat = 0.0
            for (index, chip) in chips.enumerated() {
                if let last = rows.last, !last.isEmpty, rowWidth + chipSpacing + chip.size.width <= maxRowWidth {
                    rows[rows.count - 1].append(index)
                    rowWidth += chipSpacing + chip.size.width
                } else {
                    rows.append([index])
                    rowWidth = chip.size.width
                }
            }
            var y = titleFrame.maxY + contentSpacing
            for (rowIndex, row) in rows.enumerated() {
                let width = row.reduce(0.0, { $0 + chips[$1].size.width }) + chipSpacing * CGFloat(max(0, row.count - 1))
                let rowHeight = row.reduce(0.0, { max($0, chips[$1].size.height) })
                var x = floorToScreenPixels((availableSize.width - width) * 0.5)
                for index in row {
                    let (chip, chipSize) = chips[index]
                    if let view = chip.view {
                        if view.superview == nil {
                            self.addSubview(view)
                        }
                        transition.setFrame(view: view, frame: CGRect(origin: CGPoint(x: x, y: y + floorToScreenPixels((rowHeight - chipSize.height) * 0.5)), size: chipSize))
                    }
                    x += chipSize.width + chipSpacing
                }
                y += rowHeight
                if rowIndex != rows.count - 1 {
                    y += chipSpacing
                }
            }
            for (id, chip) in self.chipViews where !validIds.contains(id) {
                chip.view?.removeFromSuperview()
                self.chipViews.removeValue(forKey: id)
            }

            let height = y + bottomInset
            self.separatorLayer.backgroundColor = theme.list.itemPlainSeparatorColor.cgColor
            transition.setFrame(layer: self.separatorLayer, frame: CGRect(x: sideInset, y: height - UIScreenPixel, width: availableSize.width - sideInset * 2.0, height: UIScreenPixel))
            return CGSize(width: availableSize.width, height: height)
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, transition: transition)
    }
}
