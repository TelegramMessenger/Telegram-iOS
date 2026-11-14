import Foundation
import ProfileModel

/// The edit mode's lifecycle (slice 3a): the bar's Edit, X and checkmark, and the note's menu Edit (enter, then focus
/// the note), handed to the page, which owns the edit state.
final class ProfileEditHandler: ProfileActionHandler {
    var begin: ((_ focusNote: Bool) -> Void)?
    /// My Profile's birthday menu Edit: enter with the picker open (today's `isEditingBirthDate`).
    var beginBirthday: (() -> Void)?
    var cancel: (() -> Void)?
    var save: (() -> Void)?

    func perform(_ action: ProfileAction, source: ProfileActionSource) -> Bool {
        switch action {
        case .editProfile:
            self.begin?(false)
        case .editNote, .editBio:
            // My Profile's bio is the note card's field (slice 7b).
            self.begin?(true)
        case .editBirthday:
            self.beginBirthday?()
        case .cancelEditing:
            self.cancel?()
        case .saveEditing:
            self.save?()
        default:
            return false
        }
        return true
    }
}
