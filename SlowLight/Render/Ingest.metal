#include "Shared.metal.h"

constant int outlineReach = 3;

/// Where a place in 0...1 of the ring's picture is in the camera's, of which only the middle is used.
static float2 sourceUV(float2 uv, constant IngestUniforms &u) { return 0.5 + (uv - 0.5) / u.zoom; }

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
    luma.write(sourceLuma.sample(linear, sourceUV((float2(at) + 0.5) / float2(size), u)), at, u.layer);
    uint2 half_size = size / 2;
    if (any(at >= half_size)) { return; }
    chroma.write(sourceChroma.sample(linear, sourceUV((float2(at) + 0.5) / float2(half_size), u)), at, u.layer);
}

static bool usable(float z) { return isfinite(z) && z > 0; }

/// The depth camera's picture on the ring's grid. Nearest, because a mean across an outline is the depth of nothing.
struct SourceDepth {
    texture2d<float, access::read> planar;
    texture2d<uint, access::read> confidence;
    constant IngestUniforms &u;
    float2 size;

    template <typename T> uint2 texel(uint2 at, texture2d<T, access::read> source) const {
        float2 pixels = float2(source.get_width(), source.get_height());
        return uint2(sourceUV((float2(at) + 0.5) / size, u) * pixels);
    }
    float z(uint2 at) const { return planar.read(texel(at, planar)).r; }
    bool isSure(uint2 at) const { return confidence.read(texel(at, confidence)).r > 0; }
};

/// See DepthRepair.swift, which this must match.
kernel void ingest_depth(constant IngestUniforms &u [[buffer(0)]],
                         texture2d<float, access::read> planar [[texture(0)]],
                         texture2d<uint, access::read> confidence [[texture(1)]],
                         texture2d<float, access::write> radial [[texture(2)]],
                         uint2 at [[thread_position_in_grid]]) {
    uint2 size = uint2(radial.get_width(), radial.get_height());
    if (any(at >= size)) { return; }
    SourceDepth source = { planar, confidence, u, float2(size) };
    float z = source.z(at);
    if (!usable(z) || !source.isSure(at)) {
        float good[25];
        uint count = 0;
        for (int dy = -2; dy <= 2; dy++) {
            for (int dx = -2; dx <= 2; dx++) {
                int2 n = int2(at) + int2(dx, dy);
                if (any(n < 0) || any(n >= int2(size))) { continue; }
                float value = source.z(uint2(n));
                if (!usable(value) || !source.isSure(uint2(n))) { continue; }
                uint slot = count++;
                while (slot > 0 && good[slot - 1] > value) { good[slot] = good[slot - 1]; slot--; }
                good[slot] = value;
            }
        }
        if (count >= 3) {
            z = good[count / 2];
        } else if (!usable(z)) {
            radial.write(unknownDepth, at);
            return;
        }
    }
    float2 uv = (float2(at) + 0.5) / float2(size);
    float scale = length(float3((uv - u.intrinsics.zw) / u.intrinsics.xy, 1));
    radial.write(min(z * scale, u.dmax), at);
}

/// See DepthRepair.besideOutlines, which this must match.
kernel void ingest_outlines(constant IngestUniforms &u [[buffer(0)]],
                            texture2d<float, access::read> radial [[texture(0)]],
                            texture2d_array<float, access::write> stored [[texture(1)]],
                            uint2 at [[thread_position_in_grid]]) {
    int2 size = int2(radial.get_width(), radial.get_height()), middle = int2(at);
    if (any(middle >= size)) { return; }
    float here = radial.read(at).r;
    bool isClear = true;
    int2 low = max(middle - outlineReach, 0), high = min(middle + outlineReach, size - 1);
    for (int y = low.y; y <= high.y && isClear; y++) {
        for (int x = low.x; x <= high.x; x++) {
            float there = radial.read(uint2(x, y)).r;
            if (there > 0 && there < here && !isOneSurface(there, here)) { isClear = false; break; }
        }
    }
    stored.write(isClear ? here : -here, at, u.layer);
}
