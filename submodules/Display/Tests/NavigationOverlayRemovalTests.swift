import XCTest
import UIKit
import AsyncDisplayKit
@testable import Display

private final class SelfDismissingOverlayController: ViewController {
    var dismissesOnNextLayout = false
    var appearances = 0

    init() {
        super.init(navigationBarPresentationData: nil)
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        self.appearances += 1
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        if self.dismissesOnNextLayout {
            self.dismissesOnNextLayout = false
            self.dismiss()
        }
    }
}

/// An overlay whose dismissal completes inside the navigation controller's own layout pass (the send menu closing as
/// the keyboard goes down: its fade is already at zero, so the completion runs at once) stays removed. The pass used to
/// put its container back, from where nothing removed it again: an invisible screen over everything, taking every touch.
final class NavigationOverlayRemovalTests: XCTestCase {
    private func layout(inputHeight: CGFloat?) -> ContainerViewLayout {
        return ContainerViewLayout(size: CGSize(width: 402.0, height: 874.0), metrics: LayoutMetrics(widthClass: .compact, heightClass: .regular, orientation: nil), deviceMetrics: .iPhone18Pro, intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 34.0, right: 0.0), safeInsets: UIEdgeInsets(top: 62.0, left: 0.0, bottom: 34.0, right: 0.0), reservedCorners: .none, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: 62.0, inputHeight: inputHeight, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    private func makeNavigationController() -> NavigationController {
        let navigationBar = NavigationBarTheme(overallDarkAppearance: false, buttonColor: .blue, disabledButtonColor: .gray, primaryTextColor: .black, badgeBackgroundColor: .red, badgeTextColor: .white, accentButtonColor: .blue, accentDisabledButtonColor: .gray, accentForegroundColor: .white)
        return NavigationController(mode: .single, theme: NavigationControllerTheme(statusBar: .black, navigationBar: navigationBar, emptyAreaColor: .white, separatorColor: .gray, opaqueBackgroundColor: .white))
    }

    private func settle() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    func testOverlayDismissedDuringLayoutPassStaysRemoved() {
        let navigationController = self.makeNavigationController()
        navigationController.containerLayoutUpdated(self.layout(inputHeight: 300.0), transition: .immediate)

        let overlay = SelfDismissingOverlayController()
        navigationController.presentOverlay(controller: overlay)
        self.settle()

        guard let container = overlay.displayNode.supernode else {
            XCTFail("the overlay was not shown")
            return
        }
        XCTAssertTrue(container.supernode === navigationController.displayNode, "the overlay's container is in the navigation controller")
        XCTAssertEqual(overlay.appearances, 1)

        // The keyboard goes down: the pass lays the overlay out with the new input height, and it dismisses itself there.
        overlay.dismissesOnNextLayout = true
        navigationController.containerLayoutUpdated(self.layout(inputHeight: nil), transition: .immediate)
        self.settle()

        XCTAssertNil(container.supernode, "the dismissed overlay's container was put back")
        XCTAssertFalse(navigationController.overlayControllers.contains(where: { $0 === overlay }))
        XCTAssertEqual(overlay.appearances, 1, "the dismissed overlay appeared again")
    }
}
