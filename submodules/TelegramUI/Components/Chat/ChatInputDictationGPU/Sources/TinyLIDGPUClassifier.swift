import Foundation
import Metal
import ChatInputDictationEngine

/// tinylid's classification on the GPU for one tinylid file (`TinyLIDGPUGraph`), as tinylid's host classifier
/// (`TinyLIDModel.predict(_:exact:host:accept:)`): every call it can't serve (not built yet, the build failed, the app
/// not in front, a GPU error, a value that isn't finite) answers false and tinylid classifies the same log-mel on the
/// CPU, so a verdict never depends on the GPU being there. Calls run one at a time; the scratch lives only during a call
/// (`scratchBytes` is 0 between calls). The same rules as `TinyASRGPUEncoder`, whose `isAppInFront` it reads.
public final class TinyLIDGPUClassifier: TinyLIDHostClassifier {
    /// Makes a classifier for the tinylid file at `fileURL` and starts building it on a background queue at once; nil
    /// when the device can't run it (`TinyASRGPUSupport.isSupported`) or there is no shader library at `libraryURL`.
    /// `buildDelay`: tests only.
    public static func make(fileURL: URL, libraryURL: URL, device: MTLDevice? = MTLCreateSystemDefaultDevice(), buildDelay: TimeInterval = 0, log: @escaping (String) -> Void) -> TinyLIDGPUClassifier? {
        guard let device, TinyASRGPUSupport.isSupported(device: device), FileManager.default.fileExists(atPath: libraryURL.path) else {
            return nil
        }
        let classifier = TinyLIDGPUClassifier(log: log)
        let started = CFAbsoluteTimeGetCurrent()
        DispatchQueue.global(qos: .userInitiated).async { [weak classifier] in
            if buildDelay > 0 {
                Thread.sleep(forTimeInterval: buildDelay)
            }
            let result: Result<TinyLIDGPUGraph, Error>
            do {
                let pipelines = try GPUPipelines.shared(device: device, libraryURL: libraryURL)
                let file = try Data(contentsOf: fileURL, options: .alwaysMapped)
                result = .success(try TinyLIDGPUGraph(device: device, library: pipelines.library, pipelines: pipelines, file: file))
            } catch {
                result = .failure(error)
            }
            classifier?.finishBuild(result, seconds: CFAbsoluteTimeGetCurrent() - started)
        }
        return classifier
    }

    private let log: (String) -> Void

    private enum Build {
        case building
        case ready(TinyLIDGPUGraph)
        case failed
    }
    private let buildCondition = NSCondition()
    private var build: Build = .building

    /// One call at a time.
    private let callLock = NSLock()
    /// The wait bound, the refusal and the counts (held only briefly).
    private let stateLock = NSLock()
    private var maxWait: TimeInterval = 1.0
    private var lastRefusal = ""
    private var calls = 0

    private init(log: @escaping (String) -> Void) {
        self.log = log
    }

    /// How long a call waits for a build still running before tinylid's CPU takes it. Default 1 s.
    public var waitBound: TimeInterval {
        get {
            self.stateLock.lock()
            defer { self.stateLock.unlock() }
            return self.maxWait
        }
        set {
            self.stateLock.lock()
            self.maxWait = newValue
            self.stateLock.unlock()
        }
    }

    /// Why the last call answered false: "not in front", "building", "build failed", or the graph's ("non-finite", "a
    /// GPU error", "frames out of range", "no scratch"), or "\(melBins) mel bins" / "\(count) classes" for a model it
    /// wasn't built for.
    public var refusal: String {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        return self.lastRefusal
    }

    /// Calls the GPU answered.
    public var gpuCalls: Int {
        self.stateLock.lock()
        defer { self.stateLock.unlock() }
        return self.calls
    }

    /// The scratch of the call running now: 0 between calls.
    public var scratchBytes: Int {
        return self.readyGraphNow()?.scratchBytes ?? 0
    }

    /// The scratch the last call made.
    public var lastCallScratchBytes: Int {
        return self.readyGraphNow()?.lastCallScratchBytes ?? 0
    }

    private func finishBuild(_ result: Result<TinyLIDGPUGraph, Error>, seconds: Double) {
        self.buildCondition.lock()
        switch result {
        case let .success(graph):
            self.build = .ready(graph)
            self.log(String(format: "tinylid gpu built in %.0f ms: %.1f MB at rest", seconds * 1000, Double(graph.restingBytes) / 1048576))
        case let .failure(error):
            self.build = .failed
            self.log("tinylid gpu: build failed, every call on the CPU: \(error)")
        }
        self.buildCondition.broadcast()
        self.buildCondition.unlock()
    }

    private func readyGraphNow() -> TinyLIDGPUGraph? {
        self.buildCondition.lock()
        defer { self.buildCondition.unlock() }
        if case let .ready(graph) = self.build {
            return graph
        }
        return nil
    }

    /// The graph once built, waited for up to `waitBound` while the build runs; or why not.
    private func readyGraph() -> Result<TinyLIDGPUGraph, RefusalReason> {
        let wait = self.waitBound
        self.buildCondition.lock()
        defer { self.buildCondition.unlock() }
        if case .building = self.build, wait > 0 {
            let deadline = Date(timeIntervalSinceNow: wait)
            while case .building = self.build, self.buildCondition.wait(until: deadline) {
            }
        }
        switch self.build {
        case let .ready(graph):
            return .success(graph)
        case .building:
            return .failure(RefusalReason("building"))
        case .failed:
            return .failure(RefusalReason("build failed"))
        }
    }

    private struct RefusalReason: Error {
        let text: String
        init(_ text: String) {
            self.text = text
        }
    }

    private func refuse(_ reason: String) -> Bool {
        self.stateLock.lock()
        self.lastRefusal = reason
        self.stateLock.unlock()
        return false
    }

    public func classify(mel: UnsafePointer<Float>, frames: Int, melBins: Int, valid: Int, probabilities: UnsafeMutablePointer<Float>, count: Int) -> Bool {
        // iOS refuses a background app's GPU work: checked before waiting for the lock and again once it is held
        guard TinyASRGPUEncoder.isAppInFront else {
            return self.refuse("not in front")
        }
        self.callLock.lock()
        defer { self.callLock.unlock() }
        guard TinyASRGPUEncoder.isAppInFront else {
            return self.refuse("not in front")
        }
        let graph: TinyLIDGPUGraph
        switch self.readyGraph() {
        case let .success(ready):
            graph = ready
        case let .failure(reason):
            return self.refuse(reason.text)
        }
        guard melBins == graph.tensors.melBins else {
            return self.refuse("\(melBins) mel bins")
        }
        guard count == graph.tensors.classes else {
            return self.refuse("\(count) classes")
        }
        guard graph.classify(mel: mel, frames: frames, valid: valid, probabilities: probabilities) else {
            self.log("tinylid gpu: \(graph.lastFailure), this call on the CPU")
            return self.refuse(graph.lastFailure)
        }
        self.stateLock.lock()
        self.calls += 1
        self.stateLock.unlock()
        return true
    }
}
