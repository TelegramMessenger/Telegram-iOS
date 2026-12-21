import Foundation
import TelegramCore

// For you's translation (layer 237): which posts are translated, what a row shows, and the prompts at For you's top. The
// server's notes: docs/superpowers/specs/2026-12-05-news-layer-237-server-notes.md ("Перевод For you", "Показ перевода").
// Languages here are as the device's detection names them (TranslateUI's `normalizeTranslationLanguage`: "pt", never
// "pt-BR"); the caller normalizes the saved ones, which this module cannot.

/// The account's translation as the rules read it: on, with a target.
public struct NewsForYouTranslationSettings: Equatable {
    /// The saved target (`for_you_translate_to_lang`) as it is sent and as stored translations name it
    /// (`TranslationMessageAttribute.toLang`).
    public var target: String
    /// The target as detection names languages.
    public var targetLanguage: String
    /// The languages never translated: the saved exclusions, or the chips picked and not saved yet.
    public var excludedLanguages: Set<String>

    public init(target: String, targetLanguage: String, excludedLanguages: Set<String>) {
        self.target = target
        self.targetLanguage = targetLanguage
        self.excludedLanguages = excludedLanguages
    }
}

/// One message of a post as the rules see it.
public struct NewsTranslationMessage: Equatable {
    public var id: EngineMessage.Id
    /// The text's hash, 0 for no text: a request is for the text it translated, and an edit is another request.
    public var textHash: Int
    public var hasText: Bool
    /// Detected on the device; nil when unknown (no text to tell, a language translation does not support).
    public var language: String?
    /// The language of the translation stored on it (`TranslationMessageAttribute.toLang`), if any.
    public var storedTranslation: String?

    public init(id: EngineMessage.Id, textHash: Int, hasText: Bool, language: String?, storedTranslation: String?) {
        self.id = id
        self.textHash = textHash
        self.hasText = hasText
        self.language = language
        self.storedTranslation = storedTranslation
    }
}

/// Whether a message's language is one translation takes: known, neither the target nor excluded.
private func newsTranslationTakes(_ message: NewsTranslationMessage, settings: NewsForYouTranslationSettings) -> Bool {
    guard message.hasText, let language = message.language else {
        return false
    }
    return language != settings.targetLanguage && !settings.excludedLanguages.contains(language)
}

/// Whether a message shows its stored translation: translation on, the post not switched to its original, its language
/// one translation takes, and its translation into the current target. A translation stored under other settings (another
/// target, a language excluded since) never shows: the rules apply to what is on screen at once.
public func newsTranslationShows(_ message: NewsTranslationMessage, settings: NewsForYouTranslationSettings?, showsOriginal: Bool) -> Bool {
    guard let settings, !showsOriginal, message.storedTranslation == settings.target else {
        return false
    }
    return newsTranslationTakes(message, settings: settings)
}

/// Whether a message is to be translated: its language is one translation takes and nothing is stored for the target.
public func newsTranslationIsNeeded(_ message: NewsTranslationMessage, settings: NewsForYouTranslationSettings) -> Bool {
    return message.storedTranslation != settings.target && newsTranslationTakes(message, settings: settings)
}

/// What a post's row shows of its translation.
public enum NewsPostTranslationState: Equatable {
    /// Translated: the messages at these indices show their translation, from `source` (the first one's language).
    case translated(indices: [Int], source: String, target: String)
    /// A translation would show, but the post was switched to its original ("Show Original").
    case original
}

/// A post's state: nil when none of its messages has a translation to show under the current settings.
public func newsPostTranslationState(_ messages: [NewsTranslationMessage], settings: NewsForYouTranslationSettings?, showsOriginal: Bool) -> NewsPostTranslationState? {
    guard let settings else {
        return nil
    }
    let indices = messages.indices.filter { newsTranslationShows(messages[$0], settings: settings, showsOriginal: false) }
    guard let first = indices.first, let source = messages[first].language else {
        return nil
    }
    if showsOriginal {
        return .original
    }
    return .translated(indices: indices, source: source, target: settings.targetLanguage)
}

/// A translation request's key: a message, the target, the text translated.
public struct NewsTranslationRequestKey: Hashable {
    public var id: EngineMessage.Id
    public var target: String
    public var textHash: Int

    public init(id: EngineMessage.Id, target: String, textHash: Int) {
        self.id = id
        self.target = target
        self.textHash = textHash
    }
}

/// The translations asked for on a screen (`feed.translatePosts`). The engine reports neither failure nor an empty result
/// (the server could not translate), and stores one translation per message, so what was asked is remembered here: a
/// message is asked once per target and text, not again while in flight or once answered without a translation (asked
/// again, the server would answer the same, after every pass). One answered with a translation that something replaced
/// since (a late answer for an earlier target, the chat's own translation) is asked again.
public struct NewsTranslationRequests: Equatable {
    private var inFlight = Set<NewsTranslationRequestKey>()
    private var answered = Set<NewsTranslationRequestKey>()
    /// Answered, and seen with its translation afterwards.
    private var seenTranslated = Set<NewsTranslationRequestKey>()

    public init() {
    }

    /// The messages of `messages` (in order) to ask for now; they are in flight from now on.
    public mutating func take(_ messages: [NewsTranslationMessage], settings: NewsForYouTranslationSettings) -> [NewsTranslationRequestKey] {
        var result: [NewsTranslationRequestKey] = []
        for message in messages {
            let key = NewsTranslationRequestKey(id: message.id, target: settings.target, textHash: message.textHash)
            if message.storedTranslation == settings.target {
                if self.answered.contains(key) {
                    self.seenTranslated.insert(key)
                }
                continue
            }
            guard newsTranslationIsNeeded(message, settings: settings), !self.inFlight.contains(key) else {
                continue
            }
            if self.answered.contains(key) {
                guard self.seenTranslated.contains(key) else {
                    continue
                }
                self.answered.remove(key)
                self.seenTranslated.remove(key)
            }
            self.inFlight.insert(key)
            result.append(key)
        }
        return result
    }

    /// Whether a message's translation is on its way: it is to be translated and is asked for now or is still to be asked
    /// (once answered without a translation, never again for its text). Its row shimmers meanwhile, as a chat's message
    /// does while it is translated.
    public func isPending(_ message: NewsTranslationMessage, settings: NewsForYouTranslationSettings) -> Bool {
        guard newsTranslationIsNeeded(message, settings: settings) else {
            return false
        }
        let key = NewsTranslationRequestKey(id: message.id, target: settings.target, textHash: message.textHash)
        if self.inFlight.contains(key) {
            return true
        }
        if self.answered.contains(key) {
            // Answered with a translation that something replaced since: it is asked again.
            return self.seenTranslated.contains(key)
        }
        return true
    }

    /// A request's batches were answered (or failed).
    public mutating func complete(_ keys: [NewsTranslationRequestKey]) {
        for key in keys where self.inFlight.remove(key) != nil {
            self.answered.insert(key)
        }
    }

    /// The requests in flight were dropped (the target changed, translation was turned off): their messages may be asked
    /// again.
    public mutating func cancelInFlight() {
        self.inFlight.removeAll()
    }
}

/// The posts whose translations are asked for now: those on screen, the next `after` below (they come near as the feed is
/// read down) and `before` above. `visible`: the indices of the posts on screen; none (the list not laid out yet), the first
/// ones.
public func newsTranslationWindow(postCount: Int, visible: [Int], before: Int = 3, after: Int = 12) -> Range<Int> {
    guard postCount > 0 else {
        return 0 ..< 0
    }
    guard let first = visible.min(), let last = visible.max() else {
        return 0 ..< min(postCount, after)
    }
    let lower = max(0, min(first, postCount) - before)
    let upper = min(postCount, last + 1 + after)
    return lower ..< max(lower, upper)
}

/// The languages a feed's posts are in, counted by message as they are detected: most messages first, then the first seen.
public struct NewsFeedLanguages: Equatable {
    private var counts: [String: Int] = [:]
    private var order: [String] = []
    private var counted = Set<EngineMessage.Id>()

    public init() {
    }

    public mutating func note(_ language: String, message: EngineMessage.Id) {
        guard self.counted.insert(message).inserted else {
            return
        }
        if self.counts[language] == nil {
            self.order.append(language)
        }
        self.counts[language, default: 0] += 1
    }

    public var ordered: [String] {
        return self.order.enumerated().sorted(by: { lhs, rhs in
            let lhsCount = self.counts[lhs.element] ?? 0
            let rhsCount = self.counts[rhs.element] ?? 0
            if lhsCount != rhsCount {
                return lhsCount > rhsCount
            }
            return lhs.offset < rhs.offset
        }).map(\.element)
    }
}

/// Whether the feed's languages make the Translate prompt worth asking: one of them is neither the target nor a language
/// the user reads (the app's Do Not Translate).
public func newsTranslationPromptApplies(feedLanguages: [String], targetLanguage: String, readLanguages: Set<String>) -> Bool {
    return feedLanguages.contains(where: { $0 != targetLanguage && !readLanguages.contains($0) })
}

/// The prompts at the top of For you, each once per account (the user, 2026-12-05).
public enum NewsForYouTranslationPrompt: Equatable {
    /// "Translate posts in other languages into ‹target›?" with Translate and Not Now, until answered.
    case translate
    /// "Don't translate posts in", the language chips: for the visit Translate was answered on.
    case exclusions
}

/// What the prompts are decided by. nil: not read yet; nothing shows before everything is known.
public struct NewsForYouTranslationPromptFacts: Equatable {
    /// Translation is on: nil until the device has the account's settings (never the defaults').
    public var isTranslationOn: Bool?
    /// The Translate prompt was answered for the account on this device (`TelegramNotices`).
    public var answered: Bool?
    /// A loaded post is in a language neither the target nor one the user reads (`newsTranslationPromptApplies`).
    public var feedHasForeignPost: Bool

    public init(isTranslationOn: Bool? = nil, answered: Bool? = nil, feedHasForeignPost: Bool = false) {
        self.isTranslationOn = isTranslationOn
        self.answered = answered
        self.feedHasForeignPost = feedHasForeignPost
    }
}

/// The prompts' state: the facts as read, and what this screen did with them before its stored flag catches up.
///
/// The Translate prompt shows while translation is off, a loaded post is in another language and the account has not
/// answered it (Translate or Not Now). It stays while Translate's save is out, its taps ignored, and the chips take its
/// place when the save goes through, for the rest of that visit, while translation stays on: the row is replaced in one
/// pass rather than leaving and the chips coming a round trip later.
public struct NewsForYouTranslationPrompts: Equatable {
    public var facts: NewsForYouTranslationPromptFacts
    /// Not Now tapped, or Translate saved, here: the prompt is answered before the stored flag is read back.
    private var answeredHere = false
    /// Translate tapped, its save out.
    public private(set) var isSavingTranslate = false
    /// Translate was saved on this visit: the chips show until the visit ends.
    public private(set) var showsExclusionsThisVisit = false

    public init(facts: NewsForYouTranslationPromptFacts = NewsForYouTranslationPromptFacts()) {
        self.facts = facts
    }

    /// What the top of For you shows now.
    public var prompt: NewsForYouTranslationPrompt? {
        guard let isTranslationOn = self.facts.isTranslationOn else {
            return nil
        }
        if self.showsExclusionsThisVisit {
            return isTranslationOn ? .exclusions : nil
        }
        if self.isSavingTranslate {
            return .translate
        }
        guard let answered = self.facts.answered else {
            return nil
        }
        if !answered && !self.answeredHere && !isTranslationOn && self.facts.feedHasForeignPost {
            return .translate
        }
        return nil
    }

    /// Not Now tapped: the prompt leaves.
    public mutating func answerNotNow() {
        self.answeredHere = true
    }

    /// Translate tapped: the prompt stays until its save answers.
    public mutating func translateTapped() {
        self.isSavingTranslate = true
    }

    /// Translate's save failed: the prompt asks again.
    public mutating func translateFailed() {
        self.isSavingTranslate = false
    }

    /// Translate's save went through: the chips take the prompt's place for this visit.
    public mutating func translateSaved() {
        self.isSavingTranslate = false
        self.answeredHere = true
        self.showsExclusionsThisVisit = true
    }

    /// News left its tab.
    public mutating func endVisit() {
        self.showsExclusionsThisVisit = false
    }
}

/// The "Don't translate posts in" chips' languages: the target, the feed's languages, the languages excluded already, then
/// popular ones, `limit` in all, without repeats; an excluded language always has its chip, past the limit if need be.
public func newsDoNotTranslateChips(targetLanguage: String, feedLanguages: [String], excluded: [String], popular: [String], limit: Int = 8) -> [String] {
    var result: [String] = []
    for language in [targetLanguage] + feedLanguages + excluded + popular where !result.contains(language) {
        result.append(language)
    }
    var chips = Array(result.prefix(limit))
    for language in excluded where !chips.contains(language) {
        chips.append(language)
    }
    return chips
}

/// A language chip tapped: the exclusions with it toggled, the others kept as they are.
public func newsDoNotTranslateSelection(_ selection: [String], toggling language: String) -> [String] {
    if selection.contains(language) {
        return selection.filter { $0 != language }
    } else {
        return selection + [language]
    }
}

/// Whether For you's pass animates a switch of posts between their original and their translation (one that landed,
/// Show Original / Show Translation, the rules changed): as a chat's message takes its translation, the switched rows
/// crossfade their text and take their new heights on Show more's spring, the rows below moving with them (the user,
/// 2026-12-07). Only when a switched post is on screen and the pass changes nothing else: no rows going in or out (a
/// batch, an ad, a prompt, a load-more, each with its own rule), nothing moving the list (a finger, a fling), and For
/// you shown (the screen visible, its page selected, no search over it). Otherwise the pass stays immediate.
public func newsForYouTranslationSwitchAnimates(switchedPosts: Set<AnyHashable>, visibleRows: Set<AnyHashable>, rowsBefore: [AnyHashable], rowsAfter: [AnyHashable], isFeedShown: Bool, isMoving: Bool) -> Bool {
    guard isFeedShown, !isMoving, !switchedPosts.isDisjoint(with: visibleRows) else {
        return false
    }
    return rowsBefore == rowsAfter
}

/// The languages a post's channel opens in from For you (the chat's `ChatTranslationVisit`).
public struct NewsChatTranslation: Equatable {
    /// The post's language, as detection names it.
    public var fromLang: String
    /// The feed's target as saved, the name its stored translations carry (`TranslationMessageAttribute.toLang`).
    public var toLang: String

    public init(fromLang: String, toLang: String) {
        self.fromLang = fromLang
        self.toLang = toLang
    }
}

/// What a post's row shows of a translation, as its chat is to show it: translated, its language and the feed's target;
/// on its way (`pendingLanguage`, the language of the message the scan found pending), the same; nil when the row shows
/// the original (switched to it, or nothing of it to translate) or translation is off.
public func newsChatTranslation(state: NewsPostTranslationState?, pendingLanguage: String?, settings: NewsForYouTranslationSettings?) -> NewsChatTranslation? {
    guard let settings else {
        return nil
    }
    switch state {
    case let .translated(_, source, _):
        return NewsChatTranslation(fromLang: source, toLang: settings.target)
    case .original:
        return nil
    case nil:
        guard let pendingLanguage else {
            return nil
        }
        return NewsChatTranslation(fromLang: pendingLanguage, toLang: settings.target)
    }
}

/// The translation a post's open hands its chat: only with Premium, which a chat's translation takes, and with chat
/// translation available (`canTranslateChats`, the app config's); otherwise the chat opens as it would.
public func newsChatTranslationVisit(_ translation: NewsChatTranslation?, isPremium: Bool, chatTranslationAvailable: Bool) -> NewsChatTranslation? {
    guard isPremium, chatTranslationAvailable else {
        return nil
    }
    return translation
}
