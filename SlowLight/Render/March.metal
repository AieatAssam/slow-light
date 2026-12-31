#include "Shared.metal.h"

constant float reachTolerance = 1e-6;
constant float sweptMinimumTolerance = 0.02;
constant float sweptTexels = 1.5;
constant float nearestProjectable = 0.01;

/// See Marcher.swift, which this must match.
kernel void march(constant FrameUniforms &frame [[buffer(0)]],
                  constant SliceRow *rows [[buffer(1)]],
                  device MarchTexel *result [[buffer(2)]],
                  texture2d_array<float, access::read> radialDepth [[texture(0)]],
                  uint2 at [[thread_position_in_grid]]) {
    uint2 size = uint2(radialDepth.get_width(), radialDepth.get_height());
    if (any(at >= size)) { return; }
    float3 ray = cameraRay((float2(at) + 0.5) / float2(size), frame.nowIntrinsics);
    MarchTexel found = { 0, OutcomeNoData, 0 };
    bool open = false;
    float seen = 0;

    for (uint k = 0; k < frame.rowCount; k++) {
        constant SliceRow &row = rows[k];
        uint2 texel = at;
        float rho = 0, cameraToRay = 0;
        if (k > 0) {
            float3 origin = row.sliceFromNow.columns[3].xyz;
            float3 direction = (row.sliceFromNow * float4(ray, 0)).xyz;
            float3 point = origin + direction * row.reach;
            if (point.z > -nearestProjectable) { open = false; continue; }
            float2 uv = row.intrinsics.zw + row.intrinsics.xy * float2(point.x, -point.y) / -point.z;
            if (any(uv < 0) || any(uv >= 1)) { open = false; continue; }
            texel = min(uint2(uv * float2(size)), size - 1);
            rho = length(point);
            cameraToRay = length(origin - dot(origin, direction) * direction);
        }
        float depth = radialDepth.read(texel, row.layer).r;
        if (depth <= 0) { open = false; continue; }

        if (depth >= frame.dmax || depth > rho + reachTolerance) {
            open = true;
            seen = depth;
        } else if (rho - depth <= row.eps) {
            found = { ushort(k), OutcomeHit, row.reach - (rho - depth) };
            break;
        } else if (open && cameraToRay * (1 - depth / rho)
                   <= max(sweptMinimumTolerance, sweptTexels * depth / (row.intrinsics.x * size.x))) {
            found = { ushort(k - 1), OutcomeSwept, min(seen, frame.dmax) };
            break;
        } else {
            open = false;
        }
        if (row.reach >= frame.dmax - reachTolerance) {
            if (open) { found = { ushort(k), OutcomeHorizon, frame.dmax }; }
            break;
        }
    }
    result[at.y * size.x + at.x] = found;
}
