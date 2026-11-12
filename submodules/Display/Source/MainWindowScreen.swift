import UIKit

/// The window the app lays out in, once registered: what the system reports about the screen is read from it.
weak var registeredMainWindow: UIWindow?

/// Registers the window the app lays out in, so `mainWindowScreenBounds` can answer for the screen it is on.
func registerMainWindowForScreenBounds(_ window: UIWindow) {
    registeredMainWindow = window
}

/// The bounds of the screen the app's main window is on: what "the whole screen" means for content that spans it,
/// such as a context menu's content area.
///
/// `UIScreen.main` names the device's main screen, which is not always the one the app is on. On iPhone Duo with
/// the phone unfolded it stays the 466x678 cover screen while the window is on the 669x951 inner screen (measured
/// on the simulator), so a rect taken from it is ~200pt short in both directions. Falls back to `UIScreen.main`
/// before a window is registered and outside the app (extensions, tests).
public var mainWindowScreenBounds: CGRect {
    if let screen = registeredMainWindow?.screen {
        return screen.bounds
    }
    return UIScreen.main.bounds
}

/// The screen the app's main window is on (see `mainWindowScreenBounds`): the one whose brightness a screen that lights
/// the user's face or shows a code to scan should raise. Falls back to `UIScreen.main` as `mainWindowScreenBounds` does.
public var mainWindowScreen: UIScreen {
    return registeredMainWindow?.screen ?? UIScreen.main
}

/// The screen the main window is on where it is not `UIScreen.main`: an unfolded iPhone Duo's inner screen. iPhone only,
/// so an iPad whose scene a Stage Manager moved to an external display keeps reading `UIScreen.main` as before.
private let isPhone: Bool = UIDevice.current.userInterfaceIdiom == .phone

private func mainWindowScreenOtherThanMain() -> UIScreen? {
    guard isPhone, let screen = registeredMainWindow?.screen, screen !== UIScreen.main else {
        return nil
    }
    return screen
}

/// What the app's 120 Hz requests are decided by (`SharedDisplayLinkDriver`, the frame-rate ranges of animations): the
/// screen the main window is on. They read `UIScreen.main` before, which is the cover screen of an unfolded iPhone Duo
/// (#241). `windowScreenMaximumFramesPerSecond` is nil where the window is on `UIScreen.main` (every device but the
/// Duo, and every iPad), which then decides as before.
struct FrameRateGate: CustomStringConvertible {
    let windowScreenMaximumFramesPerSecond: Int?
    let mainScreenMaximumFramesPerSecond: Int

    static var current: FrameRateGate {
        return FrameRateGate(windowScreenMaximumFramesPerSecond: mainWindowScreenOtherThanMain()?.maximumFramesPerSecond, mainScreenMaximumFramesPerSecond: UIScreen.main.maximumFramesPerSecond)
    }

    var maximumFramesPerSecond: Int {
        return self.windowScreenMaximumFramesPerSecond ?? self.mainScreenMaximumFramesPerSecond
    }

    var allowsHighRefreshRate: Bool {
        return self.maximumFramesPerSecond > 61
    }

    var description: String {
        if let windowScreenMaximumFramesPerSecond = self.windowScreenMaximumFramesPerSecond {
            return "the window's screen max \(windowScreenMaximumFramesPerSecond) fps (UIScreen.main max \(self.mainScreenMaximumFramesPerSecond) fps)"
        } else {
            return "UIScreen.main max \(self.mainScreenMaximumFramesPerSecond) fps"
        }
    }
}

/// The highest refresh rate of the screen the main window is on (`FrameRateGate`): what a frame-rate range asks for.
public var mainWindowMaximumFramesPerSecond: Int {
    return FrameRateGate.current.maximumFramesPerSecond
}

/// A display link that follows the screen the main window is on. `CADisplayLink(target:selector:)` follows the main
/// display, the cover screen of an unfolded iPhone Duo; where the window is on `UIScreen.main` this is that initializer.
/// A link made here is made again on `mainWindowScreenDidChangeNotification`.
func makeMainWindowScreenDisplayLink(target: Any, selector: Selector) -> CADisplayLink {
    if let screen = mainWindowScreenOtherThanMain(), let displayLink = screen.displayLink(withTarget: target, selector: selector) {
        return displayLink
    }
    return CADisplayLink(target: target, selector: selector)
}

/// Posted when the main window moves to another screen (an iPhone Duo folding or unfolding), for display links to be
/// made again on it. Never posted while the window stays on `UIScreen.main`.
let mainWindowScreenDidChangeNotification = Notification.Name("Display.MainWindowScreenDidChange")

private var lastMainWindowScreen: ObjectIdentifier?

/// Called on the main window's layout: posts `mainWindowScreenDidChangeNotification` when its screen is another than
/// the one display links were last made on (`UIScreen.main` at launch).
func mainWindowScreenCheck(window: UIWindow) {
    guard isPhone else {
        return
    }
    let screen = ObjectIdentifier(window.screen)
    if screen != (lastMainWindowScreen ?? ObjectIdentifier(UIScreen.main)) {
        lastMainWindowScreen = screen
        NotificationCenter.default.post(name: mainWindowScreenDidChangeNotification, object: nil)
    }
}
