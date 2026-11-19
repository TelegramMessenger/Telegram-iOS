import Foundation
import QuartzCore
import BroadcastPlayback
import BroadcastMediaC
import BroadcastRunnerHarness

// The tiles' video, shown as the app will: one decoder per endpoint on its own serial queue (the decoders' thread
// rule), parts opened when their segment is delivered (again when re-delivered), and a 60 Hz timer on that queue
// showing the frame due at `now - hostTime + offset` of the play in effect (BroadcastPlayhead). Every new frame goes to the
// harness's frame sink for the endpoint.
public final class RunnerVideo {
    private final class Endpoint {
        let id: String
        let queue: DispatchQueue
        let decoder: BroadcastVideoDecoderRef
        var parts: [Int64: BroadcastVideoPartRef] = [:]
        var playhead: BroadcastPlayhead
        var shown: (timestampMs: Int64, index: Int32)?
        var timer: DispatchSourceTimer?

        init(id: String, playhead: BroadcastPlayhead) {
            self.id = id
            self.playhead = playhead
            self.queue = DispatchQueue(label: "broadcast-runner.video.\(id)")
            self.decoder = BroadcastVideoDecoderCreate(true)
        }
    }

    private let harness: BroadcastRunnerHarnessRef
    private var endpoints: [String: Endpoint] = [:]
    // Every play so far, so an endpoint that appears later starts on the one in effect.
    private var playhead = BroadcastPlayhead()

    public init(harness: BroadcastRunnerHarnessRef) {
        self.harness = harness
    }

    // On the controller's queue.
    public func deliver(_ segment: BroadcastSegment, data: [BroadcastPartRequest: Data]) {
        for (endpointId, request) in segment.video {
            guard let bytes = data[request] else {
                continue
            }
            let endpoint = self.endpoint(endpointId)
            let timestampMs = segment.timestampMs
            endpoint.queue.async {
                let part = bytes.withUnsafeBytes { raw -> BroadcastVideoPartRef? in
                    guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                        return nil
                    }
                    return BroadcastVideoPartOpen(endpoint.decoder, base, raw.count)
                }
                if let previous = endpoint.parts[timestampMs] {
                    BroadcastVideoPartRelease(previous)
                }
                endpoint.parts[timestampMs] = part
            }
        }
    }

    // On the controller's queue: the playhead enters the segment at `hostTime` (often still ahead).
    public func play(segmentTimestampMs: Int64, hostTime: Double, offsetMs: Int) {
        let play = BroadcastPlayhead.Play(timestampMs: segmentTimestampMs, hostTime: hostTime, offsetMs: offsetMs)
        self.playhead.add(play)
        let _ = self.playhead.active(at: CACurrentMediaTime())
        for endpoint in self.endpoints.values {
            endpoint.queue.async {
                endpoint.playhead.add(play)
            }
        }
    }

    // On the controller's queue; waits for each endpoint's queue.
    public func stop() {
        for endpoint in self.endpoints.values {
            endpoint.queue.sync {
                endpoint.timer?.cancel()
                endpoint.timer = nil
                for part in endpoint.parts.values {
                    BroadcastVideoPartRelease(part)
                }
                endpoint.parts.removeAll()
                endpoint.playhead = BroadcastPlayhead()
            }
            BroadcastVideoDecoderRelease(endpoint.decoder)
        }
        self.endpoints.removeAll()
    }

    private func endpoint(_ id: String) -> Endpoint {
        if let endpoint = self.endpoints[id] {
            return endpoint
        }
        let endpoint = Endpoint(id: id, playhead: self.playhead)
        self.endpoints[id] = endpoint
        let timer = DispatchSource.makeTimerSource(queue: endpoint.queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(1))
        let harness = self.harness
        timer.setEventHandler { [weak endpoint] in
            guard let endpoint else {
                return
            }
            RunnerVideo.show(endpoint, harness: harness)
        }
        endpoint.timer = timer
        timer.resume()
        return endpoint
    }

    private static func show(_ endpoint: Endpoint, harness: BroadcastRunnerHarnessRef) {
        let now = CACurrentMediaTime()
        guard let playing = endpoint.playhead.active(at: now) else {
            return
        }
        for (timestampMs, part) in endpoint.parts where timestampMs < playing.timestampMs {
            BroadcastVideoPartRelease(part)
            endpoint.parts.removeValue(forKey: timestampMs)
        }
        guard let part = endpoint.parts[playing.timestampMs] else {
            return
        }
        let seconds = playing.secondsIntoSegment(at: now)
        var frame = BroadcastVideoFrame()
        guard BroadcastVideoPartFrameAt(part, seconds, &frame) else {
            return
        }
        if let shown = endpoint.shown, shown.timestampMs == playing.timestampMs, shown.index == frame.index {
            return
        }
        endpoint.shown = (playing.timestampMs, frame.index)
        endpoint.id.withCString { name in
            BroadcastRunnerHarnessRecordFrame(harness, name, frame.pixelBuffer?.takeUnretainedValue(), frame.y, frame.strideY, frame.width, frame.height)
        }
    }
}
