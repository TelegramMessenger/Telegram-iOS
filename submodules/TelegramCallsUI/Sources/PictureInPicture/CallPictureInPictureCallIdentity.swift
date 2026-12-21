import Foundation
import TelegramCore

/// A call as its Picture in Picture window follows it through a 1:1 call's upgrade to a conference (spec "Ownership"):
/// the 1:1 call, the same call while it becomes a conference, and the conference group call that names it as its
/// source.
enum CallPictureInPictureCallIdentity: Equatable {
    case privateCall(CallSessionInternalId)
    case conferenceSource(CallSessionInternalId)
    case group(CallSessionInternalId, conferenceSource: CallSessionInternalId?)

    /// Whether `to` is `from` in a new form: a 1:1 call, or the same call becoming a conference, continues into its own
    /// conference source or into the group call it became. Nothing else continues, a group call included.
    static func isContinuation(from: CallPictureInPictureCallIdentity, to: CallPictureInPictureCallIdentity) -> Bool {
        let sourceId: CallSessionInternalId
        switch from {
        case let .privateCall(id), let .conferenceSource(id):
            sourceId = id
        case .group:
            return false
        }
        switch to {
        case .privateCall:
            return false
        case let .conferenceSource(id):
            return id == sourceId
        case let .group(_, conferenceSource):
            return conferenceSource == sourceId
        }
    }
}
