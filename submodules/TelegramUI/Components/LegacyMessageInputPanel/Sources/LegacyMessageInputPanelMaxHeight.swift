import Foundation
import UIKit

/// The tallest the caption panel may grow in a container `containerHeight` high. A caption that isn't being edited keeps
/// to its one line. One being edited grows up to 100pt short of what it sits on: the keyboard (or the input reserved in its
/// place) or, when that is lower, the `bottomInset` the panel rests on. A zero keyboard height alone does not mean the
/// caption isn't edited: on iPad with a hardware keyboard (or a floating one) it is edited with no keyboard on screen.
public func legacyMessageInputPanelMaxHeight(containerHeight: CGFloat, keyboardHeight: CGFloat, reservedKeyboardHeight: CGFloat, bottomInset: CGFloat, isEditing: Bool, isTextInputMode: Bool, isKeyboardHidden: Bool) -> CGFloat {
    if keyboardHeight.isZero && isTextInputMode && !isKeyboardHidden && !isEditing {
        return 60.0
    }
    return max(60.0, containerHeight - max(reservedKeyboardHeight, bottomInset) - 100.0)
}
