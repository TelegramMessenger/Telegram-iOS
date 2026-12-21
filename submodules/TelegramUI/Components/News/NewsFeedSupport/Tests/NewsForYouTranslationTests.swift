import XCTest
import TelegramCore
@testable import NewsFeedSupport

/// For you's translation (layer 237): which messages are translated and shown so, the requests, the prompts and chips.
final class NewsForYouTranslationTests: XCTestCase {
    private func id(_ value: Int32) -> EngineMessage.Id {
        return EngineMessage.Id(peerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.Cloud, id: value)
    }

    private func message(_ value: Int32, language: String? = "ru", stored: String? = nil, text: Int = 1, hasText: Bool = true) -> NewsTranslationMessage {
        return NewsTranslationMessage(id: self.id(value), textHash: text, hasText: hasText, language: language, storedTranslation: stored)
    }

    private let english = NewsForYouTranslationSettings(target: "en", targetLanguage: "en", excludedLanguages: ["en"])

    // MARK: Display

    // A stored translation into the current target shows for a language translation takes.
    func testATranslationIntoTheTargetShows() {
        XCTAssertTrue(newsTranslationShows(self.message(1, stored: "en"), settings: self.english, showsOriginal: false))
    }

    // One stored under another target, translation off, the post's original asked for: the original shows.
    func testAnythingElseShowsTheOriginal() {
        XCTAssertFalse(newsTranslationShows(self.message(1, stored: "de"), settings: self.english, showsOriginal: false))
        XCTAssertFalse(newsTranslationShows(self.message(1, stored: "en"), settings: nil, showsOriginal: false))
        XCTAssertFalse(newsTranslationShows(self.message(1, stored: "en"), settings: self.english, showsOriginal: true))
        XCTAssertFalse(newsTranslationShows(self.message(1, stored: nil), settings: self.english, showsOriginal: false))
    }

    // A language excluded since the translation was stored, or one now the target, shows its original at once; so does a
    // message whose language is unknown.
    func testTheCurrentRulesApplyToStoredTranslations() {
        var settings = self.english
        settings.excludedLanguages.insert("ru")
        XCTAssertFalse(newsTranslationShows(self.message(1, stored: "en"), settings: settings, showsOriginal: false))
        XCTAssertFalse(newsTranslationShows(self.message(1, language: "en", stored: "en"), settings: self.english, showsOriginal: false))
        XCTAssertFalse(newsTranslationShows(self.message(1, language: nil, stored: "en"), settings: self.english, showsOriginal: false))
    }

    // The target is matched as saved: a "pt-BR" target shows "pt-BR" translations, and Portuguese posts are not translated
    // into it.
    func testTheTargetIsMatchedAsSaved() {
        let settings = NewsForYouTranslationSettings(target: "pt-BR", targetLanguage: "pt", excludedLanguages: [])
        XCTAssertTrue(newsTranslationShows(self.message(1, stored: "pt-BR"), settings: settings, showsOriginal: false))
        XCTAssertFalse(newsTranslationShows(self.message(1, stored: "pt"), settings: settings, showsOriginal: false))
        XCTAssertFalse(newsTranslationIsNeeded(self.message(1, language: "pt"), settings: settings))
    }

    // A post's state: the messages showing their translation (an album's one by one) and the first one's language; the
    // original when the post was switched to it; nothing when no message would show a translation.
    func testAPostsState() {
        let album = [self.message(1, language: nil, hasText: false), self.message(2, stored: "en"), self.message(3, language: "de", stored: "en")]
        XCTAssertEqual(newsPostTranslationState(album, settings: self.english, showsOriginal: false), .translated(indices: [1, 2], source: "ru", target: "en"))
        XCTAssertEqual(newsPostTranslationState(album, settings: self.english, showsOriginal: true), .original)
        XCTAssertNil(newsPostTranslationState([self.message(1)], settings: self.english, showsOriginal: true))
        XCTAssertNil(newsPostTranslationState(album, settings: nil, showsOriginal: false))
    }

    // MARK: Requests

    // Only messages with text in a language translation takes, with nothing stored for the target, are asked for.
    func testWhatIsAskedFor() {
        var requests = NewsTranslationRequests()
        let messages = [
            self.message(1),
            self.message(2, stored: "en"),
            self.message(3, language: "en"),
            self.message(4, language: nil),
            self.message(5, language: nil, hasText: false),
            self.message(6, stored: "de")
        ]
        XCTAssertEqual(requests.take(messages, settings: self.english).map(\.id), [self.id(1), self.id(6)])
    }

    // Nothing is asked twice while in flight, nor again once answered without a translation (the server would answer the
    // same after every pass).
    func testAMessageIsAskedOnce() {
        var requests = NewsTranslationRequests()
        let keys = requests.take([self.message(1)], settings: self.english)
        XCTAssertEqual(keys.count, 1)
        XCTAssertTrue(requests.take([self.message(1)], settings: self.english).isEmpty)
        requests.complete(keys)
        XCTAssertTrue(requests.take([self.message(1)], settings: self.english).isEmpty)
    }

    // An edited text, or another target, is another request.
    func testAnEditOrAnotherTargetAsksAgain() {
        var requests = NewsTranslationRequests()
        requests.complete(requests.take([self.message(1)], settings: self.english))
        XCTAssertEqual(requests.take([self.message(1, text: 2)], settings: self.english).count, 1)
        let german = NewsForYouTranslationSettings(target: "de", targetLanguage: "de", excludedLanguages: [])
        XCTAssertEqual(requests.take([self.message(1)], settings: german).count, 1)
    }

    // A translation answered and seen, then replaced by another (a late answer for an earlier target), is asked again.
    func testAReplacedTranslationIsAskedAgain() {
        var requests = NewsTranslationRequests()
        requests.complete(requests.take([self.message(1)], settings: self.english))
        XCTAssertTrue(requests.take([self.message(1, stored: "en")], settings: self.english).isEmpty)
        XCTAssertEqual(requests.take([self.message(1, stored: "de")], settings: self.english).count, 1)
    }

    // Requests dropped with a change of target may be asked again when the target comes back.
    func testCancelledRequestsMayBeAskedAgain() {
        var requests = NewsTranslationRequests()
        XCTAssertEqual(requests.take([self.message(1)], settings: self.english).count, 1)
        requests.cancelInFlight()
        XCTAssertEqual(requests.take([self.message(1)], settings: self.english).count, 1)
    }

    // A translation is on its way (the row shimmers) for a message to translate, asked or still to ask, until it is
    // answered: stored, the message is no longer to translate; answered without one, it is never asked again.
    func testATranslationIsPendingUntilAnswered() {
        var requests = NewsTranslationRequests()
        XCTAssertTrue(requests.isPending(self.message(1), settings: self.english))
        let keys = requests.take([self.message(1)], settings: self.english)
        XCTAssertTrue(requests.isPending(self.message(1), settings: self.english))
        requests.complete(keys)
        XCTAssertFalse(requests.isPending(self.message(1), settings: self.english))
        XCTAssertFalse(requests.isPending(self.message(1, stored: "en"), settings: self.english))
    }

    // Nothing is pending for a message not to translate: in the target or an excluded language, of no known language,
    // without text, or translated into the target already.
    func testOnlyAMessageToTranslateIsPending() {
        let requests = NewsTranslationRequests()
        let settings = NewsForYouTranslationSettings(target: "en", targetLanguage: "en", excludedLanguages: ["de"])
        XCTAssertFalse(requests.isPending(self.message(1, language: "en"), settings: settings))
        XCTAssertFalse(requests.isPending(self.message(2, language: "de"), settings: settings))
        XCTAssertFalse(requests.isPending(self.message(3, language: nil), settings: settings))
        XCTAssertFalse(requests.isPending(self.message(4, hasText: false), settings: settings))
        XCTAssertFalse(requests.isPending(self.message(5, stored: "en"), settings: settings))
        XCTAssertTrue(requests.isPending(self.message(6, stored: "de"), settings: settings))
    }

    // A request dropped with a change of target, and a replaced translation, are asked again: pending.
    func testWhatIsAskedAgainIsPending() {
        var requests = NewsTranslationRequests()
        let _ = requests.take([self.message(1)], settings: self.english)
        requests.cancelInFlight()
        XCTAssertTrue(requests.isPending(self.message(1), settings: self.english))
        requests.complete(requests.take([self.message(2)], settings: self.english))
        let _ = requests.take([self.message(2, stored: "en")], settings: self.english)
        XCTAssertTrue(requests.isPending(self.message(2, stored: "de"), settings: self.english))
        // An edited text is another request.
        XCTAssertTrue(requests.isPending(self.message(2, text: 2), settings: self.english))
    }

    // The window: the posts on screen, a few above, more below; the first ones before the list is laid out.
    func testTheWindow() {
        XCTAssertEqual(newsTranslationWindow(postCount: 100, visible: [10, 11, 12]), 7 ..< 25)
        XCTAssertEqual(newsTranslationWindow(postCount: 14, visible: [1, 2]), 0 ..< 14)
        XCTAssertEqual(newsTranslationWindow(postCount: 100, visible: []), 0 ..< 12)
        XCTAssertEqual(newsTranslationWindow(postCount: 0, visible: [3]), 0 ..< 0)
    }

    // MARK: The feed's languages

    // Most messages first, then the first seen; a message counts once.
    func testTheFeedsLanguages() {
        var languages = NewsFeedLanguages()
        languages.note("de", message: self.id(1))
        languages.note("ru", message: self.id(2))
        languages.note("ru", message: self.id(3))
        languages.note("ru", message: self.id(3))
        languages.note("fa", message: self.id(4))
        XCTAssertEqual(languages.ordered, ["ru", "de", "fa"])
    }

    // The prompt is worth asking for a language neither the target nor one the user reads.
    func testThePromptNeedsAForeignLanguage() {
        XCTAssertTrue(newsTranslationPromptApplies(feedLanguages: ["en", "de"], targetLanguage: "en", readLanguages: ["ru"]))
        XCTAssertFalse(newsTranslationPromptApplies(feedLanguages: ["en", "ru"], targetLanguage: "en", readLanguages: ["ru"]))
        XCTAssertFalse(newsTranslationPromptApplies(feedLanguages: [], targetLanguage: "en", readLanguages: []))
    }

    // MARK: Prompts

    private func facts(on: Bool? = false, answered: Bool? = false, foreign: Bool = true) -> NewsForYouTranslationPromptFacts {
        return NewsForYouTranslationPromptFacts(isTranslationOn: on, answered: answered, feedHasForeignPost: foreign)
    }

    // Nothing shows before the settings and the notice are read: never on the defaults.
    func testNothingShowsBeforeEveryFactIsRead() {
        XCTAssertNil(NewsForYouTranslationPrompts().prompt)
        XCTAssertNil(NewsForYouTranslationPrompts(facts: self.facts(on: nil)).prompt)
        XCTAssertNil(NewsForYouTranslationPrompts(facts: self.facts(answered: nil)).prompt)
    }

    // The Translate prompt: translation off, a foreign post loaded, unanswered.
    func testTheTranslatePrompt() {
        XCTAssertEqual(NewsForYouTranslationPrompts(facts: self.facts()).prompt, .translate)
        XCTAssertNil(NewsForYouTranslationPrompts(facts: self.facts(on: true)).prompt)
        XCTAssertNil(NewsForYouTranslationPrompts(facts: self.facts(answered: true)).prompt)
        XCTAssertNil(NewsForYouTranslationPrompts(facts: self.facts(foreign: false)).prompt)
    }

    // Not Now takes the prompt away at once.
    func testNotNowTakesThePromptAway() {
        var prompts = NewsForYouTranslationPrompts(facts: self.facts())
        prompts.answerNotNow()
        XCTAssertNil(prompts.prompt)
    }

    // Translate keeps the prompt while its save is out, the cache reporting translation on meanwhile included; a failed
    // save asks again.
    func testTranslateKeepsThePromptUntilItsSaveAnswers() {
        var prompts = NewsForYouTranslationPrompts(facts: self.facts())
        prompts.translateTapped()
        XCTAssertTrue(prompts.isSavingTranslate)
        XCTAssertEqual(prompts.prompt, .translate)
        prompts.facts.isTranslationOn = true
        XCTAssertEqual(prompts.prompt, .translate)
        prompts.facts.isTranslationOn = false
        prompts.translateFailed()
        XCTAssertFalse(prompts.isSavingTranslate)
        XCTAssertEqual(prompts.prompt, .translate)
    }

    // Translate saved: the chips take the prompt's place for the visit, while translation stays on.
    func testTheChipsFollowTranslateForTheVisit() {
        var prompts = NewsForYouTranslationPrompts(facts: self.facts())
        prompts.translateTapped()
        prompts.facts.isTranslationOn = true
        prompts.translateSaved()
        XCTAssertEqual(prompts.prompt, .exclusions)
        prompts.facts.answered = true
        XCTAssertEqual(prompts.prompt, .exclusions)
        prompts.facts.isTranslationOn = false
        XCTAssertNil(prompts.prompt)
        prompts.facts.isTranslationOn = true
        prompts.endVisit()
        XCTAssertNil(prompts.prompt)
    }

    // MARK: The switch's animation

    // A post on screen switching in a pass that changes nothing else animates.
    func testASwitchOnScreenAnimates() {
        let rows: [AnyHashable] = ["a", "b", "c"]
        XCTAssertTrue(newsForYouTranslationSwitchAnimates(switchedPosts: ["b"], visibleRows: ["a", "b"], rowsBefore: rows, rowsAfter: rows, isFeedShown: true, isMoving: false))
        XCTAssertTrue(newsForYouTranslationSwitchAnimates(switchedPosts: ["b", "z"], visibleRows: ["b"], rowsBefore: rows, rowsAfter: rows, isFeedShown: true, isMoving: false))
    }

    // Nothing switched on screen: the pass stays immediate.
    func testASwitchOffScreenDoesNotAnimate() {
        let rows: [AnyHashable] = ["a", "b", "c"]
        XCTAssertFalse(newsForYouTranslationSwitchAnimates(switchedPosts: ["c"], visibleRows: ["a", "b"], rowsBefore: rows, rowsAfter: rows, isFeedShown: true, isMoving: false))
        XCTAssertFalse(newsForYouTranslationSwitchAnimates(switchedPosts: [], visibleRows: ["a", "b"], rowsBefore: rows, rowsAfter: rows, isFeedShown: true, isMoving: false))
    }

    // Rows going in or out in the same pass, a moving list, or For you not shown: immediate.
    func testOtherChangesKeepThePassImmediate() {
        let rows: [AnyHashable] = ["a", "b", "c"]
        XCTAssertFalse(newsForYouTranslationSwitchAnimates(switchedPosts: ["b"], visibleRows: ["b"], rowsBefore: rows, rowsAfter: ["new", "a", "b", "c"], isFeedShown: true, isMoving: false))
        XCTAssertFalse(newsForYouTranslationSwitchAnimates(switchedPosts: ["b"], visibleRows: ["b"], rowsBefore: rows, rowsAfter: ["a", "b"], isFeedShown: true, isMoving: false))
        XCTAssertFalse(newsForYouTranslationSwitchAnimates(switchedPosts: ["b"], visibleRows: ["b"], rowsBefore: rows, rowsAfter: rows, isFeedShown: true, isMoving: true))
        XCTAssertFalse(newsForYouTranslationSwitchAnimates(switchedPosts: ["b"], visibleRows: ["b"], rowsBefore: rows, rowsAfter: rows, isFeedShown: false, isMoving: false))
    }

    // MARK: Chips

    // The target, the feed's languages, the excluded ones, then popular ones, eight in all, without repeats.
    func testTheChipsOrder() {
        let chips = newsDoNotTranslateChips(targetLanguage: "en", feedLanguages: ["ru", "en", "de"], excluded: ["en"], popular: ["en", "ar", "zh", "fr", "de", "it", "ja", "ko"])
        XCTAssertEqual(chips, ["en", "ru", "de", "ar", "zh", "fr", "it", "ja"])
    }

    // An excluded language always has its chip.
    func testAnExcludedLanguageAlwaysHasAChip() {
        let chips = newsDoNotTranslateChips(targetLanguage: "en", feedLanguages: ["ru", "de"], excluded: ["en", "fa"], popular: ["ar", "zh", "fr", "it", "ja", "ko"], limit: 4)
        XCTAssertEqual(chips, ["en", "ru", "de", "fa"])
        let tight = newsDoNotTranslateChips(targetLanguage: "en", feedLanguages: ["ru", "de", "uk"], excluded: ["fa"], popular: [], limit: 3)
        XCTAssertEqual(tight, ["en", "ru", "de", "fa"])
    }

    // A chip toggles its language and keeps the others.
    func testAChipToggles() {
        XCTAssertEqual(newsDoNotTranslateSelection(["en"], toggling: "ru"), ["en", "ru"])
        XCTAssertEqual(newsDoNotTranslateSelection(["en", "ru"], toggling: "en"), ["ru"])
    }
}
