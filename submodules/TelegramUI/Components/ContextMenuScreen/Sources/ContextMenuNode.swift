import Foundation
import UIKit
import AsyncDisplayKit
import AppBundle
import Display
import ComponentFlow
import GlassBackgroundComponent

// The menu is a glass capsule, as the app's glass context menus are: its items highlight as a pill inside it and are
// divided by short separators in the glass menus' separator colour.
enum ContextMenuGlassStyle {
    // The frame keeps this much above and below the capsule, where the old menu drew its arrow, so the menu stands where
    // it stood.
    static let verticalInset: CGFloat = 9.0
    static let highlightInset: CGFloat = 3.0
    static let separatorInset: CGFloat = 9.0
    
    static func highlightColor(isDark: Bool) -> UIColor {
        return isDark ? UIColor(white: 1.0, alpha: 0.1) : UIColor(white: 0.0, alpha: 0.1)
    }
    
    // `PresentationThemeContextMenu.itemSeparatorColor` of the default dark and day themes.
    static func separatorColor(isDark: Bool) -> UIColor {
        return isDark ? UIColor(rgb: 0xffffff, alpha: 0.15) : UIColor(rgb: 0x3c3c43, alpha: 0.2)
    }
    
    static func updateHighlight(view: UIView, isHighlighted: Bool) {
        if isHighlighted {
            view.layer.removeAnimation(forKey: "opacity")
            view.alpha = 1.0
        } else if view.alpha != 0.0 {
            ComponentTransition.easeInOut(duration: 0.2).setAlpha(view: view, alpha: 0.0)
        }
    }
    
    static func highlightFrame(bounds: CGRect) -> CGRect {
        return bounds.insetBy(dx: highlightInset, dy: highlightInset)
    }
}

private final class ArrowNode: HighlightTrackingButtonNode {
    private let isLeft: Bool
    
    private let highlightView: UIView
    private let iconView: UIImageView
    private let separatorLayer: SimpleLayer
    var action: (() -> Void)?
    
    init(isLeft: Bool, isDark: Bool) {
        self.isLeft = isLeft
        
        self.highlightView = UIView()
        self.highlightView.isUserInteractionEnabled = false
        self.highlightView.backgroundColor = ContextMenuGlassStyle.highlightColor(isDark: isDark)
        self.highlightView.alpha = 0.0
        
        self.iconView = UIImageView()
        self.iconView.image = UIImage(bundleImageName: "Chat/Context Menu/Arrow")!.withRenderingMode(.alwaysTemplate)
        if isLeft {
            self.iconView.transform = CGAffineTransformMakeScale(-1.0, 1.0)
        }
        
        self.separatorLayer = SimpleLayer()
        
        super.init()
        
        self.view.addSubview(self.highlightView)
        self.layer.addSublayer(self.separatorLayer)
        self.view.addSubview(self.iconView)
        
        self.addTarget(self, action: #selector(self.pressed), forControlEvents: .touchUpInside)
        
        self.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            ContextMenuGlassStyle.updateHighlight(view: self.highlightView, isHighlighted: highlighted)
        }
    }
    
    @objc private func pressed() {
        self.action?()
    }
    
    func update(color: UIColor, separatorColor: UIColor, height: CGFloat) -> CGSize {
        let size = CGSize(width: 33.0, height: height)
        
        self.iconView.tintColor = color
        if let icon = self.iconView.image {
            let iconFrame = CGRect(origin: CGPoint(x: floor((size.width - icon.size.width) * 0.5), y: floor((size.height - icon.size.height) * 0.5)), size: icon.size)
            self.iconView.center = CGPoint(x: iconFrame.midX, y: iconFrame.midY)
            self.iconView.bounds = CGRect(origin: CGPoint(), size: iconFrame.size)
        }
        
        let highlightFrame = ContextMenuGlassStyle.highlightFrame(bounds: CGRect(origin: CGPoint(), size: size))
        self.highlightView.frame = highlightFrame
        self.highlightView.layer.cornerRadius = min(highlightFrame.width, highlightFrame.height) * 0.5
        
        let separatorInset = min(ContextMenuGlassStyle.separatorInset, floor(size.height * 0.25))
        self.separatorLayer.backgroundColor = separatorColor.cgColor
        self.separatorLayer.frame = CGRect(origin: CGPoint(x: self.isLeft ? (size.width - UIScreenPixel) : 0.0, y: separatorInset), size: CGSize(width: UIScreenPixel, height: size.height - separatorInset * 2.0))
        
        return size
    }
}

// The glass capsule the actions sit on. `containerNode` is the capsule's frame and clips its content to it.
private final class ContextMenuGlassContainerNode: ASDisplayNode {
    private let isDark: Bool
    private let backgroundContainer: GlassBackgroundContainerView
    private let backgroundView: GlassBackgroundView
    let containerNode: ASDisplayNode
    
    init(isDark: Bool) {
        self.isDark = isDark
        
        self.backgroundContainer = GlassBackgroundContainerView()
        self.backgroundView = GlassBackgroundView()
        self.containerNode = ASDisplayNode()
        self.containerNode.clipsToBounds = true
        
        super.init()
        
        self.view.addSubview(self.backgroundContainer)
        self.backgroundContainer.contentView.addSubview(self.backgroundView)
        self.addSubnode(self.containerNode)
    }
    
    // The capsule clips its items, but they keep taking taps above and below it, to the menu's full height, as the
    // old menu's did.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let capsuleFrame = ContextMenuGlassContainerNode.capsuleFrame(size: self.bounds.size)
        guard self.bounds.contains(point), capsuleFrame.height > 2.0 else {
            return super.hitTest(point, with: event)
        }
        let clampedPoint = CGPoint(x: point.x, y: max(capsuleFrame.minY + 1.0, min(capsuleFrame.maxY - 1.0, point.y)))
        return super.hitTest(clampedPoint, with: event)
    }
    
    static func capsuleFrame(size: CGSize) -> CGRect {
        return CGRect(origin: CGPoint(x: 0.0, y: ContextMenuGlassStyle.verticalInset), size: CGSize(width: size.width, height: max(0.0, size.height - ContextMenuGlassStyle.verticalInset * 2.0)))
    }
    
    func update(size: CGSize, transition: ContainedViewLayoutTransition) {
        let capsuleFrame = ContextMenuGlassContainerNode.capsuleFrame(size: size)
        let cornerRadius = capsuleFrame.height * 0.5
        let componentTransition = ComponentTransition(transition)
        
        componentTransition.setFrame(view: self.backgroundContainer, frame: CGRect(origin: CGPoint(), size: size))
        self.backgroundContainer.update(size: size, isDark: self.isDark, transition: componentTransition)
        componentTransition.setFrame(view: self.backgroundView, frame: capsuleFrame)
        self.backgroundView.update(size: capsuleFrame.size, cornerRadius: cornerRadius, isDark: self.isDark, tintColor: GlassBackgroundView.TintColor(kind: .panel), transition: componentTransition)
        
        transition.updateFrame(node: self.containerNode, frame: capsuleFrame)
        transition.updateCornerRadius(node: self.containerNode, cornerRadius: cornerRadius)
    }
}

final class ContextMenuNode: ASDisplayNode {
    private let isDark: Bool
    
    private let actions: [ContextMenuAction]
    private let dismiss: () -> Void
    private let dismissOnTap: (UIView, CGPoint) -> Bool
    
    private let containerNode: ContextMenuGlassContainerNode
    private let contentNode: ASDisplayNode
    private var separatorNodes: [ASDisplayNode] = []
    private let actionNodes: [ContextMenuActionNode]
    private let pageLeftNode: ArrowNode
    private let pageRightNode: ArrowNode
    
    private var currentPageIndex: Int = 0
    private var pageCount: Int = 0
    
    private var validLayout: ContainerViewLayout?
    
    var sourceRect: CGRect?
    var containerRect: CGRect?
    var arrowOnBottom: Bool = true
    var centerHorizontally: Bool = false
    
    private var dismissedByTouchOutside = false
    private let catchTapsOutside: Bool
    
    private let feedback: HapticFeedback?
    
    init(actions: [ContextMenuAction], dismiss: @escaping () -> Void, dismissOnTap: @escaping (UIView, CGPoint) -> Bool, catchTapsOutside: Bool, hasHapticFeedback: Bool, isDark: Bool = true) {
        self.isDark = isDark
        
        self.actions = actions
        self.dismiss = dismiss
        self.dismissOnTap = dismissOnTap
        self.catchTapsOutside = catchTapsOutside
        
        self.containerNode = ContextMenuGlassContainerNode(isDark: isDark)
        self.contentNode = ASDisplayNode()
        self.contentNode.clipsToBounds = true
        
        self.actionNodes = actions.map { action in
            return ContextMenuActionNode(action: action, isDark: isDark)
        }
        
        self.pageLeftNode = ArrowNode(isLeft: true, isDark: isDark)
        self.pageRightNode = ArrowNode(isLeft: false, isDark: isDark)
        
        if hasHapticFeedback {
            self.feedback = HapticFeedback()
            self.feedback?.prepareImpact(.light)
        } else {
            self.feedback = nil
        }
        
        super.init()
        
        self.containerNode.containerNode.addSubnode(self.contentNode)
        
        self.addSubnode(self.containerNode)
        let dismissNode = {
            dismiss()
        }
        for actionNode in self.actionNodes {
            actionNode.dismiss = dismissNode
            self.contentNode.addSubnode(actionNode)
        }
        
        self.containerNode.containerNode.addSubnode(self.pageLeftNode)
        self.containerNode.containerNode.addSubnode(self.pageRightNode)
        
        let navigatePage: (Bool) -> Void = { [weak self] isLeft in
            guard let self else {
                return
            }
            var index = self.currentPageIndex
            if isLeft {
                index -= 1
            } else {
                index += 1
            }
            index = max(0, min(index, self.pageCount - 1))
            if self.currentPageIndex != index {
                self.currentPageIndex = index
                
                if let validLayout = self.validLayout {
                    self.containerLayoutUpdated(validLayout, transition: .animated(duration: 0.35, curve: .spring))
                }
            }
        }
        
        self.pageLeftNode.action = {
            navigatePage(true)
        }
        self.pageRightNode.action = {
            navigatePage(false)
        }
    }
    
    func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        self.validLayout = layout
        
        struct Page {
            var range: Range<Int>
            var width: CGFloat
            var offsetX: CGFloat
        }
        
        let separatorColor = ContextMenuGlassStyle.separatorColor(isDark: self.isDark)
        
        let actionSizes = self.actionNodes.map { actionNode in
            return actionNode.measure(CGSize(width: layout.size.width, height: 100.0))
        }
        var height: CGFloat = 54.0
        for actionSize in actionSizes {
            height = max(height, actionSize.height)
        }
        // The items are laid out in the capsule, which is the menu's frame less its insets above and below.
        let capsuleHeight = ContextMenuGlassContainerNode.capsuleFrame(size: CGSize(width: 0.0, height: height)).height
        let separatorInset = min(ContextMenuGlassStyle.separatorInset, floor(capsuleHeight * 0.25))
        
        let handleWidth: CGFloat = 33.0
     
        let maxPageWidth = layout.size.width - 20.0 - handleWidth * 2.0
        var absoluteActionOffsetX: CGFloat = 0.0
        
        var pages: [Page] = []
        for i in 0 ..< self.actionNodes.count {
            if i != 0 {
                absoluteActionOffsetX += UIScreenPixel
            }
            let actionSize = actionSizes[i]
            if pages.isEmpty || (pages[pages.count - 1].width + actionSize.width) > maxPageWidth {
                pages.append(Page(range: i ..< (i + 1), width: actionSize.width, offsetX: absoluteActionOffsetX))
            } else {
                pages[pages.count - 1].width += actionSize.width
            }
            // An item keeps the size it was measured at (a node given other bounds measures itself again, in them),
            // centred on the capsule, which clips it; it highlights only the part the capsule shows.
            let actionFrame = CGRect(origin: CGPoint(x: absoluteActionOffsetX, y: floorToScreenPixels((capsuleHeight - actionSize.height) * 0.5)), size: actionSize)
            self.actionNodes[i].visibleHeight = capsuleHeight
            self.actionNodes[i].frame = actionFrame
            absoluteActionOffsetX += actionSize.width
            
            let separatorNode: ASDisplayNode
            if i < self.separatorNodes.count {
                separatorNode = self.separatorNodes[i]
            } else {
                separatorNode = ASDisplayNode()
                separatorNode.isUserInteractionEnabled = false
                self.separatorNodes.append(separatorNode)
                self.contentNode.insertSubnode(separatorNode, at: 0)
            }
            separatorNode.backgroundColor = separatorColor
            separatorNode.frame = CGRect(origin: CGPoint(x: actionFrame.maxX, y: separatorInset), size: CGSize(width: UIScreenPixel, height: capsuleHeight - separatorInset * 2.0))
            separatorNode.isHidden = i == self.actionNodes.count - 1
        }
        
        let pageLeftSize = self.pageLeftNode.update(color: self.isDark ? .white : .black, separatorColor: separatorColor, height: capsuleHeight)
        let pageRightSize = self.pageRightNode.update(color: self.isDark ? .white : .black, separatorColor: separatorColor, height: capsuleHeight)
        
        self.pageCount = pages.count
        
        if !pages.isEmpty {
            var leftInset: CGFloat = 0.0
            if self.currentPageIndex > 0 {
                leftInset = pageLeftSize.width
            }
            var rightInset: CGFloat = 0.0
            if self.currentPageIndex < pages.count - 1 {
                rightInset = pageLeftSize.width
            }
            
            let offsetX = -pages[self.currentPageIndex].offsetX
            
            let contentWidth = leftInset + rightInset + pages[self.currentPageIndex].width
            
            let contentNodeFrame = CGRect(origin: CGPoint(x: leftInset, y: 0.0), size: CGSize(width: pages[self.currentPageIndex].width, height: capsuleHeight))
            transition.updatePosition(node: self.contentNode, position: CGPoint(x: contentNodeFrame.midX, y: contentNodeFrame.midY))
            transition.updateBounds(node: self.contentNode, bounds: CGRect(origin: CGPoint(x: -offsetX, y: 0.0), size: contentNodeFrame.size))
            
            transition.updateFrame(node: self.pageLeftNode, frame: CGRect(origin: CGPoint(x: leftInset - pageLeftSize.width, y: 0.0), size: pageLeftSize))
            transition.updateFrame(node: self.pageRightNode, frame: CGRect(origin: CGPoint(x: contentWidth - rightInset, y: 0.0), size: pageRightSize))
            
            let sourceRect: CGRect = self.sourceRect ?? CGRect(origin: CGPoint(x: layout.size.width / 2.0, y: layout.size.height / 2.0), size: CGSize())
            let containerRect: CGRect = self.containerRect ?? CGRect(origin: CGPoint(), size: layout.size)
            
            let insets = layout.insets(options: [.statusBar, .input])
            
            let verticalOrigin: CGFloat
            var arrowOnBottom = true
            if sourceRect.minY - height > containerRect.minY + insets.top {
                verticalOrigin = sourceRect.minY - height
            } else {
                verticalOrigin = min(containerRect.maxY - insets.bottom - height, sourceRect.maxY)
                arrowOnBottom = false
            }
            self.arrowOnBottom = arrowOnBottom
                    
            // iPhone Duo: clear of a side strip's corner block (the status corner) that reaches into the menu's band.
            // Beside the rest of the strip the menu keeps the screen margins, as the content it points at (the input
            // panel beside a free corner) runs into the strip there. Without a strip both are 0.
            let menuBandInsets = layout.sideInsets(forBandFrom: verticalOrigin, to: verticalOrigin + height)
            let cornerBlockInsetLeft: CGFloat = layout.sideStrip(edge: .left) != nil ? menuBandInsets.left : 0.0
            let cornerBlockInsetRight: CGFloat = layout.sideStrip(edge: .right) != nil ? menuBandInsets.right : 0.0
            let horizontalOrigin: CGFloat = floor(max(8.0 + cornerBlockInsetLeft, min(self.centerHorizontally ? sourceRect.midX - contentWidth / 2.0 : max(sourceRect.minX + 8.0, sourceRect.midX - contentWidth / 2.0), layout.size.width - cornerBlockInsetRight - contentWidth - 8.0)))
            
            let containerFrame = CGRect(origin: CGPoint(x: horizontalOrigin, y: verticalOrigin), size: CGSize(width: contentWidth, height: height))
            transition.updateFrame(node: self.containerNode, frame: containerFrame)
            self.containerNode.update(size: containerFrame.size, transition: transition)
        }
    }
    
    func animateIn(bounce: Bool) {
        if bounce {
            self.containerNode.layer.animateSpring(from: NSNumber(value: Float(0.2)), to: NSNumber(value: Float(1.0)), keyPath: "transform.scale", duration: 0.4)
            let containerPosition = self.containerNode.layer.position
            self.containerNode.layer.animateSpring(from: NSValue(cgPoint: CGPoint(x: containerPosition.x, y: containerPosition.y + (self.arrowOnBottom ? 1.0 : -1.0) * self.containerNode.bounds.size.height / 2.0)), to: NSValue(cgPoint: containerPosition), keyPath: "position", duration: 0.4)
        }
        
        // Not rasterized while it fades, as the old menu was: a rasterized layer draws glass without its material.
        self.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.1)
        
        if let feedback = self.feedback {
            feedback.impact(.light)
        }
    }
    
    func animateOut(bounce: Bool, completion: @escaping () -> Void) {
        self.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
            completion()
        })
    }
    
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if let event = event {
            var eventIsPresses = false
            if #available(iOSApplicationExtension 9.0, iOS 9.0, *) {
                eventIsPresses = event.type == .presses
            }
            if event.type == .touches || eventIsPresses {
                if !self.containerNode.frame.contains(point) {
                    if self.dismissOnTap(self.view, point) {
                        self.dismiss()
                        if self.catchTapsOutside {
                            return self.view
                        } else {
                            return nil
                        }
                    }
                    if !self.dismissedByTouchOutside {
                        self.dismissedByTouchOutside = true
                        self.dismiss()
                    }
                    if self.catchTapsOutside {
                        return self.view
                    }
                    return nil
                }
            }
        }
        return super.hitTest(point, with: event)
    }
}
