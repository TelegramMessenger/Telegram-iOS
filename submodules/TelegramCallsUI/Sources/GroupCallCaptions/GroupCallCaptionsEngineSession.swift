import Foundation
import UIKit
import SwiftSignalKit
import AccountContext
import ChatInputDictation
import ChatInputDictationEngine
import TelegramCore

/// A captions session on the call's audio (spec 2026-12-07): the engine's tap on, the engine running on it, both off at
/// `stop`. The user's own speech starts in their last dictation language, and each person's in the language found for
/// them before (`GroupCallCaptionLanguageMemory`), both read once at the start.
final class GroupCallCaptionsEngineSession: GroupCallCaptionsSessionHandle {
    private let context: AccountContext
    private weak var call: PresentationGroupCallImpl?
    private let update: ([CallCaption]) -> Void
    private let status: (CallCaptionsEngine.Status) -> Void
    private var engine: CallCaptionsEngine?
    private let languageDisposable = MetaDisposable()
    private var isStopped = false

    init(context: AccountContext, call: PresentationGroupCallImpl, update: @escaping ([CallCaption]) -> Void, status: @escaping (CallCaptionsEngine.Status) -> Void) {
        self.context = context
        self.call = call
        self.update = update
        self.status = status
    }

    deinit {
        self.languageDisposable.dispose()
    }

    func start() {
        guard let call = self.call else {
            return
        }
        // On now or, while the call still joins, when its engine is made; the drain reads whichever engine it has.
        call.setCaptionAudioEnabled(true)
        let drain = call.captionAudioSource()
        let tapStatistics = call.captionAudioStatisticsSource()
        let context = self.context
        // Who a key is, on the main queue; the session doesn't keep the call.
        let speaker: (UInt32) -> EnginePeer.Id? = { [weak call] key in
            return call?.captionSpeaker(ssrc: key)
        }
        self.languageDisposable.set((combineLatest(
            ChatInputDictationCallCaptions.lastDictationLanguage(context: context),
            ChatInputDictationCallCaptions.callCaptionLanguages(context: context)
        )
        |> take(1)
        |> deliverOnMainQueue).startStrict(next: { [weak self] language, stored in
            guard let self, !self.isStopped else {
                return
            }
            let memory = GroupCallCaptionLanguageMemory(stored: stored, environment: GroupCallCaptionLanguageMemory.Environment(speaker: speaker, persist: { peerId, language in
                ChatInputDictationCallCaptions.rememberCallCaptionLanguage(context: context, peerId: peerId, language: language)
            }, onMain: { f in
                DispatchQueue.main.async(execute: f)
            }, now: {
                return CFAbsoluteTimeGetCurrent()
            }))
            // Someone the captions know nothing of starts in the user's languages, as Android's call route.
            let keyboards = ChatInputDictationLanguages.dictationKeyboards(inputModes: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, appLanguage: context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode)
            let startLanguages = ChatInputDictationLanguages.callCaptionStartLanguages(lastDictationLanguage: language, keyboards: keyboards, systemLanguage: Locale.preferredLanguages.first)
            let engine = ChatInputDictationCallCaptions.makeEngine(userLanguage: language, startLanguages: startLanguages, rememberedLanguage: { key in
                return memory.language(of: key)
            }, languageFound: { key, language in
                memory.found(language, key: key)
            }, drain: drain, tapStatistics: tapStatistics, captionsChanged: self.update, status: self.status)
            self.engine = engine
            engine.start()
        }))
    }

    func stop() {
        self.isStopped = true
        self.languageDisposable.set(nil)
        let engine = self.engine
        self.engine = nil
        // The engine's stop waits for its worker's tick: not on the main queue.
        DispatchQueue.global(qos: .userInitiated).async {
            engine?.stop()
        }
        self.call?.setCaptionAudioEnabled(false)
    }
}
