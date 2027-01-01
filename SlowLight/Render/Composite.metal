#include "Shared.metal.h"

constant float guideSharpness = 0.01;
/// Of the frequency. Further, and only red or blue would be left.
constant float2 shiftRange = float2(0.77, 1.3);
constant float2 headlightRange = float2(0.35, 2.5);
constant float shiftStrength = 35;
/// Of the picture's width.
constant float ringRadii[3] = { 0.05, 0.11, 0.22 };

struct Seen {
    float3 colour;
    float distance;
    /// Metres per second away from the phone.
    float recession;
};

struct ViewVertex {
    float4 position [[position]];
    float2 uv;
};

vertex ViewVertex composite_vertex(uint id [[vertex_id]]) {
    float2 corner = float2((id << 1) & 2, id & 2);
    return { float4(corner.x * 2 - 1, 1 - corner.y * 2, 0, 1), corner };
}

struct History {
    constant SliceRow *rows;
    texture2d_array<float> luma;
    texture2d_array<float> chroma;
    texture2d_array<float, access::read> radialDepth;

    /// Where slice k saw the point `distance` along the current ray.
    float2 uvInSlice(uint k, float3 ray, float distance) const {
        constant SliceRow &row = rows[k];
        float3 point = (row.sliceFromNow * float4(ray * distance, 1)).xyz;
        return saturate(project(point, row.intrinsics));
    }

    float3 colour(uint k, float2 uv) const {
        constexpr sampler linear(filter::linear, address::clamp_to_edge);
        constant SliceRow &row = rows[k];
        float2 lumaTexel = 0.5 / float2(luma.get_width(), luma.get_height());
        float2 chromaTexel = 0.5 / float2(chroma.get_width(), chroma.get_height());
        // A half scale slice fills a quarter of the layer; the rest holds an older picture.
        float2 inLayer = uv * row.colourScale;
        float y = luma.sample(linear, clamp(inLayer, lumaTexel, row.colourScale - lumaTexel), row.layer).r;
        float2 c = chroma.sample(linear, clamp(inLayer, chromaTexel, row.colourScale - chromaTexel), row.layer).rg;
        return rgbFromYCC(float3(y, c));
    }

    float light(uint k, float2 uv) const {
        constexpr sampler linear(filter::linear, address::clamp_to_edge);
        return luma.sample(linear, uv * rows[k].colourScale, rows[k].layer).r;
    }

    /// Negative beside a nearer outline.
    float depth(uint k, float2 uv) const {
        uint2 size = uint2(radialDepth.get_width(), radialDepth.get_height());
        return radialDepth.read(min(uint2(uv * float2(size)), size - 1), rows[k].layer).r;
    }
};

/// The room as one colour of light shows it, or all of them when they are equally fast.
struct Layer {
    constant FrameUniforms &frame;
    const device MarchTexel *march;
    const device float *recession;
    History history;

    bool needsRecession() const { return frame.flags & (FrameFlagRedShift | FrameFlagHeadlight); }
};

struct Candidate {
    MarchTexel texel;
    float2 uv;
    float weight;
    float recession;
};

/// Rows older than `k` until light from `distance` has had time to arrive.
static uint rowOfArrival(uint k, float distance, thread const Layer &layer) {
    while (k + 1 < layer.frame.rowCount && layer.history.rows[k].age * layer.frame.speed < distance) { k++; }
    return k;
}

/// What slice k saw instead of the slice that was due, as bright as that one would have shown it. The camera goes on adapting
/// after its exposure is locked, and a hand would leave a patch of its own shape. The same surface around the place, where
/// both slices saw it, tells how the brightness has changed.
static float3 asBrightAsDue(float3 colour, uint k, float2 uv, float distance, thread const Layer &layer) {
    thread const History &history = layer.history;
    uint due = rowOfArrival(k, distance, layer);
    if (due < k + 2) { return colour; }
    float shown = 0, wanted = 0;
    uint count = 0;
    for (uint i = 0; i < 12; i++) {
        float angle = (float(i % 4) + float(i / 4) / 3) * M_PI_F / 2;
        float2 beside = uv + ringRadii[i / 4] * float2(cos(angle), sin(angle)) * float2(1, 4.0 / 3);
        if (any(beside < 0) || any(beside > 1)) { continue; }
        float3 ray = cameraRay(beside, layer.frame.nowIntrinsics);
        float2 inShown = history.uvInSlice(k, ray, distance), inDue = history.uvInSlice(due, ray, distance);
        // Negative depth, beside an outline, is not of this surface for sure.
        if (!isOneSurface(history.depth(k, inShown), distance) || !isOneSurface(history.depth(due, inDue), distance)) { continue; }
        shown += history.light(k, inShown);
        wanted += history.light(due, inDue);
        count++;
    }
    return count >= 4 && shown > 0 ? colour * clamp(wanted / shown, 0.7, 1.4) : colour;
}

/// One smooth surface: interpolate the distance, never the slice index, and fade between the two slices around it.
static bool blendAlongSurface(thread const Candidate (&candidates)[4], uint nearest, float2 uv, float3 ray,
                              thread const Layer &layer, thread Seen &seen) {
    constant FrameUniforms &frame = layer.frame;
    thread const History &history = layer.history;
    float low = INFINITY, high = 0, distance = 0, recession = 0;
    for (uint i = 0; i < 4; i++) {
        MarchTexel t = candidates[i].texel;
        if (t.outcome == OutcomeNoData || t.outcome == OutcomeSwept) { return false; }
        low = min(low, t.distance);
        high = max(high, t.distance);
        distance += candidates[i].weight * t.distance;
        recession += candidates[i].weight * candidates[i].recession;
    }
    if (!isOneSurface(low, high)) { return false; }

    float age = distance / frame.speed;
    uint j = max(uint(candidates[nearest].texel.k), 1u);
    while (j > 1 && history.rows[j - 1].age > age) { j--; }
    while (j + 1 < frame.rowCount && history.rows[j].age < age) { j++; }
    float newer = history.rows[j - 1].age, older = history.rows[j].age;
    float2 uvNewer = history.uvInSlice(j - 1, ray, distance), uvOlder = history.uvInSlice(j, ray, distance);
    float depthNewer = history.depth(j - 1, uvNewer), depthOlder = history.depth(j, uvOlder);
    uint k = candidates[nearest].texel.k;
    float2 uvFound = history.uvInSlice(k, ray, distance);
    // The march went to another slice for a clear view.
    bool wasAvoided = history.depth(k, uvFound) > 0 && (depthNewer < 0 || depthOlder < 0);
    if (wasAvoided || depthNewer == unknownDepth || depthOlder == unknownDepth
        || abs(abs(depthNewer) - abs(depthOlder)) >= history.rows[j].eps) {
        seen = { asBrightAsDue(history.colour(k, uvFound), k, uv, distance, layer), distance, recession };
        return true;
    }
    float fraction = saturate((age - newer) / (older - newer));
    seen = { mix(history.colour(j - 1, uvNewer), history.colour(j, uvOlder), fraction), distance, recession };
    return true;
}

/// By how late light from there is, not by the age of the slice shown. Where something crossed in front, a newer slice
/// stands in for the one that was covered, and its age would draw stripes across a wall that is all equally far.
static float3 tintByDelay(float3 colour, float seconds, constant FrameUniforms &frame) {
    float fraction = frame.legendSeconds > 0 ? seconds / frame.legendSeconds : 0;
    return mix(float3(dot(colour, lumaWeights)), delayColour(fraction), 0.7);
}

/// The flash has gone from where it was fired to what is seen, and come from there to the phone.
static float pulseLight(float3 ray, float distance, constant FrameUniforms &frame) {
    if (frame.pulseAge < 0) { return 0; }
    float way = length(ray * distance - frame.pulseOrigin) + distance;
    float late = (frame.pulseAge - way / frame.speed) / frame.pulseWidth;
    return exp(-late * late);
}

static float3 lightByPulse(float3 colour, float3 light, constant FrameUniforms &frame) {
    if (frame.flags & FrameFlagReduceMotion) { return mix(colour, float3(1.0, 0.8, 0.5), 0.25 * light); }
    return colour + light * float3(1.0, 0.88, 0.66) * (0.3 + 1.1 * colour);
}

/// What becomes of a hot body's light, much exaggerated: orange for a lower frequency, blue for a higher one. The colour
/// loses some of itself first, or a red thing could not turn blue. As bright as before, because brightness is the
/// headlight's part, but never so bright that a channel clips and changes the hue.
static float3 shiftHue(float3 colour, float factor) {
    const float3 beyondRed = 600 / float3(600, 540, 460) - 1, luminance = float3(0.2126, 0.7152, 0.0722);
    float stretch = 1 / factor - 1, light = dot(colour, luminance);
    float3 faded = mix(colour, float3(light), 0.6 * min(abs(stretch) / 0.25, 1.0));
    float3 shifted = faded * exp(-shiftStrength * stretch * beyondRed);
    float brightest = max3(shifted.r, shifted.g, shifted.b);
    return brightest > 0 ? shifted * min(light / dot(shifted, luminance), 1 / brightest) : 0;
}

/// The Doppler effect for a light as slow as the layer's.
static float3 shiftLight(float3 colour, float recession, constant FrameUniforms &frame) {
    // The way to linear light and back is not exact, and what stands still must keep its colour.
    if (recession == 0) { return colour; }
    float beta = clamp(recession / frame.speed, -0.9, 0.9);
    float factor = sqrt((1 - beta) / (1 + beta));
    float3 light = pow(colour, 2.2);
    if (frame.flags & FrameFlagRedShift) { light = shiftHue(light, clamp(factor, shiftRange.x, shiftRange.y)); }
    if (frame.flags & FrameFlagHeadlight) { light *= clamp(factor * factor * factor, headlightRange.x, headlightRange.y); }
    return saturate(pow(light, 1 / 2.2));
}

struct Appearance {
    float3 colour;
    float distance;
    /// How bright to show it, 0 to 1: how much of the pixel light has reached. Without any, the colour and the distance are 0.
    float resolved;
};

/// Where light is missing, the oldest moment that saw what is there now stands in, and the newest if none did. `found` is
/// what the march has for the rest of the pixel.
static Appearance withStandIn(Appearance found, float2 uv, float3 ray, thread const Layer &layer) {
    constant FrameUniforms &frame = layer.frame;
    if (!(frame.flags & FrameFlagStandIn) || found.resolved >= 1) { return found; }
    thread const History &history = layer.history;
    float distance = abs(history.depth(0, uv));
    if (distance == unknownDepth) { distance = frame.dmax; }
    float3 there = ray * distance;
    // Eight steps through the history find a moment nearly as old as the oldest, at a cost that a phone can bear.
    uint k = 0;
    for (uint step = 8; step > 0; step--) {
        uint older = (frame.rowCount - 1) * step / 8;
        constant SliceRow &row = history.rows[older];
        float3 point = (row.sliceFromNow * float4(there, 1)).xyz;
        float2 seenAt = project(point, row.intrinsics);
        if (point.z >= 0 || any(seenAt < 0) || any(seenAt > 1)) { continue; }
        float seen = abs(history.depth(older, seenAt));
        if (seen == unknownDepth || abs(seen - length(point)) < max(0.2, 0.1 * distance)) { k = older; break; }
    }
    float3 colour = saturate(history.colour(k, history.uvInSlice(k, ray, distance)));
    return { mix(colour, found.colour, found.resolved), found.resolved > 0.5 ? found.distance : distance, 1 };
}

static Appearance appearance(float2 uv, float3 ray, thread const Layer &layer) {
    thread const History &history = layer.history;
    int2 size = int2(history.radialDepth.get_width(), history.radialDepth.get_height());
    float2 at = uv * float2(size) - 0.5;
    int2 corner = int2(floor(at));
    float2 f = at - float2(corner);
    Candidate candidates[4];
    float resolved = 0;
    uint nearest = 0;
    for (uint i = 0; i < 4; i++) {
        int2 step = int2(i & 1, i >> 1);
        int2 texel = clamp(corner + step, int2(0), size - 1);
        float2 side = select(1 - f, f, step == 1);
        uint index = texel.y * size.x + texel.x;
        candidates[i] = {
            layer.march[index], (float2(texel) + 0.5) / float2(size), side.x * side.y,
            layer.needsRecession() ? layer.recession[index] : 0,
        };
        if (candidates[i].texel.outcome != OutcomeNoData) { resolved += candidates[i].weight; }
        if (candidates[i].weight > candidates[nearest].weight) { nearest = i; }
    }
    if (resolved <= 0) { return withStandIn({ 0, 0, 0 }, uv, ray, layer); }

    Seen seen = { 0, 0, 0 };
    if (!blendAlongSurface(candidates, nearest, uv, ray, layer, seen)) {
        // An edge: one candidate wins, judged by whether its own past slice looks the same here as at its texel.
        float best = -1;
        uint slice = 0;
        for (uint i = 0; i < 4; i++) {
            Candidate c = candidates[i];
            if (c.texel.outcome == OutcomeNoData) { continue; }
            uint k = c.texel.k;
            float3 here = history.colour(k, history.uvInSlice(k, ray, c.texel.distance));
            float3 there = history.colour(k, history.uvInSlice(k, cameraRay(c.uv, layer.frame.nowIntrinsics), c.texel.distance));
            float score = c.weight * exp(-length_squared(here - there) / guideSharpness);
            if (score > best) { best = score; slice = k; seen = { here, c.texel.distance, c.recession }; }
        }
        seen.colour = asBrightAsDue(seen.colour, slice, uv, seen.distance, layer);
    }
    float3 colour = shiftLight(saturate(seen.colour), seen.recession, layer.frame);
    return withStandIn({ colour, seen.distance, smoothstep(0.0, 0.5, resolved) }, uv, ray, layer);
}

fragment float4 composite_fragment(ViewVertex in [[stage_in]],
                                   constant FrameUniforms *frames [[buffer(0)]],
                                   constant SliceRow *rows [[buffer(1)]],
                                   const device MarchTexel *march [[buffer(2)]],
                                   const device float *recession [[buffer(3)]],
                                   texture2d_array<float> luma [[texture(0)]],
                                   texture2d_array<float> chroma [[texture(1)]],
                                   texture2d_array<float, access::read> radialDepth [[texture(2)]]) {
    constant FrameUniforms &frame = frames[0];
    History history = { rows, luma, chroma, radialDepth };
    float2x2 sensorFromView = float2x2(frame.sensorFromView.xy, frame.sensorFromView.zw);
    float2 uv = sensorFromView * in.uv + frame.sensorOffset;
    float3 ray = cameraRay(uv, frame.nowIntrinsics);
    bool showsDelay = frame.flags & FrameFlagDelayMap;
    if (frame.flags & FrameFlagReal) {
        float3 colour = saturate(history.colour(0, uv));
        return float4(showsDelay ? tintByDelay(colour, 0, frame) : colour, 1);
    }

    Appearance seen = appearance(uv, ray, { frame, march, recession, history });
    float3 colour = seen.colour, resolved = seen.resolved, light = pulseLight(ray, seen.distance, frame);
    if (frame.layerCount == 3) {
        uint texels = radialDepth.get_width() * radialDepth.get_height();
        for (uint i = 1; i < 3; i++) {
            Appearance other = appearance(uv, ray, {
                frames[i], march + i * texels, recession + i * texels,
                { rows + frames[i].firstRow, luma, chroma, radialDepth },
            });
            uint channel = 2 - i;
            colour[channel] = other.colour[channel];
            resolved[channel] = other.resolved;
            light[channel] = pulseLight(ray, other.distance, frames[i]);
        }
    }
    if (all(resolved <= 0)) { return float4(0, 0, 0, 1); }
    if (showsDelay) {
        // The legend is for the set speed, so what only faster light has brought stays dark.
        colour = tintByDelay(colour, seen.distance / frame.speed, frame);
        resolved = seen.resolved;
    }
    colour = lightByPulse(colour, light, frame);
    return float4(saturate(colour) * resolved, 1);
}
