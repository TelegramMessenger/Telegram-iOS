import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import ConvertOpusToAAC
import ChatInputDictation
import ChatInputDictationEngine

func transcriptionLog(_ text: @autoclosure () -> String) {
    #if DEBUG
    NSLog("[Transcription] %@", text())
    #endif
}

/// Voice and video messages transcribed on the device with tinyasr
/// (`docs/superpowers/specs/2026-11-11-tinyasr-message-transcription-design.md`). The queue, the language route and
/// the transcription are `ChatInputDictationEngine`'s (`MessageTranscriptionScheduler`, `MessageTranscriber`); this
/// fetches the message's file, converts a voice message's Opus, decodes, and stores the text on the message
/// (`storeLocallyTranscribedAudio`, kept on this device). A message the device doesn't write is not sent to the server
/// (the user, 2026-11-24: with on-device transcription on, the server is never used): the reason is stored on it
/// (`failure`) and its bubble says it. App-wide and main-queue: a job outlives the node that asked for it.
public final class LocalMessageTranscription {
    public typealias Outcome = MessageTranscriptionScheduler<EngineMessage.Id>.Outcome

    public static let shared = LocalMessageTranscription()

    /// Whether Transcribe takes the on-device path: the speech settings' switch (on by default without Premium), with
    /// the models, a device that runs tinyasr, and no dictation killswitch. Any queue.
    public static func isEnabled(context: AccountContext) -> Bool {
        return LocalMessageTranscriptionGate.isEnabled(
            setting: ChatInputDictationModels.speechSettings.transcribesLocally(isPremium: context.isPremium),
            killswitchValue: context.getAppConfigValue(ChatInputDictationModels.killswitchKey),
            modelsAvailable: ChatInputDictationModels.isAvailable,
            deviceSupported: DictationDeviceCapability.supportsTinyASR
        )
    }

    /// 0...1 while the message's job downloads a speech model (spec 2026-11-16), nil otherwise; the bubble shows
    /// "Downloading… N%" where the transcription will be.
    public func downloadProgress(messageId: EngineMessage.Id) -> Signal<Double?, NoError> {
        return self.downloadProgressValues.get()
        |> map { values -> Double? in
            return values[messageId]
        }
        |> distinctUntilChanged
    }

    /// "Downloading… N%", whole percent (`ChatInputDictationDownloadText`).
    public static func downloadText(progress: Double, format: (String) -> String) -> String {
        return ChatInputDictationDownloadText.text(progress: progress, format: format)
    }

    private let downloadProgressValues = ValuePromise<[EngineMessage.Id: Double]>([:], ignoreRepeated: true)
    private var downloadProgressByMessage: [EngineMessage.Id: Double] = [:]

    private func setDownloadProgress(_ id: EngineMessage.Id, _ value: Double?) {
        // Whole percents: the bubble relays out on each change.
        let rounded = value.map { (min(max($0, 0.0), 1.0) * 100.0).rounded(.down) / 100.0 }
        if self.downloadProgressByMessage[id] == rounded {
            return
        }
        self.downloadProgressByMessage[id] = rounded
        self.downloadProgressValues.set(self.downloadProgressByMessage)
    }

    /// The message's local derived data key for the transcription's word times.
    static let wordTimingsKey = "tinyasr.wordTimings"
    /// The message's local derived data key for why the device didn't transcribe it.
    static let failureKey = "tinyasr.failure"

    /// Why the device didn't transcribe the message, when it didn't; its bubble says it in place of the text.
    public static func failure(_ message: EngineMessage) -> LocalTranscriptionFailure? {
        for attribute in message.attributes {
            if let attribute = attribute as? DerivedDataMessageAttribute {
                return attribute.data[LocalMessageTranscription.failureKey]?.get(LocalTranscriptionFailure.self)
            }
        }
        return nil
    }

    /// The word times of the message's on-device transcription; nil for a server one, or none.
    public static func wordTimings(_ message: EngineMessage) -> TranscriptionWordTimings? {
        for attribute in message.attributes {
            if let attribute = attribute as? DerivedDataMessageAttribute {
                return attribute.data[LocalMessageTranscription.wordTimingsKey]?.get(TranscriptionWordTimings.self)
            }
        }
        return nil
    }

    private struct Job {
        let context: AccountContext
        let message: EngineMessage
        let file: TelegramMediaFile
    }

    private var scheduler: MessageTranscriptionScheduler<EngineMessage.Id>?
    private var jobs: [EngineMessage.Id: Job] = [:]
    private var dictationDisposable: Disposable?
    private var memoryWarningObserver: NSObjectProtocol?
    private let decodeQueue = Queue(name: "org.telegram.transcription.decode")

    private init() {
        self.scheduler = MessageTranscriptionScheduler(queue: DispatchQueue.main, work: { [weak self] id, update, completion in
            guard let self else {
                completion(.server(.failed))
                return {}
            }
            return self.work(id, update: update, completion: completion)
        }, store: { [weak self] id, text, words, isFinal in
            guard let job = self?.jobs[id] else {
                return
            }
            if isFinal {
                // The words' times, for highlighting while it plays (none on partial text); an earlier failure goes.
                let timings = words.isEmpty ? nil : EngineCodableEntry(TranscriptionWordTimings(words: words))
                let _ = job.context.engine.messages.storeLocallyDerivedData(messageId: id, key: LocalMessageTranscription.wordTimingsKey, value: timings).startStandalone()
                let _ = job.context.engine.messages.storeLocallyDerivedData(messageId: id, key: LocalMessageTranscription.failureKey, value: nil).startStandalone()
            }
            let _ = job.context.engine.messages.storeLocallyTranscribedAudio(messageId: id, text: text, isFinal: isFinal, error: nil).startStandalone()
        }, failed: { [weak self] id, reason in
            guard let job = self?.jobs[id] else {
                return
            }
            LocalMessageTranscription.storeFailure(LocalTranscriptionFailure(reason: reason), context: job.context, messageId: id)
        })
        // A dictation comes first: it cancels a running message job, which starts over when it ends.
        self.dictationDisposable = (ChatInputDictationModels.dictationActivity.get()
        |> deliverOnMainQueue).startStrict(next: { [weak self] active in
            self?.scheduler?.setDictationActive(active)
        })
        self.memoryWarningObserver = NotificationCenter.default.addObserver(forName: UIApplication.didReceiveMemoryWarningNotification, object: nil, queue: .main, using: { _ in
            transcriptionLog("memory warning: the running transcription is cancelled")
            LocalMessageTranscription.shared.scheduler?.memoryWarning()
        })
    }

    /// Starts or joins the on-device transcription of `message`, a voice or video message. The text is stored on the
    /// message as it is written; a message the device doesn't write ends `.failed`, its reason stored on it, and is not
    /// sent to the server. Disposing of the signal doesn't stop the job.
    public func transcribe(context: AccountContext, message: EngineMessage) -> Signal<Outcome, NoError> {
        return Signal { [weak self] subscriber in
            guard let self, let scheduler = self.scheduler else {
                subscriber.putNext(.cancelled)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
                transcriptionLog("\(message.id.id): no file: not transcribed (the server isn't used)")
                LocalMessageTranscription.storeFailure(.failed, context: context, messageId: message.id)
                subscriber.putNext(.failed)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            transcriptionLog("\(message.id.id): \(file.isInstantVideo ? "video" : "voice") message, \(LocalMessageTranscription.duration(file).map { String(format: "%.0f s", $0) } ?? "duration unknown"), on the device")
            self.jobs[message.id] = Job(context: context, message: message, file: file)
            ChatInputDictationModels.holdModels()
            scheduler.request(message.id, outcome: { [weak self] outcome in
                self?.ended(message.id)
                subscriber.putNext(outcome)
                subscriber.putCompletion()
            })
            return EmptyDisposable
        }
        |> runOn(Queue.mainQueue())
    }

    // MARK: - Main queue

    private func ended(_ id: EngineMessage.Id) {
        self.jobs.removeValue(forKey: id)
        if let scheduler = self.scheduler, scheduler.runningKey == nil, scheduler.queuedKeys.isEmpty {
            ChatInputDictationModels.releaseModelsWhenIdle()
        }
    }

    /// Keeps why the device didn't transcribe the message, then ends its transcription with the error its bubble shows
    /// (`failure` says which): too long, or anything else.
    private static func storeFailure(_ failure: LocalTranscriptionFailure, context: AccountContext, messageId: EngineMessage.Id) {
        transcriptionLog("\(messageId.id): not transcribed on the device (\(failure)); the server isn't used")
        let _ = context.engine.messages.storeLocallyDerivedData(messageId: messageId, key: LocalMessageTranscription.failureKey, value: EngineCodableEntry(failure)).startStandalone()
        let _ = context.engine.messages.storeLocallyTranscribedAudio(messageId: messageId, text: "", isFinal: true, error: failure == .tooLong ? .tooLong : .generic).startStandalone()
    }

    /// Fetches, converts and decodes the message's audio, then transcribes it; returns the cancel.
    private func work(_ id: EngineMessage.Id, update: @escaping (String) -> Void, completion: @escaping (MessageTranscriber.Outcome) -> Void) -> () -> Void {
        guard let job = self.jobs[id] else {
            completion(.server(.failed))
            return {}
        }
        if let duration = LocalMessageTranscription.duration(job.file), duration > LocalMessageTranscriptionGate.maximumDuration {
            transcriptionLog("\(id.id): \(Int(duration)) s, longer than \(Int(LocalMessageTranscriptionGate.maximumDuration)) s: too long")
            completion(.server(.tooLong))
            return {}
        }

        /// Main queue only. The download and decoding are disposed of however the run ends: `startStrict` traps on a
        /// disposable that goes away undisposed, and the scheduler drops the cancel of a run that finished.
        final class Run {
            var isDone = false
            var disposables: [Disposable] = []

            func disposeAll() {
                let disposables = self.disposables
                self.disposables = []
                for disposable in disposables {
                    disposable.dispose()
                }
            }
        }
        let run = Run()
        let setProgress: (Double?) -> Void = { [weak self] value in
            self?.setDownloadProgress(id, value)
        }
        let finish: (MessageTranscriber.Outcome) -> Void = { outcome in
            Queue.mainQueue().async {
                setProgress(nil)
                guard !run.isDone else {
                    return
                }
                run.isDone = true
                run.disposeAll()
                completion(outcome)
            }
        }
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
        let candidateLocales = ChatInputDictationLanguages.candidates(remembered: nil, currentKeyboard: nil, appLanguage: job.context.sharedContext.currentPresentationData.with { $0 }.strings.baseLanguageCode, keyboards: UITextInputMode.activeInputModes.compactMap { $0.primaryLanguage }, deviceLanguages: Locale.preferredLanguages, phoneRegion: ChatInputDictationModels.phoneRegion, transcribedLanguages: ChatInputDictationLanguages.transcribedLanguages).locales
        let candidates = candidateLocales.map { DictationLanguageLabel.label(forIdentifier: $0.identifier) }
        // "Force SpeechAnalyzer" (the user, 2026-11-18), read now for this message: a language tinylid is sure of whose
        // Apple model is installed is SpeechAnalyzer's (`MessageTranscriber.decide`).
        let speechAnalyzer = ChatInputDictationSpeechAnalyzer.messageAnalyzer(forced: ChatInputDictationModels.isSpeechAnalyzerForced(context: job.context), candidates: candidateLocales)
        if let off = speechAnalyzer.off {
            transcriptionLog("\(id.id): SpeechAnalyzer: \(off)")
        }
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
        }, configuration: configuration, analyzer: speechAnalyzer.analyzer, log: { line in
            transcriptionLog("\(id.id): \(line)")
        })

        let file = job.file
        let fetch = job.context.engine.resources.fetch(reference: FileMediaReference.message(message: MessageReference(job.message._asMessage()), media: file).resourceReference(file.resource), userLocation: .peer(id.peerId), userContentType: MediaResourceUserContentType(file: file))
        run.disposables.append(fetch.startStrict(error: { _ in
            transcriptionLog("\(id.id): the download failed")
            finish(.server(.failed))
        }))

        let decodeQueue = self.decodeQueue
        let start = CFAbsoluteTimeGetCurrent()
        let path: Signal<String?, NoError> = job.context.engine.resources.data(resource: EngineMediaResource(file.resource))
        |> filter { $0.isComplete }
        |> take(1)
        |> map { data -> String? in
            return data.path
        }
        |> timeout(120.0, queue: Queue.mainQueue(), alternate: .single(nil))
        let audioPath: Signal<String?, NoError> = path
        |> mapToSignal { path -> Signal<String?, NoError> in
            guard let path else {
                return .single(nil)
            }
            if file.isVoice {
                return convertOpusToAAC(sourcePath: path, allocateTempFile: {
                    return EngineTempBox.shared.tempFile(fileName: "audio.m4a").path
                })
            }
            // AVAudioFile tells the container by the extension; the downloaded resource has none.
            return Signal { subscriber in
                let copy = EngineTempBox.shared.tempFile(fileName: "video.mp4").path
                let _ = try? FileManager.default.removeItem(atPath: copy)
                let linked = (try? FileManager.default.linkItem(atPath: path, toPath: copy)) != nil || (try? FileManager.default.copyItem(atPath: path, toPath: copy)) != nil
                subscriber.putNext(linked ? copy : nil)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            |> runOn(decodeQueue)
        }
        let samples: Signal<[Float]?, NoError> = audioPath
        |> deliverOn(decodeQueue)
        |> map { path -> [Float]? in
            return path.flatMap { MessageAudioDecoder.decode(url: URL(fileURLWithPath: $0)) }
        }
        run.disposables.append((samples
        |> deliverOnMainQueue).startStrict(next: { samples in
            guard !run.isDone else {
                return
            }
            guard let samples, !samples.isEmpty else {
                transcriptionLog("\(id.id): no audio (download, conversion or decoding)")
                finish(.server(.failed))
                return
            }
            // The level tells a silent message from a decoding problem in the log.
            let power = samples.reduce(Float(0.0)) { $0 + $1 * $1 } / Float(samples.count)
            let level = power > 0.0 ? 10.0 * log10(power) : -160.0
            transcriptionLog("\(id.id): audio ready in \(Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())) ms, \(String(format: "%.1f", Double(samples.count) / Double(MessageAudioDecoder.sampleRate))) s at \(String(format: "%.1f", level)) dBFS")
            transcriber.transcribe(samples, callbackQueue: DispatchQueue.main, downloadProgress: { value in
                if !run.isDone {
                    setProgress(value)
                }
            }, update: { text in
                if !run.isDone {
                    update(text)
                }
            }, completion: { outcome in
                finish(outcome)
            })
        }))

        return {
            run.isDone = true
            run.disposeAll()
            transcriber.cancel()
            setProgress(nil)
            preparation.lock.lock()
            preparation.isCancelled = true
            let request = preparation.request
            let semaphore = preparation.semaphore
            preparation.lock.unlock()
            // The download finishes for next time; the waiting step gives up now.
            request?.release()
            semaphore?.signal()
        }
    }

    private static func duration(_ file: TelegramMediaFile) -> Double? {
        for attribute in file.attributes {
            switch attribute {
            case let .Audio(_, duration, _, _, _):
                return Double(duration)
            case let .Video(duration, _, _, _, _, _):
                return duration
            default:
                break
            }
        }
        return nil
    }
}
