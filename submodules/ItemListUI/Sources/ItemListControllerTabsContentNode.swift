import Foundation
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ComponentFlow
import ComponentDisplayAdapters
import GlassBackgroundComponent
import HorizontalTabsComponent

/// The tabs under the title of a `.textWithTabs` screen (channel Statistics): the glass capsule of
/// `HorizontalTabsComponent` that `.sectionControl` (`ItemListControllerSegmentedTitleView`), hashtag search's tabs and
/// the profile's media tabs use.
final class ItemListControllerTabsContentNode: NavigationBarContentNode {
    private let tabsBackgroundContainer: GlassBackgroundContainerView
    private let tabsBackgroundView: GlassBackgroundView
    private let tabSelector = ComponentView<Empty>()
    
    var theme: PresentationTheme {
        didSet {
            if self.theme !== oldValue {
                self.update()
            }
        }
    }
    var segments: [String] {
        didSet {
            if self.segments != oldValue {
                self.update()
            }
        }
    }
    
    var index: Int {
        didSet {
            if self.index != oldValue {
                self.update(transition: .animated(duration: 0.35, curve: .spring))
            }
        }
    }
    
    var transitionFraction: CGFloat? {
        didSet {
            if self.transitionFraction != oldValue {
                self.update(transition: self.transitionFraction == nil ? .animated(duration: 0.35, curve: .spring) : .immediate)
            }
        }
    }
        
    var indexUpdated: ((Int) -> Void)?
    
    private var validLayout: (CGSize, CGFloat, CGFloat)?
    
    init(theme: PresentationTheme, segments: [String], selectedIndex: Int) {
        self.theme = theme
        self.segments = segments
        self.index = selectedIndex
        
        self.tabsBackgroundContainer = GlassBackgroundContainerView()
        self.tabsBackgroundView = GlassBackgroundView()
        
        super.init()
        
        self.tabsBackgroundContainer.contentView.addSubview(self.tabsBackgroundView)
        self.view.addSubview(self.tabsBackgroundContainer)
    }
    
    private func update(transition: ContainedViewLayoutTransition = .immediate) {
        guard let (size, leftInset, rightInset) = self.validLayout else {
            return
        }
        let _ = self.updateLayout(size: size, leftInset: leftInset, rightInset: rightInset, transition: transition)
    }
        
    override func updateLayout(size: CGSize, leftInset: CGFloat, rightInset: CGFloat, transition: ContainedViewLayoutTransition) -> CGSize {
        let isFirstTime = self.validLayout == nil
        self.validLayout = (size, leftInset, rightInset)
    
        let mappedItems = zip(0 ..< self.segments.count, self.segments).map { index, segment in
            return HorizontalTabsComponent.Tab(
                id: AnyHashable(index),
                content: .title(HorizontalTabsComponent.Tab.Title(text: segment, entities: [], enableAnimations: false)),
                badge: nil,
                action: { [weak self] in
                    guard let self else {
                        return
                    }
                    self.indexUpdated?(index)
                },
                contextAction: nil,
                deleteAction: nil
            )
        }
        
        let sideInset: CGFloat = 16.0
        let tabSelectorSize = self.tabSelector.update(
            transition: ComponentTransition(transition),
            component: AnyComponent(HorizontalTabsComponent(
                context: nil,
                theme: self.theme,
                tabs: mappedItems,
                selectedTab: AnyHashable(self.index),
                isEditing: false,
                layout: .fit
            )),
            environment: {},
            containerSize: CGSize(width: max(1.0, size.width - leftInset - rightInset - sideInset * 2.0), height: 44.0)
        )
        // Centred on the band between the side insets, the axis the bar centres the title on above: beside iPhone Duo's
        // side strip, which holds the back button, the screen's centre is 42pt off it.
        let tabSelectorFrameOriginX = leftInset + floorToScreenPixels((size.width - leftInset - rightInset - tabSelectorSize.width) / 2.0)
        let tabSelectorFrame = CGRect(origin: CGPoint(x: tabSelectorFrameOriginX, y: floor((size.height - tabSelectorSize.height) / 2.0)), size: tabSelectorSize)
        
        transition.updateFrame(view: self.tabsBackgroundContainer, frame: tabSelectorFrame)
        self.tabsBackgroundContainer.update(size: tabSelectorFrame.size, isDark: self.theme.overallDarkAppearance, transition: ComponentTransition(transition))
        
        transition.updateFrame(view: self.tabsBackgroundView, frame: CGRect(origin: CGPoint(), size: tabSelectorFrame.size))
        self.tabsBackgroundView.update(size: tabSelectorFrame.size, cornerRadius: tabSelectorFrame.height * 0.5, isDark: self.theme.overallDarkAppearance, tintColor: .init(kind: .panel), transition: ComponentTransition(transition))
        
        if let tabSelectorView = self.tabSelector.view as? HorizontalTabsComponent.View {
            if tabSelectorView.superview == nil {
                self.tabsBackgroundView.contentView.addSubview(tabSelectorView)
                tabSelectorView.setOverlayContainerView(overlayContainerView: self.view)
            }
            transition.updateFrame(view: tabSelectorView, frame: CGRect(origin: CGPoint(), size: tabSelectorFrame.size))
            
            // `ItemListControllerNode`'s pan fraction is positive towards the next tab; the tabs take it negated.
            var transitionFraction: CGFloat = 0.0
            if let transitionFractionValue = self.transitionFraction {
                transitionFraction = -transitionFractionValue
            }
            tabSelectorView.updateTabSwitchFraction(fraction: transitionFraction, isDragging: false, transition: ComponentTransition(transition))
        }
        
        if isFirstTime {
            self.requestContainerLayout(.immediate)
        }
        
        return size
    }
    
    override var height: CGFloat {
        return self.nominalHeight
    }
    
    override var clippedHeight: CGFloat {
        return self.nominalHeight
    }
    
    override var nominalHeight: CGFloat {
        return 54.0
    }
    
    override var mode: NavigationBarContentMode {
        return .expansion
    }
}
