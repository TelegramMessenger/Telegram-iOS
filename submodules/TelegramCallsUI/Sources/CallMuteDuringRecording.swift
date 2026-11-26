import Foundation

/// What a call does while a voice message records during it (`ManagedAudioSession.isRecordingDuringCall`, concurrent
/// session only): it mutes itself, so the other side does not hear the dictation, and afterwards restores only what it
/// changed. A call that was already muted stays muted; a mute change by the user in between is theirs to keep.
struct CallMuteDuringRecording {
    private(set) var didMute: Bool = false

    /// The mute value the call should apply, or nil to leave it.
    mutating func recordingChanged(isRecording: Bool, isMuted: Bool) -> Bool? {
        if isRecording {
            if isMuted {
                return nil
            }
            self.didMute = true
            return true
        } else {
            if !self.didMute {
                return nil
            }
            self.didMute = false
            return false
        }
    }

    /// The user (or the UI on their behalf) changed the mute: the call no longer restores it.
    mutating func muteChangedByUser() {
        self.didMute = false
    }
}
