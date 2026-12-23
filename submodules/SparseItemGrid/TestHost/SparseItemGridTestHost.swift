import UIKit
import SparseItemGrid
import TelegramPresentationData

// A bare app hosting `SparseItemGridTests`. Class names match `//Tests/Common:Main`'s
// `UIApplicationMain(…, @"Application", @"AppDelegate")`. The grid and the presentation data are referenced so the host
// links them and the test bundle uses the host's copies.

private let linkSparseItemGrid: Any.Type = SparseItemGrid.self
private let linkPresentationData: Any.Type = PresentationTheme.self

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
