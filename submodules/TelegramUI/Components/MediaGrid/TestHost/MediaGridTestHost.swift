import UIKit
import MediaGrid

// A bare app hosting `MediaGridAccessibilityTests`: the grid's views need a window, and a window in a logic test (no app)
// traps when the process exits. Class names match `//Tests/Common:Main`'s
// `UIApplicationMain(…, @"Application", @"AppDelegate")`. MediaGrid is imported so the host links it and the test
// bundle uses the host's copy.

private let linkMediaGrid: Any.Type = MediaGridView.self

@objc(Application)
final class Application: UIApplication {
}

@objc(AppDelegate)
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = UIViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
