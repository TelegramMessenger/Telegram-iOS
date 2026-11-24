import Foundation

/// What a language row of Settings ▸ Data and Storage ▸ Speech to Text shows of its model (the user's design of
/// 2026-11-24; `SpeechToTextSettingsScreen`).
public enum SpeechModelRowState: Equatable {
    case notDownloaded
    case downloading(Double)
    case paused(Double)
    case downloaded

    /// `language`'s row. `hasOwnFile`: the line's newest file is in; `isServed`: a file serves the line, its own or an
    /// older one; `download` / `pause`: the screen's download of the model, with the language whose row started it. The
    /// newest file in wins over everything (a download another request finished while the row was paused); a running
    /// download over an older file serving; an older file serving shows as downloaded (it works; checking the language
    /// downloads the newest, `updatingOlder`).
    public static func resolve(language: String, hasOwnFile: Bool, isServed: Bool, download: (language: String, progress: Double)?, pause: (language: String, progress: Double)?) -> SpeechModelRowState {
        // Only the row that started the download shows it (the user, 2026-11-24): the other languages of the same model
        // show what their files say, and turn "Downloaded" when it is in.
        let downloading = download.flatMap { $0.language == language ? $0.progress : nil }
        let paused = pause.flatMap { $0.language == language ? $0.progress : nil }
        if hasOwnFile {
            return .downloaded
        }
        if let downloading {
            return .downloading(downloading)
        }
        if isServed {
            return .downloaded
        }
        if let paused {
            return .paused(paused)
        }
        return .notDownloaded
    }
}

/// What a language row's tap does.
public enum SpeechModelRowTap: Equatable {
    case pause
    case resume
    case openVariants
    case toggle

    /// A running download pauses; a paused one of a checked language resumes; a language with variants opens its menu;
    /// anything else checks or unchecks the language.
    public static func action(state: SpeechModelRowState, isChecked: Bool, hasVariants: Bool) -> SpeechModelRowTap {
        if case .downloading = state {
            return .pause
        }
        if case .paused = state, isChecked {
            return .resume
        }
        if hasVariants {
            return .openVariants
        }
        return .toggle
    }
}
