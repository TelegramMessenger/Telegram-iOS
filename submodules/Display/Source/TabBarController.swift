import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit

public enum TabBarItemSwipeDirection {
    case left
    case right
}

public protocol TabBarController: ViewController {
    var currentController: ViewController? { get }
    var controllers: [ViewController] { get }
    var selectedIndex: Int { get set }
    
    func setControllers(_ controllers: [ViewController], selectedIndex: Int?)
    
    func updateBackgroundAlpha(_ alpha: CGFloat, transition: ContainedViewLayoutTransition)
    
    func frameForControllerTab(controller: ViewController) -> CGRect?
    func isPointInsideContentArea(point: CGPoint) -> Bool
    /// The vertical tab bar's frame in a side strip (iPhone Duo) for `layout`, whether or not the bar
    /// is hidden; nil for the horizontal bar.
    func verticalTabBarFrame(for layout: ContainerViewLayout) -> CGRect?
    /// Whether a horizontal swipe on a tab may switch tabs in the current layout: a compact layout with the horizontal
    /// bar shown and more than one tab. A tab that leaves swipes to the tab bar (a folder pager's outward swipe at its
    /// first or last folder) does so only then: otherwise nothing would take them.
    var takesSwipesBetweenTabs: Bool { get }
    
    func updateIsTabBarEnabled(_ value: Bool, transition: ContainedViewLayoutTransition)
    func updateIsTabBarHidden(_ value: Bool, transition: ContainedViewLayoutTransition)
    func updateLayout(transition: ContainedViewLayoutTransition)
    
    func updateControllerLayout(controller: ViewController)
}
