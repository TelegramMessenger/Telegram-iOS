import UIKit

public struct ContainerViewLayoutInsetOptions: OptionSet {
    public let rawValue: Int
    
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }
    
    public init() {
        self.rawValue = 0
    }
    
    public static let statusBar = ContainerViewLayoutInsetOptions(rawValue: 1 << 0)
    public static let input = ContainerViewLayoutInsetOptions(rawValue: 1 << 1)
}

public enum ContainerViewLayoutSizeClass {
    case compact
    case regular
}

public struct LayoutMetrics: Equatable {
    public let widthClass: ContainerViewLayoutSizeClass
    public let heightClass: ContainerViewLayoutSizeClass
    public let orientation: UIInterfaceOrientation?
    /// The size of the window the layout is hosted in, as the system currently sizes it. Nil for a
    /// layout that is not derived from a window (previews, offscreen rendering, embedded content).
    public let windowSize: CGSize?
    
    public init(widthClass: ContainerViewLayoutSizeClass, heightClass: ContainerViewLayoutSizeClass, orientation: UIInterfaceOrientation?, windowSize: CGSize? = nil) {
        self.widthClass = widthClass
        self.heightClass = heightClass
        self.orientation = orientation
        self.windowSize = windowSize
    }
    
    public init() {
        self.widthClass = .compact
        self.heightClass = .compact
        self.orientation = nil
        self.windowSize = nil
    }
}

public extension LayoutMetrics {
    var isTablet: Bool {
        if case .regular = self.widthClass {
            return true
        } else {
            return false
        }
    }
}

public enum LayoutOrientation {
    case portrait
    case landscape
}

public struct ContainerViewLayout: Equatable {
    public var size: CGSize
    public var metrics: LayoutMetrics
    public var deviceMetrics: DeviceMetrics
    public var intrinsicInsets: UIEdgeInsets
    public var safeInsets: UIEdgeInsets
    /// The block reserved in each corner (iPhone Duo's status corner), in this layout's coordinates.
    /// Additional to `safeInsets`, which are unchanged and may already cover a block along a full
    /// edge: do not add the two. `.none` on every device without such blocks.
    public var reservedCorners: ContainerViewLayoutCorners
    /// The fold while the system reports it active, including its margins, in this layout's
    /// coordinates. Nil when there is none, it is inactive, or it does not cross this layout.
    public var division: CGRect?
    public var additionalInsets: UIEdgeInsets
    public var statusBarHeight: CGFloat?
    public var inputHeight: CGFloat?
    public var inputHeightIsInteractivellyChanging: Bool
    public var inVoiceOver: Bool
    /// The layout is the content of a form sheet: a modal card that `NavigationModalContainer` centers
    /// over a regular-width window. Set by the container that makes that presentation decision, never
    /// inferred from geometry, and carried into every layout derived from it.
    public var presentedInFormSheet: Bool
    /// The layout is a split view's detail pane, and the master pane beside it shows a horizontal tab bar along its
    /// bottom edge (`ViewController.showsBottomTabBar`), which the detail's bottom controls may line up with (iPad). Set
    /// by `NavigationSplitContainer`; false everywhere else, including a layout built anew with the initializer's default.
    public var isBesideBottomTabBar: Bool
    
    public init(size: CGSize, metrics: LayoutMetrics, deviceMetrics: DeviceMetrics, intrinsicInsets: UIEdgeInsets, safeInsets: UIEdgeInsets, reservedCorners: ContainerViewLayoutCorners, division: CGRect?, additionalInsets: UIEdgeInsets, statusBarHeight: CGFloat?, inputHeight: CGFloat?, inputHeightIsInteractivellyChanging: Bool, inVoiceOver: Bool, presentedInFormSheet: Bool, isBesideBottomTabBar: Bool = false) {
        self.size = size
        self.metrics = metrics
        self.deviceMetrics = deviceMetrics
        self.intrinsicInsets = intrinsicInsets
        self.safeInsets = safeInsets
        self.reservedCorners = reservedCorners
        self.division = division
        self.additionalInsets = additionalInsets
        self.statusBarHeight = statusBarHeight
        self.inputHeight = inputHeight
        self.inputHeightIsInteractivellyChanging = inputHeightIsInteractivellyChanging
        self.inVoiceOver = inVoiceOver
        self.presentedInFormSheet = presentedInFormSheet
        self.isBesideBottomTabBar = isBesideBottomTabBar
    }
    
    public func addedInsets(insets: UIEdgeInsets) -> ContainerViewLayout {
        return ContainerViewLayout(size: self.size, metrics: self.metrics, deviceMetrics: self.deviceMetrics, intrinsicInsets: UIEdgeInsets(top: self.intrinsicInsets.top + insets.top, left: self.intrinsicInsets.left + insets.left, bottom: self.intrinsicInsets.bottom + insets.bottom, right: self.intrinsicInsets.right + insets.right), safeInsets: self.safeInsets, reservedCorners: self.reservedCorners, division: self.division, additionalInsets: self.additionalInsets, statusBarHeight: self.statusBarHeight, inputHeight: self.inputHeight, inputHeightIsInteractivellyChanging: self.inputHeightIsInteractivellyChanging, inVoiceOver: self.inVoiceOver, presentedInFormSheet: self.presentedInFormSheet, isBesideBottomTabBar: self.isBesideBottomTabBar)
    }
    
    public func withUpdatedSize(_ size: CGSize) -> ContainerViewLayout {
        return ContainerViewLayout(size: size, metrics: self.metrics, deviceMetrics: self.deviceMetrics, intrinsicInsets: self.intrinsicInsets, safeInsets: self.safeInsets, reservedCorners: self.reservedCorners, division: self.division, additionalInsets: self.additionalInsets, statusBarHeight: self.statusBarHeight, inputHeight: self.inputHeight, inputHeightIsInteractivellyChanging: self.inputHeightIsInteractivellyChanging, inVoiceOver: self.inVoiceOver, presentedInFormSheet: self.presentedInFormSheet, isBesideBottomTabBar: self.isBesideBottomTabBar)
    }
    
    public func withUpdatedIntrinsicInsets(_ intrinsicInsets: UIEdgeInsets) -> ContainerViewLayout {
        return ContainerViewLayout(size: self.size, metrics: self.metrics, deviceMetrics: self.deviceMetrics, intrinsicInsets: intrinsicInsets, safeInsets: self.safeInsets, reservedCorners: self.reservedCorners, division: self.division, additionalInsets: self.additionalInsets, statusBarHeight: self.statusBarHeight, inputHeight: self.inputHeight, inputHeightIsInteractivellyChanging: self.inputHeightIsInteractivellyChanging, inVoiceOver: self.inVoiceOver, presentedInFormSheet: self.presentedInFormSheet, isBesideBottomTabBar: self.isBesideBottomTabBar)
    }
    
    public func withUpdatedSafeInsets(_ safeInsets: UIEdgeInsets) -> ContainerViewLayout {
        return ContainerViewLayout(size: self.size, metrics: self.metrics, deviceMetrics: self.deviceMetrics, intrinsicInsets: self.intrinsicInsets, safeInsets: safeInsets, reservedCorners: self.reservedCorners, division: self.division, additionalInsets: self.additionalInsets, statusBarHeight: self.statusBarHeight, inputHeight: self.inputHeight, inputHeightIsInteractivellyChanging: self.inputHeightIsInteractivellyChanging, inVoiceOver: self.inVoiceOver, presentedInFormSheet: self.presentedInFormSheet, isBesideBottomTabBar: self.isBesideBottomTabBar)
    }
    
    public func withUpdatedAdditionalInsets(_ additionalInsets: UIEdgeInsets) -> ContainerViewLayout {
        return ContainerViewLayout(size: self.size, metrics: self.metrics, deviceMetrics: self.deviceMetrics, intrinsicInsets: self.intrinsicInsets, safeInsets: self.safeInsets, reservedCorners: self.reservedCorners, division: self.division, additionalInsets: additionalInsets, statusBarHeight: self.statusBarHeight, inputHeight: self.inputHeight, inputHeightIsInteractivellyChanging: self.inputHeightIsInteractivellyChanging, inVoiceOver: self.inVoiceOver, presentedInFormSheet: self.presentedInFormSheet, isBesideBottomTabBar: self.isBesideBottomTabBar)
    }
    
    public func withUpdatedInputHeight(_ inputHeight: CGFloat?) -> ContainerViewLayout {
        return ContainerViewLayout(size: self.size, metrics: self.metrics, deviceMetrics: self.deviceMetrics, intrinsicInsets: self.intrinsicInsets, safeInsets: self.safeInsets, reservedCorners: self.reservedCorners, division: self.division, additionalInsets: self.additionalInsets, statusBarHeight: self.statusBarHeight, inputHeight: inputHeight, inputHeightIsInteractivellyChanging: self.inputHeightIsInteractivellyChanging, inVoiceOver: self.inVoiceOver, presentedInFormSheet: self.presentedInFormSheet, isBesideBottomTabBar: self.isBesideBottomTabBar)
    }
    
    public func withUpdatedMetrics(_ metrics: LayoutMetrics) -> ContainerViewLayout {
        return ContainerViewLayout(size: self.size, metrics: metrics, deviceMetrics: self.deviceMetrics, intrinsicInsets: self.intrinsicInsets, safeInsets: self.safeInsets, reservedCorners: self.reservedCorners, division: self.division, additionalInsets: self.additionalInsets, statusBarHeight: self.statusBarHeight, inputHeight: self.inputHeight, inputHeightIsInteractivellyChanging: self.inputHeightIsInteractivellyChanging, inVoiceOver: self.inVoiceOver, presentedInFormSheet: self.presentedInFormSheet, isBesideBottomTabBar: self.isBesideBottomTabBar)
    }
}

public extension ContainerViewLayout {
    func insets(options: ContainerViewLayoutInsetOptions) -> UIEdgeInsets {
        var insets = self.intrinsicInsets
        if let statusBarHeight = self.statusBarHeight, options.contains(.statusBar) {
            insets.top = max(statusBarHeight, insets.top)
        }
        if let inputHeight = self.inputHeight, options.contains(.input) {
            insets.bottom = max(inputHeight, insets.bottom)
        }
        return insets
    }
    
    var isNonExclusive: Bool {
        if case .tablet = self.deviceMetrics.type {
            if case .compact = self.metrics.widthClass {
                return true
            }
            if case .compact = self.metrics.heightClass {
                return true
            }
        }
        return false
    }
    
    var orientation: LayoutOrientation {
        return self.size.width > self.size.height ? .landscape : .portrait
    }
    
    var standardKeyboardHeight: CGFloat {
        return self.deviceMetrics.keyboardHeight(inLandscape: self.orientation == .landscape)
    }
    
    var standardInputHeight: CGFloat {
        return self.deviceMetrics.standardInputHeight(inLandscape: self.orientation == .landscape)
    }
    
    static func concentricInsets(bottomInset: CGFloat, innerDiameter: CGFloat, sideInset: CGFloat) -> UIEdgeInsets {
        let mappedBottomInset: CGFloat = max(bottomInset, sideInset)
        return UIEdgeInsets(top: 0.0, left: sideInset, bottom: mappedBottomInset, right: sideInset)
    }
}

#if targetEnvironment(macCatalyst)
func catalystUsesInlineTitlebar(_ scene: UIWindowScene?) -> Bool {
    guard #available(macCatalyst 17.0, *), let scene, scene.session.role == .windowApplication, let titlebar = scene.titlebar else {
        return false
    }
    return titlebar.titleVisibility == .hidden && titlebar.toolbar == nil
}

private func catalystLeadingInset(bounds: CGRect, rowTop: CGFloat, controls: CGRect) -> CGFloat {
    let row = CGRect(x: bounds.minX, y: bounds.minY + rowTop, width: bounds.width, height: 44.0)
    guard row.intersects(controls) else {
        return 0.0
    }
    return min(bounds.width, max(0.0, controls.maxX - bounds.minX))
}
#endif

/// Leading space for the native macOS window buttons, in the header's own coordinates.
/// UIKit does not expose individual button frames. Reserve their upper-left envelope only
/// in a header whose bounds intersect it. Search fields and content below the row keep their full width.
public func catalystWindowControlsInset(in view: UIView, rowTop: CGFloat = 0.0) -> CGFloat {
    #if targetEnvironment(macCatalyst)
    guard #available(macCatalyst 17.0, *), let window = (view as? UIWindow) ?? view.window,
          let scene = window.windowScene, catalystUsesInlineTitlebar(scene), !scene.isFullScreen else {
        return 0.0
    }
    let envelope = CGRect(x: window.bounds.minX, y: window.bounds.minY, width: 96.0, height: 36.0)
    return catalystLeadingInset(bounds: view.bounds, rowTop: rowTop, controls: view.convert(envelope, from: window))
    #else
    return 0.0
    #endif
}

/// Apply to an empty header surface. The system moves the window using its normal drag behavior.
public func catalystEnableWindowDragging(on view: UIView) {
    #if targetEnvironment(macCatalyst)
    if #available(macCatalyst 17.0, *), !view.interactions.contains(where: { $0 is UIWindowSceneDragInteraction }) {
        view.addInteraction(UIWindowSceneDragInteraction())
    }
    #endif
}
