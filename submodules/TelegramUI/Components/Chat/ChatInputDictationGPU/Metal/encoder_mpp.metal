#include <metal_stdlib>
#include <metal_tensor>
#include <MetalPerformancePrimitives/MetalPerformancePrimitives.h>
using namespace metal;
using namespace mpp::tensor_ops;

// The encoder's GEMMs on Metal 4's matmul2d (MetalPerformancePrimitives), which uses the GPU's matrix hardware where
// it has some: C = epilogue(A (M x K) op(B)); v = acc (+ bias[n]); v = act(v); v *= D[m, n]; C = v (+ C). Tensors are
// built in place over the buffers (tensor_inline): extents (columns, rows), strides (1, row stride). One TM x TN tile
// per threadgroup of 4 simdgroups; batch = grid z.

static inline float softplus(float v) { return max(v, 0.0f) + log(1.0f + exp(-fabs(v))); }
static inline float swoosh_l(float v) { return softplus(v - 4.0f) - 0.08f * v - 0.035f; }
static inline float swoosh_r(float v) { return softplus(v - 1.0f) - 0.08f * v - 0.313261687f; }
// tinylid's GELU, 0.5 x (1 + erf(x / sqrt 2)), with its erf (Abramowitz-Stegun 7.1.26, |err| < 1.5e-7): MSL has no erf.
static inline float gelu_as(float x) {
    float z = x * 0.70710678118654752f;
    float t = 1.0f / (1.0f + 0.3275911f * fabs(z));
    float poly = t * (0.2548296f + t * (-0.28449674f + t * (1.4214137f + t * (-1.453152f + t * 1.0614054f))));
    float e = 1.0f - poly * exp(-z * z);
    return 0.5f * x * (1.0f + (z < 0.0f ? -e : e));
}

struct GemmArgs {
    uint M, N, K;
    uint lda, ldb, ldc, ldd;  // row strides (elements)
    uint sa, sb, sc;          // batch strides (elements)
    uint act;                 // 0 none, 1 SwooshL, 2 SwooshR, 3 GELU (tinylid's)
    uint hasBias, accumulate, hasMul;
};
struct Gemm64Args {
    GemmArgs g;
    uint vec;  // unused here (the layout the encoder writes)
};

template <bool BT, int TM, int TN>
static void gemmx_impl(device half* A, device half* B, device half* C, device const half* bias, device const half* D,
                       constant Gemm64Args& ga, uint3 tg) {
    constant GemmArgs& g = ga.g;
    A += tg.z * g.sa;
    B += tg.z * g.sb;
    C += tg.z * g.sc;
    using TA = tensor<device half, dextents<int32_t, 2>, tensor_inline>;
    TA tA(A, dextents<int32_t, 2>(g.K, g.M), array<int32_t, 2>{1, int32_t(g.lda)});
    // B: N x K (a weight, BT) has extents (K, N); K x N has extents (N, K)
    TA tB = BT ? TA(B, dextents<int32_t, 2>(g.K, g.N), array<int32_t, 2>{1, int32_t(g.ldb)})
               : TA(B, dextents<int32_t, 2>(g.N, g.K), array<int32_t, 2>{1, int32_t(g.ldb)});
    constexpr auto desc = matmul2d_descriptor(TM, TN, static_cast<int>(dynamic_extent), false, BT, false);
    matmul2d<desc, execution_simdgroups<4>> op;
    const int m0 = int(tg.y) * TM, n0 = int(tg.x) * TN;
    auto mA = tA.slice(0, m0);
    auto mB = BT ? tB.slice(0, n0) : tB.slice(n0, 0);
    auto cT = op.template get_destination_cooperative_tensor<decltype(mA), decltype(mB), float>();
    _Pragma("clang loop unroll(full)")
    for (uint16_t i = 0; i < cT.get_capacity(); ++i) {
        if (cT.is_valid_element(i)) cT[i] = 0;
    }
    op.run(mA, mB, cT);
    _Pragma("clang loop unroll(full)")
    for (uint16_t i = 0; i < cT.get_capacity(); ++i) {
        if (!cT.is_valid_element(i)) continue;
        auto idx = cT.get_multidimensional_index(i);  // (n, m) in the tile
        uint cc = uint(n0 + idx[0]), cr = uint(m0 + idx[1]);
        if (cr >= g.M || cc >= g.N) continue;
        float v = cT[i];
        if (g.hasBias) v += float(bias[cc]);
        if (g.act == 1) v = swoosh_l(v); else if (g.act == 2) v = swoosh_r(v); else if (g.act == 3) v = gelu_as(v);
        if (g.hasMul) v *= float(D[cr * g.ldd + cc]);
        if (g.accumulate) v += float(C[cr * g.ldc + cc]);
        C[cr * g.ldc + cc] = half(v);
    }
}

#define GEMMX(NAME, BTV, TMV, TNV) \
kernel void NAME(device half* A [[buffer(0)]], device half* B [[buffer(1)]], device half* C [[buffer(2)]], \
                 device const half* bias [[buffer(3)]], device const half* D [[buffer(4)]], constant Gemm64Args& g [[buffer(5)]], \
                 uint3 tg [[threadgroup_position_in_grid]]) { \
    gemmx_impl<BTV, TMV, TNV>(A, B, C, bias, D, g, tg); \
}
// 64 x 32 tiles for long products (M >= 4096 rows), 32 x 32 otherwise
GEMMX(gemmx_nt, true, 64, 32)
GEMMX(gemmx_nn, false, 64, 32)
GEMMX(gemmx32_nt, true, 32, 32)
GEMMX(gemmx32_nn, false, 32, 32)
