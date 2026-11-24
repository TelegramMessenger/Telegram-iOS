import Foundation
import UIKit
import AccountContext
import ChatInputDictationEngine

/// A message-style on-device transcriber: the default route's candidates, the server's packs and the models library's
/// downloads, as voice and video messages are transcribed (`LocalMessageTranscription`). Story captions use the same
/// one, so both pick the same language and pack. Main queue.
public struct ChatInputDictationMessageTranscription {
    public let transcriber: MessageTranscriber
    /// Why SpeechAnalyzer is not used for this one, for the log; nil when it may be.
    public let speechAnalyzerOff: String?
    /// Lets a step waiting for a model download give up (the download goes on for next time).
    public let cancelPreparation: () -> Void
}

public extension ChatInputDictationModels {
    static func makeMessageTranscriber(context: AccountContext, log: @escaping (String) -> Void) -> ChatInputDictationMessageTranscription {
        // The server's list as it is now (one job keeps it); each step's models come from the library, downloaded when
        // they aren't on the device, blocking the transcriber's queue (the library answers on the main queue).
        let catalog = ChatInputDictationModels.catalog
        let library = ChatInputDictationModels.library
        /// The download a step waits for, so a cancel (a dictation, a memory warning) can let the job go: the download
        /// goes on for next time.
        final class Preparation: @unchecked Sendable {
            let lock = NSLock()
            var isCancelled = false
            var request: SpeechModelRequest?
            var semaphore: DispatchSemaphore?
        }
        final class Answer: @unchecked Sendable {
            var success = false
        }
        let preparation = Preparation()
        // The default route's candidates (the guide's §6.1, without a chat): the app's language, the keyboards', the
        // device's and the phone number's country's.
        let candidateLocales = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode, keyboards: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, deviceLanguages: Locale.preferredLanguages, phoneRegion: ChatInputDictationModels.phoneRegion, transcribedLanguages: ChatInputDictationLanguages.transcribedLanguages).locales
        let candidates = candidateLocales.map { DictationLanguageLabel.label(forIdentifier: $0.identifier) }
        // "Force SpeechAnalyzer" (the user, 2026-11-18), read now for this message: a language tinylid is sure of whose
        // Apple model is installed is SpeechAnalyzer's (`MessageTranscriber.decide`).
        let speechAnalyzer = ChatInputDictationSpeechAnalyzer.messageAnalyzer(forced: ChatInputDictationModels.isSpeechAnalyzerForced(context: context), candidates: candidateLocales)
        let packRecords = DictationDeviceCapability.supportsTinyASR ? catalog.packs : []
        let routing = SpeechRouting(packs: packRecords.compactMap(\.pack), downloaded: Set(packRecords.filter { library.isDownloaded($0) }.compactMap(\.pack)), candidates: candidates, systemLanguages: [], siblingRule: false)
        // Where a pack writes one language several ways (tinyasr 3's Uzbek: Latin, Cyrillic, Mixed), the enabled
        // keyboards decide, else Latin (the user, 2026-11-21); a message has no keyboard up.
        var configuration = MessageTranscriber.Configuration()
        configuration.preferredCodes = ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: nil, keyboards: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, chosen: ChatInputDictationModels.speechSettings.variants)
        let transcriber = MessageTranscriber(store: ChatInputDictationModels.store, routing: {
            return routing
        }, prepare: { need, progress in
            let records: [SpeechModelRecord]
            switch need {
            case .languageIdentifier:
                guard let languageIdentifier = catalog.languageIdentifier else {
                    return false
                }
                records = [languageIdentifier]
            case let .recognizer(pack):
                guard let record = catalog.packs.first(where: { $0.pack == pack }), let voiceActivity = catalog.voiceActivity else {
                    return false
                }
                records = [record, voiceActivity]
            }
            let semaphore = DispatchSemaphore(value: 0)
            let answer = Answer()
            preparation.lock.lock()
            if preparation.isCancelled {
                preparation.lock.unlock()
                return false
            }
            let request = library.ensure(records, progress: { value in
                progress(value)
            }, completion: { success in
                answer.success = success
                semaphore.signal()
            })
            preparation.request = request
            preparation.semaphore = semaphore
            preparation.lock.unlock()
            semaphore.wait()
            preparation.lock.lock()
            preparation.request = nil
            preparation.semaphore = nil
            preparation.lock.unlock()
            return answer.success
        }, configuration: configuration, analyzer: speechAnalyzer.analyzer, log: log)

        return ChatInputDictationMessageTranscription(transcriber: transcriber, speechAnalyzerOff: speechAnalyzer.off, cancelPreparation: {
            preparation.lock.lock()
            preparation.isCancelled = true
            let request = preparation.request
            let semaphore = preparation.semaphore
            preparation.lock.unlock()
            // The download finishes for next time; the waiting step gives up now.
            request?.release()
            semaphore?.signal()
        })
    }
}
