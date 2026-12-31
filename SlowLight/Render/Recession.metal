#include "Shared.metal.h"

constant float fastest = 4;
constant float disagreement = 0.3;
constant int spread = 3;
constant float2 deadZone = float2(0.12, 0.24);
constant float nearestProjectable = 0.01;

struct Past {
    constant FrameUniforms &frame;
    constant SliceRow *rows;
    texture2d_array<float, access::read> radialDepth;

    /// See DepthImages.smoothValue. Not positive when unknown.
    float smoothDepth(float2 uv, uint layer) const {
        if (any(uv < 0) || any(uv >= 1)) { return unknownDepth; }
        int2 size = int2(radialDepth.get_width(), radialDepth.get_height());
        float2 at = uv * float2(size) - 0.5;
        int2 corner = int2(floor(at));
        float2 f = at - float2(corner);
        float low = INFINITY, high = 0, sum = 0;
        for (uint i = 0; i < 4; i++) {
            int2 step = int2(i & 1, i >> 1);
            float depth = abs(radialDepth.read(uint2(clamp(corner + step, int2(0), size - 1)), layer).r);
            if (depth <= 0 || depth >= frame.dmax) { return unknownDepth; }
            float2 side = select(1 - f, f, step == 1);
            low = min(low, depth);
            high = max(high, depth);
            sum += depth * side.x * side.y;
        }
        return isOneSurface(low, high) ? sum : unknownDepth;
    }

    /// How far behind the surface that slice j saw there the point lies. NAN when unknown.
    float behind(uint j, float3 point) const {
        float3 there = (rows[j].sliceFromNow * float4(point, 1)).xyz;
        if (there.z >= -nearestProjectable) { return NAN; }
        float seen = smoothDepth(project(there, rows[j].intrinsics), rows[j].layer);
        return seen > 0 ? length(there) - seen : NAN;
    }

    /// The speed, and how far to trust it: not at all when unknown.
    float2 speed(MarchTexel texel, float3 ray) const {
        uint k = texel.k, near = rows[k].earlier, far = rows[k].earliest;
        if (near == 0) { return 0; }
        float3 point = ray * texel.distance;
        float now = behind(k, point);
        float recent = (behind(near, point) - now) / (rows[near].age - rows[k].age);
        float older = (behind(far, point) - now) / (rows[far].age - rows[k].age);
        float speed = (recent + older) / 2, trust = 1 - abs(recent - older) / disagreement;
        // Comparisons with NAN are false.
        return trust > 0 && abs(speed) < fastest ? float2(speed, trust) : 0;
    }
};

/// See Recession.swift, which this and the next must match. NAN where too few texels have a speed.
kernel void recession_mean(constant FrameUniforms &frame [[buffer(0)]],
                           constant SliceRow *rows [[buffer(1)]],
                           const device MarchTexel *march [[buffer(2)]],
                           device float *means [[buffer(3)]],
                           texture2d_array<float, access::read> radialDepth [[texture(0)]],
                           uint2 at [[thread_position_in_grid]]) {
    int2 size = int2(radialDepth.get_width(), radialDepth.get_height()), middle = int2(at);
    if (any(middle >= size)) { return; }
    Past past = { frame, rows, radialDepth };
    MarchTexel here = march[middle.y * size.x + middle.x];
    float sum = 0, weight = 0, count = 0, around = 0;
    if (here.outcome == OutcomeHit) {
        int2 low = max(middle - 1, 0), high = min(middle + 1, size - 1);
        for (int y = low.y; y <= high.y; y++) {
            for (int x = low.x; x <= high.x; x++) {
                around += 1;
                MarchTexel texel = march[y * size.x + x];
                if (texel.outcome != OutcomeHit || !isOneSurface(texel.distance, here.distance)) { continue; }
                float2 speed = past.speed(texel, cameraRay((float2(x, y) + 0.5) / float2(size), frame.nowIntrinsics));
                if (speed.y <= 0) { continue; }
                sum += speed.x * speed.y;
                weight += speed.y;
                count += 1;
            }
        }
    }
    means[middle.y * size.x + middle.x] = count > 0.75 * around ? sum / weight : NAN;
}

kernel void recession(const device MarchTexel *march [[buffer(2)]],
                      const device float *means [[buffer(3)]],
                      device float *result [[buffer(4)]],
                      texture2d_array<float, access::read> radialDepth [[texture(0)]],
                      uint2 at [[thread_position_in_grid]]) {
    int2 size = int2(radialDepth.get_width(), radialDepth.get_height()), middle = int2(at);
    if (any(middle >= size)) { return; }
    uint index = middle.y * size.x + middle.x;
    float mean = means[index];
    if (march[index].outcome != OutcomeHit) {
        mean = 0;
    } else if (isnan(mean)) {
        float sum = 0, count = 0;
        int2 low = max(middle - spread, 0), high = min(middle + spread, size - 1);
        for (int y = low.y; y <= high.y; y++) {
            for (int x = low.x; x <= high.x; x++) {
                uint near = y * size.x + x;
                if (isnan(means[near]) || !isOneSurface(march[near].distance, march[index].distance)) { continue; }
                sum += means[near];
                count += 1;
            }
        }
        mean = count > 0 ? sum / count : 0;
    }
    result[index] = mean * smoothstep(deadZone.x, deadZone.y, abs(mean));
}
