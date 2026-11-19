import Foundation
import CoreMedia
import ImageIO
import SwiftSignalKit
import TelegramCore
import TelegramVoip

/// Where screen frames go: the call's screencast capturer.
protocol ScreencastVideoSink: AnyObject {
    func injectSampleBuffer(_ sampleBuffer: CMSampleBuffer, rotation: CGImagePropertyOrientation, completion: @escaping () -> Void)
}

extension OngoingCallVideoCapturer: ScreencastVideoSink {
}

/// Where screen frames come from: the ReplayKit broadcast extension's buffer
/// (`IpcScreencastFrameSource`) or the in-app ScreenCaptureKit capture.
///
/// A source has at most one current sink, compared by identity. A second `attach` replaces it;
/// `detach` and `stop` from any other sink do nothing, so a call that no longer owns a shared
/// source cannot end the share another call runs.
protocol ScreencastFrameSource: AnyObject {
    /// True while a share is running at the source.
    var isActive: Signal<Bool, NoError> { get }
    /// Frames go into `sink`; audio (48 kHz mono s16) into `audioData`, called on any queue.
    func attach(sink: ScreencastVideoSink, audioData: @escaping (Data) -> Void)
    /// Drops `sink` if it is the current one.
    func detach(sink: ScreencastVideoSink)
    /// Ends the share at its source (stops the capture, or tells the extension), if `sink` is the
    /// current one. Idempotent.
    func stop(sink: ScreencastVideoSink)
}

/// The ReplayKit broadcast extension's frames and audio, read from the shared buffer.
final class IpcScreencastFrameSource: ScreencastFrameSource {
    private let context: IpcGroupCallBufferAppContext
    private var sink: ScreencastVideoSink?
    private var audioData: ((Data) -> Void)?
    private var framesDisposable: Disposable?
    private var audioDataDisposable: Disposable?

    var isActive: Signal<Bool, NoError> {
        return self.context.isActive
    }

    /// basePath: the coordination directory, e.g. `<shared base path>/broadcast-coordination`.
    init(basePath: String) {
        self.context = IpcGroupCallBufferAppContext(basePath: basePath)

        self.framesDisposable = (self.context.frames
        |> deliverOnMainQueue).start(next: { [weak self] frame in
            guard let self, let sink = self.sink else {
                return
            }
            guard let sampleBuffer = sampleBufferFromPixelBuffer(pixelBuffer: frame.0) else {
                return
            }
            sink.injectSampleBuffer(sampleBuffer, rotation: frame.1, completion: {})
        })
        self.audioDataDisposable = (self.context.audioData
        |> deliverOnMainQueue).start(next: { [weak self] data in
            self?.audioData?(data)
        })
    }

    deinit {
        self.framesDisposable?.dispose()
        self.audioDataDisposable?.dispose()
    }

    func attach(sink: ScreencastVideoSink, audioData: @escaping (Data) -> Void) {
        self.sink = sink
        self.audioData = audioData
    }

    func detach(sink: ScreencastVideoSink) {
        if self.sink === sink {
            self.sink = nil
            self.audioData = nil
        }
    }

    func stop(sink: ScreencastVideoSink) {
        if self.sink === sink {
            self.context.stopScreencast()
        }
    }
}

/// Lets several sources feed one screencast, one at a time: the first source to become active
/// wins, a source that becomes active while another is winning is stopped, and only the
/// winner's frames and audio reach the attached sink (two producers into one
/// `addExternalAudioData` would garble the audio). A loser that is still active (its stop had no
/// effect) is stopped again whenever the arbiter takes the sources again, and takes over when the
/// winner ends, so a running share never goes without a consumer.
///
/// The arbiter attaches its own proxy sink to every source, which is what lets it stop a
/// losing source. Activity changes are expected on the main queue; frames and audio may arrive
/// on any queue.
final class ScreencastSourceArbiter: ScreencastFrameSource {
    private final class Proxy: ScreencastVideoSink {
        let index: Int
        weak var arbiter: ScreencastSourceArbiter?

        init(index: Int) {
            self.index = index
        }

        func injectSampleBuffer(_ sampleBuffer: CMSampleBuffer, rotation: CGImagePropertyOrientation, completion: @escaping () -> Void) {
            guard let arbiter = self.arbiter, let sink = arbiter.currentSink(forSourceAt: self.index) else {
                completion()
                return
            }
            sink.injectSampleBuffer(sampleBuffer, rotation: rotation, completion: completion)
        }
    }

    private struct State {
        var winnerIndex: Int?
        /// The active sources, in the order they became active (the winner among them).
        var activeIndices: [Int] = []
        var sink: ScreencastVideoSink?
        var audioData: ((Data) -> Void)?
    }

    private let sources: [ScreencastFrameSource]
    private let log: (String) -> Void
    private var proxies: [Proxy] = []
    private let state = Atomic<State>(value: State())
    private let isActivePromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let activityDisposables = DisposableSet()
    /// Whether the proxies are attached to the sources: from init until the sink detaches, and again
    /// from the next attach. Main queue.
    private var isAttachedToSources = false

    var isActive: Signal<Bool, NoError> {
        return self.isActivePromise.get()
    }

    /// log: where the arbiter's two log lines go (tests have no shared Logger).
    init(sources: [ScreencastFrameSource], log: @escaping (String) -> Void = { Logger.shared.log("Screencast", $0) }) {
        self.sources = sources
        self.log = log
        for index in 0 ..< sources.count {
            let proxy = Proxy(index: index)
            proxy.arbiter = self
            self.proxies.append(proxy)
        }
        self.attachToSources()
        for (index, source) in sources.enumerated() {
            self.activityDisposables.add(source.isActive.start(next: { [weak self] isActive in
                self?.sourceActivityChanged(isActive: isActive, sourceIndex: index)
            }))
        }
    }

    deinit {
        self.activityDisposables.dispose()
        self.detachFromSources()
    }

    private func attachToSources() {
        if self.isAttachedToSources {
            return
        }
        self.isAttachedToSources = true
        for (index, source) in self.sources.enumerated() {
            source.attach(sink: self.proxies[index], audioData: { [weak self] data in
                self?.forwardAudio(data, fromSourceAt: index)
            })
        }
        // A loser that became active while the arbiter held no source was told to stop by a sink the
        // source did not have, which did nothing; it is the proxy's again now.
        let activeLosers = self.state.with { state in
            return state.activeIndices.filter { $0 != state.winnerIndex }
        }
        for index in activeLosers {
            self.log("frame source \(index) is still active while another share runs; stopping it")
            self.sources[index].stop(sink: self.proxies[index])
        }
    }

    /// Lets go of the sources: a source that only this arbiter consumed sees its sink go (the in-app
    /// capture then stops, unless its share was handed to another call).
    private func detachFromSources() {
        if !self.isAttachedToSources {
            return
        }
        self.isAttachedToSources = false
        for (index, source) in self.sources.enumerated() {
            source.detach(sink: self.proxies[index])
        }
    }

    func attach(sink: ScreencastVideoSink, audioData: @escaping (Data) -> Void) {
        var previousSink: ScreencastVideoSink?
        let _ = self.state.modify { state in
            var state = state
            previousSink = state.sink
            state.sink = sink
            state.audioData = audioData
            return state
        }
        if let previousSink, previousSink !== sink {
            self.log("frame source: a new sink replaced the attached one")
        }
        self.attachToSources()
    }

    /// Drops `sink` if it is the current one, and with it the sources: an arbiter without a sink has
    /// no consumer, so it does not keep them (the next `attach` takes them again).
    func detach(sink: ScreencastVideoSink) {
        var wasCurrent = false
        let _ = self.state.modify { state in
            var state = state
            if state.sink === sink {
                wasCurrent = true
                state.sink = nil
                state.audioData = nil
            }
            return state
        }
        if wasCurrent {
            self.detachFromSources()
        }
    }

    func stop(sink: ScreencastVideoSink) {
        let winnerIndex = self.state.with { state -> Int? in
            return state.sink === sink ? state.winnerIndex : nil
        }
        if let winnerIndex {
            self.sources[winnerIndex].stop(sink: self.proxies[winnerIndex])
        }
    }

    private func currentSink(forSourceAt index: Int) -> ScreencastVideoSink? {
        return self.state.with { state in
            return state.winnerIndex == index ? state.sink : nil
        }
    }

    private func forwardAudio(_ data: Data, fromSourceAt index: Int) {
        let audioData = self.state.with { state in
            return state.winnerIndex == index ? state.audioData : nil
        }
        audioData?(data)
    }

    private func sourceActivityChanged(isActive: Bool, sourceIndex: Int) {
        enum Action {
            case none
            case becameActive
            case becameInactive
            /// The winner ended while another source was still active: that one is the share now.
            case tookOver(Int)
            case refuse
        }
        var action: Action = .none
        let _ = self.state.modify { state in
            var state = state
            if isActive {
                if !state.activeIndices.contains(sourceIndex) {
                    state.activeIndices.append(sourceIndex)
                }
                if state.winnerIndex == nil {
                    state.winnerIndex = sourceIndex
                    action = .becameActive
                } else if state.winnerIndex != sourceIndex {
                    action = .refuse
                }
            } else {
                state.activeIndices.removeAll(where: { $0 == sourceIndex })
                if state.winnerIndex == sourceIndex {
                    if let next = state.activeIndices.first {
                        state.winnerIndex = next
                        action = .tookOver(next)
                    } else {
                        state.winnerIndex = nil
                        action = .becameInactive
                    }
                }
            }
            return state
        }
        switch action {
        case .none:
            break
        case .becameActive:
            self.isActivePromise.set(true)
        case .becameInactive:
            self.isActivePromise.set(false)
        case let .tookOver(index):
            // A loser whose stop did not end its share (the extension kept broadcasting): its frames
            // now reach the call instead of going nowhere, and the call's share goes on.
            self.log("frame source \(index) takes over the share")
        case .refuse:
            self.log("frame source \(sourceIndex) became active while another share runs; stopping it")
            self.sources[sourceIndex].stop(sink: self.proxies[sourceIndex])
        }
    }
}
