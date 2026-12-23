#include <metal_stdlib>
using namespace metal;

// Must match ChatInputDictationGlowUniforms (ChatInputDictationGlowModel.swift) field for field.
struct DictationGlowUniforms {
    // The field in the layer, in points: x, y, width, height.
    float4 fieldRect;
    // Lights travelling around the field: x, y in points, intensity, reach in points.
    float4 lights[4];
    // Their colors (rgb).
    float4 lightColors[4];
    // rgb: the haze around the field; a: its strength at rest.
    float4 haloColor;
    // rgb: the inner glow of the glass; a: its strength at rest.
    float4 innerColor;
    // rgb: the hottest core of a highlight.
    float4 coreColor;
    // rgb: what a sheen of light breaks into just ahead of its front, and in its wake.
    float4 sheenLeadColor;
    float4 sheenWakeColor;
    // The sheens' passes, as ChatInputDictationSheen.swift defines them: period, duration, delay (seconds) and the
    // margin outside the field a front starts and ends at; its lean, strength and seed.
    float4 sheenPassTiming[2];
    float4 sheenPassShape[2];
    // Layer size in points.
    float2 boundsSize;
    // Rendered size in pixels, excluding the edge inset.
    float2 renderSize;
    // Where the start wave comes from, in points.
    float2 waveOrigin;
    float cornerRadius;
    float edgeInset;
    float time;
    // Smoothed voice level, 0...1.
    float level;
    // Fades the whole effect in and out, 0...1.
    float presence;
    // Start wave progress, 0...1; negative when there is none.
    float wave;
    // An AI style being applied, 0...1.
    float processing;
    float isDark;
    // 0: around and on the glass (above the field), 1: inside the glass (under the text).
    float pass;
    // How high above the glass the lights are, in points.
    float lightHeight;
    // Seconds since the sheens of the AI style being applied set out.
    float processingTime;
};

constant static float2 dictationGlowQuadVertices[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

struct DictationGlowVertexOut {
    float4 position [[position]];
    float2 uv;
};

// `rect` is the allocation in normalized surface coordinates, y pointing up. uv.y = 0 is the top edge of the layer.
vertex DictationGlowVertexOut dictationGlowVertex(
    constant float4 &rect [[ buffer(0) ]],
    unsigned int vid [[ vertex_id ]]
) {
    float2 quadVertex = dictationGlowQuadVertices[vid];

    DictationGlowVertexOut out;
    float x = rect.x + quadVertex.x * rect.z;
    float y = rect.y + (1.0 - quadVertex.y) * rect.w;
    out.position = float4(-1.0 + x * 2.0, -1.0 + y * 2.0, 0.0, 1.0);
    out.uv = quadVertex;
    return out;
}

// Signed distance to a rounded rectangle centred at the origin (negative inside), and the outward direction of the
// nearest stretch of its outline.
static float dictationRoundRect(float2 p, float2 halfSize, float radius, thread float2 &normal) {
    float2 q = abs(p) - halfSize + radius;
    float2 s = float2(p.x < 0.0 ? -1.0 : 1.0, p.y < 0.0 ? -1.0 : 1.0);
    if (q.x > 0.0 && q.y > 0.0) {
        normal = normalize(q) * s;
    } else if (q.x > q.y) {
        normal = float2(s.x, 0.0);
    } else {
        normal = float2(0.0, s.y);
    }
    return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - radius;
}

// The light the edge of the glass catches at `edgePoint`, where it faces `facing`: each light lights the stretch of
// edge nearest to it, fading over its reach along the edge. `spread` widens that reach (for the light the edge
// sheds away from itself) while keeping the amount of light the same. `total` is its overall strength.
static float3 dictationEdgeLight(float2 edgePoint, float2 facing, float spread, constant DictationGlowUniforms &u, thread float &total) {
    float3 result = float3(0.0);
    total = 0.0;
    for (int i = 0; i < 4; i++) {
        float4 light = u.lights[i];
        if (light.z <= 0.0) {
            continue;
        }
        float2 delta = light.xy - edgePoint;
        float distance = length(delta);
        // Only the side of the field the light is on.
        float facingLight = smoothstep(-0.2, 0.6, dot(facing, delta / max(distance, 0.001)));
        float reach = light.w + spread;
        float weight = facingLight * light.z * (light.w / reach) / (1.0 + distance * distance / (reach * reach));
        result += u.lightColors[i].rgb * weight;
        total += weight;
    }
    return result;
}

// The glint a light leaves in the bevel at the very edge: a bright streak along the edge nearest to it with a hot
// core, sharper than the light around it.
static float3 dictationGlint(float2 edgePoint, float2 facing, float width, constant DictationGlowUniforms &u, thread float &core) {
    float3 result = float3(0.0);
    core = 0.0;
    for (int i = 0; i < 4; i++) {
        float4 light = u.lights[i];
        if (light.z <= 0.0) {
            continue;
        }
        float2 delta = light.xy - edgePoint;
        float distance = length(delta);
        float facingLight = smoothstep(0.0, 0.7, dot(facing, delta / max(distance, 0.001)));
        float streak = exp(-distance * distance / (2.0 * width * width)) * light.z * facingLight;
        float hot = exp(-distance * distance / (2.0 * 0.3 * 0.3 * width * width)) * light.z * facingLight;
        result += u.lightColors[i].rgb * streak;
        core += hot;
    }
    return result;
}

// The inner wall of the edge faces into the glass, so it reflects the lights across the field: a fainter streak
// on the far side, as far along the field as the light is.
static float3 dictationFarReflection(float2 edgePoint, float2 facing, float width, constant DictationGlowUniforms &u) {
    float2 tangent = float2(-facing.y, facing.x);
    float3 result = float3(0.0);
    for (int i = 0; i < 4; i++) {
        float4 light = u.lights[i];
        if (light.z <= 0.0) {
            continue;
        }
        float2 delta = light.xy - edgePoint;
        float across = dot(-facing, delta);
        float along = dot(tangent, delta);
        float facingLight = smoothstep(0.0, 6.0, across);
        result += u.lightColors[i].rgb * exp(-along * along / (2.0 * width * width)) * light.z * facingLight;
    }
    return result;
}

static float dictationBand(float d, float center, float halfWidth, float aa) {
    return smoothstep(center - halfWidth - aa, center - halfWidth + aa, d) * (1.0 - smoothstep(center + halfWidth - aa, center + halfWidth + aa, d));
}

static half4 dictationPremultiplied(float3 color, float alpha) {
    float a = clamp(alpha, 0.0, 1.0);
    return half4(half3(min(max(color, float3(0.0)), float3(a))), half(a));
}


static float dictationHash(float2 p) {
    return fract(sin(dot(p, float2(127.1, 311.7))) * 43758.5453);
}

// The light each light pours into the glass: a soft pool just inside the stretch of edge nearest to it, which follows
// it around the field.
static float3 dictationLightPools(float2 p, float depth, float spread, float2 center, float2 halfSize, float radius, float level, constant DictationGlowUniforms &u, thread float &total) {
    float3 result = float3(0.0);
    total = 0.0;
    float edgeFalloff = exp(-depth / spread);
    for (int i = 0; i < 4; i++) {
        float4 light = u.lights[i];
        if (light.z <= 0.0) {
            continue;
        }
        float2 lightNormal;
        float lightDistance = dictationRoundRect(light.xy - center, halfSize, radius, lightNormal);
        float2 lightEdge = light.xy - lightNormal * max(lightDistance, 0.0);
        float2 poolCenter = lightEdge - lightNormal * (9.0 + 6.0 * level);
        float sigma = 13.0 + 0.2 * light.w + 7.0 * level;
        float2 delta = p - poolCenter;
        float pool = exp(-dot(delta, delta) / (2.0 * sigma * sigma));
        // Along the inside of the edge it lights, fading with the distance from it and with the depth.
        float washReach = light.w * 0.9 + 10.0 * level;
        float2 edgeDelta = p - lightEdge;
        float wash = exp(-dot(edgeDelta, edgeDelta) / (2.0 * washReach * washReach)) * edgeFalloff;
        float weight = (pool * 0.8 + wash * 0.9) * light.z;
        result += u.lightColors[i].rgb * weight;
        total += weight;
    }
    return result;
}

// Glitter in the rim where it is lit: tiny points that flare and fade, each at its own pace.
static float3 dictationSparkles(float2 edgePoint, float2 normal, float d, float illumination, constant DictationGlowUniforms &u, thread float &total) {
    total = 0.0;
    if (illumination <= 0.02 || d < -4.5 || d > 1.0) {
        return float3(0.0);
    }
    // A coordinate along the edge: x on the top and bottom, y on the sides.
    bool horizontal = abs(normal.y) > abs(normal.x);
    float along = horizontal ? edgePoint.x : edgePoint.y;
    float side = horizontal ? (normal.y < 0.0 ? 0.0 : 1.0) : (normal.x < 0.0 ? 2.0 : 3.0);
    float cellSize = 6.0;
    float cell = floor(along / cellSize);
    float3 result = float3(0.0);
    for (int k = -1; k <= 1; k++) {
        float c = cell + float(k);
        float2 seed = float2(c, side * 17.0);
        float h1 = dictationHash(seed);
        float h2 = dictationHash(seed + 3.1);
        float h3 = dictationHash(seed + 7.7);
        float h4 = dictationHash(seed + 11.3);
        // Only some of the cells sparkle at all.
        if (h4 < 0.35) {
            continue;
        }
        float position = (c + 0.15 + 0.7 * h1) * cellSize;
        float depth = 0.7 + 2.0 * h2;
        float rate = 1.4 + 2.2 * h3;
        float flare = pow(max(0.0, sin(u.time * rate * 6.2831 + h1 * 40.0)), 14.0);
        float dx = along - position;
        float dy = -d - depth;
        float size = 0.45 + 0.4 * h2;
        float w = exp(-(dx * dx + dy * dy) / (2.0 * size * size)) * flare;
        result += u.coreColor.rgb * w;
        total += w;
    }
    float lit = min(illumination, 1.2);
    total *= lit;
    return result * lit;
}

// One sheen of light crossing the field (`q` from the field's top left, in a field of `size`), `time` seconds after
// the light came on: crisp at its bending, slanted front with a long soft wake. Adds where in it `q` is (1 ahead of
// the front, -1 deep in the wake), weighted, to `chromaSum`. Must match ChatInputDictationSheen.swift, which also
// gives each pass its parameters.
static float dictationSheenPass(float2 q, float2 size, float time, float4 timing, float4 shape, thread float &chromaSum) {
    float period = timing.x;
    float duration = timing.y;
    float delay = timing.z;
    float margin = timing.w;
    float lean = shape.x;
    float strength = shape.y;
    float seed = shape.z;
    float local = time - delay;
    if (local < 0.0) {
        return 0.0;
    }
    float cycle = fmod(local, period);
    if (cycle > duration) {
        return 0.0;
    }
    float progress = cycle / duration;
    float eased = progress * 0.55 + progress * progress * (3.0 - 2.0 * progress) * 0.45;
    float bend = 9.0 * sin(q.y * 0.05 + time * 2.2 + seed) + 3.0 * sin(q.y * 0.11 - time * 3.4 + seed * 1.7);
    float front = -margin + (size.x + 2.0 * margin) * eased + lean * (size.y * 0.5 - q.y) + bend;
    float d = q.x - front;
    float intensity = d >= 0.0 ? exp(-d * d / (2.0 * 11.0 * 11.0)) : 0.6 * exp(d / 55.0) + 0.4 * exp(-d * d / (2.0 * 7.0 * 7.0));
    intensity += 0.12 * exp(-d * d / (2.0 * 60.0 * 60.0));
    float along = 0.72 + 0.28 * sin(q.y * 0.075 - time * 3.2 + seed * 2.3);
    float result = intensity * along * strength;
    chromaSum += result * clamp(d / 22.0, -1.0, 1.0);
    return result;
}

// The sheens of light that run through the field while an AI style is applied: two, each at its own slant and pace.
static float dictationSheen(float2 q, float2 size, float time, constant DictationGlowUniforms &u, thread float &chroma) {
    float chromaSum = 0.0;
    float total = dictationSheenPass(q, size, time, u.sheenPassTiming[0], u.sheenPassShape[0], chromaSum);
    total += dictationSheenPass(q, size, time, u.sheenPassTiming[1], u.sheenPassShape[1], chromaSum);
    chroma = total > 0.0001 ? chromaSum / total : 0.0;
    return total;
}

// A sheen's color where it is `chroma` (see `dictationSheen`): the accent on the front, cooler ahead, warmer behind.
static float3 dictationSheenColor(float chroma, constant DictationGlowUniforms &u) {
    return chroma >= 0.0 ? mix(u.haloColor.rgb, u.sheenLeadColor.rgb, chroma) : mix(u.haloColor.rgb, u.sheenWakeColor.rgb, -chroma);
}

// Glitter in the glass: tiny points that flare and fade, each at its own pace (shown where a sheen lights them).
static float dictationSheenGlitter(float2 p, float time) {
    float cellSize = 7.0;
    float2 cell = floor(p / cellSize);
    float result = 0.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 c = cell + float2(float(x), float(y));
            float h1 = dictationHash(c);
            float h2 = dictationHash(c + 3.1);
            float h3 = dictationHash(c + 7.7);
            float h4 = dictationHash(c + 11.3);
            // Only some of the cells glitter at all.
            if (h4 < 0.35) {
                continue;
            }
            float2 position = (c + 0.15 + 0.7 * float2(h1, h2)) * cellSize;
            float rate = 2.5 + 3.0 * h3;
            float flare = pow(max(0.0, sin(time * rate * 6.2831 + h1 * 40.0)), 12.0);
            float size = 0.8 + 0.5 * h2;
            float2 delta = p - position;
            result += exp(-dot(delta, delta) / (2.0 * size * size)) * flare;
        }
    }
    return result;
}

fragment half4 dictationGlowFragment(
    DictationGlowVertexOut in [[stage_in]],
    constant DictationGlowUniforms &u [[ buffer(0) ]]
) {
    float2 allocationSize = u.renderSize + 2.0 * u.edgeInset;
    float2 pixel = in.uv * allocationSize - u.edgeInset;
    float pixelsPerPoint = u.renderSize.y / u.boundsSize.y;
    float2 p = pixel * u.boundsSize / u.renderSize;
    float aa = 0.6 / pixelsPerPoint;

    float2 halfSize = u.fieldRect.zw * 0.5;
    float2 center = u.fieldRect.xy + halfSize;
    float radius = min(u.cornerRadius, min(halfSize.x, halfSize.y));
    float2 normal;
    float d = dictationRoundRect(p - center, halfSize, radius, normal);

    // Most of the layer around the glass is the glass itself, where it draws nothing: every term below is gone 8 points
    // in (the bloom, which reaches furthest, is a Gaussian at most 1.4 wide centred 0.7 inside the edge).
    if (u.pass < 0.5 && d < -8.0) {
        return half4(0.0);
    }

    float level = u.level;
    float presence = u.presence;

    // The start wave: a ring of light spreading from the origin over the field.
    float waveRing = 0.0;
    if (u.wave >= 0.0 && u.wave < 1.0) {
        float reach = length(u.fieldRect.zw) + 60.0;
        float waveRadius = u.wave * reach;
        float waveDistance = length(p - u.waveOrigin) - waveRadius;
        float waveWidth = 14.0 + 26.0 * u.wave;
        float fade = (1.0 - u.wave) * (1.0 - u.wave);
        waveRing = exp(-waveDistance * waveDistance / (waveWidth * waveWidth)) * fade * smoothstep(0.0, 0.08, u.wave);
    }

    // How brightly the stretch of the edge nearest to this point is lit: the glows below all come from the edge, so
    // the glass looks lit rather than the space around it.
    float2 edgePoint = p - normal * d;
    float illuminationTotal;
    float3 illumination = dictationEdgeLight(edgePoint, normal, 0.0, u, illuminationTotal);

    if (u.pass > 0.5) {
        // Inside the glass, under the text: the edge glows inwards, deeper as the voice rises, and each light pours a
        // soft pool into the glass beside it, so the field fills with light that moves with them.
        if (d > aa) {
            return half4(0.0);
        }
        float inside = 1.0 - smoothstep(-aa, aa, d);
        float depth = max(-d, 0.0);
        float spread = 8.0 + 11.0 * level + 4.0 * u.processing;
        float edgeGlow = exp(-depth / spread);
        float restStrength = u.innerColor.a * (0.85 + 1.0 * level);
        float3 color = u.innerColor.rgb * restStrength * edgeGlow;
        float alpha = restStrength * edgeGlow;

        float poolTotal;
        float3 pools = dictationLightPools(p, depth, spread, center, halfSize, radius, level, u, poolTotal);
        // On a light glass the light can only tint it, so it is paler there to read as light rather than ink.
        pools = mix(pools, float3(poolTotal), 0.32 * (1.0 - u.isDark));
        float poolStrength = 0.3 + 0.2 * level;
        color += pools * poolStrength;
        alpha += poolTotal * poolStrength;

        // The light inside drifts slowly, as if the glass were thicker in places.
        float shimmer = 0.9 + 0.1 * sin(p.x * 0.045 + u.time * 1.1) * sin(p.y * 0.07 - u.time * 0.8 + p.x * 0.015);
        color *= shimmer;
        alpha *= shimmer;

        float body = 0.16 + 0.84 * exp(min(d, 0.0) / 22.0);
        color += u.innerColor.rgb * waveRing * 0.6 * body;
        alpha += waveRing * 0.6 * body;

        // An AI style being applied: sheens of light run through the glass, with glitter in their wake.
        if (u.processing > 0.0) {
            float sheenChroma;
            float sheen = dictationSheen(p - u.fieldRect.xy, u.fieldRect.zw, u.processingTime, u, sheenChroma) * u.processing;
            if (sheen > 0.001) {
                float strength = sheen * (u.isDark > 0.5 ? 0.5 : 0.62);
                color += dictationSheenColor(sheenChroma, u) * strength;
                alpha += strength;
                if (sheen > 0.08) {
                    float glitter = dictationSheenGlitter(p, u.processingTime) * smoothstep(0.08, 0.48, sheen) * 0.9;
                    color += u.coreColor.rgb * glitter;
                    alpha += glitter;
                }
            }
        }
        // Kept below the edge's own light so the text stays the brightest thing in the field; a dark glass shows the
        // same light much stronger, so it gets less.
        float interiorStrength = u.isDark > 0.5 ? 0.6 : 0.82;
        return dictationPremultiplied(color * inside * presence * interiorStrength, alpha * inside * presence * interiorStrength);
    }

    // On and around the glass.
    float3 color = float3(0.0);
    float alpha = 0.0;

    // Where a sheen reaches the edge, the edge catches it.
    float edgeSheen = 0.0;
    float edgeSheenChroma = 0.0;
    if (u.processing > 0.0) {
        edgeSheen = dictationSheen(edgePoint - u.fieldRect.xy, u.fieldRect.zw, u.processingTime, u, edgeSheenChroma) * u.processing;
    }
    float3 edgeSheenColor = dictationSheenColor(edgeSheenChroma, u);

    // The haze the edge sheds outwards, kept light: most of the light goes into the glass.
    if (d > -2.0) {
        float outward = max(d, 0.0);
        float spread = 5.0 + 9.0 * level + 4.0 * u.processing;
        float outside = smoothstep(-2.0, 1.0, d);
        float haze = exp(-outward / spread) * outside;
        float hazeTotal;
        float3 hazeLight = dictationEdgeLight(edgePoint, normal, outward * 1.6, u, hazeTotal);
        float restStrength = u.haloColor.a * (0.5 + 0.6 * level + 0.4 * u.processing);
        float lit = 0.22 + 0.16 * level;
        float3 hazeColor = u.haloColor.rgb * (restStrength + waveRing * 0.5) + edgeSheenColor * edgeSheen * 0.3 + hazeLight * lit;
        float hazeAlpha = restStrength + waveRing * 0.5 + edgeSheen * 0.3 + hazeTotal * lit;
        color += hazeColor * haze;
        alpha += hazeAlpha * haze;
    }

    // Light pooling in the rim around the glints, narrow.
    {
        float bloomWidth = 0.9 + 0.5 * level;
        float bloom = exp(-(d + 0.7) * (d + 0.7) / (2.0 * bloomWidth * bloomWidth));
        float lit = 0.2 + 0.1 * level;
        float3 bloomColor = illumination * lit + u.haloColor.rgb * waveRing * 0.8 + edgeSheenColor * edgeSheen * 0.6;
        float bloomAlpha = illuminationTotal * lit + waveRing * 0.8 + edgeSheen * 0.6;
        color += bloomColor * bloom;
        alpha += bloomAlpha * bloom;
    }

    // The glints: a fine streak in the bevel at the very edge, long and soft, with a small hot core, and a faint
    // reflection of the lights across the field in the inner wall a little further in.
    float outerLine = dictationBand(d, -0.6, 0.3, aa);
    if (outerLine > 0.0) {
        float core;
        float3 glint = dictationGlint(edgePoint, normal, 26.0 + 8.0 * level, u, core) * (0.42 + 0.2 * level);
        float strength = dot(glint, float3(0.299, 0.587, 0.114)) * 1.0;
        float3 glintColor = glint + u.coreColor.rgb * core * 0.16;
        color += glintColor * outerLine;
        alpha += (strength + core * 0.16) * outerLine;
        // A sheen's front runs along the edge as a bright glint, white-hot where it is strongest.
        float3 sheenGlint = mix(edgeSheenColor, u.coreColor.rgb, smoothstep(0.6, 1.1, edgeSheen)) * edgeSheen * 0.9;
        color += sheenGlint * outerLine;
        alpha += edgeSheen * 0.9 * outerLine;
    }
    float innerLine = dictationBand(d, -2.6, 0.3, aa);
    if (innerLine > 0.0) {
        float3 reflection = dictationFarReflection(edgePoint, normal, 14.0, u) * (0.12 + 0.08 * level);
        float strength = dot(reflection, float3(0.299, 0.587, 0.114)) * 1.6;
        color += reflection * innerLine;
        alpha += strength * innerLine;
    }

    // Glitter where the rim is lit.
    {
        float sparkleTotal;
        float3 sparkles = dictationSparkles(edgePoint, normal, d, illuminationTotal, u, sparkleTotal);
        color += sparkles * 0.6;
        alpha += sparkleTotal * 0.6;
    }

    // A faint line along the edge so the glass keeps its shape between the lights, lit from above.
    {
        float line = dictationBand(d, -0.45, 0.35, aa);
        float topLight = 0.55 + 0.45 * max(-normal.y, 0.0);
        float lineStrength = (0.12 + 0.1 * level) * topLight * (1.0 + u.isDark * 0.6);
        color += u.haloColor.rgb * lineStrength * line;
        alpha += lineStrength * line;
    }

    return dictationPremultiplied(color * presence, alpha * presence);
}
