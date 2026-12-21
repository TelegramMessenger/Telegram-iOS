import Foundation
import Metal
import ChatInputDictationEngine

/// tinyasr's full-context encoder on the GPU, for one pack's whole-file passes (`TinyASRFile(…encoder:)`): every call
/// it can't run (not built yet, the app not in front, out of range, a GPU error) answers 0 and tinyasr encodes on the
/// CPU, so a file's words never depend on the GPU being there. Calls run one at a time. The scratch is made at a
/// pass's first call, for the longest call any running pass may make, and let go when the last pass ends.
public final class TinyASRGPUEncoder: TinyASRHostEncoder {
    /// What the encoder has done since it was made.
    public struct Counters: Equatable {
        /// Calls the GPU answered.
        public let calls: Int
        /// Calls left to tinyasr's own encoder.
        public let fallbacks: Int
        /// Command buffers committed to the GPU.
        public let commandBuffers: Int
    }

    private static let frontLock = NSLock()
    private static var appInFront = true
    /// The encoders alive, for letting their scratch go when the app leaves the front.
    private static let liveEncoders = NSHashTable<TinyASRGPUEncoder>.weakObjects()

    /// Whether the app is in front (the app sets it; false: every call answers 0 without touching the GPU, which iOS
    /// doesn't allow an app in the background, and every encoder lets its scratch go at once: a pass may go on on the
    /// CPU for a while, and a suspended app would keep it until the pass ends).
    public static var isAppInFront: Bool {
        get {
            TinyASRGPUEncoder.frontLock.lock()
            defer {
                TinyASRGPUEncoder.frontLock.unlock()
            }
            return TinyASRGPUEncoder.appInFront
        }
        set {
            TinyASRGPUEncoder.frontLock.lock()
            TinyASRGPUEncoder.appInFront = newValue
            let encoders = newValue ? [] : TinyASRGPUEncoder.liveEncoders.allObjects
            TinyASRGPUEncoder.frontLock.unlock()
            for encoder in encoders {
                encoder.releaseScratch()
            }
        }
    }

    /// Makes an encoder for the pack at `packURL` and starts building it on a background queue at once; nil when the
    /// device can't run it (`TinyASRGPUSupport.isSupported`) or there is no shader library at `libraryURL`.
    /// `buildDelay`: tests only.
    public static func make(packURL: URL, libraryURL: URL, device: MTLDevice? = MTLCreateSystemDefaultDevice(), buildDelay: TimeInterval = 0, log: @escaping (String) -> Void) -> TinyASRGPUEncoder? {
        guard let device, TinyASRGPUSupport.isSupported(device: device), FileManager.default.fileExists(atPath: libraryURL.path) else {
            return nil
        }
        let encoder = TinyASRGPUEncoder(log: log)
        TinyASRGPUEncoder.frontLock.lock()
        TinyASRGPUEncoder.liveEncoders.add(encoder)
        TinyASRGPUEncoder.frontLock.unlock()
        let started = CFAbsoluteTimeGetCurrent()
        DispatchQueue.global(qos: .userInitiated).async { [weak encoder] in
            if buildDelay > 0 {
                Thread.sleep(forTimeInterval: buildDelay)
            }
            let result: Result<GPUEncoderGraph, Error>
            do {
                let pipelines = try GPUPipelines.shared(device: device, libraryURL: libraryURL)
                let tensors = try TZFTensors(url: packURL)
                result = .success(try GPUEncoderGraph(tensors: tensors, device: device, library: pipelines.library, pipelines: pipelines, maxFrames: TinyASRFile.maxEncoderFrames(sampleCount: Int.max)))
            } catch {
                result = .failure(error)
            }
            encoder?.finishBuild(result, seconds: CFAbsoluteTimeGetCurrent() - started)
        }
        return encoder
    }

    private let log: (String) -> Void

    /// LATENCY PROBE (temporary): a line per call with its stages, under TINYASR_GPU_TIMES.
    static let logsCallTimes = ProcessInfo.processInfo.environment["TINYASR_GPU_TIMES"] != nil

    /// Whether a busy period's scratch holds the Linear weights expanded to fp16 (filled at its first call), instead of
    /// expanding each into the stage before its product, every call.
    public var expandsWeights: Bool {
        get {
            self.passLock.lock()
            defer {
                self.passLock.unlock()
            }
            return self.expands
        }
        set {
            self.passLock.lock()
            self.expands = newValue
            self.passLock.unlock()
        }
    }
    /// Off by default (the user, 2026-12-04): ~105 MB more while a pass runs for 25–34 ms of a 90 s message's whole text
    /// on the MacBook Neo.
    private var expands = false

    private enum Build {
        case building
        case ready(GPUEncoderGraph)
        case failed
    }
    /// The build's state; waited on by a busy period's first call.
    private let buildCondition = NSCondition()
    private var build: Build = .building
    private var buildSeconds: Double?

    /// One call at a time.
    private let callLock = NSLock()

    /// Passes, scratch and counts (held only briefly: a pass's start and end never wait behind a GPU call).
    private let passLock = NSLock()
    private var activePasses = 0
    private var passFrames = 0
    private var scratch: GPUScratch?
    private var waited = false
    private var maxWait: TimeInterval = 1.0
    private var periodCalls = 0
    private var periodFallbacks = 0
    private var periodSeconds = 0.0
    private var periodScratchBytes = 0
    private var totalCalls = 0
    private var totalFallbacks = 0
    private var totalCommandBuffers = 0

    private init(log: @escaping (String) -> Void) {
        self.log = log
    }

    /// How long the first call of a busy period (passes running with no gap) waits for the build; later calls don't
    /// wait. Default 1 s.
    public var waitBound: TimeInterval {
        get {
            self.passLock.lock()
            defer {
                self.passLock.unlock()
            }
            return self.maxWait
        }
        set {
            self.passLock.lock()
            self.maxWait = newValue
            self.passLock.unlock()
        }
    }

    /// The scratch's size now: 0 between passes.
    public var scratchBytes: Int {
        self.passLock.lock()
        defer {
            self.passLock.unlock()
        }
        return self.scratch?.bytes ?? 0
    }

    public var counters: Counters {
        self.passLock.lock()
        defer {
            self.passLock.unlock()
        }
        return Counters(calls: self.totalCalls, fallbacks: self.totalFallbacks, commandBuffers: self.totalCommandBuffers)
    }

    private func finishBuild(_ result: Result<GPUEncoderGraph, Error>, seconds: Double) {
        self.buildCondition.lock()
        switch result {
        case let .success(graph):
            self.build = .ready(graph)
            self.buildSeconds = seconds
            self.log(String(format: "gpu encoder built in %.0f ms: %.1f MB at rest, the file %@, %d stacks", seconds * 1000, Double(graph.restingBytes) / 1048576, graph.fileNoCopy ? "mapped" : "copied", graph.plan.stacks.count))
        case let .failure(error):
            self.build = .failed
            self.log("gpu encoder: build failed, every call on the CPU: \(error)")
        }
        self.buildCondition.broadcast()
        self.buildCondition.unlock()
    }

    /// The graph once built; the first call of a busy period waits for it up to `waitBound`.
    private func readyGraph() -> GPUEncoderGraph? {
        self.passLock.lock()
        let wait = self.waited ? 0 : self.maxWait
        self.waited = true
        self.passLock.unlock()
        self.buildCondition.lock()
        defer {
            self.buildCondition.unlock()
        }
        if case .building = self.build, wait > 0 {
            let deadline = Date(timeIntervalSinceNow: wait)
            while case .building = self.build, self.buildCondition.wait(until: deadline) {
            }
        }
        if case let .ready(graph) = self.build {
            return graph
        }
        return nil
    }

    public func beginPass(maxFrames: Int) {
        self.passLock.lock()
        if self.activePasses == 0 {
            self.waited = false
            self.periodCalls = 0
            self.periodFallbacks = 0
            self.periodSeconds = 0
            self.periodScratchBytes = 0
        }
        let first = self.activePasses == 0
        self.activePasses += 1
        self.passFrames = max(self.passFrames, maxFrames)
        self.passLock.unlock()
        if first {
            // the busy period's scratch and its expanded weights, made now in the background rather than by the first
            // call (a message begins its pass as its audio arrives, so they are ready by tinylid's verdict)
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.prepareScratch()
            }
        }
    }

    /// The scratch for the running passes, its weights filled, unless a call has made it already. On the calls' lock,
    /// so the first call takes what this makes; the build is waited for as by a call, without using the busy period's
    /// one wait.
    private func prepareScratch() {
        guard TinyASRGPUEncoder.isAppInFront else {
            return
        }
        self.callLock.lock()
        defer {
            self.callLock.unlock()
        }
        self.passLock.lock()
        let wait = self.maxWait
        let active = self.activePasses > 0
        self.passLock.unlock()
        guard active else {
            return
        }
        self.buildCondition.lock()
        if case .building = self.build {
            let deadline = Date(timeIntervalSinceNow: wait)
            while case .building = self.build, self.buildCondition.wait(until: deadline) {
            }
        }
        var ready: GPUEncoderGraph?
        if case let .ready(graph) = self.build {
            ready = graph
        }
        self.buildCondition.unlock()
        guard let graph = ready, TinyASRGPUEncoder.isAppInFront, let sc = self.passScratch(graph: graph, frames: 16) else {
            return
        }
        _ = graph.fillWeights(sc)
    }

    /// The scratch for a call of `frames` (or the longest a running pass may make, if more), made or made again when
    /// it is too small or of the other kind; kept while passes run. On the calls' lock.
    private func passScratch(graph: GPUEncoderGraph, frames: Int) -> GPUScratch? {
        self.passLock.lock()
        let wanted = min(max(self.passFrames, frames), graph.maxFrames)
        let expands = self.expands
        let current = self.scratch
        self.passLock.unlock()
        if let current, current.frames >= wanted, (current.weights != nil) == expands {
            return current
        }
        self.passLock.lock()
        self.scratch = nil
        self.passLock.unlock()
        guard let made = GPUScratch(device: graph.device, plan: graph.plan, frames: wanted, expandsWeights: expands) else {
            self.log("gpu encoder: no scratch for \(wanted) frames, the call on the CPU")
            return nil
        }
        self.passLock.lock()
        if self.activePasses > 0 {
            self.scratch = made
            self.periodScratchBytes = max(self.periodScratchBytes, made.bytes)
        }
        self.passLock.unlock()
        return made
    }

    public func endPass() -> String {
        self.passLock.lock()
        self.activePasses = max(self.activePasses - 1, 0)
        let peak = max(self.periodScratchBytes, self.scratch?.bytes ?? 0)
        if self.activePasses == 0 {
            // a call still running holds its own reference; the buffers go when it ends
            self.scratch = nil
            self.passFrames = 0
        }
        let line = String(format: "gpu: %d calls, %d on the CPU, %.0f ms, scratch %.1f MB, ", self.periodCalls, self.periodFallbacks, self.periodSeconds * 1000, Double(peak) / 1048576)
        self.passLock.unlock()
        self.buildCondition.lock()
        let built: String
        switch self.build {
        case .building:
            built = "not built yet"
        case .failed:
            built = "build failed"
        case .ready:
            built = String(format: "built in %.0f ms", (self.buildSeconds ?? 0) * 1000)
        }
        self.buildCondition.unlock()
        return line + built
    }

    /// Lets the scratch go (a call running keeps its own reference until it returns); the next call in front makes it
    /// again.
    private func releaseScratch() {
        self.passLock.lock()
        self.scratch = nil
        self.passLock.unlock()
    }

    public func encode(features: UnsafePointer<Float>, frames: Int, language: Int, output: UnsafeMutablePointer<Float>, capacity: Int) -> Int {
        guard TinyASRGPUEncoder.isAppInFront else {
            // one a call made as the app was leaving goes too
            self.releaseScratch()
            return self.noteFallback(committed: false)
        }
        self.callLock.lock()
        defer {
            self.callLock.unlock()
        }
        guard TinyASRGPUEncoder.isAppInFront, frames >= 16, let graph = self.readyGraph(), frames <= graph.maxFrames else {
            return self.noteFallback(committed: false)
        }
        // the scratch for the longest call a running pass may make (made as the pass began, `prepareScratch`, unless
        // this call came first)
        guard let sc = self.passScratch(graph: graph, frames: frames), frames <= sc.frames else {
            return self.noteFallback(committed: false)
        }
        let started = CFAbsoluteTimeGetCurrent()
        let outcome = graph.encode(sc, features: features, frames: frames, language: language, output: output, capacity: capacity)
        if let error = outcome.error {
            self.log("gpu encoder: a call of \(frames) frames on the CPU: \(error)")
        }
        guard outcome.frames > 0 else {
            return self.noteFallback(committed: outcome.committed)
        }
        if TinyASRGPUEncoder.logsCallTimes {
            // LATENCY PROBE (temporary)
            self.log(String(format: "gpu call: %d frames, all %.1f ms: record %.1f, wait %.1f (gpu %.1f), after %.1f", frames, (CFAbsoluteTimeGetCurrent() - started) * 1000, outcome.recordSeconds * 1000, outcome.waitSeconds * 1000, outcome.gpuSeconds * 1000, outcome.afterSeconds * 1000))
        }
        self.passLock.lock()
        self.periodCalls += 1
        self.periodSeconds += CFAbsoluteTimeGetCurrent() - started
        self.totalCalls += 1
        self.totalCommandBuffers += 1
        self.passLock.unlock()
        return outcome.frames
    }

    private func noteFallback(committed: Bool) -> Int {
        self.passLock.lock()
        self.periodFallbacks += 1
        self.totalFallbacks += 1
        if committed {
            self.totalCommandBuffers += 1
        }
        self.passLock.unlock()
        return 0
    }
}
