import Foundation
import Metal

// The shaders' arguments, laid out as Metal/encoder.metal and Metal/encoder_mpp.metal declare them.
struct GemmArgs {
    var M: UInt32 = 0, N: UInt32 = 0, K: UInt32 = 0
    var lda: UInt32 = 0, ldb: UInt32 = 0, ldc: UInt32 = 0, ldd: UInt32 = 0
    var sa: UInt32 = 0, sb: UInt32 = 0, sc: UInt32 = 0
    var act: UInt32 = 0
    var hasBias: UInt32 = 0, accumulate: UInt32 = 0, hasMul: UInt32 = 0
}
struct Gemm64Args {
    var g: GemmArgs
    var vec: UInt32
}
struct ConvArgs {
    var tin, fin, cin, tout, fout, cout, st, sf, pf: UInt32
}
struct NormArgs {
    var n: UInt32
    var scale: Float
    var hasLang: UInt32
    var hasBypass: UInt32
}
struct AttnArgs {
    var t, heads, pd, ldy, pqOffset, L: UInt32
}
struct DqArgs {
    var n, k, row, group, bits, f16s, codes, scales: UInt32
}
struct ConvModArgs {
    var t, d, k: UInt32
}
struct CopyArgs {
    var t, n, lds, ldd, sc0, dc0, sw: UInt32
}
struct DownArgs {
    var t, d, ds, dt: UInt32
}

/// Why the GPU encoder can't run a pack (its build fails; every call then goes to tinyasr's own encoder).
struct GPUEncoderBuildError: Error, CustomStringConvertible {
    let description: String

    init(_ description: String) {
        self.description = description
    }
}

/// tinyasr's full-context encoder (model.rs: the front end, the stacks, `encode_full`'s output) as Metal work, over
/// the weights of one pack: the Linear weights stay the file's codes, expanded into the scratch's stage before each
/// product (`dequant_w`), read in place from the mapped file; the rest is loaded at build. Ported from the spike's
/// `MetalEncoder` (its "xa" GEMMs: matmul2d, 64 x 32 tiles for products of 4096 rows or more, else 32 x 32).
final class GPUEncoderGraph {
    /// Where a Linear weight's codes are in the file.
    struct Codes {
        let at: Int
        let scalesAt: Int
        let bits: Int
        let f16Scales: Bool
        let row: Int
        let group: Int
        /// Where its fp16 expansion is in a scratch's expanded weights (halves).
        let expandedAt: Int
    }
    /// A Linear: fp16 weights (n x k) loaded at build, or its codes; fp16 bias.
    struct Lin {
        let w: MTLBuffer?
        let b: MTLBuffer
        let n: Int
        let k: Int
        let codes: Codes?
    }
    struct ConvModule {
        let lin: Lin
        let out: Lin
        let cw, cb, kw, kb, edgeL, edgeR: MTLBuffer
        let k: Int
    }
    struct Layer {
        let attn: Lin
        let P: MTLBuffer
        let ff: [(Lin, Lin)]
        let nla: Lin
        let nlb: Lin
        let sa: [(Lin, Lin)]
        let conv: [ConvModule]
        let normBias: MTLBuffer
        let normScale: Float
        let bypass: MTLBuffer
        let bypassMid: MTLBuffer
    }
    struct Stack {
        let d, ds, heads, qd, pd, vd: Int
        let layers: [Layer]
        let down: MTLBuffer?
        let combine: MTLBuffer?
    }

    /// The kernels the encoder dispatches, made at build.
    static let kernelNames = [
        "gemmx_nt", "gemmx_nn", "gemmx32_nt", "gemmx32_nn", "dequant_w", "im2col3", "conv3_f32", "convnext_dw",
        "bias_norm", "pos_softmax", "tanh_mul", "conv_module", "bypass", "copy_cols", "downsample", "upsample_combine",
        "out_down"
    ]

    let device: MTLDevice
    let queue: MTLCommandQueue
    /// The pack, kept while `file` reads it in place.
    let tensors: TZFTensors
    /// The whole file as one buffer, for the codes.
    let file: MTLBuffer
    /// Whether `file` maps the file itself (else it is a copy).
    let fileNoCopy: Bool
    /// The longest call (fbank frames) the position tables cover.
    let maxFrames: Int
    /// The position tables cover relative positions -(L - 1) ... L - 1 (50 Hz).
    let L: Int
    let plan: GPUScratchPlan
    let languageCount: Int
    let outDim: Int
    /// The GPU memory the encoder holds between passes (its weights and tables; the file's codes when copied).
    let restingBytes: Int
    private let pipes: [String: MTLComputePipelineState]
    private let c0w, c0b, dww, dwb: MTLBuffer
    private let pw1, pw2, outLin, c1lin, c2lin: Lin
    private let embNormBias: MTLBuffer
    private let embNormScale: Float
    private let langTable: [Float]
    private let langBuf: MTLBuffer
    private let outDown: MTLBuffer
    private let stacks: [Stack]
    private let keep: [Int: (Int, Int)]
    /// The Linears kept as codes, which a scratch with expanded weights holds as fp16.
    private let expanded: [Lin]

    /// `pipelines`: the app's shared ones (`GPUPipelines`); nil: compiled here from `library`.
    init(tensors tzf: TZFTensors, device: MTLDevice, library: MTLLibrary, pipelines: GPUPipelines? = nil, maxFrames: Int) throws {
        // tinyasr never asks a host for a Zapformer model's calls (our patch 0001), so it isn't built for one
        guard !tzf.isZapformer else {
            throw GPUEncoderBuildError("a Zapformer pack (arch 1), which tinyasr encodes on the CPU")
        }
        guard maxFrames >= 16, let queue = device.makeCommandQueue() else {
            throw GPUEncoderBuildError("no command queue")
        }
        // the pipelines, made at once (a first launch compiles them for this GPU)
        let pipes: [String: MTLComputePipelineState]
        do {
            pipes = try (pipelines ?? GPUPipelines(device: device, library: library)).pipelines(GPUEncoderGraph.kernelNames)
        } catch {
            throw GPUEncoderBuildError(String(describing: error))
        }

        var restingBytes = 0
        func buffer(_ length: Int) throws -> MTLBuffer {
            guard let b = device.makeBuffer(length: max(length, 4), options: .storageModeShared) else {
                throw GPUEncoderBuildError("no buffer of \(length) bytes")
            }
            restingBytes += b.length
            return b
        }
        func f32(_ v: [Float]) throws -> MTLBuffer {
            let b = try buffer(v.count * 4)
            v.withUnsafeBytes { b.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
            return b
        }
        func f16(_ v: [Float]) throws -> MTLBuffer {
            let b = try buffer(v.count * 2)
            let dst = b.contents().bindMemory(to: Float16.self, capacity: v.count)
            for i in 0 ..< v.count {
                dst[i] = Float16(v[i])
            }
            return b
        }
        func cfg(_ key: String) throws -> Int {
            guard let v = tzf.cfg[key] else {
                throw GPUEncoderBuildError("no setting \(key)")
            }
            return v
        }
        func check(_ ok: Bool, _ what: @autoclosure () -> String) throws {
            if !ok {
                throw GPUEncoderBuildError("unsupported shape: \(what())")
            }
        }

        // Linear weights: their codes where dequant_w can expand them (groups of a multiple of 4 values), else fp16
        // filled in one parallel pass at the end
        var jobs: [(String, MTLBuffer)] = []
        var stageHalves = 0
        var expandedHalves = 0
        var expanded: [Lin] = []
        func lin(_ name: String) throws -> Lin {
            let d = try tzf.dims(name + ".weight")
            try check(d.count >= 2, "\(name).weight \(d)")
            let n = d[0], k = d[1...].reduce(1, *)
            let bias = try tzf.floats(name + ".bias")
            try check(bias.count == n, "\(name).bias")
            if let t = tzf.tensors[name + ".weight"], t.integer, t.group % 4 == 0, k % 4 == 0 {
                stageHalves = max(stageHalves, n * k)
                let made = Lin(w: nil, b: try f16(bias), n: n, k: k, codes: Codes(at: t.dataAt, scalesAt: t.scaleAt, bits: t.bits, f16Scales: t.f16Scale, row: t.row, group: t.group, expandedAt: expandedHalves))
                // n x k with k a multiple of 4: every expansion starts on 4 halves (the GEMM's vector loads)
                expandedHalves += n * k
                expanded.append(made)
                return made
            }
            let w = try buffer(n * k * 2)
            jobs.append((name + ".weight", w))
            return Lin(w: w, b: try f16(bias), n: n, k: k, codes: nil)
        }
        func softmax(_ v: [Float]) -> [Float] {
            let m = v.max() ?? 0
            let e = v.map { Foundation.exp($0 - m) }
            let s = e.reduce(0, +)
            return e.map { $0 / s }
        }

        // the relative-position encodings of -(L-1) ... L-1 (CompactRelPositionalEncoding), shared by every layer
        let L = GPUScratchPlan.front(maxFrames)
        let posDim = try cfg("pos_dim")
        try check(posDim >= 2 && posDim % 2 == 0, "pos_dim \(posDim)")
        let np = 2 * L - 1
        var pe = [Float](repeating: 0, count: np * posDim)
        let cl = Float(posDim).squareRoot(), ls = Float(posDim) / (2 * Float.pi)
        for r in 0 ..< np {
            let vpos = Float(r - (L - 1))
            let xc = cl * (vpos > 0 ? 1 : (vpos < 0 ? -1 : 0)) * (Foundation.log(abs(vpos) + cl) - Foundation.log(cl))
            let a = Foundation.atan(xc / ls)
            for f in 0 ..< posDim / 2 {
                pe[r * posDim + 2 * f] = Foundation.cos(a * Float(f + 1))
                pe[r * posDim + 2 * f + 1] = Foundation.sin(a * Float(f + 1))
            }
            pe[r * posDim + posDim - 1] = 1
        }

        // the front end (its shapes are the kernels' own: 80 mel bins, 8 / 32 / 128 channels, 19 bins after)
        try check(try tzf.dims("encoder_embed.conv.0.weight") == [8, 1, 3, 3], "encoder_embed.conv.0")
        try check(try tzf.dims("encoder_embed.conv.4.weight") == [32, 8, 3, 3], "encoder_embed.conv.4")
        try check(try tzf.dims("encoder_embed.conv.7.weight") == [128, 32, 3, 3], "encoder_embed.conv.7")
        try check(try tzf.dims("encoder_embed.convnext.depthwise_conv.weight") == [128, 1, 7, 7], "encoder_embed.convnext.depthwise_conv")
        // convolution weights transposed so a simdgroup's threads (one output channel each) read adjacent values:
        // (cout, cin, 3, 3) -> ((cin * 3 + i) * 3 + j, cout); the depthwise 7 x 7 (c, 1, 7, 7) -> (tap, c)
        func convT(_ name: String) throws -> MTLBuffer {
            let w = try tzf.floats(name), d = try tzf.dims(name)
            let co = d[0], taps = d[1...].reduce(1, *)
            var t = [Float](repeating: 0, count: w.count)
            for o in 0 ..< co {
                for q in 0 ..< taps {
                    t[q * co + o] = w[o * taps + q]
                }
            }
            return try f32(t)
        }
        let c0w = try convT("encoder_embed.conv.0.weight")
        let c0b = try f32(try tzf.floats("encoder_embed.conv.0.bias"))
        let dww = try convT("encoder_embed.convnext.depthwise_conv.weight")
        let dwb = try f32(try tzf.floats("encoder_embed.convnext.depthwise_conv.bias"))
        // the two later convolutions as GEMM weights over im2col rows: (cout, cin, 3, 3) -> (cout, (i * 3 + j) * cin + ci)
        func convLin(_ name: String) throws -> Lin {
            let w = try tzf.floats(name + ".weight"), d = try tzf.dims(name + ".weight")
            let co = d[0], ci = d[1]
            var r = [Float](repeating: 0, count: w.count)
            for o in 0 ..< co {
                for c in 0 ..< ci {
                    for tap in 0 ..< 9 {
                        r[o * ci * 9 + tap * ci + c] = w[(o * ci + c) * 9 + tap]
                    }
                }
            }
            return Lin(w: try f16(r), b: try f16(try tzf.floats(name + ".bias")), n: co, k: ci * 9, codes: nil)
        }
        let c1lin = try convLin("encoder_embed.conv.4")
        let c2lin = try convLin("encoder_embed.conv.7")
        let pw1 = try lin("encoder_embed.convnext.pointwise_conv1")
        let pw2 = try lin("encoder_embed.convnext.pointwise_conv2")
        try check(pw1.k == 128 && pw2.n == 128 && pw2.k == pw1.n, "encoder_embed.convnext pointwise convs")
        // the output projection reads (f, c) where PyTorch's weight is ordered (c, f): its columns permuted
        let ow = try tzf.floats("encoder_embed.out.weight"), owd = try tzf.dims("encoder_embed.out.weight")
        try check(owd.count == 2 && owd[1] == 19 * 128, "encoder_embed.out \(owd)")
        let d0 = owd[0], ok = owd[1]
        var owp = [Float](repeating: 0, count: d0 * ok)
        for r in 0 ..< d0 {
            for p in 0 ..< ok {
                owp[r * ok + p] = ow[r * ok + (p % 128) * 19 + p / 128]
            }
        }
        let outLin = Lin(w: try f16(owp), b: try f16(try tzf.floats("encoder_embed.out.bias")), n: d0, k: ok, codes: nil)
        let embNormBias = try f32(try tzf.floats("encoder_embed.out_norm.bias"))
        let embNormScale = Foundation.exp(try tzf.floats("encoder_embed.out_norm.log_scale").first ?? 0)
        let le = try tzf.floats("lang_embed.weight"), led = try tzf.dims("lang_embed.weight")
        let nl = try cfg("n_langs")
        try check(led.count == 2 && led[0] >= nl && led[1] >= d0, "lang_embed \(led)")
        let langTable = (0 ..< nl).flatMap { k in Array(le[(k * led[1]) ..< (k * led[1] + d0)]) }
        let langBuf = try buffer(d0 * 4)
        let outDownWeights = try tzf.floats("encoder.downsample_output.bias")
        try check(outDownWeights.count == 2, "encoder.downsample_output")
        let outDown = try f32(softmax(outDownWeights))

        // the stacks
        var stacks: [Stack] = []
        var planStacks: [GPUScratchPlan.Stack] = []
        for s in 0 ..< (try cfg("n_stacks")) {
            let d = try cfg("encoder_dim.\(s)"), ds = try cfg("downsampling_factor.\(s)"), heads = try cfg("num_heads.\(s)")
            let qd = try cfg("query_head_dim.\(s)"), pd = try cfg("pos_head_dim.\(s)"), vd = try cfg("value_head_dim.\(s)")
            let k = try cfg("cnn_module_kernel.\(s)")
            try check(d > 0 && d % 4 == 0 && ds >= 1 && heads >= 1 && qd >= 1 && vd >= 1 && k >= 1, "stack \(s)")
            try check(pd >= 1 && pd <= 8, "stack \(s): pos_head_dim \(pd) (pos_softmax holds 8)")
            let hid = 3 * d / 4
            let base = ds == 1 ? "encoder.encoders.\(s)" : "encoder.encoders.\(s).encoder"
            var layers: [Layer] = []
            var widest = 0, nlaWidth = 0, saWidth = 0
            for l in 0 ..< (try cfg("num_encoder_layers.\(s)")) {
                let p = "\(base).layers.\(l)"
                // the layer's projected position table, (heads, pd, 2L - 1)
                let lp = try tzf.floats("\(p).self_attn_weights.linear_pos.weight")
                try check(lp.count == heads * pd * posDim, "\(p).self_attn_weights.linear_pos")
                let table = try buffer(heads * pd * np * 4)
                let dst = table.contents().bindMemory(to: Float.self, capacity: heads * pd * np)
                pe.withUnsafeBufferPointer { pep in
                    lp.withUnsafeBufferPointer { lpp in
                        // rows of P are disjoint, so the workers write without sharing
                        DispatchQueue.concurrentPerform(iterations: heads * pd) { hc in
                            for r in 0 ..< np {
                                var acc: Float = 0
                                for e in 0 ..< posDim {
                                    acc += pep[r * posDim + e] * lpp[hc * posDim + e]
                                }
                                dst[hc * np + r] = acc
                            }
                        }
                    }
                }
                func conv(_ n: String) throws -> ConvModule {
                    let q = "\(p).\(n)"
                    let sc = try tzf.floats("\(q).depthwise_conv.chunkwise_conv_scale") // (2, d, k)
                    let cw = try tzf.floats("\(q).depthwise_conv.causal_conv.weight")
                    let kw = try tzf.floats("\(q).depthwise_conv.chunkwise_conv.weight")
                    try check(sc.count == 2 * d * k && cw.count == d * (k / 2 + 1) && kw.count == d * k, "\(q) depthwise")
                    let module = ConvModule(lin: try lin("\(q).in_proj"), out: try lin("\(q).out_proj"),
                                            cw: try f32(cw), cb: try f32(try tzf.floats("\(q).depthwise_conv.causal_conv.bias")),
                                            kw: try f32(kw), kb: try f32(try tzf.floats("\(q).depthwise_conv.chunkwise_conv.bias")),
                                            edgeL: try f32(Array(sc[0 ..< d * k])), edgeR: try f32(Array(sc[d * k ..< 2 * d * k])), k: k)
                    try check(module.lin.k == d && module.lin.n == 2 * d && module.out.k == d && module.out.n == d, "\(q) projections")
                    return module
                }
                let attn = try lin("\(p).self_attn_weights.in_proj")
                try check(attn.k == d && attn.n >= 2 * heads * qd + heads * pd, "\(p).self_attn_weights.in_proj")
                var ff: [(Lin, Lin)] = []
                for i in 1 ... 3 {
                    let pair = (try lin("\(p).feed_forward\(i).in_proj"), try lin("\(p).feed_forward\(i).out_proj"))
                    try check(pair.0.k == d && pair.1.k == pair.0.n && pair.1.n == d, "\(p).feed_forward\(i)")
                    ff.append(pair)
                }
                let nla = try lin("\(p).nonlin_attention.in_proj"), nlb = try lin("\(p).nonlin_attention.out_proj")
                try check(nla.k == d && nla.n == 3 * hid && nlb.k == hid && nlb.n == d, "\(p).nonlin_attention")
                var sa: [(Lin, Lin)] = []
                for i in 1 ... 2 {
                    let pair = (try lin("\(p).self_attn\(i).in_proj"), try lin("\(p).self_attn\(i).out_proj"))
                    try check(pair.0.k == d && pair.0.n == heads * vd && pair.1.k == heads * vd && pair.1.n == d, "\(p).self_attn\(i)")
                    sa.append(pair)
                }
                let conv = [try conv("conv_module1"), try conv("conv_module2")]
                let normBias = try tzf.floats("\(p).norm.bias"), bypass = try tzf.floats("\(p).bypass.bypass_scale"), bypassMid = try tzf.floats("\(p).bypass_mid.bypass_scale")
                try check(normBias.count == d && bypass.count == d && bypassMid.count == d, "\(p) norm and bypasses")
                layers.append(Layer(
                    attn: attn, P: table, ff: ff, nla: nla, nlb: nlb, sa: sa, conv: conv,
                    normBias: try f32(normBias), normScale: Foundation.exp(try tzf.floats("\(p).norm.log_scale").first ?? 0),
                    bypass: try f32(bypass), bypassMid: try f32(bypassMid)))
                widest = max(widest, attn.n, ff.map { $0.0.n }.max() ?? 0, 2 * d)
                nlaWidth = max(nlaWidth, nla.n)
                saWidth = max(saWidth, heads * vd)
            }
            var down: MTLBuffer?
            var combine: MTLBuffer?
            if ds > 1 {
                let downWeights = try tzf.floats("encoder.encoders.\(s).downsample.bias")
                let combineScale = try tzf.floats("encoder.encoders.\(s).out_combiner.bypass_scale")
                try check(downWeights.count == ds && combineScale.count == d, "encoder.encoders.\(s) resampling")
                down = try f32(softmax(downWeights))
                combine = try f32(combineScale)
            }
            stacks.append(Stack(d: d, ds: ds, heads: heads, qd: qd, pd: pd, vd: vd, layers: layers, down: down, combine: combine))
            planStacks.append(GPUScratchPlan.Stack(d: d, ds: ds, heads: heads, y: widest, z: nlaWidth, hid: hid, v: saWidth, o: max(saWidth, hid, d)))
        }
        try check(!stacks.isEmpty, "no stacks")
        // the full-width output (model.rs `encode`): the last stack's channels, then the extra channels of earlier,
        // wider stacks, walking back; each is copied out as its stack finishes
        let last = stacks.count - 1
        var keep: [Int: (Int, Int)] = [last: (0, stacks[last].d)]
        var outDim = stacks[last].d
        for i in stride(from: last - 1, through: 0, by: -1) where stacks[i].d > outDim {
            keep[i] = (outDim, stacks[i].d)
            outDim = stacks[i].d
        }

        // the fp16 weights not read from codes, in one parallel pass
        final class FirstError: @unchecked Sendable {
            private let lock = NSLock()
            private(set) var error: Error?

            func note(_ error: Error) {
                self.lock.lock()
                if self.error == nil {
                    self.error = error
                }
                self.lock.unlock()
            }
        }
        let failure = FirstError()
        let todo = jobs
        DispatchQueue.concurrentPerform(iterations: todo.count) { i in
            do {
                try tzf.dequantF16(todo[i].0, into: todo[i].1.contents().bindMemory(to: Float16.self, capacity: todo[i].1.length / 2))
            } catch {
                failure.note(error)
            }
        }
        if let error = failure.error {
            throw error
        }

        // the whole file as one buffer for the codes: no copy when the mapping starts on a page (it does for a file
        // mapped from disk), else a copy
        let page = Int(getpagesize())
        var fileNoCopy = false
        let file: MTLBuffer? = tzf.data.withUnsafeBytes { raw -> MTLBuffer? in
            guard let base = raw.baseAddress, raw.count > 0 else {
                return nil
            }
            if Int(bitPattern: base) % page == 0, let b = device.makeBuffer(bytesNoCopy: UnsafeMutableRawPointer(mutating: base), length: (raw.count + page - 1) / page * page, options: .storageModeShared, deallocator: nil) {
                fileNoCopy = true
                return b
            }
            return device.makeBuffer(bytes: base, length: raw.count, options: .storageModeShared)
        }
        guard let file else {
            throw GPUEncoderBuildError("no buffer for the file")
        }
        if !fileNoCopy {
            restingBytes += file.length
        }

        self.device = device
        self.queue = queue
        self.tensors = tzf
        self.file = file
        self.fileNoCopy = fileNoCopy
        self.maxFrames = maxFrames
        self.L = L
        self.plan = GPUScratchPlan(stacks: planStacks, d0: d0, pw1: pw1.n, outDim: outDim, stageHalves: stageHalves, expandedHalves: expandedHalves)
        self.expanded = expanded
        self.languageCount = nl
        self.outDim = outDim
        self.restingBytes = restingBytes
        self.pipes = pipes
        self.c0w = c0w
        self.c0b = c0b
        self.dww = dww
        self.dwb = dwb
        self.pw1 = pw1
        self.pw2 = pw2
        self.outLin = outLin
        self.c1lin = c1lin
        self.c2lin = c2lin
        self.embNormBias = embNormBias
        self.embNormScale = embNormScale
        self.langTable = langTable
        self.langBuf = langBuf
        self.outDown = outDown
        self.stacks = stacks
        self.keep = keep
    }

    /// The result of one call: the encoder frames written (0: none), whether a command buffer was committed, and what
    /// went wrong if anything did.
    struct Outcome {
        let frames: Int
        let committed: Bool
        let error: String?
        // LATENCY PROBE (temporary): the call's stages, for TINYASR_GPU_TIMES
        var recordSeconds = 0.0
        var waitSeconds = 0.0
        var gpuSeconds = 0.0
        var afterSeconds = 0.0
    }

    /// A scratch's expanded weights filled now, in a command buffer of their own (as a pass begins, before its first
    /// call); false when the GPU refused (the call then fills them, as without this).
    func fillWeights(_ sc: GPUScratch) -> Bool {
        guard let weights = sc.weights, !sc.weightsFilled else {
            return true
        }
        guard let commands = self.queue.makeCommandBuffer(), let e = commands.makeComputeCommandEncoder() else {
            return false
        }
        for l in self.expanded {
            self.dequant(e, l, into: weights, at: l.codes!.expandedAt)
        }
        e.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.error == nil else {
            return false
        }
        sc.weightsFilled = true
        return true
    }

    /// tinyasr's `encode_full` on the GPU: fbank features (frames x 80) for the pack's language `language` -> te x
    /// outDim floats into `output`. 0 frames when the call is out of range (it then runs on the CPU).
    func encode(_ sc: GPUScratch, features: UnsafePointer<Float>, frames T: Int, language: Int, output: UnsafeMutablePointer<Float>, capacity: Int) -> Outcome {
        let t0 = T - 2, t1 = (t0 - 3) / 2 + 1, t50 = t1 - 2, te = (t50 + 1) / 2
        guard T >= 16, T <= self.maxFrames, T <= sc.frames, language >= 0, language < self.languageCount, te * self.outDim <= capacity else {
            return Outcome(frames: 0, committed: false, error: nil)
        }
        memcpy(sc.feats.contents(), features, T * 80 * 4)
        let d0 = self.outLin.n
        self.langTable.withUnsafeBufferPointer { table in
            self.langBuf.contents().copyMemory(from: table.baseAddress! + language * d0, byteCount: d0 * 4)
        }
        let t0Clock = CFAbsoluteTimeGetCurrent()
        guard let commands = self.queue.makeCommandBuffer(), let e = commands.makeComputeCommandEncoder() else {
            return Outcome(frames: 0, committed: false, error: "no command buffer")
        }
        // a scratch with expanded weights: filled by its first call, before the products that read them (one encoder's
        // dispatches run in order)
        let expanding = sc.weights != nil && !sc.weightsFilled
        if expanding, let weights = sc.weights {
            for l in self.expanded {
                self.dequant(e, l, into: weights, at: l.codes!.expandedAt)
            }
        }
        self.record(e, sc, T: T, t0: t0, t1: t1, t50: t50, te: te)
        e.endEncoding()
        commands.commit()
        let t1Clock = CFAbsoluteTimeGetCurrent()
        commands.waitUntilCompleted()
        let t2Clock = CFAbsoluteTimeGetCurrent()
        if let error = commands.error {
            return Outcome(frames: 0, committed: true, error: String(describing: error))
        }
        if expanding {
            sc.weightsFilled = true
        }
        let produced = sc.out.contents().bindMemory(to: Float.self, capacity: te * self.outDim)
        // fp16 activations out of range (inf, then NaN) would reach the search as garbage: the call goes to the CPU
        for i in 0 ..< te * self.outDim where !produced[i].isFinite {
            return Outcome(frames: 0, committed: true, error: "a value that isn't finite at \(i / self.outDim) of \(te) frames")
        }
        output.update(from: produced, count: te * self.outDim)
        var outcome = Outcome(frames: te, committed: true, error: nil)
        outcome.recordSeconds = t1Clock - t0Clock
        outcome.waitSeconds = t2Clock - t1Clock
        outcome.gpuSeconds = commands.gpuEndTime - commands.gpuStartTime
        outcome.afterSeconds = CFAbsoluteTimeGetCurrent() - t2Clock
        return outcome
    }

    // MARK: - recording

    private func dispatch(_ e: MTLComputeCommandEncoder, _ name: String, grid: MTLSize, group: MTLSize) {
        e.setComputePipelineState(self.pipes[name]!)
        e.dispatchThreads(grid, threadsPerThreadgroup: group)
    }

    /// C = epilogue(A op(B)); offsets in elements.
    private func gemm(_ e: MTLComputeCommandEncoder, A: MTLBuffer, aOff: Int = 0, B: MTLBuffer, bOff: Int = 0, C: MTLBuffer,
                      M: Int, N: Int, K: Int, lda: Int, ldb: Int, ldc: Int, bt: Bool, bias: MTLBuffer? = nil, act: Int = 0,
                      accumulate: Bool = false, mul: MTLBuffer? = nil, mulOff: Int = 0, ldd: Int = 0,
                      batch: Int = 1, sa: Int = 0, sb: Int = 0, sc: Int = 0) {
        var g = GemmArgs()
        g.M = UInt32(M)
        g.N = UInt32(N)
        g.K = UInt32(K)
        g.lda = UInt32(lda)
        g.ldb = UInt32(ldb)
        g.ldc = UInt32(ldc)
        g.ldd = UInt32(ldd)
        g.sa = UInt32(sa)
        g.sb = UInt32(sb)
        g.sc = UInt32(sc)
        g.act = UInt32(act)
        g.hasBias = bias != nil ? 1 : 0
        g.accumulate = accumulate ? 1 : 0
        g.hasMul = mul != nil ? 1 : 0
        // matmul2d: 64 x 32 tiles for very tall products, else 32 x 32
        let (name, rows) = M >= 4096 ? ("gemmx_", 64) : ("gemmx32_", 32)
        e.setComputePipelineState(self.pipes[name + (bt ? "nt" : "nn")]!)
        e.setBuffer(A, offset: aOff * 2, index: 0)
        e.setBuffer(B, offset: bOff * 2, index: 1)
        e.setBuffer(C, offset: 0, index: 2)
        e.setBuffer(bias ?? A, offset: 0, index: 3)
        e.setBuffer(mul ?? A, offset: mulOff * 2, index: 4)
        let vecA = lda % 4 == 0 && aOff % 4 == 0 && sa % 4 == 0
        let vecB = ldb % 4 == 0 && bOff % 4 == 0 && sb % 4 == 0
        var g64 = Gemm64Args(g: g, vec: (vecA ? 1 : 0) | (vecB ? 2 : 0))
        e.setBytes(&g64, length: MemoryLayout<Gemm64Args>.size, index: 5)
        e.dispatchThreadgroups(MTLSize(width: (N + 31) / 32, height: (M + rows - 1) / rows, depth: batch), threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
    }

    /// x (t x k) through a Linear: C = act(x W^T + b) [* D] [+ C]; a Linear kept as codes is expanded into the stage
    /// first.
    private func linear(_ e: MTLComputeCommandEncoder, _ sc: GPUScratch, _ x: MTLBuffer, _ l: Lin, _ c: MTLBuffer, t: Int, act: Int = 0,
                        accumulate: Bool = false, mul: MTLBuffer? = nil, mulOff: Int = 0, ldd: Int = 0) {
        let w: MTLBuffer
        var wOff = 0
        if let q = l.codes, let expanded = sc.weights {
            // expanded at the busy period's first call (`expand`)
            w = expanded
            wOff = q.expandedAt
        } else if l.codes != nil {
            self.dequant(e, l, into: sc.stage, at: 0)
            w = sc.stage
        } else {
            w = l.w!
        }
        self.gemm(e, A: x, B: w, bOff: wOff, C: c, M: t, N: l.n, K: l.k, lda: l.k, ldb: l.k, ldc: l.n, bt: true, bias: l.b, act: act,
                  accumulate: accumulate, mul: mul, mulOff: mulOff, ldd: ldd)
    }

    /// A Linear kept as codes, expanded to fp16 (n x k) into `buffer` from `at` (halves).
    private func dequant(_ e: MTLComputeCommandEncoder, _ l: Lin, into buffer: MTLBuffer, at: Int) {
        guard let q = l.codes else {
            return
        }
        var a = DqArgs(n: UInt32(l.n), k: UInt32(l.k), row: UInt32(q.row), group: UInt32(q.group), bits: UInt32(q.bits), f16s: q.f16Scales ? 1 : 0, codes: UInt32(q.at), scales: UInt32(q.scalesAt))
        e.setBuffer(self.file, offset: 0, index: 0)
        e.setBuffer(buffer, offset: at * 2, index: 1)
        e.setBytes(&a, length: MemoryLayout<DqArgs>.size, index: 2)
        self.dispatch(e, "dequant_w", grid: MTLSize(width: (l.k + 3) / 4, height: l.n, depth: 1), group: MTLSize(width: 32, height: 8, depth: 1))
    }

    private func copyCols(_ e: MTLComputeCommandEncoder, src: MTLBuffer, dst: MTLBuffer, t: Int, n: Int, lds: Int, ldd: Int, sc0: Int, dc0: Int, sw: Int) {
        var a = CopyArgs(t: UInt32(t), n: UInt32(n), lds: UInt32(lds), ldd: UInt32(ldd), sc0: UInt32(sc0), dc0: UInt32(dc0), sw: UInt32(sw))
        e.setBuffer(src, offset: 0, index: 0)
        e.setBuffer(dst, offset: 0, index: 1)
        e.setBytes(&a, length: MemoryLayout<CopyArgs>.size, index: 2)
        self.dispatch(e, "copy_cols", grid: MTLSize(width: n, height: t, depth: 1), group: MTLSize(width: 64, height: 4, depth: 1))
    }

    private func rowsNorm(_ e: MTLComputeCommandEncoder, x: MTLBuffer, t: Int, n: Int, bias: MTLBuffer, scale: Float, lang: MTLBuffer? = nil, orig: MTLBuffer? = nil, bypass: MTLBuffer? = nil) {
        var a = NormArgs(n: UInt32(n), scale: scale, hasLang: lang != nil ? 1 : 0, hasBypass: bypass != nil ? 1 : 0)
        e.setBuffer(x, offset: 0, index: 0)
        e.setBuffer(bias, offset: 0, index: 1)
        e.setBuffer(lang ?? bias, offset: 0, index: 2)
        e.setBuffer(orig ?? x, offset: 0, index: 3)
        e.setBuffer(bypass ?? bias, offset: 0, index: 4)
        e.setBytes(&a, length: MemoryLayout<NormArgs>.size, index: 5)
        e.setComputePipelineState(self.pipes["bias_norm"]!)
        e.dispatchThreadgroups(MTLSize(width: t, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 128, height: 1, depth: 1))
    }

    /// One layer on x (t x d), in place.
    private func layer(_ e: MTLComputeCommandEncoder, _ sc: GPUScratch, _ ly: Layer, _ st: Stack, x: MTLBuffer, t: Int) {
        let d = st.d, h = st.heads, qd = st.qd, pd = st.pd, vd = st.vd
        let hid = 3 * d / 4
        self.copyCols(e, src: x, dst: sc.lorig, t: t, n: d, lds: d, ldd: d, sc0: 0, dc0: 0, sw: d)
        // attention weights: in_proj, per-head q k^T, + relative-position scores, softmax
        let wy = ly.attn.n
        self.linear(e, sc, x, ly.attn, sc.y, t: t)
        self.gemm(e, A: sc.y, B: sc.y, bOff: h * qd, C: sc.s, M: t, N: t, K: qd, lda: wy, ldb: wy, ldc: t, bt: true,
                  batch: h, sa: qd, sb: qd, sc: t * t)
        var aa = AttnArgs(t: UInt32(t), heads: UInt32(h), pd: UInt32(pd), ldy: UInt32(wy), pqOffset: UInt32(2 * h * qd), L: UInt32(self.L))
        e.setBuffer(sc.s, offset: 0, index: 0)
        e.setBuffer(sc.y, offset: 0, index: 1)
        e.setBuffer(ly.P, offset: 0, index: 2)
        e.setBytes(&aa, length: MemoryLayout<AttnArgs>.size, index: 3)
        e.setComputePipelineState(self.pipes["pos_softmax"]!)
        e.dispatchThreadgroups(MTLSize(width: h * t, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: 256, height: 1, depth: 1))
        func ff(_ i: Int) {
            let (a, b) = ly.ff[i]
            self.linear(e, sc, x, a, sc.y, t: t, act: 1)
            self.linear(e, sc, sc.y, b, x, t: t, accumulate: true)
        }
        func sa(_ i: Int) {
            let (a, b) = ly.sa[i]
            self.linear(e, sc, x, a, sc.v, t: t)
            // o[:, head h] = w_h (t x t) v[:, head h] (t x vd), written straight into the merged layout
            self.gemm(e, A: sc.s, B: sc.v, C: sc.o, M: t, N: vd, K: t, lda: t, ldb: h * vd, ldc: h * vd, bt: false,
                      batch: h, sa: t * t, sb: vd, sc: vd)
            self.linear(e, sc, sc.o, b, x, t: t, accumulate: true)
        }
        func conv(_ i: Int) {
            let c = ly.conv[i]
            self.linear(e, sc, x, c.lin, sc.y, t: t)
            var ca = ConvModArgs(t: UInt32(t), d: UInt32(d), k: UInt32(c.k))
            e.setBuffer(sc.y, offset: 0, index: 0)
            e.setBuffer(c.cw, offset: 0, index: 1)
            e.setBuffer(c.cb, offset: 0, index: 2)
            e.setBuffer(c.kw, offset: 0, index: 3)
            e.setBuffer(c.kb, offset: 0, index: 4)
            e.setBuffer(c.edgeL, offset: 0, index: 5)
            e.setBuffer(c.edgeR, offset: 0, index: 6)
            e.setBuffer(sc.o, offset: 0, index: 7)
            e.setBytes(&ca, length: MemoryLayout<ConvModArgs>.size, index: 8)
            self.dispatch(e, "conv_module", grid: MTLSize(width: d, height: t, depth: 1), group: MTLSize(width: 64, height: 4, depth: 1))
            self.linear(e, sc, sc.o, c.out, x, t: t, accumulate: true)
        }
        ff(0)
        // nonlinear attention: z = in_proj(x); xs = z[:, hid:2hid] tanh(z[:, :hid]); o = (w_0 xs) * z[:, 2hid:]
        self.linear(e, sc, x, ly.nla, sc.z, t: t)
        var th = SIMD2<UInt32>(UInt32(t), UInt32(hid))
        e.setBuffer(sc.z, offset: 0, index: 0)
        e.setBuffer(sc.xsn, offset: 0, index: 1)
        e.setBytes(&th, length: 8, index: 2)
        self.dispatch(e, "tanh_mul", grid: MTLSize(width: hid, height: t, depth: 1), group: MTLSize(width: 64, height: 4, depth: 1))
        self.gemm(e, A: sc.s, B: sc.xsn, C: sc.o, M: t, N: hid, K: t, lda: t, ldb: hid, ldc: hid, bt: false,
                  mul: sc.z, mulOff: 2 * hid, ldd: 3 * hid)
        self.linear(e, sc, sc.o, ly.nlb, x, t: t, accumulate: true)
        sa(0)
        conv(0)
        ff(1)
        var td = SIMD2<UInt32>(UInt32(t), UInt32(d))
        e.setBuffer(x, offset: 0, index: 0)
        e.setBuffer(sc.lorig, offset: 0, index: 1)
        e.setBuffer(ly.bypassMid, offset: 0, index: 2)
        e.setBytes(&td, length: 8, index: 3)
        self.dispatch(e, "bypass", grid: MTLSize(width: d, height: t, depth: 1), group: MTLSize(width: 64, height: 4, depth: 1))
        sa(1)
        conv(1)
        ff(2)
        self.rowsNorm(e, x: x, t: t, n: d, bias: ly.normBias, scale: ly.normScale, orig: sc.lorig, bypass: ly.bypass)
    }

    private func record(_ e: MTLComputeCommandEncoder, _ sc: GPUScratch, T: Int, t0: Int, t1: Int, t50: Int, te: Int) {
        // front end: three convolutions (SwooshR; the later two as im2col rows times the reordered weights), ConvNeXt,
        // the output projection, BiasNorm + the language's vector
        var a0 = ConvArgs(tin: UInt32(T), fin: 80, cin: 1, tout: UInt32(t0), fout: 80, cout: 8, st: 1, sf: 1, pf: 1)
        e.setBuffer(sc.feats, offset: 0, index: 0)
        e.setBuffer(self.c0w, offset: 0, index: 1)
        e.setBuffer(self.c0b, offset: 0, index: 2)
        e.setBuffer(sc.c0, offset: 0, index: 3)
        e.setBytes(&a0, length: MemoryLayout<ConvArgs>.size, index: 4)
        self.dispatch(e, "conv3_f32", grid: MTLSize(width: 8, height: 80, depth: t0), group: MTLSize(width: 8, height: 16, depth: 1))
        var a1 = ConvArgs(tin: UInt32(t0), fin: 80, cin: 8, tout: UInt32(t1), fout: 39, cout: 32, st: 2, sf: 2, pf: 0)
        var a2 = ConvArgs(tin: UInt32(t1), fin: 39, cin: 32, tout: UInt32(t50), fout: 19, cout: 128, st: 1, sf: 2, pf: 0)
        e.setBuffer(sc.c0, offset: 0, index: 0)
        e.setBuffer(sc.col, offset: 0, index: 1)
        e.setBytes(&a1, length: MemoryLayout<ConvArgs>.size, index: 2)
        self.dispatch(e, "im2col3", grid: MTLSize(width: 72, height: t1 * 39, depth: 1), group: MTLSize(width: 72, height: 2, depth: 1))
        self.linear(e, sc, sc.col, self.c1lin, sc.c1, t: t1 * 39, act: 2)
        e.setBuffer(sc.c1, offset: 0, index: 0)
        e.setBuffer(sc.col, offset: 0, index: 1)
        e.setBytes(&a2, length: MemoryLayout<ConvArgs>.size, index: 2)
        self.dispatch(e, "im2col3", grid: MTLSize(width: 288, height: t50 * 19, depth: 1), group: MTLSize(width: 288, height: 1, depth: 1))
        self.linear(e, sc, sc.col, self.c2lin, sc.x0, t: t50 * 19, act: 2)
        var tt = UInt32(t50)
        e.setBuffer(sc.x0, offset: 0, index: 0)
        e.setBuffer(self.dww, offset: 0, index: 1)
        e.setBuffer(self.dwb, offset: 0, index: 2)
        e.setBuffer(sc.dwo, offset: 0, index: 3)
        e.setBytes(&tt, length: 4, index: 4)
        self.dispatch(e, "convnext_dw", grid: MTLSize(width: 128, height: 19, depth: t50), group: MTLSize(width: 128, height: 2, depth: 1))
        self.linear(e, sc, sc.dwo, self.pw1, sc.pw1o, t: t50 * 19, act: 1)
        self.linear(e, sc, sc.pw1o, self.pw2, sc.x0, t: t50 * 19, accumulate: true)
        self.linear(e, sc, sc.x0, self.outLin, sc.x50, t: t50)
        let d0 = self.outLin.n
        self.rowsNorm(e, x: sc.x50, t: t50, n: d0, bias: self.embNormBias, scale: self.embNormScale, lang: self.langBuf)
        // the stacks, each in and out at 50 Hz
        var cd = d0
        for (si, st) in self.stacks.enumerated() {
            let d = st.d
            if d != cd {
                // convert_num_channels: truncate or zero-pad (through orig50 as scratch)
                self.copyCols(e, src: sc.x50, dst: sc.orig50, t: t50, n: d, lds: cd, ldd: d, sc0: 0, dc0: 0, sw: cd)
                self.copyCols(e, src: sc.orig50, dst: sc.x50, t: t50, n: d, lds: d, ldd: d, sc0: 0, dc0: 0, sw: d)
                cd = d
            }
            if st.ds == 1 {
                for ly in st.layers {
                    self.layer(e, sc, ly, st, x: sc.x50, t: t50)
                }
            } else if let down = st.down, let combine = st.combine {
                let dt = (t50 + st.ds - 1) / st.ds
                var da = DownArgs(t: UInt32(t50), d: UInt32(d), ds: UInt32(st.ds), dt: UInt32(dt))
                e.setBuffer(sc.x50, offset: 0, index: 0)
                e.setBuffer(down, offset: 0, index: 1)
                e.setBuffer(sc.xs, offset: 0, index: 2)
                e.setBytes(&da, length: MemoryLayout<DownArgs>.size, index: 3)
                self.dispatch(e, "downsample", grid: MTLSize(width: d, height: dt, depth: 1), group: MTLSize(width: 64, height: 4, depth: 1))
                for ly in st.layers {
                    self.layer(e, sc, ly, st, x: sc.xs, t: dt)
                }
                e.setBuffer(sc.x50, offset: 0, index: 0)
                e.setBuffer(sc.xs, offset: 0, index: 1)
                e.setBuffer(combine, offset: 0, index: 2)
                e.setBytes(&da, length: MemoryLayout<DownArgs>.size, index: 3)
                self.dispatch(e, "upsample_combine", grid: MTLSize(width: d, height: t50, depth: 1), group: MTLSize(width: 64, height: 4, depth: 1))
            }
            if let (a, b) = self.keep[si] {
                self.copyCols(e, src: sc.x50, dst: sc.full, t: t50, n: b - a, lds: d, ldd: self.outDim, sc0: a, dc0: a, sw: d)
            }
        }
        var down = DownArgs(t: UInt32(t50), d: UInt32(self.outDim), ds: 2, dt: UInt32(te))
        e.setBuffer(sc.full, offset: 0, index: 0)
        e.setBuffer(self.outDown, offset: 0, index: 1)
        e.setBuffer(sc.out, offset: 0, index: 2)
        e.setBytes(&down, length: MemoryLayout<DownArgs>.size, index: 3)
        self.dispatch(e, "out_down", grid: MTLSize(width: self.outDim, height: te, depth: 1), group: MTLSize(width: 64, height: 4, depth: 1))
    }
}
