import Foundation
import UIKit
import Display
import TelegramPresentationData
import AccountContext
import ComponentFlow
import EmojiStatusComponent

/// A forum's most used topic icons (layer 234's `top_icons`) as capsule tags: in the side list's header under its search
/// field, and in its search. A tap on a tag calls `action` with its icon.
public final class ChatListTopicIconTagsComponent: Component {
    static let height: CGFloat = 40.0
    /// The room the row takes under the search field: it reaches 8pt up into the field's bottom padding, so the capsules
    /// are as far below the field (about 8pt) as the first row's highlight is below them.
    public static let slotHeight: CGFloat = 32.0

    let context: AccountContext
    let theme: PresentationTheme
    let fileIds: [Int64]
    let selectedFileId: Int64?
    let sideInset: CGFloat
    let action: (Int64) -> Void

    public init(context: AccountContext, theme: PresentationTheme, fileIds: [Int64], selectedFileId: Int64?, sideInset: CGFloat, action: @escaping (Int64) -> Void) {
        self.context = context
        self.theme = theme
        self.fileIds = fileIds
        self.selectedFileId = selectedFileId
        self.sideInset = sideInset
        self.action = action
    }

    public static func ==(lhs: ChatListTopicIconTagsComponent, rhs: ChatListTopicIconTagsComponent) -> Bool {
        if lhs.context !== rhs.context {
            return false
        }
        if lhs.theme !== rhs.theme {
            return false
        }
        if lhs.fileIds != rhs.fileIds {
            return false
        }
        if lhs.selectedFileId != rhs.selectedFileId {
            return false
        }
        if lhs.sideInset != rhs.sideInset {
            return false
        }
        return true
    }

    private final class ItemView: UIView {
        var action: (() -> Void)?

        private let button: HighlightTrackingButton
        private let background: UIView
        private let icon = ComponentView<Empty>()

        override init(frame: CGRect) {
            self.button = HighlightTrackingButton()
            self.background = UIView()
            self.background.isUserInteractionEnabled = false

            super.init(frame: frame)

            self.addSubview(self.button)
            self.button.addSubview(self.background)
            self.button.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
            self.button.highligthedChanged = { [weak self] highlighted in
                guard let self, self.bounds.width > 0.0 else {
                    return
                }
                let scale: CGFloat = highlighted ? (self.bounds.width - 1.0) / self.bounds.width : 1.0
                ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateTransformScale(layer: self.layer, scale: scale)
            }
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        @objc private func pressed() {
            self.action?()
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            var mappedPoint = point
            if self.bounds.insetBy(dx: -8.0, dy: -4.0).contains(point) {
                mappedPoint = self.bounds.center
            }
            return super.hitTest(mappedPoint, with: event)
        }

        func update(context: AccountContext, fileId: Int64, isSelected: Bool, theme: PresentationTheme, height: CGFloat) -> CGSize {
            let iconSize = CGSize(width: 20.0, height: 20.0)
            let _ = self.icon.update(
                transition: .immediate,
                component: AnyComponent(EmojiStatusComponent(
                    context: context,
                    animationCache: context.animationCache,
                    animationRenderer: context.animationRenderer,
                    content: .animation(
                        content: .customEmoji(fileId: fileId),
                        size: iconSize,
                        placeholderColor: theme.list.mediaPlaceholderColor,
                        themeColor: theme.list.itemAccentColor,
                        loopMode: .count(0)
                    ),
                    isVisibleForAnimations: false,
                    useSharedAnimation: true,
                    action: nil,
                    emojiFileUpdated: nil
                )),
                environment: {},
                containerSize: iconSize
            )

            let capsuleHeight: CGFloat = 30.0
            let size = CGSize(width: iconSize.width + 12.0 * 2.0, height: height)
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    iconView.isUserInteractionEnabled = false
                    self.button.addSubview(iconView)
                }
                iconView.frame = CGRect(origin: CGPoint(x: floor((size.width - iconSize.width) * 0.5), y: floor((size.height - iconSize.height) * 0.5)), size: iconSize)
            }

            if theme.overallDarkAppearance {
                self.background.backgroundColor = isSelected ? theme.list.itemCheckColors.fillColor : UIColor(white: 1.0, alpha: 0.1)
            } else {
                self.background.backgroundColor = isSelected ? theme.list.itemCheckColors.fillColor : theme.rootController.navigationSearchBar.inputFillColor
            }
            self.background.frame = CGRect(origin: CGPoint(x: 0.0, y: floor((size.height - capsuleHeight) * 0.5)), size: CGSize(width: size.width, height: capsuleHeight))
            self.background.layer.cornerRadius = capsuleHeight * 0.5
            self.button.frame = CGRect(origin: CGPoint(), size: size)
            return size
        }
    }

    public final class View: UIView {
        private let scrollView: UIScrollView
        private var itemViews: [Int64: ItemView] = [:]

        override public init(frame: CGRect) {
            self.scrollView = UIScrollView()
            self.scrollView.showsVerticalScrollIndicator = false
            self.scrollView.showsHorizontalScrollIndicator = false
            self.scrollView.alwaysBounceVertical = false
            self.scrollView.scrollsToTop = false
            self.scrollView.delaysContentTouches = false
            self.scrollView.canCancelContentTouches = true
            self.scrollView.contentInsetAdjustmentBehavior = .never
            self.scrollView.disablesInteractiveTransitionGestureRecognizer = true

            super.init(frame: frame)

            self.addSubview(self.scrollView)
        }

        public required init?(coder: NSCoder) {
            preconditionFailure()
        }

        func update(component: ChatListTopicIconTagsComponent, availableSize: CGSize, transition: ComponentTransition) -> CGSize {
            let size = CGSize(width: availableSize.width, height: ChatListTopicIconTagsComponent.height)
            let spacing: CGFloat = 8.0
            // The first capsule's edge lines up with the search field's.
            let contentInset: CGFloat = 16.0
            var x = component.sideInset + contentInset
            var validIds = Set<Int64>()
            for fileId in component.fileIds {
                validIds.insert(fileId)
                let itemView: ItemView
                if let current = self.itemViews[fileId] {
                    itemView = current
                } else {
                    itemView = ItemView(frame: CGRect())
                    self.itemViews[fileId] = itemView
                    self.scrollView.addSubview(itemView)
                }
                let action = component.action
                itemView.action = {
                    action(fileId)
                }
                let itemSize = itemView.update(context: component.context, fileId: fileId, isSelected: fileId == component.selectedFileId, theme: component.theme, height: size.height)
                itemView.frame = CGRect(origin: CGPoint(x: x, y: 0.0), size: itemSize)
                x += itemSize.width + spacing
            }
            for (fileId, itemView) in self.itemViews where !validIds.contains(fileId) {
                itemView.removeFromSuperview()
                self.itemViews.removeValue(forKey: fileId)
            }
            self.scrollView.frame = CGRect(origin: CGPoint(), size: size)
            self.scrollView.contentSize = CGSize(width: max(size.width, x - spacing + contentInset + component.sideInset), height: size.height)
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
