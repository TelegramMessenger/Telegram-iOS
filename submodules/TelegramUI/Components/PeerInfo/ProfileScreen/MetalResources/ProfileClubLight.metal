#include <metal_stdlib>
using namespace metal;

// The night club (slice 8c, F §2.7): the prototype's `liquid::club` / `clubLight` (`Blob.metal:805-843`). Over the
// backdrop, under the gifts and the photo: the backdrop dims by `club · (0.5 − 0.14 · bass)` (the alpha), each drop throws
// a pool of its colour 2.6 times its radius wide, and on the beat the drops' mixed colour flashes behind the avatar.
// Premultiplied: the light adds, the alpha darkens what is under it.

struct ProfileClubRasterizerData {
    float4 position [[position]];
    float2 localPosition;
};

constant static float2 profileClubQuadVertices[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

vertex ProfileClubRasterizerData profileClubVertex(
    constant float4 &rect [[buffer(0)]],
    constant float2 &resolution [[buffer(1)]],
    uint vertexID [[vertex_id]]
) {
    float2 quadVertex = profileClubQuadVertices[vertexID];
    ProfileClubRasterizerData out;
    float2 position = rect.xy + quadVertex * rect.zw;
    out.position = float4(-1.0 + position.x * 2.0, -1.0 + position.y * 2.0, 0.0, 1.0);
    out.localPosition = float2(quadVertex.x, 1.0 - quadVertex.y) * resolution;
    return out;
}

/// `avatar`: the avatar's centre (points, in the layer), its radius, `club`. `music`: the beat, the bass, pixels per point.
/// `fallback`: the flash's colour without gifts. `drops`: seven numbers a drop (x, y, radius, r, g, b, glow).
struct ProfileClubParams {
    float4 avatar;
    float4 music;
    float4 fallback;
};

fragment half4 profileClubFragment(
    ProfileClubRasterizerData in [[stage_in]],
    constant ProfileClubParams &params [[buffer(0)]],
    constant float *drops [[buffer(1)]],
    constant int &count [[buffer(2)]]
) {
    float2 screen = in.localPosition / params.music.z;
    float club = params.avatar.w;
    float beat = params.music.x;
    float bass = params.music.y;
    // Half dark; a third less on the bass.
    float dim = club * (0.5 - 0.14 * bass);
    float3 light = float3(0.0);
    float3 mixed = float3(0.0);
    float total = 0.0;
    for (int i = 0; i + 6 < count; i += 7) {
        float2 p = float2(drops[i], drops[i + 1]);
        float rr = drops[i + 2];
        if (rr < 0.5) {
            continue;
        }
        float3 tint = float3(drops[i + 3], drops[i + 4], drops[i + 5]);
        mixed += tint;
        total += 1.0;
        float reach = rr * 2.6;
        float far = distance_squared(screen, p);
        if (far > 9.0 * reach * reach) {
            continue;
        }
        float lit = drops[i + 6];
        light += tint * exp(-far / (reach * reach)) * (0.1 + 0.32 * lit);
    }
    mixed = total > 0.0 ? mixed / total : params.fallback.rgb;
    float r = distance(screen, params.avatar.xy) / max(params.avatar.z, 1.0);
    if (beat > 0.001 && r < 8.0) {
        light += mixed * exp(-r * r * 0.2) * 0.22 * beat;
    }
    float3 color = light * club;
#if defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__)
    uint2 pixel = uint2(in.localPosition);
    uint hash = (pixel.x * 0x8da6b343u) ^ (pixel.y * 0xd8163841u);
    hash ^= hash >> 16;
    hash *= 0x7feb352du;
    hash ^= hash >> 15;
    float noise = float(hash & 65535u) * (1.0 / 65536.0) - 0.5;
    color = max(color + noise / 255.0, 0.0);
#endif
    return half4(half3(color), half(dim));
}
