import UIKit
import CoreList
import ProfileModel

// A bare app hosting `ProfilePageScrollerTests`: real controls (`UISwitch`, `UISlider`, `UIButton`) in a logic test (no
// app) leave UIKit a commit handler that traps when the process exits. Class names match `//Tests/Common:Main`'s
// `UIApplicationMain(…, @"Application", @"AppDelegate")`. CoreList and ProfileModel are imported so the host links
// them and the test bundle uses the host's copies.

private let linkCoreList: Any.Type = PhysicsScrollEngine.self
private let linkProfileModel: Any.Type = ProfileScrollVelocity.self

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
