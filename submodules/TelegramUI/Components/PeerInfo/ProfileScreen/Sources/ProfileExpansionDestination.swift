import Foundation
import UIKit
import Display
import NavigationExpansionTransition

/// The v2 profile's side of the chat → profile expansion, onto today's renderer unchanged (spec §4.5): its avatar, name
/// and status lent live, its buttons appearing, its cards and tabs riding the page, held still while lent.
final class ProfileExpansionDestination: NavigationExpansionDestinationProviding {
    private weak var pageView: ProfileScreenComponent.View?
    /// The page, held while its views are on loan: the expansion can end after the profile is popped and released, and
    /// the views it returns belong to that page.
    private var heldPageView: ProfileScreenComponent.View?
    private weak var controller: ProfileScreen?
    /// The photo path while the page shows the expanded photo (slice 2b), the round avatar's otherwise.
    var expansionPath: ExpansionPath {
        return self.pageView?.expansionPath ?? .origin
    }

    init(pageView: ProfileScreenComponent.View, controller: ProfileScreen) {
        self.pageView = pageView
        self.controller = controller
    }

    func lendExpansionDestination(in screenView: UIView) -> NavigationExpansionDestinationLoan? {
        guard let pageView = self.pageView, let controller = self.controller, let layout = controller.validLayout else {
            return nil
        }
        let backButtonFrame = controller.navigationBar?.backButtonFrame(in: screenView)
        guard let loan = pageView.lendExpansionDestination(in: screenView, screenCornerRadii: layout.screenCornerRadii, backButtonFrame: backButtonFrame) else {
            return nil
        }
        self.heldPageView = pageView
        return loan
    }

    func returnExpansionDestination() {
        (self.heldPageView ?? self.pageView)?.returnExpansionDestination()
        self.heldPageView = nil
    }
}
