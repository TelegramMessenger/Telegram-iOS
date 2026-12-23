import Foundation
import UIKit
import AsyncDisplayKit
import Display
import ComponentFlow
import TelegramPresentationData
import ContextUI
import NewsFeedComponents
import TextSelectionNode

/// The card's geometry for the post's read: the post's height, the card's (the read's viewport) and how far it is
/// scrolled.
typealias NewsPreviewGeometry = (contentHeight: CGFloat, cardHeight: CGFloat, scrollOffset: CGFloat)

/// A long press's preview of an expanded post, or of any sponsored post (the design of 2026-11-27): the post laid out
/// whole (no Show more) on a card of its own, 370 pt wide at 402, as a context menu's controller preview. A post taller
/// than the room left above its menu (`maxHeight`) scrolls in the card, its last lines fading into the card under a
/// gradient of the card's own colour until the end is reached; the card itself, its corners included, stays opaque.
/// Its text can be selected as in a chat's message menu (the content's `textSelection`); nothing else in it acts.
final class NewsPostPreviewController: ViewController {
    private let component: NewsFeedPostComponent
    private let maxHeight: CGFloat

    /// Once laid out, and on every scroll.
    var onScroll: ((NewsPreviewGeometry) -> Void)? {
        didSet {
            if self.isNodeLoaded {
                self.previewNode.onScroll = self.onScroll
            }
        }
    }
    /// A touch in the card (a drag, a hold that selects, a knob's drag) and its scrolling.
    var onUserActivity: (() -> Void)? {
        didSet {
            if self.isNodeLoaded {
                self.previewNode.onUserActivity = self.onUserActivity
            }
        }
    }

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
        let previewNode = NewsPostPreviewNode(component: self.component)
        previewNode.onScroll = self.onScroll
        previewNode.onUserActivity = self.onUserActivity
        self.displayNode = previewNode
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

/// The card's scroll view: touches reach the post's text at once (a hold selects after 0.3 s, as in chats), and a drag
/// that starts on the text scrolls.
private final class NewsPostPreviewScrollView: UIScrollView {
    /// The card's corners: the context menu rounds a controller preview by 30 pt
    /// (`ContextControllerExtractedPresentationNode.ControllerContentNode`).
    private static let cardCornerRadius: CGFloat = 30.0

    override init(frame: CGRect) {
        super.init(frame: frame)
        self.contentInsetAdjustmentBehavior = .never
        self.alwaysBounceVertical = false
        self.showsHorizontalScrollIndicator = false
        self.showsVerticalScrollIndicator = true
        // The indicator keeps to the card's straight edge: at full height its ends ran into the rounded corners.
        self.verticalScrollIndicatorInsets = UIEdgeInsets(top: NewsPostPreviewScrollView.cardCornerRadius, left: 0.0, bottom: NewsPostPreviewScrollView.cardCornerRadius, right: 0.0)
        self.delaysContentTouches = false
        self.canCancelContentTouches = true
        self.scrollsToTop = false
        if #available(iOS 26.0, *) {
            // UIKit's automatic edge effects would blur the card's top and bottom over the post: the card draws its own
            // fade (`NewsHorizontalStripView` likewise).
            self.topEdgeEffect.isHidden = true
            self.bottomEdgeEffect.isHidden = true
            self.leftEdgeEffect.isHidden = true
            self.rightEdgeEffect.isHidden = true
        }
    }

    required init?(coder: NSCoder) {
        preconditionFailure()
    }

    override func touchesShouldCancel(in view: UIView) -> Bool {
        return true
    }
}

private final class NewsPostPreviewNode: ASDisplayNode, UIScrollViewDelegate {
    // The card's own room around the row's layout, measured on the mockups: 6 pt above, 4 below.
    private static let topInset: CGFloat = 6.0
    private static let bottomInset: CGFloat = 4.0
    /// The design of 2026-11-27: the text fades evenly over the card's last 42 pt.
    private static let fadeHeight: CGFloat = 42.0

    private let component: NewsFeedPostComponent
    private let post = ComponentView<Empty>()
    private let scrollView = NewsPostPreviewScrollView()
    /// Over the card's foot while more of the post is below: clear to the card's colour.
    private let fadeLayer = CAGradientLayer()
    private var measured: (width: CGFloat, height: CGFloat)?
    private var currentSize: CGSize?

    var onScroll: ((NewsPreviewGeometry) -> Void)?
    var onUserActivity: (() -> Void)?
    /// The post's recognisers the card turned off (`disableContentRecognizers`), turned back on as the card goes: a
    /// view that the row and the card share (a media player's) must not go back to the row with them off.
    private let disabledRecognizers = NSHashTable<UIGestureRecognizer>.weakObjects()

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
        // Above the scroll view, which is added under it.
        self.fadeLayer.zPosition = 1.0
    }

    override func didLoad() {
        super.didLoad()
        self.scrollView.delegate = self
        self.view.addSubview(self.scrollView)
        self.layer.addSublayer(self.fadeLayer)
        // A tap off the text clears a selection (the selection's own recogniser sees only touches on the text).
        let tapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.tapped(_:)))
        tapRecognizer.cancelsTouchesInView = false
        tapRecognizer.delaysTouchesEnded = false
        self.scrollView.addGestureRecognizer(tapRecognizer)
    }

    override func didExitHierarchy() {
        super.didExitHierarchy()
        for recognizer in self.disabledRecognizers.allObjects {
            recognizer.isEnabled = true
        }
        self.disabledRecognizers.removeAllObjects()
    }

    @objc private func tapped(_ recognizer: UITapGestureRecognizer) {
        guard case .ended = recognizer.state, let postView = self.post.view else {
            return
        }
        if self.textSelectionView(at: recognizer.location(in: self.view), in: postView, event: nil) != nil {
            return
        }
        self.cancelTextSelections(in: postView)
    }

    private func cancelTextSelections(in view: UIView) {
        for subview in view.subviews {
            if let selectionNode = subview.asyncdisplaykit_node as? TextSelectionNode {
                if selectionNode.getSelection() != nil {
                    selectionNode.cancelSelection()
                }
                continue
            }
            self.cancelTextSelections(in: subview)
        }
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
        self.currentSize = size
        if let postView = self.post.view {
            if postView.superview == nil {
                self.scrollView.addSubview(postView)
            }
            postView.frame = CGRect(origin: CGPoint(x: 0.0, y: NewsPostPreviewNode.topInset), size: CGSize(width: size.width, height: contentHeight - NewsPostPreviewNode.topInset - NewsPostPreviewNode.bottomInset))
            self.disableContentRecognizers(in: postView)
        }
        self.scrollView.frame = CGRect(origin: CGPoint(), size: size)
        let scrollContentSize = CGSize(width: size.width, height: max(contentHeight, size.height))
        if self.scrollView.contentSize != scrollContentSize {
            self.scrollView.contentSize = scrollContentSize
        }
        let maxOffset = max(0.0, contentHeight - size.height)
        if self.scrollView.contentOffset.y > maxOffset {
            self.scrollView.contentOffset = CGPoint(x: 0.0, y: maxOffset)
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.fadeLayer.frame = CGRect(x: 0.0, y: size.height - NewsPostPreviewNode.fadeHeight, width: size.width, height: NewsPostPreviewNode.fadeHeight)
        CATransaction.commit()
        self.updateFade()
        self.reportScroll()
    }

    /// The fade shows while 42 pt or more of the post is below the card, and goes over the last 42 pt of the scroll.
    private func updateFade() {
        guard let size = self.currentSize, let measured = self.measured else {
            return
        }
        let remaining = measured.height - (self.scrollView.contentOffset.y + size.height)
        let alpha = max(0.0, min(1.0, remaining / NewsPostPreviewNode.fadeHeight))
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.fadeLayer.isHidden = alpha <= 0.0
        self.fadeLayer.opacity = Float(alpha)
        CATransaction.commit()
    }

    private func reportScroll() {
        guard let size = self.currentSize, let measured = self.measured else {
            return
        }
        self.onScroll?((contentHeight: measured.height, cardHeight: size.height, scrollOffset: self.scrollView.contentOffset.y))
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        self.updateFade()
        self.reportScroll()
        // A drag, its deceleration, or a selection's knob dragged past the card's edge.
        self.onUserActivity?()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        self.onUserActivity?()
    }

    /// Only the text's selection acts in the card: the row's tap, the bubble's taps on links and media and a gallery's
    /// scrolling are off. The selection's own recognizer (made with its view, once the bubble is laid out) stays.
    private func disableContentRecognizers(in view: UIView) {
        if let recognizers = view.gestureRecognizers {
            for recognizer in recognizers where !(recognizer is TextSelectionGestureRecognizer) && recognizer.isEnabled {
                recognizer.isEnabled = false
                self.disabledRecognizers.add(recognizer)
            }
        }
        for subview in view.subviews {
            self.disableContentRecognizers(in: subview)
        }
    }

    /// The text selection's view (the text and its knobs) under `point`, the topmost first.
    private func textSelectionView(at point: CGPoint, in view: UIView, event: UIEvent?) -> UIView? {
        for subview in view.subviews.reversed() where !subview.isHidden && subview.alpha > 0.01 {
            if let selectionView = subview as? TextSelectionNodeView {
                if let result = selectionView.hitTest(self.view.convert(point, to: selectionView), with: event) {
                    return result
                }
                continue
            }
            if let result = self.textSelectionView(at: point, in: subview, event: event) {
                return result
            }
        }
        return nil
    }

    /// The card answers a touch with the text's selection where there is text (a hold selects, a knob drags) and with
    /// its scroll view everywhere else: nothing else in the post is ever the hit view.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard self.bounds.contains(point), let postView = self.post.view, postView.superview != nil else {
            return nil
        }
        if event?.type == .touches {
            self.onUserActivity?()
            // Views made since the last layout (a selection's, a bubble relaid out in place) bring recognizers of their
            // own.
            self.disableContentRecognizers(in: postView)
        }
        if let result = self.textSelectionView(at: point, in: postView, event: event) {
            return result
        }
        return self.scrollView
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
