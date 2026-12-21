#if DEBUG
import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatInputDictationEngine

/// Debug builds' stand-in for the call's audio and recognizer, so the caption bubbles can be seen without a call that
/// speaks: scripted sentences typed in a word at a time, by turns from the call's first participants (keys 1, 2, 3;
/// the screen maps them to its first participants).
struct GroupCallCaptionsScript {
    static let sentences: [(key: UInt32, text: String)] = [
        (1, "Good morning, everyone, thanks for joining the call."),
        (2, "Всем привет, спасибо, что подключились."),
        (1, "Let's start with what changed since last week."),
        (3, "The new build is on TestFlight and the crash on launch is gone."),
        (2, "Перед релизом нужны замеры на старых телефонах."),
        (1, "Does anyone have an iPhone with an A12 at hand?"),
        (3, "Great, then let's look at the open reviews next.")
    ]
}

/// Types the script's sentences word by word, a sentence finished before the next begins, as the engine reports them.
final class GroupCallCaptionsScriptedSession: GroupCallCaptionsSessionHandle {
    private let update: ([CallCaption]) -> Void
    private let now: () -> Double
    private var timer: SwiftSignalKit.Timer?
    private var sentenceIndex = 0
    private var wordIndex = 0
    private var captions: [CallCaption] = []
    private var nextId: Int64 = 1

    init(update: @escaping ([CallCaption]) -> Void, now: @escaping () -> Double) {
        self.update = update
        self.now = now
    }

    func start() {
        let timer = SwiftSignalKit.Timer(timeout: 0.25, repeat: true, completion: { [weak self] in
            self?.step()
        }, queue: Queue.mainQueue())
        self.timer = timer
        timer.start()
    }

    func stop() {
        self.timer?.invalidate()
        self.timer = nil
    }

    /// One tick of the script: the next word, or the next sentence. Called by the timer; tests call it directly.
    func step() {
        let script = GroupCallCaptionsScript.sentences
        let sentence = script[self.sentenceIndex % script.count]
        let words = sentence.text.split(separator: " ").map(String.init)
        if self.wordIndex == 0 {
            self.captions.append(CallCaption(id: self.nextId, key: sentence.key, finalized: "", volatile: "", isFinished: false, language: "", lastUpdate: self.now()))
            self.nextId += 1
        }
        self.wordIndex += 1
        let index = self.captions.count - 1
        let shown = words.prefix(self.wordIndex)
        // The last word stays unsure until the next one comes, as tinyasr's tail does.
        self.captions[index].finalized = shown.dropLast().joined(separator: " ")
        self.captions[index].volatile = (shown.count > 1 ? " " : "") + (shown.last ?? "")
        self.captions[index].lastUpdate = self.now()
        if self.wordIndex >= words.count {
            self.captions[index].finalized = sentence.text
            self.captions[index].volatile = ""
            self.captions[index].isFinished = true
            self.sentenceIndex += 1
            self.wordIndex = 0
        }
        self.captions = Array(self.captions.suffix(6))
        self.update(self.captions)
    }
}

extension GroupCallCaptionsController {
    /// Debug builds launched with `TG_GROUP_CALL_CAPTIONS_SCRIPTED=1` (on the simulator
    /// `SIMCTL_CHILD_TG_GROUP_CALL_CAPTIONS_SCRIPTED=1`; on a phone `devicectl … -e '{"TG_GROUP_CALL_CAPTIONS_SCRIPTED":"1"}'`)
    /// caption the call with scripted text instead of its audio.
    static let scriptedEnvironmentKey = "TG_GROUP_CALL_CAPTIONS_SCRIPTED"

    static func isScriptedRequested(environment: [String: String]) -> Bool {
        return environment[GroupCallCaptionsController.scriptedEnvironmentKey] == "1"
    }

    /// Read once: the environment is the launch's.
    static let isScriptedRequestedAtLaunch: Bool = GroupCallCaptionsController.isScriptedRequested(environment: ProcessInfo.processInfo.environment)

    /// A session on the script, its keys spoken by `speaker` (the screen's first participants).
    static func scriptedStart(now: @escaping () -> Double) -> (_ update: @escaping ([CallCaption]) -> Void, _ status: @escaping (CallCaptionsEngine.Status) -> Void) -> GroupCallCaptionsSessionHandle? {
        return { update, _ in
            return GroupCallCaptionsScriptedSession(update: update, now: now)
        }
    }
}
#endif
