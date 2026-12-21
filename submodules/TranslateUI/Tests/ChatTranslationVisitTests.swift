import XCTest
import SwiftSignalKit
import TelegramCore
import AccountContext
@testable import TranslateUI

/// A chat opened from a post News' For you shows translated, shown in the feed's language for that visit.
final class ChatTranslationVisitTests: XCTestCase {
    private func state(fromLang: String = "ru", toLang: String? = nil, isEnabled: Bool) -> ChatTranslationState {
        return ChatTranslationState(baseLang: "en", fromLang: fromLang, timestamp: 100, toLang: toLang, isEnabled: isEnabled)
    }

    private static let peerId = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(1234))
    private let visit = ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "ru", toLang: "pt")

    private func languages(_ state: ChatTranslationState?, _ visit: ChatTranslationVisit?, isPremium: Bool = true, autoTranslate: Bool = false, base: String = "en") -> [String]? {
        return chatTranslationLanguages(state: state, visit: visit, isPremium: isPremium, autoTranslate: autoTranslate, baseLanguageCode: base).map { [$0.fromLang, $0.toLang] }
    }

    func testWithoutAVisitTheStoredStateDecidesAsBefore() {
        XCTAssertEqual(self.languages(self.state(toLang: "en", isEnabled: true), nil), ["ru", "en"])
        XCTAssertNil(self.languages(self.state(toLang: "en", isEnabled: false), nil))
        XCTAssertNil(self.languages(nil, nil))
        // Translating a chat takes Premium, or the channel's own auto-translation.
        XCTAssertNil(self.languages(self.state(toLang: "en", isEnabled: true), nil, isPremium: false))
        XCTAssertEqual(self.languages(self.state(toLang: "en", isEnabled: true), nil, isPremium: false, autoTranslate: true), ["ru", "en"])
        // No target: the app's language, without its "-raw" suffix; a stored target is normalized.
        XCTAssertEqual(self.languages(self.state(isEnabled: true), nil, base: "de-raw"), ["ru", "de"])
        XCTAssertEqual(self.languages(self.state(toLang: "pt-BR", isEnabled: true), nil), ["ru", "pt"])
    }

    func testAVisitTranslatesWhateverIsStored() {
        // None stored: Translate Entire Chats off, or a language the app does not translate.
        XCTAssertEqual(self.languages(nil, self.visit), ["ru", "pt"])
        XCTAssertEqual(self.languages(self.state(toLang: "en", isEnabled: false), self.visit), ["ru", "pt"])
        XCTAssertEqual(self.languages(self.state(toLang: "fr", isEnabled: true), self.visit), ["ru", "pt"])
    }

    func testAVisitShowsTheTranslationsStoredUnderTheFeedsTarget() {
        // The feed stores its translations under its target as saved; normalized, "pt-BR" would not match them.
        XCTAssertEqual(self.languages(nil, ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "ru", toLang: "pt-BR")), ["ru", "pt-BR"])
        XCTAssertEqual(self.languages(nil, ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "nb", toLang: "en")), ["no", "en"])
    }

    // The media viewer opened from a chat shows its captions in the history's language: the visit's while it lasts.
    // Without a visit its rule is as before, the stored state's normalized target, Premium or not.
    func testTheViewerShowsTheHistorysLanguage() {
        func viewer(_ state: ChatTranslationState?, _ visit: ChatTranslationVisit?, isPremium: Bool = true) -> String? {
            return chatTranslationViewerLanguage(stored: state, visit: visit, isPremium: isPremium, baseLang: "en")
        }
        XCTAssertEqual(viewer(self.state(toLang: "pt-BR", isEnabled: true), nil), "pt")
        XCTAssertEqual(viewer(self.state(isEnabled: true), nil, isPremium: false), "en")
        XCTAssertNil(viewer(self.state(toLang: "de", isEnabled: false), nil))
        XCTAssertNil(viewer(nil, nil))

        let visit = ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "ru", toLang: "pt-BR")
        XCTAssertEqual(viewer(nil, visit), "pt-BR", "as the feed stored it")
        XCTAssertEqual(viewer(self.state(toLang: "de", isEnabled: true), visit), "pt-BR")
        XCTAssertNil(viewer(nil, visit, isPremium: false))
        XCTAssertEqual(viewer(self.state(toLang: "de", isEnabled: true), visit, isPremium: false), "de")

        var off = visit
        off.isEnabled = false
        XCTAssertNil(viewer(self.state(toLang: "de", isEnabled: true), off), "Show Original over a chat stored on")
    }

    func testAVisitNeedsPremium() {
        XCTAssertNil(self.languages(nil, self.visit, isPremium: false))
        XCTAssertNil(self.languages(self.state(toLang: "en", isEnabled: false), self.visit, isPremium: false, autoTranslate: true))
        XCTAssertEqual(self.languages(self.state(toLang: "en", isEnabled: true), self.visit, isPremium: false, autoTranslate: true), ["ru", "en"])
    }

    func testTheBarShowsTheVisit() {
        XCTAssertEqual(chatTranslationStateShown(stored: nil, visit: self.visit, isPremium: true, baseLang: "en"), ChatTranslationState(baseLang: "en", fromLang: "ru", timestamp: nil, toLang: "pt", isEnabled: true))
        let stored = ChatTranslationState(baseLang: "de", fromLang: "uk", timestamp: 100, toLang: "fr", isEnabled: false)
        XCTAssertEqual(chatTranslationStateShown(stored: stored, visit: self.visit, isPremium: true, baseLang: "en"), ChatTranslationState(baseLang: "de", fromLang: "ru", timestamp: 100, toLang: "pt", isEnabled: true))
        XCTAssertEqual(chatTranslationStateShown(stored: stored, visit: nil, isPremium: true, baseLang: "en"), stored)
        // Without Premium the history shows no visit, so neither does the bar.
        XCTAssertEqual(chatTranslationStateShown(stored: stored, visit: self.visit, isPremium: false, baseLang: "en"), stored)
        XCTAssertNil(chatTranslationStateShown(stored: nil, visit: self.visit, isPremium: false, baseLang: "en"))
    }

    func testThePinnedMessageTakesTheHistorysTarget() {
        let shown = ChatTranslationState(baseLang: "en", fromLang: "ru", timestamp: nil, toLang: "pt-BR", isEnabled: true)
        let visit = ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "ru", toLang: "pt-BR")
        // A visit's target as given, as the history's: normalized, the panel would ask for "pt" and replace the feed's "pt-BR".
        XCTAssertEqual(chatTranslationMessagesLanguage(shown: shown, visit: visit, isPremium: true, baseLang: "en"), "pt-BR")
        // Without a visit, or without Premium (no visit shows then), the shown target normalized, as before.
        XCTAssertEqual(chatTranslationMessagesLanguage(shown: shown, visit: nil, isPremium: true, baseLang: "en"), "pt")
        XCTAssertEqual(chatTranslationMessagesLanguage(shown: shown, visit: visit, isPremium: false, baseLang: "en"), "pt")
        let noTarget = ChatTranslationState(baseLang: "en", fromLang: "ru", timestamp: nil, toLang: nil, isEnabled: true)
        XCTAssertEqual(chatTranslationMessagesLanguage(shown: noTarget, visit: nil, isPremium: true, baseLang: "nb"), "no")
    }

    /// The history subscribes to its state and visit as it is made, and the chat sets the visit milliseconds later, while
    /// the stored state's first value may still be on its way from Postbox's queue. The history takes them on the main
    /// queue, where `deliverOn` runs a value at once on its own queue and queues one from elsewhere: a pair made off the
    /// main queue before the visit came landed after it, and the chat showed no visit until it closed (a compact row's
    /// preview, untranslated under its "Show Original", recorded on Simulator C 2026-12-17).
    func testAVisitSetWhileTheStoredStateIsOnItsWayIsNotLost() {
        let state = ValuePipe<ChatTranslationState?>()
        let visit = ValuePromise<ChatTranslationVisit?>(nil, ignoreRepeated: true)
        var received: [ChatTranslationVisit?] = []
        let disposable = (chatTranslationStateWithVisit(state: state.signal(), visit: visit.get()) |> deliverOnMainQueue).start(next: { value in
            received.append(value.1)
        })
        // The stored state arrives on another thread before the visit, while the main queue is busy making the chat.
        let stateArrived = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            state.putNext(nil)
            stateArrived.signal()
        }
        stateArrived.wait()
        visit.set(self.visit)
        // The main queue then runs what was queued for it.
        let drained = self.expectation(description: "the main queue ran what was queued")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        self.wait(for: [drained], timeout: 2.0)
        XCTAssertFalse(received.isEmpty)
        XCTAssertEqual(received.last ?? nil, self.visit)
        disposable.dispose()
    }

    /// The bar subscribes from a background queue (inside its `mapToSignal`), where the visit's promise hands over its
    /// value at once: queued from there for the main queue, it landed after a visit set on the main queue meanwhile, and
    /// the bar kept the older one (the review of 2026-12-17).
    func testAVisitSetWhileTheBarSubscribesOnAnotherQueueIsNotLost() {
        let visit = ValuePromise<ChatTranslationVisit?>(nil, ignoreRepeated: true)
        var received: [ChatTranslationVisit?] = []
        let disposable = MetaDisposable()
        let subscribed = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            disposable.set((chatTranslationStateWithVisit(state: .single(nil), visit: visit.get()) |> deliverOnMainQueue).start(next: { value in
                received.append(value.1)
            }))
            subscribed.signal()
        }
        subscribed.wait()
        visit.set(self.visit)
        let drained = self.expectation(description: "the main queue ran what was queued")
        DispatchQueue.main.async {
            drained.fulfill()
        }
        self.wait(for: [drained], timeout: 2.0)
        XCTAssertFalse(received.isEmpty)
        XCTAssertEqual(received.last ?? nil, self.visit)
        disposable.dispose()
    }

    func testTheBarActsOnTheVisit() {
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .showOriginal), self.visitTurnedOff)
        XCTAssertNil(chatTranslationVisit(self.visit, afterBarAction: .doNotTranslate))
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .translate), self.visit)
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .changeLanguage("de")), ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "ru", toLang: "de"))
    }

    private var visitTurnedOff: ChatTranslationVisit {
        return ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "ru", toLang: "pt", isEnabled: false)
    }

    /// Show Original turns the visit off rather than ending it: the chat shows its messages as written, and the bar offers
    /// the visit's language again. Ended, a visit into a chat with nothing stored (Translate Entire Chats off) left no bar
    /// and no way back (the review of 2026-12-17).
    func testShowOriginalTurnsTheVisitOff() {
        let off = self.visitTurnedOff
        XCTAssertNil(self.languages(nil, off))
        XCTAssertEqual(chatTranslationStateShown(stored: nil, visit: off, isPremium: true, baseLang: "en"), ChatTranslationState(baseLang: "en", fromLang: "ru", timestamp: nil, toLang: "pt", isEnabled: false))
        // Translate turns it on again, another language too; Do Not Translate ends it.
        XCTAssertEqual(chatTranslationVisit(off, afterBarAction: .translate), self.visit)
        XCTAssertEqual(chatTranslationVisit(off, afterBarAction: .changeLanguage("de")), ChatTranslationVisit(peerId: ChatTranslationVisitTests.peerId, fromLang: "ru", toLang: "de"))
        XCTAssertNil(chatTranslationVisit(off, afterBarAction: .doNotTranslate))
    }

    /// Turned off, a visit shows the messages as written where the stored state is enabled in another language too. Ended,
    /// it left that language showing for a pass, until the bar's write turned the stored state off as well.
    func testAVisitTurnedOffShowsTheOriginalOverAnEnabledStoredState() {
        XCTAssertNil(self.languages(self.state(toLang: "fr", isEnabled: true), self.visitTurnedOff))
        let stored = self.state(toLang: "fr", isEnabled: true)
        XCTAssertEqual(chatTranslationStateShown(stored: stored, visit: self.visitTurnedOff, isPremium: true, baseLang: "en")?.isEnabled, false)
    }

    /// The bar shows a visit, on or off, whatever language it is from. Without a visit a state turned off in the app's own
    /// language hides it, having nothing to offer; a visit turned off there would have left no way back.
    func testTheBarShowsAVisitInTheAppsLanguage() {
        let off = ChatTranslationState(baseLang: "ru", fromLang: "ru", timestamp: nil, toLang: "pt", isEnabled: false)
        XCTAssertTrue(chatTranslationBarShows(shown: off, hasVisit: true, baseLanguageCode: "ru"))
        XCTAssertFalse(chatTranslationBarShows(shown: off, hasVisit: false, baseLanguageCode: "ru"))
        XCTAssertTrue(chatTranslationBarShows(shown: ChatTranslationState(baseLang: "ru", fromLang: "ru", timestamp: nil, toLang: "pt", isEnabled: true), hasVisit: false, baseLanguageCode: "ru"))
        XCTAssertTrue(chatTranslationBarShows(shown: ChatTranslationState(baseLang: "ru", fromLang: "uk", timestamp: nil, toLang: "pt", isEnabled: false), hasVisit: false, baseLanguageCode: "ru"))
        XCTAssertFalse(chatTranslationBarShows(shown: ChatTranslationState(baseLang: "ru", fromLang: "", timestamp: nil, toLang: "pt", isEnabled: false), hasVisit: true, baseLanguageCode: "ru"))
    }

    /// The bar of a thread the controller switched to in place acts on the thread's stored state only: the channel's visit
    /// stays as it was (the review of 2026-12-17; no path reaches it for a broadcast channel today).
    func testTheBarOfAnotherLocationLeavesTheVisit() {
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .showOriginal, atPeerId: ChatTranslationVisitTests.peerId, threadId: nil), self.visitTurnedOff)
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .showOriginal, atPeerId: ChatTranslationVisitTests.peerId, threadId: 7), self.visit)
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .changeLanguage("de"), atPeerId: ChatTranslationVisitTests.peerId, threadId: 7), self.visit)
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .doNotTranslate, atPeerId: ChatTranslationVisitTests.peerId, threadId: 7), self.visit)
        let other = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(5678))
        XCTAssertEqual(chatTranslationVisit(self.visit, afterBarAction: .doNotTranslate, atPeerId: other, threadId: nil), self.visit)
        XCTAssertNil(chatTranslationVisit(nil, afterBarAction: .translate, atPeerId: ChatTranslationVisitTests.peerId, threadId: nil))
    }

    func testAVisitIsItsChatsOnly() {
        let other = EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: EnginePeer.Id.Id._internalFromInt64Value(5678))
        XCTAssertEqual(chatTranslationVisit(self.visit, forPeerId: ChatTranslationVisitTests.peerId, threadId: nil), self.visit)
        XCTAssertNil(chatTranslationVisit(self.visit, forPeerId: other, threadId: nil))
        XCTAssertNil(chatTranslationVisit(self.visit, forPeerId: ChatTranslationVisitTests.peerId, threadId: 7))
        XCTAssertNil(chatTranslationVisit(self.visit, forPeerId: nil, threadId: nil))
        XCTAssertNil(chatTranslationVisit(nil, forPeerId: ChatTranslationVisitTests.peerId, threadId: nil))
    }
}
