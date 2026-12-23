import Foundation
import UIKit
import Display
import ContextUI
import ProfileModel

/// Where an action came from: a menu presenter or a handler that anchors something on it reads it.
enum ProfileActionSource {
    case none
    /// A header button: its view, and the long press that opened it (Voice Chat's, slice 5b).
    case button(ProfileButtonKind, UIView, ContextGesture?)
    case row(String, UIView)
    case menu(ContextControllerProtocol?)
    /// A bar key: its view (a menu grows out of the bar's capsule around it) and the long press that opened it.
    case barKey(UIView, ContextGesture?)
}

/// One domain's flows (D §1's grouping). Returns false for an action it does not own.
protocol ProfileActionHandler: AnyObject {
    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool
}

/// Hands each action to the handler that owns it (spec §4.2.3).
final class ProfileActionRouter {
    let environment: ProfileActionEnvironment
    private var handlers: [ProfileActionHandler] = []

    init(environment: ProfileActionEnvironment) {
        self.environment = environment
    }

    func register(_ handler: ProfileActionHandler) {
        self.handlers.append(handler)
    }

    func perform(_ action: ProfileAction, source: ProfileActionSource = .none) {
        for handler in self.handlers {
            if handler.perform(action, source: source) {
                return
            }
        }
        // Every action has an owner among the handlers the screen registers at init; one that has none is a wiring
        // mistake, and does nothing in release.
        assertionFailure("ProfileActionRouter: no handler owns \(action)")
    }
}
