#include <metal_stdlib>
using namespace metal;

// Apple's upscaler (VTLowLatencySuperResolutionScaler) takes 420v (video range) only, and calls deliver 420f (full
// range). These two kernels go there and back: a frame is copied into the upscaler's padded input as video range, and
// its output is converted to RGBA with the same BT.601 matrix as CallScreenShaders' videoBiPlanarToRGBA after
// expanding the range. Self-contained (metal_stdlib only): CallVideoFilter's host tests compile this file alone.

// One thread per luma pixel; the threads inside the chroma plane also write chroma.
kernel void callVideoNV12ToVideoRange(
    texture2d<half, access::read> srcY [[ texture(0) ]],
    texture2d<half, access::read> srcUV [[ texture(1) ]],
    texture2d<half, access::write> dstY [[ texture(2) ]],
    texture2d<half, access::write> dstUV [[ texture(3) ]],
    constant uint &sourceIsFullRange [[ buffer(0) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    if (gid.x < min(srcY.get_width(), dstY.get_width()) && gid.y < min(srcY.get_height(), dstY.get_height())) {
        float y = float(srcY.read(gid).r);
        if (sourceIsFullRange != 0) {
            y = 16.0 / 255.0 + y * (219.0 / 255.0);
        }
        dstY.write(half4(half(y), 0.0h, 0.0h, 1.0h), gid);
    }
    if (gid.x < min(srcUV.get_width(), dstUV.get_width()) && gid.y < min(srcUV.get_height(), dstUV.get_height())) {
        float2 c = float2(srcUV.read(gid).rg);
        if (sourceIsFullRange != 0) {
            c = 128.0 / 255.0 + (c - 128.0 / 255.0) * (224.0 / 255.0);
        }
        dstUV.write(half4(half(c.x), half(c.y), 0.0h, 1.0h), gid);
    }
}

kernel void callVideoBiPlanarVideoRangeToRGBA(
    texture2d<half, access::read> inTextureY [[ texture(0) ]],
    texture2d<half, access::read> inTextureUV [[ texture(1) ]],
    texture2d<half, access::write> outTexture [[ texture(2) ]],
    uint2 gid [[ thread_position_in_grid ]]
) {
    if (gid.x >= outTexture.get_width() || gid.y >= outTexture.get_height()) {
        return;
    }
    float y = (float(inTextureY.read(gid).r) - 16.0 / 255.0) * (255.0 / 219.0);
    float2 uv = (float2(inTextureUV.read(gid / 2).rg) - 128.0 / 255.0) * (255.0 / 224.0);
    float u = uv.x;
    float v = uv.y;

    float3 color = float3(y + 1.403 * v, y - 0.344 * u - 0.714 * v, y + 1.770 * u);
    outTexture.write(half4(half3(saturate(color)), 1.0h), gid);
}
