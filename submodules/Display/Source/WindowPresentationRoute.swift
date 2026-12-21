import Foundation

/// Where `ViewController.present(_:in: .window(level))` puts a controller.
public enum WindowPresentationRoute: Equatable {
    /// Into the overlay of the presenter's navigation controller, which is presented over the covering view (the
    /// SIM-binding block, `NavigationController.presentedOverCoveringView`): its own alerts and sheets stay inside it,
    /// above everything it covers.
    case coveringNavigationOverlay
    /// The window's own routing (`Window1.present(_:on:)`): levels up to 3 go into the topmost navigation controller
    /// under the covering view, higher ones into the window's layers.
    case window
}

/// Only a low level (3 or less, which is not a window layer of its own) from a controller inside a navigation controller
/// over the covering view stays in that navigation controller; everything else takes the window's route, so a hidden
/// app's later presentations land under it.
public func windowPresentationRoute(level: PresentationSurfaceLevel, presenterIsInCoveringNavigation: Bool) -> WindowPresentationRoute {
    if presenterIsInCoveringNavigation && level.rawValue <= 3 {
        return .coveringNavigationOverlay
    }
    return .window
}
