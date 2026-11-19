#include <metal_stdlib>
using namespace metal;

// A gift's glass drop (slice 8a, F §2.8, §6.2): the prototype's `Blob.metal` (`liquid::drop`, `smoke`, `stars`,
// `glassWindow`'s drop terms, `glassFront`), ported without the lens: the body is drawn over the scene as it is,
// unrefracted (spec §2.5). The gift's sticker is a layer of its own between the body and the front, so the body carries
// the stars behind the gift and the front those before it. Both write premultiplied colour.

struct ProfileGiftDropRasterizerData {
    float4 position [[position]];
    float2 localPosition;
};

constant static float2 profileGiftDropQuadVertices[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

vertex ProfileGiftDropRasterizerData profileGiftDropVertex(
    constant float4 &rect [[buffer(0)]],
    constant float2 &resolution [[buffer(1)]],
    uint vertexID [[vertex_id]]
) {
    float2 quadVertex = profileGiftDropQuadVertices[vertexID];
    ProfileGiftDropRasterizerData out;
    float2 position = rect.xy + quadVertex * rect.zw;
    out.position = float4(-1.0 + position.x * 2.0, -1.0 + position.y * 2.0, 0.0, 1.0);
    out.localPosition = float2(quadVertex.x, 1.0 - quadVertex.y) * resolution;
    return out;
}

/// `geometry`: the drop's centre in the layer (points), radius, pixels per point. `motion`: time, the flow's phase, the
/// edge's wobble, the shade behind the avatar. `pullSquash`: the liquid's pull, a neighbour's dent. `tint`: the gift's
/// colour, `fill` (1, up to 2.2 held). `extra`: glow, whether the atlas has the symbol.
struct ProfileGiftDropParams {
    float4 geometry;
    float4 motion;
    float4 pullSquash;
    float4 tint;
    float4 extra;
};

namespace profileGift {

float hash(float2 p) {
    p = fract(p * float2(123.34, 456.21));
    p += dot(p, p + 45.32);
    return fract(p.x * p.y);
}

float noise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    return mix(mix(hash(i), hash(i + float2(1, 0)), u.x), mix(hash(i + float2(0, 1)), hash(i + float2(1, 1)), u.x), u.y);
}

float fbm(float2 p) {
    float sum = 0.0;
    float amp = 0.5;
    const float2x2 turn = float2x2(1.6, 1.2, -1.2, 1.6);
    for (int k = 0; k < 3; k++) {
        sum += amp * noise(p);
        p = turn * p + float2(1.7, 9.2);
        amp *= 0.5;
    }
    return sum;
}

/// The edge's breathing by angle (`Blob.metal:62-68`).
float edge(float a, float phase, float wobble) {
    float k = 0.050 * sin(2.0 * a + 0.90 * phase)
            + 0.032 * sin(3.0 * a - 1.30 * phase + 1.0)
            + 0.008 * sin(4.0 * a + 1.70 * phase + 2.0);
    return 1.0 + wobble * k;
}

struct Drop {
    float2 p;
    float d;
    float rho;
    float r;
    float follow;
    float2 side;
    float stretch;
};

/// The drop's shape at a point (`liquid::drop`, `Blob.metal:200-243`): stretched along the pull, a neighbour's dent, the
/// breathing edge; the distance to the edge in screen points, so the rim stays a pixel however it is pulled.
Drop drop(float2 q, float radius, float flow, float wobble, float2 pull, float2 squash) {
    Drop s;
    float pullLength = length(pull);
    float2 way = pullLength > 0.01 ? pull / pullLength : float2(1.0, 0.0);
    s.side = float2(-way.y, way.x);
    s.stretch = min(pullLength / radius, 0.8);
    s.follow = 0.45;
    float st = s.stretch;
    float along = 1.0 + 0.7 * st;
    float across = 1.0 + 0.3 * st;
    float u = (dot(q, way) - s.follow * pullLength) / radius;
    float ur = u / along;
    ur -= 0.12 * st * ur * ur;
    float vr = dot(q, s.side) / radius * across;
    s.p = (ur * way + vr * s.side) * radius;
    float ju = (1.0 - 0.24 * st * ur) / along;
    float jv = across;
    float dent = length(squash);
    if (dent > 0.001) {
        float2 toward = squash / dent;
        float bumpAlong = dot(s.p, toward) / radius;
        float bump = smoothstep(0.2, 1.0, bumpAlong);
        s.p += toward * radius * dent * (1.6 * bump) - s.p * dent * 0.25;
    }
    float len = length(s.p);
    s.r = radius * edge(atan2(s.p.y, s.p.x), flow, wobble);
    float2 n = len > 1e-3 ? s.p / len : float2(0.0, -1.0);
    float grad = max(length(float2(dot(n, way) * ju, dot(n, s.side) * jv)), 0.3);
    s.d = (len - s.r) / grad;
    s.rho = saturate(len / s.r);
    return s;
}

float edgeCoverage(float distance) {
    float width = max(fwidth(distance), 1e-4);
    return 1.0 - smoothstep(-width, width, distance);
}

/// The haze at a point: how much, and its shade (`liquid::smoke`).
float smoke(float2 p, float radius, float flow, float rho, float3 tint, thread float3 &color) {
    float2 uv = p / radius;
    float drift = flow * 0.35;
    float2 warp = float2(fbm(uv * 1.7 + float2(0.0, drift)), fbm(uv * 1.7 + float2(5.2, -drift)));
    float cloud = smoothstep(0.35, 0.80, fbm(uv * 2.2 + warp * 1.5 - drift * 0.6));
    color = mix(tint, mix(tint, float3(1.0), 0.18), warp.y);
    float rim = smoothstep(0.30, 1.0, rho);
    return saturate(pow(rim, 1.6) * 0.75 + cloud * (0.30 + 0.45 * rho));
}

/// The snow globe's stars, behind or before the gift (`liquid::stars`): the symbol's white silhouette from the atlas (64,
/// 32 and 16 px levels in a row, 2 px apart) over a soft halo of the gift's colour.
void stars(float2 e, constant float *data, int count, texture2d<half> icon, float hasIcon, float3 tint, float scale, int layer, thread float4 &out) {
    constexpr sampler tex(filter::linear, address::clamp_to_edge);
    out = float4(0.0);
    for (int i = 0; i + 7 < count; i += 8) {
        if ((data[i + 7] > 0.5 ? 1 : 0) != layer) {
            continue;
        }
        float size = data[i + 2];
        float2 d = e - float2(data[i], data[i + 1]);
        float reach = size * 1.3;
        if (abs(d.x) > reach || abs(d.y) > reach) {
            continue;
        }
        float h = saturate(1.0 - length(d) / reach);
        float haloA = data[i + 6] * h * h;
        float cs = data[i + 3];
        float sn = data[i + 4];
        float2 local = float2(cs * d.x + sn * d.y, -sn * d.x + cs * d.y) / size + 0.5;
        float iconA = 0.0;
        if (hasIcon > 0.5 && all(local > 0.0) && all(local < 1.0)) {
            float px = size * scale;
            float levelSize = px > 32.0 ? 64.0 : (px > 16.0 ? 32.0 : 16.0);
            float levelX = px > 32.0 ? 0.0 : (px > 16.0 ? 66.0 : 100.0);
            float2 texel = 0.5 + local * (levelSize - 1.0);
            float2 uv = float2((levelX + texel.x) / 118.0, texel.y / 64.0);
            iconA = float(icon.sample(tex, uv).a) * data[i + 5];
        }
        float4 star = float4(tint * haloA, haloA);
        star = float4(iconA) + star * (1.0 - iconA);
        out = star + out * (1.0 - star.a);
    }
}

}  // namespace profileGift

/// The drop's body: the haze over the scene as it is, the shade behind the avatar, the glow, the halo, and the stars
/// behind the gift (`glassWindow`'s drop terms, `Blob.metal:945-998`, without the lens).
fragment half4 profileGiftDropBodyFragment(
    ProfileGiftDropRasterizerData in [[stage_in]],
    constant ProfileGiftDropParams &params [[buffer(0)]],
    constant float *starData [[buffer(1)]],
    constant int &starCount [[buffer(2)]],
    texture2d<half> icon [[texture(0)]]
) {
    float scale = params.geometry.w;
    float2 q = in.localPosition / scale - params.geometry.xy;
    float radius = params.geometry.z;
    float time = params.motion.x;
    float flow = params.motion.y;
    float wobble = params.motion.z;
    float dim = params.motion.w;
    float2 pull = params.pullSquash.xy;
    float2 squash = params.pullSquash.zw;
    float3 tint = params.tint.rgb;
    float fill = params.tint.w;
    float glow = params.extra.x;

    profileGift::Drop s = profileGift::drop(q, radius, flow, wobble, pull, squash);
    float inside = profileGift::edgeCoverage(s.d);
    float haloWidth = clamp(radius * 0.12, 2.0, 4.5);
    if (s.d > haloWidth * 5.0) {
        return half4(0.0);
    }
    float halo = exp(-max(s.d, 0.0) / (haloWidth * (1.0 + 1.2 * glow))) * (0.18 + 0.18 * glow) * (1.0 - inside);
#if defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__)
    halo *= 1.0 - smoothstep(haloWidth * 3.0, haloWidth * 5.0, s.d);
#endif
    if (inside <= 0.0) {
        return half4(half3(tint * halo), half(halo));
    }
    float rho = s.rho;
    float3 smokeColor;
    float amount = profileGift::smoke(s.p, radius, flow, rho, tint, smokeColor);
    // The scene behind mixed towards the smoke, then shaded behind the avatar, as an overlay over the scene.
    float a = min(amount * 0.9 * fill, 0.95);
    float3 color = smokeColor * a * (1.0 - dim);
    float alpha = 1.0 - (1.0 - a) * (1.0 - dim);
    // The liquid glows with its own colour, thicker at the middle.
    color += smokeColor * glow * (0.07 + 0.11 * (1.0 - rho * rho));

    // The stars behind the gift: they float with the gift, as its middle does (`glassFront`, `Blob.metal:395-405`).
    float2 e = q - pull * s.follow;
    e += s.side * dot(e, s.side) * 0.1 * s.stretch;
    e *= 0.98 + 0.02 * rho * rho;
    e += float2(sin(s.p.y / radius * 2.8 + time * 1.1), cos(s.p.x / radius * 2.5 + time * 0.9)) * radius * 0.01;
    float4 back;
    profileGift::stars(e, starData, starCount, icon, params.extra.y, tint, scale, 0, back);
    // The smoke before the gift veils them a little.
    float veil = min(amount * 0.45 * fill, 0.7);
    back.rgb = mix(back.rgb, smokeColor * back.a, veil);
    color = back.rgb + color * (1.0 - back.a);
    alpha = back.a + alpha * (1.0 - back.a);

    float3 bodyColor = color * inside + tint * halo;
    float bodyAlpha = alpha * inside + halo;
#if defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__)
    bodyAlpha = max(bodyAlpha, max(bodyColor.r, max(bodyColor.g, bodyColor.b)));
#endif
    return half4(half3(bodyColor), half(bodyAlpha));
}

/// The drop's front, over the gift's sticker: the stars before the gift, the glass in points (a thin rim lit from the top
/// left, the groove under it, the glint, the oval specular, the bounce, the fresnel), the shade below and the glow
/// (`glassFront`, `Blob.metal:377-484`, without the gift's texture).
fragment half4 profileGiftDropFrontFragment(
    ProfileGiftDropRasterizerData in [[stage_in]],
    constant ProfileGiftDropParams &params [[buffer(0)]],
    constant float *starData [[buffer(1)]],
    constant int &starCount [[buffer(2)]],
    texture2d<half> icon [[texture(0)]]
) {
    float scale = params.geometry.w;
    float2 q = in.localPosition / scale - params.geometry.xy;
    float radius = params.geometry.z;
    float time = params.motion.x;
    float flow = params.motion.y;
    float wobble = params.motion.z;
    float dim = params.motion.w;
    float2 pull = params.pullSquash.xy;
    float2 squash = params.pullSquash.zw;
    float3 tint = params.tint.rgb;
    float fill = params.tint.w;
    float glow = params.extra.x;

    profileGift::Drop s = profileGift::drop(q, radius, flow, wobble, pull, squash);
    float inside = profileGift::edgeCoverage(s.d);
    if (inside <= 0.0) {
        return half4(0.0);
    }
    float rho = s.rho;

    float2 e = q - pull * s.follow;
    e += s.side * dot(e, s.side) * 0.1 * s.stretch;
    e *= 0.98 + 0.02 * rho * rho;
    e += float2(sin(s.p.y / radius * 2.8 + time * 1.1), cos(s.p.x / radius * 2.5 + time * 0.9)) * radius * 0.01;
    float4 front;
    profileGift::stars(e, starData, starCount, icon, params.extra.y, tint, scale, 1, front);
    float giftAlpha = front.a;

    float3 smokeColor;
    float amount = profileGift::smoke(s.p, radius, flow, rho, tint, smokeColor);
    float3 body = mix(front.rgb, smokeColor * giftAlpha, min(amount * 0.45 * fill, 0.7));

    float edge = max(-s.d, 0.0);
    float held = saturate(fill - 1.0);
    float2 dir = normalize(s.p + float2(0.0, -1e-4));
    float lit = saturate(dot(dir, normalize(float2(-0.55, -0.83))) * 0.5 + 0.5);
    lit *= lit;
    float width = mix(clamp(radius * 0.06, 1.3, 2.2), 2.0, held);
    float rimMidpoint = width * 0.5;
    float rimProfile = smoothstep(0.0, rimMidpoint, edge) * (1.0 - smoothstep(rimMidpoint, rimMidpoint + width, edge));
    float rim = rimProfile * (0.06 + 0.2 * lit) * (1.0 - 0.35 * held);
    float groove = smoothstep(width * 0.5, width, edge) * (1.0 - smoothstep(width, width * 2.7, edge));
    float glint = smoothstep(width * 0.7, width * 1.3, edge) * (1.0 - smoothstep(width * 1.3, width * 3.0, edge)) * lit * lit * 0.1 * (1.0 - 0.6 * held);
    float2 hq = s.p - float2(-0.42, -0.55) * s.r;
    hq = float2(hq.x * 0.8 + hq.y * 0.6, -hq.x * 0.6 + hq.y * 0.8);
    hq.x /= 1.5;
    float hr = clamp(s.r * 0.1, 1.8, mix(5.0, 3.5, held));
    float spec = exp(-dot(hq, hq) / (hr * hr)) * mix(0.22, 0.14, held);
    float2 bq = s.p - float2(0.42, 0.52) * s.r;
    float br = clamp(s.r * 0.22, 3.0, 10.0);
    float bounce = exp(-dot(bq, bq) / (br * br)) * 0.05;
    float fres = exp(-edge / 5.0) * 0.06 * (1.0 - 0.5 * held);
    float shine = rim + glint + spec + bounce + fres;
    float shade = 0.1 * rho * rho * saturate(dot(dir, float2(0.45, 0.89))) + 0.05 * groove * (1.0 - 0.6 * lit);

    float3 color = (body + shine) * (1.0 - dim);
    color += tint * glow * (0.18 * exp(-rho * rho * 2.5) + 0.04) * (1.0 - 0.7 * giftAlpha);
    float colorAlpha = max(color.r, max(color.g, color.b));
    float alpha = max(colorAlpha, 1.0 - (1.0 - giftAlpha) * (1.0 - shade));
    return half4(half3(color * inside), half(alpha * inside));
}

/// The drops' light on round glass (slice 8a Task 6, F §2.8): the avatar's rim (`avatarRim`, `Blob.metal:606-640`) and a
/// glass button's (`glassGlint`, `:642-684`). A drop nearby lights an arc of the edge on its side in its colour, a thin band
/// at the edge and a soft wash inside. `shape`: the canvas's centre (points), the shape's half sides, its corner radius (a
/// circle: half sides = radius = corner). `drops`: seven numbers a drop (x, y on the canvas, radius, r, g, b, strength).
/// Drawn plus-lighter: the colour, with its brightest channel as alpha.
struct ProfileGiftLightParams {
    float4 shape;
    float4 extra;
};

fragment half4 profileGiftLightFragment(
    ProfileGiftDropRasterizerData in [[stage_in]],
    constant ProfileGiftLightParams &params [[buffer(0)]],
    constant float *drops [[buffer(1)]],
    constant int &count [[buffer(2)]]
) {
    float scale = params.extra.x;
    float isCircle = params.extra.y;
    float2 position = in.localPosition / scale;
    float2 center = params.shape.xy;
    float2 halfSize = params.shape.zw;
    float corner = params.extra.z;
    float2 p = position - center;
    float2 q = abs(p) - halfSize + corner;
    float sd = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;
    float band = exp(-pow((sd + 0.9) / 1.1, 2.0));
    float inner = exp(-max(-sd, 0.0) / 14.0) * (1.0 - smoothstep(-0.6, 0.2, sd));
    if (band < 0.004 && inner < 0.004) {
        return half4(0.0);
    }
    float2 s = float2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
    float2 n;
    if (isCircle > 0.5) {
        n = p / max(length(p), 1e-3);
    } else {
        n = (q.x > 0.0 && q.y > 0.0) ? normalize(q) * s : (q.x > q.y ? float2(s.x, 0.0) : float2(0.0, s.y));
    }
    float3 light = float3(0.0);
    float3 wash = float3(0.0);
    for (int i = 0; i + 6 < count; i += 7) {
        float3 tint = float3(drops[i + 3], drops[i + 4], drops[i + 5]);
        float r = drops[i + 2];
        if (isCircle > 0.5) {
            // The avatar: the arc a drop takes up of its sky, seen from the avatar's middle (`avatarRim`).
            float2 to = float2(drops[i], drops[i + 1]) - center;
            float far = max(length(to), 1.0);
            float gap = max(far - halfSize.x - r, 0.0);
            float near = exp(-gap / 24.0) * drops[i + 6];
            float halfAngle = asin(saturate(r / far)) + 0.5;
            float facing = dot(n, to / far);
            light += tint * smoothstep(cos(halfAngle), 1.0, facing) * near;
            wash += tint * smoothstep(cos(halfAngle + 0.4), 1.0, facing) * near;
        } else {
            // A button: seen from the point of the edge (`glassGlint`).
            float2 to = float2(drops[i], drops[i + 1]) - position;
            float far = max(length(to), 1.0);
            float gap = max(far - r, 0.0);
            float near = exp(-gap / 26.0) * drops[i + 6];
            float halfAngle = asin(saturate(r / far)) + 0.5;
            float facing = dot(n, to / far);
            light += tint * smoothstep(cos(halfAngle), 1.0, facing) * near;
            wash += tint * smoothstep(cos(halfAngle + 0.5), 1.0, facing) * near;
        }
    }
    float3 c = saturate(light) * band * 1.8 + saturate(wash) * inner * 0.4;
#if defined(__ENVIRONMENT_MAC_OS_X_VERSION_MIN_REQUIRED__)
    return half4(half3(c), half(saturate(max(c.r, max(c.g, c.b)))));
#else
    // Pure light, alpha 0: plus-lighter adds the colour alike at rest, and inside the orbit container's group (its fade in
    // the chat's expansion) it still adds instead of covering what is under it by its alpha (the containers' review, I1).
    return half4(half3(c), 0.0h);
#endif
}

/// The drop's lens (slice 8d, the demo's `glassBack`, `Blob.metal:330-338`): the shift of each point's sample of the
/// backdrop, for the `displacementMap` filter, encoded as the voice-recording blob's (`LiquidGlassShapes.metal`): red and
/// green `0.5 − 0.5·shift/amount`, 0.5 meaning none. The middle magnifies, towards the rim the backdrop is pulled in from
/// further out and squeezed into a ring, and the liquid sways it a little. `extra.z`: the filter's amount (points);
/// `tint.w`: the middle's magnification, `extra.w`: the rim's pull (`profileGiftLensProfile`).
fragment half4 profileGiftLensMapFragment(
    ProfileGiftDropRasterizerData in [[stage_in]],
    constant ProfileGiftDropParams &params [[buffer(0)]]
) {
    float scale = params.geometry.w;
    float2 q = in.localPosition / scale - params.geometry.xy;
    float radius = params.geometry.z;
    float time = params.motion.x;
    profileGift::Drop s = profileGift::drop(q, radius, params.motion.y, params.motion.z, params.pullSquash.xy, params.pullSquash.zw);
    // Past the rim nothing moves (the mask ends there).
    if (s.d > max(1.0, fwidth(s.d))) {
        return half4(0.5, 0.5, 1.0, 1.0);
    }
    float rho = min(s.rho, 1.0);
    float lens = 1.0 - params.tint.w * (1.0 - rho * rho) + params.extra.w * pow(rho, 4.0);
    float2 uv = s.p / radius;
    float2 sway = float2(sin(uv.y * 2.6 + time * 0.9), cos(uv.x * 2.3 - time * 0.8)) * radius * 0.02 * (0.3 + 0.7 * rho);
    float2 shift = s.p * (lens - 1.0) + sway;
    float2 encoded = saturate(0.5 - 0.5 * shift / max(params.extra.z, 1.0));
    return half4(half(encoded.x), half(encoded.y), 1.0, 1.0);
}

/// The lens's mask: the drop's shape (the body's rim, the same function). Fades reach the lens through group opacity
/// (the drop view's, the orbit containers').
fragment half4 profileGiftLensMaskFragment(
    ProfileGiftDropRasterizerData in [[stage_in]],
    constant ProfileGiftDropParams &params [[buffer(0)]]
) {
    float scale = params.geometry.w;
    float2 q = in.localPosition / scale - params.geometry.xy;
    profileGift::Drop s = profileGift::drop(q, params.geometry.z, params.motion.y, params.motion.z, params.pullSquash.xy, params.pullSquash.zw);
    float inside = profileGift::edgeCoverage(s.d);
    return half4(half(inside));
}
