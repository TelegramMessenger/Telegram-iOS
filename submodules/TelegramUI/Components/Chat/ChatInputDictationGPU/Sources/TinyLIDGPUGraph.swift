import Foundation
import Metal

/// tinylid's classification (`third-party/tinylid/tinylid/src/lib.rs`'s `classify`) on the GPU, from the log-mel tinylid
/// computed (`tinylid_predict_with`): the convolutions and the four layers in one command buffer, fp16 activations with
/// float accumulation, then `ln_out`'s rows read back and the attention pooling, `norm`, the head and the softmax on the
/// CPU (about 30 k multiply-adds). The 4-bit weights stay the file's codes, expanded per product by `dequant_w`; the
/// scratch is made for each call, sized from its frames, and let go when it ends. One call at a time (the caller's
/// lock); synchronous.
public final class TinyLIDGPUGraph {
    public struct BuildError: Error, CustomStringConvertible {
        public let description: String
    }

    /// `Gemm64Args` (`encoder_mpp.metal`).
    private struct GemmArguments {
        var M: UInt32, N: UInt32, K: UInt32
        var lda: UInt32, ldb: UInt32, ldc: UInt32, ldd: UInt32
        var sa: UInt32, sb: UInt32, sc: UInt32
        var act: UInt32, hasBias: UInt32, accumulate: UInt32, hasMul: UInt32
        var vec: UInt32
    }

    private struct DequantArguments {
        var n: UInt32, k: UInt32, row: UInt32, group: UInt32, bits: UInt32, f16s: UInt32, codes: UInt32, scales: UInt32
    }

    private struct LayerNormArguments {
        var rows: UInt32
        var d: UInt32
        var eps: Float
    }

    private struct SoftmaxArguments {
        var rows: UInt32
        var cols: UInt32
    }

    private struct Im2colArguments {
        var frames: UInt32
        var ch: UInt32
        var outFrames: UInt32
        var stride: UInt32
    }

    static let kernelNames = ["gemmx_nt", "gemmx_nn", "gemmx32_nt", "gemmx32_nn", "dequant_w", "im2col1d", "layer_norm", "row_softmax"]
    /// Encoder frames at most (30 s; the positions' length).
    static let maxFrames = 1500
    /// Attention heads whose scores are in the scratch at once (each T x T fp16: 4.5 MB at 30 s).
    static let headsAtOnce = 2
    private static let gelu: UInt32 = 3

    public let tensors: TinyLIDTensors
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let file: Data
    private let fileBuffer: MTLBuffer
    private let pipelines: [String: MTLComputePipelineState]
    private let biases: [String: MTLBuffer]
    private let norms: [String: MTLBuffer]
    private let positions: MTLBuffer
    private let queryScale: MTLBuffer
    private let none: MTLBuffer
    private let stageCount: Int
    // the CPU's tail
    private let pool: [Float]
    private let poolBias: Float
    private let normWeight: [Float]
    private let normBias: [Float]
    private let head: [Float]
    private let headBias: [Float]

    /// The scratch of the call running now (0 between calls).
    public private(set) var scratchBytes = 0
    /// The scratch the last call made.
    public private(set) var lastCallScratchBytes = 0
    /// Why the last call answered false: "frames out of range", "no scratch", "a GPU error", "non-finite".
    public private(set) var lastFailure = ""

    private final class WeakBuffer {
        weak var buffer: MTLBuffer?
        init(_ buffer: MTLBuffer) {
            self.buffer = buffer
        }
    }
    private var lastCallBuffers: [WeakBuffer] = []

    /// The last call's scratch buffers still alive (tests): 0 once it returned, nothing holding them after it.
    public var liveScratchBuffers: Int {
        return self.lastCallBuffers.filter { $0.buffer != nil }.count
    }
    /// What a build keeps at rest beside the mapped file: the positions, the biases, the norms.
    public let restingBytes: Int

    /// `pipelines`: the app's shared ones (`GPUPipelines`); nil: compiled here from `library`.
    public init(device: MTLDevice, library: MTLLibrary, pipelines: GPUPipelines? = nil, file: Data) throws {
        guard let tensors = TinyLIDTensors(data: file) else {
            throw BuildError(description: "not a tinylid file the GPU reads")
        }
        guard tensors.width % tensors.heads == 0, tensors.width / tensors.heads == 64, tensors.melBins == 80 else {
            throw BuildError(description: "an unexpected shape: \(tensors.melBins) mel bins, \(tensors.width) wide, \(tensors.heads) heads")
        }
        guard let queue = device.makeCommandQueue() else {
            throw BuildError(description: "no command queue")
        }
        self.tensors = tensors
        self.device = device
        self.queue = queue
        self.file = file

        // the pipelines at once, as the encoder's (one after the other they took ~250 ms when the shaders weren't cached,
        // the MacBook Neo, 2026-12-04, which a message's verdict waited for), shared with it when given
        do {
            self.pipelines = try (pipelines ?? GPUPipelines(device: device, library: library)).pipelines(TinyLIDGPUGraph.kernelNames)
        } catch {
            throw BuildError(description: String(describing: error))
        }

        // the whole file as one buffer for the codes: no copy when the mapping starts on a page, else a copy
        let page = Int(getpagesize())
        let fileBuffer: MTLBuffer? = file.withUnsafeBytes { raw -> MTLBuffer? in
            guard let base = raw.baseAddress, raw.count > 0 else {
                return nil
            }
            if Int(bitPattern: base) % page == 0, let buffer = device.makeBuffer(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), length: (raw.count + page - 1) / page * page, options: .storageModeShared, deallocator: nil) {
                return buffer
            }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
        guard let fileBuffer else {
            throw BuildError(description: "no buffer for the file")
        }
        self.fileBuffer = fileBuffer

        // every matrix the GPU multiplies is 4-bit, in groups `dequant_w` reads
        var stageCount = 0
        for name in TinyLIDGPUGraph.gpuMatrices(tensors) {
            guard let matrix = tensors.matrices[name], TinyLIDGPUGraph.expandsOnTheGPU(kind: matrix.kind, group: matrix.group, cols: matrix.cols) else {
                throw BuildError(description: "\(name) isn't 4-bit in groups of 4")
            }
            stageCount = max(stageCount, matrix.rows * matrix.cols)
        }
        self.stageCount = stageCount

        var resting = 0
        func halves(_ values: [Float]) throws -> MTLBuffer {
            let converted = values.map { Float16($0) }
            guard let buffer = converted.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else {
                throw BuildError(description: "no buffer")
            }
            resting += buffer.length
            return buffer
        }
        func floats(_ values: [Float]) throws -> MTLBuffer {
            guard let buffer = values.withUnsafeBytes({ device.makeBuffer(bytes: $0.baseAddress!, length: $0.count, options: .storageModeShared) }) else {
                throw BuildError(description: "no buffer")
            }
            resting += buffer.length
            return buffer
        }
        var biases: [String: MTLBuffer] = [:]
        var biasNames = ["conv1_b", "conv2_b"]
        var normNames = ["ln_out_w", "ln_out_b"]
        for i in 0 ..< tensors.layers {
            biasNames += ["l\(i).q_b", "l\(i).v_b", "l\(i).o_b", "l\(i).fc1_b", "l\(i).fc2_b"]
            normNames += ["l\(i).ln1_w", "l\(i).ln1_b", "l\(i).ln2_w", "l\(i).ln2_b"]
        }
        for name in biasNames {
            biases[name] = try halves(TinyLIDGPUGraph.vector(name, tensors, file))
        }
        var norms: [String: MTLBuffer] = [:]
        for name in normNames {
            norms[name] = try floats(TinyLIDGPUGraph.vector(name, tensors, file))
        }
        self.biases = biases
        self.norms = norms
        self.positions = try halves(TinyLIDGPUGraph.sinusoids(TinyLIDGPUGraph.maxFrames, tensors.width))
        // q's 1/8 (1/sqrt(64)), exact: the GEMM's epilogue multiplies by it (a row broadcast, ldd 0)
        self.queryScale = try halves([Float](repeating: 0.125, count: tensors.width))
        self.none = try halves([0, 0, 0, 0])
        self.restingBytes = resting

        self.pool = try TinyLIDGPUGraph.matrixValues("pool", tensors, file)
        self.poolBias = TinyLIDGPUGraph.vector("pool_b", tensors, file)[0]
        self.normWeight = TinyLIDGPUGraph.vector("norm_w", tensors, file)
        self.normBias = TinyLIDGPUGraph.vector("norm_b", tensors, file)
        self.head = try TinyLIDGPUGraph.matrixValues("head", tensors, file)
        self.headBias = TinyLIDGPUGraph.vector("head_b", tensors, file)
    }

    /// Whether `dequant_w` expands a matrix as tinylid does: 4-bit, groups of a multiple of 4 values (it reads 4 at a
    /// time), and a group never straddling two rows (it finds a scale by row, `r * (row / group) + c / group`, which is
    /// tinylid's `i / group` only then; tinylid itself takes any group dividing the matrix). Any other matrix fails the
    /// build, and tinylid classifies every call on the CPU.
    public static func expandsOnTheGPU(kind: Int, group: Int, cols: Int) -> Bool {
        return kind == 1 && group > 0 && group % 4 == 0 && cols % 4 == 0 && cols % group == 0
    }

    private static func gpuMatrices(_ tensors: TinyLIDTensors) -> [String] {
        var names = ["conv1", "conv2"]
        for i in 0 ..< tensors.layers {
            names += ["l\(i).q", "l\(i).k", "l\(i).v", "l\(i).o", "l\(i).fc1", "l\(i).fc2"]
        }
        return names
    }

    private static func vector(_ name: String, _ tensors: TinyLIDTensors, _ file: Data) -> [Float] {
        guard let place = tensors.vectors[name] else {
            return []
        }
        return file.withUnsafeBytes { raw in
            (0 ..< place.count).map { raw.loadUnaligned(fromByteOffset: place.offset + $0 * 4, as: Float.self) }
        }
    }

    /// A matrix's values as tinylid expands them (for the CPU's tail).
    private static func matrixValues(_ name: String, _ tensors: TinyLIDTensors, _ file: Data) throws -> [Float] {
        guard let matrix = tensors.matrices[name] else {
            throw BuildError(description: "no \(name)")
        }
        let n = matrix.rows * matrix.cols
        return file.withUnsafeBytes { raw in
            if matrix.kind == 0 {
                return (0 ..< n).map { raw.loadUnaligned(fromByteOffset: matrix.floatsOffset + $0 * 4, as: Float.self) }
            }
            return (0 ..< n).map { i in
                let packed = raw[matrix.codesOffset + i / 2]
                let nibble = Float(Int((packed >> (4 * UInt8(i % 2))) & 15) - 8)
                let scale = Float(Float16(bitPattern: raw.loadUnaligned(fromByteOffset: matrix.scalesOffset + (i / matrix.group) * 2, as: UInt16.self)))
                return nibble * scale
            }
        }
    }

    /// Whisper's positions, [sin | cos], as `lib.rs`'s `sinusoids`.
    private static func sinusoids(_ length: Int, _ d: Int) -> [Float] {
        let half = d / 2
        let increment = log(10000.0) / Double(half - 1)
        var p = [Float](repeating: 0, count: length * d)
        for t in 0 ..< length {
            for i in 0 ..< half {
                let a = Double(t) * exp(-increment * Double(i))
                p[t * d + i] = Float(sin(a))
                p[t * d + half + i] = Float(cos(a))
            }
        }
        return p
    }

    // MARK: - A call

    /// tinylid's classification of `mel` (frames x 80 floats, as tinylid computed it), its pooling over the first
    /// `valid` encoder frames; writes the classes' probabilities (the model's order). False, with nothing written, for
    /// frames it can't take, a command-buffer error or a value that isn't finite.
    public func classify(mel: UnsafePointer<Float>, frames: Int, valid: Int, probabilities: UnsafeMutablePointer<Float>) -> Bool {
        // The command buffer and its encoders come autoreleased and keep the buffers they used: without a pool of its
        // own the ~27 MB of scratch lived until the caller's pool drained, which on the transcriber's queue may be long
        // after (through the tinyasr pass; the final review, Important 3).
        return autoreleasepool {
            self.classifyInPool(mel: mel, frames: frames, valid: valid, probabilities: probabilities)
        }
    }

    private func classifyInPool(mel: UnsafePointer<Float>, frames: Int, valid: Int, probabilities: UnsafeMutablePointer<Float>) -> Bool {
        let d = self.tensors.width
        let t = frames / 2
        guard frames > 0, frames % 2 == 0, t <= TinyLIDGPUGraph.maxFrames, valid >= 1, valid <= t else {
            self.lastFailure = "frames out of range"
            return false
        }
        let feedForward = self.tensors.feedForward.max() ?? 0
        let heads = self.tensors.heads
        let headsAtOnce = min(TinyLIDGPUGraph.headsAtOnce, heads)
        var made: [MTLBuffer] = []
        defer {
            self.lastCallScratchBytes = made.reduce(0) { $0 + $1.length }
            self.lastCallBuffers = made.map(WeakBuffer.init)
            self.scratchBytes = 0
        }
        func buffer(_ halves: Int, shared: Bool = false) -> MTLBuffer? {
            guard let buffer = self.device.makeBuffer(length: max(halves, 1) * 2, options: shared ? .storageModeShared : .storageModePrivate) else {
                return nil
            }
            made.append(buffer)
            self.scratchBytes += buffer.length
            return buffer
        }
        // buffers that never live at once share: the columns of both convolutions; conv1's output and fc1's
        guard let melBuffer = buffer(frames * 80, shared: true),
              let columns = buffer(max(frames * 80 * 3, t * d * 3)),
              let wide = buffer(max(frames * d, t * feedForward)),
              let x = buffer(t * d), let normed = buffer(t * d),
              let q = buffer(t * d), let k = buffer(t * d), let v = buffer(t * d), let context = buffer(t * d),
              let scores = buffer(headsAtOnce * t * t),
              let stage = buffer(self.stageCount),
              let output = buffer(valid * d, shared: true) else {
            self.lastFailure = "no scratch"
            return false
        }
        let melHalves = melBuffer.contents().bindMemory(to: Float16.self, capacity: frames * 80)
        for i in 0 ..< frames * 80 {
            melHalves[i] = Float16(mel[i])
        }

        guard let commands = self.queue.makeCommandBuffer(), let blit = commands.makeBlitCommandEncoder() else {
            self.lastFailure = "a GPU error"
            return false
        }
        // conv2's GEMM adds its output to the positions already in x
        blit.copy(from: self.positions, sourceOffset: 0, to: x, destinationOffset: 0, size: t * d * 2)
        blit.endEncoding()
        guard let encoder = commands.makeComputeCommandEncoder() else {
            self.lastFailure = "a GPU error"
            return false
        }

        // conv1 (k 3, pad 1) + GELU
        self.im2col(encoder, from: melBuffer, to: columns, frames: frames, channels: 80, outFrames: frames, stride: 1)
        self.dequantize(encoder, "conv1", into: stage)
        self.gemm(encoder, a: (columns, 0), b: (stage, 0), c: (wide, 0), m: frames, n: d, k: 240, lda: 240, ldb: 240, ldc: d, transposedB: true, bias: self.biases["conv1_b"], act: TinyLIDGPUGraph.gelu)
        // conv2 (stride 2) + GELU + positions
        self.im2col(encoder, from: wide, to: columns, frames: frames, channels: d, outFrames: t, stride: 2)
        self.dequantize(encoder, "conv2", into: stage)
        self.gemm(encoder, a: (columns, 0), b: (stage, 0), c: (x, 0), m: t, n: d, k: d * 3, lda: d * 3, ldb: d * 3, ldc: d, transposedB: true, bias: self.biases["conv2_b"], act: TinyLIDGPUGraph.gelu, accumulate: true)

        for layer in 0 ..< self.tensors.layers {
            let l = "l\(layer)."
            // pooling reads only the first `valid` frames: the last layer computes just those rows (all t still serve as
            // keys and values)
            let rows = layer + 1 == self.tensors.layers ? valid : t
            let f = self.tensors.feedForward[layer]
            self.layerNorm(encoder, from: x, to: normed, rows: t, weight: l + "ln1_w", bias: l + "ln1_b")
            self.dequantize(encoder, l + "q", into: stage)
            self.gemm(encoder, a: (normed, 0), b: (stage, 0), c: (q, 0), m: rows, n: d, k: d, lda: d, ldb: d, ldc: d, transposedB: true, bias: self.biases[l + "q_b"], multiply: self.queryScale)
            self.dequantize(encoder, l + "k", into: stage)
            self.gemm(encoder, a: (normed, 0), b: (stage, 0), c: (k, 0), m: t, n: d, k: d, lda: d, ldb: d, ldc: d, transposedB: true)
            self.dequantize(encoder, l + "v", into: stage)
            self.gemm(encoder, a: (normed, 0), b: (stage, 0), c: (v, 0), m: t, n: d, k: d, lda: d, ldb: d, ldc: d, transposedB: true, bias: self.biases[l + "v_b"])
            var first = 0
            while first < heads {
                let count = min(headsAtOnce, heads - first)
                // scores = q_h · k_hᵀ over all t frames (no mask), then softmax, then context_h = scores · v_h
                self.gemm(encoder, a: (q, first * 64), b: (k, first * 64), c: (scores, 0), m: rows, n: t, k: 64, lda: d, ldb: d, ldc: t, transposedB: true, batch: count, strides: (64, 64, rows * t))
                self.softmax(encoder, scores, rows: count * rows, cols: t)
                self.gemm(encoder, a: (scores, 0), b: (v, first * 64), c: (context, first * 64), m: rows, n: 64, k: t, lda: t, ldb: d, ldc: d, transposedB: false, batch: count, strides: (rows * t, 64, 64))
                first += count
            }
            self.dequantize(encoder, l + "o", into: stage)
            self.gemm(encoder, a: (context, 0), b: (stage, 0), c: (x, 0), m: rows, n: d, k: d, lda: d, ldb: d, ldc: d, transposedB: true, bias: self.biases[l + "o_b"], accumulate: true)
            self.layerNorm(encoder, from: x, to: normed, rows: rows, weight: l + "ln2_w", bias: l + "ln2_b")
            self.dequantize(encoder, l + "fc1", into: stage)
            self.gemm(encoder, a: (normed, 0), b: (stage, 0), c: (wide, 0), m: rows, n: f, k: d, lda: d, ldb: d, ldc: f, transposedB: true, bias: self.biases[l + "fc1_b"], act: TinyLIDGPUGraph.gelu)
            self.dequantize(encoder, l + "fc2", into: stage)
            self.gemm(encoder, a: (wide, 0), b: (stage, 0), c: (x, 0), m: rows, n: d, k: f, lda: f, ldb: f, ldc: d, transposedB: true, bias: self.biases[l + "fc2_b"], accumulate: true)
        }
        self.layerNorm(encoder, from: x, to: output, rows: valid, weight: "ln_out_w", bias: "ln_out_b")
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.error == nil, commands.status == .completed else {
            self.lastFailure = "a GPU error"
            return false
        }

        // the attention pooling over the valid frames, `norm`, the head, the softmax (as `classify` ends)
        let rowsOut = output.contents().bindMemory(to: Float16.self, capacity: valid * d)
        var xs = [Float](repeating: 0, count: valid * d)
        for i in 0 ..< valid * d {
            let value = Float(rowsOut[i])
            guard value.isFinite else {
                self.lastFailure = "non-finite"
                return false
            }
            xs[i] = value
        }
        var weights = [Float](repeating: 0, count: valid)
        for r in 0 ..< valid {
            var sum = self.poolBias
            for c in 0 ..< d {
                sum += xs[r * d + c] * self.pool[c]
            }
            weights[r] = sum
        }
        TinyLIDGPUGraph.softmax(&weights)
        var pooled = [Float](repeating: 0, count: d)
        for r in 0 ..< valid {
            for c in 0 ..< d {
                pooled[c] += weights[r] * xs[r * d + c]
            }
        }
        let mean = pooled.reduce(0, +) / Float(d)
        let variance = pooled.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Float(d)
        let inverse = 1.0 / (variance + 1e-5).squareRoot()
        for c in 0 ..< d {
            pooled[c] = (pooled[c] - mean) * inverse * self.normWeight[c] + self.normBias[c]
        }
        let classes = self.tensors.classes
        var logits = [Float](repeating: 0, count: classes)
        for j in 0 ..< classes {
            var sum = self.headBias[j]
            for c in 0 ..< d {
                sum += pooled[c] * self.head[j * d + c]
            }
            logits[j] = sum
        }
        TinyLIDGPUGraph.softmax(&logits)
        guard logits.allSatisfy({ $0.isFinite }) else {
            self.lastFailure = "non-finite"
            return false
        }
        for j in 0 ..< classes {
            probabilities[j] = logits[j]
        }
        return true
    }

    private static func softmax(_ values: inout [Float]) {
        let top = values.max() ?? 0
        var sum: Float = 0
        for i in values.indices {
            values[i] = exp(values[i] - top)
            sum += values[i]
        }
        for i in values.indices {
            values[i] /= sum
        }
    }

    // MARK: - Dispatches

    private func dequantize(_ encoder: MTLComputeCommandEncoder, _ name: String, into stage: MTLBuffer) {
        guard let matrix = self.tensors.matrices[name], let pipeline = self.pipelines["dequant_w"] else {
            return
        }
        var arguments = DequantArguments(n: UInt32(matrix.rows), k: UInt32(matrix.cols), row: UInt32(matrix.cols), group: UInt32(matrix.group), bits: 4, f16s: 1, codes: UInt32(matrix.codesOffset), scales: UInt32(matrix.scalesOffset))
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(self.fileBuffer, offset: 0, index: 0)
        encoder.setBuffer(stage, offset: 0, index: 1)
        encoder.setBytes(&arguments, length: MemoryLayout<DequantArguments>.size, index: 2)
        encoder.dispatchThreads(MTLSize(width: (matrix.cols + 3) / 4, height: matrix.rows, depth: 1), threadsPerThreadgroup: MTLSize(width: 32, height: 4, depth: 1))
    }

    /// C (m x n, row stride ldc) = epilogue(A (m x k) · op(B)): op(B) = Bᵀ for an n x k B (`transposedB`, a weight),
    /// else B (k x n). Offsets in halves; `batch` products over grid z, A, B, C advanced by `strides` each.
    private func gemm(_ encoder: MTLComputeCommandEncoder, a: (MTLBuffer, Int), b: (MTLBuffer, Int), c: (MTLBuffer, Int), m: Int, n: Int, k: Int, lda: Int, ldb: Int, ldc: Int, transposedB: Bool, bias: MTLBuffer? = nil, act: UInt32 = 0, accumulate: Bool = false, multiply: MTLBuffer? = nil, batch: Int = 1, strides: (Int, Int, Int) = (0, 0, 0)) {
        let long = m >= 4096
        let name = (long ? "gemmx_" : "gemmx32_") + (transposedB ? "nt" : "nn")
        guard let pipeline = self.pipelines[name] else {
            return
        }
        let tileRows = long ? 64 : 32
        var arguments = GemmArguments(M: UInt32(m), N: UInt32(n), K: UInt32(k), lda: UInt32(lda), ldb: UInt32(ldb), ldc: UInt32(ldc), ldd: 0, sa: UInt32(strides.0), sb: UInt32(strides.1), sc: UInt32(strides.2), act: act, hasBias: bias == nil ? 0 : 1, accumulate: accumulate ? 1 : 0, hasMul: multiply == nil ? 0 : 1, vec: 0)
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(a.0, offset: a.1 * 2, index: 0)
        encoder.setBuffer(b.0, offset: b.1 * 2, index: 1)
        encoder.setBuffer(c.0, offset: c.1 * 2, index: 2)
        encoder.setBuffer(bias ?? self.none, offset: 0, index: 3)
        encoder.setBuffer(multiply ?? self.none, offset: 0, index: 4)
        encoder.setBytes(&arguments, length: MemoryLayout<GemmArguments>.size, index: 5)
        encoder.dispatchThreadgroups(MTLSize(width: (n + 31) / 32, height: (m + tileRows - 1) / tileRows, depth: batch), threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
    }

    private func layerNorm(_ encoder: MTLComputeCommandEncoder, from: MTLBuffer, to: MTLBuffer, rows: Int, weight: String, bias: String) {
        guard let pipeline = self.pipelines["layer_norm"], let w = self.norms[weight], let b = self.norms[bias] else {
            return
        }
        var arguments = LayerNormArguments(rows: UInt32(rows), d: UInt32(self.tensors.width), eps: 1e-5)
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(from, offset: 0, index: 0)
        encoder.setBuffer(to, offset: 0, index: 1)
        encoder.setBuffer(w, offset: 0, index: 2)
        encoder.setBuffer(b, offset: 0, index: 3)
        encoder.setBytes(&arguments, length: MemoryLayout<LayerNormArguments>.size, index: 4)
        encoder.dispatchThreadgroups(MTLSize(width: rows, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
    }

    private func softmax(_ encoder: MTLComputeCommandEncoder, _ data: MTLBuffer, rows: Int, cols: Int) {
        guard let pipeline = self.pipelines["row_softmax"] else {
            return
        }
        var arguments = SoftmaxArguments(rows: UInt32(rows), cols: UInt32(cols))
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(data, offset: 0, index: 0)
        encoder.setBytes(&arguments, length: MemoryLayout<SoftmaxArguments>.size, index: 1)
        encoder.dispatchThreadgroups(MTLSize(width: rows, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
    }

    private func im2col(_ encoder: MTLComputeCommandEncoder, from: MTLBuffer, to: MTLBuffer, frames: Int, channels: Int, outFrames: Int, stride: Int) {
        guard let pipeline = self.pipelines["im2col1d"] else {
            return
        }
        var arguments = Im2colArguments(frames: UInt32(frames), ch: UInt32(channels), outFrames: UInt32(outFrames), stride: UInt32(stride))
        encoder.setComputePipelineState(pipeline)
        encoder.setBuffer(from, offset: 0, index: 0)
        encoder.setBuffer(to, offset: 0, index: 1)
        encoder.setBytes(&arguments, length: MemoryLayout<Im2colArguments>.size, index: 2)
        encoder.dispatchThreads(MTLSize(width: channels * 3, height: outFrames, depth: 1), threadsPerThreadgroup: MTLSize(width: 64, height: 4, depth: 1))
    }
}
