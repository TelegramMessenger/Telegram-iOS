import Foundation
import ComponentFlow
import CoreList

/// How a content applies, as ItemList's `animateChanges`: the first content, a screen that asks for no animation and a
/// theme or text size change apply at once; any other change animates on a 0.4 s spring (chat list v2's
/// `userChangeTransition`, the closest to ListView's 0.4 s insertion).
func formContentTransition(isFirstContent: Bool, animateChanges: Bool, appearanceChanged: Bool) -> ComponentTransition {
    if isFirstContent || !animateChanges || appearanceChanged {
        return .immediate
    }
    return .spring(duration: 0.4)
}

/// A content transition as the list's: a spring stays a spring; any other curve eases in and out.
func formListTransition(_ transition: ComponentTransition) -> CoreListTransition {
    switch transition.animation {
    case .none:
        return .immediate
    case let .curve(duration, curve):
        if case .spring = curve {
            return .spring(duration: duration)
        }
        return .easeInOut(duration: duration)
    }
}
