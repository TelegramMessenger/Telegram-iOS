import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ContextUI

/// The top row of a For you post's menu (the design of 2026-11-27): Interesting and Not Interested side by side, each a
/// thumb over its title, as a system menu's small elements. Each half is a button of its own: the list's highlight
/// gesture (a drag from the long press) covers whole rows, so this row takes taps only, as the chat's transcription
/// rating does (`ChatRateTranscriptionContextItem`).
final class NewsVoteContextItem: ContextMenuCustomItem {
    let interestingTitle: String
    let notInterestedTitle: String
    let interesting: () -> Void
    let notInterested: () -> Void

    init(interestingTitle: String, notInterestedTitle: String, interesting: @escaping () -> Void, notInterested: @escaping () -> Void) {
        self.interestingTitle = interestingTitle
        self.notInterestedTitle = notInterestedTitle
        self.interesting = interesting
        self.notInterested = notInterested
    }

    func node(presentationData: PresentationData, getController: @escaping () -> ContextControllerProtocol?, actionSelected: @escaping (ContextMenuActionResult) -> Void) -> ContextMenuCustomNode {
        return NewsVoteContextItemNode(presentationData: presentationData, item: self, actionSelected: actionSelected)
    }
}

private final class NewsVoteButtonNode: HighlightTrackingButtonNode {
    let highlightView = UIView()
    let iconNode = ASImageNode()
    let labelNode = ImmediateTextNode()

    override init(pointerStyle: PointerStyle? = nil) {
        super.init(pointerStyle: pointerStyle)
        self.highlightView.alpha = 0.0
        self.highlightView.isUserInteractionEnabled = false
        self.iconNode.isUserInteractionEnabled = false
        self.iconNode.displaysAsynchronously = false
        self.labelNode.isUserInteractionEnabled = false
        self.labelNode.displaysAsynchronously = false
        self.labelNode.maximumNumberOfLines = 1
        self.addSubnode(self.iconNode)
        self.addSubnode(self.labelNode)
        self.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            // The list's own highlight: black or white at 10 %, as a rounded plate.
            if highlighted {
                self.highlightView.layer.removeAnimation(forKey: "opacity")
                self.highlightView.alpha = 0.1
            } else {
                UIView.animate(withDuration: 0.2, delay: 0.0, options: [.curveEaseInOut, .beginFromCurrentState], animations: {
                    self.highlightView.alpha = 0.0
                })
            }
        }
    }

    override func didLoad() {
        super.didLoad()
        self.view.insertSubview(self.highlightView, at: 0)
    }
}

private final class NewsVoteContextItemNode: ASDisplayNode, ContextMenuCustomNode {
    private let item: NewsVoteContextItem
    private var presentationData: PresentationData
    private let actionSelected: (ContextMenuActionResult) -> Void

    private let interestingButton = NewsVoteButtonNode()
    private let notInterestedButton = NewsVoteButtonNode()

    init(presentationData: PresentationData, item: NewsVoteContextItem, actionSelected: @escaping (ContextMenuActionResult) -> Void) {
        self.item = item
        self.presentationData = presentationData
        self.actionSelected = actionSelected

        super.init()

        self.addSubnode(self.interestingButton)
        self.addSubnode(self.notInterestedButton)
        self.interestingButton.addTarget(self, action: #selector(self.interestingPressed), forControlEvents: .touchUpInside)
        self.notInterestedButton.addTarget(self, action: #selector(self.notInterestedPressed), forControlEvents: .touchUpInside)
        self.interestingButton.isAccessibilityElement = true
        self.interestingButton.accessibilityTraits = .button
        self.notInterestedButton.isAccessibilityElement = true
        self.notInterestedButton.accessibilityTraits = .button
        self.applyTheme()
    }

    private func applyTheme() {
        let theme = self.presentationData.theme
        let font = Font.regular(13.0)
        // The two assets' names are swapped (ThumbsDown draws a thumb up, ThumbsUp a thumb down); the chat's
        // transcription rating uses them the same way.
        for (button, title, iconName) in [(self.interestingButton, self.item.interestingTitle, "Chat/Context Menu/ThumbsDown"), (self.notInterestedButton, self.item.notInterestedTitle, "Chat/Context Menu/ThumbsUp")] {
            button.iconNode.image = generateTintedImage(image: UIImage(bundleImageName: iconName), color: theme.contextMenu.primaryColor)
            button.labelNode.attributedText = NSAttributedString(string: title, font: font, textColor: theme.contextMenu.primaryColor)
            button.accessibilityLabel = title
            let highlightColor: UIColor = theme.overallDarkAppearance ? .white : .black
            button.highlightView.backgroundColor = highlightColor
            button.highlightView.setMonochromaticEffect(tintColor: highlightColor)
        }
    }

    @objc private func interestingPressed() {
        self.actionSelected(.default)
        self.item.interesting()
    }

    @objc private func notInterestedPressed() {
        self.actionSelected(.default)
        self.item.notInterested()
    }

    // The design of 2026-11-27: 72 pt tall (its separator below, the list's 20 pt row, puts the line 82 pt down); the
    // thumb's glyph 18.7 pt down, the title's capitals 51.3; each half centred on its quarter of the menu; the halves as
    // wide as the longer title and 16 pt on each side.
    private static let height: CGFloat = 72.0
    private static let iconTop: CGFloat = 52.0 / 3.0
    private static let titleTop: CGFloat = 146.0 / 3.0
    private static let titleInset: CGFloat = 16.0

    func updateLayout(constrainedWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        let maxTitleWidth = max(1.0, floor(constrainedWidth * 0.5) - Self.titleInset * 2.0)
        let interestingSize = self.interestingButton.labelNode.updateLayout(CGSize(width: maxTitleWidth, height: 100.0))
        let notInterestedSize = self.notInterestedButton.labelNode.updateLayout(CGSize(width: maxTitleWidth, height: 100.0))
        let halfWidth = ceil(max(interestingSize.width, notInterestedSize.width)) + Self.titleInset * 2.0
        let width = min(constrainedWidth, halfWidth * 2.0)
        return (CGSize(width: width, height: Self.height), { [weak self] size, transition in
            guard let self else {
                return
            }
            let half = floor(size.width * 0.5)
            for (index, (button, titleSize)) in [(self.interestingButton, interestingSize), (self.notInterestedButton, notInterestedSize)].enumerated() {
                let frame = CGRect(x: index == 0 ? 0.0 : half, y: 0.0, width: index == 0 ? half : size.width - half, height: size.height)
                transition.updateFrame(node: button, frame: frame)
                // The list's highlight plate: 10 pt in from the menu's edges, rounded to 20.
                let plateInset: CGFloat = 10.0
                let plate = CGRect(x: index == 0 ? plateInset : 0.0, y: 0.0, width: frame.width - plateInset, height: frame.height)
                button.highlightView.frame = plate
                button.highlightView.layer.cornerRadius = 20.0
                if let image = button.iconNode.image {
                    transition.updateFrame(node: button.iconNode, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((frame.width - image.size.width) * 0.5), y: Self.iconTop), size: image.size))
                }
                transition.updateFrame(node: button.labelNode, frame: CGRect(origin: CGPoint(x: floorToScreenPixels((frame.width - titleSize.width) * 0.5), y: Self.titleTop), size: titleSize))
            }
        })
    }

    func updateLayout(constrainedWidth: CGFloat, maximumWidth: CGFloat, constrainedHeight: CGFloat) -> (CGSize, (CGSize, ContainedViewLayoutTransition) -> Void) {
        return self.updateLayout(constrainedWidth: constrainedWidth, constrainedHeight: constrainedHeight)
    }

    func updateTheme(presentationData: PresentationData) {
        self.presentationData = presentationData
        self.applyTheme()
    }

    func canBeHighlighted() -> Bool {
        return false
    }

    func updateIsHighlighted(isHighlighted: Bool) {
    }

    func performAction() {
    }

    var needsSeparator: Bool {
        return false
    }

    var needsPadding: Bool {
        return false
    }
}
