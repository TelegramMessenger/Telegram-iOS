#include <metal_stdlib>
using namespace metal;

// tinylid's classifier (a Whisper-tiny encoder, third-party/tinylid/tinylid/src/lib.rs) as Metal kernels: everything
// but the GEMMs (encoder_mpp.metal, GELU as its epilogue's act 3). Activations half, row-major (frames x channels);
// statistics and exponentials in float.

struct LayerNormArgs {
    uint rows, d;
    float eps;
};

// Sums a value over the threadgroup (up to 1024 threads: 32 simdgroups) into every thread.
static inline float threadgroup_sum(float v, threadgroup float* scratch, uint tid, uint simd_lane, uint simd_group, uint groups) {
    v = simd_sum(v);
    if (simd_lane == 0) scratch[simd_group] = v;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float total = 0.0f;
    for (uint i = 0; i < groups; ++i) total += scratch[i];
    threadgroup_barrier(mem_flags::mem_threadgroup);
    return total;
}

static inline float threadgroup_max(float v, threadgroup float* scratch, uint tid, uint simd_lane, uint simd_group, uint groups) {
    v = simd_max(v);
    if (simd_lane == 0) scratch[simd_group] = v;
    threadgroup_barrier(mem_flags::mem_threadgroup);
    float top = -INFINITY;
    for (uint i = 0; i < groups; ++i) top = max(top, scratch[i]);
    threadgroup_barrier(mem_flags::mem_threadgroup);
    return top;
}

// LayerNorm (tinylid's: the row's mean and variance, eps) of each row of x into y, with weight w and bias b; one
// threadgroup per row.
kernel void layer_norm(device const half* x [[buffer(0)]], device half* y [[buffer(1)]],
                       device const float* w [[buffer(2)]], device const float* b [[buffer(3)]],
                       constant LayerNormArgs& a [[buffer(4)]],
                       uint row [[threadgroup_position_in_grid]], uint tid [[thread_position_in_threadgroup]],
                       uint count [[threads_per_threadgroup]], uint simd_lane [[thread_index_in_simdgroup]],
                       uint simd_group [[simdgroup_index_in_threadgroup]], uint groups [[simdgroups_per_threadgroup]]) {
    threadgroup float scratch[32];
    if (row >= a.rows) return;
    device const half* r = x + row * a.d;
    float sum = 0.0f;
    for (uint c = tid; c < a.d; c += count) sum += float(r[c]);
    float mean = threadgroup_sum(sum, scratch, tid, simd_lane, simd_group, groups) / float(a.d);
    float squares = 0.0f;
    for (uint c = tid; c < a.d; c += count) {
        float v = float(r[c]) - mean;
        squares += v * v;
    }
    float inverse = rsqrt(threadgroup_sum(squares, scratch, tid, simd_lane, simd_group, groups) / float(a.d) + a.eps);
    device half* out = y + row * a.d;
    for (uint c = tid; c < a.d; c += count) out[c] = half((float(r[c]) - mean) * inverse * w[c] + b[c]);
}

struct SoftmaxArgs {
    uint rows, cols;
};

// Softmax of each row of x, in place (attention scores); one threadgroup per row.
kernel void row_softmax(device half* x [[buffer(0)]], constant SoftmaxArgs& a [[buffer(1)]],
                        uint row [[threadgroup_position_in_grid]], uint tid [[thread_position_in_threadgroup]],
                        uint count [[threads_per_threadgroup]], uint simd_lane [[thread_index_in_simdgroup]],
                        uint simd_group [[simdgroup_index_in_threadgroup]], uint groups [[simdgroups_per_threadgroup]]) {
    threadgroup float scratch[32];
    if (row >= a.rows) return;
    device half* r = x + row * a.cols;
    float top = -INFINITY;
    for (uint c = tid; c < a.cols; c += count) top = max(top, float(r[c]));
    top = threadgroup_max(top, scratch, tid, simd_lane, simd_group, groups);
    float sum = 0.0f;
    for (uint c = tid; c < a.cols; c += count) sum += exp(float(r[c]) - top);
    float inverse = 1.0f / threadgroup_sum(sum, scratch, tid, simd_lane, simd_group, groups);
    for (uint c = tid; c < a.cols; c += count) r[c] = half(exp(float(r[c]) - top) * inverse);
}

struct Im2colArgs {
    uint frames, ch, outFrames, stride;
};

// A k = 3, pad 1 convolution's columns over time-major x (frames x ch): col[t][c * 3 + j] = x[t * stride + j - 1][c],
// zero outside, as tinylid's im2col orders them ([channel][tap]). One thread per column element.
kernel void im2col1d(device const half* x [[buffer(0)]], device half* col [[buffer(1)]],
                     constant Im2colArgs& a [[buffer(2)]], uint2 gid [[thread_position_in_grid]]) {
    uint k = gid.x, t = gid.y;
    if (k >= a.ch * 3 || t >= a.outFrames) return;
    uint c = k / 3, j = k % 3;
    int source = int(t * a.stride + j) - 1;
    half v = (source >= 0 && source < int(a.frames)) ? x[uint(source) * a.ch + c] : half(0.0h);
    col[t * a.ch * 3 + k] = v;
}
