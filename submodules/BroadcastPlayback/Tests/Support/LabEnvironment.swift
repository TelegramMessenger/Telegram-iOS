import Foundation
@testable import BroadcastPlayback

// The lab's world: a discrete-event clock, the simulated server behind one listener's link, and a record of what the
// controller (or the old engine's model) did. Server time is `startServerMs` plus the clock, as the testbench's
// server runs on the wall clock.
final class LabEnvironment: BroadcastPlaybackEnvironment {
    final class Token: BroadcastCancellable {
        var onCancel: (() -> Void)?

        func cancel() {
            let onCancel = self.onCancel
            self.onCancel = nil
            onCancel?()
        }
    }

    private struct Scheduled {
        let id: Int
        let time: Double
        let action: () -> Void
    }

    let server: SimulatedBroadcastServer
    let link: PartLink
    let format: BroadcastFormat
    let startServerMs: Int64

    private(set) var now: Double = 0.0
    private var scheduled: [Scheduled] = []
    private var nextId = 0

    // Ranged loads: progress at every `progressChunk` bytes of a data response, linear over its transfer.
    var progressChunk: Int64?
    var onRejoinRequested: (() -> Void)?
    var onUnifiedPosition: ((Int64) -> Void)?
    var onDeliver: ((BroadcastSegment) -> Void)?
    var onDiscard: (([BroadcastPartRequest]) -> Void)?

    private(set) var deliveries: [(time: Double, segment: BroadcastSegment)] = []
    private(set) var plays: [(time: Double, timestampMs: Int64, offsetMs: Int)] = []
    private(set) var discards: [BroadcastPartRequest] = []
    private(set) var loadRequests: [(time: Double, request: BroadcastPartRequest)] = []
    private(set) var unifiedPositions: [(time: Double, positionMs: Int64)] = []
    private(set) var rejoinRequests: [Double] = []
    // Every answer: when it was asked and answered, and whether it carried data.
    private(set) var answers: [(sentAt: Double, answeredAt: Double, request: BroadcastPartRequest, isData: Bool)] = []
    // The link busy time each data answer is charged, by `HLSBandwidthStore`'s rule (from the later of the busy period's
    // start and the previous answer), kept here so the lab sees what the device's store charged whatever the
    // implementation: other answers and cancels end their load uncharged.
    private(set) var charges: [(answeredAt: Double, request: BroadcastPartRequest, seconds: Double)] = []
    private var activeLoads = Set<Int>()
    private var nextLoadId = 0
    private var busyStart: Double?
    private var lastEnd: Double?

    init(server: SimulatedBroadcastServer, link: PartLink, format: BroadcastFormat, startServerMs: Int64) {
        self.server = server
        self.link = link
        self.format = format
        self.startServerMs = startServerMs
    }

    var serverNowMs: Int64 {
        return self.startServerMs + Int64((self.now * 1000.0 + 1e-6).rounded(.down))
    }

    // Runs every event due within `duration`, in time order (first in, first out at equal times).
    func advance(by duration: Double) {
        let end = self.now + duration
        while true {
            guard let index = self.nextIndex(), self.scheduled[index].time <= end + 1e-12 else {
                break
            }
            let event = self.scheduled.remove(at: index)
            self.now = max(self.now, event.time)
            event.action()
        }
        self.now = end
    }

    private func nextIndex() -> Int? {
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
        return best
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

    // Answered at once, as the CLI's time sources are.
    func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
        let reported: Int64
        switch self.format {
        case .listener:
            reported = self.serverNowMs
        case .unified:
            reported = self.server.lastPartMs(serverNowMs: self.serverNowMs)
        }
        return self.schedule(after: 0.0, {
            completion(.edge(reportedMs: reported))
        })
    }

    // Decided by the server now; delivered when the link has carried the response. A cancelled load never completes,
    // but its response still occupies the link (a cancelled fetch stays blocked in `GoSfu_BroadcastFetch`).
    func loadPart(_ request: BroadcastPartRequest, progress: @escaping (Int64) -> Void, completion: @escaping (BroadcastPartOutcome) -> Void) -> BroadcastCancellable {
        self.loadRequests.append((self.now, request))
        let sentAt = self.now
        let loadId = self.beginCharge()
        let (outcome, bytes) = self.server.answer(request, serverNowMs: self.serverNowMs)
        let transfer = self.link.transfer(bytes: bytes, sentAt: sentAt)
        var isCancelled = false
        if let chunk = self.progressChunk, chunk > 0, case .data = outcome {
            var received = chunk
            while received < Int64(bytes) {
                let fraction = Double(received) / Double(bytes)
                let at = transfer.begin + (transfer.finish - transfer.begin) * fraction
                let value = received
                let _ = self.schedule(after: at - self.now, {
                    if !isCancelled {
                        progress(value)
                    }
                })
                received += chunk
            }
        }
        let _ = self.schedule(after: transfer.finish - self.now, { [weak self] in
            if !isCancelled {
                if let self {
                    var isData = false
                    if case .data = outcome {
                        isData = true
                    }
                    self.answers.append((sentAt, self.now, request, isData))
                    let seconds = self.endCharge(loadId, isCharged: isData)
                    if isData {
                        self.charges.append((self.now, request, seconds))
                    }
                }
                completion(outcome)
            }
        })
        let token = Token()
        token.onCancel = { [weak self] in
            isCancelled = true
            let _ = self?.endCharge(loadId, isCharged: false)
        }
        return token
    }

    private func beginCharge() -> Int {
        let id = self.nextLoadId
        self.nextLoadId += 1
        if self.activeLoads.isEmpty {
            self.busyStart = self.now
            self.lastEnd = nil
        }
        self.activeLoads.insert(id)
        return id
    }

    private func endCharge(_ id: Int, isCharged: Bool) -> Double {
        guard self.activeLoads.contains(id) else {
            return 0.0
        }
        let busyStart = self.busyStart ?? self.now
        let seconds = max(0.0, self.now - max(busyStart, self.lastEnd ?? busyStart))
        self.activeLoads.remove(id)
        if self.activeLoads.isEmpty {
            self.busyStart = nil
            self.lastEnd = nil
        } else if isCharged {
            self.lastEnd = self.now
        }
        return seconds
    }

    func deliver(_ segment: BroadcastSegment) {
        self.deliveries.append((self.now, segment))
        self.onDeliver?(segment)
    }

    func play(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
        self.plays.append((hostTime, segmentTimestampMs, offsetMs))
    }

    func setUnifiedPosition(_ positionMs: Int64) {
        self.unifiedPositions.append((self.now, positionMs))
        self.onUnifiedPosition?(positionMs)
    }

    func discard(_ requests: [BroadcastPartRequest]) {
        self.discards.append(contentsOf: requests)
        self.onDiscard?(requests)
    }

    func requestRejoin() {
        self.rejoinRequests.append(self.now)
        self.onRejoinRequested?()
    }
}
