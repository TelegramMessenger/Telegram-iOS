import Foundation
import UIKit
import Display
import ComponentFlow
import TelegramPresentationData
import MultilineTextComponent

/// The header panel under the folder tabs while a folder's list shows only its unread chats ("Show Unread").
/// Tapping it shows all chats again.
public final class ChatListUnreadOnlyPanelComponent: Component {
    let theme: PresentationTheme
    let strings: PresentationStrings
    let action: () -> Void

    public init(
        theme: PresentationTheme,
        strings: PresentationStrings,
        action: @escaping () -> Void
    ) {
        self.theme = theme
        self.strings = strings
        self.action = action
    }

    public static func ==(lhs: ChatListUnreadOnlyPanelComponent, rhs: ChatListUnreadOnlyPanelComponent) -> Bool {
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.strings !== rhs.strings {
            return false
        }
        return true
    }

    public final class View: HighlightTrackingButton {
        private let iconView = UIImageView()
        private let title = ComponentView<Empty>()
        private let subtitle = ComponentView<Empty>()
        private let contentContainer = UIView()

        private var component: ChatListUnreadOnlyPanelComponent?
        private var iconTheme: PresentationTheme?

        override init(frame: CGRect) {
            super.init(frame: frame)

            self.contentContainer.isUserInteractionEnabled = false
            self.addSubview(self.contentContainer)
            self.contentContainer.addSubview(self.iconView)

            self.isAccessibilityElement = true
            self.accessibilityTraits = .button

            self.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
            self.highligthedChanged = { [weak self] highlighted in
                guard let self else {
                    return
                }
                if highlighted {
                    self.contentContainer.layer.removeAnimation(forKey: "opacity")
                    self.contentContainer.alpha = 0.6
                } else {
                    self.contentContainer.alpha = 1.0
                    self.contentContainer.layer.animateAlpha(from: 0.6, to: 1.0, duration: 0.2)
                }
            }
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        @objc private func pressed() {
            self.component?.action()
        }

        func update(component: ChatListUnreadOnlyPanelComponent, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
            self.component = component

            let size = CGSize(width: availableSize.width, height: 40.0)
            let sideInset: CGFloat = 12.0
            let iconSize = CGSize(width: 24.0, height: 24.0)

            if self.iconTheme !== component.theme {
                self.iconTheme = component.theme
                self.iconView.image = generateTintedImage(image: UIImage(bundleImageName: "Chat/Context Menu/ShowUnread"), color: component.theme.list.itemPrimaryTextColor)
            }
            self.iconView.frame = CGRect(origin: CGPoint(x: sideInset, y: floor((size.height - iconSize.height) * 0.5)), size: iconSize)

            let textSideInset = sideInset + iconSize.width + 8.0
            let maxTextWidth = max(1.0, size.width - textSideInset * 2.0)

            let titleText = component.strings.ChatList_UnreadOnlyPanel_ShowAll
            let subtitleText = component.strings.ChatList_UnreadOnlyPanel_Info

            let titleSize = self.title.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: titleText, font: Font.semibold(14.0), textColor: component.theme.list.itemPrimaryTextColor)),
                    truncationType: .end,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: maxTextWidth, height: 100.0)
            )
            let subtitleSize = self.subtitle.update(
                transition: .immediate,
                component: AnyComponent(MultilineTextComponent(
                    text: .plain(NSAttributedString(string: subtitleText, font: Font.regular(12.0), textColor: component.theme.list.itemSecondaryTextColor)),
                    truncationType: .end,
                    maximumNumberOfLines: 1
                )),
                environment: {},
                containerSize: CGSize(width: maxTextWidth, height: 100.0)
            )

            let textSpacing: CGFloat = 0.0
            let textHeight = titleSize.height + textSpacing + subtitleSize.height
            let titleFrame = CGRect(origin: CGPoint(x: floor((size.width - titleSize.width) * 0.5), y: floor((size.height - textHeight) * 0.5)), size: titleSize)
            let subtitleFrame = CGRect(origin: CGPoint(x: floor((size.width - subtitleSize.width) * 0.5), y: titleFrame.maxY + textSpacing), size: subtitleSize)

            if let titleView = self.title.view {
                if titleView.superview == nil {
                    self.contentContainer.addSubview(titleView)
                }
                titleView.frame = titleFrame
            }
            if let subtitleView = self.subtitle.view {
                if subtitleView.superview == nil {
                    self.contentContainer.addSubview(subtitleView)
                }
                subtitleView.frame = subtitleFrame
            }

            self.contentContainer.frame = CGRect(origin: CGPoint(), size: size)

            self.accessibilityLabel = titleText
            self.accessibilityValue = subtitleText

            return size
        }
    }

    public func makeView() -> View {
        return View(frame: CGRect())
    }

    public func update(view: View, availableSize: CGSize, state: EmptyComponentState, environment: Environment<Empty>, transition: ComponentTransition) -> CGSize {
        return view.update(component: self, availableSize: availableSize, state: state, environment: environment, transition: transition)
    }
}
