import Foundation
import QuartzCore
import BroadcastPlayback
import BroadcastMediaC

public struct RunnerFetchResult: Equatable {
    // 0 success, 1 NotReady, 2 Resync, 3 JoinMissing (GoSfu_BroadcastFetch).
    public var status: Int32
    // The server's clock when the request arrived.
    public var responseMs: Int64
    public var data: Data?

    public init(status: Int32, responseMs: Int64, data: Data?) {
        self.status = status
        self.responseMs = responseMs
        self.data = data
    }
}

// The testbench's server, as the player sees it. Both calls block and run off the controller's queue.
public protocol RunnerServer: AnyObject {
    func fetch(_ request: BroadcastPartRequest, unified: Bool) -> RunnerFetchResult
    func edgeMs(unified: Bool) -> Int64
}

// The controller's environment in real time: its queue is the controller's thread (and the audio core's control
// thread), fetches run on a concurrent queue and answer on the controller's, `now` is the host clock the audio core
// uses (CACurrentMediaTime, CLOCK_UPTIME_RAW). After stop() nothing reaches the controller.
public final class RunnerEnvironment: BroadcastPlaybackEnvironment {
    private final class Token: BroadcastCancellable {
        // Read and written on the controller's queue only.
        var cancelled = false

        func cancel() {
            self.cancelled = true
        }
    }

    public let queue: DispatchQueue
    private let server: RunnerServer
    private let format: BroadcastFormat
    private let fetchQueue: DispatchQueue
    private var stopped = false
    // `stopped` for the fetch threads: a call that has not reached the server by stop() never does, since Finish frees
    // the harness after the teardown. One already inside has read what it needs (BroadcastRunnerHarnessFetch reads
    // the server handle before it blocks).
    private let fetchLock = NSLock()
    private var fetchesStopped = false
    // Each loaded part's bytes, until it is discarded.
    public private(set) var parts: [BroadcastPartRequest: Data] = [:]

    public var onDeliver: ((BroadcastSegment, [BroadcastPartRequest: Data]) -> Void)?
    public var onPlay: ((Int64, Double, Int) -> Void)?
    public var onSetUnifiedPosition: ((Int64) -> Void)?
    public var onDiscard: (([BroadcastPartRequest]) -> Void)?
    public var onRequestRejoin: (() -> Void)?

    // `fetchQueue` runs the server's blocking calls (concurrent).
    public init(queue: DispatchQueue, server: RunnerServer, format: BroadcastFormat, fetchQueue: DispatchQueue = DispatchQueue(label: "broadcast-runner.fetch", attributes: .concurrent)) {
        self.queue = queue
        self.server = server
        self.format = format
        self.fetchQueue = fetchQueue
    }

    // On the controller's queue.
    public func stop() {
        self.stopped = true
        self.parts.removeAll()
        self.fetchLock.lock()
        self.fetchesStopped = true
        self.fetchLock.unlock()
    }

    // On the controller's queue: a loaded part's bytes, removed (the listener platform hands them to the session).
    public func takePart(_ request: BroadcastPartRequest) -> Data? {
        return self.parts.removeValue(forKey: request)
    }

    // On a fetch thread: whether a server call may still start.
    private var mayFetch: Bool {
        self.fetchLock.lock()
        defer {
            self.fetchLock.unlock()
        }
        return !self.fetchesStopped
    }

    public var now: Double {
        return CACurrentMediaTime()
    }

    public func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
        let token = Token()
        self.queue.asyncAfter(deadline: .now() + max(0.0, delay)) { [weak self] in
            guard let self, !self.stopped, !token.cancelled else {
                return
            }
            action()
        }
        return token
    }

    public func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
        let token = Token()
        let server = self.server
        let unified = self.format == .unified
        RunnerTrace.log("edge?")
        self.fetchQueue.async { [weak self] in
            guard self?.mayFetch == true else {
                return
            }
            let edge = server.edgeMs(unified: unified)
            self?.queue.async {
                guard let self, !self.stopped, !token.cancelled else {
                    return
                }
                RunnerTrace.log("edge \(edge)")
                completion(.edge(reportedMs: edge))
            }
        }
        return token
    }

    public func loadPart(_ request: BroadcastPartRequest, progress: @escaping (Int64) -> Void, completion: @escaping (BroadcastPartOutcome) -> Void) -> BroadcastCancellable {
        let token = Token()
        let server = self.server
        let unified = self.format == .unified
        let issuedAt = self.now
        RunnerTrace.log("load \(request.timestampMs) \(request.kind)")
        self.fetchQueue.async { [weak self] in
            guard self?.mayFetch == true else {
                return
            }
            let result = server.fetch(request, unified: unified)
            self?.queue.async {
                guard let self, !self.stopped, !token.cancelled else {
                    return
                }
                RunnerTrace.log("answer \(request.timestampMs) \(request.kind) status=\(result.status) bytes=\(result.data?.count ?? 0) took=\(Int(((self.now - issuedAt) * 1000.0).rounded()))ms")
                if result.status == 0, let data = result.data {
                    self.parts[request] = data
                }
                completion(RunnerEnvironment.outcome(for: result, request: request))
            }
        }
        return token
    }

    public func deliver(_ segment: BroadcastSegment) {
        var data: [BroadcastPartRequest: Data] = [:]
        data[segment.primary] = self.parts[segment.primary]
        for request in segment.video.values {
            data[request] = self.parts[request]
        }
        self.onDeliver?(segment, data)
    }

    public func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
        self.onPlay?(segmentTimestampMs, hostTime, offsetMs)
    }

    public func setUnifiedPosition(_ positionMs: Int64) {
        RunnerTrace.log("position \(positionMs)")
        self.onSetUnifiedPosition?(positionMs)
    }

    public func discard(_ requests: [BroadcastPartRequest]) {
        RunnerTrace.log("discard \(requests.map(\.timestampMs))")
        for request in requests {
            self.parts.removeValue(forKey: request)
        }
        self.onDiscard?(requests)
    }

    public func requestRejoin() {
        self.onRequestRejoin?()
    }

    // GoSfu_BroadcastFetch's answer as the controller's outcome; the response time in seconds.
    public static func outcome(for result: RunnerFetchResult, request: BroadcastPartRequest) -> BroadcastPartOutcome {
        let responseTimestamp = Double(result.responseMs) / 1000.0
        switch result.status {
        case 0:
            let data = result.data ?? Data()
            return .data(bytes: Int64(data.count), responseTimestamp: responseTimestamp, info: RunnerEnvironment.info(for: request, data: data))
        case 1:
            return .notReady
        case 3:
            return .rejoinNeeded
        default:
            return .resyncNeeded(responseTimestamp: responseTimestamp)
        }
    }

    // What the controller reads from a loaded part: an audio part's video channel map and length.
    public static func info(for request: BroadcastPartRequest, data: Data) -> BroadcastPartInfo {
        guard case .audio = request.kind, !data.isEmpty else {
            return BroadcastPartInfo()
        }
        var info = BroadcastListenerAudioInfo()
        let parsed = data.withUnsafeBytes { raw -> Bool in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                return false
            }
            return BroadcastListenerAudioReadInfo(base, raw.count, &info)
        }
        guard parsed else {
            return BroadcastPartInfo()
        }
        var channels: [String: Int32] = [:]
        withUnsafeBytes(of: &info.endpoints) { raw in
            let endpoints = raw.bindMemory(to: BroadcastListenerAudioEndpoint.self)
            for index in 0 ..< min(info.endpointCount, endpoints.count) {
                var endpoint = endpoints[index]
                let name = withUnsafeBytes(of: &endpoint.endpointId) { bytes -> String in
                    return String(cString: bytes.bindMemory(to: CChar.self).baseAddress!)
                }
                channels[name] = endpoint.channelId
            }
        }
        return BroadcastPartInfo(videoChannels: channels, audioDurationMs: Int(info.durationMs))
    }
}
