import Foundation

/// Metal source of the dust effect, compiled at runtime (`MTLDevice.makeLibrary(source:)`) so the project
/// builds without the separately downloaded Metal toolchain.
@available(iOS 17.0, *)
enum DustEffectShaders {
    static let source = #"""
#include <metal_stdlib>
using namespace metal;

// "Thanos" dust for deleting a round video, in the spirit of Telegram's message-deletion DustEffect — sucked
// into the trash by a tornado. The vortex stands on the trash: its axis rises straight out of the bin, bends
// over towards the picture and stands upright inside it; its funnel is a flared trumpet, wide in the picture
// and a point at its foot. The picture comes apart from the bottom up and from its rim inwards (in noisy
// patches); every grain is drawn into the funnel, spirals around its axis — spinning up as the funnel
// narrows — and pours into the bin. Grains behind the column are dimmer and hidden by the picture and by the
// grains in front of it (three passes: back, picture, front). Motion is a pure function of time and grain.

struct DustUniforms {
    float2 viewSize;     // points
    float2 rectOrigin;   // points, top-left of the picture
    float2 rectSize;     // points
    float2 target;       // points, the funnel's foot (the bin's mouth)
    float2 top;          // points, the top of the funnel's axis
    uint2 grid;          // columns, rows
    float time;          // seconds since start
    float cell;          // points, grain size
    float topRadius;     // points, funnel radius at its top
    uint pass;           // 0: grains behind the column, 1: the intact picture, 2: grains in front
    float radius;        // points, the circle's (the picture may bulge a little past it)
};

struct DustOut {
    float4 position [[position]];
    float2 uv;
    float2 local;
    float alpha;
    float roundness;
    float shade;
    float glow;
};

constant float2 corners[6] = {
    float2(0.0, 0.0), float2(1.0, 0.0), float2(0.0, 1.0),
    float2(1.0, 0.0), float2(0.0, 1.0), float2(1.0, 1.0)
};

static inline uint dustHash(uint x) {
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x;
}

static inline float dustRandom(uint grain, uint salt) {
    return float(dustHash(grain * 0x9e3779b9u + salt) >> 8) * (1.0 / 16777216.0);
}

static inline float valueNoise(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    uint ix = uint(int(i.x) + 4096);
    uint iy = uint(int(i.y) + 4096);
    float a = dustRandom(ix * 73856093u ^ iy * 19349663u, 11u);
    float b = dustRandom((ix + 1u) * 73856093u ^ iy * 19349663u, 11u);
    float c = dustRandom(ix * 73856093u ^ (iy + 1u) * 19349663u, 11u);
    float d = dustRandom((ix + 1u) * 73856093u ^ (iy + 1u) * 19349663u, 11u);
    return mix(mix(a, b, w.x), mix(c, d, w.x), w.y);
}

// The axis at height h (0 = its foot on the bin … 1 = its top): straight up out of the bin, then over
// towards the picture. Static, so every grain keeps its place across frames.
static inline float2 axisBase(float h, constant DustUniforms &u) {
    float bend = smoothstep(0.04, 0.66, h);
    return float2(mix(u.target.x, u.top.x, bend), mix(u.target.y, u.top.y, h));
}

// A slow wave running up the column, like a real twister's rope (none at its foot).
static inline float sway(float h, float time) {
    return 5.0 * sin(time * 7.0 - h * 6.5) * smoothstep(0.0, 0.35, h) * (1.0 - smoothstep(0.7, 1.2, h));
}

static inline float funnelRadius(float h, constant DustUniforms &u) {
    return 2.0 + (u.topRadius - 2.0) * pow(clamp(h, 0.0, 1.0), 1.65);
}

struct Grain {
    float2 position;
    float depth;   // sin of its angle around the axis: > 0 in front of the column
    float height;  // h
};

// Where a grain is, `e` (0 … 1) into its flight.
static inline Grain grainAt(float e, float2 p0, float h0, float rho0, float phi0, float spin, float wall, float time,
                            constant DustUniforms &u) {
    // Sucked down: gently at first, then faster and faster into the bin.
    float h = h0 * (1.0 - pow(e, 1.35));
    // Drawn into the funnel wall, then following it as it narrows.
    float rho = mix(rho0, funnelRadius(h, u) * wall, smoothstep(0.0, 0.42, e));
    // Spinning up as the funnel narrows (it keeps its angular momentum).
    float phi = phi0 + spin * (e + 2.6 * e * e * e) / 3.6;
    float2 axis = axisBase(h, u);
    axis.x += sway(h, time) * smoothstep(0.0, 0.3, e);
    // Seen a little from above: the near side of the vortex is lower on the screen.
    float2 vortex = float2(axis.x + rho * cos(phi), axis.y + rho * sin(phi) * 0.24);
    float leave = smoothstep(0.0, 0.14, e);
    Grain g;
    g.position = mix(p0, vortex, leave);
    g.depth = sin(phi) * leave;
    g.height = h;
    return g;
}

static inline float4 toNDC(float2 p, constant DustUniforms &u) {
    return float4(p.x / u.viewSize.x * 2.0 - 1.0, 1.0 - p.y / u.viewSize.y * 2.0, 0.0, 1.0);
}

vertex DustOut dustVertex(uint vid [[vertex_id]],
                          uint iid [[instance_id]],
                          constant DustUniforms &u [[buffer(0)]],
                          texture2d<float> picture [[texture(0)]]) {
    constexpr sampler nearestSampler(filter::nearest, address::clamp_to_edge);
    float2 grid = float2(u.grid);
    float2 cell = float2(float(iid % u.grid.x), float(iid / u.grid.x));
    float2 corner = corners[vid];
    float2 cellUV = (cell + 0.5) / grid;

    DustOut out;
    out.uv = (cell + corner) / grid;
    out.local = corner * 2.0 - 1.0;
    out.alpha = 0.0;
    out.roundness = 0.0;
    out.shade = 1.0;
    out.glow = 0.0;
    out.position = float4(0.0, 0.0, 0.0, 1.0); // degenerate unless drawn in this pass

    if (picture.sample(nearestSampler, cellUV, level(0.0)).a < 0.01) {
        return out;
    }

    float2 p0 = u.rectOrigin + cellUV * u.rectSize;
    float radius = u.radius;
    float2 rel = (p0 - (u.rectOrigin + u.rectSize * 0.5)) / radius;
    float r1 = dustRandom(iid, 1u);
    float r2 = dustRandom(iid, 2u);
    float r3 = dustRandom(iid, 3u);
    float r4 = dustRandom(iid, 4u);
    float r5 = dustRandom(iid, 5u);
    float r6 = dustRandom(iid, 6u);

    // Comes apart from the bottom up and from the rim inwards, in noisy patches.
    float fromBottom = 0.5 - 0.5 * rel.y;
    float fromRim = 1.0 - clamp(length(rel), 0.0, 1.0);
    float patch = valueNoise(cell / 11.0) * 0.6 + valueNoise(cell / 4.0 + 17.0) * 0.4;
    float delay = 0.52 * (0.58 * fromBottom + 0.24 * fromRim + 0.18 * patch) + 0.035 * r1;

    float height = max(1.0, u.target.y - u.top.y);
    float h0 = (u.target.y - p0.y) / height;
    // The lowest grains rush down first, so the rope reaches the bin early; the highest ones take longest.
    float flight = 0.42 + 0.4 * clamp(h0, 0.0, 1.25) + 0.08 * r2;
    float e = (u.time - delay) / flight;

    if (e <= 0.0) {
        // Still whole: an exact tile of the picture, shivering just before it breaks away, the seam glowing.
        if (u.pass != 1u) {
            return out;
        }
        float shiver = smoothstep(-0.22, 0.0, e);
        float2 p = u.rectOrigin + (cell + corner) / grid * u.rectSize;
        p += float2(sin(u.time * 71.0 + r1 * 40.0), cos(u.time * 63.0 + r2 * 40.0)) * 0.55 * shiver;
        out.position = toNDC(p, u);
        out.alpha = 1.0;
        out.glow = 0.35 * smoothstep(-0.07, 0.0, e);
        return out;
    }
    if (e >= 1.0) {
        return out;
    }

    // The picture is a slice through the vortex: a grain keeps its sideways offset from the axis but sits
    // somewhere around it, in front of the axis or behind it — so the picture shears into a cloud of dust
    // swirling around the column instead of twisting like a ribbon.
    // (Near the rim of the picture mostly at the column's sides, so nothing is flung outwards.)
    // (Right at the axis almost straight in front of it or behind it, so the picture never opens a seam there.)
    float u0 = p0.x - axisBase(h0, u).x;
    float spread = mix(1.5, 0.5, smoothstep(0.0, 0.45 * radius, abs(u0)));
    float around = (r3 * 2.0 - 1.0) * spread;
    float phi0 = (u0 >= 0.0 ? 0.0 : 3.14159265) + around;
    float rho0 = min(abs(u0) / max(cos(around), 0.05), abs(u0) + 0.45 * funnelRadius(h0, u));
    float spin = 6.2831853 * (1.0 + 1.0 * clamp(h0, 0.0, 1.2)) * (0.8 + 0.4 * r4);
    // Most grains swirl in the funnel's wall (the ones from near the axis on its inside, so the picture never
    // tears open along the axis); a quarter fill its core with a haze of dust.
    float r7 = dustRandom(iid, 7u);
    float wall = mix(0.55, 1.0, clamp(rho0 / max(funnelRadius(h0, u), 1.0), 0.0, 1.0)) * (0.8 + 0.45 * r5) * (r7 < 0.25 ? 0.35 : 1.0);
    Grain now = grainAt(e, p0, h0, rho0, phi0, spin, wall, u.time, u);
    uint pass = now.depth < 0.0 ? 0u : 2u;
    if (pass != u.pass) {
        return out;
    }
    // Motion streak along the velocity (the same path ~12 ms earlier).
    float de = 0.012 / flight;
    Grain before = grainAt(max(e - de, 0.0), p0, h0, rho0, phi0, spin, wall, u.time - 0.012, u);
    float2 velocity = now.position - before.position;
    float speed = length(velocity);
    float2 along = speed > 0.001 ? velocity / speed : float2(1.0, 0.0);
    float2 side = float2(-along.y, along.x);

    float left = clamp(now.height / max(h0, 0.05), 0.0, 1.0); // 1 at the start … 0 in the bin
    float chunk = r6 > 0.93 ? 1.7 : 1.0;
    float size = u.cell * mix(0.45, 1.05, left) * (1.0 + 0.14 * now.depth) * chunk;
    // A grain that breaks off pops up for an instant before it is sucked away.
    size *= 1.0 + 0.35 * sin(3.14159 * clamp(e * 6.0, 0.0, 1.0));
    float streak = 1.0 + min(speed / max(size, 0.3) * 0.7, 4.5);
    float2 offset = (along * out.local.x * streak + side * out.local.y) * size * 0.5;
    out.position = toNDC(now.position + offset, u);
    // Fading only in the bin's mouth (the bin itself hides where they go).
    out.alpha = 1.0 - smoothstep(0.93, 1.0, e);
    out.roundness = smoothstep(0.0, 0.07, e);
    out.shade = mix(0.6, 1.06, 0.5 + 0.5 * now.depth);
    // The seam glow fades as it flies off; deep in the funnel the grains turn into light; some glitter.
    float glint = step(0.84, r4) * pow(0.5 + 0.5 * sin(u.time * 41.0 + r1 * 60.0), 4.0) * 0.6;
    out.glow = clamp(0.35 * (1.0 - smoothstep(0.0, 0.06, e)) + 0.7 * smoothstep(0.5, 1.0, e) + glint * smoothstep(0.05, 0.3, e), 0.0, 1.0);
    return out;
}

fragment float4 dustFragment(DustOut in [[stage_in]],
                             texture2d<float> picture [[texture(0)]]) {
    constexpr sampler s(filter::linear, address::clamp_to_edge);
    // Whole tiles are squares that tile the picture seamlessly; flying grains are round.
    float disc = 1.0 - smoothstep(0.55, 1.0, length(in.local));
    float shape = mix(1.0, disc, in.roundness);
    float4 color = picture.sample(s, in.uv); // premultiplied
    color.rgb *= in.shade;
    color.rgb = mix(color.rgb, float3(color.a), in.glow);
    return color * (shape * in.alpha);
}
"""#
}
