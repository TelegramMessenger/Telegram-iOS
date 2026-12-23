#include <metal_stdlib>

using namespace metal;

// A picture breaking up into dust, and gathering back out of it (`ChatInputDictationDustView`). Each particle is a
// point-sized square of the picture whose way is worked out from the time alone, so the same dust plays backwards.

struct ChatInputDictationDustUniforms {
    // The picture's place in the render target: 0...1, y up.
    float4 rect;
    // The picture, in points.
    float2 size;
    // Particles across and down.
    uint2 resolution;
    // Seconds into the break-up.
    float time;
    // How long the break-up takes to cross the picture, left to right.
    float sweep;
};

struct ChatInputDictationDustVertexOut {
    float4 position [[position]];
    float2 uv;
    float alpha;
};

constant static float2 chatInputDictationDustQuad[6] = {
    float2(0.0, 0.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 0.0),
    float2(0.0, 1.0),
    float2(1.0, 1.0)
};

// 0...1, the same for a particle and salt every time (PCG hash).
static float chatInputDictationDustRandom(uint index, uint salt) {
    uint x = index * 747796405u + salt * 2891336453u + 2654435769u;
    x = ((x >> ((x >> 28u) + 4u)) ^ x) * 277803737u;
    x = (x >> 22u) ^ x;
    return float(x & 0xffffffu) / 16777216.0;
}

vertex ChatInputDictationDustVertexOut chatInputDictationDustVertex(
    constant ChatInputDictationDustUniforms &uniforms [[ buffer(0) ]],
    uint vid [[ vertex_id ]],
    uint particle [[ instance_id ]]
) {
    ChatInputDictationDustVertexOut out;
    float2 quad = chatInputDictationDustQuad[vid];

    uint column = particle % uniforms.resolution.x;
    uint row = particle / uniforms.resolution.x;
    float2 cell = uniforms.size / float2(uniforms.resolution);
    // From the picture's top left, y down.
    float2 base = float2(float(column), float(row)) * cell;
    out.uv = (base + quad * cell) / uniforms.size;

    // It lets go from the left, each column a moment after the one before it, give or take. The jitter (0.04 s) and
    // the longest lifetime (0.45 s) are in the view's `duration` too.
    float across = float(column) / max(1.0, float(uniforms.resolution.x) - 1.0);
    float release = across * uniforms.sweep + chatInputDictationDustRandom(particle, 1u) * 0.04;
    float lifetime = 0.2 + chatInputDictationDustRandom(particle, 2u) * 0.25;
    float age = clamp(uniforms.time - release, 0.0, lifetime);
    // Its speed builds over a moment rather than being there at once.
    const float ramp = 0.07;
    float t = age < ramp ? age * age / (2.0 * ramp) : age - ramp * 0.5;
    float angle = chatInputDictationDustRandom(particle, 3u) * 6.2831853;
    float speed = 40.0 + chatInputDictationDustRandom(particle, 4u) * 100.0;
    float2 velocity = float2(cos(angle), sin(angle)) * speed;
    // Carried up and to the right, as if by a breath of air.
    const float2 acceleration = float2(110.0, -650.0);
    float2 offset = velocity * t + 0.5 * acceleration * t * t;

    float2 position = base + offset + quad * cell;
    float2 local = float2(position.x / uniforms.size.x, 1.0 - position.y / uniforms.size.y);
    float2 target = uniforms.rect.xy + local * uniforms.rect.zw;
    out.position = float4(target * 2.0 - 1.0, 0.0, 1.0);
    // It fades out at the end of its way (and so, played backwards, fades in at the start of it).
    out.alpha = clamp((lifetime - age) / 0.12, 0.0, 1.0);
    return out;
}

fragment half4 chatInputDictationDustFragment(
    ChatInputDictationDustVertexOut in [[ stage_in ]],
    texture2d<half, access::sample> picture [[ texture(0) ]]
) {
    constexpr sampler pictureSampler(coord::normalized, address::clamp_to_edge, filter::linear);
    // Premultiplied.
    half4 color = picture.sample(pictureSampler, in.uv);
    return color * half(in.alpha);
}
