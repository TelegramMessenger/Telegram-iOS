import Foundation
import Darwin
import QuartzCore
import DualRoundVideoModel

/// What a recording costs the phone, and where its frames are lost: counted while a part is recorded, one line in the
/// app's log at its end (release builds too: a slow phone's log says what was slow). Any thread.
final class DualRoundVideoRecordingStats {
    /// A piece of work that is timed.
    enum Stage: String, CaseIterable {
        /// A camera frame's whole stay on the capture queue (the next ones wait behind it, and are dropped if it is long)…
        case handler = "frame"
        /// …and its parts.
        case masks
        case layout
        case gestures
        case sides = "file picture"
        case append
        case thumbnail
        /// The preview: waiting for a drawable, building and encoding the picture, and the GPU's time for it.
        case drawable
        case preview
        case previewGPU = "preview GPU"
    }

    /// Moments of the screen's opening, the first of each since `opened`.
    enum Moment: String, CaseIterable {
        case backFrame = "back camera"
        case frontFrame = "front camera"
        /// The preview's first picture, mostly a stand-in, and the first one of the main camera's own.
        case previewFrame = "preview"
        case livePicture = "live"
        case writtenFrame = "file"
    }

    struct Timing: Equatable {
        private(set) var count = 0
        private(set) var total: Double = 0.0
        private(set) var worst: Double = 0.0

        mutating func add(_ seconds: Double) {
            self.count += 1
            self.total += seconds
            self.worst = max(self.worst, seconds)
        }

        /// Average and worst, in milliseconds.
        var text: String {
            return String(format: "%.1f/%.0f", self.count == 0 ? 0.0 : self.total / Double(self.count) * 1000.0, self.worst * 1000.0)
        }
    }

    /// Everything counted from `start` on.
    private struct Window {
        let start: CFTimeInterval
        let processorTime: Double
        var timings: [Stage: Timing] = [:]
        /// A frame's age as the capture queue gets to it.
        var latency = Timing()
        var delivered: [DualCameraPosition: Int] = [:]
        /// Frames the capture dropped, by the reason it gives.
        var dropped: [DualCameraPosition: [String: Int]] = [:]
        /// Refreshes the preview had something new for and was still drawing the picture before.
        var previewSkips = 0
        /// The longest time between two refreshes on the main thread.
        var worstRefresh: Double = 0.0

        init(at time: CFTimeInterval) {
            self.start = time
            self.processorTime = DualRoundVideoRecordingStats.processorTime()
        }

        func text(at now: CFTimeInterval) -> String {
            let elapsed = max(now - self.start, 0.001)
            var parts: [String] = []
            for camera in DualCameraPosition.allCases {
                let delivered = self.delivered[camera] ?? 0
                let dropped = self.dropped[camera] ?? [:]
                guard delivered > 0 || !dropped.isEmpty else {
                    continue
                }
                var text = String(format: "\(camera) %.1f fps", Double(delivered) / elapsed)
                if !dropped.isEmpty {
                    text += " dropped " + dropped.sorted(by: { $0.key < $1.key }).map { "\($0.value) \($0.key)" }.joined(separator: " ")
                }
                parts.append(text)
            }
            parts.append(String(format: "preview %.1f fps, %d late, longest refresh %.0f ms", Double(self.timings[.preview]?.count ?? 0) / elapsed, self.previewSkips, self.worstRefresh * 1000.0))
            let timings = Stage.allCases.compactMap { stage in
                self.timings[stage].map { "\(stage.rawValue) \($0.text)" }
            }
            parts.append("ms avg/max: age \(self.latency.text), " + timings.joined(separator: ", "))
            parts.append(String(format: "CPU %.0f%%", (DualRoundVideoRecordingStats.processorTime() - self.processorTime) / elapsed * 100.0))
            return parts.joined(separator: "; ")
        }
    }

    private let lock = NSLock()
    private var part: Window
    private var openTime: CFTimeInterval?
    private var moments: [Moment: Double] = [:]
    private var lastRefresh: CFTimeInterval?
    #if DEBUG
    /// `-DVMDebugScript 1`: the same once a second, on stdout.
    private var second: Window
    #endif

    init(at time: CFTimeInterval = CACurrentMediaTime()) {
        self.part = Window(at: time)
        #if DEBUG
        self.second = Window(at: time)
        #endif
    }

    /// The process's processor time so far, all threads, in seconds.
    private static func processorTime() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else {
            return 0.0
        }
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1_000_000.0
    }

    private func update(_ change: (inout Window) -> Void) {
        self.lock.lock()
        change(&self.part)
        #if DEBUG
        change(&self.second)
        #endif
        self.lock.unlock()
    }

    // MARK: Counting

    /// The cameras are asked to start: the first moments are counted from here.
    func opened(at time: CFTimeInterval = CACurrentMediaTime()) {
        self.lock.lock()
        self.openTime = time
        self.moments = [:]
        self.lock.unlock()
    }

    /// A part begins.
    func beginPart(at time: CFTimeInterval = CACurrentMediaTime()) {
        let window = Window(at: time)
        self.lock.lock()
        self.part = window
        self.lock.unlock()
    }

    func reached(_ moment: Moment, at time: CFTimeInterval = CACurrentMediaTime()) {
        self.lock.lock()
        if self.moments[moment] == nil, let openTime = self.openTime {
            self.moments[moment] = time - openTime
            #if DEBUG
            DebugLog.print(String(format: "first \(moment.rawValue) picture %.3f s after opening", time - openTime))
            #endif
        }
        self.lock.unlock()
    }

    func measure<T>(_ stage: Stage, _ work: () -> T) -> T {
        let start = CACurrentMediaTime()
        let result = work()
        self.add(stage, CACurrentMediaTime() - start)
        return result
    }

    func add(_ stage: Stage, _ seconds: Double) {
        self.update { $0.timings[stage, default: Timing()].add(seconds) }
    }

    /// A camera's frame reached the capture queue, `age` seconds after it was taken.
    func delivered(_ camera: DualCameraPosition, age: Double) {
        self.update { window in
            window.delivered[camera, default: 0] += 1
            window.latency.add(age)
        }
    }

    func dropped(_ camera: DualCameraPosition, reason: String) {
        self.update { $0.dropped[camera, default: [:]][reason, default: 0] += 1 }
    }

    func previewSkipped() {
        self.update { $0.previewSkips += 1 }
    }

    /// A refresh on the main thread.
    func refreshed(at time: CFTimeInterval) {
        self.lock.lock()
        let last = self.lastRefresh
        self.lastRefresh = time
        self.lock.unlock()
        if let last {
            self.update { $0.worstRefresh = max($0.worstRefresh, time - last) }
        }
    }

    /// The preview stands still from here on: the time until its next refresh is not a late one.
    func refreshesPaused() {
        self.lock.lock()
        self.lastRefresh = nil
        self.lock.unlock()
    }

    // MARK: Telling

    /// The part so far, and how long the opening took.
    func summary(at now: CFTimeInterval = CACurrentMediaTime()) -> String {
        self.lock.lock()
        let part = self.part
        let moments = self.moments
        self.lock.unlock()
        let opening = Moment.allCases.compactMap { moment in
            moments[moment].map { String(format: "\(moment.rawValue) %.2f", $0) }
        }
        return part.text(at: now) + "; since opening, s: " + (opening.isEmpty ? "-" : opening.joined(separator: ", "))
    }

    #if DEBUG
    /// The last second's numbers, once a second; nil in between.
    func secondSummary(at now: CFTimeInterval = CACurrentMediaTime()) -> String? {
        self.lock.lock()
        let second = self.second
        guard now - second.start >= 1.0 else {
            self.lock.unlock()
            return nil
        }
        self.second = Window(at: now)
        self.lock.unlock()
        return second.text(at: now)
    }
    #endif
}
