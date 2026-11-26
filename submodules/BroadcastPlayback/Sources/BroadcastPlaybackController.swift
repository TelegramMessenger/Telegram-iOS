// Live position ported from hls.js v1.7.3 (src/controller/latency-controller.ts, src/controller/stream-controller.ts), Copyright (c) Dailymotion and hls.js contributors, Apache License 2.0.

import Foundation
import HLSPlayback

// Decides what a broadcast listener or stream viewer fetches and when it plays, replacing tgcalls'
// `StreamingMediaContext`. In listener format it owns the playback clock (the host's) and tells the environment when
// each segment starts; in unified format the player is the clock and reports its position (`updatePlayback`).
//
// Every call happens on the environment's thread.
public final class BroadcastPlaybackController {
    public struct Configuration: Equatable {
        // hls.js `liveSyncDurationCount` (× the 1 s target duration) and `liveSyncOnStallIncrease`.
        public var liveSyncDurationCount: Double = 3.0
        public var liveSyncOnStallIncrease: Double = 1.0
        // What the server keeps: the earliest a re-anchor may start.
        public var windowMs: Int64 = 30_000
        // Listener format: buffered ahead before the first play, and after an underrun. Today's engine waits 3000 ms; the
        // lab's sweep lowered it to 2000, where no cell stalls more and every stall is shorter (1000 adds a stall on
        // step-down).
        public var startBufferMs: Int = 1000
        public var resumeBufferMs: Int = 2000
        // Unified: loaded before the player gets its first parts (today's `ChunkMediaPlayerV2` stops whenever less than 1 s
        // is ahead), and loaded ahead of it before parts flow again after it stalled. With the real ladder (medium and
        // full; the server refuses thumbnail) no value wins every cell: on step-down 1000 stalls 6-7 times (3.4 s), 2000
        // 2-3 times (3.9 s), 3000 1-2 times (3.8 s; the engine stalls 4-5 times, 13.8 s); with events 2000 costs at most
        // 0.16 s against 1000 and 3000 up to 0.5 s more. 2000 (the sweep, 2026-11-03).
        public var unifiedStartBufferMs: Int = 2000
        public var unifiedResumeBufferMs: Int = 2000
        public var maxSegmentLoadsInFlight: Int = 2
        // hls.js `maxBufferLength`.
        public var maxBufferAheadMs: Int = 30_000
        public var notReadyRetryDelay: Double = 0.1
        public var edgeRetryDelay: Double = 1.0
        // How often in-flight parts are checked for lateness once playback started.
        public var latePollInterval: Double = 0.1
        // A video part is late when in flight longer than `lateWaitFactor` TTFB estimates with no more than the estimate
        // plus this margin until it is needed (the level below is assumed to cost about one wait). The lab's sweep
        // (2026-11-23) chose 4 and 0.15 s: with 2, a stream on the server-wait link stepped down after every NotReady
        // burst (0.77 of its video at full, 1.00 with 3 or 4); with 0.25, a stream on 3g stalled where the old engine
        // did not; 4 kept server-wait tiles at 0.97 against 0.94 with 3.
        public var lateMarginSeconds: Double = 0.15
        // A slow answer, not only a late request: in flight longer than this many TTFB estimates.
        public var lateWaitFactor: Double = 4.0
        // After a step-down the tile does not step down again for this long (one slow answer, one level).
        public var stepDownCooldownSeconds: Double = 2.0
        // A part whose requests were answered only NotReady over this long (from the first refused request's issue to the
        // latest's; a wait for an answer adds nothing), while its segment's audio has data: a level the server refuses.
        // Longer than the lab's 2 s NotReady burst after a live edge's NotReady: with only video in flight the two read
        // alike, and a burst ends.
        public var refusedLevelSeconds: Double = 3.0
        // On-time segments in a row (landing with at least the start buffer ahead) before a stepped-down tile tries the
        // level above. 6 from the lab's sweep: with 4, tiles on 3g stalled as often as the old engine (3), with 6 less
        // (2); 8 gained nothing more.
        public var stepUpSegments: Int = 6
        // A step-up is on probation until it has held this many segments (about a minute): a step-down before then is a
        // failed step-up and doubles the tile's wait (up to this many); holding that long resets the wait. A link that
        // carries the level for a while drains slowly: on the Duo on 3G (2026-11-23) full held 12-17 segments before
        // each stall, seven times in two minutes, while a window of `stepUpSegments` never saw a failure.
        public var maxStepUpSegments: Int = 64

        public init() {
        }
    }

    public enum State: Equatable {
        case idle
        case starting
        case playing
        case stalled
        case stopped
    }

    private static let partDurationMs = BroadcastLivePosition.partDurationMs

    final class PartLoad {
        let request: BroadcastPartRequest
        let endpointId: String?
        var info: BroadcastPartInfo?
        var bytes: Int64 = 0
        var task: BroadcastCancellable?
        var retry: BroadcastCancellable?
        var issueTime: Double = 0.0
        // Issued with no other load of this controller in flight: its answer's time holds a round trip.
        var issuedWhileIdle = false
        // Asked for by a step-down (a late part's level below, or a later segment's part at the new cap): exempt from the
        // late and stall rules, so one slow answer costs one level.
        var isReplacement = false
        // When it was first answered NotReady, and when its first and latest requests answered NotReady were issued.
        var firstNotReadyTime: Double?
        var firstNotReadyIssueTime: Double?
        var lastNotReadyIssueTime: Double?

        init(request: BroadcastPartRequest, endpointId: String?) {
            self.request = request
            self.endpointId = endpointId
        }

        var isDone: Bool {
            return self.info != nil
        }

        var isInFlight: Bool {
            return self.task != nil
        }

        var quality: BroadcastQuality? {
            switch self.request.kind {
            case .audio:
                return nil
            case let .video(_, quality), let .unified(quality):
                return quality
            }
        }
    }

    final class Segment {
        let timestampMs: Int64
        var primary: PartLoad
        // Endpoint → video part.
        var video: [String: PartLoad] = [:]
        // The channels the segment was requested for.
        var channels: [BroadcastVideoChannelRequest]
        // Requested once a mapping was known: its own audio part's mapping then corrects its video.
        let isRequestedWithMapping: Bool
        var isDropped = false

        init(timestampMs: Int64, primary: PartLoad, channels: [BroadcastVideoChannelRequest], isRequestedWithMapping: Bool) {
            self.timestampMs = timestampMs
            self.primary = primary
            self.channels = channels
            self.isRequestedWithMapping = isRequestedWithMapping
        }

        var isComplete: Bool {
            return self.primary.isDone && self.video.values.allSatisfy(\.isDone)
        }

        var allLoads: [PartLoad] {
            return [self.primary] + self.video.keys.sorted().compactMap { self.video[$0] }
        }

        var value: BroadcastSegment {
            var video: [String: BroadcastPartRequest] = [:]
            for (endpointId, load) in self.video {
                video[endpointId] = load.request
            }
            return BroadcastSegment(timestampMs: self.timestampMs, primary: self.primary.request, video: video, info: self.primary.info ?? BroadcastPartInfo())
        }
    }

    // A delivered, not yet playing segment's video part fetched again at a raised ceiling.
    final class Refetch {
        let timestampMs: Int64
        let endpointId: String
        let load: PartLoad
        var isDropped = false

        init(timestampMs: Int64, endpointId: String, load: PartLoad) {
            self.timestampMs = timestampMs
            self.endpointId = endpointId
            self.load = load
        }
    }

    private let format: BroadcastFormat
    private let environment: BroadcastPlaybackEnvironment
    let configuration: Configuration
    private let log: ((String) -> Void)?

    public private(set) var state: State = .idle {
        didSet {
            if self.state != oldValue {
                self.onStateChanged?(self.state)
            }
        }
    }
    public var onStateChanged: ((State) -> Void)?
    public private(set) var stallCount = 0

    // The live edge (ms) as last reported, and when.
    private var edgeMs: Int64?
    private var edgeHostTime: Double = 0.0
    private var edgeRequest: BroadcastCancellable?
    private var edgeRetry: BroadcastCancellable?

    private var nextSegmentTimestamp: Int64?
    // Requested segments not yet delivered, in timestamp order.
    private(set) var loading: [Segment] = []
    // Delivered segments the timeline still holds, by timestamp.
    private var delivered: [Int64: BroadcastSegment] = [:]
    private var newestDeliveredTimestamp: Int64?
    private var timeline: BroadcastListenerTimeline
    // The newest audio part's mapping, and its segment.
    private var newestMapping: [String: Int32]?
    private var newestMappingTimestamp: Int64 = Int64.min
    private(set) var requestedChannels: [BroadcastVideoChannelRequest] = []
    private var refetches: [Refetch] = []

    private var networkClass: HLSNetworkClass = .unknown
    private var ttfb = BroadcastTTFBEstimator()
    // Endpoint (`"unified"` for a stream) → the highest level its parts are requested at; none: its ceiling. A segment
    // requests each tile at `level(for:)`. Cleared (back to the ceilings) on a network class change; a raised ceiling
    // sets its tile's to the new ceiling. A resync or a rejoin keeps them: the link is the same one (on 3g each reset
    // to the ceilings cost a stall the old engine did not have).
    private var caps: [String: BroadcastQuality] = [:]
    // When each endpoint last stepped down (its cooldown).
    private var lastStepDown: [String: Double] = [:]
    // A stepped-down tile's on-time segments in a row since its cap last changed, the run it needs before stepping up
    // (none: `stepUpSegments`), and the segments since its last step-up while that step-up is on probation.
    private var onTimeRun: [String: Int] = [:]
    private var requiredRun: [String: Int] = [:]
    private var sinceStepUp: [String: Int] = [:]
    private var latePoll: BroadcastCancellable?
    // The last segment landed with at least the start buffer ahead, and playback has not stalled since: the link has
    // slack for a raise's re-fetches.
    private var lastLandedOnTime = false
    // When the requests answered with data in the last seconds were issued: a level answered only NotReady while
    // requests issued meanwhile get data is refused; when they get NotReady too it is the server's hiccup.
    private var dataIssueTimes: [Double] = []

    private var requestWake: BroadcastCancellable?
    private var requestWakeTime: Double?
    private var timelineWake: BroadcastCancellable?
    private var isRejoining = false
    // The first play has happened (listener: the clock's; unified: the player's).
    private var hasStartedPlaying = false

    // Unified: the player's position as it last reported it, the position (start or jump) waiting for its start
    // buffer, segments complete but not yet handed to the player, and those it holds.
    private var playerPositionMs: Int64?
    private var playerIsPlaying = false
    // When the player last reported (its position moves on while it plays).
    private var playerReportTime = 0.0
    private var pendingUnifiedPosition: Int64?
    private var isHoldingAfterStall = false
    private var isAwaitingResyncEdge = false
    private var held: [BroadcastSegment] = []
    private var unifiedDelivered: [BroadcastSegment] = []
    private static let unifiedEndpointId = "unified"
    // A stream's one channel. Medium and full only: a stream's server refuses thumbnail (FLOOD_WAIT, read as NotReady, so
    // a stream that had stepped down to it stalled until it re-anchored; @bbcpersian on the simulator, 2026-11-03).
    private static let unifiedChannel = BroadcastVideoChannelRequest(endpointId: BroadcastPlaybackController.unifiedEndpointId, minQuality: .medium, maxQuality: .full)

    public init(format: BroadcastFormat, environment: BroadcastPlaybackEnvironment, configuration: Configuration = Configuration(), log: ((String) -> Void)? = nil) {
        self.format = format
        self.environment = environment
        self.configuration = configuration
        self.log = log
        self.timeline = BroadcastListenerTimeline(startBufferMs: configuration.startBufferMs, resumeBufferMs: configuration.resumeBufferMs)
    }

    // MARK: Public

    // Media time at the playhead: the clock's (listener) or the player's (unified).
    public var positionMs: Int64? {
        switch self.format {
        case .listener:
            return self.timeline.positionMs(now: self.environment.now)
        case .unified:
            return self.playerPositionMs
        }
    }

    // Unified: the player's position in part time, and whether it is moving while asked to play (false: buffering).
    public func updatePlayback(positionMs: Int64, isPlaying: Bool) {
        guard self.format == .unified, self.state != .idle, self.state != .stopped else {
            return
        }
        self.playerPositionMs = positionMs
        self.playerReportTime = self.environment.now
        self.unifiedDelivered.removeAll(where: { $0.timestampMs + BroadcastPlaybackController.partDurationMs <= positionMs })
        if isPlaying {
            if !self.hasStartedPlaying {
                self.hasStartedPlaying = true
                self.log?("broadcast: playing at \(positionMs)")
            }
            self.isHoldingAfterStall = false
            self.state = .playing
            self.startLatePollIfNeeded()
        } else if self.hasStartedPlaying && self.playerIsPlaying {
            self.stallCount += 1
            self.isHoldingAfterStall = true
            self.lastLandedOnTime = false
            self.state = .stalled
            self.log?("broadcast: player stalled at \(positionMs), \(self.stallCount) so far")
        }
        self.playerIsPlaying = isPlaying
        self.releaseUnified()
        self.requestSegmentsIfNeeded()
    }

    // The live edge now: the last report plus the time since.
    public var liveEdgeMs: Int64? {
        guard let edgeMs = self.edgeMs else {
            return nil
        }
        // The microsecond keeps a wake scheduled for an exact millisecond from reading the one before it.
        return edgeMs + Int64(((self.environment.now - self.edgeHostTime) * 1000.0 + 1e-3).rounded(.down))
    }

    // The level an endpoint's video (`"unified"` for a stream) is requested at now.
    public func quality(endpointId: String) -> BroadcastQuality? {
        switch self.format {
        case .listener:
            return self.requestedChannels.first(where: { $0.endpointId == endpointId }).map { self.level(for: $0) }
        case .unified:
            return endpointId == BroadcastPlaybackController.unifiedEndpointId ? self.level(for: BroadcastPlaybackController.unifiedChannel) : nil
        }
    }

    // The endpoint's cap; nil while it is at its ceiling (tests).
    func cap(endpointId: String) -> BroadcastQuality? {
        return self.caps[endpointId]
    }

    // The on-time segments the endpoint needs before it steps up (tests).
    func stepUpWait(endpointId: String) -> Int {
        return self.requiredRun[endpointId] ?? self.configuration.stepUpSegments
    }

    var ttfbEstimateMs: Double {
        return self.ttfb.estimateMs
    }

    public func setNetworkClass(_ networkClass: HLSNetworkClass) {
        if networkClass == self.networkClass {
            return
        }
        self.networkClass = networkClass
        self.log?("broadcast: network class \(networkClass.rawValue)")
        self.resetCaps()
    }

    public func start() {
        guard self.state == .idle else {
            return
        }
        self.state = .starting
        self.requestEdge()
    }

    public func stop() {
        if self.state == .stopped {
            return
        }
        self.state = .stopped
        self.edgeRequest?.cancel()
        self.edgeRequest = nil
        self.edgeRetry?.cancel()
        self.edgeRetry = nil
        self.requestWake?.cancel()
        self.requestWake = nil
        self.timelineWake?.cancel()
        self.timelineWake = nil
        self.latePoll?.cancel()
        self.latePoll = nil
        self.dropLoading()
        self.dropRefetches(where: { _ in true })
        var discarded: [BroadcastPartRequest] = (self.unifiedDelivered + self.held).map(\.primary)
        self.unifiedDelivered.removeAll()
        self.held.removeAll()
        for timestamp in self.timeline.removeAll() {
            if let segment = self.delivered.removeValue(forKey: timestamp) {
                discarded.append(segment.primary)
                discarded.append(contentsOf: segment.video.keys.sorted().compactMap { segment.video[$0] })
            }
        }
        if !discarded.isEmpty {
            self.environment.discard(discarded)
        }
        self.log?("broadcast: stopped")
    }

    // The channels the views ask for. A raised ceiling re-fetches the endpoint's part, at the new choice, in every segment
    // after the playing one where it is lower; a lowered one keeps what is buffered; a removed endpoint's loads stop.
    public func setRequestedVideoChannels(_ channels: [BroadcastVideoChannelRequest]) {
        let previous = self.requestedChannels
        // Slack for a raise's re-fetches: the last segment landed on time and every tile is at its ceiling (one stepped
        // down means the link does not carry what is asked).
        let hasSlack = self.lastLandedOnTime && previous.allSatisfy({ self.level(for: $0) >= $0.maxQuality })
        self.requestedChannels = channels
        if channels != previous {
            self.log?("broadcast: channels " + channels.map({ "\($0.endpointId) \($0.minQuality)-\($0.maxQuality)" }).joined(separator: ", "))
        }
        if self.state == .idle || self.state == .stopped {
            return
        }
        let current = Set(channels.map(\.endpointId))
        for removed in previous.map(\.endpointId) where !current.contains(removed) {
            for segment in self.loading {
                segment.video[removed].map { self.cancel($0) }
                segment.video[removed] = nil
                segment.channels.removeAll(where: { $0.endpointId == removed })
            }
            self.dropRefetches(where: { $0.endpointId == removed })
            self.forgetTile(removed)
        }
        for channel in channels {
            guard let old = previous.first(where: { $0.endpointId == channel.endpointId }), channel != old else {
                continue
            }
            for segment in self.loading {
                if let index = segment.channels.firstIndex(where: { $0.endpointId == channel.endpointId }) {
                    segment.channels[index] = channel
                }
            }
            if channel.maxQuality > old.maxQuality {
                self.raise(channel, hasSlack: hasSlack)
            } else if self.level(for: channel) >= channel.maxQuality {
                // Lowered to or below where the tile is: at its ceiling, nothing to step up to.
                self.forgetTile(channel.endpointId)
            }
        }
        self.deliverCompletedSegments()
    }

    // The call joined again after `requestRejoin`.
    public func rejoined() {
        guard self.isRejoining, self.state != .stopped else {
            return
        }
        self.isRejoining = false
        self.log?("broadcast: rejoined")
        if let next = self.nextSegmentTimestamp, let edge = self.liveEdgeMs, next < edge - self.configuration.windowMs {
            switch self.format {
            case .listener:
                self.reanchor(edgeMs: edge)
            case .unified:
                // A stream moves its player to the new anchor (a jump), or it would wait at the old position forever.
                self.reanchorUnified(edgeMs: edge)
            }
        }
        self.requestSegmentsIfNeeded()
    }

    // MARK: Live edge

    private func requestEdge() {
        // An answer inside the call (it may come synchronously) has already cleared `edgeRequest`.
        var isAnswered = false
        let request = self.environment.requestLiveEdge(completion: { [weak self] outcome in
            isAnswered = true
            self?.handleEdge(outcome)
        })
        if !isAnswered {
            self.edgeRequest = request
        }
    }

    private func handleEdge(_ outcome: BroadcastEdgeOutcome) {
        if self.state == .stopped {
            return
        }
        self.edgeRequest = nil
        guard case let .edge(reportedMs) = outcome else {
            self.scheduleEdgeRetry()
            return
        }
        let edge = BroadcastLivePosition.edgeMs(format: self.format, reportedMs: reportedMs)
        let position = self.liveSyncPosition(edgeMs: edge)
        if position <= 0 {
            self.scheduleEdgeRetry()
            return
        }
        if self.isAwaitingResyncEdge {
            self.isAwaitingResyncEdge = false
            self.reanchorUnified(edgeMs: edge)
            self.requestSegmentsIfNeeded()
            return
        }
        self.edgeMs = edge
        self.edgeHostTime = self.environment.now
        let first = BroadcastLivePosition.partTimestamp(containing: position)
        self.nextSegmentTimestamp = first
        switch self.format {
        case .listener:
            self.timeline.firstOffsetMs = Int(position - first)
        case .unified:
            self.pendingUnifiedPosition = position
        }
        self.log?("broadcast: edge \(edge), start at \(position)")
        self.requestSegmentsIfNeeded()
    }

    // A stream's resync: the edge asked again. An anchor at or before what is loaded continues after it; one past it is
    // a jump, taken once the start buffer is loaded there (the old buffer plays until then).
    private func reanchorUnified(edgeMs: Int64) {
        self.edgeMs = edgeMs
        self.edgeHostTime = self.environment.now
        let position = self.liveSyncPosition(edgeMs: edgeMs)
        let anchor = BroadcastLivePosition.partTimestamp(containing: position)
        // What was handed to the player counts even once it has played it out (a jump back would replay it).
        let deliveredEnd = self.newestDeliveredTimestamp.map { $0 + BroadcastPlaybackController.partDurationMs }
        if let loadedEnd = self.unifiedLoadedEndMs ?? deliveredEnd, anchor <= loadedEnd {
            self.nextSegmentTimestamp = loadedEnd
            self.log?("broadcast: stream edge \(edgeMs) behind the buffer, continuing at \(loadedEnd)")
        } else {
            self.nextSegmentTimestamp = anchor
            self.pendingUnifiedPosition = position
            self.log?("broadcast: stream edge \(edgeMs), jumping to \(position)")
        }
    }

    // The end of what a stream has loaded (handed to the player or held).
    private var unifiedLoadedEndMs: Int64? {
        let newest = (self.unifiedDelivered + self.held).map(\.timestampMs).max()
        return newest.map { $0 + BroadcastPlaybackController.partDurationMs }
    }

    private func scheduleEdgeRetry() {
        self.edgeRetry = self.environment.schedule(after: self.configuration.edgeRetryDelay, { [weak self] in
            guard let self, self.state != .stopped else {
                return
            }
            self.edgeRetry = nil
            self.requestEdge()
        })
    }

    private func liveSyncPosition(edgeMs: Int64) -> Int64 {
        let targetLatency = BroadcastLivePosition.targetLatencyMs(liveSyncDurationCount: self.configuration.liveSyncDurationCount, stallCount: self.stallCount, liveSyncOnStallIncrease: self.configuration.liveSyncOnStallIncrease)
        return BroadcastLivePosition.liveSyncPositionMs(edgeMs: edgeMs, targetLatencyMs: targetLatency, windowMs: self.configuration.windowMs)
    }

    // A resync (or a rejoin after the window): continue at the new anchor, or after what is already delivered.
    private func reanchor(edgeMs: Int64) {
        self.edgeMs = edgeMs
        self.edgeHostTime = self.environment.now
        let position = self.liveSyncPosition(edgeMs: edgeMs)
        let anchor = BroadcastLivePosition.partTimestamp(containing: position)
        if let newest = self.newestDeliveredTimestamp {
            self.nextSegmentTimestamp = max(anchor, newest + BroadcastPlaybackController.partDurationMs)
        } else {
            self.nextSegmentTimestamp = anchor
            if !self.timeline.hasStarted {
                self.timeline.firstOffsetMs = Int(position - anchor)
            }
        }
        self.log?("broadcast: re-anchored at edge \(edgeMs), next \(self.nextSegmentTimestamp ?? -1)")
    }

    // MARK: Requests

    private var segmentsInFlight: Int {
        return self.loading.filter({ !$0.isComplete }).count
    }

    // Loaded ahead of the playhead, ms: the clock's buffer (listener), or what the stream has loaded past the player's
    // position (before the player reports, the position it was sent to).
    private var bufferedAheadMs: Int {
        switch self.format {
        case .listener:
            return self.timeline.bufferedAheadMs(now: self.environment.now)
        case .unified:
            guard var position = self.playerPositionMs ?? self.pendingUnifiedPosition, let loadedEnd = self.unifiedLoadedEndMs else {
                return 0
            }
            // Reports come now and then (the app's on status changes); playing, the player has moved on since.
            if self.playerIsPlaying && self.playerPositionMs != nil {
                position = min(loadedEnd, position + Int64(((self.environment.now - self.playerReportTime) * 1000.0).rounded(.down)))
            }
            return max(0, Int(loadedEnd - position))
        }
    }

    private var bufferedAheadSeconds: Double {
        return Double(self.bufferedAheadMs) / 1000.0
    }

    private func requestSegmentsIfNeeded() {
        // A stream waiting for its edge after a resync requests nothing, as the old engine does while it has no anchor.
        guard self.state == .starting || self.state == .playing || self.state == .stalled, !self.isRejoining, !self.isAwaitingResyncEdge else {
            return
        }
        // Read afresh every round and advanced before a segment's loads are issued: an answer that comes inside
        // `loadPart` runs this again from within.
        while let next = self.nextSegmentTimestamp, let edge = self.liveEdgeMs, !self.isAwaitingResyncEdge, !self.isRejoining {
            if self.segmentsInFlight >= self.configuration.maxSegmentLoadsInFlight {
                break
            }
            let ahead = self.bufferedAheadMs + self.loading.count * Int(BroadcastPlaybackController.partDurationMs)
            if ahead >= self.configuration.maxBufferAheadMs {
                break
            }
            if next + BroadcastPlaybackController.partDurationMs > edge {
                self.scheduleRequestWake(afterMs: next + BroadcastPlaybackController.partDurationMs - edge)
                break
            }
            self.nextSegmentTimestamp = next + BroadcastPlaybackController.partDurationMs
            self.requestSegment(at: next)
            if self.state == .stopped {
                break
            }
        }
    }

    private func scheduleRequestWake(afterMs: Int64) {
        let time = self.environment.now + Double(afterMs) / 1000.0
        if let current = self.requestWakeTime, self.requestWake != nil, abs(current - time) < 1e-9 {
            return
        }
        self.requestWake?.cancel()
        self.requestWakeTime = time
        self.requestWake = self.environment.schedule(after: Double(afterMs) / 1000.0, { [weak self] in
            guard let self else {
                return
            }
            self.requestWake = nil
            self.requestWakeTime = nil
            self.requestSegmentsIfNeeded()
        })
    }

    private func requestSegment(at timestampMs: Int64) {
        if self.format == .unified {
            let stream = BroadcastPlaybackController.unifiedChannel
            let segment = Segment(timestampMs: timestampMs, primary: PartLoad(request: BroadcastPartRequest(timestampMs: timestampMs, kind: .unified(quality: self.level(for: stream))), endpointId: stream.endpointId), channels: [stream], isRequestedWithMapping: false)
            self.loading.append(segment)
            self.issue(segment.primary, in: segment)
            return
        }
        let primary = PartLoad(request: BroadcastPartRequest(timestampMs: timestampMs, kind: .audio), endpointId: nil)
        let segment = Segment(timestampMs: timestampMs, primary: primary, channels: self.requestedChannels, isRequestedWithMapping: self.newestMapping != nil)
        var video: [PartLoad] = []
        if let mapping = self.newestMapping {
            for channel in BroadcastPlaybackController.issueOrder(self.requestedChannels) {
                if let channelId = mapping[channel.endpointId] {
                    let load = PartLoad(request: BroadcastPartRequest(timestampMs: timestampMs, kind: .video(channelId: channelId, quality: self.level(for: channel))), endpointId: channel.endpointId)
                    segment.video[channel.endpointId] = load
                    video.append(load)
                }
            }
        }
        self.loading.append(segment)
        self.issue(segment.primary, in: segment)
        for load in video {
            self.issue(load, in: segment)
        }
    }

    // Parts share the link in request order, so the one issued last is the one that runs late: a segment's video goes
    // highest ceiling first (the focused tile), then by endpoint.
    private static func issueOrder(_ channels: [BroadcastVideoChannelRequest]) -> [BroadcastVideoChannelRequest] {
        return channels.sorted(by: { lhs, rhs in
            if lhs.maxQuality != rhs.maxQuality {
                return lhs.maxQuality > rhs.maxQuality
            }
            return lhs.endpointId < rhs.endpointId
        })
    }

    // The level a tile is requested at: its cap within its floor and ceiling.
    private func level(for channel: BroadcastVideoChannelRequest) -> BroadcastQuality {
        let floor = min(channel.minQuality, channel.maxQuality)
        return max(floor, min(channel.maxQuality, self.caps[channel.endpointId] ?? channel.maxQuality))
    }

    // A tile's cap, cooldown, step-up run, wait and probation: gone when it leaves the screen, is raised, or is lowered to
    // where it is (a new start at its ceiling).
    private func forgetTile(_ endpointId: String) {
        self.caps[endpointId] = nil
        self.lastStepDown[endpointId] = nil
        self.onTimeRun[endpointId] = nil
        self.requiredRun[endpointId] = nil
        self.sinceStepUp[endpointId] = nil
    }

    // Back to the ceilings: a new network class says nothing about the link the caps were set on.
    private func resetCaps() {
        self.caps.removeAll()
        self.lastStepDown.removeAll()
        self.onTimeRun.removeAll()
        self.requiredRun.removeAll()
        self.sinceStepUp.removeAll()
    }

    private var loadsInFlight: Int {
        var count = 0
        for segment in self.loading {
            for load in segment.allLoads where load.isInFlight {
                count += 1
            }
        }
        for refetch in self.refetches where refetch.load.isInFlight {
            count += 1
        }
        return count
    }

    private func issue(_ load: PartLoad, in segment: Segment) {
        self.start(load, completion: { [weak self, weak segment, weak load] outcome in
            guard let self, let segment, let load else {
                return
            }
            self.handle(outcome, load: load, segment: segment)
        })
    }

    private func start(_ load: PartLoad, completion: @escaping (BroadcastPartOutcome) -> Void) {
        let now = self.environment.now
        load.retry = nil
        load.issueTime = now
        load.issuedWhileIdle = self.loadsInFlight == 0
        // An answer inside the call (SwiftSignalKit failures often come synchronously) has already been handled: the
        // task returned after it must not mark the load in flight again.
        var isAnswered = false
        let task = self.environment.loadPart(load.request, progress: { _ in
        }, completion: { outcome in
            isAnswered = true
            completion(outcome)
        })
        if !isAnswered {
            load.task = task
        }
        self.startLatePollIfNeeded()
    }

    private func cancel(_ load: PartLoad) {
        load.task?.cancel()
        load.task = nil
        load.retry?.cancel()
        load.retry = nil
    }

    // An answer's bookkeeping: one that is not data, sent with nothing else in flight (100 bytes: a round trip and the
    // server's wait), samples the TTFB.
    private func account(_ outcome: BroadcastPartOutcome, load: PartLoad) {
        load.task = nil
        if case .data = outcome {
            let now = self.environment.now
            self.dataIssueTimes.removeAll(where: { $0 < now - 10.0 })
            self.dataIssueTimes.append(load.issueTime)
            return
        }
        if load.issuedWhileIdle {
            self.ttfb.sample(ttfbMs: (self.environment.now - load.issueTime) * 1000.0)
        }
    }

    private func handle(_ outcome: BroadcastPartOutcome, load: PartLoad, segment: Segment) {
        if segment.isDropped || self.state == .stopped {
            return
        }
        self.account(outcome, load: load)
        switch outcome {
        case let .data(bytes, _, info):
            load.info = info
            load.bytes = bytes
            if load === segment.primary && self.format == .listener {
                self.applyMapping(info.videoChannels, of: segment)
            }
            self.deliverCompletedSegments()
        case .notReady:
            if load.firstNotReadyTime == nil {
                load.firstNotReadyTime = self.environment.now
                load.firstNotReadyIssueTime = load.issueTime
            }
            load.lastNotReadyIssueTime = load.issueTime
            load.retry = self.environment.schedule(after: self.configuration.notReadyRetryDelay, { [weak self, weak segment, weak load] in
                guard let self, let segment, let load, !segment.isDropped, self.state != .stopped else {
                    return
                }
                self.issue(load, in: segment)
            })
        case let .resyncNeeded(responseTimestamp):
            self.log?("broadcast: resync at \(segment.timestampMs)")
            let nextAfterDrop = self.dropLoading()
            self.nextSegmentTimestamp = nextAfterDrop ?? self.nextSegmentTimestamp
            switch self.format {
            case .listener:
                self.reanchor(edgeMs: Int64((responseTimestamp * 1000.0).rounded(.down)))
                self.requestSegmentsIfNeeded()
            case .unified:
                // A stream asks its edge again (`last_timestamp_ms`), as today.
                if !self.isAwaitingResyncEdge {
                    self.isAwaitingResyncEdge = true
                    self.edgeRequest?.cancel()
                    self.requestEdge()
                }
            }
        case .rejoinNeeded:
            self.log?("broadcast: join missing at \(segment.timestampMs)")
            if let next = self.dropLoading() {
                self.nextSegmentTimestamp = next
            }
            if !self.isRejoining {
                self.isRejoining = true
                self.environment.requestRejoin()
            }
        }
    }

    // A segment's own audio part names its video channels: correct what was requested with an older mapping.
    private func applyMapping(_ mapping: [String: Int32], of segment: Segment) {
        if segment.timestampMs >= self.newestMappingTimestamp {
            self.newestMapping = mapping
            self.newestMappingTimestamp = segment.timestampMs
        }
        guard segment.isRequestedWithMapping else {
            return
        }
        for channel in segment.channels {
            let endpointId = channel.endpointId
            let wanted = mapping[endpointId]
            if let existing = segment.video[endpointId] {
                guard case let .video(channelId, quality) = existing.request.kind else {
                    continue
                }
                if wanted == channelId {
                    continue
                }
                self.cancel(existing)
                self.discardIfLoaded(existing)
                segment.video[endpointId] = nil
                if let wanted {
                    let replacement = PartLoad(request: BroadcastPartRequest(timestampMs: segment.timestampMs, kind: .video(channelId: wanted, quality: min(quality, self.level(for: channel)))), endpointId: endpointId)
                    segment.video[endpointId] = replacement
                    self.issue(replacement, in: segment)
                }
            } else if let wanted {
                let load = PartLoad(request: BroadcastPartRequest(timestampMs: segment.timestampMs, kind: .video(channelId: wanted, quality: self.level(for: channel))), endpointId: endpointId)
                segment.video[endpointId] = load
                self.issue(load, in: segment)
            }
        }
    }

    // Cancels every load and forgets the segments not yet delivered; returns the first of them.
    @discardableResult
    private func dropLoading() -> Int64? {
        let first = self.loading.first?.timestampMs
        var loaded: [BroadcastPartRequest] = []
        for segment in self.loading {
            segment.isDropped = true
            for load in segment.allLoads {
                self.cancel(load)
                if load.isDone {
                    loaded.append(load.request)
                }
            }
        }
        self.loading.removeAll()
        // The environment holds what it loaded until it is delivered or discarded.
        if !loaded.isEmpty {
            self.environment.discard(loaded)
        }
        return first
    }

    // A part that landed and is replaced before its segment is delivered.
    private func discardIfLoaded(_ load: PartLoad) {
        if load.isDone {
            self.environment.discard([load.request])
        }
    }

    // MARK: The in-place update

    // The user asked for more: the tile's cap goes to the new ceiling, and, when the link has slack (the last segment
    // landed on time and no tile is stepped down), its parts below it are fetched again there. Without slack the
    // re-fetches would be a burst the link cannot carry (on poor-lte the tiles swap stalled on them, the old engine
    // never re-fetched; on the Duo on 3G enlarging a stepped-down tile stalled 7.3 s): segments asked from now get the
    // level.
    private func raise(_ channel: BroadcastVideoChannelRequest, hasSlack: Bool) {
        let endpointId = channel.endpointId
        let choice = channel.maxQuality
        self.forgetTile(endpointId)
        self.caps[endpointId] = choice
        guard hasSlack else {
            self.log?("broadcast: \(endpointId) raised to \(channel.maxQuality), from the next segment (no slack to refetch)")
            return
        }
        self.log?("broadcast: \(endpointId) raised to \(channel.maxQuality), refetching at \(choice)")
        // Segments still loading: replace the part in place.
        for segment in self.loading {
            guard let existing = segment.video[endpointId], case let .video(channelId, quality) = existing.request.kind, quality < choice else {
                continue
            }
            self.cancel(existing)
            self.discardIfLoaded(existing)
            let replacement = PartLoad(request: BroadcastPartRequest(timestampMs: segment.timestampMs, kind: .video(channelId: channelId, quality: choice)), endpointId: endpointId)
            segment.video[endpointId] = replacement
            self.issue(replacement, in: segment)
        }
        // Delivered segments not yet playing: fetch again, and deliver again when it lands.
        for entry in self.timeline.queue {
            guard let segment = self.delivered[entry.timestampMs], let existing = segment.video[endpointId], case let .video(channelId, quality) = existing.kind, quality < choice else {
                continue
            }
            if self.refetches.contains(where: { $0.timestampMs == entry.timestampMs && $0.endpointId == endpointId && ($0.load.quality ?? .thumbnail) >= choice }) {
                continue
            }
            self.dropRefetches(where: { $0.timestampMs == entry.timestampMs && $0.endpointId == endpointId })
            let refetch = Refetch(timestampMs: entry.timestampMs, endpointId: endpointId, load: PartLoad(request: BroadcastPartRequest(timestampMs: entry.timestampMs, kind: .video(channelId: channelId, quality: choice)), endpointId: endpointId))
            self.refetches.append(refetch)
            self.issueRefetch(refetch)
        }
    }

    private func issueRefetch(_ refetch: Refetch) {
        self.start(refetch.load, completion: { [weak self, weak refetch] outcome in
            guard let self, let refetch else {
                return
            }
            self.handleRefetch(outcome, refetch: refetch)
        })
    }

    private func handleRefetch(_ outcome: BroadcastPartOutcome, refetch: Refetch) {
        if refetch.isDropped || self.state == .stopped {
            return
        }
        self.account(outcome, load: refetch.load)
        switch outcome {
        case let .data(bytes, _, info):
            refetch.load.info = info
            refetch.load.bytes = bytes
            self.refetches.removeAll(where: { $0 === refetch })
            if self.timeline.queue.contains(where: { $0.timestampMs == refetch.timestampMs }), var segment = self.delivered[refetch.timestampMs], let old = segment.video[refetch.endpointId] {
                segment.video[refetch.endpointId] = refetch.load.request
                self.delivered[refetch.timestampMs] = segment
                self.environment.deliver(segment)
                self.environment.discard([old])
            } else {
                // It started playing meanwhile: the part is not needed.
                self.environment.discard([refetch.load.request])
            }
        case .notReady:
            refetch.load.retry = self.environment.schedule(after: self.configuration.notReadyRetryDelay, { [weak self, weak refetch] in
                guard let self, let refetch, !refetch.isDropped, self.state != .stopped else {
                    return
                }
                self.issueRefetch(refetch)
            })
        case .resyncNeeded, .rejoinNeeded:
            self.refetches.removeAll(where: { $0 === refetch })
        }
    }

    private func dropRefetches(where predicate: (Refetch) -> Bool) {
        for refetch in self.refetches where predicate(refetch) {
            refetch.isDropped = true
            self.cancel(refetch.load)
        }
        self.refetches.removeAll(where: { $0.isDropped })
    }

    // MARK: Stepping down

    private func startLatePollIfNeeded() {
        if self.latePoll != nil || !self.hasStartedPlaying || self.state == .stopped {
            return
        }
        self.latePoll = self.environment.schedule(after: self.configuration.latePollInterval, { [weak self] in
            guard let self else {
                return
            }
            self.latePoll = nil
            self.checkLateParts()
            if self.loading.contains(where: { !$0.isComplete }) {
                self.startLatePollIfNeeded()
            }
        })
    }

    // A segment's video (or unified) parts with their channels, in issue order.
    private func videoLoads(of segment: Segment) -> [(channel: BroadcastVideoChannelRequest, load: PartLoad)] {
        if case .unified = segment.primary.request.kind {
            return [(BroadcastPlaybackController.unifiedChannel, segment.primary)]
        }
        return BroadcastPlaybackController.issueOrder(segment.channels).compactMap { channel in
            segment.video[channel.endpointId].map { (channel, $0) }
        }
    }

    private func isCoolingDown(_ endpointId: String) -> Bool {
        guard let last = self.lastStepDown[endpointId] else {
            return false
        }
        return self.environment.now - last < self.configuration.stepDownCooldownSeconds
    }

    // The late-part and refused-level rules, every `latePollInterval` once playback started. A part is late, while
    // playing, when its request has been in flight longer than `lateWaitFactor` TTFB estimates and its segment is needed
    // within the estimate plus `lateMarginSeconds` (the index-th loading segment one second per index after the
    // buffer's end): a slow answer, not a late request. A replacement is never late. While stalled nothing is ahead, so
    // that would reduce to the request's age; the stall rule judges a stall instead. A part between NotReady retries has
    // no request in flight: the server does not have it yet, which is not the link's lateness, unless its refusals span
    // `refusedLevelSeconds` while the segment's audio (a stream: a later part) has data and requests issued while it was
    // refused got data (a burst that answers everything NotReady is the server's hiccup, not a refusal), or span twice
    // as long (with every segment in flight blocked on refused parts nothing else is asked). A step lowers the cap one
    // level from where it is and asks the part again one below its own; a part above the cap (asked before the cap
    // dropped) is brought to the cap without a new step. Audio is never stepped down.
    private func checkLateParts() {
        guard self.hasStartedPlaying, self.state == .playing || self.state == .stalled else {
            return
        }
        let now = self.environment.now
        let ttfb = self.ttfb.estimateMs / 1000.0
        let buffered = self.bufferedAheadSeconds
        var stepped = Set<String>()
        for segment in self.loading {
            for (channel, load) in self.videoLoads(of: segment) {
                // An answer inside a replacement's `loadPart` can deliver or drop segments: read where this one is now.
                guard !segment.isDropped, let index = self.loading.firstIndex(where: { $0 === segment }) else {
                    break
                }
                let neededIn = buffered + Double(index)
                let endpointId = channel.endpointId
                let floor = min(channel.minQuality, channel.maxQuality)
                guard !stepped.contains(endpointId), !load.isDone, !self.isCoolingDown(endpointId), let quality = load.quality, quality > floor, let lower = BroadcastQuality(rawValue: quality.rawValue - 1) else {
                    continue
                }
                let reason: String
                if self.state == .playing && !load.isReplacement && load.isInFlight && now - load.issueTime > self.configuration.lateWaitFactor * ttfb && neededIn <= ttfb + self.configuration.lateMarginSeconds {
                    reason = "late part at \(segment.timestampMs)"
                } else if let first = load.firstNotReadyIssueTime, let last = load.lastNotReadyIssueTime, last - first >= self.configuration.refusedLevelSeconds, self.isRefused(load) || last - first >= 2.0 * self.configuration.refusedLevelSeconds, self.hasAudioData(segment) {
                    reason = "refused at \(segment.timestampMs)"
                } else {
                    continue
                }
                stepped.insert(endpointId)
                let current = self.level(for: channel)
                if quality > current {
                    // Asked before the cap dropped: brought to the cap, not a new step.
                    self.replace(load, in: segment, endpointId: endpointId, at: current)
                } else {
                    // One event, one level: the cap one below where it is, the part one below its own level.
                    let cap = BroadcastQuality(rawValue: current.rawValue - 1) ?? floor
                    self.stepDown(endpointId, to: max(cap, floor), after: segment.timestampMs, reason: reason)
                    if self.state == .stopped {
                        return
                    }
                    self.replace(load, in: segment, endpointId: endpointId, at: lower)
                }
                if self.state == .stopped {
                    return
                }
            }
        }
    }

    // Requests issued while this part's were answered NotReady got data: the server serves, but not this level.
    private func isRefused(_ load: PartLoad) -> Bool {
        guard let first = load.firstNotReadyIssueTime, let last = load.lastNotReadyIssueTime else {
            return false
        }
        return self.dataIssueTimes.contains(where: { $0 > first && $0 <= last })
    }

    // Listener: the segment's audio landed. A stream: a later segment's part landed.
    private func hasAudioData(_ segment: Segment) -> Bool {
        switch self.format {
        case .listener:
            return segment.primary.isDone
        case .unified:
            guard let index = self.loading.firstIndex(where: { $0 === segment }) else {
                return false
            }
            return self.loading.dropFirst(index + 1).contains(where: { $0.primary.isDone })
        }
    }

    // The tile's cap drops to `level`; its parts above it in later segments still loading would be late too, so they are
    // asked again at the cap, as part of the same event.
    private func stepDown(_ endpointId: String, to level: BroadcastQuality, after timestampMs: Int64, reason: String) {
        self.caps[endpointId] = level
        self.lastStepDown[endpointId] = self.environment.now
        self.onTimeRun[endpointId] = 0
        self.log?("broadcast: \(endpointId) down to \(level): \(reason)")
        // A raise's re-fetches above the cap ask for a level the link has just shown it does not carry.
        self.dropRefetches(where: { $0.endpointId == endpointId && ($0.load.quality ?? .thumbnail) > level })
        if self.sinceStepUp.removeValue(forKey: endpointId) != nil, let failed = BroadcastQuality(rawValue: level.rawValue + 1) {
            let wait = min(self.stepUpWait(endpointId: endpointId) * 2, self.configuration.maxStepUpSegments)
            self.requiredRun[endpointId] = wait
            self.log?("broadcast: \(endpointId) waits \(wait) segments before trying \(failed) again")
        }
        for segment in self.loading where segment.timestampMs > timestampMs && !segment.isDropped {
            for (channel, load) in self.videoLoads(of: segment) where channel.endpointId == endpointId {
                guard !load.isDone, let quality = load.quality, quality > level else {
                    continue
                }
                self.replace(load, in: segment, endpointId: endpointId, at: max(level, min(channel.minQuality, channel.maxQuality)))
                if self.state == .stopped {
                    return
                }
            }
        }
    }

    // Cancels a part still loading and asks for it again at `level`, exempt from the late and stall rules.
    private func replace(_ load: PartLoad, in segment: Segment, endpointId: String, at level: BroadcastQuality) {
        self.cancel(load)
        let kind: BroadcastPartKind
        switch load.request.kind {
        case let .video(channelId, _):
            kind = .video(channelId: channelId, quality: level)
        case .unified, .audio:
            kind = .unified(quality: level)
        }
        let replacement = PartLoad(request: BroadcastPartRequest(timestampMs: segment.timestampMs, kind: kind), endpointId: endpointId)
        replacement.isReplacement = true
        if load === segment.primary {
            segment.primary = replacement
        } else {
            segment.video[endpointId] = replacement
        }
        self.issue(replacement, in: segment)
    }

    // Listener: playback stalled on a segment whose audio landed while a video part's request is still in flight. That
    // tile's cap steps down one level for the segments after it; the part itself keeps loading (the late rule runs only
    // while playing, and a part asked again lands no sooner on a link that still carries the first one's bytes). With
    // several, the smallest ceiling first, one per stall. A replacement, a tile cooling down and a part the server answered NotReady (its lateness, not the link's)
    // do not count. A stream's stalls have causes of their own and never step down.
    private func stepDownOnStall() {
        guard self.format == .listener, let first = self.loading.first, first.primary.isDone else {
            return
        }
        for (channel, load) in self.videoLoads(of: first).reversed() {
            let endpointId = channel.endpointId
            let floor = min(channel.minQuality, channel.maxQuality)
            let current = self.level(for: channel)
            guard load.isInFlight, !load.isReplacement, load.firstNotReadyTime == nil, !self.isCoolingDown(endpointId), let quality = load.quality, quality > floor, quality <= current, let cap = BroadcastQuality(rawValue: current.rawValue - 1) else {
                continue
            }
            self.stepDown(endpointId, to: max(cap, floor), after: first.timestampMs, reason: "stall waiting on video at \(first.timestampMs)")
            return
        }
    }

    // A segment landing with at least the start buffer still ahead is on time.
    private func isOnTime(aheadMs: Int) -> Bool {
        return aheadMs >= (self.format == .listener ? self.configuration.startBufferMs : self.configuration.unifiedStartBufferMs)
    }

    // MARK: Stepping up

    // A segment landed (first delivery), on time or not (`isOnTime(aheadMs:)`). A
    // stepped-down tile counts its on-time segments in a row; after its wait it steps up one level, one tile per segment,
    // the highest ceiling first. A step-up still unbroken after `maxStepUpSegments` resets the wait.
    private func noteLanded(_ segment: Segment, isOnTime: Bool) {
        let loads = self.videoLoads(of: segment)
        for (channel, _) in loads {
            let endpointId = channel.endpointId
            if let since = self.sinceStepUp[endpointId] {
                if since + 1 >= self.configuration.maxStepUpSegments {
                    self.sinceStepUp[endpointId] = nil
                    self.requiredRun[endpointId] = nil
                } else {
                    self.sinceStepUp[endpointId] = since + 1
                }
            }
            if self.level(for: channel) < channel.maxQuality {
                self.onTimeRun[endpointId] = isOnTime ? (self.onTimeRun[endpointId] ?? 0) + 1 : 0
            } else {
                self.onTimeRun[endpointId] = nil
            }
        }
        for (channel, _) in loads {
            let endpointId = channel.endpointId
            let level = self.level(for: channel)
            guard let run = self.onTimeRun[endpointId], run >= self.stepUpWait(endpointId: endpointId), level < channel.maxQuality, let higher = BroadcastQuality(rawValue: level.rawValue + 1) else {
                continue
            }
            self.caps[endpointId] = higher
            self.onTimeRun[endpointId] = 0
            self.sinceStepUp[endpointId] = 0
            self.log?("broadcast: \(endpointId) up to \(higher): \(run) segments on time")
            break
        }
    }

    // MARK: Delivery and the clock

    private func deliverCompletedSegments() {
        let now = self.environment.now
        while let first = self.loading.first, first.isComplete {
            self.loading.removeFirst()
            self.lastLandedOnTime = self.isOnTime(aheadMs: self.bufferedAheadMs)
            self.noteLanded(first, isOnTime: self.lastLandedOnTime)
            let value = first.value
            self.newestDeliveredTimestamp = max(self.newestDeliveredTimestamp ?? first.timestampMs, first.timestampMs)
            switch self.format {
            case .listener:
                self.delivered[first.timestampMs] = value
                self.environment.deliver(value)
                self.timeline.append(BroadcastListenerTimeline.Entry(timestampMs: first.timestampMs, audioDurationMs: value.info.audioDurationMs, hasVideo: !value.video.isEmpty, readyTime: now))
            case .unified:
                self.held.append(value)
            }
        }
        switch self.format {
        case .listener:
            self.updateTimeline()
        case .unified:
            self.releaseUnified()
        }
        self.requestSegmentsIfNeeded()
    }

    // Unified: hands held segments to the player. A start (or jump) waits until `unifiedStartBufferMs` is loaded from its
    // position, a player stall until `unifiedResumeBufferMs` is loaded ahead of the player; otherwise segments go as they
    // come.
    private func releaseUnified() {
        guard self.format == .unified, self.state != .stopped, !self.held.isEmpty else {
            return
        }
        self.held.sort(by: { $0.timestampMs < $1.timestampMs })
        if let target = self.pendingUnifiedPosition {
            let anchor = BroadcastLivePosition.partTimestamp(containing: target)
            var end = anchor
            for segment in self.held where segment.timestampMs == end {
                end += BroadcastPlaybackController.partDurationMs
            }
            if end - target < Int64(self.configuration.unifiedStartBufferMs) {
                return
            }
            let stale = self.unifiedDelivered + self.held.filter({ $0.timestampMs < anchor })
            if !stale.isEmpty {
                self.environment.discard(stale.map(\.primary))
            }
            self.unifiedDelivered.removeAll()
            self.held.removeAll(where: { $0.timestampMs < anchor })
            self.pendingUnifiedPosition = nil
            // Where the player is until it reports otherwise, from now.
            self.playerPositionMs = target
            self.playerReportTime = self.environment.now
            self.environment.setUnifiedPosition(target)
            self.log?("broadcast: stream position \(target)")
        } else if self.isHoldingAfterStall {
            guard let position = self.playerPositionMs, let loadedEnd = self.unifiedLoadedEndMs, loadedEnd - position >= Int64(self.configuration.unifiedResumeBufferMs) else {
                return
            }
            self.isHoldingAfterStall = false
        }
        for segment in self.held {
            self.environment.deliver(segment)
            self.unifiedDelivered.append(segment)
        }
        self.held.removeAll()
    }

    private func updateTimeline() {
        if self.state == .stopped {
            return
        }
        let now = self.environment.now
        for event in self.timeline.advance(now: now) {
            switch event {
            case let .announce(timestampMs, hostTime):
                self.environment.play(segmentTimestampMs: timestampMs, at: hostTime, offsetMs: 0)
            case let .play(timestampMs, hostTime, offsetMs, announced):
                if !announced {
                    self.environment.play(segmentTimestampMs: timestampMs, at: hostTime, offsetMs: offsetMs)
                }
                self.hasStartedPlaying = true
                self.forgetPlayedSegments(before: timestampMs)
                self.dropRefetches(where: { $0.timestampMs <= timestampMs })
                if self.state != .playing {
                    self.log?("broadcast: playing \(timestampMs) from \(offsetMs) ms")
                }
                self.state = .playing
                self.startLatePollIfNeeded()
            case let .stall(hostTime):
                self.forgetPlayedSegments(before: Int64.max)
                self.stallCount += 1
                self.lastLandedOnTime = false
                self.state = .stalled
                self.log?("broadcast: stalled at \(hostTime), \(self.stallCount) so far")
                self.stepDownOnStall()
            }
        }
        self.timelineWake?.cancel()
        self.timelineWake = nil
        if let wake = self.timeline.nextWakeTime {
            self.timelineWake = self.environment.schedule(after: max(0.0, wake - now), { [weak self] in
                guard let self else {
                    return
                }
                self.timelineWake = nil
                self.updateTimeline()
                self.requestSegmentsIfNeeded()
            })
        }
    }

    private func forgetPlayedSegments(before timestampMs: Int64) {
        for key in self.delivered.keys where key < timestampMs {
            self.delivered[key] = nil
        }
    }
}
