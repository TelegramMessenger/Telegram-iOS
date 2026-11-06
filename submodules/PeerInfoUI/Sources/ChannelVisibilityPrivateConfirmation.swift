import Foundation

/// The username that saving Channel/Group Type releases for anyone to take, which the save confirms first: the chat's
/// editable username when the save clears it (`submittedAddressName` is the address name the save sends, `""` to
/// remove it, nil to leave it alone), by switching to Private or by emptying the link field. Collectible usernames
/// are only deactivated, not released, so they are not asked about.
public func channelVisibilityUsernameReleasedBySave(editableUsername: String?, submittedAddressName: String?) -> String? {
    guard submittedAddressName?.isEmpty == true, let editableUsername, !editableUsername.isEmpty else {
        return nil
    }
    return editableUsername
}
