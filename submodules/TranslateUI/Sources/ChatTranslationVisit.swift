import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext

/// The languages a chat's history shows its messages in, nil for none.
///
/// Stored: the state's while it is enabled, with Premium or the channel's own auto-translation; its target, or the app's
/// language, is normalized. A visit (`ChatTranslationVisit`, News' For you) takes the stored state's place with Premium,
/// whether the stored one is enabled or not, or none at all (Translate Entire Chats off, a language the app does not
/// translate): News' own rules chose to translate the post. Its target is kept as given, since the history compares
/// a stored translation's `toLang` as is: the post's translation, stored under the feed's target, shows at once. A
/// visit the bar turned off (Show Original) shows none, whatever is stored.
public func chatTranslationLanguages(state: ChatTranslationState?, visit: ChatTranslationVisit?, isPremium: Bool, autoTranslate: Bool, baseLanguageCode: String) -> (fromLang: String, toLang: String)? {
    if let visit, isPremium {
        guard visit.isEnabled else {
            return nil
        }
        return (normalizeTranslationLanguage(visit.fromLang), visit.toLang)
    }
    guard let state, (isPremium || autoTranslate) && state.isEnabled else {
        return nil
    }
    var languageCode = state.toLang ?? baseLanguageCode
    let rawSuffix = "-raw"
    if languageCode.hasSuffix(rawSuffix) {
        languageCode = String(languageCode.dropLast(rawSuffix.count))
    }
    return (normalizeTranslationLanguage(state.fromLang), normalizeTranslationLanguage(languageCode))
}

/// The state a chat's translation bar shows: a visit's, on or off as the bar left it, with Premium (the history
/// translates a visit only then); the stored one otherwise.
public func chatTranslationStateShown(stored: ChatTranslationState?, visit: ChatTranslationVisit?, isPremium: Bool, baseLang: String) -> ChatTranslationState? {
    guard let visit, isPremium else {
        return stored
    }
    return ChatTranslationState(baseLang: stored?.baseLang ?? baseLang, fromLang: visit.fromLang, timestamp: stored?.timestamp, toLang: visit.toLang, isEnabled: visit.isEnabled)
}

/// The language a chat's messages show in while its bar shows `shown` enabled, as the history compares stored
/// translations (`chatTranslationLanguages`): a visit's target as given, with Premium; the shown target normalized
/// otherwise. The pinned message panel translates into it, so it asks for and shows the history's translation.
public func chatTranslationMessagesLanguage(shown: ChatTranslationState, visit: ChatTranslationVisit?, isPremium: Bool, baseLang: String) -> String {
    if let visit, isPremium {
        return visit.toLang
    }
    return normalizeTranslationLanguage(shown.toLang ?? baseLang)
}

/// The language the media viewer opened from a chat shows its captions in: the history's while the chat shows a
/// translation (`chatTranslationMessagesLanguage`: a visit's target as given, with Premium), nil while it shows the
/// original, a visit turned off included. Without a visit it is the stored state's normalized target, Premium or not,
/// as the viewer always read it.
public func chatTranslationViewerLanguage(stored: ChatTranslationState?, visit: ChatTranslationVisit?, isPremium: Bool, baseLang: String) -> String? {
    guard let shown = chatTranslationStateShown(stored: stored, visit: visit, isPremium: isPremium, baseLang: baseLang), shown.isEnabled else {
        return nil
    }
    return chatTranslationMessagesLanguage(shown: shown, visit: visit, isPremium: isPremium, baseLang: baseLang)
}

/// A chat's stored translation state with its visit, as its history and its bar take them: combined on the main queue,
/// where the visit is set and both take them. The stored state comes from Postbox's queue; combined there, a pair made
/// before the chat set its visit (milliseconds after the history subscribed) was queued for the main queue and landed
/// after the pair with the visit, which `deliverOn` delivers at once on its own queue, and the chat showed no visit
/// until it closed. The visit is also subscribed to on the main queue: its promise hands its value over on the thread
/// that subscribes, and the bar subscribes from a background queue (inside its `mapToSignal`), so a value read there
/// before a visit set on the main queue landed after it, and the bar kept the older one.
public func chatTranslationStateWithVisit(state: Signal<ChatTranslationState?, NoError>, visit: Signal<ChatTranslationVisit?, NoError>) -> Signal<(ChatTranslationState?, ChatTranslationVisit?), NoError> {
    return combineLatest(queue: Queue.mainQueue(), state, visit |> runOn(Queue.mainQueue()))
}

/// What the chat's translation bar did.
public enum ChatTranslationBarAction: Equatable {
    case showOriginal
    case translate
    case changeLanguage(String)
    case doNotTranslate
}

/// A visit after the bar acted on it: Show Original turns it off and Translate on again, another language keeps it, on,
/// in that one, Do Not Translate ends it. Ended by Show Original, the chat fell back to its stored state: another
/// language stored on showed for a pass, before the bar's own choice was stored, and with nothing stored the bar went
/// away (its choice stores nothing over no state), so the visit could not be brought back.
public func chatTranslationVisit(_ visit: ChatTranslationVisit, afterBarAction action: ChatTranslationBarAction) -> ChatTranslationVisit? {
    var visit = visit
    switch action {
    case .showOriginal:
        visit.isEnabled = false
        return visit
    case .translate:
        visit.isEnabled = true
        return visit
    case let .changeLanguage(language):
        visit.toLang = language
        visit.isEnabled = true
        return visit
    case .doNotTranslate:
        return nil
    }
}

/// A visit after the bar of the chat at `peerId`/`threadId` acted: the bar of another location the controller switched
/// to in place (a thread) acts on that location's stored state only, and leaves the visit as it was.
public func chatTranslationVisit(_ visit: ChatTranslationVisit?, afterBarAction action: ChatTranslationBarAction, atPeerId peerId: EnginePeer.Id?, threadId: Int64?) -> ChatTranslationVisit? {
    guard let visit else {
        return nil
    }
    guard chatTranslationVisit(visit, forPeerId: peerId, threadId: threadId) != nil else {
        return visit
    }
    return chatTranslationVisit(visit, afterBarAction: action)
}

/// Whether the chat's translation bar shows `shown`: a state from a language, enabled or from another language than the
/// app's, or a visit's (`hasVisit`: shown with Premium), on or off, whatever its language. A post in the app's language
/// that the feed translated would otherwise lose its bar once turned off, with no way back to the translation.
public func chatTranslationBarShows(shown: ChatTranslationState, hasVisit: Bool, baseLanguageCode: String) -> Bool {
    return !shown.fromLang.isEmpty && (hasVisit || shown.fromLang != baseLanguageCode || shown.isEnabled)
}

/// The visit a history shows: the one for its chat, not for a thread of it or another chat the controller switched to.
public func chatTranslationVisit(_ visit: ChatTranslationVisit?, forPeerId peerId: EnginePeer.Id?, threadId: Int64?) -> ChatTranslationVisit? {
    guard let visit, visit.peerId == peerId, threadId == nil else {
        return nil
    }
    return visit
}
