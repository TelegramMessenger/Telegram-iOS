import Foundation
import Metal

/// What a call's scratch must hold, from the loaded model's shapes: each buffer is as large as the largest need of any
/// stack at its own rate (the 50 Hz frames over its downsampling), so no width is assumed.
struct GPUScratchPlan {
    struct Stack {
        let d: Int
        let ds: Int
        let heads: Int
        /// The widest of the attention weights' in_proj, a feed-forward's hidden layer, a conv module's in_proj.
        let y: Int
        /// The nonlinear attention's in_proj (3 x hid).
        let z: Int
        let hid: Int
        /// A self-attention's in_proj (heads x value dim).
        let v: Int
        /// The widest of heads x value dim, hid, d (what lands in `o`).
        let o: Int
    }

    let stacks: [Stack]
    /// The front end's output width.
    let d0: Int
    /// ConvNeXt's hidden width.
    let pw1: Int
    let outDim: Int
    /// The largest Linear weight expanded from its codes (halves).
    let stageHalves: Int
    /// Every Linear kept as codes, expanded (halves).
    let expandedHalves: Int

    /// 50 Hz frames after the front end for `frames` fbank frames.
    static func front(_ frames: Int) -> Int {
        return ((frames - 2) - 3) / 2 + 1 - 2
    }

    /// Encoder output frames for `frames` fbank frames (tinyasr's `max_frames`).
    static func output(_ frames: Int) -> Int {
        return (GPUScratchPlan.front(frames) + 1) / 2
    }
}

/// One call's working buffers, for calls of up to `frames` fbank frames: made at a pass's first call, kept while
/// passes run, let go after the last one (`TinyASRGPUEncoder`). With `weights`, the Linear weights kept as codes,
/// expanded to fp16 by the first call (`weightsFilled`), so later calls don't expand them before every product
/// (~3.3 ms a call on an A18 Pro, 2026-12-04; ~106 MB for en-ru-uk, while the scratch lives).
final class GPUScratch {
    let frames: Int
    let feats, c0, c1, col, x0, dwo, pw1o, x50, orig50, xs, lorig, y, z, xsn, o, v, s, full, out, stage: MTLBuffer
    let weights: MTLBuffer?
    /// Whether a call has filled `weights` (calls run one at a time).
    var weightsFilled = false
    let bytes: Int

    /// nil when the device can't make a buffer.
    init?(device: MTLDevice, plan: GPUScratchPlan, frames: Int, expandsWeights: Bool = false) {
        let tz0 = frames - 2, tz1 = (tz0 - 3) / 2 + 1, t50 = tz1 - 2, te = (t50 + 1) / 2
        guard frames >= 16, t50 > 0 else {
            return nil
        }
        var lorig = 0, xs = 0, y = 0, z = 0, xsn = 0, o = 0, v = 0, s = 0
        for st in plan.stacks {
            let t = st.ds == 1 ? t50 : (t50 + st.ds - 1) / st.ds
            lorig = max(lorig, t * st.d)
            if st.ds > 1 {
                xs = max(xs, t * st.d)
            }
            y = max(y, t * st.y)
            z = max(z, t * st.z)
            xsn = max(xsn, t * st.hid)
            o = max(o, t * st.o)
            v = max(v, t * st.v)
            s = max(s, st.heads * t * t)
        }
        let maxD = max(plan.d0, plan.stacks.map { $0.d }.max() ?? 0)
        func halves(_ count: Int) -> MTLBuffer? {
            return device.makeBuffer(length: max(count, 1) * 2, options: .storageModePrivate)
        }
        guard let feats = device.makeBuffer(length: frames * 80 * 4, options: .storageModeShared),
              let c0 = halves(tz0 * 80 * 8),
              let c1 = halves(tz1 * 39 * 32),
              let col = halves(max(tz1 * 39 * 72, t50 * 19 * 288)),
              let x0 = halves(t50 * 19 * 128),
              let dwo = halves(t50 * 19 * 128),
              let pw1o = halves(t50 * 19 * plan.pw1),
              let x50 = halves(t50 * maxD),
              let orig50 = halves(t50 * maxD),
              let xsBuffer = halves(xs),
              let lorigBuffer = halves(lorig),
              let yBuffer = halves(y),
              let zBuffer = halves(z),
              let xsnBuffer = halves(xsn),
              let oBuffer = halves(o),
              let vBuffer = halves(v),
              let sBuffer = halves(s),
              let full = halves(t50 * plan.outDim),
              let out = device.makeBuffer(length: max(te, 1) * plan.outDim * 4, options: .storageModeShared),
              let stage = halves(expandsWeights ? 1 : plan.stageHalves) else {
            return nil
        }
        var weights: MTLBuffer?
        if expandsWeights {
            guard let made = halves(plan.expandedHalves) else {
                return nil
            }
            weights = made
        }
        self.weights = weights
        self.frames = frames
        self.feats = feats
        self.c0 = c0
        self.c1 = c1
        self.col = col
        self.x0 = x0
        self.dwo = dwo
        self.pw1o = pw1o
        self.x50 = x50
        self.orig50 = orig50
        self.xs = xsBuffer
        self.lorig = lorigBuffer
        self.y = yBuffer
        self.z = zBuffer
        self.xsn = xsnBuffer
        self.o = oBuffer
        self.v = vBuffer
        self.s = sBuffer
        self.full = full
        self.out = out
        self.stage = stage
        self.bytes = [feats, c0, c1, col, x0, dwo, pw1o, x50, orig50, xsBuffer, lorigBuffer, yBuffer, zBuffer, xsnBuffer, oBuffer, vBuffer, sBuffer, full, out, stage].reduce(0) { $0 + $1.length } + (weights?.length ?? 0)
    }
}
