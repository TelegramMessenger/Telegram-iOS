import Foundation
import SwiftSignalKit
import ComponentFlow
import AccountContext
import TelegramCore
import TelegramNotices
import TelegramPresentationData
import TelegramUIPreferences
import TranslateUI
import CoreListComponentHost
import NewsFeedSupport
import NewsFeedComponents

/// A language's name in the app's language: the app's own string where it has one (the chat's translation bar's), else
/// the system's.
func newsTranslationLanguageName(_ code: String, strings: PresentationStrings) -> String {
    if let value = strings.primaryComponent.dict["Translation.Language.\(code)"] {
        return value
    }
    var interfaceLanguage = strings.baseLanguageCode
    let rawSuffix = "-raw"
    if interfaceLanguage.hasSuffix(rawSuffix) {
        interfaceLanguage = String(interfaceLanguage.dropLast(rawSuffix.count))
    }
    let locale = Locale(identifier: interfaceLanguage)
    // "pt-BR" by its region too, beside "pt".
    let name = code.contains("-") ? locale.localizedString(forIdentifier: code) : locale.localizedString(forLanguageCode: code)
    return name.map { $0.capitalized(with: locale) } ?? code.uppercased()
}

/// The language For you's translation is offered in (the prompt) and turned on with (the settings sheet): the one the
/// app's message Translation translates into (the language last picked in its sheet, else the app's), as supported;
/// English otherwise.
func newsDefaultTranslationTarget(context: AccountContext, appSettings: TranslationSettings) -> String {
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let target = translationTargetLanguage(
        storedLanguage: appSettings.translateToLanguage,
        sourceLanguage: "",
        baseLanguage: strings.baseLanguageCode,
        ignoredLanguages: appSettings.ignoredLanguages ?? [],
        systemLanguages: systemLanguageCodes(),
        preferredLanguages: Locale.preferredLanguages
    )
    if supportedTranslationLanguages.contains(target) {
        return target
    }
    let normalized = normalizeTranslationLanguage(target)
    return supportedTranslationLanguages.contains(normalized) ? normalized : "en"
}

/// The app's translation settings (the message Translation sheet's language, Do Not Translate) and their changes.
func newsAppTranslationSettings(context: AccountContext) -> Signal<TranslationSettings, NoError> {
    return context.sharedContext.accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.translationSettings])
    |> map { sharedData -> TranslationSettings in
        return sharedData.entries[ApplicationSpecificSharedDataKeys.translationSettings]?.get(TranslationSettings.self) ?? .defaultSettings
    }
}

/// A post text's language (normalized, `normalizeTranslationLanguage`), or nil: links, mentions, hashtags and code are
/// left out (they read as English), a text with too few letters is too short to tell, and the recognizer must be at
/// least even on a language translation supports.
private func newsDetectedLanguage(text: String, entities: [MessageTextEntity]?) -> String? {
    let hypotheses = translationLanguageHypotheses(text: text, removing: translationLanguageIgnoredRanges(entities))
    guard hypotheses.letterCount >= 10, let best = hypotheses.best(among: Set(supportedTranslationLanguages)), best.probability >= 0.5 else {
        return nil
    }
    return best.code
}

/// A message as its translation shows it: the stored translation's text and entities in place of its own (the entities'
/// attribute replaced where it is: the compact row reads the last one, the bubble the first).
private func newsTranslatedMessage(_ message: EngineMessage, translation: TranslationMessageAttribute) -> EngineMessage {
    var attributes = message.attributes
    if let index = attributes.firstIndex(where: { $0 is TextEntitiesMessageAttribute }) {
        attributes[index] = TextEntitiesMessageAttribute(entities: translation.entities)
    } else if !translation.entities.isEmpty {
        attributes.append(TextEntitiesMessageAttribute(entities: translation.entities))
    }
    return EngineMessage(message._asMessage().withUpdatedText(translation.text).withUpdatedAttributes(attributes))
}

private func newsStoredTranslation(_ message: EngineMessage) -> TranslationMessageAttribute? {
    #if DEBUG
    if newsDebugHoldsTranslationsPending {
        return nil
    }
    #endif
    return message.attributes.first(where: { $0 is TranslationMessageAttribute }) as? TranslationMessageAttribute
}

#if DEBUG
/// `TG_NEWS_DEBUG_TRANSLATING=1` (a launch variable, debug builds): For you's translation reads no stored translation and
/// sends no request, so every post it would translate stays pending, shimmering, to check that on screen. Nothing is
/// stored or sent.
private let newsDebugHoldsTranslationsPending = ProcessInfo.processInfo.environment["TG_NEWS_DEBUG_TRANSLATING"] == "1"
#endif

/// For you's translation (layer 237, the server's notes: "Перевод For you", "Показ перевода"): the account's settings
/// (`EngineFeedSettings`, cached, another session's `updateForYouSettings` included), what each post shows
/// (`shown(post:messages:strings:)`), the requests for the posts near the screen (`scan`), "Show Original", and the
/// prompts at For you's top (`NewsForYouTranslationPrompts`): "Translate posts in other languages into ‹language›?", then
/// for that visit "Don't translate posts in" with language chips. The rules are NewsFeedSupport's
/// (`NewsForYouTranslation.swift`); languages there are normalized here.
final class NewsForYouTranslation {
    static let translateIdentity = AnyHashable("foryou-translate-prompt")
    static let exclusionsIdentity = AnyHashable("foryou-translate-exclusions")
    private static let otherChipId = AnyHashable("other")

    /// What the prompt's row shows: a pass runs only when it changes.
    private struct RowState: Equatable {
        var prompt: NewsForYouTranslationPrompt?
        var promptTarget: String
        var chips: [String]
        var selected: [String]
    }

    private let context: AccountContext
    private(set) var prompts = NewsForYouTranslationPrompts()
    /// The account's saved settings: nil until the device has them.
    private var settings: EngineFeedSettings?
    /// The app's translation settings (the message Translation sheet's language, Do Not Translate): the prompt's target
    /// and the languages the user reads.
    private var appSettings: TranslationSettings = .defaultSettings
    /// Exclusions picked here and not saved yet: shown and applied at once, saved a second after the last tap.
    private var pendingExclusions: [String]?
    private var exclusionsSaveTimer: SwiftSignalKit.Timer?
    private var isSavingExclusions = false
    private var savesExclusionsAgain = false
    private let exclusionsSaveDisposable = MetaDisposable()
    private let translateSaveDisposable = MetaDisposable()
    /// The chips' languages, fixed as they first show so they do not move under the user's taps.
    private var chipLanguages: [String]?
    /// Detected languages by message, for the text they were detected in.
    private var detected: [EngineMessage.Id: (textHash: Int, language: String?)] = [:]
    private var feedLanguages = NewsFeedLanguages()
    private var requests = NewsTranslationRequests()
    /// One `feed.translatePosts` at a time (the server rations them); the next scan takes the rest.
    private var isTranslating = false
    private let translateDisposable = MetaDisposable()
    /// Bumped when the requests in flight are dropped: an answer of an earlier generation is not recorded.
    private var requestGeneration = 0
    /// The target the requests in flight are for.
    private var requestTarget: String?
    /// Posts switched to their original ("Show Original"), for the screen's lifetime.
    private var originalPosts = Set<AnyHashable>()
    /// The messages near the screen whose translation is on its way (`NewsTranslationRequests.isPending`), from the last
    /// scan: their rows shimmer, as a chat's messages do while they are translated. A row only looks them up: the scan
    /// detects languages, a row's pass does not.
    private var pendingMessageIds = Set<EngineMessage.Id>()
    private var lastPendingMessageIds = Set<EngineMessage.Id>()
    /// What each post's row showed at its last build (`ShownState`), and the posts whose row switched since
    /// `takeSwitchedPosts`: For you animates a pass that switches posts on screen (`newsForYouTranslationSwitchAnimates`).
    private var shownStates: [AnyHashable: ShownState] = [:]
    private var switchedPosts = Set<AnyHashable>()
    private var stateDisposable: Disposable?
    private var lastRowState: RowState?
    private var lastRules: NewsForYouTranslationSettings?
    private var isUpdateScheduled = false

    /// The prompt's row, or what posts show (their translation pending included), changed: For you lays its rows out
    /// again.
    var updated: (() -> Void)?
    /// A save failed: the saved values show again.
    var saveFailed: (() -> Void)?
    /// What a scan decides by changed (the settings, the notice, the exclusions picked, a request's answer): the posts
    /// near the screen are scanned again, the window unchanged or not.
    var needsScan: (() -> Void)?
    /// Bumped with every change a scan reads beyond the feed: a scan of the same window and feed is skipped only while
    /// this holds (`NewsForYouFeedBinding.scanTranslations`).
    private(set) var scanVersion = 0
    /// "Other ›": the Do Not Translate picker, with the selection, reporting every change.
    var openDoNotTranslate: (([String], @escaping ([String]) -> Void) -> Void)?

    init(context: AccountContext) {
        self.context = context
    }

    deinit {
        self.stateDisposable?.dispose()
        self.exclusionsSaveDisposable.dispose()
        self.translateSaveDisposable.dispose()
        self.translateDisposable.dispose()
        self.exclusionsSaveTimer?.invalidate()
    }

    /// For you is first shown: the settings and notice are read from now on (all of it from the device).
    func start() {
        guard self.stateDisposable == nil else {
            return
        }
        let engine = self.context.engine
        let answered = engine.data.subscribe(TelegramEngine.EngineData.Item.Notices.Notice(key: ApplicationSpecificNotice.newsForYouTranslatePromptAnsweredKey()))
        |> map { notice -> Bool in
            return notice != nil
        }
        self.stateDisposable = (combineLatest(engine.feed.settings(), answered, newsAppTranslationSettings(context: self.context))
        |> deliverOnMainQueue).start(next: { [weak self] settings, answered, appSettings in
            guard let self else {
                return
            }
            self.settings = settings
            self.appSettings = appSettings
            self.prompts.facts.isTranslationOn = settings.map { $0.forYouTranslateToLanguage != nil }
            self.prompts.facts.answered = answered
            self.updatePromptFact()
            self.changed()
            self.scanInputsChanged()
        })
    }

    /// See `needsScan`.
    private func scanInputsChanged() {
        self.scanVersion += 1
        self.needsScan?()
    }

    /// News left its tab: the chips seen on this visit do not show again.
    func endVisit() {
        self.prompts.endVisit()
        self.changed()
    }

    // MARK: The rules

    /// The rules as they apply now: the saved target, and the exclusions picked here or saved. nil: translation off, or the
    /// settings not read yet.
    private var rules: NewsForYouTranslationSettings? {
        guard let settings = self.settings, let target = settings.forYouTranslateToLanguage else {
            return nil
        }
        let excluded = self.pendingExclusions ?? settings.forYouDoNotTranslateLanguages.map(normalizeTranslationLanguage)
        return NewsForYouTranslationSettings(target: target, targetLanguage: normalizeTranslationLanguage(target), excludedLanguages: Set(excluded))
    }

    /// The exclusions the chips show selected: picked here, else saved.
    private var selectedExclusions: [String] {
        return self.pendingExclusions ?? (self.settings?.forYouDoNotTranslateLanguages ?? []).map(normalizeTranslationLanguage)
    }

    /// A message's language, detected once for its text (`textHash`). Detected languages are the feed's (the prompt, the
    /// chips).
    private func language(of message: EngineMessage, textHash: Int) -> String? {
        guard !message.text.isEmpty else {
            return nil
        }
        if let cached = self.detected[message.id], cached.textHash == textHash {
            return cached.language
        }
        let language = newsDetectedLanguage(text: message.text, entities: message.textEntitiesAttribute?.entities)
        self.detected[message.id] = (textHash, language)
        if let language {
            self.feedLanguages.note(language, message: message.id)
        }
        return language
    }

    /// A message for the rules. `detectsAlways`: detect its language even with no translation stored for the target (the
    /// requests need it; what a row shows does not).
    private func translationMessage(_ message: EngineMessage, rules: NewsForYouTranslationSettings, detectsAlways: Bool) -> NewsTranslationMessage {
        let stored = newsStoredTranslation(message)?.toLang
        let hasText = !message.text.isEmpty
        // The text is hashed only where it is read: a request's key, a stored translation's language. A row's pass reads
        // every post.
        let needsLanguage = hasText && (detectsAlways || stored == rules.target)
        let textHash = needsLanguage ? message.text.hashValue : 0
        let language = needsLanguage ? self.language(of: message, textHash: textHash) : nil
        return NewsTranslationMessage(id: message.id, textHash: textHash, hasText: hasText, language: language, storedTranslation: stored)
    }

    /// A post's state under the current rules (nil: shown as stored, nothing to switch).
    private func state(post: AnyHashable, messages: [EngineMessage]) -> NewsPostTranslationState? {
        guard let rules = self.rules else {
            return nil
        }
        let translationMessages = messages.map { self.translationMessage($0, rules: rules, detectsAlways: false) }
        return newsPostTranslationState(translationMessages, settings: rules, showsOriginal: self.originalPosts.contains(post))
    }

    /// The target a post's translation is on its way into (a message of it pending, as the last scan found it), and that
    /// message's language, unless it is switched to its original or what the message shows already is that translation;
    /// nil otherwise. The rules are the current ones: a language excluded since the scan, or another target, shimmers no
    /// more.
    private func pendingTranslation(post: AnyHashable, messages: [EngineMessage], rules: NewsForYouTranslationSettings) -> (language: String, target: String)? {
        guard !self.pendingMessageIds.isEmpty, !self.originalPosts.contains(post) else {
            return nil
        }
        for message in messages where self.pendingMessageIds.contains(message.id) {
            guard newsStoredTranslation(message)?.toLang != rules.target, let language = self.detected[message.id]?.language else {
                continue
            }
            if language != rules.targetLanguage && !rules.excludedLanguages.contains(language) {
                return (language, rules.target)
            }
        }
        return nil
    }

    /// A post's messages as its row shows them, its badge, and whether its translation is on its way; nil when shown as
    /// stored.
    func shown(post: AnyHashable, messages: [EngineMessage], strings: PresentationStrings) -> NewsShownPost? {
        guard let rules = self.rules else {
            self.noteShown(post: post, state: ShownState(target: nil, indices: []))
            return nil
        }
        let pendingTranslation = self.pendingTranslation(post: post, messages: messages, rules: rules)
        let state = self.state(post: post, messages: messages)
        let chatTranslation = newsChatTranslation(state: state, pendingLanguage: pendingTranslation?.language, settings: rules)
        guard case let .translated(indices, source, target)? = state else {
            self.noteShown(post: post, state: ShownState(target: nil, indices: []))
            return pendingTranslation.map { NewsShownPost(messages: messages, translationBadge: nil, pendingTranslation: $0.target, chatTranslation: chatTranslation) }
        }
        self.noteShown(post: post, state: ShownState(target: target, indices: indices))
        var shownMessages = messages
        for index in indices {
            if let translation = newsStoredTranslation(messages[index]) {
                shownMessages[index] = newsTranslatedMessage(messages[index], translation: translation)
            }
        }
        let badge = NewsPostTranslationBadge(
            title: "\(source.uppercased()) \u{2192} \(target.uppercased())",
            accessibilityLabel: strings.News_Post_Translated(newsTranslationLanguageName(source, strings: strings), newsTranslationLanguageName(target, strings: strings)).string
        )
        return NewsShownPost(messages: shownMessages, translationBadge: badge, pendingTranslation: pendingTranslation?.target, chatTranslation: chatTranslation)
    }

    /// What a post's row shows of a translation: its target and the messages that show it (none: the original). An
    /// album's second message landing switches the post too.
    private struct ShownState: Equatable {
        let target: String?
        let indices: [Int]
    }

    private func noteShown(post: AnyHashable, state: ShownState) {
        if let previous = self.shownStates.updateValue(state, forKey: post), previous != state {
            self.switchedPosts.insert(post)
        }
    }

    /// The posts whose row switched between its original and its translation since the last call (a post's first build
    /// is no switch).
    func takeSwitchedPosts() -> Set<AnyHashable> {
        let result = self.switchedPosts
        self.switchedPosts.removeAll()
        return result
    }

    /// The post's menu item: Show Original while it shows its translation, Show Translation while switched to its
    /// original; nil when there is no translation to show.
    func menuState(post: AnyHashable, messages: [EngineMessage]) -> NewsPostTranslationState? {
        return self.state(post: post, messages: messages)
    }

    /// Show Original / Show Translation: the post's choice for the screen's lifetime.
    func toggleOriginal(post: AnyHashable) {
        if self.originalPosts.contains(post) {
            self.originalPosts.remove(post)
        } else {
            self.originalPosts.insert(post)
        }
        self.updated?()
    }

    // MARK: Requests

    /// The messages of the posts near the screen (`newsTranslationWindow`, in the feed's order, an album's one by one, ads
    /// left out): those to translate are asked for, a request at a time; with translation off and the prompt open to
    /// asking, their languages are detected for it.
    func scan(messages: [EngineMessage]) {
        guard self.stateDisposable != nil, let settings = self.settings else {
            return
        }
        var pending = Set<EngineMessage.Id>()
        if let rules = self.rules {
            let translationMessages = messages.map { self.translationMessage($0, rules: rules, detectsAlways: true) }
            if !self.isTranslating {
                let keys = self.requests.take(translationMessages, settings: rules)
                if !keys.isEmpty {
                    self.translate(keys, target: rules.target)
                }
            }
            for message in translationMessages where self.requests.isPending(message, settings: rules) {
                pending.insert(message.id)
            }
        } else if settings.forYouTranslateToLanguage == nil && self.prompts.facts.answered == false {
            for message in messages {
                let _ = self.language(of: message, textHash: message.text.hashValue)
            }
        }
        // A change lays the rows out again (`changed`); it is nothing a scan decides by, so it bumps no `scanVersion`.
        self.pendingMessageIds = pending
        self.updatePromptFact()
        // The rows are being laid out: their pass for the prompt runs on the next turn.
        self.changed(deferred: true)
    }

    private func translate(_ keys: [NewsTranslationRequestKey], target: String) {
        self.isTranslating = true
        self.requestTarget = target
        #if DEBUG
        if newsDebugHoldsTranslationsPending {
            // Never answered: the posts stay pending.
            return
        }
        #endif
        let generation = self.requestGeneration
        self.translateDisposable.set((self.context.engine.feed.translatePosts(ids: keys.map(\.id), toLanguage: target)
        |> deliverOnMainQueue).start(completed: { [weak self] in
            guard let self, self.requestGeneration == generation else {
                return
            }
            self.isTranslating = false
            self.requests.complete(keys)
            // An answer that stored nothing changes no row: the next posts are taken now, not at the next scroll.
            self.scanInputsChanged()
        }))
    }

    /// The target changed or translation was turned off: the requests in flight are dropped, so a late answer for the old
    /// target does not replace a translation for the new one.
    private func dropRequestsIfTargetChanged() {
        guard self.isTranslating, self.requestTarget != self.settings?.forYouTranslateToLanguage else {
            return
        }
        self.requestGeneration += 1
        self.translateDisposable.set(nil)
        self.isTranslating = false
        self.requestTarget = nil
        self.requests.cancelInFlight()
    }

    // MARK: Prompts

    /// The language the prompt offers.
    private var promptTarget: String {
        return newsDefaultTranslationTarget(context: self.context, appSettings: self.appSettings)
    }

    private func updatePromptFact() {
        let target = normalizeTranslationLanguage(self.promptTarget)
        // The languages the user reads: the app's Do Not Translate (the app's and the device's languages until it is set).
        let readLanguages = Set(effectiveIgnoredTranslationLanguages(context: self.context, ignoredLanguages: self.appSettings.ignoredLanguages).map(normalizeTranslationLanguage))
        self.prompts.facts.feedHasForeignPost = newsTranslationPromptApplies(feedLanguages: self.feedLanguages.ordered, targetLanguage: target, readLanguages: readLanguages)
    }

    /// The chips' languages: fixed at their first showing, with every language excluded since.
    private var chips: [String] {
        let selected = self.selectedExclusions
        var result = self.chipLanguages ?? []
        for language in selected where !result.contains(language) {
            result.append(language)
        }
        return result
    }

    /// The prompt's row at For you's top, if one shows.
    func item(environment: NewsFeedItemEnvironment) -> CoreListComponentItem? {
        guard let prompt = self.prompts.prompt else {
            return nil
        }
        let presentationData = environment.presentationData
        let strings = presentationData.strings
        let identity: AnyHashable
        let title: String
        let chips: [NewsChipsBlockComponent.Chip]
        let action: (AnyHashable) -> Void
        switch prompt {
        case .translate:
            identity = NewsForYouTranslation.translateIdentity
            title = strings.News_ForYou_Translate_Prompt(newsTranslationLanguageName(normalizeTranslationLanguage(self.promptTarget), strings: strings)).string
            // Two answers in the chips' unselected style, as Added's prompts.
            chips = [
                NewsChipsBlockComponent.Chip(id: AnyHashable(true), content: NewsChipContent(title: strings.News_ForYou_Translate_Action), isSelected: false),
                NewsChipsBlockComponent.Chip(id: AnyHashable(false), content: NewsChipContent(title: strings.Common_NotNow), isSelected: false)
            ]
            action = { [weak self] id in
                if let translates = id.base as? Bool {
                    self?.answer(translates: translates)
                }
            }
        case .exclusions:
            identity = NewsForYouTranslation.exclusionsIdentity
            title = strings.News_ForYou_DoNotTranslate_Title
            let selected = Set(self.selectedExclusions)
            chips = self.chips.map { language in
                NewsChipsBlockComponent.Chip(id: AnyHashable(language), content: NewsChipContent(title: newsTranslationLanguageName(language, strings: strings)), isSelected: selected.contains(language))
            } + [NewsChipsBlockComponent.Chip(id: NewsForYouTranslation.otherChipId, content: NewsChipContent(title: strings.News_ForYou_DoNotTranslate_Other), isSelected: false)]
            action = { [weak self] id in
                guard let self else {
                    return
                }
                if id == NewsForYouTranslation.otherChipId {
                    self.openOther()
                } else if let language = id.base as? String {
                    self.setExclusions(newsDoNotTranslateSelection(self.selectedExclusions, toggling: language))
                }
            }
        }
        return CoreListComponentItem(identity: identity, component: AnyComponent(NewsChipsBlockComponent(
            context: environment.context,
            theme: presentationData.theme,
            typography: NewsFeedTypography(lists: presentationData),
            title: title,
            chips: chips,
            action: action
        )))
    }

    /// The row's state and the rules as they are now: For you lays out again when either changed, at once or (from a list
    /// pass) on the next turn.
    private func changed(deferred: Bool = false) {
        let prompt = self.prompts.prompt
        let rowState = RowState(prompt: prompt, promptTarget: prompt == .translate ? self.promptTarget : "", chips: prompt == .exclusions ? self.chips : [], selected: prompt == .exclusions ? self.selectedExclusions : [])
        let rules = self.rules
        self.dropRequestsIfTargetChanged()
        guard rowState != self.lastRowState || rules != self.lastRules || self.pendingMessageIds != self.lastPendingMessageIds else {
            return
        }
        self.lastRowState = rowState
        self.lastRules = rules
        self.lastPendingMessageIds = self.pendingMessageIds
        if deferred {
            guard !self.isUpdateScheduled else {
                return
            }
            self.isUpdateScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else {
                    return
                }
                self.isUpdateScheduled = false
                self.updated?()
            }
        } else {
            self.updated?()
        }
    }

    /// Not Now: the prompt leaves, and that is the account's answer. Translate: the prompt stays, its taps ignored, while
    /// the target is saved with it alone excluded (the notes' "flags = 3"); saved, that is the answer, and the chips take
    /// the prompt's place for this visit. A failed save asks again.
    private func answer(translates: Bool) {
        guard self.prompts.prompt == .translate, !self.prompts.isSavingTranslate else {
            return
        }
        let engine = self.context.engine
        guard translates else {
            self.prompts.answerNotNow()
            self.changed()
            let _ = ApplicationSpecificNotice.setNewsForYouTranslatePromptAnswered(engine: engine).startStandalone()
            return
        }
        self.prompts.translateTapped()
        let target = self.promptTarget
        let targetLanguage = normalizeTranslationLanguage(target)
        self.translateSaveDisposable.set((engine.feed.setForYouTranslation(toLanguage: target, doNotTranslateLanguages: [targetLanguage])
        |> deliverOnMainQueue).start(next: { [weak self] settings in
            guard let self else {
                return
            }
            // The answer's whole settings (stored too): the chips read them before the cache's view reports them.
            self.settings = settings
            self.prompts.facts.isTranslationOn = settings.forYouTranslateToLanguage != nil
            self.chipLanguages = newsDoNotTranslateChips(targetLanguage: targetLanguage, feedLanguages: self.feedLanguages.ordered, excluded: settings.forYouDoNotTranslateLanguages.map(normalizeTranslationLanguage), popular: popularTranslationLanguages.map(normalizeTranslationLanguage))
            self.prompts.translateSaved()
            let _ = ApplicationSpecificNotice.setNewsForYouTranslatePromptAnswered(engine: engine).startStandalone()
            self.changed()
        }, error: { [weak self] _ in
            guard let self else {
                return
            }
            self.prompts.translateFailed()
            self.saveFailed?()
            self.changed()
        }))
    }

    /// The settings sheet's translation, saved as it closes (`toLanguage` nil: off; `doNotTranslate` nil keeps the saved
    /// list). It replaces exclusions picked on the chips and not saved yet, which the sheet did not show; the rows follow
    /// the answer through the cache. `completion` learns whether the server took it.
    func save(toLanguage: String?, doNotTranslate: [String]?, completion: @escaping (Bool) -> Void) {
        self.exclusionsSaveTimer?.invalidate()
        self.exclusionsSaveTimer = nil
        self.savesExclusionsAgain = false
        if self.pendingExclusions != nil {
            self.pendingExclusions = nil
            self.scanVersion += 1
            self.changed()
        }
        let _ = (self.context.engine.feed.setForYouTranslation(toLanguage: toLanguage, doNotTranslateLanguages: doNotTranslate)
        |> deliverOnMainQueue).startStandalone(error: { _ in
            completion(false)
        }, completed: {
            completion(true)
        })
    }

    private func openOther() {
        self.openDoNotTranslate?(self.selectedExclusions, { [weak self] selection in
            self?.setExclusions(selection)
        })
    }

    /// A chip tapped or the picker changed: the exclusions apply at once and are saved whole, with the current target, a
    /// second after the last change.
    private func setExclusions(_ selection: [String]) {
        guard self.settings?.forYouTranslateToLanguage != nil else {
            return
        }
        self.pendingExclusions = selection
        self.scanVersion += 1
        self.changed()
        self.exclusionsSaveTimer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: 1.0, repeat: false, completion: { [weak self] in
            guard let self else {
                return
            }
            self.exclusionsSaveTimer = nil
            self.saveExclusions()
        }, queue: Queue.mainQueue())
        self.exclusionsSaveTimer = timer
        timer.start()
    }

    /// One save at a time, each with the exclusions as they are when it goes out; a change during one is saved after it.
    private func saveExclusions() {
        guard !self.isSavingExclusions else {
            self.savesExclusionsAgain = true
            return
        }
        guard let selection = self.pendingExclusions, let target = self.settings?.forYouTranslateToLanguage else {
            return
        }
        self.isSavingExclusions = true
        self.exclusionsSaveDisposable.set((self.context.engine.feed.setForYouTranslation(toLanguage: target, doNotTranslateLanguages: selection)
        |> deliverOnMainQueue).start(next: { [weak self] settings in
            self?.settings = settings
        }, error: { [weak self] _ in
            self?.exclusionsSaveEnded(selection: selection, success: false)
        }, completed: { [weak self] in
            self?.exclusionsSaveEnded(selection: selection, success: true)
        }))
    }

    /// Saved, the cache has the selection (`settings` took the answer); failed, the saved one shows again. Either way a
    /// selection changed meanwhile goes next.
    private func exclusionsSaveEnded(selection: [String], success: Bool) {
        self.isSavingExclusions = false
        if self.pendingExclusions == selection {
            self.pendingExclusions = nil
            self.scanVersion += 1
        }
        if !success {
            self.saveFailed?()
        }
        self.changed()
        if self.savesExclusionsAgain {
            self.savesExclusionsAgain = false
            if self.exclusionsSaveTimer == nil {
                self.saveExclusions()
            }
        }
    }
}
