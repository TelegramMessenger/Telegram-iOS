import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramCore
import TelegramPresentationData
import AccountContext
import ComponentFlow
import EmojiStatusComponent
import AppBundle

private let topicIconTagBackgroundImage: UIImage? = {
    return UIImage(bundleImageName: "Chat/Title Panels/SearchTagTab")?.stretchableImage(withLeftCapWidth: 8, topCapHeight: 0).withRenderingMode(.alwaysTemplate)
}()

/// A forum's most used topic icons (layer 234's `top_icons`) as tags under the side list's search, drawn as Saved
/// Messages' search tags are. A tap selects an icon, which keeps the topics with it; a tap on the selected one clears it.
final class ChatListSearchTopicIconTagsNode: ASDisplayNode {
    static let height: CGFloat = 40.0

    private final class ItemView: UIView {
        private let context: AccountContext
        private let action: () -> Void

        private let button: HighlightTrackingButton
        private let background: UIImageView
        private let icon = ComponentView<Empty>()

        init(context: AccountContext, action: @escaping () -> Void) {
            self.context = context
            self.action = action
            self.button = HighlightTrackingButton()
            self.background = UIImageView()
            self.background.image = topicIconTagBackgroundImage

            super.init(frame: CGRect())

            self.addSubview(self.button)
            self.button.addSubview(self.background)
            self.button.addTarget(self, action: #selector(self.pressed), for: .touchUpInside)
            self.button.highligthedChanged = { [weak self] highlighted in
                guard let self, self.bounds.width > 0.0 else {
                    return
                }
                let topScale: CGFloat = (self.bounds.width - 1.0) / self.bounds.width
                if highlighted {
                    ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateTransformScale(layer: self.layer, scale: topScale)
                } else {
                    ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut).updateTransformScale(layer: self.layer, scale: 1.0)
                }
            }
        }

        required init?(coder: NSCoder) {
            preconditionFailure()
        }

        @objc private func pressed() {
            self.action()
        }

        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
            var mappedPoint = point
            if self.bounds.insetBy(dx: -8.0, dy: -4.0).contains(point) {
                mappedPoint = self.bounds.center
            }
            return super.hitTest(mappedPoint, with: event)
        }

        func update(fileId: Int64, isSelected: Bool, theme: PresentationTheme, height: CGFloat) -> CGSize {
            let iconSize = CGSize(width: 20.0, height: 20.0)
            let _ = self.icon.update(
                transition: .immediate,
                component: AnyComponent(EmojiStatusComponent(
                    context: self.context,
                    animationCache: self.context.animationCache,
                    animationRenderer: self.context.animationRenderer,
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

            // The tag's point is on its right: the icon sits in the body, with the same insets as a Saved Messages tag.
            let size = CGSize(width: iconSize.width + 6.0, height: height)
            let iconFrame = CGRect(origin: CGPoint(x: 0.0, y: floor((size.height - iconSize.height) * 0.5)), size: iconSize)
            if let iconView = self.icon.view {
                if iconView.superview == nil {
                    iconView.isUserInteractionEnabled = false
                    self.button.addSubview(iconView)
                }
                iconView.frame = iconFrame
            }

            if theme.overallDarkAppearance {
                self.background.tintColor = isSelected ? theme.list.itemCheckColors.fillColor : UIColor(white: 1.0, alpha: 0.1)
            } else {
                self.background.tintColor = isSelected ? theme.list.itemCheckColors.fillColor : theme.rootController.navigationSearchBar.inputFillColor
            }
            if let image = self.background.image {
                self.background.frame = CGRect(origin: CGPoint(x: -6.0, y: floorToScreenPixels((size.height - image.size.height) * 0.5)), size: CGSize(width: size.width + 6.0 + 9.0, height: image.size.height))
            }
            self.button.frame = CGRect(origin: CGPoint(), size: size)
            return size
        }
    }

    private let context: AccountContext
    private let scrollView: UIScrollView
    private var itemViews: [Int64: ItemView] = [:]

    private(set) var fileIds: [Int64] = []
    private(set) var selectedFileId: Int64?
    var selectionUpdated: ((Int64?) -> Void)?

    private var validParams: (size: CGSize, sideInset: CGFloat, theme: PresentationTheme)?

    init(context: AccountContext) {
        self.context = context

        self.scrollView = UIScrollView()
        self.scrollView.showsVerticalScrollIndicator = false
        self.scrollView.showsHorizontalScrollIndicator = false
        self.scrollView.alwaysBounceVertical = false
        self.scrollView.scrollsToTop = false
        self.scrollView.delaysContentTouches = false
        self.scrollView.canCancelContentTouches = true
        self.scrollView.contentInsetAdjustmentBehavior = .never
        self.scrollView.disablesInteractiveTransitionGestureRecognizer = true

        super.init()

        self.view.addSubview(self.scrollView)
    }

    func setFileIds(_ fileIds: [Int64]) {
        self.fileIds = fileIds
        if let selectedFileId = self.selectedFileId, !fileIds.contains(selectedFileId) {
            self.selectedFileId = nil
            self.selectionUpdated?(nil)
        }
        self.updateItems()
    }

    private func select(_ fileId: Int64) {
        self.selectedFileId = self.selectedFileId == fileId ? nil : fileId
        self.updateItems()
        self.selectionUpdated?(self.selectedFileId)
    }

    func update(size: CGSize, sideInset: CGFloat, theme: PresentationTheme) {
        self.validParams = (size, sideInset, theme)
        self.updateItems()
    }

    private func updateItems() {
        guard let (size, sideInset, theme) = self.validParams else {
            return
        }
        let spacing: CGFloat = 24.0
        var x = sideInset + 16.0
        var validIds = Set<Int64>()
        for fileId in self.fileIds {
            validIds.insert(fileId)
            let itemView: ItemView
            if let current = self.itemViews[fileId] {
                itemView = current
            } else {
                itemView = ItemView(context: self.context, action: { [weak self] in
                    self?.select(fileId)
                })
                self.itemViews[fileId] = itemView
                self.scrollView.addSubview(itemView)
            }
            let itemSize = itemView.update(fileId: fileId, isSelected: fileId == self.selectedFileId, theme: theme, height: size.height)
            itemView.frame = CGRect(origin: CGPoint(x: x, y: 0.0), size: itemSize)
            x += itemSize.width + spacing
        }
        for (fileId, itemView) in self.itemViews where !validIds.contains(fileId) {
            itemView.removeFromSuperview()
            self.itemViews.removeValue(forKey: fileId)
        }
        self.scrollView.frame = CGRect(origin: CGPoint(), size: size)
        self.scrollView.contentSize = CGSize(width: max(size.width, x - spacing + 16.0 + sideInset), height: size.height)
    }
}
