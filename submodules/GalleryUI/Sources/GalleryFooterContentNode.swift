import Foundation
import UIKit
import AsyncDisplayKit
import Display
import SwiftSignalKit
import TelegramCore
import ComponentFlow
import ComponentDisplayAdapters

public final class GalleryControllerInteraction {
    public let presentController: (ViewController, ViewControllerPresentationArguments?) -> Void
    public let pushController: (ViewController) -> Void
    public let dismissController: () -> Void
    public let replaceRootController: (ViewController, Promise<Bool>?) -> Void
    public let editMedia: (EngineMessage.Id) -> Void
    public let controller: () -> ViewController?
    public let currentItemNode: () -> GalleryItemNode?
    
    public init(presentController: @escaping (ViewController, ViewControllerPresentationArguments?) -> Void, pushController: @escaping (ViewController) -> Void, dismissController: @escaping () -> Void, replaceRootController: @escaping (ViewController, Promise<Bool>?) -> Void, editMedia: @escaping (EngineMessage.Id) -> Void, controller: @escaping () -> ViewController?, currentItemNode: @escaping () -> GalleryItemNode?) {
        self.presentController = presentController
        self.pushController = pushController
        self.dismissController = dismissController
        self.replaceRootController = replaceRootController
        self.editMedia = editMedia
        self.controller = controller
        self.currentItemNode = currentItemNode
    }
}

open class GalleryFooterContentNode: ASDisplayNode {
    public struct LayoutInfo {
        let height: CGFloat
        let needsShadow: Bool
        
        public init(height: CGFloat, needsShadow: Bool) {
            self.height = height
            self.needsShadow = needsShadow
        }
    }
    
    public var requestLayout: ((ContainedViewLayoutTransition) -> Void)?
    public var controllerInteraction: GalleryControllerInteraction?
    /// The screen's side safe insets. `updateLayout`'s `leftInset`/`rightInset` are the bottom edge's
    /// (`bottomEdgeSideInsets()`), which leave out iPhone Duo's side strip; content that can rise to the strip's corner
    /// block (an expanded caption) keeps to these. nil: use `leftInset`/`rightInset`.
    public var screenSideInsets: (left: CGFloat, right: CGFloat)?
    
    /// How far below its place at the screen's bottom the footer is (hidden controls slide it down).
    var verticalOffset: CGFloat = 0.0
    
    var visibilityAlpha: CGFloat = 1.0
    open func setVisibilityAlpha(_ alpha: CGFloat, animated: Bool) {
        self.visibilityAlpha = alpha
        self.alpha = alpha
    }
    
    open func updateLayout(size: CGSize, metrics: LayoutMetrics, leftInset: CGFloat, rightInset: CGFloat, bottomInset: CGFloat, contentInset: CGFloat, transition: ContainedViewLayoutTransition) -> LayoutInfo {
        return LayoutInfo(height: 0.0, needsShadow: false)
    }
    
    open func animateIn(transition: ContainedViewLayoutTransition) {
        self.alpha = 0.0
        ComponentTransition(transition).setAlpha(view: self.view, alpha: 1.0)
    }
    
    open func animateIn(fromHeight: CGFloat, previousContentNode: GalleryFooterContentNode, transition: ContainedViewLayoutTransition) {
    }
    
    open func animateOut(transition: ContainedViewLayoutTransition) {
        ComponentTransition(transition).setAlpha(view: self.view, alpha: 0.0)
    }
    
    open func animateOut(toHeight: CGFloat, nextContentNode: GalleryFooterContentNode, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void) {
        completion()
    }
}

open class GalleryOverlayContentNode: ASDisplayNode {
    var visibilityAlpha: CGFloat = 1.0
    open func setVisibilityAlpha(_ alpha: CGFloat) {
        self.visibilityAlpha = alpha
    }
    
    open func updateLayout(size: CGSize, metrics: LayoutMetrics, insets: UIEdgeInsets, isHidden: Bool, transition: ContainedViewLayoutTransition) {
    }

    open func animateIn(previousContentNode: GalleryOverlayContentNode?, transition: ContainedViewLayoutTransition) {
    }
    
    open func animateOut(nextContentNode: GalleryOverlayContentNode?, transition: ContainedViewLayoutTransition, completion: @escaping () -> Void) {
        completion()
    }
}
