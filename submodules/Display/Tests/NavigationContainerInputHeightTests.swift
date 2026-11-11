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

    private func makeSplitContainer() -> NavigationSplitContainer {
        let navigationBar = NavigationBarTheme(overallDarkAppearance: false, buttonColor: .blue, disabledButtonColor: .gray, primaryTextColor: .black, badgeBackgroundColor: .red, badgeTextColor: .white, accentButtonColor: .blue, accentDisabledButtonColor: .gray, accentForegroundColor: .white)
        let split = NavigationSplitContainer(theme: NavigationControllerTheme(statusBar: .black, navigationBar: navigationBar, emptyAreaColor: .white, separatorColor: .gray, opaqueBackgroundColor: .white), controllerRemoved: { _ in })
        split.canHaveKeyboardFocus = true
        return split
    }

    private func splitLayout(inputHeight: CGFloat?) -> ContainerViewLayout {
        return ContainerViewLayout(size: CGSize(width: 1210.0, height: 834.0), metrics: LayoutMetrics(widthClass: .regular, heightClass: .regular, orientation: nil), deviceMetrics: .iPadPro11Inch, intrinsicInsets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 0.0), safeInsets: UIEdgeInsets(), reservedCorners: .none, division: nil, additionalInsets: UIEdgeInsets(), statusBarHeight: 24.0, inputHeight: inputHeight, inputHeightIsInteractivellyChanging: false, inVoiceOver: false, presentedInFormSheet: false)
    }

    func test_split_barShownAndHidden_reachesBothPanes() {
        // #219: the chat list's tab bar (master) and the chat's input panel (detail) both follow the window's input
        // height: the bar's height lifts both, and its hide lowers both.
        let split = self.makeSplitContainer()
        let master = InputHeightRecordingController()
        let detail = InputHeightRecordingController()
        split.update(layout: self.splitLayout(inputHeight: nil), masterControllers: [master], detailControllers: [detail], detailsPlaceholderNode: nil, transition: .immediate)

        split.update(layout: self.splitLayout(inputHeight: 68.5), masterControllers: [master], detailControllers: [detail], detailsPlaceholderNode: nil, transition: .immediate)
        XCTAssertEqual(master.inputHeights.last, .some(68.5))
        XCTAssertEqual(detail.inputHeights.last, .some(68.5))

        split.update(layout: self.splitLayout(inputHeight: nil), masterControllers: [master], detailControllers: [detail], detailsPlaceholderNode: nil, transition: .immediate)
        XCTAssertEqual(master.inputHeights.last, .some(nil))
        XCTAssertEqual(detail.inputHeights.last, .some(nil))
    }

    func test_split_chatOpenedBesideTheBar_thenBarHidden_bothPanesLowered() {
        let split = self.makeSplitContainer()
        let master = InputHeightRecordingController()
        let a = InputHeightRecordingController()
        split.update(layout: self.splitLayout(inputHeight: 68.5), masterControllers: [master], detailControllers: [a], detailsPlaceholderNode: nil, transition: .immediate)
        split.update(layout: self.splitLayout(inputHeight: 68.5), masterControllers: [master], detailControllers: [a], detailsPlaceholderNode: nil, transition: .immediate)
        XCTAssertEqual(master.inputHeights.last, .some(68.5))

        // Another chat opened beside the bar: laid out without the height, the master keeps it.
        let b = InputHeightRecordingController()
        split.update(layout: self.splitLayout(inputHeight: 68.5), masterControllers: [master], detailControllers: [b], detailsPlaceholderNode: nil, transition: .immediate)
        XCTAssertEqual(b.inputHeights.last, .some(nil))
        XCTAssertEqual(master.inputHeights.last, .some(68.5))

        // The window takes the bar's height away: the master's tab bar comes down with the chat.
        split.update(layout: self.splitLayout(inputHeight: nil), masterControllers: [master], detailControllers: [b], detailsPlaceholderNode: nil, transition: .immediate)
        XCTAssertEqual(master.inputHeights.last, .some(nil))
        XCTAssertEqual(b.inputHeights.last, .some(nil))
    }
}
