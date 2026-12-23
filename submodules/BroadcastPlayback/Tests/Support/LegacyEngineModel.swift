import Foundation
@testable import BroadcastPlayback

// What the lab reads of a playback: whether it has started, whether it is playing now, and the media time it plays.
protocol LabPlayback: AnyObject {
    var isPlaying: Bool { get }
    var positionMs: Int64? { get }
}

// The old engine's scheduler, `StreamingMediaContext` (`tgcalls/group/StreamingMediaContext.cpp` at tgcalls 66a4591),
// ported for the lab so the controller can be compared with it on the same server, link
// and scenarios:
// - start (`requestSegmentsIfNeeded`, 629-667): the time request's `floor(t / 1000) · 1000 − 2000`, asked again after
//   1 s while that is ≤ 0;
// - requests (673-717): pending segments while (available + pending) · 1000 ≤ 2000, each the audio (or unified, at full
//   quality) part plus one video part per active channel that the mapping of the newest available segment names, at
//   the channel's quality; all of a segment's parts requested at once;
// - statuses (845-889): NotReady again after 100 ms; a resync re-anchors at the response's second (listener) or asks
//   the time again (unified) and drops every pending segment;
// - availability (912-951): a pending segment becomes available only when it is the first and complete;
// - render (272-554), every 1/120 s: wait until the available segments hold `wait` ms; with none available, wait for
//   3000 ms and reset the clock (an underrun); else play the first one from the reference and drop it after 1000 ms.
// A join-missing answer is the CLI's `runBroadcastRejoin`: the context is destroyed at once (playback stops, every
// segment is lost) and a fresh one starts two round trips later.
// Not modelled: the audio-only early advance (a part's audio ends before its 1000 ms only when the ring runs ahead, which
// the lab does not have) and the tiles' in-place re-fetch (`requestPendingVideoQualityUpdate`), whose extra bytes the
// lab's link does not carry.
final class LegacyEngineModel: LabPlayback {
    private final class PendingPart {
        let kind: BroadcastPartKind
        var isDone = false
        var info = BroadcastPartInfo()
        var task: BroadcastCancellable?
        var minRequestTime: Double = 0.0

        init(kind: BroadcastPartKind) {
            self.kind = kind
        }
    }

    private final class PendingSegment {
        let timestampMs: Int64
        var parts: [PendingPart]

        init(timestampMs: Int64, parts: [PendingPart]) {
            self.timestampMs = timestampMs
            self.parts = parts
        }
    }

    private static let segmentDurationMs: Int64 = 1000
    private static let segmentBufferDurationMs: Int64 = 2000
    private static let renderInterval = 1.0 / 120.0

    private let environment: LabEnvironment
    private let format: BroadcastFormat
    private let roundTrip: Double

    private var activeChannels: [BroadcastVideoChannelRequest] = []
    private var nextSegmentTimestamp: Int64 = -1
    private var timeRequest: BroadcastCancellable?
    private var timeRetry: BroadcastCancellable?
    private var pending: [PendingSegment] = []
    private var available: [(timestampMs: Int64, info: BroadcastPartInfo)] = []
    private var waitForBufferedMs: Int64?
    private var playbackReference: Double?
    private var currentMapping: [String: Int32] = [:]
    private var renderTimer: BroadcastCancellable?
    private var checkTimer: BroadcastCancellable?
    private var isDestroyed = false
    private var wasWaiting = true

    private(set) var isPlaying = false
    private(set) var positionMs: Int64?
    // Segments that became available, in all.
    private(set) var madeAvailableCount = 0
    // The available segments each time playback started again after a wait (the first start included).
    private(set) var resumeAvailableCounts: [Int] = []

    init(environment: LabEnvironment, format: BroadcastFormat, roundTrip: Double) {
        self.environment = environment
        self.format = format
        self.roundTrip = roundTrip
    }

    func setRequestedVideoChannels(_ channels: [BroadcastVideoChannelRequest]) {
        self.activeChannels = channels
    }

    func start() {
        self.scheduleRender(after: 0.0)
    }

    private func scheduleRender(after delay: Double) {
        self.renderTimer = self.environment.schedule(after: delay, { [weak self] in
            guard let self else {
                return
            }
            self.render()
            self.scheduleRender(after: LegacyEngineModel.renderInterval)
        })
    }

    // MARK: Render

    private var availableDurationMs: Int64 {
        return Int64(self.available.count) * LegacyEngineModel.segmentDurationMs
    }

    private func render() {
        self.isPlaying = false
        if self.isDestroyed {
            return
        }
        let now = self.environment.now
        repeat {
            if let wait = self.waitForBufferedMs {
                if self.availableDurationMs < wait {
                    break
                }
                self.waitForBufferedMs = nil
            }
            if self.available.isEmpty {
                self.playbackReference = nil
                self.waitForBufferedMs = LegacyEngineModel.segmentBufferDurationMs + LegacyEngineModel.segmentDurationMs
                self.wasWaiting = true
                break
            }
            if self.wasWaiting {
                self.wasWaiting = false
                self.resumeAvailableCounts.append(self.available.count)
            }
            if self.playbackReference == nil {
                self.playbackReference = now
            }
            let reference = self.playbackReference ?? now
            let relative = now - reference
            let segment = self.available[0]
            self.isPlaying = true
            self.positionMs = segment.timestampMs + Int64((min(max(relative, 0.0), 1.0) * 1000.0).rounded(.down))
            if relative >= 1.0 {
                self.playbackReference = reference + 1.0
                self.available.removeFirst()
            }
        } while false
        self.requestSegmentsIfNeeded()
        self.checkPendingSegments()
    }

    // MARK: Requests

    private func requestSegmentsIfNeeded() {
        if self.isDestroyed {
            return
        }
        while true {
            if self.nextSegmentTimestamp == -1 {
                if self.timeRequest == nil && self.timeRetry == nil {
                    self.timeRequest = self.environment.requestLiveEdge(completion: { [weak self] outcome in
                        guard let self, !self.isDestroyed else {
                            return
                        }
                        self.timeRequest = nil
                        var adjusted: Int64 = 0
                        if case let .edge(timestamp) = outcome, timestamp > 0 {
                            adjusted = timestamp / LegacyEngineModel.segmentDurationMs * LegacyEngineModel.segmentDurationMs - LegacyEngineModel.segmentBufferDurationMs
                        }
                        if adjusted <= 0 {
                            self.timeRetry = self.environment.schedule(after: 1.0, { [weak self] in
                                guard let self else {
                                    return
                                }
                                self.timeRetry = nil
                                self.requestSegmentsIfNeeded()
                            })
                        } else {
                            self.nextSegmentTimestamp = adjusted
                            self.requestSegmentsIfNeeded()
                        }
                    })
                }
                break
            } else {
                let availableAndRequested = self.availableDurationMs + Int64(self.pending.count) * LegacyEngineModel.segmentDurationMs
                if availableAndRequested > LegacyEngineModel.segmentBufferDurationMs {
                    break
                }
            }

            var parts: [PendingPart] = []
            switch self.format {
            case .listener:
                parts.append(PendingPart(kind: .audio))
                for channel in self.activeChannels {
                    if let channelId = self.currentMapping[channel.endpointId] {
                        parts.append(PendingPart(kind: .video(channelId: channelId, quality: channel.maxQuality)))
                    }
                }
            case .unified:
                parts.append(PendingPart(kind: .unified(quality: .full)))
            }
            self.pending.append(PendingSegment(timestampMs: self.nextSegmentTimestamp, parts: parts))
            self.nextSegmentTimestamp += LegacyEngineModel.segmentDurationMs
        }
    }

    private func discardAllPendingSegments() {
        for segment in self.pending {
            for part in segment.parts {
                part.task?.cancel()
            }
        }
        self.pending.removeAll()
    }

    private func checkPendingSegments() {
        if self.isDestroyed {
            return
        }
        let now = self.environment.now
        var minDelay = Double.infinity
        var shouldRequestMore = false
        var index = 0
        while index < self.pending.count {
            let segment = self.pending[index]
            var allDone = true
            for part in segment.parts {
                if !part.isDone {
                    allDone = false
                }
                if !part.isDone && part.task == nil {
                    if part.minRequestTime != 0.0 && part.minRequestTime > now {
                        minDelay = min(minDelay, part.minRequestTime - now)
                        continue
                    }
                    let timestampMs = segment.timestampMs
                    part.task = self.environment.loadPart(BroadcastPartRequest(timestampMs: timestampMs, kind: part.kind), progress: { _ in }, completion: { [weak self, weak segment, weak part] outcome in
                        guard let self, let segment, let part, !self.isDestroyed else {
                            return
                        }
                        self.handle(outcome, part: part, segment: segment)
                    })
                }
            }
            if allDone && index == 0 {
                if case .listener = self.format, let audio = segment.parts.first {
                    self.currentMapping = audio.info.videoChannels
                }
                self.available.append((segment.timestampMs, segment.parts.first?.info ?? BroadcastPartInfo()))
                self.madeAvailableCount += 1
                shouldRequestMore = true
                self.pending.remove(at: 0)
                continue
            }
            index += 1
        }
        if minDelay.isFinite {
            self.checkTimer?.cancel()
            self.checkTimer = self.environment.schedule(after: max(minDelay, 0.01), { [weak self] in
                self?.checkPendingSegments()
            })
        }
        if shouldRequestMore {
            self.requestSegmentsIfNeeded()
        }
    }

    private func handle(_ outcome: BroadcastPartOutcome, part: PendingPart, segment: PendingSegment) {
        part.task = nil
        switch outcome {
        case let .data(_, _, info):
            part.isDone = true
            part.info = info
            if self.nextSegmentTimestamp == -1 {
                self.nextSegmentTimestamp = segment.timestampMs + LegacyEngineModel.segmentDurationMs
            }
            self.checkPendingSegments()
        case .notReady:
            part.minRequestTime = self.environment.now + 0.1
            self.checkPendingSegments()
        case let .resyncNeeded(responseTimestamp):
            switch self.format {
            case .unified:
                self.nextSegmentTimestamp = -1
            case .listener:
                let responseMs = Int64(responseTimestamp * 1000.0)
                self.nextSegmentTimestamp = responseMs / LegacyEngineModel.segmentDurationMs * LegacyEngineModel.segmentDurationMs
            }
            self.discardAllPendingSegments()
            self.requestSegmentsIfNeeded()
            self.checkPendingSegments()
        case .rejoinNeeded:
            self.destroyAndRestart()
        }
    }

    // `runBroadcastRejoin`: connection mode None at once, Broadcast two round trips later, a fresh context.
    private func destroyAndRestart() {
        self.isDestroyed = true
        self.isPlaying = false
        self.discardAllPendingSegments()
        self.timeRequest?.cancel()
        self.timeRequest = nil
        self.timeRetry?.cancel()
        self.timeRetry = nil
        self.checkTimer?.cancel()
        self.checkTimer = nil
        let _ = self.environment.schedule(after: 2.0 * self.roundTrip, { [weak self] in
            guard let self else {
                return
            }
            self.isDestroyed = false
            self.nextSegmentTimestamp = -1
            self.available.removeAll()
            self.waitForBufferedMs = nil
            self.playbackReference = nil
            self.currentMapping = [:]
            self.wasWaiting = true
        })
    }
}
