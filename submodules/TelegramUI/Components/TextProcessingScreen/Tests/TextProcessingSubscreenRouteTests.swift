import XCTest
import UIKit
import Display
@testable import TextProcessingScreen

final class TextProcessingSubscreenRouteTests: XCTestCase {
    // Pushed from a chat's composer, the AI Editor is on the chat's navigation stack and pushes its screens onto it.
    func testOnANavigationStackItPushes() {
        let navigationBarTheme = NavigationBarTheme(overallDarkAppearance: false, buttonColor: .blue, disabledButtonColor: .gray, primaryTextColor: .black, badgeBackgroundColor: .red, badgeTextColor: .white, accentButtonColor: .blue, accentDisabledButtonColor: .gray, accentForegroundColor: .white)
        let navigationController = NavigationController(mode: .single, theme: NavigationControllerTheme(statusBar: .black, navigationBar: navigationBarTheme, emptyAreaColor: .white, separatorColor: .gray, opaqueBackgroundColor: .white))
        XCTAssertEqual(textProcessingSubscreenRoute(navigationController: navigationController), .push)
    }

    // Presented over a media editor's caption (#319), a story or the media gallery, it is in a window with no stack: a
    // push would do nothing, so its screens are presented in that window.
    func testWithoutANavigationStackItPresentsInTheWindow() {
        XCTAssertEqual(textProcessingSubscreenRoute(navigationController: nil), .presentInWindow)
    }

    // `ViewController.push` only pushes onto Display's `NavigationController`.
    func testAUIKitNavigationControllerIsNoStack() {
        XCTAssertEqual(textProcessingSubscreenRoute(navigationController: UINavigationController()), .presentInWindow)
    }
}
