import Foundation
import AccountContext

// Whether a chat opened with `subject` offers the account's quick replies (the "/" suggestions, the attachment menu)
// and sends one when picked. A quick reply is sent at once (messages.sendQuickReplyMessages takes no schedule date),
// so the scheduled messages of a chat offer none, as on Android and Desktop.
public func chatSubjectOffersQuickReplies(_ subject: ChatControllerSubject?) -> Bool {
    if case .scheduledMessages = subject {
        return false
    }
    return true
}
