#include "Shared.metal.h"

constant float reachTolerance = 1e-6;
constant float sweptMinimumTolerance = 0.02;
constant float sweptTexels = 1.5;
constant float nearestProjectable = 0.01;
constant float leastShift = 0.5;
constant float hitTexels = 1;

struct Depths {
    texture2d_array<float, access::read> radial;

    uint2 size() const { return uint2(radial.get_width(), radial.get_height()); }

    float at(float2 uv, uint layer) const {
        if (any(uv < 0) || any(uv >= 1)) { return unknownDepth; }
        return abs(radial.read(min(uint2(uv * float2(size())), size() - 1), layer).r);
    }

    bool see(constant SliceRow &row, float3 ray, float distance, float dmax) const {
        float3 origin = row.sliceFromNow.columns[3].xyz, direction = (row.sliceFromNow * float4(ray, 0)).xyz;
        float3 point = origin + direction * distance;
        if (point.z >= 0) { return false; }
        float2 uv = project(point, row.intrinsics);
        float seen = at(uv, row.layer);
        if (seen <= 0 || !isOneSurface(seen, min(length(point), dmax))) { return false; }

        float3 nearer = origin + direction * distance / 2;
        if (nearer.z >= 0) { return true; }
        float2 shift = (project(nearer, row.intrinsics) - uv) * float2(size());
        if (length(shift) <= leastShift) { return true; }
        float beside = at(uv - normalize(shift) / float2(size()), row.layer);
        if (beside <= 0 || beside >= seen || isOneSurface(beside, seen)) { return true; }
        float3 outline = origin + direction * beside;
        return outline.z >= 0 || length((project(outline, row.intrinsics) - uv) * float2(size())) <= leastShift;
    }
};

struct Marcher {
    constant FrameUniforms &frame;
    constant SliceRow *rows;
    Depths depths;

    MarchTexel march(uint2 at, float3 ray, bool onlyClear, thread bool &skipped) const {
        const MarchTexel nothing = { 0, OutcomeNoData, 0 };
        uint2 size = depths.size();
        bool open = false;
        uint openAt = 0;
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
                float2 uv = project(point, row.intrinsics);
                if (any(uv < 0) || any(uv >= 1)) { open = false; continue; }
                texel = min(uint2(uv * float2(size)), size - 1);
                rho = length(point);
                cameraToRay = length(origin - dot(origin, direction) * direction);
            }
            float stored = depths.radial.read(texel, row.layer).r, depth = abs(stored);
            if (stored == unknownDepth) { open = false; continue; }

            if (onlyClear && stored < 0) {
                skipped = true;
            } else if (depth >= frame.dmax || depth > rho + reachTolerance) {
                open = true;
                openAt = k;
                seen = depth;
            } else {
                float distance = row.reach - (rho - depth);
                float background = min(seen, frame.dmax);
                float offRay = rho > 0 ? cameraToRay * (1 - depth / rho) : 0;
                float texelWidth = depth / (row.intrinsics.x * size.x);
                bool isAhead = open && isOneSurface(seen, depth);
                float tolerance = open && !isAhead ? row.reach - rows[k - 1].reach : row.eps;
                if (rho - depth <= tolerance) {
                    if ((isAhead || offRay <= hitTexels * texelWidth) && depths.see(row, ray, distance, frame.dmax)) {
                        return { ushort(k), OutcomeHit, distance };
                    }
                } else if (open && offRay <= max(sweptMinimumTolerance, sweptTexels * texelWidth)
                           && depths.see(rows[openAt], ray, background, frame.dmax)) {
                    return { ushort(openAt), ushort(isAhead && openAt < k - 1 ? OutcomeHit : OutcomeSwept), background };
                }
                open = false;
            }
            if (row.reach >= frame.dmax - reachTolerance) {
                return open && (openAt == k || seen >= frame.dmax) ? MarchTexel{ ushort(openAt), OutcomeHorizon, frame.dmax } : nothing;
            }
        }
        return nothing;
    }
};

/// See Marcher.swift, which this must match.
kernel void march(constant FrameUniforms &frame [[buffer(0)]],
                  constant SliceRow *rows [[buffer(1)]],
                  device MarchTexel *result [[buffer(2)]],
                  texture2d_array<float, access::read> radialDepth [[texture(0)]],
                  uint2 at [[thread_position_in_grid]]) {
    Marcher marcher = { frame, rows, { radialDepth } };
    uint2 size = marcher.depths.size();
    if (any(at >= size)) { return; }
    float3 ray = cameraRay((float2(at) + 0.5) / float2(size), frame.nowIntrinsics);
    bool skipped = false;
    MarchTexel found = marcher.march(at, ray, true, skipped);
    if (found.outcome == OutcomeNoData && skipped) { found = marcher.march(at, ray, false, skipped); }
    result[at.y * size.x + at.x] = found;
}
