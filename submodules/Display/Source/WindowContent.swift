import Foundation
import UIKit
import AsyncDisplayKit
import SwiftSignalKit

private struct WindowReservedArea: Equatable {
    var safeInsets: UIEdgeInsets
    var reservedCorners: ContainerViewLayoutCorners
    var division: CGRect?
    var hasSystemTitlebar = false
}

private struct WindowLayout: Equatable {
    let size: CGSize
    let metrics: LayoutMetrics
    let statusBarHeight: CGFloat?
    let forceInCallStatusBarText: String?
    let inputHeight: CGFloat?
    let reservedArea: WindowReservedArea
    let onScreenNavigationHeight: CGFloat?
    let upperKeyboardInputPositionBound: CGFloat?
    let inVoiceOver: Bool
}

private struct UpdatingLayout {
    var layout: WindowLayout
    var transition: ContainedViewLayoutTransition
    
    mutating func update(transition: ContainedViewLayoutTransition, override: Bool) {
        var update = false
        if case .immediate = self.transition {
            update = true
        } else if override {
            update = true
        }
        if update {
            self.transition = transition
        }
    }
    
    mutating func update(size: CGSize, metrics: LayoutMetrics, reservedArea: WindowReservedArea, forceInCallStatusBarText: String?, transition: ContainedViewLayoutTransition, overrideTransition: Bool) {
        self.update(transition: transition, override: overrideTransition)
        
        self.layout = WindowLayout(size: size, metrics: metrics, statusBarHeight: self.layout.statusBarHeight, forceInCallStatusBarText: forceInCallStatusBarText, inputHeight: self.layout.inputHeight, reservedArea: reservedArea, onScreenNavigationHeight: self.layout.onScreenNavigationHeight, upperKeyboardInputPositionBound: self.layout.upperKeyboardInputPositionBound, inVoiceOver: self.layout.inVoiceOver)
    }
    
    
    mutating func update(forceInCallStatusBarText: String?, transition: ContainedViewLayoutTransition, overrideTransition: Bool) {
        self.update(transition: transition, override: overrideTransition)
        
        self.layout = WindowLayout(size: self.layout.size, metrics: self.layout.metrics, statusBarHeight: self.layout.statusBarHeight, forceInCallStatusBarText: forceInCallStatusBarText, inputHeight: self.layout.inputHeight, reservedArea: self.layout.reservedArea, onScreenNavigationHeight: self.layout.onScreenNavigationHeight, upperKeyboardInputPositionBound: self.layout.upperKeyboardInputPositionBound, inVoiceOver: self.layout.inVoiceOver)
    }
    
    mutating func update(statusBarHeight: CGFloat?, transition: ContainedViewLayoutTransition, overrideTransition: Bool) {
        self.update(transition: transition, override: overrideTransition)
        
        self.layout = WindowLayout(size: self.layout.size, metrics: self.layout.metrics, statusBarHeight: statusBarHeight, forceInCallStatusBarText: self.layout.forceInCallStatusBarText, inputHeight: self.layout.inputHeight, reservedArea: self.layout.reservedArea, onScreenNavigationHeight: self.layout.onScreenNavigationHeight, upperKeyboardInputPositionBound: self.layout.upperKeyboardInputPositionBound, inVoiceOver: self.layout.inVoiceOver)
    }
    
    mutating func update(inputHeight: CGFloat?, transition: ContainedViewLayoutTransition, overrideTransition: Bool) {
        self.update(transition: transition, override: overrideTransition)
        
        self.layout = WindowLayout(size: self.layout.size, metrics: self.layout.metrics, statusBarHeight: self.layout.statusBarHeight, forceInCallStatusBarText: self.layout.forceInCallStatusBarText, inputHeight: inputHeight, reservedArea: self.layout.reservedArea, onScreenNavigationHeight: self.layout.onScreenNavigationHeight, upperKeyboardInputPositionBound: self.layout.upperKeyboardInputPositionBound, inVoiceOver: self.layout.inVoiceOver)
    }
    
    mutating func update(reservedArea: WindowReservedArea, transition: ContainedViewLayoutTransition, overrideTransition: Bool) {
        self.update(transition: transition, override: overrideTransition)
        
        self.layout = WindowLayout(size: self.layout.size, metrics: self.layout.metrics, statusBarHeight: self.layout.statusBarHeight, forceInCallStatusBarText: self.layout.forceInCallStatusBarText, inputHeight: self.layout.inputHeight, reservedArea: reservedArea, onScreenNavigationHeight: self.layout.onScreenNavigationHeight, upperKeyboardInputPositionBound: self.layout.upperKeyboardInputPositionBound, inVoiceOver: self.layout.inVoiceOver)
    }
    
    mutating func update(onScreenNavigationHeight: CGFloat?, transition: ContainedViewLayoutTransition, overrideTransition: Bool) {
        self.update(transition: transition, override: overrideTransition)
        
        self.layout = WindowLayout(size: self.layout.size, metrics: self.layout.metrics, statusBarHeight: self.layout.statusBarHeight, forceInCallStatusBarText: self.layout.forceInCallStatusBarText, inputHeight: self.layout.inputHeight, reservedArea: self.layout.reservedArea, onScreenNavigationHeight: onScreenNavigationHeight, upperKeyboardInputPositionBound: self.layout.upperKeyboardInputPositionBound, inVoiceOver: self.layout.inVoiceOver)
    }
    
    mutating func update(upperKeyboardInputPositionBound: CGFloat?, transition: ContainedViewLayoutTransition, overrideTransition: Bool) {
        self.update(transition: transition, override: overrideTransition)
        
        self.layout = WindowLayout(size: self.layout.size, metrics: self.layout.metrics, statusBarHeight: self.layout.statusBarHeight, forceInCallStatusBarText: self.layout.forceInCallStatusBarText, inputHeight: self.layout.inputHeight, reservedArea: self.layout.reservedArea, onScreenNavigationHeight: self.layout.onScreenNavigationHeight, upperKeyboardInputPositionBound: upperKeyboardInputPositionBound, inVoiceOver: self.layout.inVoiceOver)
    }
    
    mutating func update(inVoiceOver: Bool) {
        self.update(transition: transition, override: false)
        
        self.layout = WindowLayout(size: self.layout.size, metrics: self.layout.metrics, statusBarHeight: self.layout.statusBarHeight, forceInCallStatusBarText: self.layout.forceInCallStatusBarText, inputHeight: self.layout.inputHeight, reservedArea: self.layout.reservedArea, onScreenNavigationHeight: self.layout.onScreenNavigationHeight, upperKeyboardInputPositionBound: self.layout.upperKeyboardInputPositionBound, inVoiceOver: inVoiceOver)
    }
}

private struct ScreenBoundsKey: Hashable {
    let width: CGFloat
    let height: CGFloat
    
    init(_ size: CGSize) {
        self.width = size.width
        self.height = size.height
    }
}

private let defaultStatusBarHeight: CGFloat = 20.0
private let statusBarHiddenInLandscape: Bool = UIDevice.current.userInterfaceIdiom == .phone

private func inputHeightOffsetForLayout(_ layout: WindowLayout) -> CGFloat {
    if let inputHeight = layout.inputHeight, let upperBound = layout.upperKeyboardInputPositionBound {
        return max(0.0, upperBound - (layout.size.height - inputHeight))
    }
    return 0.0
}

/// Resolves the device's sensor-housing safe-area insets for a window of `windowSize`.
///
/// `DeviceMetrics.safeInsets(inLandscape:)` describes the **screen** — where the notch, the Dynamic
/// Island and the home indicator physically sit — not the window. Those areas only overlap the
/// window where the window's edge *is* the screen's edge, so a window that does not span the whole
/// screen (iOS 26 / iPadOS free resize, Split View, Slide Over, Stage Manager) has none of them,
/// while `deviceMetrics` still reports the hardware's values and `inLandscape` is derived from the
/// window's aspect ratio rather than from the device's orientation.
///
/// The failure this guards against is invisible on the detail side and glaring in the master
/// column: an 899x674 window on an iPhone 16 Pro-class device reads as "landscape" and takes 59pt
/// of inset on each side, which leaves 202pt of content inside the 320pt chat list column.
private func deviceSafeInsets(deviceMetrics: DeviceMetrics, windowSize: CGSize) -> UIEdgeInsets {
    let screenSize = UIScreen.main.bounds.size
    let portraitWindowSize = CGSize(width: min(windowSize.width, windowSize.height), height: max(windowSize.width, windowSize.height))
    let portraitScreenSize = CGSize(width: min(screenSize.width, screenSize.height), height: max(screenSize.width, screenSize.height))
    if abs(portraitWindowSize.width - portraitScreenSize.width) > 1.0 || abs(portraitWindowSize.height - portraitScreenSize.height) > 1.0 {
        return UIEdgeInsets()
    }
    return deviceMetrics.safeInsets(inLandscape: windowSize.width > windowSize.height)
}

/// Resolves the window's sensor-housing safe-area insets. The bottom edge is not part of these; it is
/// carried separately as the on-screen navigation (home indicator) height.
///
/// On a device whose window moves between displays (`DeviceMetrics.hasMultipleDisplays`) the values
/// come from the system: the window's own `safeAreaInsets` already describe the display it is on,
/// the side the camera is on and whether the window reaches the screen edge at all, and each side is
/// taken on its own, because the two sides need not be equal. Every other device keeps the per-model
/// table, whose values the layout has been tuned against.
/// Also carries the corner blocks (see `iPhoneDuoReservedArea`) and the fold.
private func windowReservedArea(hostView: WindowHostView, deviceMetrics: DeviceMetrics, windowSize: CGSize, orientation: UIInterfaceOrientation, shownStatusBarReports: IPhoneDuoShownStatusBarReports) -> WindowReservedArea {
    #if targetEnvironment(macCatalyst)
    if let window = hostView.eventView as? UIWindow {
        var insets = hostView.containerView.safeAreaInsets
        if catalystUsesInlineTitlebar(window.windowScene) {
            // Only the window buttons occupy this row. The header clears them horizontally.
            insets.top = 0.0
        }
        insets.bottom = 0.0 // The bottom inset is carried separately by WindowLayout.
        return WindowReservedArea(safeInsets: insets, reservedCorners: .none, division: nil, hasSystemTitlebar: true)
    }
    #endif
    if DeviceMetrics.hasMultipleDisplays {
        // The system's insets and status block, while they describe the window's posture; the live values lag behind
        // rotations and folds, and the table's settled ones stand in meanwhile. Postures the table does not list keep
        // the live insets. While the app hides the status bar, the report it had shown stands in.
        let systemInsets = hostView.systemSafeAreaInsets
        let duoArea = shownStatusBarReports.reservedArea(windowSize: windowSize, orientation: orientation, systemSafeInsets: systemInsets, systemOcclusions: hostView.activeOcclusions, isSettled: iPhoneDuoSystemReportIsSettled, time: CACurrentMediaTime())
        let safeInsets = duoArea.safeInsets ?? UIEdgeInsets(top: systemInsets.top, left: systemInsets.left, bottom: 0.0, right: systemInsets.right)
        return WindowReservedArea(safeInsets: safeInsets, reservedCorners: duoArea.corners, division: iPhoneDuoDivision(windowSize: windowSize, reported: hostView.activeDivision))
    }
    return WindowReservedArea(safeInsets: deviceSafeInsets(deviceMetrics: deviceMetrics, windowSize: windowSize), reservedCorners: .none, division: nil)
}

/// Resolves the height reserved for the home indicator. On a multi-display device its presence comes
/// from the system, and its size follows the same policy as the table's iOS 26 phones (20pt rather
/// than the system's 34pt).
private func windowOnScreenNavigationHeight(hostView: WindowHostView, deviceMetrics: DeviceMetrics, isLandscape: Bool) -> CGFloat? {
    if DeviceMetrics.hasMultipleDisplays {
        guard let systemHeight = hostView.onScreenNavigationHeight else {
            return nil
        }
        return min(systemHeight, 20.0)
    }
    return deviceMetrics.onScreenNavigationHeight(inLandscape: isLandscape, systemOnScreenNavigationHeight: hostView.onScreenNavigationHeight)
}

private func containedLayoutForWindowLayout(_ layout: WindowLayout, deviceMetrics: DeviceMetrics) -> ContainerViewLayout {
    let resolvedStatusBarHeight: CGFloat?
    if layout.reservedArea.hasSystemTitlebar {
        let top = layout.reservedArea.safeInsets.top
        if layout.forceInCallStatusBarText != nil {
            resolvedStatusBarHeight = max(40.0, top + 6.0)
        } else if top > 0.0 {
            // Raise the navigation row by 30 pt in a full-height titlebar. In compact chrome,
            // keep its upper half clear for the native window controls.
            let upwardOffset = min(30.0, top * 0.5)
            resolvedStatusBarHeight = top + 6.0 - upwardOffset
        } else {
            resolvedStatusBarHeight = nil
        }
    } else if let statusBarHeight = layout.statusBarHeight {
        if layout.forceInCallStatusBarText != nil {
            resolvedStatusBarHeight = max(40.0, layout.reservedArea.safeInsets.top)
        } else {
            resolvedStatusBarHeight = statusBarHeight
        }
    } else {
        resolvedStatusBarHeight = nil
    }
    
    var updatedInputHeight = layout.inputHeight
    if let inputHeight = updatedInputHeight, let _ = layout.upperKeyboardInputPositionBound {
        updatedInputHeight = inputHeight - inputHeightOffsetForLayout(layout)
    }
    
    var resolvedSafeInsets = layout.reservedArea.safeInsets
    if !layout.reservedArea.hasSystemTitlebar && !DeviceMetrics.hasMultipleDisplays && layout.reservedArea.safeInsets.left.isZero {
        resolvedSafeInsets = deviceSafeInsets(deviceMetrics: deviceMetrics, windowSize: layout.size)
    }
    
    // Navigation heights already include the titlebar. Lists add those heights to their intrinsic insets.
    return ContainerViewLayout(size: layout.size, metrics: layout.metrics, deviceMetrics: deviceMetrics, intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: layout.onScreenNavigationHeight ?? 0.0, right: 0.0), safeInsets: resolvedSafeInsets, reservedCorners: layout.reservedArea.reservedCorners, division: layout.reservedArea.division, additionalInsets: UIEdgeInsets(), statusBarHeight: resolvedStatusBarHeight, inputHeight: updatedInputHeight, inputHeightIsInteractivellyChanging: layout.upperKeyboardInputPositionBound != nil && layout.upperKeyboardInputPositionBound != layout.size.height && layout.inputHeight != nil, inVoiceOver: layout.inVoiceOver, presentedInFormSheet: false)
}

public func doesViewTreeDisableInteractiveTransitionGestureRecognizer(_ view: UIView, keyboardOnly: Bool = false) -> Bool {
    if view.disablesInteractiveTransitionGestureRecognizer && !keyboardOnly {
        return true
    }
    if view.disablesInteractiveKeyboardGestureRecognizer {
        return true
    }
    if let f = view.disablesInteractiveTransitionGestureRecognizerNow, f() {
        return true
    }
    if let superview = view.superview {
        return doesViewTreeDisableInteractiveTransitionGestureRecognizer(superview, keyboardOnly: keyboardOnly)
    }
    return false
}

// With a hardware keyboard, iPadOS posts a keyboard frame for its minimized keyboard bar as soon as a text input becomes
// first responder: full width, 68.5pt high on an iPad Air 11" (iOS 27 simulator), while all it draws is a small button in
// the bottom corner, which hides itself, with no notification, once the user types. Taken as the keyboard, it lifts the
// chat's input panel and leaves an empty gap below it; `hardwareKeyboardBarLiftsInput` says why that is accepted. No
// software keyboard on an iPad is anywhere near 100pt high (337pt on the same iPad), so a shorter frame is the bar, unless
// the first responder has an input (accessory) view: that is drawn across the bottom with a hardware keyboard too, and
// its frame is as short. A phone posts a zero-height frame for a hardware keyboard.
func isHardwareKeyboardBar(keyboardFrame: CGRect, deviceType: DeviceType, responderHasInputViews: Bool) -> Bool {
    if case .tablet = deviceType, !responderHasInputViews, keyboardFrame.height > 0.0, keyboardFrame.height < 100.0 {
        return true
    }
    return false
}

// Whether the hardware-keyboard bar's frame is taken as the input height. It is: the same frame is posted whether the
// bar is expanded (the shortcut bar with a paste suggestion, the language and dictation, drawn exactly 68.5pt high
// across the bottom on a device, where it covered the chat's input field when ignored) or minimized to the corner button
// (on the simulator), and the keyboard UI is hosted out of process, so the app cannot tell which is drawn. Lifting the
// input above a corner button leaves an empty strip below it; ignoring an expanded bar hides the field being typed in.
// Should a device turn out to post a narrower frame for the expanded bar, ignoring only a full-width frame at the bottom
// is: `return keyboardFrame.width < screenBounds.width - 1.0 || keyboardFrame.maxY < screenBounds.maxY - 1.0`. (In a
// full-screen window an iPad's frame floating more than 5pt above the bottom already counts as no keyboard.)
func hardwareKeyboardBarLiftsInput(keyboardFrame: CGRect, screenBounds: CGRect) -> Bool {
    return true
}

// Whether Window1 ignores an empty keyboard frame on a regular-width iPad. It ignores CGRect.zero and the like, which say
// nothing about where the keyboard is (probably posted for an undocked keyboard). A zero-height frame at or below the
// bottom of the screen is the hidden keyboard: the hardware-keyboard bar shows from it and hides to it ({0, 1180, 820, 0}
// on an iPad Air 11", iOS 27 simulator). Ignoring it as well (until #219) kept the bar's height as the input height after
// the bar was gone, leaving the chat's input panel and the chat list's tab bar above an empty strip. With no input height
// to clear it is still ignored, so that it does not take over the transition of a pending size change.
func tabletIgnoresEmptyKeyboardFrame(_ keyboardFrame: CGRect, screenBounds: CGRect, currentInputHeight: CGFloat?) -> Bool {
    if !keyboardFrame.isEmpty {
        return false
    }
    return !isHiddenKeyboardFrame(keyboardFrame, screenBounds: screenBounds) || currentInputHeight == nil
}

func isHiddenKeyboardFrame(_ keyboardFrame: CGRect, screenBounds: CGRect) -> Bool {
    return keyboardFrame.width > 0.0 && keyboardFrame.minY >= screenBounds.maxY - 1.0
}

// Whether Window1's input height is the hardware-keyboard bar's, which a will-hide notification resets: should the bar's
// hide come with a frame Window1 ignores, that alone would keep the bar's height (#219). A software keyboard's hide, and
// an input accessory's, is left to its frame, as before; so is a will-hide whose own frame is still on screen.
struct HardwareKeyboardBarInputHeight {
    private(set) var isTaken = false

    mutating func keyboardFrameTaken(isHardwareKeyboardBar: Bool, inputHeight: CGFloat) {
        self.isTaken = isHardwareKeyboardBar && inputHeight > 0.0
    }

    mutating func reset() {
        self.isTaken = false
    }

    // Whether the input height is reset.
    mutating func keyboardWillHide(keyboardFrame: CGRect, screenBounds: CGRect) -> Bool {
        if !keyboardFrame.isEmpty && !isHiddenKeyboardFrame(keyboardFrame, screenBounds: screenBounds) {
            return false
        }
        let wasTaken = self.isTaken
        self.isTaken = false
        return wasTaken
    }
}

// Whether Window1 lays its screens out with the next commit although its layout may be unchanged: it does for every frame
// of the hardware-keyboard bar it takes (#219). A navigation container lays a screen it shows while a keyboard is up out
// without the input height (the keyboard then belongs to the screen leaving) until the window's next layout: a chat opened
// in the split view's pane while the bar was up, whose field then took the focus, posted the bar at the height the window
// already had (or after a hide in the same run-loop turn, which nets out), got no layout pass and stayed under the bar,
// while the chat list's tab bar sat above it.
func hardwareKeyboardBarReappliesInputHeight(isHardwareKeyboardBar: Bool, inputHeight: CGFloat) -> Bool {
    return isHardwareKeyboardBar && inputHeight > 0.0
}

// Whether the window's input height is a hardware-keyboard bar's that nothing can be showing any more (#219). The bar
// (and a short input accessory) is drawn only while a text input in the window is first responder, and its hide does not
// always reach the window as a keyboard notification: Ric's iPad kept the bar's 68.5pt after login, the authorization
// code field gone, and after the field the bar was shown for lost the focus, which left the chat list's tab bar raised.
// A software keyboard is never this short (337pt on an iPad Air 11"), and is left to its notifications.
func tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: DeviceType, inputHeight: CGFloat?, hasFirstResponder: Bool) -> Bool {
    guard case .tablet = deviceType, let inputHeight, inputHeight > 0.0, inputHeight < 100.0 else {
        return false
    }
    return !hasFirstResponder
}

// Posted by a text input that is not a UITextField or UITextView (the native chat composers) when it ends editing, as
// those post their own `textDidEndEditingNotification`: Window1 then checks for a stale hardware-keyboard bar inset.
public let windowTextInputDidEndEditingNotification = Notification.Name("Display.WindowTextInputDidEndEditing")

private var keyboardFrameLogger: ((() -> String) -> Void)?

// The keyboard frames Window1 receives, for the app's log (Logger, written only while logging is enabled).
public func setKeyboardFrameLogger(_ f: @escaping (() -> String) -> Void) {
    keyboardFrameLogger = f
}

// Also the input height a navigation container's screens and the tab bar take (`NavigationContainer`, `TabBarUI`).
public func keyboardFrameLog(_ what: @escaping @autoclosure () -> String) {
    keyboardFrameLogger?(what)
}

func keyboardFrameLogDescription(_ frame: CGRect) -> String {
    return "(\(frame.minX), \(frame.minY), \(frame.width), \(frame.height))"
}

func keyboardFrameLogLine(name: String, keyboardFrame: CGRect, screenBounds: CGRect, windowSize: CGSize, isHardwareKeyboardBar: Bool, inputHeight: CGFloat) -> String {
    let bottomGap = screenBounds.maxY - keyboardFrame.maxY
    let bottom: String
    if keyboardFrame.minY >= screenBounds.maxY - 1.0 {
        bottom = "offscreen"
    } else if abs(bottomGap) < 1.0 {
        bottom = "attached"
    } else {
        bottom = "floating(\(bottomGap))"
    }
    let width = keyboardFrame.width >= windowSize.width - 1.0 ? "full" : "\(keyboardFrame.width)/\(windowSize.width)"
    return "\(name) frame=\(keyboardFrameLogDescription(keyboardFrame)) screen=(\(screenBounds.width), \(screenBounds.height)) window=(\(windowSize.width), \(windowSize.height)) bottom=\(bottom) width=\(width) bar=\(isHardwareKeyboardBar) inputHeight=\(inputHeight)"
}

public func getFirstResponderAndAccessoryHeight(_ view: UIView, _ accessoryHeight: CGFloat? = nil) -> (UIView?, CGFloat?) {
    if view.isFirstResponder {
        return (view, accessoryHeight)
    } else {
        var updatedAccessoryHeight = accessoryHeight
        if let view = view as? WindowInputAccessoryHeightProvider {
            updatedAccessoryHeight = view.getWindowInputAccessoryHeight()
        }
        for subview in view.subviews {
            let (result, resultHeight) = getFirstResponderAndAccessoryHeight(subview, updatedAccessoryHeight)
            if let result = result {
                return (result, resultHeight)
            }
        }
        return (nil, nil)
    }
}

public final class WindowHostView {
    public let containerView: UIView
    public let eventView: UIView
    public let isRotating: () -> Bool
    public let systemUserInterfaceStyle: Signal<WindowUserInterfaceStyle, NoError>
    public let currentInterfaceOrientation: () -> UIInterfaceOrientation
    
    let updateSupportedInterfaceOrientations: (UIInterfaceOrientationMask) -> Void
    let updateDeferScreenEdgeGestures: (UIRectEdge) -> Void
    let updatePrefersOnScreenNavigationHidden: (Bool) -> Void
    let updateStatusBar: (UIStatusBarStyle, Bool, ContainedViewLayoutTransition) -> Void
    
    var present: ((ContainableController, PresentationSurfaceLevel, Bool, @escaping () -> Void) -> Void)?
    var presentInGlobalOverlay: ((_ controller: ContainableController) -> Void)?
    var addGlobalPortalHostViewImpl: ((PortalSourceView) -> Void)?
    var presentNative: ((UIViewController) -> Void)?
    var motionShake: (() -> Void)?
    var nativeController: (() -> UIViewController?)?
    var updateSize: ((CGSize, Double, UIInterfaceOrientation) -> Void)?
    var updateSystemInsets: (() -> Void)?
    var layoutSubviews: (() -> Void)?
    var updateToInterfaceOrientation: ((UIInterfaceOrientation) -> Void)?
    var isUpdatingOrientationLayout = false
    var hitTest: ((CGPoint, UIEvent?) -> UIView?)?
    var invalidateDeferScreenEdgeGesture: (() -> Void)?
    var invalidatePrefersOnScreenNavigationHidden: (() -> Void)?
    var invalidateSupportedOrientations: (() -> Void)?
    var cancelInteractiveKeyboardGestures: (() -> Void)?
    var dismissedKeyboardByCurrentGesture: (() -> Bool)?
    var forEachController: (((ContainableController) -> Void) -> Void)?
    var getAccessibilityElements: (() -> [Any]?)?
    
    init(containerView: UIView, eventView: UIView, isRotating: @escaping () -> Bool, systemUserInterfaceStyle: Signal<WindowUserInterfaceStyle, NoError>, currentInterfaceOrientation: @escaping () -> UIInterfaceOrientation, updateSupportedInterfaceOrientations: @escaping (UIInterfaceOrientationMask) -> Void, updateDeferScreenEdgeGestures: @escaping (UIRectEdge) -> Void, updatePrefersOnScreenNavigationHidden: @escaping (Bool) -> Void, updateStatusBar: @escaping (UIStatusBarStyle, Bool, ContainedViewLayoutTransition) -> Void) {
        self.containerView = containerView
        self.eventView = eventView
        self.isRotating = isRotating
        self.systemUserInterfaceStyle = systemUserInterfaceStyle
        self.currentInterfaceOrientation = currentInterfaceOrientation
        self.updateSupportedInterfaceOrientations = updateSupportedInterfaceOrientations
        self.updateDeferScreenEdgeGestures = updateDeferScreenEdgeGestures
        self.updatePrefersOnScreenNavigationHidden = updatePrefersOnScreenNavigationHidden
        self.updateStatusBar = updateStatusBar
    }
    
    fileprivate var onScreenNavigationHeight: CGFloat? {
        return self.eventView.safeAreaInsets.bottom.isLessThanOrEqualTo(0.0) ? nil : self.eventView.safeAreaInsets.bottom
    }
    
    fileprivate var systemSafeAreaInsets: UIEdgeInsets {
        return self.eventView.safeAreaInsets
    }
    
    /// Multi-display devices only: the fold while the system reports it active, in `eventView`
    /// coordinates. Nil before iOS 27.1.
    fileprivate var activeDivision: CGRect? {
        #if targetEnvironment(macCatalyst)
        // Catalyst: UIView.reservedRegions(kind:) (iOS 27.1) is absent from the Catalyst SDK and a Mac has no fold.
        return nil
        #else
        if #available(iOS 27.1, *) {
            return self.eventView.reservedRegions(kind: .division).first(where: \.isActive)?.frame
        }
        return nil
        #endif
    }
    
    /// Multi-display devices only: the occlusion regions the system reports as active (the status corner block and
    /// the camera), in `eventView` coordinates. Empty before iOS 27.1.
    fileprivate var activeOcclusions: [CGRect] {
        return activeOcclusionFrames(in: self.eventView)
    }
    
    /// The bounds of the display the window is currently on (they follow the interface orientation).
    fileprivate var currentScreenSize: CGSize? {
        // `eventView` is the window itself, whose `window` is nil. Read on multi-display devices only.
        let window = (self.eventView as? UIWindow) ?? self.eventView.window
        return window?.windowScene?.screen.bounds.size
    }
}

public protocol WindowHost {
    func forEachController(_ f: (ContainableController) -> Void)
    func present(_ controller: ContainableController, on level: PresentationSurfaceLevel, blockInteraction: Bool, completion: @escaping () -> Void)
    func presentInGlobalOverlay(_ controller: ContainableController)
    func addGlobalPortalHostView(sourceView: PortalSourceView)
    func invalidateDeferScreenEdgeGestures()
    func invalidatePrefersOnScreenNavigationHidden()
    func invalidateSupportedOrientations()
    func cancelInteractiveKeyboardGestures()

    /// Whether the touch sequence currently being delivered has already had its downward motion
    /// claimed by the window's interactive keyboard dismissal (`panGestureEnded`'s `canDismiss`).
    ///
    /// The window decides this from `WindowPanRecognizer.touchesEnded`, i.e. during touch DELIVERY,
    /// which precedes the action dispatch where a scroll view's own pan reports its release — so a
    /// list release can read this and decline to start momentum the finger has already spent on the
    /// keyboard. Set at that decision and cleared when the window's keyboard recognizer next sees a
    /// touch sequence begin, so outside a release it means "the most recent such gesture dismissed the
    /// keyboard", never "a keyboard is being dragged right now". A touch the recognizer's delegate
    /// declines (the bottom 44pt of the window) does not clear it — nothing scrollable starts there in
    /// the surfaces that read this.
    var dismissedKeyboardByCurrentGesture: Bool { get }
}

public extension UIView {
    var windowHost: WindowHost? {
        if let window = self.window as? WindowHost {
            return window
        } else if let result = findWindow(self) {
            return result
        } else {
            return nil
        }
    }
    
    func findFirstResponder() -> UIView? {
        if self.isFirstResponder {
            return self
        }
        for subview in self.subviews {
            if let result = subview.findFirstResponder() {
                return result
            }
        }
        return nil
    }
}

/// The size classes of a window of this size, which `ContainerViewLayout.metrics` carries. Regular-width: an iPad's
/// window, and iPhone Duo's unfolded landscape.
public func layoutMetricsForWindowSize(size: CGSize, orientation: UIInterfaceOrientation?) -> LayoutMetrics {
    if size.width > 690.0 && size.height > 650.0 {
        return LayoutMetrics(widthClass: .regular, heightClass: .regular, orientation: orientation, windowSize: size)
    } else {
        return LayoutMetrics(widthClass: .compact, heightClass: .compact, orientation: orientation, windowSize: size)
    }
}

public final class WindowKeyboardGestureRecognizerDelegate: NSObject, UIGestureRecognizerDelegate {
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if let view = gestureRecognizer.view {
            let location = touch.location(in: gestureRecognizer.view)
            if location.y > view.bounds.height - 44.0 {
                return false
            }
        }
        return true
    }

    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return true
    }
    
    public func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        return false
    }
}

public class Window1 {
    public let hostView: WindowHostView
    public let badgeView: UIImageView
    
    private var deviceMetrics: DeviceMetrics
    
    public let statusBarHost: StatusBarHost?
    private let keyboardManager: KeyboardManager?
    private let keyboardViewManager: KeyboardViewManager?
    private var statusBarChangeObserver: AnyObject?
    private var keyboardRotationChangeObserver: AnyObject?
    private var keyboardFrameChangeObserver: AnyObject?
    private var keyboardWillHideObserver: AnyObject?
    private var textFieldDidEndEditingObserver: AnyObject?
    private var textViewDidEndEditingObserver: AnyObject?
    private var textInputDidEndEditingObserver: AnyObject?
    private var keyboardTypeChangeObserver: AnyObject?
    private var voiceOverStatusObserver: AnyObject?
    
    private var windowLayout: WindowLayout
    private var updatingLayout: UpdatingLayout?
    private var updatedContainerLayout: ContainerViewLayout?
    private var upperKeyboardInputPositionBound: CGFloat?
    // See `WindowHost.dismissedKeyboardByCurrentGesture` for the contract. Written only from the
    // `WindowPanRecognizer` touch-delivery closures: cleared when a touch sequence begins, set when
    // that sequence's release dismisses the keyboard.
    private var dismissedKeyboardByCurrentGestureValue = false
    private var hardwareKeyboardBarInputHeight = HardwareKeyboardBarInputHeight()
    // The next layout commit passes the layout down even if it is unchanged (`hardwareKeyboardBarReappliesInputHeight`).
    private var reappliesContainerLayout = false
    
    private let presentationContext: PresentationContext
    private let overlayPresentationContext: GlobalOverlayPresentationContext
    private let topPresentationContext: PresentationContext
    
    private var tracingStatusBarsInvalidated = false
    private var shouldUpdateDeferScreenEdgeGestures = false
    private var shouldInvalidatePrefersOnScreenNavigationHidden = false
    private var shouldInvalidateSupportedOrientations = false
    
    private var statusBarHidden = false
    /// Multi-display devices only: the last height the system reported for a visible status bar, per
    /// display and orientation (keyed by the display's current bounds), so the layout keeps the
    /// status bar's space while the app hides it, as the per-model table does on other devices.
    private var visibleStatusBarHeights: [ScreenBoundsKey: CGFloat] = [:]
    /// Multi-display devices only: the status corner reported with the status bar shown, which the layout keeps while
    /// the app hides it (`IPhoneDuoShownStatusBarReports`).
    private let shownStatusBarReports: IPhoneDuoShownStatusBarReports
        
    private var shouldNotAnimateLikelyKeyboardAutocorrectionSwitch: Bool = false
    
    public private(set) var forceInCallStatusBarText: String? = nil
    public var inCallNavigate: (() -> Void)?

    private var debugTapCounter: (Double, Int) = (0.0, 0)
    private var debugTapRecognizer: UITapGestureRecognizer?
    public var debugAction: (() -> Void)? {
        didSet {
            if self.debugAction != nil {
                if self.debugTapRecognizer == nil {
                    let debugTapRecognizer = UITapGestureRecognizer(target: self, action: #selector(self.debugTapGesture(_:)))
                    self.debugTapRecognizer = debugTapRecognizer
                    self.hostView.containerView.addGestureRecognizer(debugTapRecognizer)
                }
            } else if let debugTapRecognizer = self.debugTapRecognizer {
                self.debugTapRecognizer = nil
                self.hostView.containerView.removeGestureRecognizer(debugTapRecognizer)
            }
        }
    }
    @objc private func debugTapGesture(_ recognizer: UITapGestureRecognizer) {
        if case .ended = recognizer.state {
            let timestamp = CACurrentMediaTime()
            if self.debugTapCounter.0 < timestamp - 0.4 {
                self.debugTapCounter.0 = timestamp
                self.debugTapCounter.1 = 0
            }

            if self.debugTapCounter.0 >= timestamp - 0.4 {
                self.debugTapCounter.0 = timestamp
                self.debugTapCounter.1 += 1
            }

            if self.debugTapCounter.1 >= 10 {
                self.debugTapCounter.1 = 0

                self.debugAction?()
            }
        }
    }
    
    public var motionShake: (() -> Void)? {
        didSet {
            self.hostView.motionShake = { [weak self] in
                self?.motionShake?()
            }
        }
    }

    public let systemUserInterfaceStyle: Signal<WindowUserInterfaceStyle, NoError>
    
    private var windowPanRecognizer: WindowPanRecognizer?
    private let keyboardGestureRecognizerDelegate = WindowKeyboardGestureRecognizerDelegate()
    private var keyboardGestureBeginLocation: CGPoint?
    private var keyboardGestureAccessoryHeight: CGFloat?
    
    private var keyboardTypeChangeTimer: SwiftSignalKit.Timer?
    
    private var isInteractionBlocked = false
    
    public init(hostView: WindowHostView, statusBarHost: StatusBarHost?) {
        self.hostView = hostView
        self.badgeView = UIImageView()
        self.badgeView.image = UIImage(bundleImageName: "Components/AppBadge")
        self.badgeView.isHidden = true
        
        self.systemUserInterfaceStyle = hostView.systemUserInterfaceStyle
        
        let boundsSize = self.hostView.eventView.bounds.size
        self.deviceMetrics = DeviceMetrics(windowScreenSize: UIScreen.main.bounds.size, scale: UIScreen.main.scale, statusBarHeight: statusBarHost?.statusBarFrame.height ?? 0.0, onScreenNavigationHeight: self.hostView.onScreenNavigationHeight)
        
        self.statusBarHost = statusBarHost
        let statusBarHeight: CGFloat
        if let statusBarHost = statusBarHost {
            statusBarHeight = statusBarHost.statusBarFrame.size.height
            self.keyboardManager = KeyboardManager(host: statusBarHost)
            self.keyboardViewManager = KeyboardViewManager(host: statusBarHost)
        } else {
            statusBarHeight = 0.0
            self.keyboardManager = nil
            self.keyboardViewManager = nil
        }
        
        let isLandscape = boundsSize.width > boundsSize.height
        let orientation: UIInterfaceOrientation = self.hostView.currentInterfaceOrientation()
        let shownStatusBarReports = IPhoneDuoShownStatusBarReports()
        self.shownStatusBarReports = shownStatusBarReports
        if self.hostView.eventView === registeredMainWindow {
            registeredMainWindowShownStatusBarReports = shownStatusBarReports
        }
        let reservedArea = windowReservedArea(hostView: self.hostView, deviceMetrics: self.deviceMetrics, windowSize: boundsSize, orientation: orientation, shownStatusBarReports: shownStatusBarReports)
        let onScreenNavigationHeight = windowOnScreenNavigationHeight(hostView: self.hostView, deviceMetrics: self.deviceMetrics, isLandscape: isLandscape)
        
        self.windowLayout = WindowLayout(size: boundsSize, metrics: layoutMetricsForWindowSize(size: boundsSize, orientation: orientation), statusBarHeight: statusBarHeight, forceInCallStatusBarText: self.forceInCallStatusBarText, inputHeight: 0.0, reservedArea: reservedArea, onScreenNavigationHeight: onScreenNavigationHeight, upperKeyboardInputPositionBound: nil, inVoiceOver: isVoiceOverRunningForLayout)
        self.updatingLayout = UpdatingLayout(layout: self.windowLayout, transition: .immediate)
        self.presentationContext = PresentationContext()
        self.overlayPresentationContext = GlobalOverlayPresentationContext(statusBarHost: statusBarHost, parentView: self.hostView.containerView)
        self.topPresentationContext = PresentationContext()
        
        self.presentationContext.topLevelSubview = { [weak self] in
            guard let strongSelf = self else {
                return nil
            }
            if let first = strongSelf.topPresentationContext.controllers.first {
                return first.0.displayNode.view
            }
            if let first = strongSelf._topLevelOverlayControllers.first {
                return first.view
            }
            return nil
        }
        
        self.presentationContext.updateIsInteractionBlocked = { [weak self] value in
            self?.isInteractionBlocked = value
        }
        self.presentationContext.updateStatusBar = { [weak self] transition in
            self?.updateStatusBar(transition: transition)
        }
        
        let updateOpaqueOverlays: () -> Void = { [weak self] in
            guard let strongSelf = self else {
                return
            }
            strongSelf._rootController?.displayNode.accessibilityElementsHidden = strongSelf.presentationContext.hasOpaqueOverlay || strongSelf.topPresentationContext.hasOpaqueOverlay
        }
        self.presentationContext.updateHasOpaqueOverlay = { value in
            updateOpaqueOverlays()
        }
        self.topPresentationContext.updateHasOpaqueOverlay = { value in
            updateOpaqueOverlays()
        }
        self.topPresentationContext.updateStatusBar = { [weak self] transition in
            self?.updateStatusBar(transition: transition)
        }
        
        self.hostView.present = { [weak self] controller, level, blockInteraction, completion in
            self?.present(controller, on: level, blockInteraction: blockInteraction, completion: completion)
        }
        
        self.hostView.presentInGlobalOverlay = { [weak self] controller in
            self?.presentInGlobalOverlay(controller)
        }
        
        self.hostView.addGlobalPortalHostViewImpl = { [weak self] sourceView in
            self?.addGlobalPortalHostView(sourceView: sourceView)
        }
        
        self.hostView.presentNative = { [weak self] controller in
            self?.presentNative(controller)
        }
        
        self.hostView.updateSize = { [weak self] size, duration, orientation in
            self?.updateSize(size, duration: duration, orientation: orientation)
        }
        
        self.hostView.updateSystemInsets = { [weak self] in
            self?.updateSystemInsets()
        }
        
        self.hostView.layoutSubviews = { [weak self] in
            // The fold's active state follows the hinge angle without a safe-area change, and every
            // change arrives with a layout pass. `updateSystemInsets` returns before touching the
            // layout when nothing changed, so this converges.
            self?.updateSystemInsets()
            self?.layoutSubviews(force: false)
        }
        
        self.hostView.updateToInterfaceOrientation = { [weak self] orientation in
            self?.updateToInterfaceOrientation(orientation)
        }
        
        self.hostView.hitTest = { [weak self] point, event in
            return self?.hitTest(point, with: event)
        }
        
        self.hostView.invalidateDeferScreenEdgeGesture = { [weak self] in
            self?.invalidateDeferScreenEdgeGestures()
        }
        
        self.hostView.invalidatePrefersOnScreenNavigationHidden = { [weak self] in
            self?.invalidatePrefersOnScreenNavigationHidden()
        }
        
        self.hostView.invalidateSupportedOrientations = { [weak self] in
            self?.invalidateSupportedOrientations()
        }
        
        self.hostView.cancelInteractiveKeyboardGestures = { [weak self] in
            self?.cancelInteractiveKeyboardGestures()
        }
        
        self.hostView.dismissedKeyboardByCurrentGesture = { [weak self] in
            return self?.dismissedKeyboardByCurrentGestureValue ?? false
        }
        
        self.hostView.forEachController = { [weak self] f in
            self?.forEachViewController({ controller in
                f(controller)
                return true
            })
        }
        
        self.presentationContext.view = self.hostView.containerView
        self.topPresentationContext.view = self.hostView.containerView
        self.presentationContext.containerLayoutUpdated(containedLayoutForWindowLayout(self.windowLayout, deviceMetrics: self.deviceMetrics), transition: .immediate)
        self.topPresentationContext.containerLayoutUpdated(containedLayoutForWindowLayout(self.windowLayout, deviceMetrics: self.deviceMetrics), transition: .immediate)
        self.overlayPresentationContext.containerLayoutUpdated(containedLayoutForWindowLayout(self.windowLayout, deviceMetrics: self.deviceMetrics), transition: .immediate)
        
        //TODO:release check old iOS
        /*self.statusBarChangeObserver = NotificationCenter.default.addObserver(forName: UIApplication.willChangeStatusBarFrameNotification, object: nil, queue: OperationQueue.main, using: { [weak self] notification in
            if let strongSelf = self, strongSelf.statusBarHost != nil {
                let statusBarHeight: CGFloat = max(defaultStatusBarHeight, (notification.userInfo?[UIApplication.statusBarFrameUserInfoKey] as? NSValue)?.cgRectValue.height ?? defaultStatusBarHeight)
                
                let transition: ContainedViewLayoutTransition = .animated(duration: 0.35, curve: .easeInOut)
                strongSelf.updateLayout { $0.update(statusBarHeight: statusBarHeight, transition: transition, overrideTransition: false) }
            }
        })*/
        
        self.keyboardRotationChangeObserver = NotificationCenter.default.addObserver(forName: NSNotification.Name("UITextEffectsWindowDidRotateNotification"), object: nil, queue: nil, using: { [weak self] notification in
            if let strongSelf = self {
                if !strongSelf.hostView.isUpdatingOrientationLayout {
                    return
                }
                var keyboardHeight = max(0.0, strongSelf.keyboardManager?.getCurrentKeyboardHeight() ?? 0.0)
                if strongSelf.deviceMetrics.type == .tablet, abs(strongSelf.windowLayout.size.height - UIScreen.main.bounds.height) > 41.0 {
                    keyboardHeight = max(0.0, keyboardHeight - 24.0)
                }
                
                //print("rotation keyboardHeight: \(keyboardHeight)")
                
                var duration: Double = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.0
                if duration > Double.ulpOfOne {
                    duration = 0.5
                }
                let curve: UInt = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 7
                
                let transitionCurve: ContainedViewLayoutTransitionCurve
                if curve == 7 {
                    transitionCurve = .spring
                } else {
                    transitionCurve = .easeInOut
                }
                
                strongSelf.updateLayout { $0.update(inputHeight: keyboardHeight.isLessThanOrEqualTo(0.0) ? nil : keyboardHeight, transition: .animated(duration: duration, curve: transitionCurve), overrideTransition: false) }
            }
        })
        
        #if DEBUG && false
        let testView = UIView()
        testView.backgroundColor = .blue
        testView.layer.zPosition = 1000.0
        self.hostView.containerView.addSubview(testView)
        #endif
        self.keyboardFrameChangeObserver = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: nil, using: { [weak self] notification in
            if let strongSelf = self {
                var isTablet = false
                if case .regular = strongSelf.windowLayout.metrics.widthClass {
                    isTablet = true
                }
                
                var keyboardFrame: CGRect = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue ?? CGRect()
                if isTablet && tabletIgnoresEmptyKeyboardFrame(keyboardFrame, screenBounds: (notification.object as? UIScreen)?.bounds ?? UIScreen.main.bounds, currentInputHeight: (strongSelf.updatingLayout?.layout ?? strongSelf.windowLayout).inputHeight) {
                    keyboardFrameLog("\(notification.name.rawValue) frame=\(keyboardFrameLogDescription(keyboardFrame)) ignored=empty")
                    return
                }
                
                #if DEBUG && false
                testView.frame = keyboardFrame.insetBy(dx: -2.0, dy: -2.0)
                #endif
                                
                if #available(iOSApplicationExtension 14.2, iOS 14.2, *), UIAccessibility.prefersCrossFadeTransitions {
                } else if let keyboardView = strongSelf.statusBarHost?.keyboardView {
                    if keyboardFrame.width.isEqual(to: keyboardView.bounds.width) && keyboardFrame.height.isEqual(to: keyboardView.bounds.height) && keyboardFrame.minX.isEqual(to: keyboardView.frame.minX) {
                        keyboardFrame.origin.y = keyboardView.frame.minY
                    }
                }
                
                var minKeyboardY: CGFloat?
                if #available(iOSApplicationExtension 16.1, iOS 16.1, *), let screen = notification.object as? UIScreen, let keyboardFrameEnd = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                    let fromCoordinateSpace = screen.coordinateSpace
                    let toCoordinateSpace: UICoordinateSpace = strongSelf.hostView.eventView

                    let convertedKeyboardFrameEnd = fromCoordinateSpace.convert(keyboardFrameEnd, to: toCoordinateSpace)
                    minKeyboardY = convertedKeyboardFrameEnd.minY
                }

                var windowedHeightDifference: CGFloat = 0.0
                
                let screenHeight: CGFloat
                var isWindowed = false
                if keyboardFrame.width.isEqual(to: UIScreen.main.bounds.width) {
                    let screenSize = UIScreen.main.bounds.size
                    var portraitScreenSize = UIScreen.main.bounds.size
                    if portraitScreenSize.width > portraitScreenSize.height {
                        portraitScreenSize = CGSize(width: portraitScreenSize.height, height: portraitScreenSize.width)
                    }
                    var portraitLayoutSize = strongSelf.windowLayout.size
                    if portraitLayoutSize.width > portraitLayoutSize.height {
                        portraitLayoutSize = CGSize(width: portraitLayoutSize.height, height: portraitLayoutSize.width)
                    }
                    
                    if strongSelf.windowLayout.size.height != screenSize.height {
                        let heightDelta = screenSize.height - strongSelf.windowLayout.size.height
                        //if heightDelta > 0.0 && heightDelta < 200.0 {
                            isWindowed = true
                            windowedHeightDifference = heightDelta / 2.0
                        //}
                    }
                    
                    if #available(iOSApplicationExtension 13.0, iOS 13.0, *) {
                        if isWindowed, let _ = minKeyboardY {
                            screenHeight = strongSelf.windowLayout.size.height
                        } else {
                            screenHeight = UIScreen.main.bounds.height
                        }
                    } else {
                        screenHeight = strongSelf.windowLayout.size.height
                    }
                } else {
                    if let _ = minKeyboardY {
                        screenHeight = strongSelf.windowLayout.size.height
                    } else {
                        if keyboardFrame.minX > 0.0 {
                            screenHeight = UIScreen.main.bounds.height
                        } else {
                            screenHeight = UIScreen.main.bounds.width
                        }
                    }
                }
                
                var keyboardHeight: CGFloat
                if keyboardFrame.isEmpty || keyboardFrame.maxY < screenHeight {
                    if isWindowed || (isTablet && screenHeight - keyboardFrame.maxY < 5.0) {
                        if let minKeyboardY {
                            keyboardFrame.origin.y = minKeyboardY
                        }
                        keyboardHeight = max(0.0, screenHeight - keyboardFrame.minY)
                        if isWindowed && !keyboardHeight.isZero, minKeyboardY == nil {
                            keyboardHeight = max(0.0, keyboardHeight - windowedHeightDifference)
                        }
                    } else {
                        keyboardHeight = 0.0
                    }
                } else {
                    if let minKeyboardY {
                        keyboardFrame.origin.y = minKeyboardY
                    }
                    keyboardHeight = max(0.0, screenHeight - keyboardFrame.minY)
                    if isWindowed && !keyboardHeight.isZero, minKeyboardY == nil {
                        keyboardHeight = max(0.0, keyboardHeight - windowedHeightDifference)
                    }
                }
                
                // A keyboard whose end frame lies at or below the bottom of its screen is hidden. On a rotation UIKit
                // posts the hidden keyboard's frame in the new orientation before this window's layout has its new
                // size, and measuring it against the stale height reported a keyboard that is not there (iPhone Duo
                // folded, portrait to landscape: 678 - 466 = 212pt of bottom inset on every screen). That frame is
                // often zero-height (`{{0, 466}, {678, 0}}`, logged on the simulator), so an empty frame counts too;
                // an all-zero frame has minY 0 and is not caught here.
                if #available(iOSApplicationExtension 16.1, iOS 16.1, *), let screen = notification.object as? UIScreen, let keyboardFrameEnd = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect, keyboardFrameEnd.minY >= screen.bounds.height - 1.0 {
                    keyboardHeight = 0.0
                }
                
                var reappliesLayout = false
                if let keyboardFrameEnd = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect {
                    let screenBounds = (notification.object as? UIScreen)?.bounds ?? UIScreen.main.bounds
                    let firstResponder = getFirstResponderAndAccessoryHeight(strongSelf.hostView.eventView).0
                    let responderHasInputViews = firstResponder?.inputView != nil || firstResponder?.inputAccessoryView != nil
                    let isBar = isHardwareKeyboardBar(keyboardFrame: keyboardFrameEnd, deviceType: strongSelf.deviceMetrics.type, responderHasInputViews: responderHasInputViews)
                    if isBar && !hardwareKeyboardBarLiftsInput(keyboardFrame: keyboardFrameEnd, screenBounds: screenBounds) {
                        keyboardHeight = 0.0
                    }
                    strongSelf.hardwareKeyboardBarInputHeight.keyboardFrameTaken(isHardwareKeyboardBar: isBar, inputHeight: keyboardHeight)
                    reappliesLayout = hardwareKeyboardBarReappliesInputHeight(isHardwareKeyboardBar: isBar, inputHeight: keyboardHeight)
                    let windowSize = strongSelf.windowLayout.size
                    let inputHeight = keyboardHeight
                    keyboardFrameLog(keyboardFrameLogLine(name: notification.name.rawValue, keyboardFrame: keyboardFrameEnd, screenBounds: screenBounds, windowSize: windowSize, isHardwareKeyboardBar: isBar, inputHeight: inputHeight))
                }
                
                var duration: Double = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.0
                if duration > Double.ulpOfOne {
                    if #available(iOS 26.0, *) {
                    } else {
                        duration = 0.5
                    }
                }
                let curve: UInt = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 7
                
                let transitionCurve: ContainedViewLayoutTransitionCurve
                if curve == 7 {
                    transitionCurve = .spring
                } else {
                    transitionCurve = .easeInOut
                }
                
                var transition: ContainedViewLayoutTransition = .animated(duration: duration, curve: transitionCurve)
                
                
                if strongSelf.shouldNotAnimateLikelyKeyboardAutocorrectionSwitch, let inputHeight = strongSelf.windowLayout.inputHeight {
                    if abs(inputHeight - keyboardHeight) <= 44.1 {
                        transition = .immediate
                    }
                }
                
                strongSelf.updateLayout { $0.update(inputHeight: keyboardHeight.isLessThanOrEqualTo(0.0) ? nil : keyboardHeight, transition: transition, overrideTransition: false) }
                if reappliesLayout {
                    strongSelf.reapplyContainerLayout(transition: transition)
                }
            }
        })
        // A text input that ends editing takes the bar with it; checked once the focus has settled, so that a field taking
        // over from another, also a moment later, keeps the bar's height.
        let endEditing: (Notification) -> Void = { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                self?.resetStaleHardwareKeyboardBar(reason: "endEditing", transition: .animated(duration: 0.4, curve: .spring))
            }
        }
        self.textFieldDidEndEditingObserver = NotificationCenter.default.addObserver(forName: UITextField.textDidEndEditingNotification, object: nil, queue: nil, using: endEditing)
        self.textViewDidEndEditingObserver = NotificationCenter.default.addObserver(forName: UITextView.textDidEndEditingNotification, object: nil, queue: nil, using: endEditing)
        self.textInputDidEndEditingObserver = NotificationCenter.default.addObserver(forName: windowTextInputDidEndEditingNotification, object: nil, queue: nil, using: endEditing)
        
        self.keyboardWillHideObserver = NotificationCenter.default.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: nil, using: { [weak self] notification in
            guard let self else {
                return
            }
            let keyboardFrameEnd = (notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? CGRect()
            let screenBounds = (notification.object as? UIScreen)?.bounds ?? UIScreen.main.bounds
            let resetsBar = self.hardwareKeyboardBarInputHeight.keyboardWillHide(keyboardFrame: keyboardFrameEnd, screenBounds: screenBounds) && (self.updatingLayout?.layout ?? self.windowLayout).inputHeight != nil
            keyboardFrameLog("\(notification.name.rawValue) frame=\(keyboardFrameLogDescription(keyboardFrameEnd)) resetsBar=\(resetsBar)")
            if resetsBar {
                var duration: Double = (notification.userInfo?[UIResponder.keyboardAnimationDurationUserInfoKey] as? NSNumber)?.doubleValue ?? 0.0
                if duration > Double.ulpOfOne {
                    if #available(iOS 26.0, *) {
                    } else {
                        duration = 0.5
                    }
                }
                let curve: UInt = (notification.userInfo?[UIResponder.keyboardAnimationCurveUserInfoKey] as? NSNumber)?.uintValue ?? 7
                self.updateLayout { $0.update(inputHeight: nil, transition: .animated(duration: duration, curve: curve == 7 ? .spring : .easeInOut), overrideTransition: false) }
            }
        })
        
        if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
            self.keyboardTypeChangeObserver = NotificationCenter.default.addObserver(forName: UITextInputMode.currentInputModeDidChangeNotification, object: nil, queue: OperationQueue.main, using: { [weak self] notification in
                if let strongSelf = self, let initialInputHeight = strongSelf.windowLayout.inputHeight, let firstResponder = getFirstResponderAndAccessoryHeight(strongSelf.hostView.eventView).0 {
                    if firstResponder.textInputMode?.primaryLanguage != nil {
                        return
                    }
                    
                    strongSelf.keyboardTypeChangeTimer?.invalidate()
                    let timer = SwiftSignalKit.Timer(timeout: 0.1, repeat: false, completion: {
                        if let strongSelf = self, let firstResponder = getFirstResponderAndAccessoryHeight(strongSelf.hostView.eventView).0 {
                            if firstResponder.textInputMode?.primaryLanguage != nil {
                                return
                            }
                            
                            if let keyboardManager = strongSelf.keyboardManager {
                                var updatedKeyboardHeight = keyboardManager.getCurrentKeyboardHeight()
                                if strongSelf.deviceMetrics.type == .tablet, abs(strongSelf.windowLayout.size.height - UIScreen.main.bounds.height) > 41.0 {
                                    updatedKeyboardHeight = max(0.0, updatedKeyboardHeight - 24.0)
                                }
                                if !updatedKeyboardHeight.isEqual(to: initialInputHeight) {
                                    strongSelf.updateLayout({ $0.update(inputHeight: updatedKeyboardHeight, transition: .immediate, overrideTransition: false) })
                                }
                            }
                        }
                    }, queue: Queue.mainQueue())
                    strongSelf.keyboardTypeChangeTimer = timer
                    timer.start()
                }
            })
        }
        
        if #available(iOSApplicationExtension 11.0, iOS 11.0, *) {
            self.voiceOverStatusObserver = NotificationCenter.default.addObserver(forName: UIAccessibility.voiceOverStatusDidChangeNotification, object: nil, queue: OperationQueue.main, using: { [weak self] _ in
                if let strongSelf = self {
                    strongSelf.updateLayout { $0.update(inVoiceOver: isVoiceOverRunningForLayout) }
                }
            })
        }
        
        let recognizer = WindowPanRecognizer(target: self, action: #selector(self.panGesture(_:)))
        recognizer.cancelsTouchesInView = false
        recognizer.delaysTouchesBegan = false
        recognizer.delaysTouchesEnded = false
        recognizer.delegate = self.keyboardGestureRecognizerDelegate
        recognizer.isEnabled = self.deviceMetrics.type == .phone
        recognizer.began = { [weak self] point in
            self?.panGestureBegan(location: point)
        }
        recognizer.moved = { [weak self] point in
            self?.panGestureMoved(location: point)
        }
        recognizer.ended = { [weak self] point, velocity in
            self?.panGestureEnded(location: point, velocity: velocity)
        }
        self.windowPanRecognizer = recognizer
        self.hostView.containerView.addGestureRecognizer(recognizer)
        self.hostView.containerView.addSubview(self.badgeView)
    }
            
    public required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    deinit {
        if let statusBarChangeObserver = self.statusBarChangeObserver {
            NotificationCenter.default.removeObserver(statusBarChangeObserver)
        }
        if let keyboardRotationChangeObserver = self.keyboardRotationChangeObserver {
            NotificationCenter.default.removeObserver(keyboardRotationChangeObserver)
        }
        if let keyboardFrameChangeObserver = self.keyboardFrameChangeObserver {
            NotificationCenter.default.removeObserver(keyboardFrameChangeObserver)
        }
        if let keyboardWillHideObserver = self.keyboardWillHideObserver {
            NotificationCenter.default.removeObserver(keyboardWillHideObserver)
        }
        if let textFieldDidEndEditingObserver = self.textFieldDidEndEditingObserver {
            NotificationCenter.default.removeObserver(textFieldDidEndEditingObserver)
        }
        if let textViewDidEndEditingObserver = self.textViewDidEndEditingObserver {
            NotificationCenter.default.removeObserver(textViewDidEndEditingObserver)
        }
        if let textInputDidEndEditingObserver = self.textInputDidEndEditingObserver {
            NotificationCenter.default.removeObserver(textInputDidEndEditingObserver)
        }
        if let keyboardTypeChangeObserver = self.keyboardTypeChangeObserver {
            NotificationCenter.default.removeObserver(keyboardTypeChangeObserver)
        }
        if let voiceOverStatusObserver = self.voiceOverStatusObserver {
            NotificationCenter.default.removeObserver(voiceOverStatusObserver)
        }
    }
    
    /// Re-derives `deviceMetrics` from the current status bar height.
    ///
    /// `Window1` is constructed before the window is bound to a `UIWindowScene`, so at `init`
    /// time the status bar host has no scene and reports a 0pt status bar. Some devices are
    /// distinguished solely by that height (an iPhone Pro Max in Display Zoom has the same
    /// 375x812 @3x logical screen as an iPhone X and differs only by its 47pt status bar), so
    /// the initial capture can resolve the wrong device. The host must have its scene bound
    /// before this is called.
    ///
    /// This only reassigns `deviceMetrics`; it does not refresh the window layout or trigger a
    /// layout pass — the first real layout pass picks the new metrics up.
    public func updateDeviceMetrics() {
        self.deviceMetrics = DeviceMetrics(windowScreenSize: UIScreen.main.bounds.size, scale: UIScreen.main.scale, statusBarHeight: self.statusBarHost?.statusBarFrame.height ?? 0.0, onScreenNavigationHeight: self.hostView.onScreenNavigationHeight)
    }

    private var forceBadgeHidden = true
    public func setForceBadgeHidden(_ hidden: Bool) {
        guard hidden != self.forceBadgeHidden else {
            return
        }
        self.forceBadgeHidden = hidden
        self.updateBadgeVisibility()
    }
    
    private var proximityDimController: CustomDimController?
    public func setProximityDimHidden(_ hidden: Bool) {
        if !hidden {
            if self.proximityDimController == nil {
                let proximityDimController = CustomDimController(navigationBarPresentationData: nil)
                self.proximityDimController = proximityDimController
                (self.viewController as? NavigationController)?.presentOverlay(controller: proximityDimController, inGlobal: true, blockInteraction: false)
            }
        } else if let proximityDimController = self.proximityDimController {
            self.proximityDimController = nil
            proximityDimController.dismiss()
        }
    }
    
    private func updateBadgeVisibility() {
        let badgeIsHidden = !self.deviceMetrics.showAppBadge || self.forceBadgeHidden || self.windowLayout.size.width > self.windowLayout.size.height
        if badgeIsHidden != self.badgeView.isHidden && !badgeIsHidden {
            Queue.mainQueue().after(0.4) {
                let badgeShouldBeHidden = !self.deviceMetrics.showAppBadge || self.forceBadgeHidden || self.windowLayout.size.width > self.windowLayout.size.height
                if badgeShouldBeHidden == badgeIsHidden {
                    self.badgeView.isHidden = badgeIsHidden
                }
            }
        } else {
            self.badgeView.isHidden = badgeIsHidden
        }
    }
    
    public func setForceInCallStatusBar(_ forceInCallStatusBarText: String?, transition: ContainedViewLayoutTransition = .animated(duration: 0.3, curve: .easeInOut)) {
        if self.forceInCallStatusBarText != forceInCallStatusBarText {
            self.forceInCallStatusBarText = forceInCallStatusBarText
            
            self.updateLayout { $0.update(forceInCallStatusBarText: self.forceInCallStatusBarText, transition: transition, overrideTransition: true) }
            
            self.invalidateTracingStatusBars()
        }
    }
    
    private func invalidateTracingStatusBars() {
        self.tracingStatusBarsInvalidated = true
        self.hostView.eventView.setNeedsLayout()
    }
    
    public func invalidateDeferScreenEdgeGestures() {
        self.shouldUpdateDeferScreenEdgeGestures = true
        self.hostView.eventView.setNeedsLayout()
    }
    
    public func invalidatePrefersOnScreenNavigationHidden() {
        self.shouldInvalidatePrefersOnScreenNavigationHidden = true
        self.hostView.eventView.setNeedsLayout()
    }
    
    public func invalidateSupportedOrientations() {
        self.shouldInvalidateSupportedOrientations = true
        self.hostView.eventView.setNeedsLayout()
    }
    
    public func cancelInteractiveKeyboardGestures() {
        self.windowPanRecognizer?.isEnabled = false
        self.windowPanRecognizer?.isEnabled = true
        
        if self.windowLayout.upperKeyboardInputPositionBound != nil {
            self.updateLayout {
                $0.update(upperKeyboardInputPositionBound: nil, transition: .animated(duration: 0.25, curve: .spring), overrideTransition: false)
            }
        }
        
        // The re-enable above cancels the recognizer, which can run `panGestureEnded` and latch a
        // dismissal that the `upperKeyboardInputPositionBound: nil` update just undid. Clear it so a
        // keyboard that is staying put never suppresses a list's momentum.
        self.dismissedKeyboardByCurrentGestureValue = false
        
        if self.keyboardGestureBeginLocation != nil {
            self.keyboardGestureBeginLocation = nil
        }
    }
    
    public func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if self.isInteractionBlocked {
            return nil
        }
                
        if let result = self.topPresentationContext.hitTest(view: self.hostView.containerView, point: point, with: event) {
            return result
        }
        
        if let coveringView = self.coveringView, !coveringView.isHidden, coveringView.superview != nil, coveringView.frame.contains(point) {
            return coveringView.hitTest(point, with: event)
        }
        
        for view in self.hostView.eventView.subviews.reversed() {
            let classString = NSStringFromClass(type(of: view))
            
            // The system edit menu is inserted as a top-level subview of the window (== eventView) and must
            // be hit-tested here, otherwise its touches fall through to the content below. Pre-iOS-16 this is
            // a `UICalloutBar`/`...ContextMenuContainerView`; on iOS 16+ `UIEditMenuInteraction` hosts it in a
            // `_UIEditMenuContainerView` (matched via "EditMenu"). Without the iOS-16 case, tapping any item
            // in a UIEditMenuInteraction menu does nothing and the tap passes through to the content.
            if classString == "UITransitionView" || classString.contains("ContextMenuContainerView") || classString.contains("EditMenu") {
                if let result = view.hitTest(point, with: event) {
                    return result
                }
            }
        }
        
        if let result = self.overlayPresentationContext.hitTest(point, with: event) {
            return result
        }
        
        for controller in self._topLevelOverlayControllers.reversed() {
            if let result = controller.view.hitTest(point, with: event) {
                return result
            }
        }
        
        if let result = self.presentationContext.hitTest(view: self.hostView.containerView, point: point, with: event) {
            return result
        }
        return self.viewController?.view.hitTest(point, with: event)
    }
    
    func updateSize(_ value: CGSize, duration: Double, orientation: UIInterfaceOrientation) {
        let transition: ContainedViewLayoutTransition
        if !duration.isZero {
            transition = .animated(duration: duration, curve: .easeInOut)
        } else {
            transition = .immediate
        }
        if DeviceMetrics.hasMultipleDisplays {
            // A rotation or a fold: the system's report is transitional for a while, and once it has settled its sizes
            // replace the table's, even if no layout pass follows.
            iPhoneDuoPostureWillChange()
            DispatchQueue.main.asyncAfter(deadline: .now() + iPhoneDuoSystemReportSettleDelay + 0.05, execute: { [weak self] in
                self?.updateSystemInsets()
            })
        }
        self.updateLayout { $0.update(size: value, metrics: layoutMetricsForWindowSize(size: value, orientation: orientation), reservedArea: windowReservedArea(hostView: self.hostView, deviceMetrics: self.deviceMetrics, windowSize: value, orientation: self.hostView.currentInterfaceOrientation(), shownStatusBarReports: self.shownStatusBarReports), forceInCallStatusBarText: self.forceInCallStatusBarText, transition: transition, overrideTransition: true) }
        if let statusBarHost = self.statusBarHost, !statusBarHost.isApplicationInForeground {
            self.layoutSubviews(force: true)
        }
    }
    
    /// Moving between displays, or a change of the titlebar or system bars, can change
    /// the window's safe area without changing its size, and inside a size transition the new insets
    /// are only known once UIKit reports them, after `updateSize`. Folding the update into the pending
    /// layout keeps the transition an in-flight size change already chose.
    private func updateSystemInsets() {
        let current = self.updatingLayout?.layout ?? self.windowLayout
        guard current.reservedArea.hasSystemTitlebar || DeviceMetrics.hasMultipleDisplays else {
            return
        }
        // This also runs from the window's own `layoutSubviews`. While a rotation defers the commit,
        // `updateLayout` re-dirties the window for any pending layout, even an unchanged one, and
        // Core Animation re-runs layout inside the same transaction, so the rotation never ends
        // (measured: a 100% CPU hang on unfolding iPhone Duo). Only a real change may touch it.
        let size = current.size
        let reservedArea = windowReservedArea(hostView: self.hostView, deviceMetrics: self.deviceMetrics, windowSize: size, orientation: self.hostView.currentInterfaceOrientation(), shownStatusBarReports: self.shownStatusBarReports)
        let onScreenNavigationHeight = windowOnScreenNavigationHeight(hostView: self.hostView, deviceMetrics: self.deviceMetrics, isLandscape: size.width > size.height)
        if reservedArea == current.reservedArea && onScreenNavigationHeight == current.onScreenNavigationHeight {
            return
        }
        // The fold turning active or inactive (the hinge crossing its threshold) moves the split view's
        // divider onto or off the hinge; that one change is animated, but only when no update is
        // pending: `UpdatingLayout.update` replaces a pending `.immediate` transition even without
        // `overrideTransition`, which would turn an unfold's immediate size change into a spring.
        let onlyDivisionChanged = self.updatingLayout == nil && reservedArea.safeInsets == current.reservedArea.safeInsets && reservedArea.reservedCorners == current.reservedArea.reservedCorners && onScreenNavigationHeight == current.onScreenNavigationHeight
        let transition: ContainedViewLayoutTransition = onlyDivisionChanged ? .animated(duration: 0.3, curve: .spring) : .immediate
        self.updateLayout { layout in
            layout.update(reservedArea: reservedArea, transition: transition, overrideTransition: false)
            layout.update(onScreenNavigationHeight: onScreenNavigationHeight, transition: transition, overrideTransition: false)
        }
    }
    
    /// Multi-display devices only: the status bar height of the display the window is on. See
    /// `visibleStatusBarHeights`; with no visible measurement yet for this display and orientation,
    /// falls back to the system's top safe-area inset.
    private func systemStatusBarHeight() -> CGFloat? {
        let frameHeight = self.statusBarHost?.statusBarFrame.height ?? 0.0
        let screenSize = self.hostView.currentScreenSize
        if frameHeight > 0.0 {
            if let screenSize {
                self.visibleStatusBarHeights[ScreenBoundsKey(screenSize)] = frameHeight
            }
            return frameHeight
        }
        if let screenSize, let height = self.visibleStatusBarHeights[ScreenBoundsKey(screenSize)] {
            return height
        }
        let topInset = self.hostView.systemSafeAreaInsets.top
        return topInset > 0.0 ? topInset : nil
    }
    
    private var _rootController: ContainableController?
    public var viewController: ContainableController? {
        get {
            return _rootController
        }
        set(value) {
            if let rootController = self._rootController {
                rootController.view.removeFromSuperview()
            }
            self._rootController = value
            // The screens replaced may have held the text input the bar was shown for: the new ones start without its
            // height. (After login the authorization screens stay presented over the new root for a moment, their code
            // field still first responder; its end of editing clears the height then.)
            self.resetStaleHardwareKeyboardBar(reason: "rootController", transition: .immediate)
            DispatchQueue.main.async { [weak self] in
                self?.resetStaleHardwareKeyboardBar(reason: "rootController", transition: .immediate)
            }
            
            if let rootController = self._rootController {
                if let rootController = rootController as? NavigationController {
                    rootController.statusBarHost = self.statusBarHost
                    rootController.updateSupportedOrientations = { [weak self] in
                        guard let strongSelf = self else {
                            return
                        }
                        
                        var supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .all)
                        let orientationToLock: UIInterfaceOrientationMask
                        if strongSelf.windowLayout.size.width < strongSelf.windowLayout.size.height {
                            orientationToLock = .portrait
                        } else {
                            orientationToLock = .landscape
                        }
                        if let _rootController = strongSelf._rootController {
                            supportedOrientations = supportedOrientations.intersection(_rootController.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
                        }
                        supportedOrientations = supportedOrientations.intersection(strongSelf.presentationContext.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
                        supportedOrientations = supportedOrientations.intersection(strongSelf.overlayPresentationContext.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
                        
                        var resolvedOrientations: UIInterfaceOrientationMask
                        switch strongSelf.windowLayout.metrics.widthClass {
                        case .regular:
                            resolvedOrientations = supportedOrientations.regularSize
                        case .compact:
                            resolvedOrientations = supportedOrientations.compactSize
                        }
                        if resolvedOrientations.isEmpty {
                            resolvedOrientations = [.portrait]
                        }
                        strongSelf.hostView.updateSupportedInterfaceOrientations(resolvedOrientations)
                    }
                    rootController.updateStatusBar = { [weak self] transition in
                        guard let self else {
                            return
                        }
                        self.updateStatusBar(transition: transition)
                    }
                    rootController.keyboardViewManager = self.keyboardViewManager
                    rootController.inCallNavigate = { [weak self] in
                        self?.inCallNavigate?()
                    }
                }
                
                self.hostView.containerView.insertSubview(rootController.view, at: 0)
                // A root installed under an opaque cover (the SIM-binding block shown at launch, before the account's
                // root) is hidden from VoiceOver as the one it replaces was: the cover's own change has already passed.
                rootController.displayNode.accessibilityElementsHidden = self.presentationContext.hasOpaqueOverlay || self.topPresentationContext.hasOpaqueOverlay
                if !self.windowLayout.size.width.isZero && !self.windowLayout.size.height.isZero {
                    rootController.displayNode.frame = CGRect(origin: CGPoint(), size: self.windowLayout.size)
                    rootController.containerLayoutUpdated(containedLayoutForWindowLayout(self.windowLayout, deviceMetrics: self.deviceMetrics), transition: .immediate)
                }
            }
            
            self.hostView.eventView.setNeedsLayout()
        }
    }
    
    private var _topLevelOverlayControllers: [ContainableController] = []
    public var topLevelOverlayControllers: [ContainableController] {
        get {
            return _topLevelOverlayControllers
        }
        set(value) {
            for controller in self._topLevelOverlayControllers {
                if let controller = controller as? ViewController {
                    controller.statusBar.alphaUpdated = nil
                }
                controller.view.removeFromSuperview()
            }
            self._topLevelOverlayControllers = value
            
            let layout = containedLayoutForWindowLayout(self.windowLayout, deviceMetrics: self.deviceMetrics)
            for controller in self._topLevelOverlayControllers {
                controller.displayNode.frame = CGRect(origin: CGPoint(), size: self.windowLayout.size)
                controller.containerLayoutUpdated(layout, transition: .immediate)
                
                if let coveringView = self.coveringView {
                    self.hostView.containerView.insertSubview(controller.view, belowSubview: coveringView)
                } else {
                    self.hostView.containerView.insertSubview(controller.view, belowSubview: self.badgeView)
                }
                
                if let controller = controller as? ViewController {
                    controller.statusBar.alphaUpdated = { [weak self] transition in
                        guard let strongSelf = self, let navigationController = strongSelf._rootController as? NavigationController else {
                            return
                        }
                        var isStatusBarHidden: Bool = false
                        for controller in strongSelf._topLevelOverlayControllers {
                            if let controller = controller as? ViewController {
                                if case .Hide = controller.statusBar.statusBarStyle {
                                    isStatusBarHidden = true
                                }
                            }
                        }
                        
                        navigationController.updateExternalStatusBarHidden(isStatusBarHidden, transition: .animated(duration: 0.3, curve: .easeInOut))
                    }
                }
            }
        }
    }
    
    public var coveringView: WindowCoveringView? {
        didSet {
            if self.coveringView !== oldValue {
                if let oldValue = oldValue {
                    oldValue.layer.allowsGroupOpacity = true
                    oldValue.layer.animateAlpha(from: 1.0, to: 0.0, duration: 0.2, removeOnCompletion: false, completion: { [weak oldValue] _ in
                        oldValue?.removeFromSuperview()
                    })
                }
                if let coveringView = self.coveringView {
                    coveringView.layer.removeAnimation(forKey: "opacity")
                    coveringView.layer.allowsGroupOpacity = false
                    coveringView.alpha = 1.0
                    if let controller = self.topPresentationContext.controllers.first {
                        self.hostView.containerView.insertSubview(coveringView, belowSubview: controller.0.displayNode.view)
                    } else {
                        self.hostView.containerView.insertSubview(coveringView, belowSubview: self.badgeView)
                    }
                    if !self.windowLayout.size.width.isZero {
                        coveringView.frame = CGRect(origin: CGPoint(), size: self.windowLayout.size)
                        coveringView.updateLayout(self.windowLayout.size)
                    }
                }
            }
        }
    }
    
    private func updateStatusBar(transition: ContainedViewLayoutTransition) {
        var style: UIStatusBarStyle = .default
        var isHidden = false
        
        if let rootController = self._rootController as? NavigationController {
            let statusBar = rootController.statusBar
            style = statusBar.style
            isHidden = statusBar.isHidden
        }
        
        if let statusBar = self.presentationContext.statusBar {
            style = statusBar.style
            isHidden = statusBar.isHidden
        }
        
        if let statusBar = self.topPresentationContext.statusBar {
            style = statusBar.style
            isHidden = statusBar.isHidden
        }
        
        // Before the host applies it: the safe-area change that follows must find the layout keeping the shown report.
        // Noted on every device; only multi-display devices read it.
        if self.shownStatusBarReports.updateStatusBarHidden(isHidden, time: CACurrentMediaTime()), DeviceMetrics.hasMultipleDisplays {
            // Shown again: the system's report trails the status bar by a layout pass; read it once it has settled.
            DispatchQueue.main.asyncAfter(deadline: .now() + iPhoneDuoShownStatusBarSettleDelay + 0.05, execute: { [weak self] in
                self?.updateSystemInsets()
            })
        }
        self.hostView.updateStatusBar(style, isHidden, transition)
    }
    
    private func layoutSubviews(force: Bool) {
        if self.tracingStatusBarsInvalidated, let _ = keyboardManager {
            self.tracingStatusBarsInvalidated = false
            
            var supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .all)
            let orientationToLock: UIInterfaceOrientationMask
            if self.windowLayout.size.width < self.windowLayout.size.height {
                orientationToLock = .portrait
            } else {
                orientationToLock = .landscape
            }
            if let _rootController = self._rootController {
                supportedOrientations = supportedOrientations.intersection(_rootController.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
            }
            supportedOrientations = supportedOrientations.intersection(self.presentationContext.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
            supportedOrientations = supportedOrientations.intersection(self.overlayPresentationContext.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
            
            var resolvedOrientations: UIInterfaceOrientationMask
            switch self.windowLayout.metrics.widthClass {
                case .regular:
                    resolvedOrientations = supportedOrientations.regularSize
                case .compact:
                    resolvedOrientations = supportedOrientations.compactSize
            }
            if resolvedOrientations.isEmpty {
                resolvedOrientations = [.portrait]
            }
            self.hostView.updateSupportedInterfaceOrientations(resolvedOrientations)
            
            self.hostView.updateDeferScreenEdgeGestures(self.collectScreenEdgeGestures())
            self.hostView.updatePrefersOnScreenNavigationHidden(self.collectPrefersOnScreenNavigationHidden())
            
            self.shouldUpdateDeferScreenEdgeGestures = false
            self.shouldInvalidatePrefersOnScreenNavigationHidden = false
            self.shouldInvalidateSupportedOrientations = false
        } else if self.shouldUpdateDeferScreenEdgeGestures || self.shouldInvalidatePrefersOnScreenNavigationHidden || self.shouldInvalidateSupportedOrientations {
            self.hostView.updateDeferScreenEdgeGestures(self.collectScreenEdgeGestures())
            self.hostView.updatePrefersOnScreenNavigationHidden(self.collectPrefersOnScreenNavigationHidden())
            
            self.shouldUpdateDeferScreenEdgeGestures = false
            self.shouldInvalidatePrefersOnScreenNavigationHidden = false
            
            if self.shouldInvalidateSupportedOrientations {
                var supportedOrientations = ViewControllerSupportedOrientations(regularSize: .all, compactSize: .all)
                let orientationToLock: UIInterfaceOrientationMask
                if self.windowLayout.size.width < self.windowLayout.size.height {
                    orientationToLock = .portrait
                } else {
                    orientationToLock = .landscape
                }
                if let _rootController = self._rootController {
                    supportedOrientations = supportedOrientations.intersection(_rootController.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
                }
                supportedOrientations = supportedOrientations.intersection(self.presentationContext.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
                supportedOrientations = supportedOrientations.intersection(self.overlayPresentationContext.combinedSupportedOrientations(currentOrientationToLock: orientationToLock))
                
                var resolvedOrientations: UIInterfaceOrientationMask
                switch self.windowLayout.metrics.widthClass {
                    case .regular:
                        resolvedOrientations = supportedOrientations.regularSize
                    case .compact:
                        resolvedOrientations = supportedOrientations.compactSize
                }
                if resolvedOrientations.isEmpty {
                    resolvedOrientations = [.portrait]
                }
                self.hostView.updateSupportedInterfaceOrientations(resolvedOrientations)
                
                self.shouldInvalidateSupportedOrientations = false
            }
        }
        
        if force {
            self.commitUpdatingLayout()
        } else if !UIWindow.isDeviceRotating() {
            if !self.hostView.isUpdatingOrientationLayout {
                self.commitUpdatingLayout()
            } else {
                self.addPostUpdateToInterfaceOrientationBlock(f: { [weak self] in
                    if let strongSelf = self {
                        strongSelf.hostView.eventView.setNeedsLayout()
                    }
                })
            }
        } else {
            UIWindow.addPostDeviceOrientationDidChange({ [weak self] in
                if let strongSelf = self {
                    strongSelf.hostView.eventView.setNeedsLayout()
                }
            })
        }
    }
    
    var postUpdateToInterfaceOrientationBlocks: [() -> Void] = []
    
    private func updateToInterfaceOrientation(_ orientation: UIInterfaceOrientation) {
        let blocks = self.postUpdateToInterfaceOrientationBlocks
        self.postUpdateToInterfaceOrientationBlocks = []
        for f in blocks {
            f()
        }
        self._rootController?.updateToInterfaceOrientation(orientation)
        self.presentationContext.updateToInterfaceOrientation(orientation)
        self.overlayPresentationContext.updateToInterfaceOrientation(orientation)
        
         self.topPresentationContext.updateToInterfaceOrientation(orientation)
        
        for controller in self.topLevelOverlayControllers {
            controller.updateToInterfaceOrientation(orientation)
        }
    }
    
    public func addPostUpdateToInterfaceOrientationBlock(f: @escaping () -> Void) {
        postUpdateToInterfaceOrientationBlocks.append(f)
    }
    
    private func updateLayout(_ update: (inout UpdatingLayout) -> ()) {
        if self.updatingLayout == nil {
            var updatingLayout = UpdatingLayout(layout: self.windowLayout, transition: .immediate)
            update(&updatingLayout)
            if updatingLayout.layout != self.windowLayout {
                self.updatingLayout = updatingLayout
                self.hostView.eventView.setNeedsLayout()
            }
        } else {
            update(&self.updatingLayout!)
            self.hostView.eventView.setNeedsLayout()
        }
    }
    
    private var isFirstLayout = true
    
    // Whether a view in any of the app's windows is first responder: the window's, its scene's other windows, and the
    // keyboard's window, where global overlays move while a keyboard is up.
    private func windowHasFirstResponder() -> Bool {
        var rootViews: [UIView] = []
        if let window = self.hostView.eventView.window {
            rootViews.append(window)
            if let sceneWindows = window.windowScene?.windows {
                rootViews.append(contentsOf: sceneWindows.filter { $0 !== window && !$0.isHidden })
            }
        } else {
            rootViews.append(self.hostView.eventView)
        }
        if let keyboardWindow = self.statusBarHost?.keyboardWindow, !rootViews.contains(where: { $0 === keyboardWindow }) {
            rootViews.append(keyboardWindow)
        }
        return rootViews.contains(where: { getFirstResponderAndAccessoryHeight($0).0 != nil })
    }
    
    // Takes away an input height that is a hardware-keyboard bar no text input can be showing
    // (`tabletInputHeightIsStaleHardwareKeyboardBar`), for every screen at once.
    private func resetStaleHardwareKeyboardBar(reason: String, transition: ContainedViewLayoutTransition) {
        let inputHeight = (self.updatingLayout?.layout ?? self.windowLayout).inputHeight
        // The height alone first (no first responder assumed), the view-tree walk only once it can be the bar's.
        guard let inputHeight, tabletInputHeightIsStaleHardwareKeyboardBar(deviceType: self.deviceMetrics.type, inputHeight: inputHeight, hasFirstResponder: false), !self.windowHasFirstResponder() else {
            return
        }
        keyboardFrameLog("\(reason) resets stale bar inputHeight=\(inputHeight)")
        self.hardwareKeyboardBarInputHeight.reset()
        self.updateLayout { $0.update(inputHeight: nil, transition: transition, overrideTransition: false) }
    }
    
    // Passes the window's layout down again with the next commit, also when it is unchanged.
    private func reapplyContainerLayout(transition: ContainedViewLayoutTransition) {
        self.reappliesContainerLayout = true
        if self.updatingLayout == nil {
            self.updatingLayout = UpdatingLayout(layout: self.windowLayout, transition: transition)
        }
        self.hostView.eventView.setNeedsLayout()
    }
    
    private func commitUpdatingLayout() {
        if let updatingLayout = self.updatingLayout {
            self.updatingLayout = nil
            let reapplies = self.reappliesContainerLayout
            self.reappliesContainerLayout = false
            if updatingLayout.layout != self.windowLayout || self.isFirstLayout || reapplies {
                self.isFirstLayout = false
                
                let boundsSize = updatingLayout.layout.size
                let isLandscape = boundsSize.width > boundsSize.height
                var statusBarHeight: CGFloat?
                if DeviceMetrics.hasMultipleDisplays {
                    statusBarHeight = iPhoneDuoStatusBarHeight(systemHeight: self.statusBarHost != nil ? self.systemStatusBarHeight() : nil, safeInsetTop: updatingLayout.layout.reservedArea.safeInsets.top)
                } else {
                    statusBarHeight = self.deviceMetrics.statusBarHeight(for: boundsSize)
                    if let statusBarHeightValue = statusBarHeight, let statusBarHost = self.statusBarHost {
                        statusBarHeight = max(statusBarHeightValue, statusBarHost.statusBarFrame.size.height)
                    } else {
                        statusBarHeight = nil
                    }
                }
                
                if self.deviceMetrics.type == .tablet, let onScreenNavigationHeight = self.hostView.onScreenNavigationHeight, onScreenNavigationHeight != self.deviceMetrics.onScreenNavigationHeight(inLandscape: false, systemOnScreenNavigationHeight: self.hostView.onScreenNavigationHeight) {
                    self.deviceMetrics = DeviceMetrics(windowScreenSize: UIScreen.main.bounds.size, scale: UIScreen.main.scale, statusBarHeight: statusBarHeight ?? 0.0, onScreenNavigationHeight: onScreenNavigationHeight)
                }
                
                let statusBarWasHidden = self.statusBarHidden
                if statusBarHiddenInLandscape && isLandscape {
                    statusBarHeight = nil
                    self.statusBarHidden = true
                } else {
                    self.statusBarHidden = false
                }
                if self.statusBarHidden != statusBarWasHidden {
                    self.tracingStatusBarsInvalidated = true
                    self.hostView.eventView.setNeedsLayout()
                }
                let previousInputOffset = inputHeightOffsetForLayout(self.windowLayout)
                
                self.windowLayout = WindowLayout(size: updatingLayout.layout.size, metrics: layoutMetricsForWindowSize(size: updatingLayout.layout.size, orientation: updatingLayout.layout.metrics.orientation), statusBarHeight: statusBarHeight, forceInCallStatusBarText: updatingLayout.layout.forceInCallStatusBarText, inputHeight: updatingLayout.layout.inputHeight, reservedArea: updatingLayout.layout.reservedArea, onScreenNavigationHeight: windowOnScreenNavigationHeight(hostView: self.hostView, deviceMetrics: self.deviceMetrics, isLandscape: isLandscape), upperKeyboardInputPositionBound: updatingLayout.layout.upperKeyboardInputPositionBound, inVoiceOver: updatingLayout.layout.inVoiceOver)
                
                let childLayout = containedLayoutForWindowLayout(self.windowLayout, deviceMetrics: self.deviceMetrics)
                let childLayoutUpdated = self.updatedContainerLayout != childLayout || reapplies
                self.updatedContainerLayout = childLayout
                
                if childLayoutUpdated {
                    var rootLayout = childLayout
                    let rootTransition = updatingLayout.transition
                    if self.presentationContext.isCurrentlyOpaque {
                        rootLayout.inputHeight = nil
                    }
                    if let rootController = self._rootController {
                        rootTransition.updateFrame(node: rootController.displayNode, frame: CGRect(origin: CGPoint(), size: self.windowLayout.size))
                        rootController.containerLayoutUpdated(rootLayout, transition: rootTransition)
                    }
                    self.presentationContext.containerLayoutUpdated(childLayout, transition: updatingLayout.transition)
                    self.overlayPresentationContext.containerLayoutUpdated(childLayout, transition: updatingLayout.transition)
                    
                    self.topPresentationContext.containerLayoutUpdated(childLayout, transition: updatingLayout.transition)
                
                    for controller in self.topLevelOverlayControllers {
                        updatingLayout.transition.updateFrame(node: controller.displayNode, frame: CGRect(origin: CGPoint(), size: self.windowLayout.size))
                        controller.containerLayoutUpdated(childLayout, transition: updatingLayout.transition)
                    }
                }
                
                let updatedInputOffset = inputHeightOffsetForLayout(self.windowLayout)
                if !previousInputOffset.isEqual(to: updatedInputOffset) {
                    let hide = updatingLayout.transition.isAnimated && updatingLayout.layout.upperKeyboardInputPositionBound == updatingLayout.layout.size.height
                    if hide {
                        print("hide with \(updatingLayout.transition)")
                    }
                    self.keyboardManager?.updateInteractiveInputOffset(updatedInputOffset, transition: updatingLayout.transition, completion: { [weak self] in
                        if let strongSelf = self, hide {
                            strongSelf.updateLayout {
                                $0.update(upperKeyboardInputPositionBound: nil, transition: .immediate, overrideTransition: false)
                            }
                            strongSelf.hostView.eventView.endEditing(true)
                        }
                    })
                }
                
                if let coveringView = self.coveringView {
                    coveringView.frame = CGRect(origin: CGPoint(), size: self.windowLayout.size)
                    coveringView.updateLayout(self.windowLayout.size)
                }
                
                if let image = self.badgeView.image {
                    self.updateBadgeVisibility()
                    self.badgeView.frame = CGRect(origin: CGPoint(x: floorToScreenPixels((self.windowLayout.size.width - image.size.width) / 2.0), y: 5.0), size: image.size)
                }
            }
        }
    }
    
    public func present(_ controller: ContainableController, on level: PresentationSurfaceLevel, blockInteraction: Bool = false, completion: @escaping () -> Void = {}) {
        if level.rawValue <= 3, let controller = controller as? ViewController {
            for presentedController in self.presentationContext.controllers.reversed() {
                if let navigationController = presentedController.0 as? NavigationController {
                    navigationController.presentOverlay(controller: controller, inGlobal: false, blockInteraction: blockInteraction)
                    return
                }
            }
            
            if let navigationController = self._rootController as? NavigationController {
                navigationController.presentOverlay(controller: controller, inGlobal: false, blockInteraction: blockInteraction)
            } else {
                self.presentationContext.present(controller, on: level, blockInteraction: blockInteraction, completion: completion)
            }
        } else {
            if let controller = controller as? ViewController, controller.presentedOverCoveringView {
                self.topPresentationContext.present(controller, on: level, completion: completion)
            } else if let controller = controller as? NavigationController, controller.presentedOverCoveringView {
                self.topPresentationContext.present(controller, on: level, completion: completion)
            } else {
                self.presentationContext.present(controller, on: level, blockInteraction: blockInteraction, completion: completion)
            }
        }
    }
    
    public func presentInGlobalOverlay(_ controller: ContainableController) {
        if let controller = controller as? ViewController {
            if let navigationController = self._rootController as? NavigationController {
                navigationController.presentOverlay(controller: controller, inGlobal: true)
                return
            }
        }
        self.overlayPresentationContext.present(controller)
    }
    
    public func addGlobalPortalHostView(sourceView: PortalSourceView) {
        self.overlayPresentationContext.addGlobalPortalHostView(sourceView: sourceView)
    }
    
    public func presentNative(_ controller: UIViewController) {
        if let nativeController = self.hostView.nativeController?() {
            nativeController.present(controller, animated: true, completion: nil)
        }
    }
    
    private func panGestureBegan(location: CGPoint) {
        // A new touch sequence: whatever the previous one did to the keyboard is no longer "current".
        // Cleared BEFORE the guards below, so a sequence that never becomes a keyboard drag still
        // clears a `true` left by the one before it.
        self.dismissedKeyboardByCurrentGestureValue = false
        
        if self.windowLayout.upperKeyboardInputPositionBound != nil {
            return
        }
        
        let keyboardGestureBeginLocation = location
        let view = self.hostView.containerView
        let (firstResponder, accessoryHeight) = getFirstResponderAndAccessoryHeight(view)
        if let inputHeight = self.windowLayout.inputHeight, !inputHeight.isZero, keyboardGestureBeginLocation.y < self.windowLayout.size.height - inputHeight - (accessoryHeight ?? 0.0) {
            var enableGesture = true
            if let view = self.hostView.containerView.hitTest(location, with: nil) {
                if doesViewTreeDisableInteractiveTransitionGestureRecognizer(view, keyboardOnly: true) {
                    enableGesture = false
                }
            }
            if enableGesture, let _ = firstResponder {
                self.keyboardGestureBeginLocation = keyboardGestureBeginLocation
                self.keyboardGestureAccessoryHeight = accessoryHeight
            }
        }
    }
    
    private func panGestureMoved(location: CGPoint) {
        if let keyboardGestureBeginLocation = self.keyboardGestureBeginLocation {
            let currentLocation = location
            let deltaY = keyboardGestureBeginLocation.y - location.y
            if deltaY * deltaY >= 3.0 * 3.0 || self.windowLayout.upperKeyboardInputPositionBound != nil {
                self.updateLayout {
                    $0.update(upperKeyboardInputPositionBound: currentLocation.y + (self.keyboardGestureAccessoryHeight ?? 0.0), transition: .immediate, overrideTransition: false)
                }
            }
        }
    }
    
    public func simulateKeyboardDismiss(transition: ContainedViewLayoutTransition) {
        var simulate = false
        for controller in self.overlayPresentationContext.controllers {
            if controller.isViewLoaded {
                if controller.view.window != self.hostView.containerView.window {
                    simulate = true
                    break
                }
            }
        }
        if simulate {
            self.updateLayout {
                $0.update(upperKeyboardInputPositionBound: self.windowLayout.size.height, transition: transition, overrideTransition: false)
            }
        } else {
            self.hostView.containerView.findFirstResponder()?.resignFirstResponder()
        }
    }
    
    private func panGestureEnded(location: CGPoint, velocity: CGPoint?) {
        if self.keyboardGestureBeginLocation == nil {
            return
        }
        
        self.keyboardGestureBeginLocation = nil
        let currentLocation = location
        
        let accessoryHeight = (self.keyboardGestureAccessoryHeight ?? 0.0)
        
        var canDismiss = false
        if let upperKeyboardInputPositionBound = self.windowLayout.upperKeyboardInputPositionBound, upperKeyboardInputPositionBound >= self.windowLayout.size.height - accessoryHeight {
            canDismiss = true
        } else if let velocity = velocity, velocity.y > 100.0 {
            canDismiss = true
        }
        
        if canDismiss, let inputHeight = self.windowLayout.inputHeight, currentLocation.y + (self.keyboardGestureAccessoryHeight ?? 0.0) > self.windowLayout.size.height - inputHeight {
            // This release spent the finger's downward motion on the keyboard. Published for the
            // duration of the touch sequence so a scroll view released by the SAME finger — its pan
            // reports `.ended` later, in action dispatch — can decline to also fling its content.
            self.dismissedKeyboardByCurrentGestureValue = true
            
            let springDuration: CGFloat
            if #available(iOS 26.0, *) {
                springDuration = 0.3832
            } else {
                springDuration = 0.25
            }
            self.updateLayout {
                $0.update(upperKeyboardInputPositionBound: self.windowLayout.size.height, transition: .animated(duration: springDuration, curve: .spring), overrideTransition: false)
            }
        } else {
            self.updateLayout {
                $0.update(upperKeyboardInputPositionBound: nil, transition: .animated(duration: 0.25, curve: .spring), overrideTransition: false)
            }
        }
    }
    
    @objc func panGesture(_ recognizer: WindowPanRecognizer) {
        switch recognizer.state {
            case .began:
                self.panGestureBegan(location: recognizer.location(in: recognizer.view))
            case .changed:
                self.panGestureMoved(location: recognizer.location(in: recognizer.view))
            case .ended:
                self.panGestureEnded(location: recognizer.location(in: recognizer.view), velocity: recognizer.velocity(in: recognizer.view))
            case .cancelled:
                self.panGestureEnded(location: recognizer.location(in: recognizer.view), velocity: nil)
            default:
                break
        }
    }
    
    private func collectScreenEdgeGestures() -> UIRectEdge {
        var edges: UIRectEdge = []
        if let navigationController = self._rootController as? NavigationController, let overlayController = navigationController.topOverlayController {
            edges = edges.union(overlayController.deferScreenEdgeGestures)
        }
        edges = edges.union(self.presentationContext.combinedDeferScreenEdgeGestures())
        
        for controller in self.topLevelOverlayControllers {
            if let controller = controller as? ViewController {
                edges = edges.union(controller.deferScreenEdgeGestures)
            }
        }
        
        return edges
    }
    
    private func collectPrefersOnScreenNavigationHidden() -> Bool {
        var hidden = false
        if let navigationController = self._rootController as? NavigationController, let overlayController = navigationController.topOverlayController {
            hidden = hidden || overlayController.prefersOnScreenNavigationHidden
        }
        hidden = hidden || self.presentationContext.combinedPrefersOnScreenNavigationHidden()
        
        for controller in self.topLevelOverlayControllers {
            if let controller = controller as? ViewController {
                hidden = hidden || controller.prefersOnScreenNavigationHidden
            }
        }
        
        return hidden
    }
    
    public func forEachViewController(_ f: (ContainableController) -> Bool, excludeNavigationSubControllers: Bool = false) {
        if let navigationController = self._rootController as? NavigationController {
            if !excludeNavigationSubControllers {
                for case let controller as ContainableController in navigationController.viewControllers {
                    let _ = f(controller)
                }
            }
            if let controller = navigationController.topOverlayController {
                let _ = f(controller)
            }
        }
        for (controller, _) in self.presentationContext.controllers {
            if !f(controller) {
                break
            }
        }
        
        for controller in self.topLevelOverlayControllers {
            if !f(controller) {
                break
            }
        }
        for (controller, _) in self.topPresentationContext.controllers {
            if !f(controller) {
                break
            }
        }
    }
    
    public func doNotAnimateLikelyKeyboardAutocorrectionSwitch() {
        self.shouldNotAnimateLikelyKeyboardAutocorrectionSwitch = true
        DispatchQueue.main.async {
            self.shouldNotAnimateLikelyKeyboardAutocorrectionSwitch = false
        }
    }
}

private class CustomDimController: ViewController {
    class Node: ASDisplayNode {
        override init() {
            super.init()
            
            self.backgroundColor = .black
        }
        
        override func didLoad() {
            super.didLoad()
            
            // Lets traceVisibility(ignoringScreenDimOverlay: true) look through this overlay.
            self.layer.name = screenDimOverlayLayerName
        }
    }
    override init(navigationBarPresentationData: NavigationBarPresentationData?) {
        super.init(navigationBarPresentationData: nil)
    }
    
    required public init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func loadDisplayNode() {
        let node = Node()
        self.displayNode = node
        
        
        
        
    }
}
