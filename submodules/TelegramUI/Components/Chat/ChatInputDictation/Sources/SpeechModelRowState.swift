import Foundation

/// What a language row of Settings ▸ Data and Storage ▸ Speech to Text shows of its model (the user's design of
/// 2026-11-24; `SpeechToTextSettingsScreen`).
public enum SpeechModelRowState: Equatable {
    case notDownloaded
    case downloading(Double)
    case paused(Double)
    case downloaded
    /// An older file of the line serves it and its newest isn't in: an update the background skipped (it waits for Wi-Fi
    /// with auto-download on), which the guide of 2026-11-24 shows as Update (§2.3, §9). The row taps as a downloaded
    /// one; newly checking the language fetches the newest (an Update button of its own is phase 5's).
    case updateAvailable

    /// `language`'s row. `hasOwnFile`: the line's newest file is in; `isServed`: a file serves the line, its own or an
    /// older one; `download` / `pause`: the screen's download of the model, with the language whose row started it. The
    /// newest file in wins over everything (a download another request finished while the row was paused); then a running
    /// download, a paused one, and an older file serving: an update (`updateAvailable`; until 2026-11-25 it showed as
    /// downloaded; checking the language downloads the newest, `updatingOlder`).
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
        if let paused {
            return .paused(paused)
        }
        if isServed {
            return .updateAvailable
        }
        return .notDownloaded
    }
}

/// Where a tap on a language row lands: the row, the language's name, or its model's state under it.
public enum SpeechModelRowTarget: Equatable {
    case row
    case name
    case status
}

/// What a language row offers beside checking it (`SpeechModelRowTap.rowActions`).
public enum SpeechModelRowAction: Equatable {
    case download
    case update
    case pause
    case variants
}

/// What a language row's tap does.
public enum SpeechModelRowTap: Equatable {
    case pause
    /// Fetch the model: resume a paused download, or start one.
    case download
    case openVariants
    case toggle

    /// Nothing: no download can start here (the model downloads from another row already, or the library gave up on it
    /// this launch).
    case none

    /// What a tap on a language row does, by where it lands (the designer's row, 2026-11-25; the user, 2026-11-24: "the
    /// row tap selects"):
    /// - the row checks or unchecks the language (a newly checked one fetches its model: `downloadsAfterSelection`);
    /// - the name, with its up-down chevron where the language has variants, opens their menu; without, the row;
    /// - the model's state under it (the arrow or the pause sign, and the size): a download starts, resumes or updates (a
    ///   skipped update, the guide's Update, §9), a running one pauses; downloaded, the row. Nothing where no download
    ///   can start: the model downloads from another row (one model writes several languages and only the row tapped
    ///   shows it; asking again did nothing, the review of phase 1), or the library gave up on it this launch
    ///   (`downloadGivenUp`: it came bad twice, and the fetch fails at once).
    public static func action(target: SpeechModelRowTarget, state: SpeechModelRowState, hasVariants: Bool, modelDownloading: Bool = false, downloadGivenUp: Bool = false) -> SpeechModelRowTap {
        switch target {
        case .row:
            return .toggle
        case .name:
            return hasVariants ? .openVariants : .toggle
        case .status:
            switch state {
            case .downloading:
                return .pause
            case .notDownloaded, .paused, .updateAvailable:
                return modelDownloading || downloadGivenUp ? .none : .download
            case .downloaded:
                return .toggle
            }
        }
    }

    /// What a row offers beside checking it (the review of phase 5): its state's download, update or pause where one
    /// can start or runs (`action(target: .status)`), then its variants. The state's button shows only with one of the
    /// first three (one that did nothing took the row's tap); VoiceOver users, who only activate the row (it checks
    /// it), get them all as the row's actions.
    public static func rowActions(state: SpeechModelRowState, hasVariants: Bool, modelDownloading: Bool = false, downloadGivenUp: Bool = false) -> [SpeechModelRowAction] {
        var result: [SpeechModelRowAction] = []
        switch SpeechModelRowTap.action(target: .status, state: state, hasVariants: hasVariants, modelDownloading: modelDownloading, downloadGivenUp: downloadGivenUp) {
        case .download:
            result.append(state == .updateAvailable ? .update : .download)
        case .pause:
            result.append(.pause)
        case .openVariants, .toggle, .none:
            break
        }
        if hasVariants {
            result.append(.variants)
        }
        return result
    }

    /// Whether a selection change (a tap that checks, a variant picked) fetches the language's model: a newly checked
    /// language always (its line's newest file, even while an older one serves it and the row shows "Downloaded"; the
    /// review of phase 1), and one that stays checked when its model is missing or paused (a variant picked for a checked
    /// language whose model was deleted fetched nothing, 2026-11-24).
    public static func downloadsAfterSelection(wasChecked: Bool, isChecked: Bool, state: SpeechModelRowState) -> Bool {
        guard isChecked else {
            return false
        }
        if !wasChecked {
            return true
        }
        switch state {
        case .notDownloaded, .paused:
            return true
        case .downloading, .downloaded, .updateAvailable:
            return false
        }
    }
}
