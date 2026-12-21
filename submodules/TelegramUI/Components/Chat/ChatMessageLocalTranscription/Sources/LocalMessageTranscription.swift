import Foundation
import UIKit
import SwiftSignalKit
import TelegramCore
import AccountContext
import ConvertOpusToAAC
import UniversalMediaPlayer
import ChatInputDictation
import ChatInputDictationEngine

func transcriptionLog(_ text: @autoclosure () -> String) {
    #if DEBUG
    NSLog("[Transcription] %@", text())
    #else
    ChatInputDictationModels.releaseTimingLog("[Transcription] \(text())")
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

    /// Whether Transcribe on a message of `peerId`'s chat takes the on-device path: the speech settings' switch (on by
    /// default without Premium), or always in a secret chat (the guide of 2026-11-24, §8.3: never the server there, and
    /// no Transcribe where this is false), with the models, a device that runs tinyasr, and no dictation killswitch. Any
    /// queue.
    public static func isEnabled(context: AccountContext, peerId: EnginePeer.Id) -> Bool {
        return LocalMessageTranscriptionGate.isEnabled(
            setting: ChatInputDictationModels.speechSettings.transcribesLocally(isPremium: context.isPremium),
            isSecretChat: peerId.namespace == Namespaces.Peer.SecretChat,
            killswitchValue: context.getAppConfigValue(ChatInputDictationModels.killswitchKey),
            speechToTextAllows: ChatInputDictationModels.speechToTextAllows(context: context),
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
    /// The message's local derived data key for the mark that its transcription is the device's (`LocalTranscriptionMark`).
    static let markKey = "tinyasr.local"

    /// Whether the message's transcription was made on the device (the guide of 2026-11-24, §8.3): it has one, and the
    /// mark the device's path leaves, which a server request clears (`forgetOnDevice`). A transcription made before the
    /// mark (2026-11-25) counts by the keys only the device's path writes (its word times, its failure's reason). One
    /// with a server's id is never the device's: until 2026-12-15 clearing the mark didn't stick when nothing else was
    /// stored beside it, so databases have it next to servers' transcriptions.
    public static func isMadeOnDevice(_ message: EngineMessage) -> Bool {
        // A server's transcription has an id, the device's none (0).
        guard message.attributes.contains(where: { ($0 as? AudioTranscriptionMessageAttribute)?.id == 0 }) else {
            return false
        }
        for attribute in message.attributes {
            if let attribute = attribute as? DerivedDataMessageAttribute {
                if let mark = attribute.data[LocalMessageTranscription.markKey]?.get(LocalTranscriptionMark.self) {
                    return mark.onDevice
                }
                return attribute.data[LocalMessageTranscription.failureKey] != nil || attribute.data[LocalMessageTranscription.wordTimingsKey] != nil
            }
        }
        return false
    }

    /// LATENCY PROBE (temporary): a line of the transcription log, from the bubble.
    public static func log(_ line: String) {
        transcriptionLog(line)
    }

    /// The server is asked for the message's transcription: what the device kept of its own goes (the mark, the
    /// failure's reason, the word times), so none of it shows on the server's (a stale reason under its error, old times
    /// over its text: the review of phase 3).
    public static func forgetOnDevice(context: AccountContext, messageId: EngineMessage.Id) {
        for key in [LocalMessageTranscription.markKey, LocalMessageTranscription.failureKey, LocalMessageTranscription.wordTimingsKey] {
            let _ = context.engine.messages.storeLocallyDerivedData(messageId: messageId, key: key, value: nil).startStandalone()
        }
    }

    /// Whether opening the message's transcription transcribes it anew because it was made the other way than the switch
    /// (or a secret chat) says now (`LocalTranscriptionWay.remakes`; the server's way needs `serverAllowed`), or at every
    /// open on the device with Debug Settings ▸ "Speech: Re-transcribe Every Time". Main queue (`failedRemakes`).
    public static func makesAnew(_ message: EngineMessage, context: AccountContext, serverAllowed: @autoclosure () -> Bool) -> Bool {
        let switchSaysDevice = ChatInputDictationModels.speechSettings.transcribesLocally(isPremium: context.isPremium) || message.id.peerId.namespace == Namespaces.Peer.SecretChat
        return LocalTranscriptionWay.remakes(madeOnDevice: LocalMessageTranscription.isMadeOnDevice(message), switchSaysDevice: switchSaysDevice, deviceRuns: LocalMessageTranscription.isEnabled(context: context, peerId: message.id.peerId), fitsOnDevice: LocalMessageTranscription.fitsOnDevice(message), failedOnDeviceBefore: LocalMessageTranscription.shared.failedRemakes.contains(message.id), forcedOnDevice: ChatInputDictationModels.retranscribesEveryTime, serverAllowed: serverAllowed())
    }

    /// Whether the message is short enough for the device (`LocalMessageTranscriptionGate.maximumDuration`; one of no
    /// known length is tried).
    public static func fitsOnDevice(_ message: EngineMessage) -> Bool {
        for media in message.media {
            if let file = media as? TelegramMediaFile, let duration = LocalMessageTranscription.duration(file) {
                return duration <= LocalMessageTranscriptionGate.maximumDuration
            }
        }
        return true
    }

    /// Whether the trial cooldown locks Transcribe on the message: never on the device's path
    /// (`LocalMessageTranscriptionGate.isLockedByTrialCooldown`).
    public static func isLockedByTrialCooldown(context: AccountContext, message: EngineMessage, hasText: Bool, cooldownUntil: Int32?, now: Int32) -> Bool {
        return LocalMessageTranscriptionGate.isLockedByTrialCooldown(onDevice: LocalMessageTranscription.isEnabled(context: context, peerId: message.id.peerId), hasText: hasText, cooldownUntil: cooldownUntil, now: now)
    }

    /// Whether Transcribe can act on the message: a cloud one, or any of a secret chat's.
    public static func isTranscribable(_ id: EngineMessage.Id) -> Bool {
        return LocalTranscriptionWay.isTranscribable(messageNamespace: id.namespace, isSecretChat: id.peerId.namespace == Namespaces.Peer.SecretChat)
    }

    private static func hasFinishedText(_ message: EngineMessage) -> Bool {
        for attribute in message.attributes {
            if let attribute = attribute as? AudioTranscriptionMessageAttribute {
                return !attribute.text.isEmpty && !attribute.isPending && attribute.error == nil
            }
        }
        return false
    }

    /// Debug Settings ▸ "Delete Local Transcriptions": every transcription this device made goes, with its mark, reason
    /// and word times (`deleteLocallyMadeTranscriptions`), and the launch's failed remakes are forgotten. The count of
    /// messages changed. Main queue.
    public static func deleteAllMadeOnDevice(context: AccountContext) -> Signal<Int, NoError> {
        LocalMessageTranscription.shared.failedRemakes.removeAll()
        return context.engine.messages.deleteLocallyMadeTranscriptions(derivedKeys: [LocalMessageTranscription.markKey, LocalMessageTranscription.failureKey, LocalMessageTranscription.wordTimingsKey])
    }

    private static func storeMark(context: AccountContext, messageId: EngineMessage.Id) {
        let _ = context.engine.messages.storeLocallyDerivedData(messageId: messageId, key: LocalMessageTranscription.markKey, value: EngineCodableEntry(LocalTranscriptionMark())).startStandalone()
    }

    /// Why the device didn't transcribe the message, when it didn't (and its transcription is the device's); its bubble
    /// says it in place of the text.
    public static func failure(_ message: EngineMessage) -> LocalTranscriptionFailure? {
        guard LocalMessageTranscription.isMadeOnDevice(message) else {
            return nil
        }
        for attribute in message.attributes {
            if let attribute = attribute as? DerivedDataMessageAttribute {
                return attribute.data[LocalMessageTranscription.failureKey]?.get(LocalTranscriptionFailure.self)
            }
        }
        return nil
    }

    /// The word times of the message's transcription: the on-device one's, stored beside it, or a server one's, from the
    /// positions the server sent with its text (none in one stored before layer 239). Nil without any.
    public static func wordTimings(_ message: EngineMessage) -> TranscriptionWordTimings? {
        let isMadeOnDevice = LocalMessageTranscription.isMadeOnDevice(message)
        for attribute in message.attributes {
            if isMadeOnDevice, let attribute = attribute as? DerivedDataMessageAttribute {
                return attribute.data[LocalMessageTranscription.wordTimingsKey]?.get(TranscriptionWordTimings.self)
            } else if !isMadeOnDevice, let attribute = attribute as? AudioTranscriptionMessageAttribute {
                return TranscriptionWordTimings(text: attribute.text, positions: attribute.timestamps.map { (offset: Int($0.offset), milliseconds: $0.milliseconds) })
            }
        }
        return nil
    }

    private struct Job {
        let context: AccountContext
        let message: EngineMessage
        let file: TelegramMediaFile
        /// Debug Settings ▸ "Speech: Re-transcribe Every Time" asked for it: its text shows as it comes, as a first
        /// transcription's does (`LocalTranscriptionWay.partialReplaces`).
        let showsAsNew: Bool
        /// When Transcribe was tapped (this job's request), for the log's times to the first and the final text.
        let requested = CFAbsoluteTimeGetCurrent()
        /// The message carries the mark that its transcription is the device's (`markKey`), from this job's first store.
        var isMarked = false
        var hasStoredText = false
    }

    private var scheduler: MessageTranscriptionScheduler<EngineMessage.Id>?
    /// Messages whose remake on the device failed this launch (the other way's text kept): not tried again at each open.
    private(set) var failedRemakes = Set<EngineMessage.Id>()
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
            guard let self, let job = self.jobs[id] else {
                return
            }
            // A remake over a finished text keeps it until its own is final (but a timed one).
            if !isFinal && !LocalTranscriptionWay.partialReplaces(hasFinishedText: LocalMessageTranscription.hasFinishedText(job.message), showsAsNew: job.showsAsNew) {
                return
            }
            if !job.hasStoredText {
                self.jobs[id]?.hasStoredText = true
                transcriptionLog("\(id.id): first text stored \(Int(((CFAbsoluteTimeGetCurrent() - job.requested) * 1000.0).rounded())) ms after the tap")
            }
            if !job.isMarked {
                self.jobs[id]?.isMarked = true
                LocalMessageTranscription.storeMark(context: job.context, messageId: id)
            }
            if isFinal {
                transcriptionLog("\(id.id): final text stored \(Int(((CFAbsoluteTimeGetCurrent() - job.requested) * 1000.0).rounded())) ms after the tap")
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
            // A remake that failed leaves the other way's finished text as it was.
            guard LocalTranscriptionWay.failureReplaces(hasFinishedText: LocalMessageTranscription.hasFinishedText(job.message), madeOnDevice: LocalMessageTranscription.isMadeOnDevice(job.message)) else {
                transcriptionLog("\(id.id): not made anew on the device (\(reason)); the other way's text stays")
                self?.failedRemakes.insert(id)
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
            self.jobs[message.id] = Job(context: context, message: message, file: file, showsAsNew: ChatInputDictationModels.retranscribesEveryTime)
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
        LocalMessageTranscription.storeMark(context: context, messageId: messageId)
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
        let messageTranscription = ChatInputDictationModels.makeMessageTranscriber(context: job.context, log: { line in
            transcriptionLog("\(id.id): \(line)")
        })
        let transcriber = messageTranscription.transcriber
        // tinylid and the likely pack load while the audio is fetched and decoded (`MessageTranscriber.loadAhead`).
        // LATENCY A/B (temporary): `-SpeechLatencyNoLoadAhead YES` loads them after the verdict, as before.
        if !UserDefaults.standard.bool(forKey: "SpeechLatencyNoLoadAhead") {
            transcriber.loadAhead()
        }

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
        // LATENCY A/B (temporary): `-SpeechLatencyLegacyAudio YES` converts a voice message to AAC first, as before.
        let legacyAudio = UserDefaults.standard.bool(forKey: "SpeechLatencyLegacyAudio")
        let audioPath: Signal<String?, NoError> = path
        |> mapToSignal { path -> Signal<String?, NoError> in
            guard let path else {
                return .single(nil)
            }
            transcriptionLog("\(id.id): audio: file here at \(Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())) ms")
            if file.isVoice && !legacyAudio {
                return .single(path)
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
            guard let path else {
                return nil
            }
            transcriptionLog("\(id.id): audio: decoding from \(Int(((CFAbsoluteTimeGetCurrent() - start) * 1000.0).rounded())) ms")
            if file.isVoice && !legacyAudio {
                return LocalMessageTranscription.decodeVoice(path: path)
            }
            return MessageAudioDecoder.decode(url: URL(fileURLWithPath: path))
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
            messageTranscription.cancelPreparation()
        }
    }

    /// A voice message's Opus decoded by FFmpeg (48 kHz mono 16-bit, as `convertOpusToAAC` reads it) and resampled to the
    /// models' 16 kHz in memory (`MessageAudioDecoder.decode(pcm16:sampleRate:)`): no AAC file between, which was ~300 ms
    /// of a 95 s message's 400 on the iPhone Duo (2026-12-03). Blocks: the decode queue.
    private static func decodeVoice(path: String) -> [Float]? {
        // libopus straight at 16 kHz (`VoiceMessageAudio`); FFmpeg below for anything that isn't Ogg Opus it decodes.
        // LATENCY A/B (temporary): `-SpeechLatencyFFmpegAudio YES` decodes with FFmpeg, as before.
        if !UserDefaults.standard.bool(forKey: "SpeechLatencyFFmpegAudio"), let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .mappedIfSafe), let samples = VoiceMessageAudio.decode(oggOpus: data) {
            return samples
        }
        let source = SoftwareAudioSource(path: path)
        guard source.hasStream else {
            return nil
        }
        var pcm = Data()
        while let frame = source.readFrame() {
            pcm.append(frame)
        }
        return MessageAudioDecoder.decode(pcm16: pcm, sampleRate: 48000.0)
    }

    private static func duration(_ file: TelegramMediaFile) -> Double? {
        for attribute in file.attributes {
            switch attribute {
            case let .Audio(_, duration, _, _, _):
                return Double(duration)
            case let .Video(duration, _, _, _, _, _, _):
                return duration
            default:
                break
            }
        }
        return nil
    }
}
