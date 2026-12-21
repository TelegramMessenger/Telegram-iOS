import Foundation
import UIKit
import Display
import SwiftSignalKit
import AccountContext
import TelegramPresentationData

/// The app's Premium screen over the recording screen. That screen covers the whole window, anything pushed under it
/// included, so the Premium screen gets a navigation stack of its own, presented above it.
enum DualVideoMessagePremiumScreen {
    /// `closed` is called once, on the main thread, after the stack has left the window, however it was closed: a stack
    /// left there empty would take every touch meant for the recording screen.
    /// `controller`: a Premium screen made elsewhere (the send menu's, for its effects); by default the one for video
    /// messages.
    static func present(context: AccountContext, controller: ViewController? = nil, closed: @escaping () -> Void) {
        guard let mainWindow = context.sharedContext.mainWindow else {
            closed()
            return
        }
        let controller = controller ?? context.sharedContext.makePremiumIntroController(context: context, source: .videoMessages, forceDark: false, dismissed: nil)

        let theme = NavigationControllerTheme(presentationTheme: context.sharedContext.currentPresentationData.with({ $0 }).theme)
        let navigationController = PremiumNavigationController(mode: .single, theme: NavigationControllerTheme(statusBar: theme.statusBar, navigationBar: theme.navigationBar, emptyAreaColor: .clear, separatorColor: theme.separatorColor, opaqueBackgroundColor: theme.opaqueBackgroundColor))
        navigationController.isOpaqueWhenInOverlay = false
        // (Its root is empty: there is nothing to slide back behind the card.)
        navigationController.keepsRootInPlaceUnderModals = true
        navigationController.onGone = closed

        // The stack's last screens: they are off the stack as soon as they start closing.
        var lastControllers: [UIViewController] = []
        var isClosing = false
        let _ = (navigationController.viewControllersSignal
        |> deliverOnMainQueue).startStandalone(next: { [weak navigationController] controllers in
            guard !isClosing else {
                return
            }
            if !controllers.isEmpty {
                lastControllers = controllers
                return
            }
            guard !lastControllers.isEmpty else {
                return
            }
            isClosing = true
            // A card closed by a swipe has gone by now; one closed by its cross is sliding away (0.25 s).
            let isOnScreen = lastControllers.contains(where: { $0.viewIfLoaded?.window != nil })
            lastControllers = []
            Queue.mainQueue().after(isOnScreen ? 0.3 : 0.0, {
                navigationController?.dismiss(animated: false, completion: nil)
            })
        })
        navigationController.setViewControllers([controller], animated: false)
        mainWindow.present(navigationController, on: .root, blockInteraction: false, completion: {})
    }
}

private final class PremiumNavigationController: NavigationController {
    var onGone: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)

        if let onGone = self.onGone {
            self.onGone = nil
            onGone()
        }
    }
}
