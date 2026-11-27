import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramPresentationData
import ContextUI
import NewsFeedComponents

/// A long press's preview of an expanded post, or of any sponsored post (the design of 2026-11-27): the post laid out
/// whole (no Show more) on a card of its own, 370 pt wide at 402, as a context menu's controller preview. A post taller
/// than the room left above its menu is cut, its last lines fading into the card under a gradient of the card's own
/// colour (`maxHeight`); the card itself, its corners included, stays opaque.
final class NewsPostPreviewController: ViewController {
    private let component: NewsFeedPostComponent
    private let maxHeight: CGFloat

    private var previewNode: NewsPostPreviewNode {
        return self.displayNode as! NewsPostPreviewNode
    }

    init(component: NewsFeedPostComponent, maxHeight: CGFloat) {
        self.component = component
        self.maxHeight = maxHeight
        super.init(navigationBarPresentationData: nil)
        self.statusBar.statusBarStyle = .Ignore
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadDisplayNode() {
        self.displayNode = NewsPostPreviewNode(component: self.component)
        self.displayNodeDidLoad()
    }

    /// The menu offers the screen less 12 pt a side; the card keeps the list's 16.
    static func cardWidth(availableWidth: CGFloat, screenWidth: CGFloat) -> CGFloat {
        return min(availableWidth, screenWidth - 32.0)
    }

    override func preferredContentSizeForLayout(_ layout: ContainerViewLayout) -> CGSize? {
        let width = NewsPostPreviewController.cardWidth(availableWidth: layout.size.width, screenWidth: layout.size.width + 24.0)
        let height = self.previewNode.contentHeight(width: width)
        return CGSize(width: width, height: min(height, self.maxHeight))
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.previewNode.update(size: layout.size, transition: transition)
    }
}

private final class NewsPostPreviewNode: ASDisplayNode {
    // The card's own room around the row's layout, measured on the mockups: 6 pt above, 4 below.
    private static let topInset: CGFloat = 6.0
    private static let bottomInset: CGFloat = 4.0
    /// The design of 2026-11-27: the text fades evenly over the card's last 42 pt.
    private static let fadeHeight: CGFloat = 42.0

    private let component: NewsFeedPostComponent
    private let post = ComponentView<Empty>()
    /// Over the content's foot when it is cut: clear to the card's colour.
    private let fadeLayer = CAGradientLayer()
    private var measured: (width: CGFloat, height: CGFloat)?

    init(component: NewsFeedPostComponent) {
        self.component = component
        super.init()
        let backgroundColor = component.theme.list.plainBackgroundColor
        self.backgroundColor = backgroundColor
        self.clipsToBounds = true
        self.fadeLayer.colors = [backgroundColor.withAlphaComponent(0.0).cgColor, backgroundColor.cgColor]
        self.fadeLayer.startPoint = CGPoint(x: 0.5, y: 0.0)
        self.fadeLayer.endPoint = CGPoint(x: 0.5, y: 1.0)
        self.fadeLayer.isHidden = true
        // Above the post, which is added under it.
        self.fadeLayer.zPosition = 1.0
        self.layer.addSublayer(self.fadeLayer)
    }

    /// The card's height for the whole post at `width` (its layout, which also builds the post's views).
    func contentHeight(width: CGFloat) -> CGFloat {
        if let measured = self.measured, measured.width == width {
            return measured.height
        }
        let size = self.post.update(
            transition: .immediate,
            component: AnyComponent(self.component),
            environment: {},
            containerSize: CGSize(width: width, height: 100000.0)
        )
        let height = ceil(NewsPostPreviewNode.topInset + size.height + NewsPostPreviewNode.bottomInset)
        self.measured = (width, height)
        return height
    }

    func update(size: CGSize, transition: ContainedViewLayoutTransition) {
        let contentHeight = self.contentHeight(width: size.width)
        if let postView = self.post.view {
            if postView.superview == nil {
                // A preview takes no touches of its own: the menu's own tap rules hold over it.
                postView.isUserInteractionEnabled = false
                self.view.addSubview(postView)
            }
            postView.frame = CGRect(origin: CGPoint(x: 0.0, y: NewsPostPreviewNode.topInset), size: CGSize(width: size.width, height: contentHeight - NewsPostPreviewNode.topInset - NewsPostPreviewNode.bottomInset))
        }
        // Cut short: the last lines fade into the card's bottom.
        let isCut = contentHeight > size.height + 0.5
        self.fadeLayer.isHidden = !isCut
        if isCut {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.fadeLayer.frame = CGRect(x: 0.0, y: size.height - NewsPostPreviewNode.fadeHeight, width: size.width, height: NewsPostPreviewNode.fadeHeight)
            CATransaction.commit()
        }
    }
}

/// A controller preview that grows out of the pressed row, as the chat list's previews do.
final class NewsPostPreviewContentSource: ContextControllerContentSource {
    let controller: ViewController
    weak var sourceView: UIView?
    let navigationController: NavigationController?
    let passthroughTouches: Bool

    init(controller: ViewController, sourceView: UIView, navigationController: NavigationController?, passthroughTouches: Bool) {
        self.controller = controller
        self.sourceView = sourceView
        self.navigationController = navigationController
        self.passthroughTouches = passthroughTouches
    }

    func transitionInfo() -> ContextControllerTakeControllerInfo? {
        let sourceView = self.sourceView
        return ContextControllerTakeControllerInfo(contentAreaInScreenSpace: CGRect(origin: CGPoint(), size: CGSize(width: 10.0, height: 10.0)), sourceNode: { [weak sourceView] in
            if let sourceView {
                return (sourceView, sourceView.bounds)
            } else {
                return nil
            }
        })
    }

    func animatedIn() {
    }
}

/// The "Ad ⋮" badge's menu stays by the badge.
final class NewsAdBadgeReferenceContentSource: ContextReferenceContentSource {
    let keepInPlace: Bool = false

    private weak var sourceView: UIView?

    init(sourceView: UIView) {
        self.sourceView = sourceView
    }

    func transitionInfo() -> ContextControllerReferenceViewInfo? {
        guard let sourceView = self.sourceView else {
            return nil
        }
        return ContextControllerReferenceViewInfo(referenceView: sourceView, contentAreaInScreenSpace: mainWindowScreenBounds)
    }
}
