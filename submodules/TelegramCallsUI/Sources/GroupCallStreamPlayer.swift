import Foundation
import QuartzCore
import CoreMedia
import CoreVideo
import CoreImage
import SwiftSignalKit
import TelegramCore
import AccountContext
import TelegramAudio
import UniversalMediaPlayer
import TelegramUniversalVideoContent
import TelegramVoip
import BroadcastPlayback

// An RTMP stream (or RTMP live story) played by the app: the broadcast controller in unified format feeds
// ChunkMediaPlayerV2 through a `.custom` source, and the player is the clock. No engine and no call audio device: the
// player's own audio session (`.play(mixWithOthers: false)`, output `.system`) is the stream's only one, and losing it
// makes the call leave, as today.
//
// The call owns it, so audio goes on with the stream sheet closed and picture-in-picture outlives the sheet; views host
// `playerNode`. Main queue only.
final class GroupCallStreamPlayer {
    // Small copies of the player's frames (at most 480 px wide, about 15 a second) for the stream sheet's video input:
    // its blurred backdrop, aspect and first frame. Copies, so no decoder buffer is held while it waits to be due. On the
    // player's data queue only.
    private final class FrameScaler {
        private static let maxWidth = 480
        private static let interval = 1.0 / 15.0

        // GPU scaling and YUV to BGRA, on any supported iOS (VTPixelTransferSession needs iOS 16).
        private let context = CIContext(options: [.workingColorSpace: NSNull()])
        private var pool: CVPixelBufferPool?
        private var poolSize: (Int, Int) = (0, 0)
        private var lastPts: Double?

        func scaled(_ sampleBuffer: CMSampleBuffer) -> (pts: Double, buffer: CVPixelBuffer)? {
            guard let image = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                return nil
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            guard pts.isFinite else {
                return nil
            }
            if let lastPts = self.lastPts, pts >= lastPts, pts - lastPts < FrameScaler.interval - 0.001 {
                return nil
            }
            let width = CVPixelBufferGetWidth(image)
            let height = CVPixelBufferGetHeight(image)
            guard width > 0, height > 0 else {
                return nil
            }
            let scale = min(1.0, Double(FrameScaler.maxWidth) / Double(width))
            let outWidth = max(2, Int(Double(width) * scale) & ~1)
            let outHeight = max(2, Int(Double(height) * scale) & ~1)
            if self.pool == nil || self.poolSize != (outWidth, outHeight) {
                let attributes: [String: Any] = [
                    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                    kCVPixelBufferWidthKey as String: outWidth,
                    kCVPixelBufferHeightKey as String: outHeight,
                    kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
                ]
                var pool: CVPixelBufferPool?
                CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
                self.pool = pool
                self.poolSize = (outWidth, outHeight)
            }
            guard let pool = self.pool else {
                return nil
            }
            var output: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output)
            guard let output else {
                return nil
            }
            let scaled = CIImage(cvPixelBuffer: image).transformed(by: CGAffineTransform(scaleX: CGFloat(outWidth) / CGFloat(width), y: CGFloat(outHeight) / CGFloat(height)))
            self.context.render(scaled, to: output)
            self.lastPts = pts
            return (pts, output)
        }
    }

    private static let maxPendingFrames = 30

    private final class Token: BroadcastCancellable {
        var cancelled = false
        var disposable: Disposable?

        func cancel() {
            self.cancelled = true
            self.disposable?.dispose()
            self.disposable = nil
        }
    }

    // The controller's view of the player. Answers after `stop` are dropped.
    private final class Environment: BroadcastPlaybackEnvironment {
        weak var owner: GroupCallStreamPlayer?

        var now: Double {
            return CACurrentMediaTime()
        }

        func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
            let token = Token()
            Queue.mainQueue().after(max(0.0, delay), { [weak self] in
                guard let self, let owner = self.owner, !owner.isStopped, !token.cancelled else {
                    return
                }
                action()
            })
            return token
        }

        func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
            let token = Token()
            guard let owner = self.owner, let fetcher = owner.fetcher else {
                completion(.failed)
                return token
            }
            token.disposable = fetcher.edge(completion: { [weak owner] outcome in
                guard let owner, !owner.isStopped, !token.cancelled else {
                    return
                }
                completion(outcome)
            })
            return token
        }

        func loadPart(_ request: BroadcastPartRequest, progress: @escaping (Int64) -> Void, completion: @escaping (BroadcastPartOutcome) -> Void) -> BroadcastCancellable {
            let token = Token()
            guard let owner = self.owner, let fetcher = owner.fetcher else {
                completion(.notReady)
                return token
            }
            token.disposable = fetcher.load(request, completion: { [weak owner] outcome, data in
                guard let owner, !owner.isStopped, !token.cancelled else {
                    return
                }
                if let data {
                    owner.held[request] = data
                }
                completion(outcome)
            })
            return token
        }

        func deliver(_ segment: BroadcastSegment) {
            self.owner?.deliver(segment)
        }

        func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
        }

        func setUnifiedPosition(_ positionMs: Int64) {
            self.owner?.setPosition(positionMs)
        }

        func discard(_ requests: [BroadcastPartRequest]) {
            self.owner?.discard(requests)
        }

        func requestRejoin() {
            self.owner?.rejoinNeeded()
        }
    }

    let playerNode: MediaPlayerNode
    private let player: ChunkMediaPlayerV2
    private let source: BroadcastStreamPlayerSource
    private let environment: Environment
    private let controller: BroadcastPlaybackController
    private let rejoinNeeded: () -> Void
    private let partQueue = Queue(name: "GroupCallStreamPlayer.parts")
    private let networkStatePromise = ValuePromise<OngoingGroupCallContext.NetworkState>(OngoingGroupCallContext.NetworkState(isConnected: false, isTransitioningFromBroadcastToRtc: false, isBroadcast: true), ignoreRepeated: true)
    private var statusDisposable: Disposable?
    private var networkTypeDisposable: Disposable?
    private let pendingFrames: Atomic<[(pts: Double, value: CVPixelBuffer)]>
    private let videoFrames = ValuePipe<OngoingGroupCallContext.VideoFrameData>()
    private let videoAspectPromise = ValuePromise<CGFloat?>(nil, ignoreRepeated: true)
    private var frameTimer: SwiftSignalKit.Timer?

    private var fetcher: GroupCallBroadcastFetcher?
    // A loaded part's bytes, until its segment is delivered or the part discarded.
    private var held: [BroadcastPartRequest: Data] = [:]
    // Segments whose part file is being written; a discard meanwhile drops the file when it is ready.
    private var building: [Int64: Bool] = [:]
    // Delivered segments whose part could not be read: the player skips them (`holeSkipTarget`).
    private var holes = Set<Int64>()
    private var hasPosition = false
    private var isStarted = false
    private var isStopped = false

    var status: Signal<MediaPlayerStatus, NoError> {
        return self.player.status
    }

    // The call's `"unified"` video: small frames released on the player's clock (the sheet's backdrop and first frame).
    var video: Signal<OngoingGroupCallContext.VideoFrameData, NoError> {
        return self.videoFrames.signal()
    }

    // The stream's aspect, from the displayed frames as the player enqueues them (`displayedAspect`); the sheet shows the
    // player once it has one (`MediaStreamVideoAspect`). Main queue.
    var videoAspect: Signal<CGFloat, NoError> {
        return self.videoAspectPromise.get()
        |> mapToSignal { aspect -> Signal<CGFloat, NoError> in
            return aspect.flatMap { .single($0) } ?? .complete()
        }
    }

    var networkState: Signal<OngoingGroupCallContext.NetworkState, NoError> {
        return self.networkStatePromise.get()
    }

    init(context: AccountContext, audioSession: ManagedAudioSession, rejoinNeeded: @escaping () -> Void, audioSessionLost: @escaping () -> Void) {
        self.rejoinNeeded = rejoinNeeded
        self.playerNode = MediaPlayerNode()
        self.source = BroadcastStreamPlayerSource()
        let pendingFrames = Atomic<[(pts: Double, value: CVPixelBuffer)]>(value: [])
        self.pendingFrames = pendingFrames
        let scaler = FrameScaler()
        let lastVideoAspect = Atomic<CGFloat?>(value: nil)
        let videoAspectPromise = self.videoAspectPromise
        self.player = ChunkMediaPlayerV2(
            params: ChunkMediaPlayerV2.MediaDataReaderParams(context: context),
            audioSessionManager: audioSession,
            source: .custom(self.source),
            video: true,
            enableSound: true,
            onAudioSessionDeactivated: {
                audioSessionLost()
            },
            onVideoSampleBuffer: { sampleBuffer in
                // The sheet keeps the player hidden until this has arrived on main (`MediaStreamVideoAspect`). Only a
                // change is sent: one main-queue hop per aspect, not per frame.
                let aspect = GroupCallStreamPlayer.displayedAspect(CMSampleBufferGetFormatDescription(sampleBuffer))
                if lastVideoAspect.swap(aspect) != aspect {
                    Queue.mainQueue().async {
                        videoAspectPromise.set(aspect)
                    }
                }
                guard let frame = scaler.scaled(sampleBuffer) else {
                    return
                }
                let _ = pendingFrames.modify { current in
                    var updated = current
                    updated.append((frame.pts, frame.buffer))
                    if updated.count > GroupCallStreamPlayer.maxPendingFrames {
                        updated.removeFirst(updated.count - GroupCallStreamPlayer.maxPendingFrames)
                    }
                    return updated
                }
            },
            playerNode: self.playerNode
        )
        self.environment = Environment()
        self.controller = BroadcastPlaybackController(format: .unified, environment: self.environment, log: { text in
            Logger.shared.log("GroupCallStreamPlayer", text)
        })
        self.environment.owner = self

        self.statusDisposable = (self.player.status
        |> deliverOnMainQueue).start(next: { [weak self] status in
            self?.statusUpdated(status)
        })
        let frameTimer = SwiftSignalKit.Timer(timeout: 1.0 / 15.0, repeat: true, completion: { [weak self] in
            self?.emitDueFrame()
        }, queue: Queue.mainQueue())
        self.frameTimer = frameTimer
        frameTimer.start()
        self.networkTypeDisposable = (context.account.networkType
        |> deliverOnMainQueue).start(next: { [weak self] networkType in
            self?.controller.setNetworkClass(broadcastNetworkClass(networkType))
        })
    }

    deinit {
        self.statusDisposable?.dispose()
        self.networkTypeDisposable?.dispose()
        self.frameTimer?.invalidate()
    }

    // The join's stream data: the first starts the controller, later ones (a rejoin) tell it the call joined again.
    func setAudioStreamData(_ audioStreamData: OngoingGroupCallContext.AudioStreamData) {
        if self.isStopped {
            return
        }
        self.fetcher = GroupCallBroadcastFetcher(queue: Queue.mainQueue(), audioStreamData: audioStreamData)
        self.networkStatePromise.set(OngoingGroupCallContext.NetworkState(isConnected: true, isTransitioningFromBroadcastToRtc: false, isBroadcast: true))
        if self.isStarted {
            self.controller.rejoined()
        } else {
            self.isStarted = true
            self.controller.start()
        }
    }

    func stop() {
        if self.isStopped {
            return
        }
        self.controller.stop()
        self.isStopped = true
        self.player.pause()
        self.source.removeAll()
        self.held.removeAll()
        self.networkStatePromise.set(OngoingGroupCallContext.NetworkState(isConnected: false, isTransitioningFromBroadcastToRtc: false, isBroadcast: true))
        self.statusDisposable?.dispose()
        self.statusDisposable = nil
        self.networkTypeDisposable?.dispose()
        self.networkTypeDisposable = nil
        self.frameTimer?.invalidate()
        self.frameTimer = nil
        let _ = self.pendingFrames.swap([])
    }

    // The frame due at `now` on the player's clock: the latest at or before it; frames behind it are dropped. Nothing is
    // due while the clock stands still (a stall).
    static func takeDueFrame<T>(pending: inout [(pts: Double, value: T)], now: Double) -> T? {
        guard let index = pending.lastIndex(where: { $0.pts <= now }) else {
            return nil
        }
        let value = pending[index].value
        pending.removeFirst(index + 1)
        return value
    }

    private func emitDueFrame() {
        let now = self.player.currentTime
        var due: CVPixelBuffer?
        let _ = self.pendingFrames.modify { current in
            var updated = current
            due = GroupCallStreamPlayer.takeDueFrame(pending: &updated, now: now)
            return updated
        }
        if let due {
            self.videoFrames.putNext(OngoingGroupCallContext.VideoFrameData(pixelBuffer: due, rotation: 0))
        }
    }

    // A displayed frame's aspect: its own, or the sheet's default when its description has none to read. Every displayed
    // frame gives one, as the sheet shows the player only once an aspect has arrived.
    static func displayedAspect(_ formatDescription: CMFormatDescription?) -> CGFloat {
        return GroupCallStreamPlayer.videoAspect(formatDescription) ?? 16.0 / 9.0
    }

    // A frame's aspect (width over height) from its format description.
    static func videoAspect(_ formatDescription: CMFormatDescription?) -> CGFloat? {
        guard let formatDescription, CMFormatDescriptionGetMediaType(formatDescription) == kCMMediaType_Video else {
            return nil
        }
        let dimensions = CMVideoFormatDescriptionGetDimensions(formatDescription)
        guard dimensions.width > 0, dimensions.height > 0 else {
            return nil
        }
        return CGFloat(dimensions.width) / CGFloat(dimensions.height)
    }

    // The stall indicator: buffering long enough for the player to show it.
    static func isStalled(_ status: MediaPlayerStatus) -> Bool {
        if case let .buffering(_, _, _, display) = status.status {
            return display
        }
        return false
    }

    // A unified part's slice written to a temp file, with its audio's length; nil when the part cannot be read.
    static func makePart(from data: Data) -> (file: EngineTempBoxFile, audioDurationSeconds: Double?, codecName: String?)? {
        guard let slice = broadcastPartSlice(data) else {
            return nil
        }
        let file = EngineTempBox.shared.tempFile(fileName: "part.mp4")
        guard let _ = try? slice.write(to: URL(fileURLWithPath: file.path), options: .atomic), let info = extractFFMpegMediaInfo(path: file.path) else {
            EngineTempBox.shared.dispose(file)
            return nil
        }
        return (file, info.audio?.duration.seconds, info.video?.codecName)
    }

    // Where a stalled playhead skips to: the first part after an unreadable one it stopped at (within a second before it,
    // or in it), once such a part exists. The player bridges gaps of at most 0.5 s, so without this one unreadable part
    // would stop the stream for good, where today's engine skipped it and played on.
    static func holeSkipTarget(positionMs: Int64, isPlaying: Bool, holes: Set<Int64>, partTimestampsMs: [Int64]) -> Int64? {
        if isPlaying {
            return nil
        }
        for hole in holes.sorted() where positionMs >= hole - 1000 && positionMs < hole + BroadcastLivePosition.partDurationMs {
            return partTimestampsMs.sorted().first(where: { $0 >= hole + BroadcastLivePosition.partDurationMs })
        }
        return nil
    }

    private func statusUpdated(_ status: MediaPlayerStatus) {
        guard self.hasPosition, !self.isStopped else {
            return
        }
        let positionMs = Int64((status.timestamp * 1000.0).rounded())
        var isPlaying = false
        if case .playing = status.status {
            isPlaying = true
        }
        self.controller.updatePlayback(positionMs: positionMs, isPlaying: isPlaying)
        self.source.removePlayed(before: positionMs)
        self.holes = self.holes.filter { $0 + BroadcastLivePosition.partDurationMs > positionMs - 2000 }
        if let target = GroupCallStreamPlayer.holeSkipTarget(positionMs: positionMs, isPlaying: isPlaying, holes: self.holes, partTimestampsMs: self.source.partTimestampsMs) {
            self.holes = self.holes.filter { $0 >= target }
            self.player.seek(timestamp: Double(target) / 1000.0, play: true)
        }
    }

    private func setPosition(_ positionMs: Int64) {
        self.hasPosition = true
        self.player.seek(timestamp: Double(positionMs) / 1000.0, play: true)
    }

    private func deliver(_ segment: BroadcastSegment) {
        guard let data = self.held.removeValue(forKey: segment.primary) else {
            return
        }
        let timestampMs = segment.timestampMs
        self.building[timestampMs] = false
        self.partQueue.async { [weak self] in
            let part = GroupCallStreamPlayer.makePart(from: data)
            Queue.mainQueue().async {
                let discarded = self?.building.removeValue(forKey: timestampMs) ?? true
                guard let self, !self.isStopped, !discarded, let part else {
                    if let part {
                        EngineTempBox.shared.dispose(part.file)
                    } else if let self, !self.isStopped, !discarded {
                        self.holes.insert(timestampMs)
                    }
                    return
                }
                self.source.add(segmentTimestampMs: timestampMs, sliceFile: part.file, audioDurationSeconds: part.audioDurationSeconds, codecName: part.codecName)
            }
        }
    }

    private func discard(_ requests: [BroadcastPartRequest]) {
        var timestamps: [Int64] = []
        for request in requests {
            self.held.removeValue(forKey: request)
            if self.building[request.timestampMs] != nil {
                self.building[request.timestampMs] = true
            }
            timestamps.append(request.timestampMs)
        }
        self.source.remove(timestampsMs: timestamps)
    }
}
