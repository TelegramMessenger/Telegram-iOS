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
/// fetches the message's file, converts a voice message's Opus, decodes, stores the text on the message
/// (`storeLocallyTranscribedAudio`, kept on this device) and hands what tinyasr doesn't write to the server path.
/// App-wide and main-queue: a job outlives the node that asked for it.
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
        /// The bubble's trial check for the server's transcription (main queue): false when it may not be used now
        /// (it shows the cooldown note or the Premium offer itself).
        let serverAllowed: () -> Bool
    }

    private var scheduler: MessageTranscriptionScheduler<EngineMessage.Id>?
    private var jobs: [EngineMessage.Id: Job] = [:]
    private var serverDisposables: [EngineMessage.Id: Disposable] = [:]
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
                // The words' times, for highlighting while it plays (none on partial text).
                let timings = words.isEmpty ? nil : EngineCodableEntry(TranscriptionWordTimings(words: words))
                let _ = job.context.engine.messages.storeLocallyDerivedData(messageId: id, key: LocalMessageTranscription.wordTimingsKey, value: timings).startStandalone()
            }
            let _ = job.context.engine.messages.storeLocallyTranscribedAudio(messageId: id, text: text, isFinal: isFinal, error: nil).startStandalone()
        }, server: { [weak self] id in
            return self?.transcribeOnServer(id) ?? false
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
    /// message as it is written. Disposing of the signal doesn't stop the job. `serverAllowed`: the bubble's trial check,
    /// run before a message the device can't write goes to the server (without Premium the Transcribe button no longer
    /// runs it up front); refused, nothing is sent and the outcome is `.cancelled`.
    public func transcribe(context: AccountContext, message: EngineMessage, serverAllowed: @escaping () -> Bool) -> Signal<Outcome, NoError> {
        return Signal { [weak self] subscriber in
            guard let self, let scheduler = self.scheduler else {
                subscriber.putNext(.cancelled)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            guard let file = message.media.first(where: { $0 is TelegramMediaFile }) as? TelegramMediaFile else {
                guard serverAllowed() else {
                    transcriptionLog("\(message.id.id): no file, and the server's transcription isn't available now")
                    subscriber.putNext(.cancelled)
                    subscriber.putCompletion()
                    return EmptyDisposable
                }
                transcriptionLog("\(message.id.id): no file, to the server")
                let _ = context.engine.messages.transcribeAudio(messageId: message.id).startStandalone()
                subscriber.putNext(.server)
                subscriber.putCompletion()
                return EmptyDisposable
            }
            transcriptionLog("\(message.id.id): \(file.isInstantVideo ? "video" : "voice") message, \(LocalMessageTranscription.duration(file).map { String(format: "%.0f s", $0) } ?? "duration unknown"), on the device")
            self.jobs[message.id] = Job(context: context, message: message, file: file, serverAllowed: serverAllowed)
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

    /// Whether the message went to the server: not when the trial check refused it.
    private func transcribeOnServer(_ id: EngineMessage.Id) -> Bool {
        guard let job = self.jobs[id] else {
            return false
        }
        guard job.serverAllowed() else {
            transcriptionLog("\(id.id): the server's transcription isn't available now (the trial check): not sent")
            return false
        }
        transcriptionLog("\(id.id): to the server")
        self.serverDisposables[id]?.dispose()
        self.serverDisposables[id] = (job.context.engine.messages.transcribeAudio(messageId: id)
        |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
            self?.serverDisposables.removeValue(forKey: id)?.dispose()
        }, completed: { [weak self] in
            self?.serverDisposables.removeValue(forKey: id)?.dispose()
        })
        return true
    }

    /// Fetches, converts and decodes the message's audio, then transcribes it; returns the cancel.
    private func work(_ id: EngineMessage.Id, update: @escaping (String) -> Void, completion: @escaping (MessageTranscriber.Outcome) -> Void) -> () -> Void {
        guard let job = self.jobs[id] else {
            completion(.server(.failed))
            return {}
        }
        if let duration = LocalMessageTranscription.duration(job.file), duration > LocalMessageTranscriptionGate.maximumDuration {
            transcriptionLog("\(id.id): \(Int(duration)) s, longer than \(Int(LocalMessageTranscriptionGate.maximumDuration)) s → server")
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
        let messageTranscription = ChatInputDictationModels.makeMessageTranscriber(context: job.context, log: { line in
            transcriptionLog("\(id.id): \(line)")
        })
        if let off = messageTranscription.speechAnalyzerOff {
            transcriptionLog("\(id.id): SpeechAnalyzer: \(off)")
        }
        let transcriber = messageTranscription.transcriber

        let file = job.file
        let fetch = job.context.engine.resources.fetch(reference: FileMediaReference.message(message: MessageReference(job.message._asMessage()), media: file).resourceReference(file.resource), userLocation: .peer(id.peerId), userContentType: MediaResourceUserContentType(file: file))
        run.disposables.append(fetch.startStrict(error: { _ in
            transcriptionLog("\(id.id): the download failed → server")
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
                transcriptionLog("\(id.id): no audio (download, conversion or decoding) → server")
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
            messageTranscription.cancelPreparation()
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
