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

/// The confirmation's text as the alert's markdown, with the link it removes in bold: each username argument of the
/// formatted string (`usernameRanges`, in UTF-16 offsets), together with the `t.me/` before it, between `**`. Usernames
/// hold only letters, digits and underscores, none of which the alert's markdown reads.
public func channelVisibilityPrivateConfirmationMarkdownText(_ text: String, usernameRanges: [NSRange]) -> String {
    let linkPrefix = "t.me/" as NSString
    let result = NSMutableString(string: text)
    let length = result.length
    for range in usernameRanges.sorted(by: { $0.location > $1.location }) {
        guard range.location != NSNotFound, range.length > 0, range.location + range.length <= length else {
            continue
        }
        var start = range.location
        if start >= linkPrefix.length, result.substring(with: NSRange(location: start - linkPrefix.length, length: linkPrefix.length)) == linkPrefix as String {
            start -= linkPrefix.length
        }
        result.insert("**", at: range.location + range.length)
        result.insert("**", at: start)
    }
    return result as String
}
