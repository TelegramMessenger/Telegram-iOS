#include <metal_stdlib>
using namespace metal;

struct ProfileSuctionRasterizerData {
    float4 position [[position]];
    float2 localPosition;
};

constant static float2 profileSuctionQuadVertices[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

vertex ProfileSuctionRasterizerData profileSuctionVertex(
    constant float4 &rect [[buffer(0)]],
    constant float2 &resolution [[buffer(1)]],
    uint vertexID [[vertex_id]]
) {
    float2 quadVertex = profileSuctionQuadVertices[vertexID];

    ProfileSuctionRasterizerData out;
    float2 position = rect.xy + quadVertex * rect.zw;
    out.position = float4(-1.0 + position.x * 2.0, -1.0 + position.y * 2.0, 0.0, 1.0);
    out.localPosition = float2(quadVertex.x, 1.0 - quadVertex.y) * resolution;
    return out;
}

/// The avatar drawn into the Dynamic Island (F §3.7; the prototype's `islandSuction`, rewritten to draw over the live
/// photo instead of sampling it). The island's capsule and the avatar's circle are joined by a smooth minimum of their
/// distances, so the circle reaches for the island and a bridge forms. Black covers the bridge and the island; over the
/// photo it darkens by `max(dark, near)`, where `near` is a 36 pt gradient from the island. The result is premultiplied
/// black: `shape · (1 − inPhoto · (1 − max(dark, near)))`, which over the photo gives the prototype's
/// `photo · (1 − max(dark, near))`.
///
/// `island`: x, y, width, height in points; `avatar`: centre x, centre y, half side, corner radius (the half side for a
/// circle; a forum's rounded square, as today's island mask `ForumAvatarMask`); `params`: the softness `k` in points,
/// `dark`, `edge`, and pixels per point.
fragment half4 profileSuctionFragment(
    ProfileSuctionRasterizerData in [[stage_in]],
    constant float4 &island [[buffer(0)]],
    constant float4 &avatar [[buffer(1)]],
    constant float4 &params [[buffer(2)]]
) {
    float pixel = params.w;
    float2 p = in.localPosition / pixel;

    float2 ic = island.xy + island.zw * 0.5;
    float2 ih = island.zw * 0.5;
    float ir = min(ih.x, ih.y);
    float2 q = abs(p - ic) - (ih - ir);
    float dIsland = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - ir;

    // A rounded square of half side `z` and corner `w`: the circle when `w` is `z`.
    float corner = clamp(avatar.w, 0.0, avatar.z);
    float2 qa = abs(p - avatar.xy) - (avatar.z - corner);
    float dAvatar = length(max(qa, 0.0)) + min(max(qa.x, qa.y), 0.0) - corner;

    float kk = max(params.x, 0.001);
    float h = saturate(0.5 + 0.5 * (dAvatar - dIsland) / kk);
    float d = mix(dAvatar, dIsland, h) - kk * h * (1.0 - h);
    float shape = saturate(0.5 - d * pixel);
    if (shape <= 0.0) {
        return half4(0.0);
    }
    float inPhoto = saturate(0.5 - dAvatar * pixel / 1.5);
    float near = (1.0 - smoothstep(0.0, 36.0, max(dIsland, 0.0))) * params.z;
    float a = shape * (1.0 - inPhoto * (1.0 - max(params.y, near)));
    return half4(0.0, 0.0, 0.0, half(a));
}
