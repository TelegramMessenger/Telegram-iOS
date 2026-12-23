import XCTest
import ChatInputDictationEngine
@testable import ChatInputDictation

/// "Downloading… N%" while a dictation's or a message's models download (spec 2026-11-16, decision 2).
final class ChatInputDictationDownloadTextTests: XCTestCase {
    private func text(_ progress: Double) -> String {
        return ChatInputDictationDownloadText.text(progress: progress, format: { "Downloading… \($0)" })
    }

    func testPercentIsFlooredAndClamped() {
        XCTAssertEqual(self.text(0.399), "Downloading… 39%")
        XCTAssertEqual(self.text(0.0), "Downloading… 0%")
        XCTAssertEqual(self.text(1.0), "Downloading… 100%")
        XCTAssertEqual(self.text(1.2), "Downloading… 100%")
        XCTAssertEqual(self.text(-0.1), "Downloading… 0%")
    }

    /// The user's call (2026-11-18): while Apple's on-device stand-in writes during a pack download, there is no line; it
    /// shows only when there is no stand-in, and only while something downloads.
    func testNoDownloadLineWhileAStandInWrites() {
        XCTAssertNil(ChatInputDictationDownloadText.shownProgress(0.4, standIn: .writing, isShown: true))
        XCTAssertNil(ChatInputDictationDownloadText.shownProgress(0.4, standIn: .writing, isShown: false))
        XCTAssertNil(ChatInputDictationDownloadText.shownProgress(nil, standIn: .writing, isShown: false))
        XCTAssertEqual(ChatInputDictationDownloadText.shownProgress(0.4, standIn: .none, isShown: false), 0.4)
        XCTAssertNil(ChatInputDictationDownloadText.shownProgress(nil, standIn: .none, isShown: true))
    }

    /// The review of the stand-in's fix pass (2026-11-18), overturning "hidden while asked for": while a stand-in is
    /// asked for (quick, no prompt), the line stays as it was. Up, it goes on showing the download (it goes only if Apple
    /// then writes: no blink at a refusal); not up, it doesn't come up (only if Apple refuses: no blink at a picked
    /// language's first audio, nor between two stand-ins at a switch).
    func testWhileAStandInIsAskedForTheLineStaysAsItWas() {
        XCTAssertEqual(ChatInputDictationDownloadText.shownProgress(0.45, standIn: .asking, isShown: true), 0.45)
        XCTAssertNil(ChatInputDictationDownloadText.shownProgress(0.1, standIn: .asking, isShown: false))
        XCTAssertNil(ChatInputDictationDownloadText.shownProgress(nil, standIn: .asking, isShown: true))
    }

    /// The `SFSpeechRecognizer` stand-in's locale (found by making a recognizer for each of the language's supported
    /// locales, on the main queue) is found once per language and given locale for the launch, none on device included.
    func testTheSpeechFrameworkLocaleIsFoundOncePerLanguageAndLocale() {
        var memory = ChatInputDictationStandInMemory()
        var finds = 0
        let brazil = Locale(identifier: "pt_BR")
        let first = memory.speechFrameworkLocale(language: "pt", locale: Locale(identifier: "pt"), find: {
            finds += 1
            return (brazil, "the device's region")
        })
        let second = memory.speechFrameworkLocale(language: "pt", locale: Locale(identifier: "pt"), find: {
            finds += 1
            return nil
        })
        XCTAssertEqual(first?.locale, brazil)
        XCTAssertEqual(second?.locale, brazil)
        XCTAssertEqual(second?.why, "the device's region")
        XCTAssertEqual(finds, 1)
        // Another given locale of the language is another question; none on device is remembered too.
        let none = memory.speechFrameworkLocale(language: "pt", locale: Locale(identifier: "pt_PT"), find: {
            finds += 1
            return nil
        })
        let noneAgain = memory.speechFrameworkLocale(language: "pt", locale: Locale(identifier: "pt_PT"), find: {
            finds += 1
            return (brazil, "the device's region")
        })
        XCTAssertNil(none)
        XCTAssertNil(noneAgain)
        XCTAssertEqual(finds, 2)
    }

    /// The user's call (2026-11-18, the stand-in's review): a language Apple's stand-in isn't on the device for is
    /// remembered for the launch, so the next dictation doesn't ask again (the line doesn't hide and come back). A
    /// refused permission is never remembered (the system's status is), nor what may pass.
    func testOnlyNotOnDeviceIsRememberedForTheLaunch() {
        var memory = ChatInputDictationStandInMemory()
        memory.record(.notOnDevice, path: .analyzer, language: "es")
        memory.record(.notOnDevice, path: .speechFramework, language: "uk")
        memory.record(.notAuthorized, path: .speechFramework, language: "ru")
        memory.record(.unavailableNow, path: .analyzer, language: "de")
        memory.record(.unavailableNow, path: .speechFramework, language: "de")
        XCTAssertEqual(memory.analyzerNotOnDevice, ["es"])
        XCTAssertEqual(memory.speechFrameworkNotOnDevice, ["uk"])
    }

    /// A language is ruled out before asking (no hide, no blink of the line) when neither of Apple's paths can write it
    /// in this dictation: SpeechAnalyzer can't before iOS 26 or where it was found not on device; `SFSpeechRecognizer`
    /// can't unless Speech Recognition is granted now (read fresh at each dictation: dictation never asks) or where it
    /// was found not on device. Denied or restricted: every language.
    func testRuledOutWhenNeitherOfApplesPathsCanWrite() {
        var memory = ChatInputDictationStandInMemory()
        memory.record(.notOnDevice, path: .analyzer, language: "es")
        memory.record(.notOnDevice, path: .speechFramework, language: "uk")
        let languages: Set<String> = ["es", "uk", "en"]
        // iOS 26, never granted: the analyzer's own "not on device" is enough.
        XCTAssertEqual(memory.ruledOut(among: languages, hasAnalyzer: true, permission: .notGranted), ["es"])
        // iOS 26, granted: SFSpeechRecognizer may still write Spanish; neither path writes a language both found missing.
        XCTAssertEqual(memory.ruledOut(among: languages, hasAnalyzer: true, permission: .granted), [])
        memory.record(.notOnDevice, path: .speechFramework, language: "es")
        XCTAssertEqual(memory.ruledOut(among: languages, hasAnalyzer: true, permission: .granted), ["es"])
        // Before iOS 26: only SFSpeechRecognizer, which needs the permission granted already.
        XCTAssertEqual(memory.ruledOut(among: languages, hasAnalyzer: false, permission: .notGranted), languages)
        XCTAssertEqual(memory.ruledOut(among: languages, hasAnalyzer: false, permission: .granted), ["es", "uk"])
        // Denied or restricted: no stand-in on either path.
        XCTAssertEqual(memory.ruledOut(among: languages, hasAnalyzer: true, permission: .refused), languages)
    }

    /// The live card's placeholder: "Listening…" (or the download) only while the voice is heard; a paused card with no
    /// text says nothing, unless its models are still downloading.
    func testLiveCardPlaceholderOnlyWhileListening() {
        var texts = ChatInputDictationLiveCard.Texts(listening: "Listening…", paused: nil, enhance: "Enhance", send: "Send", recordMore: "Record More", edit: "Edit", changeLanguage: "Change Language")
        XCTAssertEqual(ChatInputDictationLiveCard.placeholderText(texts: texts, isListening: true), "Listening…")
        XCTAssertNil(ChatInputDictationLiveCard.placeholderText(texts: texts, isListening: false))
        texts.listening = self.text(0.4)
        texts.paused = self.text(0.4)
        XCTAssertEqual(ChatInputDictationLiveCard.placeholderText(texts: texts, isListening: false), "Downloading… 40%")
    }
}
