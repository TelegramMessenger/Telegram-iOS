import Foundation
@testable import BroadcastPlayback

// A manual clock and a record of every call, for the controller's unit tests: loads and edge requests stay open until
// the test answers them.
final class ScriptedEnvironment: BroadcastPlaybackEnvironment {
    final class Token: BroadcastCancellable {
        var onCancel: (() -> Void)?

        func cancel() {
            let onCancel = self.onCancel
            self.onCancel = nil
            onCancel?()
        }
    }

    final class Load {
        let request: BroadcastPartRequest
        let time: Double
        let progress: (Int64) -> Void
        let completion: (BroadcastPartOutcome) -> Void
        var cancelled = false
        var completed = false

        init(request: BroadcastPartRequest, time: Double, progress: @escaping (Int64) -> Void, completion: @escaping (BroadcastPartOutcome) -> Void) {
            self.request = request
            self.time = time
            self.progress = progress
            self.completion = completion
        }
    }

    struct Play: Equatable {
        let hostTime: Double
        let timestampMs: Int64
        let offsetMs: Int
    }

    private struct Scheduled {
        let id: Int
        let time: Double
        let action: () -> Void
    }

    private(set) var now: Double = 0.0
    private var scheduled: [Scheduled] = []
    private var nextId = 0
    private var edgeCompletions: [(BroadcastEdgeOutcome) -> Void] = []

    // Answers a load inside `loadPart`, before it returns, when it gives an outcome.
    var synchronousOutcome: ((BroadcastPartRequest) -> BroadcastPartOutcome?)?

    private(set) var loads: [Load] = []
    private(set) var edgeRequests = 0
    private(set) var plays: [Play] = []
    private(set) var deliveries: [BroadcastSegment] = []
    private(set) var discards: [BroadcastPartRequest] = []
    private(set) var rejoinRequests = 0
    private(set) var unifiedPositions: [Int64] = []

    // Loads neither answered nor cancelled.
    var pendingRequests: [BroadcastPartRequest] {
        return self.loads.filter({ !$0.cancelled && !$0.completed }).map(\.request)
    }

    func advance(by duration: Double) {
        let end = self.now + duration
        while true {
            var best: Int?
            for (index, event) in self.scheduled.enumerated() {
                if let current = best {
                    let other = self.scheduled[current]
                    if event.time < other.time || (event.time == other.time && event.id < other.id) {
                        best = index
                    }
                } else {
                    best = index
                }
            }
            guard let index = best, self.scheduled[index].time <= end + 1e-12 else {
                break
            }
            let event = self.scheduled.remove(at: index)
            self.now = max(self.now, event.time)
            event.action()
        }
        self.now = end
    }

    func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
        let id = self.nextId
        self.nextId += 1
        self.scheduled.append(Scheduled(id: id, time: self.now + max(0.0, delay), action: action))
        let token = Token()
        token.onCancel = { [weak self] in
            self?.scheduled.removeAll(where: { $0.id == id })
        }
        return token
    }

    func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
        self.edgeRequests += 1
        self.edgeCompletions.append(completion)
        return Token()
    }

    // Answers the oldest open edge request.
    func answerEdge(_ reportedMs: Int64) {
        guard !self.edgeCompletions.isEmpty else {
            return
        }
        let completion = self.edgeCompletions.removeFirst()
        completion(.edge(reportedMs: reportedMs))
    }

    func failEdge() {
        guard !self.edgeCompletions.isEmpty else {
            return
        }
        let completion = self.edgeCompletions.removeFirst()
        completion(.failed)
    }

    func loadPart(_ request: BroadcastPartRequest, progress: @escaping (Int64) -> Void, completion: @escaping (BroadcastPartOutcome) -> Void) -> BroadcastCancellable {
        let load = Load(request: request, time: self.now, progress: progress, completion: completion)
        self.loads.append(load)
        let token = Token()
        token.onCancel = { [weak load] in
            load?.cancelled = true
        }
        if let outcome = self.synchronousOutcome?(request) {
            load.completed = true
            completion(outcome)
        }
        return token
    }

    // Answers the newest open load of `request`.
    func complete(_ request: BroadcastPartRequest, _ outcome: BroadcastPartOutcome, file: StaticString = #filePath, line: UInt = #line) {
        guard let load = self.loads.last(where: { $0.request == request && !$0.cancelled && !$0.completed }) else {
            preconditionFailure("no open load of \(request) (\(file):\(line))")
        }
        load.completed = true
        load.completion(outcome)
    }

    func progress(_ request: BroadcastPartRequest, bytes: Int64) {
        guard let load = self.loads.last(where: { $0.request == request && !$0.cancelled && !$0.completed }) else {
            return
        }
        load.progress(bytes)
    }

    func data(videoChannels: [String: Int32] = [:], audioDurationMs: Int? = 1000, bytes: Int64 = 12_300, responseTimestamp: Double = 0.0) -> BroadcastPartOutcome {
        return .data(bytes: bytes, responseTimestamp: responseTimestamp, info: BroadcastPartInfo(videoChannels: videoChannels, audioDurationMs: audioDurationMs))
    }

    func videoData(bytes: Int64 = 60_000) -> BroadcastPartOutcome {
        return .data(bytes: bytes, responseTimestamp: 0.0, info: BroadcastPartInfo())
    }

    func deliver(_ segment: BroadcastSegment) {
        self.deliveries.append(segment)
    }

    func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
        self.plays.append(Play(hostTime: hostTime, timestampMs: segmentTimestampMs, offsetMs: offsetMs))
    }

    func setUnifiedPosition(_ positionMs: Int64) {
        self.unifiedPositions.append(positionMs)
    }

    func discard(_ requests: [BroadcastPartRequest]) {
        self.discards.append(contentsOf: requests)
    }

    func requestRejoin() {
        self.rejoinRequests += 1
    }
}
