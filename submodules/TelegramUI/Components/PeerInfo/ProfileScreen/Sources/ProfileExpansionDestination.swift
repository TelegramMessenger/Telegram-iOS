import Foundation
import UIKit
import Display
import NavigationExpansionTransition

/// The chat → profile expansion's open spring, the renderer's defaults: the profile declares it, so its gifts' intro
/// times its spring-in and its hand-off on the same spring (ProfileScreen/CLAUDE.md, "Gifts on open").
func profileExpansionOpenSpring(isPhotoPath: Bool) -> NavigationTransitionSpring {
    return isPhotoPath ? NavigationTransitionSpring(duration: 0.48, bounce: 0.2) : NavigationTransitionSpring(duration: 0.44, bounce: 0.28)
}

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

    var expansionOpenSpring: NavigationTransitionSpring? {
        return profileExpansionOpenSpring(isPhotoPath: self.expansionPath == .photo)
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

/// The bot's profile page's side of the chat → profile expansion (design §6.2): the page is lent as a fully scrolled
/// profile is, never on the photo path.
final class ProfileWidgetPageExpansionDestination: NavigationExpansionDestinationProviding {
    private weak var page: ProfileWidgetPage?
    /// The page, held while its labels are on loan: the expansion can end after the profile is popped and released.
    private var heldPage: ProfileWidgetPage?
    private weak var controller: ProfileScreen?

    var expansionPath: ExpansionPath {
        return .origin
    }

    /// The chat's avatar button becomes the page's ⋯ in the bar's own morph: the page has no avatar to fly it to.
    var keepsCompanionInBar: Bool {
        return true
    }

    init(page: ProfileWidgetPage, controller: ProfileScreen) {
        self.page = page
        self.controller = controller
    }

    func lendExpansionDestination(in screenView: UIView) -> NavigationExpansionDestinationLoan? {
        guard let page = self.page, let controller = self.controller, let layout = controller.validLayout else {
            return nil
        }
        let backButtonFrame = controller.navigationBar?.backButtonFrame(in: screenView)
        guard let loan = page.lendExpansionDestination(in: screenView, screenCornerRadii: layout.screenCornerRadii, backButtonFrame: backButtonFrame) else {
            return nil
        }
        self.heldPage = page
        return loan
    }

    func returnExpansionDestination() {
        (self.heldPage ?? self.page)?.returnExpansionDestination()
        self.heldPage = nil
    }
}
