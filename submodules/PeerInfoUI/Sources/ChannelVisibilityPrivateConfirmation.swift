import Foundation

/// The username that saving Channel/Group Type releases for anyone to take, which the save confirms first: the chat's
/// editable username when the save makes the chat private. Collectible usernames are only deactivated, not released,
/// so they are not asked about.
public func channelVisibilityUsernameReleasedBySave(editableUsername: String?, savesAsPrivate: Bool) -> String? {
    guard savesAsPrivate, let editableUsername, !editableUsername.isEmpty else {
        return nil
    }
    return editableUsername
}
