import Foundation
import UIKit
import Display

/// How the AI Editor opens one of its own screens (a style's editor, an alert, the info and premium screens).
enum TextProcessingSubscreenRoute: Equatable {
    case push
    case presentInWindow
}

/// The AI Editor pushes its screens onto its navigation stack when it has one. Presented in a window instead, over a
/// screen that is itself presented there (a media editor's caption, #319; a story; the media gallery), it has none: a
/// push would do nothing, and the screen is presented in the same window, over it.
func textProcessingSubscreenRoute(navigationController: UINavigationController?) -> TextProcessingSubscreenRoute {
    if navigationController is NavigationController {
        return .push
    } else {
        return .presentInWindow
    }
}

extension ViewController {
    func openTextProcessingSubscreen(_ controller: ViewController) {
        switch textProcessingSubscreenRoute(navigationController: self.navigationController) {
        case .push:
            self.push(controller)
        case .presentInWindow:
            self.present(controller, in: .window(.root))
        }
    }
}
