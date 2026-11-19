import Foundation
import BroadcastPlayback
import BroadcastAudioCoreC
import BroadcastMediaC

// The listener session's platform in the testbench, as the app's call context provides it: the network through the
// harness (the environment's fetches and clock), the decoders and the audio core through their C APIs, video through
// `RunnerVideo`. Everything happens on `queue`, the session's thread and the core's control thread; audio decodes on
// `decodeQueue`. After `stop()` nothing reaches the server or the session.
public final class RunnerPlatform: BroadcastListenerPlatform {
    // What reached the core (tests).
    public enum CoreCall: Equatable {
        case play(Int64)
        case setActive(Bool)
        case setVolume(UInt32, Float)
        case reset
    }

    public let queue: DispatchQueue
    private let environment: RunnerEnvironment
    private let core: BroadcastAudioCoreRef?
    private let video: RunnerVideo?
    private let decodeQueue: DispatchQueue
    private let enqueue: (BroadcastListenerAudioPartRef, Int64) -> Bool
    private let rejoin: () -> Void

    public var onCoreCall: ((CoreCall) -> Void)?

    // `enqueue` defaults to the core's (`BroadcastListenerAudioPartEnqueue`); tests count it instead.
    public init(queue: DispatchQueue, server: RunnerServer, core: BroadcastAudioCoreRef?, video: RunnerVideo?, fetchQueue: DispatchQueue = DispatchQueue(label: "broadcast-runner.fetch", attributes: .concurrent), decodeQueue: DispatchQueue = DispatchQueue(label: "broadcast-runner.audio-decode"), enqueue: ((BroadcastListenerAudioPartRef, Int64) -> Bool)? = nil, requestRejoin: @escaping () -> Void) {
        self.queue = queue
        self.environment = RunnerEnvironment(queue: queue, server: server, format: .listener, fetchQueue: fetchQueue)
        self.core = core
        self.video = video
        self.decodeQueue = decodeQueue
        if let enqueue {
            self.enqueue = enqueue
        } else if let core {
            self.enqueue = { part, timestampMs in
                return BroadcastListenerAudioPartEnqueue(part, core, timestampMs)
            }
        } else {
            self.enqueue = { _, _ in false }
        }
        self.rejoin = requestRejoin
    }

    // On `queue`: no fetch starts afterwards and no answer or scheduled action reaches the session.
    public func stop() {
        self.environment.stop()
    }

    public var now: Double {
        return self.environment.now
    }

    public func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
        return self.environment.schedule(after: delay, action)
    }

    public func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
        return self.environment.requestLiveEdge(completion: completion)
    }

    public func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Data?) -> Void) -> BroadcastCancellable {
        let environment = self.environment
        return environment.loadPart(request, progress: { _ in }, completion: { outcome in
            completion(outcome, environment.takePart(request))
        })
    }

    public func handOverAudio(segmentTimestampMs: Int64, data: Data, gate: BroadcastAudioHandover.Gate) {
        let queue = self.queue
        let enqueue = self.enqueue
        self.decodeQueue.async {
            let part = data.withUnsafeBytes { raw -> BroadcastListenerAudioPartRef? in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                    return nil
                }
                return BroadcastListenerAudioDecode(base, raw.count)
            }
            guard let part else {
                return
            }
            queue.async {
                if !gate.isClosed {
                    let enqueued = enqueue(part, segmentTimestampMs)
                    RunnerTrace.log("enqueue \(segmentTimestampMs) ok=\(enqueued)")
                }
                BroadcastListenerAudioPartRelease(part)
            }
        }
    }

    public func playAudio(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
        RunnerTrace.log("play \(segmentTimestampMs) offset=\(offsetMs) ahead=\(Int(((hostTime - self.now) * 1000.0).rounded()))ms")
        self.onCoreCall?(.play(segmentTimestampMs))
        if let core = self.core {
            let _ = BroadcastAudioCorePlay(core, segmentTimestampMs, hostTime, Int32(offsetMs))
        }
    }

    public func setAudioActive(_ isActive: Bool) {
        self.onCoreCall?(.setActive(isActive))
        if let core = self.core {
            BroadcastAudioCoreSetActive(core, isActive)
        }
    }

    public func setAudioVolume(ssrc: UInt32, volume: Float) {
        self.onCoreCall?(.setVolume(ssrc, volume))
        if let core = self.core {
            BroadcastAudioCoreSetVolume(core, ssrc, volume)
        }
    }

    public func resetAudio() {
        self.onCoreCall?(.reset)
        if let core = self.core {
            BroadcastAudioCoreReset(core)
        }
    }

    public func takeAudioLevels() -> [BroadcastAudioLevelSample] {
        guard let core = self.core else {
            return []
        }
        var levels = [BroadcastAudioLevel](repeating: BroadcastAudioLevel(), count: 64)
        let count = BroadcastAudioCoreTakeLevels(core, &levels, levels.count)
        return levels.prefix(count).map { BroadcastAudioLevelSample(ssrc: $0.ssrc, level: $0.level, voice: $0.voice) }
    }

    public func deliverVideo(_ segment: BroadcastSegment, data: [BroadcastPartRequest: Data]) {
        RunnerTrace.log("deliver \(segment.timestampMs) audio=\(data[segment.primary]?.count ?? -1)")
        self.video?.deliver(segment, data: data)
    }

    public func playVideo(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
        self.video?.play(segmentTimestampMs: segmentTimestampMs, hostTime: hostTime, offsetMs: offsetMs)
    }

    public func stopVideo() {
        self.video?.stop()
    }

    public func requestRejoin() {
        self.rejoin()
    }
}
