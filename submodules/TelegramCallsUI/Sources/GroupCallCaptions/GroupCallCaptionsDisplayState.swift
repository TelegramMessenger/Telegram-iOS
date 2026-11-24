import Foundation

/// One paragraph of the streamed caption text.
struct CaptionParagraph: Equatable {
    /// Text the recogniser has finalised.
    var settled: String
    /// The still-volatile tail, replaced by each new result until it is finalised.
    var volatile: String

    init(settled: String, volatile: String) {
        self.settled = settled
        self.volatile = volatile
    }
}

/// The one line the caption area shows instead of caption text.
enum CaptionStatus: Equatable {
    case downloading(language: String, percent: Int)
    case downloadFailed(language: String)
    case chooseLanguage
    case busy
    case unavailable(String)
}

/// What the caption area of the group call screen shows (`VideoChatCaptionsComponent`); `.hidden` removes it.
enum CaptionsDisplayState: Equatable {
    case hidden
    case status(CaptionStatus)
    case text([CaptionParagraph])
}

/// A language the captions menu offers.
struct CaptionLanguageEntry: Equatable {
    let identifier: String
    let title: String
    /// Ready without a download.
    let isInstalled: Bool

    init(identifier: String, title: String, isInstalled: Bool) {
        self.identifier = identifier
        self.title = title
        self.isInstalled = isInstalled
    }
}

/// Whether live captions can run in a group call right now. Every case but `.available` shows its line
/// (`GroupCallCaptionsController.unavailableCopy`). The recogniser decides which: the caption UI only shows it.
enum GroupCallCaptionAvailability: Equatable {
    case available
    /// The audio tap is made with the call's context: a switch turned on later works from the next call.
    case startsNextCall
    case referenceEngine
    /// A listener the server put in broadcast mode: no per-participant audio reaches the tap.
    case broadcast
    case unsupportedSystem
    /// The device has no recogniser for captions.
    case recognizerUnavailable
}
