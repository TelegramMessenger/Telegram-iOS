import Foundation
import ChatInputDictationEngine

/// The line shown while a dictation's speech models download
/// (`docs/superpowers/specs/2026-11-16-tinyasr-server-models-design.md`, decision 2): "Downloading models… 40%" (the
/// user, 2026-11-26: tinylid and the VAD, and a language's pack alike; "Downloading… 40%" before), where the words will
/// appear. Values only.
public enum ChatInputDictationDownloadText {
    /// `format`: the localized string with the percent put in (`strings.Chat_Dictation_DownloadingModels($0).string`). The
    /// percent is whole, floored, within 0...100.
    public static func text(progress: Double, format: (String) -> String) -> String {
        let percent = Int((min(max(progress, 0.0), 1.0) * 100.0).rounded(.down))
        return format("\(percent)%")
    }

    /// The download a dictation shows (`ChatInputDictationSession.downloadProgressUpdated`), for the card and the field
    /// alike. None while Apple's on-device stand-in writes (`DictationCoordinator.standInState`): the download is
    /// invisible then (the user's call, 2026-11-18). While one is asked for (Apple's model checked: quick, no prompt) the
    /// line stays as it was (`isShown`: it is up now): up, it goes on showing the download, and goes only if Apple then
    /// writes; not up, it doesn't come up, and comes only if Apple refuses. So it doesn't blink: not at a refusal, not at
    /// the first audio of a picked language whose pack downloads, not between two stand-ins at a switch.
    public static func shownProgress(_ progress: Double?, standIn: DictationCoordinator.StandInState, isShown: Bool) -> Double? {
        switch standIn {
        case .writing:
            return nil
        case .asking:
            return isShown ? progress : nil
        case .none:
            return progress
        }
    }
}
