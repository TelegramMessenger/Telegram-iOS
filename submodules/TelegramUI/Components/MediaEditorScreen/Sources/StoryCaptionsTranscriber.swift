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

/// Transcription is capped at a 300 s window, starting at the trim's start (moved back so the window stays within the
/// video); speech outside it has no captions.
private let storyCaptionsMaxDuration: Double = 300.0

/// The start of the transcribed window, asset seconds: the trim's start, moved back so a full window fits the video.
func storyCaptionsWindowStart(duration: Double, trimStart: Double?) -> Double {
    let trimStart = trimStart ?? 0.0
    guard duration.isFinite else {
        return max(0.0, trimStart)
    }
    return max(0.0, min(trimStart, duration - storyCaptionsMaxDuration))
}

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

/// Transcribes the story video's audio on the device with the transcriber voice and video messages use
/// (`ChatInputDictationModels.makeMessageTranscriber`): the same route, packs and downloads. The models are held for the
/// job with a hold of its own. A dictation or a running message transcription comes first: the run waits for it, and a
/// run it interrupts starts over after it. Disposal (on the main queue) cancels the reader and the transcriber and
/// lets go of the models at once. Word times are asset seconds. `trimStart` (asset seconds) places the 300 s window.
func storyCaptionsTranscribe(context: AccountContext, asset: AVAsset, trimStart: Double?) -> Signal<StoryCaptionsStatus, NoError> {
    return Signal { subscriber in
        let windowStart = storyCaptionsWindowStart(duration: asset.duration.seconds, trimStart: trimStart)
        let job = StoryCaptionsJob(context: context, asset: asset, windowStart: windowStart, status: { status in
            subscriber.putNext(status)
            if case .done = status {
                subscriber.putCompletion()
            }
        })
        job.start()
        return ActionDisposable {
            // Synchronous on the main queue, so a new job started right after (Cancel, then Captions again) never
            // finds the old one still holding or running.
            if Thread.isMainThread {
                job.cancel()
            } else {
                Queue.mainQueue().async {
                    job.cancel()
                }
            }
        }
    }
    |> runOn(Queue.mainQueue())
}

/// Main queue only.
private final class StoryCaptionsJob {
    private let context: AccountContext
    private let asset: AVAsset
    /// Asset time of the first sample read; added to every word's time.
    private let windowStart: Double
    private let status: (StoryCaptionsStatus) -> Void

    private var isDone = false
    private var holdsModels = false
    private var samples: [Float]?
    private var readDisposable: Disposable?
    private var blockingDisposable: Disposable?
    /// A dictation or a message transcription is running: the story's run waits.
    private var isBlocked = false

    private var generation = 0
    private var transcription: ChatInputDictationMessageTranscription?

    init(context: AccountContext, asset: AVAsset, windowStart: Double, status: @escaping (StoryCaptionsStatus) -> Void) {
        self.context = context
        self.asset = asset
        self.windowStart = windowStart
        self.status = status
    }

    func start() {
        self.status(.transcribing)
        ChatInputDictationModels.holdModelsForStory()
        self.holdsModels = true

        self.blockingDisposable = (combineLatest(ChatInputDictationModels.dictationActivity.get(), ChatInputDictationModels.messageTranscriptionActivity.get())
        |> map { dictation, messages -> Bool in
            return dictation || messages
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).start(next: { [weak self] blocked in
            self?.blockingUpdated(blocked)
        })

        let start = CFAbsoluteTimeGetCurrent()
        self.readDisposable = (storyCaptionsReadAudio(asset: self.asset, start: self.windowStart, maxDuration: storyCaptionsMaxDuration)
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
            if !self.isBlocked {
                self.run()
            } else {
                storyCaptionsLog("waiting for a dictation or a message transcription")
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
        self.blockingDisposable?.dispose()
        self.blockingDisposable = nil
        self.samples = nil
        if self.holdsModels {
            self.holdsModels = false
            ChatInputDictationModels.releaseStoryModelsWhenIdle()
            storyCaptionsLog("models released")
        }
    }

    private func blockingUpdated(_ blocked: Bool) {
        self.isBlocked = blocked
        guard !self.isDone else {
            return
        }
        if blocked {
            if self.transcription != nil {
                storyCaptionsLog("a dictation or a message transcription started: the run stops and starts over after it")
                self.stopRun()
                self.status(.transcribing)
            }
        } else if self.transcription == nil, self.samples != nil {
            self.run()
        }
    }

    private func stopRun() {
        self.generation += 1
        if let transcription = self.transcription {
            self.transcription = nil
            transcription.transcriber.cancel()
            transcription.cancelPreparation()
        }
    }

    private func run() {
        guard let samples = self.samples, !self.isDone else {
            return
        }
        self.generation += 1
        let generation = self.generation

        let transcription = ChatInputDictationModels.makeMessageTranscriber(context: self.context, log: { line in
            storyCaptionsLog(line)
        })
        if let off = transcription.speechAnalyzerOff {
            storyCaptionsLog("SpeechAnalyzer: \(off)")
        }
        self.transcription = transcription

        transcription.transcriber.transcribe(samples, callbackQueue: DispatchQueue.main, downloadProgress: { [weak self] value in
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
            self.transcription = nil
            switch outcome {
            case let .transcribed(language, _, words):
                let windowStart = self.windowStart
                let captionWords = storyCaptionWords(words).map { word in
                    CaptionWord(text: word.text, start: word.start + windowStart, end: word.end + windowStart)
                }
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
                case .otherLanguage, .tooLong, .noModel:
                    self.finish(.unsupported)
                case .failed:
                    self.finish(.failed)
                }
            case .cancelled:
                // A dictation, a message transcription or the editor stopped it; whoever did decides what follows.
                break
            }
        })
    }
}
