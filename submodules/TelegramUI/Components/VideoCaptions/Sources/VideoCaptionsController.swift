import Foundation
import SwiftSignalKit
import TelegramCore
import AccountContext
import ChatInputDictation
import ChatInputDictationEngine
import StoryCaptionsModel

private func videoCaptionsLog(_ text: @autoclosure () -> String) {
    #if DEBUG
    NSLog("[VideoCaptions] %@", text())
    #endif
}

/// What is known of a video's captions, kept for the last few videos of the launch: turning captions off and on or coming
/// back to a video recognizes nothing twice. Main queue.
private final class VideoCaptionsState {
    var route: SpeechRoute?
    /// No speech, or a language no model writes.
    var problem: VideoCaptionsController.Problem?
    var cuts: [Int: Double] = [:]
    var chunks: [Int: [CaptionWord]] = [:]

    private static let limit = 8
    private static var states: [(id: EngineMedia.Id, state: VideoCaptionsState)] = []

    static func state(id: EngineMedia.Id) -> VideoCaptionsState {
        let state = VideoCaptionsState.states.first(where: { $0.id == id })?.state ?? VideoCaptionsState()
        VideoCaptionsState.states.removeAll(where: { $0.id == id })
        VideoCaptionsState.states.append((id, state))
        if VideoCaptionsState.states.count > VideoCaptionsState.limit {
            VideoCaptionsState.states.removeFirst()
        }
        return state
    }
}

/// The captions of a playing video (the speech guide of 2026-11-24, §8.5): finds the language in its first 30 s (90 s
/// when there is no verdict), then recognizes the chunk under the playback position and the next one; a seek changes
/// which. Runs on the models voice messages use and gives way to a dictation and to message transcription, as story
/// captions do. Works while it lives. Main queue.
public final class VideoCaptionsController {
    public enum Problem {
        case noSpeech
        case unsupportedLanguage
        case failed
    }

    private static let maxAttempts = 3

    private let context: AccountContext
    private let source: VideoCaptionsAudioSource
    private let chunks: VideoCaptionsChunks
    private let allowsDownload: Bool
    private let state: VideoCaptionsState

    private var position: Double = 0.0
    private var isActivated = false
    private var isStopped = false
    private var isBlocked = false
    private var blockingDisposable: Disposable?

    private enum Job: Equatable {
        case identification
        case chunk(Int)
    }
    private var job: Job?
    private var generation = 0
    private var readDisposable: Disposable?
    private var transcription: ChatInputDictationMessageTranscription?
    private var attempts: [Int: Int] = [:]

    /// The words of every chunk recognized so far, at video time.
    public private(set) var words: [CaptionWord] = []
    public var wordsUpdated: (() -> Void)?
    /// There are no captions for this video (once).
    public var problemFound: ((Problem) -> Void)?
    /// A model downloads: 0...1, nil when it ended.
    public var downloadProgress: ((Double?) -> Void)?

    /// Whether captions can be offered at all.
    public static func isOffered(context: AccountContext) -> Bool {
        return ChatInputDictationModels.isOfferedOnDevice(context: context)
    }

    /// `allowsDownload`: the person asked for the captions now, so models missing on the device download.
    public init(context: AccountContext, fileId: EngineMedia.Id, source: VideoCaptionsAudioSource, duration: Double, allowsDownload: Bool) {
        self.context = context
        self.source = source
        self.chunks = VideoCaptionsChunks(duration: duration)
        self.allowsDownload = allowsDownload
        self.state = VideoCaptionsState.state(id: fileId)
        self.updateWords()

        ChatInputDictationModels.holdModelsForStory()
        self.blockingDisposable = (combineLatest(ChatInputDictationModels.dictationActivity.get(), ChatInputDictationModels.messageTranscriptionActivity.get())
        |> map { dictation, messages -> Bool in
            return dictation || messages
        }
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] blocked in
            guard let self else {
                return
            }
            self.isBlocked = blocked
            if blocked {
                self.stopJob()
            }
            self.schedule()
        })
    }

    deinit {
        self.blockingDisposable?.dispose()
        self.readDisposable?.dispose()
        // The owner may go on any thread.
        let transcription = self.transcription
        transcription?.transcriber.cancel()
        Queue.mainQueue().async {
            transcription?.cancelPreparation()
            ChatInputDictationModels.releaseStoryModelsWhenIdle()
        }
    }

    /// The playback position (seconds); the first call starts the work.
    public func update(position: Double) {
        guard position.isFinite else {
            return
        }
        let previousIndex = self.chunks.index(at: self.position)
        self.position = position
        if !self.isActivated {
            self.isActivated = true
            self.schedule()
        } else if previousIndex != self.chunks.index(at: position) {
            self.schedule()
        }
    }

    private func schedule() {
        guard self.isActivated, !self.isStopped, !self.isBlocked else {
            return
        }
        if let problem = self.state.problem {
            self.stop(problem)
            return
        }
        guard let route = self.state.route else {
            if self.job == nil {
                self.identify(seconds: 30.0)
            }
            return
        }
        let current = self.chunks.index(at: self.position)
        let wanted = [current, current + 1].filter { index in
            return index < self.chunks.count && self.state.chunks[index] == nil && self.attempts[index, default: 0] < VideoCaptionsController.maxAttempts
        }
        if case let .chunk(index)? = self.job {
            if wanted.first == index || (wanted.contains(index) && index == current) {
                return
            }
            // A seek: what is under the position comes first.
            self.stopJob()
        }
        if self.job == nil, let next = wanted.first {
            self.recognize(index: next, route: route)
        }
    }

    private func stopJob() {
        self.generation += 1
        self.job = nil
        self.readDisposable?.dispose()
        self.readDisposable = nil
        if let transcription = self.transcription {
            self.transcription = nil
            transcription.transcriber.cancel()
            transcription.cancelPreparation()
            self.downloadProgress?(nil)
        }
    }

    private func stop(_ problem: Problem?) {
        guard !self.isStopped else {
            return
        }
        self.stopJob()
        self.isStopped = true
        if let problem {
            self.problemFound?(problem)
        }
    }

    private func makeTranscription() -> ChatInputDictationMessageTranscription {
        let transcription = ChatInputDictationModels.makeMessageTranscriber(context: self.context, downloads: self.allowsDownload, log: { line in
            videoCaptionsLog(line)
        })
        self.transcription = transcription
        return transcription
    }

    private func progressHandler(generation: Int) -> (Double?) -> Void {
        return { [weak self] value in
            guard let self, self.generation == generation else {
                return
            }
            self.downloadProgress?(value)
        }
    }

    private func identify(seconds: Double) {
        self.generation += 1
        let generation = self.generation
        self.job = .identification
        let end = self.chunks.duration > 0.0 ? min(seconds, self.chunks.duration) : seconds
        self.readDisposable = (self.source.samples(range: 0.0 ..< end)
        |> deliverOnMainQueue).start(next: { [weak self] samples in
            guard let self, self.generation == generation else {
                return
            }
            guard let samples else {
                videoCaptionsLog("no readable audio")
                self.stop(.failed)
                return
            }
            let transcription = self.makeTranscription()
            transcription.transcriber.identify(samples, callbackQueue: .main, downloadProgress: self.progressHandler(generation: generation), completion: { [weak self] result in
                guard let self, self.generation == generation else {
                    return
                }
                self.transcription = nil
                self.job = nil
                switch result {
                case let .route(route):
                    self.state.route = route
                    self.schedule()
                case .noVerdict:
                    if seconds < 90.0 && end < self.chunks.duration {
                        self.identify(seconds: 90.0)
                    } else {
                        self.state.problem = .noSpeech
                        self.stop(.noSpeech)
                    }
                case let .server(reason):
                    self.failed(reason)
                case .cancelled:
                    break
                }
            })
        })
    }

    /// No route, or its model can't be had.
    private func failed(_ reason: MessageServerReason) {
        switch reason {
        case .otherLanguage:
            self.state.problem = .unsupportedLanguage
            self.stop(.unsupportedLanguage)
        case .noModel:
            // Not asked for now: the models stay undownloaded and there are no captions until they are asked for.
            self.stop(self.allowsDownload ? .failed : nil)
        case .noSpeech, .tooLong, .failed:
            self.stop(.failed)
        }
    }

    private func recognize(index: Int, route: SpeechRoute) {
        self.generation += 1
        let generation = self.generation
        self.job = .chunk(index)
        let range = self.chunks.audioRange(index)
        self.readDisposable = (self.source.samples(range: range)
        |> deliverOnMainQueue).start(next: { [weak self] samples in
            guard let self, self.generation == generation else {
                return
            }
            guard let samples else {
                videoCaptionsLog("chunk \(index): no readable audio")
                self.finished(index: index, words: nil)
                return
            }
            let lowerCut = index == 0 ? nil : self.cut(index, samples: samples, start: range.lowerBound)
            let upperCut = index == self.chunks.count - 1 ? nil : self.cut(index + 1, samples: samples, start: range.lowerBound)
            let part = VideoCaptionsChunks.recognized(samples: samples, start: range.lowerBound, lowerCut: lowerCut, upperCut: upperCut)
            let transcription = self.makeTranscription()
            transcription.transcriber.recognize(part.samples, route: route, callbackQueue: .main, downloadProgress: self.progressHandler(generation: generation), completion: { [weak self] outcome in
                guard let self, self.generation == generation else {
                    return
                }
                self.transcription = nil
                switch outcome {
                case let .transcribed(_, _, words):
                    let words = TinyASRWord.wholeWords(words).map { CaptionWord(text: $0.text, start: $0.start + part.start, end: $0.end + part.start) }
                    self.finished(index: index, words: VideoCaptionsChunks.kept(words, lowerCut: lowerCut, upperCut: upperCut))
                case .server(.noSpeech):
                    self.finished(index: index, words: [])
                case let .server(reason):
                    if reason == .noModel {
                        self.failed(reason)
                    } else {
                        self.finished(index: index, words: nil)
                    }
                case .cancelled:
                    break
                }
            })
        })
    }

    private func cut(_ boundary: Int, samples: [Float], start: Double) -> Double {
        // Found once, so the two chunks of a cut agree on it.
        if let cut = self.state.cuts[boundary] {
            return cut
        }
        let cut = VideoCaptionsChunks.cut(boundary: self.chunks.boundary(boundary), samples: samples, start: start)
        self.state.cuts[boundary] = cut
        return cut
    }

    private func finished(index: Int, words: [CaptionWord]?) {
        self.job = nil
        if let words {
            videoCaptionsLog("chunk \(index): \(words.count) words")
            self.state.chunks[index] = words
            self.updateWords()
            self.wordsUpdated?()
        } else {
            self.attempts[index, default: 0] += 1
        }
        self.schedule()
    }

    private func updateWords() {
        self.words = self.state.chunks.sorted(by: { $0.key < $1.key }).flatMap { $0.value }
    }
}
