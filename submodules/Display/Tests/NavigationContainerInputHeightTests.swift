import XCTest
import UIKit
import AsyncDisplayKit
@testable import Display

private final class InputHeightRecordingController: ViewController {
    var inputHeights: [CGFloat?] = []

    init() {
        super.init(navigationBarPresentationData: nil)
    }

    required init(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func containerLayoutUpdated(_ layout: ContainerViewLayout, transition: ContainedViewLayoutTransition) {
        super.containerLayoutUpdated(layout, transition: transition)
        self.inputHeights.append(layout.inputHeight)
    }
}

/// On a regular-width layout a navigation container lays a screen it shows out without the input height (the keyboard
/// up then belongs to the screen leaving), and gives it the input height with its next layout, also an unchanged one.
/// Window1 relies on that when an iPad's hardware-keyboard bar is posted again at the height it already has (#219).
final class NavigationContainerInputHeightTests: XCTestCase {
    private let size = CGSize(width: 784.0, height: 834.0)

    private func layout(inputHeight: CGFloat?) -> ContainerViewLayout {
        return ContainerViewLayout(size: self.size, metrics: LayoutMetrics(widthClass: .regular, heightClass: .regular, orientation: nil), deviceMetrics: .iPadPro11Inch, intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 0.0), safeInsets: UIEdgeInsets(), reservedCorners: .none, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: 24.0, inputHeight: inputHeight, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    func test_screenShownWhileTheBarIsUp_getsTheInputHeightWithTheNextUnchangedLayout() {
        let container = NavigationContainer(isFlat: false, controllerRemoved: { _ in })
        container.frame = CGRect(origin: CGPoint(), size: self.size)
        container.canHaveKeyboardFocus = true
        let barLayout = self.layout(inputHeight: 68.5)

        let a = InputHeightRecordingController()
        container.update(layout: barLayout, canBeClosed: true, controllers: [a], transition: .immediate)
        container.update(layout: barLayout, canBeClosed: true, controllers: [a], transition: .immediate)
        XCTAssertEqual(a.inputHeights.last, .some(68.5))

        // Another chat opened in the pane: shown without the input height.
        let b = InputHeightRecordingController()
        container.update(layout: barLayout, canBeClosed: true, controllers: [b], transition: .immediate)
        XCTAssertTrue(container.topControllerForTesting === b)
        XCTAssertEqual(b.inputHeights.last, .some(nil))

        // The window's layout passed down again, unchanged: the pane's screen sits above the bar.
        container.update(layout: barLayout, canBeClosed: true, controllers: [b], transition: .immediate)
        XCTAssertEqual(b.inputHeights.last, .some(68.5))
    }
}
