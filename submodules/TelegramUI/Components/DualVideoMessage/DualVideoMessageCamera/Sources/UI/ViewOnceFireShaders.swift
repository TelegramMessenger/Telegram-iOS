/// Metal source for `ViewOnceFire`, compiled at runtime (as `DustEffectShaders`): the "play once" island on fire, and
/// what flies off it.
///
/// `fireFragment`, in the island's glass: one front does it all. Catching, it climbs from the island's bottom, ragged —
/// behind it the island is alight, hot where it has just caught, flames licking up ahead of it and over the island's
/// top as it gets there. Alight, fire rises through the island slowly: hotter low down, brighter veins drifting up,
/// breathing. Going out, the front comes back down from the top, the fire under it cooling to a deep red and thinning
/// out into the glass. All of it in premultiplied colour over the island's glass — itself in the fire's colour while it
/// burns — fading out towards the island's edge into it.
///
/// `airFragment`, over the island: sparks flying off its top as the flames lick over it, and a faint, soft cloud of
/// smoke breathed out all round it as it goes out. Each is a function of the time since it started, with fixed seeds —
/// the same every time — and fades out before the canvas's edges.
@available(iOS 17.0, *)
enum ViewOnceFireShaders {
    static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct FireUniforms {
        float2 size;         // the canvas, points
        float2 center;       // the island's middle in it
        float radius;        // the island's
        float edge;          // how much of its radius, outwards, the fire fades out over into the glass under it
        float front;         // where the fire is: 0 the island's bottom, 1 its top — alight below it
        float cooling;       // 0 catching (flames at the front), 1 going out (cooling under it)
        float time;          // seconds: the flow and the flicker
        float seed;
    };

    struct AirUniforms {
        float2 size;         // the canvas, points
        float2 center;       // the island's middle in it
        float radius;        // the island's
        float seed;
        float2 sparks;       // seconds since each of (up to) two bursts of sparks; < 0: none
        float2 smoke;        // seconds since each of (up to) two wisps of smoke; < 0: none
        float2 amount;       // how much smoke each has (how much fire went out)
    };

    struct FireVertexOut {
        float4 position [[position]];
        float2 uv;
    };

    // One triangle over the whole canvas; uv y down.
    vertex FireVertexOut fireVertex(uint vid [[vertex_id]]) {
        float2 corner = float2(float((vid << 1) & 2), float(vid & 2));
        FireVertexOut out;
        out.position = float4(corner * 2.0 - 1.0, 0.0, 1.0);
        out.uv = float2(corner.x, 1.0 - corner.y);
        return out;
    }

    static float fireHash(float2 p) {
        p = fract(p * float2(127.1, 311.7));
        p += dot(p, p + 19.19);
        return fract(p.x * p.y);
    }

    static float fireNoise(float2 p) {
        float2 i = floor(p);
        float2 f = fract(p);
        float2 u = f * f * (3.0 - 2.0 * f);
        float a = fireHash(i);
        float b = fireHash(i + float2(1.0, 0.0));
        float c = fireHash(i + float2(0.0, 1.0));
        float d = fireHash(i + float2(1.0, 1.0));
        return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
    }

    // ≈ 0…0.94, around 0.47.
    static float fireFbm(float2 p) {
        float value = 0.0;
        float amplitude = 0.5;
        for (int i = 0; i < 4; i++) {
            value += amplitude * fireNoise(p);
            p = p * 2.07 + float2(1.7, 9.2);
            amplitude *= 0.5;
        }
        return value;
    }

    // The island's fire by its heat: deep red, red-orange, orange, amber — never white (the glyph on it is).
    static float3 islandFire(float heat) {
        float3 c = mix(float3(0.7, 0.13, 0.05), float3(0.96, 0.33, 0.07), smoothstep(0.0, 0.38, heat));
        c = mix(c, float3(1.0, 0.52, 0.12), smoothstep(0.32, 0.68, heat));
        return mix(c, float3(1.0, 0.72, 0.27), smoothstep(0.66, 1.0, heat));
    }

    // Flames by their heat: dull red, orange, yellow, white-hot.
    static float3 flameFire(float heat) {
        float3 c = mix(float3(0.78, 0.12, 0.02), float3(1.0, 0.45, 0.04), smoothstep(0.0, 0.35, heat));
        c = mix(c, float3(1.0, 0.8, 0.26), smoothstep(0.35, 0.72, heat));
        return mix(c, float3(1.0, 0.97, 0.84), smoothstep(0.8, 1.0, heat));
    }

    fragment float4 fireFragment(FireVertexOut in [[stage_in]], constant FireUniforms &u [[buffer(0)]]) {
        float2 point = in.uv * u.size;
        float2 q = (point - u.center) / u.radius;
        float r = length(q);
        // Inside the island, fading out towards its edge into the glass under it — the glass is in the fire's colour itself
        // (it bounces under a finger, and its content less than its shape: a fill up to the edge showed a ring of other
        // glass round it as it bounced).
        float inside = 1.0 - smoothstep(1.0 - u.edge, 1.0, r);
        // 0 the island's bottom, 1 its top (and more above it).
        float up = 0.5 - 0.5 * q.y;

        float rag = fireFbm(q * 1.7 + u.seed) - 0.47;
        float field = up + rag * 0.32;
        float d = u.front - field;  // > 0: alight
        // (Going out, a softer edge: it thins out into the glass rather than being cut off.)
        float soft = mix(0.025, 0.11, u.cooling);
        float alight = smoothstep(-soft, soft, d);

        // The fill: a warm gradient burning in the island — hotter low down, deeper up top — with broad soft waves of
        // brighter fire rising through it, slowly, and a faint shimmer; breathing.
        float n1 = fireFbm(float2(q.x * 0.9, q.y * 0.8 + u.time * 0.35) + u.seed);
        float n2 = fireNoise(q * 2.2 + float2(u.seed * 0.7, u.time * 0.9));
        // Flames seen through the glass: soft tongues of brighter fire licking up from its bottom, fading as they rise.
        float tongues = fireFbm(float2(q.x * 2.4 + u.seed * 1.7, q.y * 0.9 + u.time * 0.95));
        float lick = smoothstep(0.45, 0.8, tongues) * (1.0 - smoothstep(0.15, 0.95, up));
        float heat = 0.78 - 0.56 * up + (n1 - 0.47) * 0.62 + (n2 - 0.5) * 0.12 + lick * 0.35;
        // Just caught: hotter behind the front as it climbs. Going out: under the front as it comes down, the fire cools a
        // little and thins out into the glass (no dark band: on the glass losing its colour, that showed as a bruise).
        float fresh = (1.0 - u.cooling) * (1.0 - smoothstep(0.0, 0.3, d)) * 0.45;
        float dying = u.cooling * (1.0 - smoothstep(0.0, 0.5, d));
        heat = clamp(heat + fresh - dying * 0.22 - u.cooling * 0.06, 0.0, 1.0);
        float3 fill = islandFire(heat) * (0.97 + 0.03 * sin(u.time * 1.5 + n1 * 3.0));
        // Depth: a little darker towards its edge; a touch of the glass's sheen high on it.
        fill *= 0.9 + 0.1 * (1.0 - r * r * r * r);
        fill += (1.0 - smoothstep(0.0, 0.85, length(q - float2(-0.3, -0.62)))) * 0.09;
        float fillAlpha = inside * alight * 0.96 * (1.0 - 0.6 * dying);
        float3 rgb = fill * fillAlpha;
        float alpha = fillAlpha;

        // Flames: tongues licking up ahead of the front while it catches, in the island — gone once it is all alight (or
        // going out).
        float ahead = -d;
        float tongue = fireFbm(float2(q.x * 3.2 + u.seed, q.y * 1.3 + u.time * 3.0));
        float reach = 0.05 + 0.2 * smoothstep(0.3, 0.72, tongue);
        float flame = smoothstep(-0.02, 0.01, ahead) * (1.0 - smoothstep(reach * 0.45, reach, ahead));
        flame *= (1.0 - u.cooling) * inside * smoothstep(-0.05, 0.2, u.front) * (1.0 - smoothstep(0.95, 1.12, u.front));
        float flameHeat = clamp(1.0 - ahead / reach, 0.0, 1.0);
        float flicker = 0.75 + 0.25 * fireNoise(q * 9.0 + float2(u.seed, -u.time * 10.0));
        float flameA = clamp(flame * (0.45 + 0.5 * flameHeat) * flicker, 0.0, 1.0);
        rgb = flameFire(0.1 + 0.85 * flameHeat * flameHeat) * flameA + rgb * (1.0 - flameA);
        alpha = flameA + alpha * (1.0 - flameA);

        // And as it gets to the top: a flare over the island's upper rim — tongues growing out of the rim itself (never a
        // flame floating over it), flickering up and dying back down as the fire settles in.
        float flare = smoothstep(0.82, 1.0, u.front) * (1.0 - smoothstep(1.02, 1.36, u.front)) * (1.0 - u.cooling);
        if (flare > 0.001) {
            float around = atan2(q.x, -q.y);                  // 0 straight up, ± round to the sides
            float out = r - 0.985;                              // past the rim
            float arc = 1.0 - smoothstep(0.55, 1.05, abs(around));
            float lick = fireFbm(float2(around * 3.6 + u.seed * 1.3, out * 2.6 - u.time * 4.2));
            float height = flare * (0.1 + 0.42 * smoothstep(0.32, 0.72, lick)) * arc;
            float tongueA = smoothstep(-0.05, 0.03, out) * (1.0 - smoothstep(height * 0.3, height, out)) * step(0.0, height - 0.002);
            float tongueHeat = clamp(1.0 - out / max(height, 0.001), 0.0, 1.0);
            tongueA = clamp(tongueA * (0.4 + 0.55 * tongueHeat) * (0.8 + 0.2 * flicker), 0.0, 1.0) * (1.0 - inside * 0.6);
            rgb = flameFire(0.15 + 0.8 * tongueHeat) * tongueA + rgb * (1.0 - tongueA);
            alpha = tongueA + alpha * (1.0 - tongueA);
        }
        return float4(rgb, alpha);
    }

    // A burst of sparks off the island's top, `age` seconds after the flare (q: island radii, y down): six embers, each
    // its own — thrown up and out from here and there along the upper rim as the flare licks round it, some quick and
    // far, some slow and short-lived, slowed by the air, lifted by the heat, swaying, flickering — a hot head with a glow
    // round it and a fading tail, cooling from yellow to red as it goes out.
    static float4 sparkBurst(float2 q, float age) {
        // (Picked by hand from the hashes: spread along the rim, none two alike.)
        const float4 sparks[6] = {
            // where along the rim (radians from the top), when, how fast (radii a second), how long
            float4(-0.62, 0.00, 2.9, 0.62),
            float4( 0.18, 0.03, 3.4, 0.74),
            float4( 0.74, 0.06, 2.2, 0.5),
            float4(-0.24, 0.09, 1.6, 0.42),
            float4( 0.46, 0.12, 2.7, 0.66),
            float4(-0.9, 0.15, 1.9, 0.46)
        };
        float4 color = float4(0.0);
        for (int i = 0; i < 6; i++) {
            float4 spark = sparks[i];
            float fi = float(i);
            float h1 = fireHash(float2(fi * 1.37 + 0.11, 3.7));
            float h2 = fireHash(float2(fi * 2.11 + 5.3, 1.9));
            float t = age - spark.y;
            float life = spark.w;
            if (t <= 0.0 || t >= life) {
                continue;
            }
            float around = spark.x;
            float2 origin = float2(sin(around), -cos(around)) * 0.98;
            // Out from the rim, leaning up.
            float angle = around * 0.62 + (h1 - 0.5) * 0.4;
            float2 velocity = float2(sin(angle), -cos(angle)) * spark.z;
            const float drag = 2.3;
            float lift = 0.6 + 0.7 * h2;
            float sway = 0.07 * sin(t * (8.0 + 7.0 * h1) + h2 * 6.28) * smoothstep(0.0, 0.15, t);
            float travel = (1.0 - exp(-drag * t)) / drag;
            float2 at = origin + velocity * travel + float2(sway, -lift * t * t);
            // The tail: back along the way it came, a few hundredths of a second of it.
            float2 heading = velocity * exp(-drag * t) + float2(0.0, -2.0 * lift * t);
            float2 tail = at - heading * 0.03;
            float2 along = at - tail;
            float h = clamp(dot(q - tail, along) / max(dot(along, along), 1e-6), 0.0, 1.0);
            float distance = length(q - tail - along * h);
            float fade = 1.0 - t / life;
            float size = (0.03 + 0.024 * h2) * (0.55 + 0.45 * fade);
            float flicker = 0.78 + 0.22 * sin(t * 47.0 + h1 * 6.28);
            float head = exp(-distance * distance / (size * size)) * (0.25 + 0.75 * h * h);
            float glow = exp(-dot(q - at, q - at) / (size * size * 10.0)) * 0.24;
            float a = clamp((head + glow) * fade * (0.55 + 0.45 * fade) * flicker, 0.0, 1.0);
            float3 hue = mix(float3(0.9, 0.24, 0.04), float3(1.0, 0.86, 0.45), fade * fade * (0.6 + 0.4 * h));
            color = float4(hue * a, a) + color * (1.0 - a);
        }
        return color;
    }

    // How much smoke is at q, `age` seconds after the island went out (q: island radii, y down): soft puffs breathed out
    // all round its rim — most off its top, fewer and shorter down its sides and under it. Each drifts out a little,
    // slowing in the air, and rises as it swells and thins out. Each puff is its own (where, when, how fast out, how
    // long), picked by hand: the same every time.
    static float smokePuffs(float2 q, float age) {
        const float4 puffs[11] = {
            // where round the rim (radians from the top), when, how fast out (radii a second), how long
            float4( 0.00, 0.00, 0.85, 1.65),
            float4(-0.50, 0.03, 0.80, 1.55),
            float4( 0.55, 0.05, 0.78, 1.60),
            float4(-1.05, 0.07, 0.70, 1.30),
            float4( 1.10, 0.09, 0.68, 1.35),
            float4(-1.60, 0.11, 0.60, 1.20),
            float4( 1.65, 0.12, 0.58, 1.25),
            float4(-2.20, 0.14, 0.45, 1.05),
            float4( 2.25, 0.15, 0.45, 1.10),
            float4(-2.80, 0.17, 0.35, 0.95),
            float4( 2.90, 0.18, 0.35, 0.95)
        };
        float density = 0.0;
        for (int i = 0; i < 11; i++) {
            float4 puff = puffs[i];
            float t = age - puff.y;
            if (t <= 0.0 || t >= puff.w) {
                continue;
            }
            float h = fireHash(float2(float(i) * 1.91 + 0.37, 7.1));
            float2 normal = float2(sin(puff.x), -cos(puff.x));
            const float drag = 2.4;
            float out = puff.z * (1.0 - exp(-drag * t)) / drag;
            // (Lifted by its own warmth: slowly at first, then faster.)
            float rise = 0.35 * t + 0.85 * t * t;
            float2 at = normal * (1.02 + out) + float2(0.0, -rise);
            float size0 = 0.26 + 0.1 * h;
            float size = size0 * (1.0 + 1.3 * t);
            float2 d = q - at;
            float fade = smoothstep(0.0, 0.16, t) * (1.0 - smoothstep(0.3 * puff.w, puff.w, t));
            // (As it swells, as thin as it is wide: the same smoke spread out.)
            // (Most off the top, least from under it.)
            float weight = mix(0.45, 1.0, 0.5 + 0.5 * cos(puff.x));
            density += exp(-dot(d, d) / (size * size)) * fade * weight * size0 / size;
        }
        return density;
    }

    // Smoke off the island as it goes out, `age` seconds on (q: island radii, y down): a faint, soft cloud breathed out
    // all round it that lifts off and fades — drawn through a slow rising warp, so it curls, with thicker and thinner
    // wisps through it; never over the island itself (it leaves its rim).
    static float4 smokeCloud(float2 q, float age, float amount, float seed) {
        float2 warp = float2(fireFbm(q * 1.8 + float2(seed, -age * 0.9)), fireFbm(q * 1.8 + float2(5.2 - seed, 3.1 - age * 0.9))) - 0.47;
        float2 p = q + warp * 0.34;
        float density = smokePuffs(p, age);
        if (density < 0.002) {
            return float4(0.0);
        }
        float grain = fireFbm(p * 3.1 + float2(seed * 1.7, -age * 1.6));
        density *= 0.45 + 1.1 * smoothstep(0.22, 0.72, grain);
        density *= smoothstep(0.88, 1.2, length(q));
        float a = amount * 0.3 * (1.0 - exp(-1.5 * density));
        // (A touch warm off the fire, then grey.)
        float3 grey = mix(float3(0.62, 0.57, 0.53), float3(0.58, 0.58, 0.59), smoothstep(0.0, 0.7, age));
        return float4(grey * a, a);
    }

    fragment float4 airFragment(FireVertexOut in [[stage_in]], constant AirUniforms &u [[buffer(0)]]) {
        float2 point = in.uv * u.size;
        float2 q = (point - u.center) / u.radius;
        float4 color = float4(0.0);
        for (int k = 0; k < 2; k++) {
            if (u.smoke[k] >= 0.0) {
                float4 cloud = smokeCloud(q, u.smoke[k], u.amount[k], u.seed + float(k) * 2.3);
                color = cloud + color * (1.0 - cloud.a);
            }
        }
        for (int k = 0; k < 2; k++) {
            if (u.sparks[k] >= 0.0) {
                float4 burst = sparkBurst(q, u.sparks[k]);
                color = burst + color * (1.0 - burst.a);
            }
        }
        // Soft to nothing before the canvas's edges: nothing is ever cut off there.
        float2 room = min(point, u.size - point);
        return color * (smoothstep(0.0, 16.0, room.x) * smoothstep(0.0, 16.0, room.y));
    }
    """
}
