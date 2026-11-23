import Foundation
import UIKit
import AVFoundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatInputDictation
import ChatInputDictationEngine
import StoryCaptionsModel

enum StoryCaptionsResult {
    case captions(language: String, words: [CaptionWord])
    case noSpeech
    case unsupported
    case failed
}

enum StoryCaptionsStatus {
    case transcribing
    case downloading(Float)
    case done(StoryCaptionsResult)
}

/// Transcription is capped at the story's first 300 s; speech after that has no captions.
private let storyCaptionsMaxDuration: Double = 300.0

private func storyCaptionsLog(_ text: @autoclosure () -> String) {
    #if DEBUG
    NSLog("[StoryCaptions] %@", text())
    #endif
}

/// tinyasr's words as caption words: a piece that joins the previous one (no space between) extends that word.
func storyCaptionWords(_ words: [TinyASRWord]) -> [CaptionWord] {
    var result: [CaptionWord] = []
    for word in words {
        if word.joinsPrevious, var last = result.last {
            last.text += word.text
            last.end = max(last.end, word.end)
            result[result.count - 1] = last
        } else {
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty {
                continue
            }
            result.append(CaptionWord(text: text, start: word.start, end: max(word.start, word.end)))
        }
    }
    return result
}

/// Transcribes the story video's audio on the device, as a voice message's on-device transcription does
/// (`LocalMessageTranscription.work`): the default route's candidates, the shared models held for the job, a step's
/// models downloaded when missing. A dictation comes first: it stops the run, which starts over when the dictation
/// ends. Disposal cancels the reader and the transcriber and releases the models. Word times are asset seconds.
func storyCaptionsTranscribe(context: AccountContext, asset: AVAsset) -> Signal<StoryCaptionsStatus, NoError> {
    return Signal { subscriber in
        let job = StoryCaptionsJob(context: context, asset: asset, status: { status in
            subscriber.putNext(status)
            if case .done = status {
                subscriber.putCompletion()
            }
        })
        job.start()
        return ActionDisposable {
            Queue.mainQueue().async {
                job.cancel()
            }
        }
    }
    |> runOn(Queue.mainQueue())
}

/// Main queue only.
private final class StoryCaptionsJob {
    /// The download a step waits for, so a cancel can let the job go (the download goes on for next time).
    private final class Preparation: @unchecked Sendable {
        let lock = NSLock()
        var isCancelled = false
        var request: SpeechModelRequest?
        var semaphore: DispatchSemaphore?

        func cancel() {
            self.lock.lock()
            self.isCancelled = true
            let request = self.request
            let semaphore = self.semaphore
            self.lock.unlock()
            request?.release()
            semaphore?.signal()
        }
    }

    private final class Answer: @unchecked Sendable {
        var success = false
    }

    private let context: AccountContext
    private let asset: AVAsset
    private let status: (StoryCaptionsStatus) -> Void

    private var isDone = false
    private var holdsModels = false
    private var samples: [Float]?
    private var readDisposable: Disposable?
    private var dictationDisposable: Disposable?
    private var isDictationActive = false

    private var generation = 0
    private var transcriber: MessageTranscriber?
    private var preparation: Preparation?

    init(context: AccountContext, asset: AVAsset, status: @escaping (StoryCaptionsStatus) -> Void) {
        self.context = context
        self.asset = asset
        self.status = status
    }

    func start() {
        self.status(.transcribing)
        ChatInputDictationModels.holdModels()
        self.holdsModels = true

        self.dictationDisposable = (ChatInputDictationModels.dictationActivity.get()
        |> deliverOnMainQueue).start(next: { [weak self] active in
            self?.dictationActivityUpdated(active)
        })

        let start = CFAbsoluteTimeGetCurrent()
        self.readDisposable = (storyCaptionsReadAudio(asset: self.asset, maxDuration: storyCaptionsMaxDuration)
        |> deliverOnMainQueue).start(next: { [weak self] samples in
            guard let self, !self.isDone else {
                return
            }
            guard let samples else {
                storyCaptionsLog("no readable audio")
                self.finish(.failed)
                return
            }
            if samples.isEmpty {
                storyCaptionsLog("the audio track is empty")
                self.finish(.noSpeech)
                return
            }
            storyCaptionsLog("audio read in \(Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())) ms, \(String(format: "%.1f", Double(samples.count) / 16000.0)) s")
            self.samples = samples
            if !self.isDictationActive {
                self.run()
            }
        })
    }

    func cancel() {
        guard !self.isDone else {
            return
        }
        storyCaptionsLog("cancelled")
        self.isDone = true
        self.stopRun()
        self.cleanUp()
    }

    private func finish(_ result: StoryCaptionsResult) {
        guard !self.isDone else {
            return
        }
        self.isDone = true
        self.stopRun()
        self.cleanUp()
        self.status(.done(result))
    }

    private func cleanUp() {
        self.readDisposable?.dispose()
        self.readDisposable = nil
        self.dictationDisposable?.dispose()
        self.dictationDisposable = nil
        self.samples = nil
        if self.holdsModels {
            self.holdsModels = false
            ChatInputDictationModels.releaseModelsWhenIdle()
            storyCaptionsLog("models released")
        }
    }

    private func dictationActivityUpdated(_ active: Bool) {
        self.isDictationActive = active
        guard !self.isDone else {
            return
        }
        if active {
            if self.transcriber != nil {
                storyCaptionsLog("a dictation started: the run stops and starts over after it")
                self.stopRun()
                self.status(.transcribing)
            }
        } else if self.transcriber == nil, self.samples != nil {
            self.run()
        }
    }

    private func stopRun() {
        self.generation += 1
        self.transcriber?.cancel()
        self.transcriber = nil
        self.preparation?.cancel()
        self.preparation = nil
    }

    private func run() {
        guard let samples = self.samples, !self.isDone else {
            return
        }
        self.generation += 1
        let generation = self.generation

        let catalog = ChatInputDictationModels.catalog
        let library = ChatInputDictationModels.library
        let preparation = Preparation()
        self.preparation = preparation

        // The default route's candidates (the guide's §6.1, without a chat): the app's language, the keyboards', the
        // device's and the phone number's country's.
        let keyboards = UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }
        let candidateLocales = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: self.context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode, keyboards: keyboards, deviceLanguages: Locale.preferredLanguages, phoneRegion: ChatInputDictationModels.phoneRegion, transcribedLanguages: ChatInputDictationLanguages.transcribedLanguages).locales
        let candidates = candidateLocales.map { DictationLanguageLabel.label(forIdentifier: $0.identifier) }
        let speechAnalyzer = ChatInputDictationSpeechAnalyzer.messageAnalyzer(forced: ChatInputDictationModels.isSpeechAnalyzerForced(context: self.context), candidates: candidateLocales)
        let packRecords = DictationDeviceCapability.supportsTinyASR ? catalog.packs : []
        let routing = SpeechRouting(packs: packRecords.compactMap(\.pack), downloaded: Set(packRecords.filter { library.isDownloaded($0) }.compactMap(\.pack)), candidates: candidates, systemLanguages: [], siblingRule: false)
        var configuration = MessageTranscriber.Configuration()
        configuration.preferredCodes = ChatInputDictationLanguages.preferredPackCodes(currentKeyboard: nil, keyboards: keyboards)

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
        }, configuration: configuration, analyzer: speechAnalyzer.analyzer, log: { line in
            storyCaptionsLog(line)
        })
        self.transcriber = transcriber

        transcriber.transcribe(samples, callbackQueue: DispatchQueue.main, downloadProgress: { [weak self] value in
            guard let self, !self.isDone, self.generation == generation else {
                return
            }
            if let value {
                self.status(.downloading(Float(min(max(value, 0.0), 1.0))))
            } else {
                self.status(.transcribing)
            }
        }, update: { _ in
        }, completion: { [weak self] outcome in
            guard let self, !self.isDone, self.generation == generation else {
                return
            }
            self.transcriber = nil
            self.preparation = nil
            switch outcome {
            case let .transcribed(language, _, words):
                let captionWords = storyCaptionWords(words)
                #if DEBUG
                let head = captionWords.prefix(3).map { "\($0.text)@\(String(format: "%.2f", $0.start))-\(String(format: "%.2f", $0.end))" }.joined(separator: " ")
                storyCaptionsLog("transcribed (\(language)): \(captionWords.count) words: \(head)")
                #endif
                if captionWords.isEmpty {
                    self.finish(.noSpeech)
                } else {
                    self.finish(.captions(language: language, words: captionWords))
                }
            case let .server(reason):
                // There is no server fallback for a story: say why there are no captions.
                storyCaptionsLog("not on the device: \(reason)")
                switch reason {
                case .noSpeech:
                    self.finish(.noSpeech)
                case .otherLanguage, .tooLong:
                    self.finish(.unsupported)
                case .noModel, .failed:
                    self.finish(.failed)
                }
            case .cancelled:
                // A dictation or the editor stopped it; whoever did decides what follows.
                break
            }
        })
    }
}
