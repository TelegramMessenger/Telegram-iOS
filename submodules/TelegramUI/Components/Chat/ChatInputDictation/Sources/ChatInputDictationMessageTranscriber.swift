import Foundation
import UIKit
import AccountContext
import ChatInputDictationEngine

/// A message-style on-device transcriber: a message's route (someone else's speech: no candidates,
/// `MessageTranscriber.routing`), the server's packs and the models library's downloads, as voice and video messages are
/// transcribed (`LocalMessageTranscription`). Story captions use the same one, so both pick the same language and pack.
/// Main queue.
public struct ChatInputDictationMessageTranscription {
    public let transcriber: MessageTranscriber
    /// Lets a step waiting for a model download give up (the download goes on for next time).
    public let cancelPreparation: () -> Void
}

public extension ChatInputDictationModels {
    /// `downloads` false: a step whose models aren't on the device fails instead of downloading them (video captions
    /// that come on by themselves).
    static func makeMessageTranscriber(context: AccountContext, downloads: Bool = true, log: @escaping (String) -> Void) -> ChatInputDictationMessageTranscription {
        // tinylid runs on every one: the list once an hour at most, so a newer tinylid is seen (the guide's §2.3).
        ChatInputDictationModels.languageIdentifierWillRun()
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
        // Someone else's speech: no candidates, never the keyboard's (the guide of 2026-11-24, §8.3;
        // `MessageTranscriber.routing`); downloaded is a file serving the pack (its own or an older one of its line).
        let packRecords = DictationDeviceCapability.supportsTinyASR ? catalog.packs : []
        let routing = MessageTranscriber.routing(packs: packRecords.compactMap(\.pack), downloaded: Set(packRecords.filter { library.localURL(for: $0) != nil }.compactMap(\.pack)), qualities: catalog.packQualities, fileLanguages: library.fileLanguages(of: packRecords))
        // Where a pack writes one language several ways (Uzbek's scripts, Arabic's dialects): the variant picked in
        // Dictation's settings, else the model's default (the guide of 2026-11-24, §3.2).
        var configuration = MessageTranscriber.Configuration()
        configuration.preferredCodes = ChatInputDictationModels.speechSettings.variants
        let localRecords = Set((catalog.packs + [catalog.languageIdentifier, catalog.voiceActivity].compactMap { $0 }).filter { library.localURL(for: $0) != nil })
        // The file pass's encoder on the GPU where the device runs it and nothing turned it off (the pass logs which).
        configuration.encoder = ChatInputDictationModels.fileEncoder(context: context)
        // tinylid's verdict on the GPU where it runs, under the same switches; its clear-cut answers only.
        configuration.languageClassifier = ChatInputDictationModels.languageClassification(context: context)
        // LATENCY PROBE (temporary): tinylid's time and verdict on shorter windows (`-SpeechLatencyProbeLID YES`).
        if ChatInputDictationModels.retranscribesEveryTime && UserDefaults.standard.bool(forKey: "SpeechLatencyProbeLID") {
            configuration.languageWindowProbe = [5.0, 10.0, 20.0]
        }
        // LATENCY PROBE (temporary): tinyasr's stage profile after each pass (`-SpeechLatencyProbeTinyASR YES`).
        configuration.logsTinyASRProfile = ChatInputDictationModels.retranscribesEveryTime && UserDefaults.standard.bool(forKey: "SpeechLatencyProbeTinyASR")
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
            if !downloads && !records.allSatisfy({ localRecords.contains($0) }) {
                return false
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
        }, configuration: configuration, log: log)

        return ChatInputDictationMessageTranscription(transcriber: transcriber, cancelPreparation: {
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
