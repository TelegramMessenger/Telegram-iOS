#include <metal_stdlib>
using namespace metal;

// tinyasr's full-context encoder (model.rs: Embed, Stack, Layer, Model::encode_full) as Metal kernels, for any length:
// everything but the GEMMs (encoder_mpp.metal). Activations half, row-major (t x channels); accumulation in float.

static inline float softplus(float v) { return max(v, 0.0f) + log(1.0f + exp(-fabs(v))); }
static inline float swoosh_r(float v) { return softplus(v - 1.0f) - 0.08f * v - 0.313261687f; }
static inline float sigm(float v) { return 1.0f / (1.0f + exp(-v)); }

// ------------------------------------------------------------------------------------------------ front end

struct ConvArgs {
    uint tin, fin, cin, tout, fout, cout;
    uint st, sf, pf;  // strides (time, frequency), frequency padding
};

// The first 3 x 3 convolution (the features: float, one channel; channels-last t x f x c out), no time padding, then
// SwooshR. w is transposed at load to ((ci * 3 + i) * 3 + j) x cout, so the threads of a simdgroup (one
// output channel each) read adjacent weights.
kernel void conv3_f32(device const float* x [[buffer(0)]], device const float* w [[buffer(1)]], device const float* b [[buffer(2)]],
                      device half* y [[buffer(3)]], constant ConvArgs& a [[buffer(4)]], uint3 p [[thread_position_in_grid]]) {
    uint co = p.x, fo = p.y, to = p.z;
    if (co >= a.cout || fo >= a.fout || to >= a.tout) return;
    float s = b[co];
    for (uint i = 0; i < 3; i++) for (uint j = 0; j < 3; j++) {
        int f = int(fo * a.sf + j) - int(a.pf);
        if (f < 0 || f >= int(a.fin)) continue;
        uint t = to * a.st + i;
        for (uint ci = 0; ci < a.cin; ci++) s += w[((ci * 3 + i) * 3 + j) * a.cout + co] * x[(t * a.fin + f) * a.cin + ci];
    }
    y[(to * a.fout + fo) * a.cout + co] = half(swoosh_r(s));
}

// im2col for a 3 x 3 convolution of a channels-last image (t x f x cin): row (to, fo), column (i * 3 + j) * cin + ci
// = x[to * st + i, fo * sf + j - pf, ci] (0 outside the frequency range); the convolution is then a product with the
// weights reordered the same way
kernel void im2col3(device const half* x [[buffer(0)]], device half* col [[buffer(1)]], constant ConvArgs& a [[buffer(2)]],
                    uint2 p [[thread_position_in_grid]]) {
    uint k = p.x, row = p.y, ncol = 9 * a.cin;
    if (k >= ncol || row >= a.tout * a.fout) return;
    uint to = row / a.fout, fo = row % a.fout, tap = k / a.cin, ci = k % a.cin, i = tap / 3, j = tap % 3;
    int f = int(fo * a.sf + j) - int(a.pf);
    col[row * ncol + k] = (f < 0 || f >= int(a.fin)) ? half(0) : x[((to * a.st + i) * a.fin + uint(f)) * a.cin + ci];
}

// ConvNeXt's depthwise 7 x 7 over (t x 19 x 128), zero padding 3 in time and frequency; w transposed at load to
// 49 taps x 128 channels
kernel void convnext_dw(device const half* x [[buffer(0)]], device const float* w [[buffer(1)]], device const float* b [[buffer(2)]],
                        device half* y [[buffer(3)]], constant uint& t [[buffer(4)]], uint3 p [[thread_position_in_grid]]) {
    const uint F = 19, Cn = 128;
    uint c = p.x, f = p.y, i = p.z;
    if (c >= Cn || f >= F || i >= t) return;
    float s = b[c];
    for (int dt = 0; dt < 7; dt++) {
        int ti = int(i) + dt - 3;
        if (ti < 0 || ti >= int(t)) continue;
        for (int df = 0; df < 7; df++) {
            int ff = int(f) + df - 3;
            if (ff < 0 || ff >= int(F)) continue;
            s += w[(dt * 7 + df) * Cn + c] * float(x[(ti * F + ff) * Cn + c]);
        }
    }
    y[(i * F + f) * Cn + c] = half(s);
}

// ------------------------------------------------------------------------------------------------ rows

struct NormArgs {
    uint n;          // row length
    float scale;     // exp(log_scale)
    uint hasLang;    // + lang[c] after the norm
    uint hasBypass;  // x = orig + (norm(x) - orig) * bypass[c]
};

// BiasNorm per row: x * scale / rms(x - bias), then the options; one threadgroup per row
kernel void bias_norm(device half* x [[buffer(0)]], device const float* bias [[buffer(1)]], device const float* lang [[buffer(2)]],
                      device const half* orig [[buffer(3)]], device const float* bypass [[buffer(4)]], constant NormArgs& a [[buffer(5)]],
                      uint row [[threadgroup_position_in_grid]], ushort lid [[thread_index_in_threadgroup]], ushort sz [[threads_per_threadgroup]]) {
    threadgroup float red[32];
    device half* r = x + row * a.n;
    float s = 0;
    for (uint j = lid; j < a.n; j += sz) { float v = float(r[j]) - bias[j]; s += v * v; }
    s = simd_sum(s);
    if (lid % 32 == 0) red[lid / 32] = s;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    s = 0;
    for (uint w = 0; w < (sz + 31) / 32; w++) s += red[w];
    float k = a.scale * rsqrt(s / float(a.n));
    for (uint j = lid; j < a.n; j += sz) {
        float v = float(r[j]) * k;
        if (a.hasLang) v += lang[j];
        if (a.hasBypass) { float o = float(orig[row * a.n + j]); v = o + (v - o) * bypass[j]; }
        r[j] = half(v);
    }
}

struct AttnArgs {
    uint t;          // queries = keys
    uint heads, pd;  // position head dim
    uint ldy;        // row stride of the in_proj output
    uint pqOffset;   // column of the position queries in it (2 * heads * qd)
    uint L;          // the position table covers relative positions -(L-1) .. L-1
};

// For row (head h, query i): s[j] += sum_c pq[i, h, c] * P[h, c, j - i + L - 1]; then softmax over j (float). P is
// the layer's projected relative-position table, built at load. One threadgroup per row.
kernel void pos_softmax(device half* s [[buffer(0)]], device const half* y [[buffer(1)]], device const float* P [[buffer(2)]],
                        constant AttnArgs& a [[buffer(3)]], uint row [[threadgroup_position_in_grid]],
                        ushort lid [[thread_index_in_threadgroup]], ushort sz [[threads_per_threadgroup]]) {
    threadgroup float red[32];
    uint h = row / a.t, i = row % a.t;
    device half* r = s + row * a.t;
    float pq[8];
    for (uint c = 0; c < a.pd; c++) pq[c] = float(y[i * a.ldy + a.pqOffset + h * a.pd + c]);
    const uint L2 = 2 * a.L - 1;
    device const float* Ph = P + h * a.pd * L2 + (a.L - 1) - i;
    float m = -INFINITY;
    for (uint j = lid; j < a.t; j += sz) {
        float v = float(r[j]);
        for (uint c = 0; c < a.pd; c++) v += pq[c] * Ph[c * L2 + j];
        r[j] = half(v);
        m = max(m, v);
    }
    m = simd_max(m);
    if (lid % 32 == 0) red[lid / 32] = m;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    m = red[0];
    for (uint w = 1; w < (sz + 31) / 32; w++) m = max(m, red[w]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float sum = 0;
    for (uint j = lid; j < a.t; j += sz) sum += exp(float(r[j]) - m);
    sum = simd_sum(sum);
    if (lid % 32 == 0) red[lid / 32] = sum;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    sum = 0;
    for (uint w = 0; w < (sz + 31) / 32; w++) sum += red[w];
    float inv = 1.0f / sum;
    for (uint j = lid; j < a.t; j += sz) r[j] = half(exp(float(r[j]) - m) * inv);
}

// ------------------------------------------------------------------------------------------------ elementwise

// xs[i, c] = z[i, hid + c] * tanh(z[i, c]) (the nonlinear attention's input), z row stride 3 * hid
kernel void tanh_mul(device const half* z [[buffer(0)]], device half* xs [[buffer(1)]], constant uint2& th [[buffer(2)]],
                     uint2 p [[thread_position_in_grid]]) {
    uint c = p.x, i = p.y, hid = th.y;
    if (c >= hid || i >= th.x) return;
    device const half* zr = z + i * 3 * hid;
    xs[i * hid + c] = half(float(zr[hid + c]) * tanh(float(zr[c])));
}

struct ConvModArgs {
    uint t, d, k;
};

// The convolution module's middle: g = z[:, :d] * sigmoid(z[:, d:]) (z row stride 2d), the causal part over k/2 + 1
// taps (zero before the start) + the chunkwise part centred over k taps (zero outside) times the edge scales
// (1 + L[c, i] for the first k frames + R[c, i - (t - k)] for the last k), then SwooshR.
kernel void conv_module(device const half* z [[buffer(0)]], device const float* cw [[buffer(1)]], device const float* cb [[buffer(2)]],
                        device const float* kw [[buffer(3)]], device const float* kb [[buffer(4)]], device const float* edgeL [[buffer(5)]],
                        device const float* edgeR [[buffer(6)]], device half* y [[buffer(7)]], constant ConvModArgs& a [[buffer(8)]],
                        uint2 p [[thread_position_in_grid]]) {
    uint c = p.x, i = p.y, d = a.d, k = a.k, t = a.t;
    if (c >= d || i >= t) return;
    int lp = int(k / 2), half_ = lp + 1;
    float causal = cb[c], chunk = kb[c];
    for (int u = 0; u < int(k); u++) {
        int s = int(i) + u - lp;
        if (s < 0 || s >= int(t)) continue;
        float g = float(z[s * 2 * d + c]) * sigm(float(z[s * 2 * d + d + c]));
        if (u < half_) causal += cw[c * half_ + u] * g;
        chunk += kw[c * k + u] * g;
    }
    float e = 1.0f;
    if (t < k) {
        e += edgeL[c * k + i] + edgeR[c * k + (k - t + i)];
    } else {
        if (i < k) e += edgeL[c * k + i];
        if (i >= t - k) e += edgeR[c * k + (i - (t - k))];
    }
    y[i * d + c] = half(swoosh_r(causal + chunk * e));
}

// x = orig + (x - orig) * s[c]
kernel void bypass(device half* x [[buffer(0)]], device const half* orig [[buffer(1)]], device const float* s [[buffer(2)]],
                   constant uint2& td [[buffer(3)]], uint2 p [[thread_position_in_grid]]) {
    uint c = p.x, i = p.y;
    if (c >= td.y || i >= td.x) return;
    uint e = i * td.y + c;
    float o = float(orig[e]);
    x[e] = half(o + (float(x[e]) - o) * s[c]);
}

// A Linear weight (n x k) from the .tzf's codes to fp16, as TZFTensors.dequantF16: row r's codes at codes + r * row
// (int8: a byte each; int4: two a byte, low nibble first, value - 8), one scale per group of `group` along the row
// (fp16 or fp32, at scales + (r * row / group + c / group) * size). The offsets need not be aligned: bytes only.
struct DqArgs { uint n, k, row, group, bits, f16s, codes, scales; };
kernel void dequant_w(device const uchar* f [[buffer(0)]], device half* dst [[buffer(1)]], constant DqArgs& a [[buffer(2)]],
                      uint2 gid [[thread_position_in_grid]]) {
    uint c = gid.x * 4, r = gid.y;
    if (r >= a.n || c >= a.k) return;
    uint si = r * (a.row / a.group) + c / a.group; // 4 values never straddle a group (group % 4 == 0)
    float scale;
    if (a.f16s) {
        uint o = a.scales + si * 2;
        scale = float(as_type<half>(ushort(f[o] | (f[o + 1] << 8))));
    } else {
        uint o = a.scales + si * 4;
        scale = as_type<float>(uint(f[o]) | (uint(f[o + 1]) << 8) | (uint(f[o + 2]) << 16) | (uint(f[o + 3]) << 24));
    }
    uint i = r * a.row + c;
    device half* d = dst + r * a.k + c;
    for (uint j = 0; j < 4 && c + j < a.k; j++) {
        float v;
        if (a.bits == 8) {
            v = float(as_type<char>(f[a.codes + i + j]));
        } else {
            uchar b = f[a.codes + (i + j) / 2];
            v = float(int(((i + j) & 1) ? (b >> 4) : (b & 15)) - 8);
        }
        d[j] = half(v * scale);
    }
}

// dst[i, dc0 + c] = src[i, sc0 + c] for c < n (0 where sc0 + c >= the source's width): copies, channel conversion
struct CopyArgs { uint t, n, lds, ldd, sc0, dc0, sw; };
kernel void copy_cols(device const half* src [[buffer(0)]], device half* dst [[buffer(1)]], constant CopyArgs& a [[buffer(2)]],
                      uint2 p [[thread_position_in_grid]]) {
    uint c = p.x, i = p.y;
    if (c >= a.n || i >= a.t) return;
    uint sc = a.sc0 + c;
    dst[i * a.ldd + a.dc0 + c] = sc < a.sw ? src[i * a.lds + sc] : half(0);
}

// SimpleDownsample: out[i] = sum_k w[k] x[min(i * ds + k, t - 1)]
struct DownArgs { uint t, d, ds, dt; };
kernel void downsample(device const half* x [[buffer(0)]], device const float* w [[buffer(1)]], device half* y [[buffer(2)]],
                       constant DownArgs& a [[buffer(3)]], uint2 p [[thread_position_in_grid]]) {
    uint c = p.x, i = p.y;
    if (c >= a.d || i >= a.dt) return;
    float s = 0;
    for (uint k = 0; k < a.ds; k++) s += w[k] * float(x[min(i * a.ds + k, a.t - 1) * a.d + c]);
    y[i * a.d + c] = half(s);
}

// x[i] = orig[i] + (y[i / ds] - orig[i]) * combine[c] (upsample by repeat, then the bypass)
kernel void upsample_combine(device half* x [[buffer(0)]], device const half* y [[buffer(1)]], device const float* comb [[buffer(2)]],
                             constant DownArgs& a [[buffer(3)]], uint2 p [[thread_position_in_grid]]) {
    uint c = p.x, i = p.y;
    if (c >= a.d || i >= a.t) return;
    float o = float(x[i * a.d + c]);
    x[i * a.d + c] = half(o + (float(y[(i / a.ds) * a.d + c]) - o) * comb[c]);
}

// the final 2x downsample to float output: out[i, c] = sum_k w[k] full[min(2i + k, t - 1), c]
kernel void out_down(device const half* x [[buffer(0)]], device const float* w [[buffer(1)]], device float* y [[buffer(2)]],
                     constant DownArgs& a [[buffer(3)]], uint2 p [[thread_position_in_grid]]) {
    uint c = p.x, i = p.y;
    if (c >= a.d || i >= a.dt) return;
    float s = 0;
    for (uint k = 0; k < a.ds; k++) s += w[k] * float(x[min(i * a.ds + k, a.t - 1) * a.d + c]);
    y[i * a.d + c] = s;
}
