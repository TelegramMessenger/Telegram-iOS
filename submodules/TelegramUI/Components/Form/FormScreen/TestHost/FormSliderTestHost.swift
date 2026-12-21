import UIKit
import FormScreen
import ListItemSliderSelectorComponent
import TelegramPresentationData

// A bare app hosting `FormSliderTests`: a native iOS 26 `UISlider` in a logic test (no app) leaves UIKit a commit
// handler that force-unwraps the screen's display configuration, which a process with no app has not, so the next run
// loop turn traps. Class names match `//Tests/Common:Main`'s `UIApplicationMain(…, @"Application", @"AppDelegate")`.
// The form, the slider selector and the presentation data are referenced so the host links them and the test bundle
// uses the host's copies.

private let linkFormScreen: Any.Type = FormSlider.self
private let linkSliderSelector: Any.Type = ListItemSliderSelectorComponent.self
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
