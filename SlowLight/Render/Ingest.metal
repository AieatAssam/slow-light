#include "Shared.metal.h"

constant int outlineReach = 3, growthReach = 2, moverReach = 3;
constant uint maximumReferences = 6;
constant uint2 depthGrid = uint2(256, 192);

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

/// How different two colours are. From 1 on, neither the camera's adapting nor its noise explains it.
static float difference(float3 a, float3 b) {
    return max(length(a.yz - b.yz) / 0.045, abs(log((a.x + 0.05) / (b.x + 0.05))) / 0.3);
}

/// The mean colour of a depth texel, as luma and chroma.
static float3 meanColour(float2 uv, float scale, uint layer, texture2d_array<float> luma, texture2d_array<float> chroma) {
    constexpr sampler linear(filter::linear, address::clamp_to_edge);
    float2 step = 0.25 / float2(depthGrid);
    float3 sum = 0;
    for (uint i = 0; i < 4; i++) {
        float2 at = saturate(uv + step * float2(i & 1 ? 1 : -1, i & 2 ? 1 : -1));
        // Half a texel inside, because a half scale slice fills only a part of its layer.
        float2 inLuma = min(at * scale, scale - 0.5 / float2(luma.get_width(), luma.get_height()));
        float2 inChroma = min(at * scale, scale - 0.5 / float2(chroma.get_width(), chroma.get_height()));
        sum += float3(luma.sample(linear, inLuma, layer).r, chroma.sample(linear, inChroma, layer).rg);
    }
    return sum / 4;
}

/// The depth camera misses whole fingers while a hand waves, and gives the wall behind them or something in between. Then
/// the history would paint the fingers on the wall. This finds such places: the colour is not the one that any of some
/// earlier slices saw there, and the depth is either the same as then or not sure.
kernel void ingest_doubt(constant IngestUniforms &u [[buffer(0)]],
                         constant SliceRow *references [[buffer(1)]],
                         texture2d<float, access::read> radial [[texture(0)]],
                         texture2d<uint, access::read> confidence [[texture(1)]],
                         texture2d_array<float> luma [[texture(2)]],
                         texture2d_array<float> chroma [[texture(3)]],
                         texture2d_array<float, access::read> stored [[texture(4)]],
                         texture2d<uint, access::write> doubt [[texture(5)]],
                         uint2 at [[thread_position_in_grid]]) {
    int2 size = int2(radial.get_width(), radial.get_height());
    float depth = radial.read(at).r;
    float2 uv = (float2(at) + 0.5) / float2(size);
    uint2 pixels = uint2(confidence.get_width(), confidence.get_height());
    bool isSure = confidence.read(uint2(sourceUV(uv, u) * float2(pixels))).r > 1;
    float3 ray = cameraRay(uv, u.intrinsics);
    float3 colour = meanColour(uv, float(u.colourWidth) / luma.get_width(), u.layer, luma, chroma);

    float distances[maximumReferences], differences[maximumReferences];
    float background = 0;
    for (uint i = 0; i < u.referenceCount; i++) {
        constant SliceRow &row = references[i];
        distances[i] = 0;
        float distance = depth, before = 0;
        float2 seenAt = 0;
        bool isSeen = depth != unknownDepth;
        // Once with this depth, and once more with what the slice saw there when that is further.
        for (uint step = 0; step < 2 && isSeen; step++) {
            float3 point = (row.sliceFromNow * float4(ray * distance, 1)).xyz;
            seenAt = project(point, row.intrinsics);
            if (point.z >= 0 || any(seenAt < 0) || any(seenAt >= 1)) { isSeen = false; break; }
            before = stored.read(uint2(seenAt * float2(size)), row.layer).r;
            // Negative depth, beside an outline, can have the colour of something else.
            isSeen = before > 0 && (step == 0 || isOneSurface(before, min(length(point), u.dmax)));
            if (step == 0) { distance = max(distance, before); }
        }
        if (!isSeen) { continue; }
        distances[i] = distance;
        background = max(background, distance);
        // The phone's place is not exact, so the best of the texels around counts.
        differences[i] = INFINITY;
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) {
                float2 beside = seenAt + float2(x, y) / float2(size);
                differences[i] = min(differences[i], difference(colour, meanColour(beside, row.colourScale, row.layer, luma, chroma)));
            }
        }
    }
    // Only what is furthest was the background. Nearer, a slice saw something that moved too. One in three may be wrong.
    uint count = 0, likely = 0, unlike = 0;
    for (uint i = 0; i < u.referenceCount; i++) {
        if (distances[i] <= 0 || !isOneSurface(distances[i], background)) { continue; }
        count++;
        likely += differences[i] > 0.6;
        unlike += differences[i] > 1;
    }
    bool isNew = !isOneSurface(depth, background), isLikely = likely * 3 >= count * 2, isUnlike = unlike * 3 >= count * 2;
    uint found = 0;
    if (count > 0 && isSure && isNew) {
        found = isLikely ? DoubtMover | DoubtPossible | (isUnlike ? DoubtMissed : 0) : 0;
    } else if (count > 0) {
        found = (isLikely ? DoubtPossible : 0) | (isUnlike ? DoubtMissed : 0) | (isNew ? DoubtFalseDepth : 0);
    }
    doubt.write(found, at);
}

/// The depth of movers, for ingest_grow to spread, without their rims and without spots too small to believe. What stood
/// there all the time has lost no finger.
kernel void ingest_movers(texture2d<float, access::read> radial [[texture(0)]],
                          texture2d<uint, access::read> doubt [[texture(1)]],
                          texture2d<float, access::write> movers [[texture(2)]],
                          uint2 at [[thread_position_in_grid]]) {
    int2 size = int2(radial.get_width(), radial.get_height()), middle = int2(at);
    int2 low = max(middle - moverReach, 0), high = min(middle + moverReach, size - 1);
    bool isInside = true;
    for (int y = low.y; y <= high.y && isInside; y++) {
        for (int x = low.x; x <= high.x && isInside; x++) { isInside = doubt.read(uint2(x, y)).r & DoubtMover; }
    }
    movers.write(isInside ? radial.read(at).r : unknownDepth, at);
}

/// Spreads the depth of nearer things through the doubtful places beside them, `growthReach` texels at a time: a palm's into
/// its fingers.
kernel void ingest_grow(texture2d<float, access::read> radial [[texture(0)]],
                        texture2d<uint, access::read> doubt [[texture(1)]],
                        texture2d<float, access::read> before [[texture(2)]],
                        texture2d<float, access::write> after [[texture(3)]],
                        uint2 at [[thread_position_in_grid]]) {
    float found = before.read(at).r;
    // The first to arrive stays, or a whole finger would get the depth of the nearest part of the arm.
    if (found == unknownDepth && (doubt.read(at).r & DoubtPossible)) {
        int2 size = int2(radial.get_width(), radial.get_height()), middle = int2(at);
        int2 low = max(middle - growthReach, 0), high = min(middle + growthReach, size - 1);
        float here = radial.read(at).r;
        int closest = INT_MAX;
        for (int y = low.y; y <= high.y; y++) {
            for (int x = low.x; x <= high.x; x++) {
                float there = before.read(uint2(x, y)).r;
                int2 way = int2(x, y) - middle;
                int apart = way.x * way.x + way.y * way.y;
                if (apart < closest && there > 0 && (there < here || isOneSurface(there, here))) { closest = apart; found = there; }
            }
        }
    }
    after.write(found, at);
}

/// The depth to keep: that of the nearer thing where its colour is, and negative where the depth is of nothing at all.
kernel void ingest_settle(texture2d<float, access::read> radial [[texture(0)]],
                          texture2d<uint, access::read> doubt [[texture(1)]],
                          texture2d<float, access::read> grown [[texture(2)]],
                          texture2d<float, access::write> settled [[texture(3)]],
                          uint2 at [[thread_position_in_grid]]) {
    int2 size = int2(radial.get_width(), radial.get_height()), middle = int2(at);
    uint count = 0;
    for (int y = max(middle.y - 1, 0); y <= min(middle.y + 1, size.y - 1); y++) {
        for (int x = max(middle.x - 1, 0); x <= min(middle.x + 1, size.x - 1); x++) {
            if (doubt.read(uint2(x, y)).r & DoubtMissed) { count++; }
        }
    }
    uint found = doubt.read(at).r;
    float here = radial.read(at).r, nearer = grown.read(at).r;
    bool isMissed = (found & DoubtPossible) && count >= 3 && nearer > 0;
    if (isMissed && !isOneSurface(nearer, here)) {
        here = nearer;
    } else if (!isMissed && (found & DoubtFalseDepth)) {
        here = -here;
    }
    settled.write(here, at);
}

/// See DepthRepair.besideOutlines, which this must match. Depth that is negative already stays so.
kernel void ingest_outlines(constant IngestUniforms &u [[buffer(0)]],
                            texture2d<float, access::read> radial [[texture(0)]],
                            texture2d_array<float, access::write> stored [[texture(1)]],
                            uint2 at [[thread_position_in_grid]]) {
    int2 size = int2(radial.get_width(), radial.get_height()), middle = int2(at);
    if (any(middle >= size)) { return; }
    float here = radial.read(at).r;
    bool isClear = here >= 0;
    here = abs(here);
    int2 low = max(middle - outlineReach, 0), high = min(middle + outlineReach, size - 1);
    for (int y = low.y; y <= high.y && isClear; y++) {
        for (int x = low.x; x <= high.x; x++) {
            float there = radial.read(uint2(x, y)).r;
            if (there > 0 && there < here && !isOneSurface(there, here)) { isClear = false; break; }
        }
    }
    stored.write(isClear ? here : -here, at, u.layer);
}
