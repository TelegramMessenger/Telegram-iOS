import Foundation
import AccountContext
import TelegramCore

extension PresentationCallState.RemoteVideoState {
    /// The other party's video is on but paused on their side (their camera stopped: the app in the background with
    /// its picture-in-picture hidden, the camera taken by another app). The screens keep its last frame, blurred, with
    /// "Video is paused" over it.
    var isPaused: Bool {
        switch self {
        case .paused:
            return true
        case .inactive, .active:
            return false
        }
    }

    /// The other party's video as the video chat screen shows a 1:1 call (`VideoChatCall.conferenceSource`): its
    /// participant tile shows paused video the way it shows a group call participant's.
    func conferenceSourceVideoDescription() -> GroupCallParticipantsContext.Participant.VideoDescription? {
        switch self {
        case .inactive:
            return nil
        case .active:
            return GroupCallParticipantsContext.Participant.VideoDescription(endpointId: "temp-remote", ssrcGroups: [], audioSsrc: nil, isPaused: false)
        case .paused:
            return GroupCallParticipantsContext.Participant.VideoDescription(endpointId: "temp-remote", ssrcGroups: [], audioSsrc: nil, isPaused: true)
        }
    }
}
