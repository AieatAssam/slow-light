#include "Shared.metal.h"

/// Scales the camera image into the top left `colourWidth` x `colourHeight` of the ring layer.
kernel void ingest_colour(constant IngestUniforms &u [[buffer(0)]],
                          texture2d<float> sourceLuma [[texture(0)]],
                          texture2d<float> sourceChroma [[texture(1)]],
                          texture2d_array<float, access::write> luma [[texture(2)]],
                          texture2d_array<float, access::write> chroma [[texture(3)]],
                          uint2 at [[thread_position_in_grid]]) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    uint2 size = uint2(u.colourWidth, u.colourHeight);
    if (any(at >= size)) { return; }
    luma.write(sourceLuma.sample(linear, (float2(at) + 0.5) / float2(size)), at, u.layer);
    uint2 half_size = size / 2;
    if (any(at >= half_size)) { return; }
    chroma.write(sourceChroma.sample(linear, (float2(at) + 0.5) / float2(half_size)), at, u.layer);
}

static bool usable(float z) { return isfinite(z) && z > 0; }

/// See DepthRepair.swift, which this must match.
kernel void ingest_depth(constant IngestUniforms &u [[buffer(0)]],
                         texture2d<float, access::read> planar [[texture(0)]],
                         texture2d<uint, access::read> confidence [[texture(1)]],
                         texture2d_array<float, access::write> radial [[texture(2)]],
                         uint2 at [[thread_position_in_grid]]) {
    uint2 size = uint2(radial.get_width(), radial.get_height());
    if (any(at >= size)) { return; }
    float z = planar.read(at).r;
    if (!usable(z) || confidence.read(at).r == 0) {
        float good[25];
        uint count = 0;
        for (int dy = -2; dy <= 2; dy++) {
            for (int dx = -2; dx <= 2; dx++) {
                int2 n = int2(at) + int2(dx, dy);
                if (any(n < 0) || any(n >= int2(size))) { continue; }
                float value = planar.read(uint2(n)).r;
                if (!usable(value) || confidence.read(uint2(n)).r == 0) { continue; }
                uint slot = count++;
                while (slot > 0 && good[slot - 1] > value) { good[slot] = good[slot - 1]; slot--; }
                good[slot] = value;
            }
        }
        if (count >= 3) {
            z = good[count / 2];
        } else if (!usable(z)) {
            radial.write(unknownDepth, at, u.layer);
            return;
        }
    }
    float2 uv = (float2(at) + 0.5) / float2(size);
    float scale = length(float3((uv - u.intrinsics.zw) / u.intrinsics.xy, 1));
    radial.write(min(z * scale, u.dmax), at, u.layer);
}
