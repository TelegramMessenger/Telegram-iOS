#if DEBUG
import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramUIPreferences

/// Debug builds' stand-in for a recogniser, so the caption UI can be seen without one: scripted sentences typed in a
/// word at a time, asked for at launch (`GroupCallCaptionsController.isScriptedRequestedAtLaunch`). Not from the group
/// call captions branch (the user's port of 2026-11-24 brought its UI only); it goes when a real recogniser drives
/// `GroupCallCaptionsController`.
struct GroupCallCaptionsScript {
    static let sentencesByLanguage: [String: [String]] = [
        "en": [
            "Good morning, everyone, thanks for joining the call.",
            "Let's start with what changed since last week.",
            "The new build is on TestFlight and the crash on launch is gone.",
            "We still need numbers from older phones before the release.",
            "Does anyone have an iPhone with an A12 at hand?",
            "Great, then let's look at the open reviews next."
        ],
        "ru": [
            "Всем привет, спасибо, что подключились.",
            "Начнём с того, что изменилось за неделю.",
            "Новая сборка уже в TestFlight, падение при запуске исправлено.",
            "Перед релизом нужны замеры на старых телефонах.",
            "У кого-нибудь есть под рукой iPhone на A12?",
            "Отлично, тогда переходим к открытым ревью."
        ]
    ]

    /// Sentences per paragraph: the next sentence after these starts a new one, as a pause would.
    static let sentencesPerParagraph = 2
    static let maxParagraphs = 4

    private let sentences: [[String]]
    private var sentenceIndex = 0
    private var wordIndex = 0
    private var startsParagraph = true
    private(set) var paragraphs: [CaptionParagraph] = []

    init(sentences: [String]) {
        self.sentences = sentences.map { $0.split(separator: " ").map(String.init) }.filter { !$0.isEmpty }
    }

    /// The script in `language`, English for any language it has no sentences in.
    init(language: String) {
        let code = String(language.prefix(while: { $0 != "-" && $0 != "_" }))
        self.init(sentences: GroupCallCaptionsScript.sentencesByLanguage[code] ?? GroupCallCaptionsScript.sentencesByLanguage["en"] ?? [])
    }

    /// One more word in the volatile tail; a sentence's last word settles it. Loops through the sentences.
    mutating func step() -> [CaptionParagraph] {
        if self.sentences.isEmpty {
            return self.paragraphs
        }
        if self.startsParagraph {
            self.startsParagraph = false
            self.paragraphs.append(CaptionParagraph(settled: "", volatile: ""))
            if self.paragraphs.count > GroupCallCaptionsScript.maxParagraphs {
                self.paragraphs.removeFirst(self.paragraphs.count - GroupCallCaptionsScript.maxParagraphs)
            }
        }
        let words = self.sentences[self.sentenceIndex % self.sentences.count]
        let index = self.paragraphs.count - 1
        self.wordIndex += 1
        if self.wordIndex >= words.count {
            let sentence = words.joined(separator: " ")
            let settled = self.paragraphs[index].settled
            self.paragraphs[index].settled = settled.isEmpty ? sentence : settled + " " + sentence
            self.paragraphs[index].volatile = ""
            self.wordIndex = 0
            self.sentenceIndex += 1
            if self.sentenceIndex % GroupCallCaptionsScript.sentencesPerParagraph == 0 {
                self.startsParagraph = true
            }
        } else {
            self.paragraphs[index].volatile = words[0 ..< self.wordIndex].joined(separator: " ")
        }
        return self.paragraphs
    }
}

private final class GroupCallCaptionsScriptedSession: GroupCallCaptionsSessionHandle {
    static let wordInterval: Double = 0.3

    private var script: GroupCallCaptionsScript
    private let update: (CaptionsDisplayState) -> Void
    private var timer: SwiftSignalKit.Timer?

    init(language: String, update: @escaping (CaptionsDisplayState) -> Void) {
        self.script = GroupCallCaptionsScript(language: language)
        self.update = update
    }

    deinit {
        self.timer?.invalidate()
    }

    func start() {
        self.timer?.invalidate()
        let timer = SwiftSignalKit.Timer(timeout: GroupCallCaptionsScriptedSession.wordInterval, repeat: true, completion: { [weak self] in
            guard let self else {
                return
            }
            self.update(.text(self.script.step()))
        }, queue: Queue.mainQueue())
        self.timer = timer
        timer.start()
    }

    func stop() {
        self.timer?.invalidate()
        self.timer = nil
    }
}

/// The scripted languages: English installed, Russian downloads in about 2 s, German's download fails after 30%.
private final class GroupCallCaptionsScriptedLanguages {
    static let identifiers = ["en", "ru", "de"]
    static let failingIdentifier = "de"

    private(set) var installed: Set<String> = ["en"]

    func ensureInstalled(_ identifier: String, progress: @escaping (Int) -> Void, completion: @escaping (Bool) -> Void) {
        if self.installed.contains(identifier) {
            progress(100)
            completion(true)
            return
        }
        let fails = identifier == GroupCallCaptionsScriptedLanguages.failingIdentifier
        let lastStep = fails ? 4 : 10
        for step in 0 ... lastStep {
            Queue.mainQueue().after(0.2 * Double(step), { [weak self] in
                if step < lastStep {
                    progress(step * 10)
                } else if fails {
                    completion(false)
                } else {
                    self?.installed.insert(identifier)
                    progress(100)
                    completion(true)
                }
            })
        }
    }
}

extension GroupCallCaptionsController {
    /// Debug builds launched with `TG_GROUP_CALL_CAPTIONS_SCRIPTED=1` (on the simulator
    /// `SIMCTL_CHILD_TG_GROUP_CALL_CAPTIONS_SCRIPTED=1`; on a phone `devicectl … -e '{"TG_GROUP_CALL_CAPTIONS_SCRIPTED":"1"}'`)
    /// give every group call screen a captions controller on scripted text.
    static let scriptedEnvironmentKey = "TG_GROUP_CALL_CAPTIONS_SCRIPTED"

    static func isScriptedRequested(environment: [String: String]) -> Bool {
        return environment[GroupCallCaptionsController.scriptedEnvironmentKey] == "1"
    }

    /// Read once: the environment is the launch's.
    static let isScriptedRequestedAtLaunch: Bool = GroupCallCaptionsController.isScriptedRequested(environment: ProcessInfo.processInfo.environment)

    /// The controller of a group call screen's captions on `GroupCallCaptionsScript`, with the remembered on/off and
    /// language (`isScriptedRequestedAtLaunch`).
    static func scripted(sharedContext: SharedAccountContext, stateUpdated: @escaping () -> Void) -> GroupCallCaptionsController {
        let settings = sharedContext.immediateExperimentalUISettings
        let displayLocale = Locale(identifier: sharedContext.currentPresentationData.with({ $0 }).strings.baseLanguageCode)
        let languages = GroupCallCaptionsScriptedLanguages()
        let title: (String) -> String = { identifier in
            return displayLocale.localizedString(forLanguageCode: identifier) ?? identifier
        }
        let environment = Environment(
            availability: .single(.available),
            makeSession: { identifier, update in
                return GroupCallCaptionsScriptedSession(language: identifier, update: update)
            },
            defaultLocale: { completion in
                completion("en")
            },
            ensureInstalled: { identifier, progress, completion in
                languages.ensureInstalled(identifier, progress: progress, completion: completion)
            },
            languages: { completion in
                completion(GroupCallCaptionsScriptedLanguages.identifiers.map { identifier in
                    return CaptionLanguageEntry(identifier: identifier, title: title(identifier), isInstalled: languages.installed.contains(identifier))
                })
            },
            languageTitle: title,
            persist: { enabled, localeIdentifier in
                let _ = updateExperimentalUISettingsInteractively(accountManager: sharedContext.accountManager, { settings in
                    var settings = settings
                    settings.groupCallCaptionsEnabled = enabled
                    settings.groupCallCaptionsLocale = localeIdentifier
                    return settings
                }).startStandalone()
            },
            after: { delay, f in
                Queue.mainQueue().after(delay, f)
            },
            log: { text in
                Logger.shared.log("GroupCallCaptions", text)
            }
        )
        return GroupCallCaptionsController(environment: environment, isEnabled: settings.groupCallCaptionsEnabled, localeIdentifier: settings.groupCallCaptionsLocale, stateUpdated: stateUpdated)
    }
}
#endif
