import Foundation
import UIKit
import AsyncDisplayKit
import TelegramCore
import Display
import TelegramPresentationData

public protocol InstantPageScrollableItem: AnyObject, InstantPageItem {
    var contentSize: CGSize { get }
    var horizontalInset: CGFloat { get }
    var isRTL: Bool { get }
    
    func textItemAtLocation(_ location: CGPoint) -> (InstantPageTextItem, CGPoint)?
    /// Every text item the item draws, each with the offset of its frame in the item's content where it is drawn.
    func textItemsWithOffsets() -> [(InstantPageTextItem, CGPoint)]
}

/// Where a scrollable block starts scrolled: at its leading edge, the far end for right-to-left content. Also what a
/// host assumes for a block whose node is not loaded.
public func instantPageScrollableInitialContentOffset(_ item: InstantPageScrollableItem) -> CGPoint {
    if item.isRTL {
        return CGPoint(x: item.contentSize.width + item.horizontalInset * 2.0 - item.frame.width, y: 0.0)
    }
    return CGPoint()
}

private final class InstantPageScrollableContentNodeParameters: NSObject {
    let item: InstantPageScrollableItem
    
    init(item: InstantPageScrollableItem) {
        self.item = item
        super.init()
    }
}

public final class InstantPageScrollableContentNode: ASDisplayNode {
    public let item: InstantPageScrollableItem
    
    init(item: InstantPageScrollableItem, additionalNodes: [InstantPageNode]) {
        self.item = item
        super.init()
        
        self.isOpaque = false
        self.isUserInteractionEnabled = false
        
        for case let node as ASDisplayNode in additionalNodes {
            self.addSubnode(node)
        }
    }
    
    public override func drawParameters(forAsyncLayer layer: _ASDisplayLayer) -> NSObjectProtocol? {
        return InstantPageScrollableContentNodeParameters(item: self.item)
    }
    
    @objc override public class func draw(_ bounds: CGRect, withParameters parameters: Any?, isCancelled: () -> Bool, isRasterizing: Bool) {
        let context = UIGraphicsGetCurrentContext()!
        
        if let parameters = parameters as? InstantPageScrollableContentNodeParameters {
            parameters.item.drawInTile(context: context)
        }
    }
}

public final class InstantPageScrollableNode: ASScrollNode, InstantPageNode, UIScrollViewDelegate {
    public let item: InstantPageScrollableItem
    let contentNode: InstantPageScrollableContentNode
    
    public var contentOffset: CGPoint {
        return self.view.contentOffset
    }
    
    /// Called whenever the content scrolls horizontally.
    public var contentOffsetUpdated: (() -> Void)?
    
    init(item: InstantPageScrollableItem, additionalNodes: [InstantPageNode]) {
        self.item = item
        self.contentNode = InstantPageScrollableContentNode(item: item, additionalNodes: additionalNodes)
        super.init()
        
        self.isOpaque = false
        self.contentNode.frame = CGRect(origin: CGPoint(x: item.horizontalInset, y: 0.0), size: item.contentSize)
        self.view.contentSize = CGSize(width: item.contentSize.width + item.horizontalInset * 2.0, height: item.contentSize.height)
        self.view.contentOffset = instantPageScrollableInitialContentOffset(item)
        self.view.alwaysBounceVertical = false
        self.view.showsHorizontalScrollIndicator = false
        self.view.showsVerticalScrollIndicator = false
        if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
            self.view.contentInsetAdjustmentBehavior = .never
        }
        instantPageHideAutomaticEdgeEffects(self.view)
        self.addSubnode(self.contentNode)
        self.view.delegate = self
        
        self.view.interactiveTransitionGestureRecognizerTest = { [weak self] point -> Bool in
            if let strongSelf = self {
                if strongSelf.view.contentOffset.x < 1.0 {
                    return false
                } else {
                    return point.x - strongSelf.view.contentOffset.x > 30.0
                }
            } else {
                return false
            }
        }
    }
    
    public func scrollViewDidScroll(_ scrollView: UIScrollView) {
        self.contentOffsetUpdated?()
    }
    
    /// Scrolls horizontally so that `rect`, in this node's bounds coordinates, is visible with the item's inset around it.
    public func scrollRectToVisible(_ rect: CGRect, animated: Bool) {
        self.view.scrollRectToVisible(rect.insetBy(dx: -self.item.horizontalInset, dy: 0.0), animated: animated)
    }
    
    public func updateIsVisible(_ isVisible: Bool) {
    }
    
    public func updateLayout(size: CGSize, transition: ContainedViewLayoutTransition) {
    }
    
    public func transitionNode(media: InstantPageMedia) -> (ASDisplayNode, CGRect, () -> (UIView?, UIView?))? {
        return nil
    }
    
    public func updateHiddenMedia(media: InstantPageMedia?) {
    }
    
    public func update(strings: PresentationStrings, theme: InstantPageTheme) {
    }
}
