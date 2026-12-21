import Foundation
import UIKit
import Display
import ComponentFlow
import AccountContext
import TelegramCore
import TelegramPresentationData
import EmojiStatusComponent
import MultilineTextComponent
import NewsFeedSupport

/// What a chip shows: a title, after an emoji or a custom emoji if it has one.
public struct NewsChipContent: Equatable {
    public var title: String
    public var emoji: String?
    public var emojiFileId: Int64?

    public init(title: String, emoji: String? = nil, emojiFileId: Int64? = nil) {
        self.title = title
        self.emoji = emoji
        self.emojiFileId = emojiFileId
    }

    /// An interest category's chip (For you's interests block).
    public init(category: EngineInterestCategory) {
        self.init(title: category.title, emoji: category.emoji, emojiFileId: category.emojiFileId)
    }
}

/// One chip: its content on an accent tint; filled accent when selected. The interests' design of 2026-11-27: 30 pt
/// tall, 13 pt semibold titles, at the default text size; both grow with the lists' text size. Added's sources prompts
/// use the same chips (layer 237).
public final class NewsChipComponent: Component {
    public let context: AccountContext
    public let theme: PresentationTheme
    public let typography: NewsFeedTypography
    public let content: NewsChipContent
    public let isSelected: Bool
    public let action: () -> Void

    public init(context: AccountContext, theme: PresentationTheme, typography: NewsFeedTypography, content: NewsChipContent, isSelected: Bool, action: @escaping () -> Void) {
        self.context = context
        self.theme = theme
        self.typography = typography
        self.content = content
        self.isSelected = isSelected
        self.action = action
    }

    public static func ==(lhs: NewsChipComponent, rhs: NewsChipComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.typography == rhs.typography && lhs.content == rhs.content && lhs.isSelected == rhs.isSelected
    }

    public final class View: UIView {
        private let backgroundLayer = SimpleLayer()
        private let emoji = ComponentView<Empty>()
        private let title = ComponentView<Empty>()
        private var component: NewsChipComponent?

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

        func update(component: NewsChipComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            self.component = component
            // VoiceOver: one button named by its title (the emoji is decoration), selected when picked.
            self.apply(accessibility: ComponentAccessibility(label: component.content.title, traits: component.isSelected ? .selected : []), defaultTraits: .button)
            let theme = component.theme
            let typography = component.typography
            let height: CGFloat = typography.lineMeasure(30.0)
            // The emoji's glyph starts about 9.5 pt in and the title 33 pt in; the title ends 12 pt before the edge, and
            // starts as far from it without an emoji.
            let content = component.content
            let rightInset: CGFloat = 12.0
            let leftInset: CGFloat = content.emoji != nil || content.emojiFileId != nil ? 8.0 : rightInset
            let emojiSize: CGFloat = typography.fontSize(20.0)
            let emojiSpacing: CGFloat = 5.0

            let textColor = component.isSelected ? theme.list.itemCheckColors.foregroundColor : theme.list.itemAccentColor
            self.backgroundLayer.backgroundColor = (component.isSelected ? theme.list.itemAccentColor : theme.list.itemAccentColor.withMultipliedAlpha(0.08)).cgColor
            self.backgroundLayer.cornerRadius = height * 0.5

            var emojiComponent: AnyComponent<Empty>?
            if let fileId = content.emojiFileId {
                emojiComponent = AnyComponent(EmojiStatusComponent(
                    context: component.context,
                    animationCache: component.context.animationCache,
                    animationRenderer: component.context.animationRenderer,
                    content: .animation(content: .customEmoji(fileId: fileId), size: CGSize(width: emojiSize, height: emojiSize), placeholderColor: theme.list.mediaPlaceholderColor, themeColor: textColor, loopMode: .count(0)),
                    isVisibleForAnimations: false,
                    action: nil
                ))
            } else if let emoji = content.emoji {
                emojiComponent = AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: emoji, font: Font.regular(typography.fontSize(17.0)), textColor: textColor))))
            }

            var x = leftInset
            if let emojiComponent {
                // A text emoji's glyph is wider than `emojiSize` at the smaller text sizes (23 pt at 16, where the box was
                // 22), and a text that does not fit is truncated to nothing: its box has room to spare, and the glyph is
                // centred on the emoji's slot whatever its width.
                let size = self.emoji.update(transition: .immediate, component: emojiComponent, environment: {}, containerSize: CGSize(width: emojiSize * 2.0, height: emojiSize * 2.0))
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
                component: AnyComponent(MultilineTextComponent(text: .plain(NSAttributedString(string: content.title, font: Font.semibold(typography.fontSize(13.0)), textColor: textColor)))),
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

/// A feed's block of chips (the interests' design of 2026-11-27): the title centred, in the channel name's font, over
/// chips in centred rows. For you's "What are you interested in?" and Added's sources prompts (layer 237).
public final class NewsChipsBlockComponent: Component {
    public struct Chip: Equatable {
        public let id: AnyHashable
        public let content: NewsChipContent
        public let isSelected: Bool

        public init(id: AnyHashable, content: NewsChipContent, isSelected: Bool) {
            self.id = id
            self.content = content
            self.isSelected = isSelected
        }
    }

    public let context: AccountContext
    public let theme: PresentationTheme
    /// The lists' text size.
    public let typography: NewsFeedTypography
    public let title: String
    public let chips: [Chip]
    /// A chip tapped, by its id.
    public let action: (AnyHashable) -> Void

    public init(context: AccountContext, theme: PresentationTheme, typography: NewsFeedTypography, title: String, chips: [Chip], action: @escaping (AnyHashable) -> Void) {
        self.context = context
        self.theme = theme
        self.typography = typography
        self.title = title
        self.chips = chips
        self.action = action
    }

    public static func ==(lhs: NewsChipsBlockComponent, rhs: NewsChipsBlockComponent) -> Bool {
        return lhs.context === rhs.context && lhs.theme === rhs.theme && lhs.typography == rhs.typography && lhs.title == rhs.title && lhs.chips == rhs.chips
    }

    public final class View: UIView {
        private let titleView = ComponentView<Empty>()
        private var chipViews: [AnyHashable: ComponentView<Empty>] = [:]
        private let separatorLayer = SimpleLayer()

        override init(frame: CGRect) {
            super.init(frame: frame)
            self.layer.addSublayer(self.separatorLayer)
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        func update(component: NewsChipsBlockComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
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
                    text: .plain(NSAttributedString(string: component.title, font: Font.semibold(component.typography.fontSize(15.0)), textColor: theme.list.itemPrimaryTextColor)),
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
            var validIds = Set<AnyHashable>()
            var chips: [(view: ComponentView<Empty>, size: CGSize)] = []
            for item in component.chips {
                validIds.insert(item.id)
                let chip: ComponentView<Empty>
                if let current = self.chipViews[item.id] {
                    chip = current
                } else {
                    chip = ComponentView<Empty>()
                    self.chipViews[item.id] = chip
                }
                let action = component.action
                let chipSize = chip.update(
                    transition: transition,
                    component: AnyComponent(NewsChipComponent(context: component.context, theme: theme, typography: component.typography, content: item.content, isSelected: item.isSelected, action: {
                        action(item.id)
                    })),
                    environment: {},
                    containerSize: CGSize(width: maxRowWidth, height: component.typography.lineMeasure(34.0))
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
