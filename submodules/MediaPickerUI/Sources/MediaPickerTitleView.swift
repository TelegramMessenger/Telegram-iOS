import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import SegmentedControlNode
import ContextUI

final class MediaPickerTitleView: UIView {
    let contextSourceNode: ContextReferenceContentNode
    private let buttonNode: HighlightTrackingButtonNode
    private let titleNode: ImmediateTextNode
    private let subtitleNode: ImmediateTextNode
    private let arrowNode: ASImageNode
    private let segmentedControlNode: SegmentedControlNode
    
    private let glass: Bool
    
    public var theme: PresentationTheme {
        didSet {
            self.titleNode.attributedText = NSAttributedString(string: self.title, font: Font.with(size: 17.0, design: .regular, weight: .semibold, traits: [.monospacedNumbers]), textColor: self.isDark ? .white : self.theme.rootController.navigationBar.primaryTextColor)
            self.subtitleNode.attributedText = NSAttributedString(string: self.subtitle, font: Font.regular(12.0), textColor: self.isDark ? .white.withAlphaComponent(0.5) : self.theme.rootController.navigationBar.secondaryTextColor)
            self.segmentedControlNode.updateTheme(SegmentedControlTheme(theme: self.theme))
            if self.glass {
                self.arrowNode.image = generateTintedImage(image: UIImage(bundleImageName: "Navigation/TitleExpand"), color: self.isDark ? UIColor.white.withAlphaComponent(0.5) : self.theme.rootController.navigationBar.primaryTextColor.withAlphaComponent(0.4))
            }
            self.setNeedsLayout()
        }
    }
    
    public var isDark: Bool = false {
        didSet {
            if self.isDark != oldValue {
                self.titleNode.attributedText = NSAttributedString(string: self.title, font: Font.with(size: 17.0, design: .regular, weight: .semibold, traits: [.monospacedNumbers]), textColor: self.isDark ? .white : self.theme.rootController.navigationBar.primaryTextColor)
                self.subtitleNode.attributedText = NSAttributedString(string: self.subtitle, font: Font.regular(12.0), textColor: self.isDark ? .white.withAlphaComponent(0.5) : self.theme.rootController.navigationBar.secondaryTextColor)
                if self.glass {
                    self.arrowNode.image = generateTintedImage(image: UIImage(bundleImageName: "Navigation/TitleExpand"), color: self.isDark ? UIColor.white.withAlphaComponent(0.5) : self.theme.rootController.navigationBar.primaryTextColor.withAlphaComponent(0.4))
                }
                self.setNeedsLayout()
            }
        }
    }
    
    public var title: String = "" {
        didSet {
            if self.title != oldValue {
                self.titleNode.attributedText = NSAttributedString(string: self.title, font: Font.with(size: 17.0, design: .regular, weight: .semibold, traits: [.monospacedNumbers]), textColor: self.isDark ? .white : self.theme.rootController.navigationBar.primaryTextColor)
                self.updateAccessibility()
                self.setNeedsLayout()
            }
        }
    }
    
    public var subtitle: String = "" {
        didSet {
            if self.subtitle != oldValue {
                self.subtitleNode.attributedText = NSAttributedString(string: self.subtitle, font: Font.regular(12.0), textColor: self.isDark ? .white.withAlphaComponent(0.5) : self.theme.rootController.navigationBar.secondaryTextColor)
                self.updateAccessibility()
                self.setNeedsLayout()
            }
        }
    }
    
    public var isEnabled: Bool = false {
        didSet {
            self.buttonNode.isUserInteractionEnabled = self.isEnabled
            self.arrowNode.isHidden = !self.isEnabled
            self.updateAccessibility()
            
            self.setNeedsLayout()
        }
    }
    
    // VoiceOver: the button over the title reads it (the album, "Recents"), a heading, and a button while it opens the
    // album menu; it covers the title and subtitle, so they are not read again. Hidden while the segments show.
    private func updateAccessibility() {
        self.buttonNode.isAccessibilityElement = self.segmentsHidden
        self.buttonNode.accessibilityLabel = self.title
        self.buttonNode.accessibilityValue = self.subtitle.isEmpty ? nil : self.subtitle
        self.buttonNode.accessibilityTraits = self.isEnabled ? [.button, .header] : .header
    }
    
    public func updateIsDark(isDark: Bool, animated: Bool) {
        if animated {
            if self.isDark != isDark {
                if let snapshotView = self.titleNode.view.snapshotContentTree() {
                    snapshotView.frame = self.titleNode.frame
                    self.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.5, removeOnCompletion: false, completion: { _ in
                        snapshotView.removeFromSuperview()
                    })
                    self.titleNode.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.5)
                }
                if let snapshotView = self.subtitleNode.view.snapshotContentTree() {
                    snapshotView.frame = self.subtitleNode.frame
                    self.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.5, removeOnCompletion: false, completion: { _ in
                        snapshotView.removeFromSuperview()
                    })
                    self.subtitleNode.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.5)
                }
                if let snapshotView = self.arrowNode.view.snapshotContentTree() {
                    snapshotView.frame = self.arrowNode.frame
                    self.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.5, removeOnCompletion: false, completion: { _ in
                        snapshotView.removeFromSuperview()
                    })
                    self.arrowNode.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.5)
                }
            }
        }
        self.isDark = isDark
    }
    
    public func updateTitle(title: String, subtitle: String = "", isEnabled: Bool, animated: Bool) {
        if animated {
            if self.title != title {
                if let snapshotView = self.titleNode.view.snapshotContentTree() {
                    snapshotView.frame = self.titleNode.frame
                    self.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        snapshotView.removeFromSuperview()
                    })
                    self.titleNode.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
            if self.subtitle != subtitle {
                if let snapshotView = self.subtitleNode.view.snapshotContentTree() {
                    snapshotView.frame = self.subtitleNode.frame
                    self.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        snapshotView.removeFromSuperview()
                    })
                    self.subtitleNode.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
            if self.isEnabled != isEnabled {
                if let snapshotView = self.arrowNode.view.snapshotContentTree() {
                    snapshotView.frame = self.arrowNode.frame
                    self.addSubview(snapshotView)
                    
                    snapshotView.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { _ in
                        snapshotView.removeFromSuperview()
                    })
                    self.arrowNode.view.layer.animateAlpha(from: 0.0, to: 1.0, duration: 0.2)
                }
            }
        }
        self.title = title
        self.subtitle = subtitle
        self.isEnabled = isEnabled
    }
    
    public var isHighlighted: Bool = false {
        didSet {
            self.alpha = self.isHighlighted ? 0.5 : 1.0
        }
    }
    
    public var segmentsHidden = true {
        didSet {
            if self.segmentsHidden != oldValue {
                let transition = ContainedViewLayoutTransition.animated(duration: 0.2, curve: .easeInOut)
                transition.updateAlpha(node: self.titleNode, alpha: self.segmentsHidden ? 1.0 : 0.0)
                transition.updateAlpha(node: self.subtitleNode, alpha: self.segmentsHidden ? 1.0 : 0.0)
                transition.updateAlpha(node: self.arrowNode, alpha: self.segmentsHidden ? 1.0 : 0.0)
                transition.updateAlpha(node: self.segmentedControlNode, alpha: self.segmentsHidden ? 0.0 : 1.0)
                self.segmentedControlNode.isUserInteractionEnabled = !self.segmentsHidden
                self.buttonNode.isUserInteractionEnabled = self.isEnabled && self.segmentsHidden
                self.updateAccessibility()
            }
        }
    }
    
    public var segments: [String] {
        didSet {
            if self.segments != oldValue {
                self.segmentedControlNode.items = self.segments.map { SegmentedControlItem(title: $0) }
                self.setNeedsLayout()
            }
        }
    }
    
    public var index: Int {
        get {
            return self.segmentedControlNode.selectedIndex
        }
        set {
            self.segmentedControlNode.selectedIndex = newValue
        }
    }
    
    public var indexUpdated: ((Int) -> Void)?
    public var action: () -> Void = {}
    
    public init(theme: PresentationTheme, glass: Bool, segments: [String], selectedIndex: Int) {
        self.theme = theme
        self.glass = glass
        self.segments = segments
        
        self.contextSourceNode = ContextReferenceContentNode()
        self.buttonNode = HighlightTrackingButtonNode()
        
        self.titleNode = ImmediateTextNode()
        self.titleNode.displaysAsynchronously = false
        
        self.subtitleNode = ImmediateTextNode()
        self.subtitleNode.displaysAsynchronously = false
        
        self.arrowNode = ASImageNode()
        self.arrowNode.displaysAsynchronously = false
        if glass {
            self.arrowNode.image = generateTintedImage(image: UIImage(bundleImageName: "Navigation/TitleExpand"), color: theme.rootController.navigationBar.primaryTextColor.withAlphaComponent(0.4))
        } else {
            self.arrowNode.image = generateTintedImage(image: UIImage(bundleImageName: "Media Editor/DownArrow"), color: theme.rootController.navigationBar.secondaryTextColor)
        }
        self.arrowNode.isHidden = true
        
        self.segmentedControlNode = SegmentedControlNode(theme: SegmentedControlTheme(theme: theme), items: segments.map { SegmentedControlItem(title: $0) }, selectedIndex: selectedIndex)
        self.segmentedControlNode.alpha = 0.0
        self.segmentedControlNode.isUserInteractionEnabled = false
        
        super.init(frame: CGRect())
        
        self.segmentedControlNode.selectedIndexChanged = { [weak self] index in
            self?.indexUpdated?(index)
        }
        
        self.buttonNode.highligthedChanged = { [weak self] highlighted in
            guard let self else {
                return
            }
            if highlighted {
                self.arrowNode.alpha = 0.5
                self.titleNode.alpha = 0.5
            } else {
                self.arrowNode.alpha = 1.0
                self.titleNode.alpha = 1.0
            }
        }
        
        self.addSubnode(self.contextSourceNode)
        self.addSubnode(self.titleNode)
        self.addSubnode(self.subtitleNode)
        self.addSubnode(self.arrowNode)
        self.addSubnode(self.buttonNode)
        self.addSubnode(self.segmentedControlNode)
        
        self.buttonNode.addTarget(self, action: #selector(self.buttonPressed), forControlEvents: .touchUpInside)
        
        self.updateAccessibility()
    }
    
    required public init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override public func layoutSubviews() {
        super.layoutSubviews()
        
        let size = self.bounds.size
        self.contextSourceNode.frame = self.bounds.insetBy(dx: 0.0, dy: 14.0)
        
        let controlSize = self.segmentedControlNode.updateLayout(.stretchToFill(width: min(300.0, size.width - 36.0)), transition: .immediate)
        self.segmentedControlNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - controlSize.width) / 2.0), y: floorToScreenPixels((size.height - controlSize.height) / 2.0)), size: controlSize)
        
        let titleSize = self.titleNode.updateLayout(CGSize(width: 210.0, height: 44.0))
        let subtitleSize = self.subtitleNode.updateLayout(CGSize(width: 210.0, height: 44.0))
        
        var totalHeight: CGFloat = titleSize.height
        if subtitleSize.height > 0.0 {
            totalHeight += subtitleSize.height
        }
        
        let verticalOffset: CGFloat = self.glass ? -1.0 : 0.0
        let arrowOffset: CGFloat = self.glass ? 1.0 : 5.0
        
        var totalWidth = titleSize.width
        if let arrowSize = self.arrowNode.image?.size, !self.arrowNode.isHidden {
            totalWidth += arrowOffset + arrowSize.width
        }
        
        self.titleNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - totalWidth) / 2.0), y: floorToScreenPixels((size.height - totalHeight) / 2.0) + verticalOffset), size: titleSize)
        self.subtitleNode.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((size.width - subtitleSize.width) / 2.0), y: floorToScreenPixels((size.height - totalHeight) / 2.0) + subtitleSize.height + 7.0 + verticalOffset), size: subtitleSize)
        
        if let arrowSize = self.arrowNode.image?.size {
            self.arrowNode.frame = CGRect(origin: CGPoint(x: self.titleNode.frame.maxX + arrowOffset, y: floorToScreenPixels((size.height - totalHeight) / 2.0) + titleSize.height / 2.0 - arrowSize.height / 2.0 + 1.0 - UIScreenPixel + verticalOffset), size: arrowSize)
        }
        self.buttonNode.frame = CGRect(origin: .zero, size: size)
    }
    
    @objc private func buttonPressed() {
        self.action()
    }
}
