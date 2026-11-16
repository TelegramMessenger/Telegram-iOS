import Foundation
import AccountContext

// Whether a chat opened with `subject` offers the account's quick replies in its "/" suggestions and sends one when
// picked (the attachment menu leaves its quick reply button out of scheduled messages on its own). A quick reply is
// sent at once (messages.sendQuickReplyMessages takes no schedule date), so the scheduled messages of a chat offer
// none, as on Android and Desktop (#259).
public func chatSubjectOffersQuickReplies(_ subject: ChatControllerSubject?) -> Bool {
    if case .scheduledMessages = subject {
        return false
    }
    return true
}
