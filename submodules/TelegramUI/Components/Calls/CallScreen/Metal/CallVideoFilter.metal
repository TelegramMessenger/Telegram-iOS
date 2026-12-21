#include <metal_stdlib>
using namespace metal;

// Call video's adaptive filter: an enlarged video is drawn at screen resolution with AMD FidelityFX CAS's
// contrast-adaptive sharpening (MIT), its taps one input texel apart; a video at or below its size gets an
// anti-aliased resample and no sharpening. The rule that picks the uniforms: CallVideoFilter's CallVideoSharpening.
// Self-contained (metal_stdlib only): CallVideoFilter's host tests compile this file alone.

struct CallVideoFilterUniforms {
    float2 inputSize;
    float enlargement;
    float strength;
    float knob;
    float lobeScale;
    float coringLow;
    float coringHigh;
};

static float3 callVideoFilterMin3(float3 a, float3 b, float3 c) {
    return min(a, min(b, c));
}

static float3 callVideoFilterMax3(float3 a, float3 b, float3 c) {
    return max(a, max(b, c));
}

half4 callVideoFilterSample(texture2d<half> input, float2 uv, constant CallVideoFilterUniforms& u) {
    constexpr sampler s(coord::normalized, address::clamp_to_edge, filter::linear);
    float2 texel = 1.0 / u.inputSize;

    if (u.enlargement < 1.0) {
        // Shown below its size: four bilinear taps a quarter of the output pixel's footprint from its centre.
        float2 d = texel * (0.25 / max(u.enlargement, 0.0625));
        float4 sum = float4(input.sample(s, uv + float2(-d.x, -d.y)));
        sum += float4(input.sample(s, uv + float2(d.x, -d.y)));
        sum += float4(input.sample(s, uv + float2(-d.x, d.y)));
        sum += float4(input.sample(s, uv + float2(d.x, d.y)));
        return half4(sum * 0.25);
    }

    half4 center = input.sample(s, uv);
    float amount = u.strength * u.lobeScale;
    if (amount <= 0.0) {
        return center;
    }

    // The 3x3 neighbourhood one input texel apart, gamma-encoded.
    float3 c = float3(center.rgb);
    float3 n = float3(input.sample(s, uv + float2(0.0, -texel.y)).rgb);
    float3 so = float3(input.sample(s, uv + float2(0.0, texel.y)).rgb);
    float3 w = float3(input.sample(s, uv + float2(-texel.x, 0.0)).rgb);
    float3 e = float3(input.sample(s, uv + float2(texel.x, 0.0)).rgb);
    float3 nw = float3(input.sample(s, uv + float2(-texel.x, -texel.y)).rgb);
    float3 ne = float3(input.sample(s, uv + float2(texel.x, -texel.y)).rgb);
    float3 sw = float3(input.sample(s, uv + float2(-texel.x, texel.y)).rgb);
    float3 se = float3(input.sample(s, uv + float2(texel.x, texel.y)).rgb);

    float3 mnG = min(callVideoFilterMin3(c, n, so), callVideoFilterMin3(w, e, min(min(nw, ne), min(sw, se))));
    float3 mxG = max(callVideoFilterMax3(c, n, so), callVideoFilterMax3(w, e, max(max(nw, ne), max(sw, se))));

    // Noise floor: no sharpening where the neighbourhood's contrast is codec noise or a block edge.
    float3 rangeG = mxG - mnG;
    float range = max(rangeG.r, max(rangeG.g, rangeG.b));
    float coring = smoothstep(u.coringLow, u.coringHigh, range);
    if (coring <= 0.0) {
        return center;
    }

    // Gamma 2.0 approximation of linear light.
    float3 cL = c * c;
    float3 crossL = n * n + so * so + w * w + e * e;
    float3 mn = mnG * mnG;
    float3 mx = mxG * mxG;

    // CAS: the amount falls as the neighbourhood nears black or white, so it cannot clip.
    float3 amp = sqrt(saturate(min(mn, 1.0 - mx) / max(mx, float3(1.0 / 65536.0))));
    float peak = -1.0 / mix(8.0, 5.0, saturate(u.knob));
    float3 weight = amp * peak * coring;
    float3 cas = (cL + weight * crossL) / (1.0 + 4.0 * weight);

    float3 resultL = saturate(cL + amount * (cas - cL));
    return half4(half3(sqrt(resultL)), center.a);
}

struct CallVideoFilterVertexOut {
    float4 position [[position]];
    float2 uv;
};

// As CallScreenShaders' mainVideoVertex: `rect` is the placement in 0...1, `mirror` flips the texture coordinates.
vertex CallVideoFilterVertexOut callVideoAdaptiveVertex(
    const device float4 &rect [[ buffer(0) ]],
    const device uint2 &mirror [[ buffer(1) ]],
    unsigned int vid [[ vertex_id ]]
) {
    const float2 quadVertices[6] = {
        float2(0.0, 0.0),
        float2(1.0, 0.0),
        float2(0.0, 1.0),
        float2(1.0, 0.0),
        float2(0.0, 1.0),
        float2(1.0, 1.0)
    };
    float2 quadVertex = quadVertices[vid];

    CallVideoFilterVertexOut out;
    out.position = float4(rect.x + quadVertex.x * rect.z, rect.y + quadVertex.y * rect.w, 0.0, 1.0);
    out.position.x = -1.0 + out.position.x * 2.0;
    out.position.y = -1.0 + out.position.y * 2.0;

    out.uv = float2(quadVertex.x, 1.0 - quadVertex.y);
    if (mirror.x == 1) {
        out.uv.x = 1.0 - out.uv.x;
    }
    if (mirror.y == 1) {
        out.uv.y = 1.0 - out.uv.y;
    }
    return out;
}

fragment half4 callVideoAdaptiveFragment(
    CallVideoFilterVertexOut in [[stage_in]],
    texture2d<half> input [[ texture(0) ]],
    constant CallVideoFilterUniforms &u [[ buffer(0) ]]
) {
    return callVideoFilterSample(input, in.uv, u);
}

// The same filter as a kernel, for the host tests: one thread per output pixel.
kernel void callVideoAdaptiveFilterKernel(
    texture2d<half, access::sample> input [[ texture(0) ]],
    texture2d<half, access::write> output [[ texture(1) ]],
    constant CallVideoFilterUniforms &u [[ buffer(0) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    if (gid.x >= output.get_width() || gid.y >= output.get_height()) {
        return;
    }
    float2 uv = (float2(gid) + 0.5) / float2(output.get_width(), output.get_height());
    output.write(callVideoFilterSample(input, uv, u), gid);
}
