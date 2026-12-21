import Foundation
import TelegramCore

/// The status line of a participant row in the call's list.
enum VideoChatParticipantListStatus: Equatable {
    case you
    case mutedForYou
    /// `volumePercent` is set when the participant's volume for you is other than 100%.
    case speaking(volumePercent: Int32?)
    case about(String)
    case listening
}

/// A participant you muted for yourself reads "muted for you" over speaking, bio and "listening", as in tdesktop
/// (`MembersRow::paintComplexStatusText` draws its muted-by-me status over every other) and the old voice chat list.
func videoChatParticipantListStatus(
    isMyPeer: Bool,
    muteState: GroupCallParticipantsContext.Participant.MuteState?,
    isSpeaking: Bool,
    volume: Int32?,
    about: String?
) -> VideoChatParticipantListStatus {
    if isMyPeer {
        return .you
    } else if let muteState, muteState.mutedByYou {
        return .mutedForYou
    } else if isSpeaking {
        if let volume, volume / 100 != 100 {
            return .speaking(volumePercent: volume / 100)
        } else {
            return .speaking(volumePercent: nil)
        }
    } else if let about, !about.isEmpty {
        return .about(about)
    } else {
        return .listening
    }
}

/// You do not hear a participant you muted for yourself, so their row is never shown speaking.
func videoChatParticipantListIsSpeaking(muteState: GroupCallParticipantsContext.Participant.MuteState?, isSpeaking: Bool) -> Bool {
    if let muteState, muteState.mutedByYou {
        return false
    }
    return isSpeaking
}
