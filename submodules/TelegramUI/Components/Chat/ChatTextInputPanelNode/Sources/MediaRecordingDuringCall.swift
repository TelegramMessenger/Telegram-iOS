import Foundation

/// Whether the input panel disables the record button (faded; a press shows "You can't record voice and video
/// messages during a voice chat") because a group call is active. When the audio session admits voice messages during
/// calls (the concurrent session) the button stays enabled in both modes, so a short tap still switches between voice
/// and video; starting a video message is then refused at the press (`mediaRecordingCallRefusal`).
///
/// The session is asked only during a group call: the panel calls this on every layout, and hosts without a media
/// manager (the composer harness) must not reach it.
public func mediaInputDisabledByGroupCall(hasActiveGroupCall: Bool, sessionAdmitsVoiceMessagesDuringCalls: @autoclosure () -> Bool) -> Bool {
    return hasActiveGroupCall && !sessionAdmitsVoiceMessagesDuringCalls()
}

/// What a press that starts a recording is refused with because a call is in progress. Strings-free, so it can be
/// tested; the chat maps each case to its text.
public enum MediaRecordingCallRefusal: Equatable {
    case none
    /// "Call in Progress: Please end your call before recording a voice message."
    case callVoiceMessage
    /// "Call in Progress: Please end your call before recording a video message."
    case callVideoMessage
    /// "You can't record video messages during a voice chat" (or "a live stream").
    case groupCallVideoMessage(isLiveStream: Bool)
}

/// The press handler's call gate.
///
/// - `hasOngoingCallFlag`: `sharedContext.hasOngoingCall`. It is never set today (its setters in
///   `SharedAccountContext` are commented out), so the production stack's gate never fires; it is kept as it was.
/// - `hasPersonalCall`: the call manager's current 1:1 call, which the concurrent session's gate reads.
///
/// With the production stack nothing changes: only the flag is asked, and a group call is refused by the disabled
/// button, not here. With the concurrent session a voice message records during any call (the call mutes itself
/// meanwhile); a video message never does (it needs the camera, which a video call may use, and its recorder is not
/// admitted next to a call).
public func mediaRecordingCallRefusal(isVideo: Bool, hasOngoingCallFlag: Bool, hasPersonalCall: Bool, hasActiveGroupCall: Bool, isLiveStream: Bool, sessionAdmitsVoiceMessagesDuringCalls: Bool) -> MediaRecordingCallRefusal {
    guard sessionAdmitsVoiceMessagesDuringCalls else {
        return hasOngoingCallFlag ? .callVoiceMessage : .none
    }
    guard isVideo else {
        return .none
    }
    if hasActiveGroupCall {
        return .groupCallVideoMessage(isLiveStream: isLiveStream)
    }
    if hasPersonalCall {
        return .callVideoMessage
    }
    return .none
}
