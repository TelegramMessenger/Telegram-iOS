#if os(macOS)
import Foundation
import Darwin
import SwiftSignalKit
import TgVoipWebrtc
import BroadcastPlayback

public final class GroupCallBroadcastVideoOutput {
    private final class Endpoint {
        let id: String
        let queue: DispatchQueue
        let decoder: BroadcastVideoDecoderRef
        let frames: ValuePipe<BroadcastVideoFrame>
        var parts: [Int64: BroadcastVideoPartRef] = [:]
        var replacements: [Int64: BroadcastVideoPartRef] = [:]
        var playhead: BroadcastPlayhead
        var shown: (timestampMs: Int64, index: Int32)?
        var timer: DispatchSourceTimer?
        var lastDeliveredMs: Int64 = Int64.min

        init(id: String, playhead: BroadcastPlayhead, frames: ValuePipe<BroadcastVideoFrame>) {
            self.id = id
            self.playhead = playhead
            self.frames = frames
            self.queue = DispatchQueue(label: "GroupCallBroadcastVideo.\(id)")
            self.decoder = BroadcastVideoDecoderCreate(true)
        }
    }

    private var endpoints: [String: Endpoint] = [:]
    private var playhead = BroadcastPlayhead()
    private let pipes = Atomic<[String: ValuePipe<BroadcastVideoFrame>]>(value: [:])

    public init() {
    }

    private static var now: Double {
        Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW) / 1000) / 1_000_000
    }

    var endpointIds: [String] {
        return self.endpoints.keys.sorted()
    }

    public func video(endpointId: String) -> Signal<OngoingGroupCallContext.VideoFrameData, NoError> {
        return self.pipe(endpointId).signal()
        |> mapToSignal { frame in
            guard let data = Self.frameData(frame) else { return .complete() }
            return .single(data)
        }
    }

    func subscribeNativeFrames(endpointId: String, render: @escaping (BroadcastVideoFrame) -> Void) -> Disposable {
        return self.pipe(endpointId).signal().start(next: render)
    }

    public func deliver(_ segment: BroadcastSegment, data: [BroadcastPartRequest: Data]) {
        for (endpointId, request) in segment.video {
            guard let bytes = data[request] else {
                continue
            }
            let endpoint = self.endpoint(endpointId)
            let timestampMs = segment.timestampMs
            endpoint.lastDeliveredMs = max(endpoint.lastDeliveredMs, timestampMs)
            endpoint.queue.async {
                let part = bytes.withUnsafeBytes { raw -> BroadcastVideoPartRef? in
                    guard let base = raw.bindMemory(to: UInt8.self).baseAddress else {
                        return nil
                    }
                    return BroadcastVideoPartOpen(endpoint.decoder, base, raw.count)
                }
                guard let part else {
                    return
                }
                if endpoint.parts[timestampMs] == nil {
                    endpoint.parts[timestampMs] = part
                } else if let previous = endpoint.replacements.updateValue(part, forKey: timestampMs) {
                    BroadcastVideoPartRelease(previous)
                }
            }
        }
    }

    public func play(segmentTimestampMs: Int64, hostTime: Double, offsetMs: Int) {
        let play = BroadcastPlayhead.Play(timestampMs: segmentTimestampMs, hostTime: hostTime, offsetMs: offsetMs)
        self.playhead.add(play)
        let playing = self.playhead.active(at: Self.now)
        for endpoint in self.endpoints.values {
            if let playing, endpoint.lastDeliveredMs < playing.timestampMs {
                self.retire(endpoint)
                continue
            }
            endpoint.queue.async {
                endpoint.playhead.add(play)
            }
        }
    }

    private func retire(_ endpoint: Endpoint) {
        self.endpoints.removeValue(forKey: endpoint.id)
        endpoint.queue.async {
            endpoint.timer?.cancel()
            endpoint.timer = nil
            Self.releaseParts(endpoint)
            BroadcastVideoDecoderRelease(endpoint.decoder)
        }
    }

    public func stop() {
        for endpoint in self.endpoints.values {
            endpoint.queue.sync {
                endpoint.timer?.cancel()
                endpoint.timer = nil
                Self.releaseParts(endpoint)
                endpoint.playhead = BroadcastPlayhead()
            }
            BroadcastVideoDecoderRelease(endpoint.decoder)
        }
        self.endpoints.removeAll()
        self.playhead = BroadcastPlayhead()
    }

    private func pipe(_ endpointId: String) -> ValuePipe<BroadcastVideoFrame> {
        return self.pipes.modify { pipes in
            var pipes = pipes
            if pipes[endpointId] == nil {
                pipes[endpointId] = ValuePipe()
            }
            return pipes
        }[endpointId]!
    }

    private func endpoint(_ id: String) -> Endpoint {
        if let endpoint = self.endpoints[id] {
            return endpoint
        }
        let endpoint = Endpoint(id: id, playhead: self.playhead, frames: self.pipe(id))
        self.endpoints[id] = endpoint
        let timer = DispatchSource.makeTimerSource(queue: endpoint.queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(16), leeway: .milliseconds(1))
        timer.setEventHandler { [weak endpoint] in
            guard let endpoint else {
                return
            }
            GroupCallBroadcastVideoOutput.show(endpoint)
        }
        endpoint.timer = timer
        timer.resume()
        return endpoint
    }

    private static func releaseParts(_ endpoint: Endpoint) {
        endpoint.parts.values.forEach(BroadcastVideoPartRelease)
        endpoint.replacements.values.forEach(BroadcastVideoPartRelease)
        endpoint.parts.removeAll()
        endpoint.replacements.removeAll()
    }

    private static func show(_ endpoint: Endpoint) {
        let now = Self.now
        guard let playing = endpoint.playhead.active(at: now) else {
            return
        }
        for (timestampMs, part) in endpoint.parts where timestampMs < playing.timestampMs {
            BroadcastVideoPartRelease(part)
            endpoint.parts.removeValue(forKey: timestampMs)
        }
        for (timestampMs, part) in endpoint.replacements where timestampMs < playing.timestampMs {
            BroadcastVideoPartRelease(part)
            endpoint.replacements.removeValue(forKey: timestampMs)
        }
        let position = playing.secondsIntoSegment(at: now)
        var frame = BroadcastVideoFrame()
        if let replacement = endpoint.replacements.removeValue(forKey: playing.timestampMs) {
            if BroadcastVideoPartFrameAt(replacement, position, &frame) {
                if let previous = endpoint.parts.updateValue(replacement, forKey: playing.timestampMs) {
                    BroadcastVideoPartRelease(previous)
                }
                endpoint.shown = nil
                Self.emit(frame, timestampMs: playing.timestampMs, endpoint: endpoint)
                return
            }
            BroadcastVideoPartRelease(replacement)
        }
        guard let part = endpoint.parts[playing.timestampMs], BroadcastVideoPartFrameAt(part, position, &frame) else {
            return
        }
        Self.emit(frame, timestampMs: playing.timestampMs, endpoint: endpoint)
    }

    private static func emit(_ frame: BroadcastVideoFrame, timestampMs: Int64, endpoint: Endpoint) {
        if let shown = endpoint.shown, shown.timestampMs == timestampMs, shown.index == frame.index {
            return
        }
        endpoint.shown = (timestampMs, frame.index)
        endpoint.frames.putNext(frame)
    }

    private static func frameData(_ frame: BroadcastVideoFrame) -> OngoingGroupCallContext.VideoFrameData? {
        if let pixelBuffer = frame.pixelBuffer?.takeUnretainedValue() {
            return OngoingGroupCallContext.VideoFrameData(pixelBuffer: pixelBuffer, rotation: frame.rotation)
        }
        guard let y = frame.y, let u = frame.u, let v = frame.v, frame.width > 0, frame.height > 0 else {
            return nil
        }
        let height = Int(frame.height)
        let chromaHeight = (height + 1) / 2
        return OngoingGroupCallContext.VideoFrameData(
            i420Width: Int(frame.width),
            height: height,
            y: Data(bytes: y, count: Int(frame.strideY) * height),
            strideY: Int(frame.strideY),
            u: Data(bytes: u, count: Int(frame.strideU) * chromaHeight),
            strideU: Int(frame.strideU),
            v: Data(bytes: v, count: Int(frame.strideV) * chromaHeight),
            strideV: Int(frame.strideV),
            rotation: frame.rotation
        )
    }
}
#endif
