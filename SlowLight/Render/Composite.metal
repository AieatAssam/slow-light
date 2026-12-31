#include "Shared.metal.h"

constant float guideSharpness = 0.01;
/// Of the frequency. Further, and the deepest red and blue would leave what a screen can show.
constant float2 shiftRange = float2(0.77, 1.3);
constant float2 headlightRange = float2(0.35, 2.5);
constant float brightestShift = 2.5;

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

    float depth(uint k, float2 uv) const {
        uint2 size = uint2(radialDepth.get_width(), radialDepth.get_height());
        return radialDepth.read(min(uint2(uv * float2(size)), size - 1), rows[k].layer).r;
    }

    /// Whether something nearer than `distance` is close enough to `uv` to stain its colour.
    bool isStained(uint k, float2 uv, float distance) const {
        int2 size = int2(radialDepth.get_width(), radialDepth.get_height());
        int2 middle = int2(uv * float2(size));
        for (int y = -1; y <= 1; y++) {
            for (int x = -1; x <= 1; x++) {
                float d = radialDepth.read(uint2(clamp(middle + int2(x, y), int2(0), size - 1)), rows[k].layer).r;
                if (d > 0 && d < distance - rows[k].eps) { return true; }
            }
        }
        return false;
    }

    /// A swept pixel shows the slice before the mover crossed it, when the mover's edge may already touch this pixel.
    uint sliceToShow(MarchTexel texel, float3 ray) const {
        if (texel.outcome != OutcomeSwept) { return texel.k; }
        for (uint back = 0; back < 3 && back <= texel.k; back++) {
            uint k = texel.k - back;
            if (!isStained(k, uvInSlice(k, ray, texel.distance), texel.distance)) { return k; }
        }
        return texel.k;
    }
};

/// The room as one colour of light shows it, or all of them when they are equally fast.
struct Layer {
    constant FrameUniforms &frame;
    const device MarchTexel *march;
    const device float *recession;
    History history;

    /// The recession is measured only for them.
    bool isShifted() const { return frame.flags & (FrameFlagRedShift | FrameFlagHeadlight); }
};

struct Candidate {
    MarchTexel texel;
    float2 uv;
    float weight;
    float recession;
};

/// One smooth surface: interpolate the distance, never the slice index, and fade between the two slices around it.
static bool blendAlongSurface(thread const Candidate (&candidates)[4], uint nearest, float3 ray,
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
    if (depthNewer <= 0 || depthOlder <= 0 || abs(depthNewer - depthOlder) >= history.rows[j].eps) {
        uint k = candidates[nearest].texel.k;
        seen = { history.colour(k, history.uvInSlice(k, ray, distance)), distance, recession };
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

/// The light that `colour`, in linear light, holds at a wavelength in nanometres. Straight lines between the three that a
/// screen shows, and none 80 nm beyond them.
static float spectrum(float3 colour, float wavelength) {
    if (wavelength >= 600) { return colour.r * max(0.0, 1 - (wavelength - 600) / 80); }
    if (wavelength >= 540) { return mix(colour.g, colour.r, (wavelength - 540) / 60); }
    if (wavelength >= 460) { return mix(colour.b, colour.g, (wavelength - 460) / 80); }
    return colour.b * max(0.0, 1 - (460 - wavelength) / 80);
}

/// Half the spectrum moved, half the colour tinted as white would be, because moving alone turns warm things black. As
/// bright as before: that is the headlight's part.
static float3 shiftHue(float3 colour, float factor) {
    const float3 wavelengths = float3(600, 540, 460), luminance = float3(0.2126, 0.7152, 0.0722);
    float3 shifted;
    for (uint i = 0; i < 3; i++) {
        float emitted = wavelengths[i] * factor;
        shifted[i] = (spectrum(colour, emitted) + colour[i] * spectrum(float3(1), emitted)) / 2;
    }
    return shifted * min(dot(colour, luminance) / max(dot(shifted, luminance), 1e-4), brightestShift);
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
    /// How much of the pixel light has reached, 0 to 1. Without any, the colour and the distance are 0.
    float resolved;
};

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
            layer.isShifted() ? layer.recession[index] : 0,
        };
        if (candidates[i].texel.outcome != OutcomeNoData) { resolved += candidates[i].weight; }
        if (candidates[i].weight > candidates[nearest].weight) { nearest = i; }
    }
    if (resolved <= 0) { return { 0, 0, 0 }; }

    Seen seen = { 0, 0, 0 };
    if (!blendAlongSurface(candidates, nearest, ray, layer, seen)) {
        // An edge: one candidate wins, judged by whether its own past slice looks the same here as at its texel.
        float best = -1;
        for (uint i = 0; i < 4; i++) {
            Candidate c = candidates[i];
            if (c.texel.outcome == OutcomeNoData) { continue; }
            uint k = history.sliceToShow(c.texel, ray);
            float3 here = history.colour(k, history.uvInSlice(k, ray, c.texel.distance));
            float3 there = history.colour(k, history.uvInSlice(k, cameraRay(c.uv, layer.frame.nowIntrinsics), c.texel.distance));
            float score = c.weight * exp(-length_squared(here - there) / guideSharpness);
            if (score > best) { best = score; seen = { here, c.texel.distance, c.recession }; }
        }
    }
    return { shiftLight(saturate(seen.colour), seen.recession, layer.frame), seen.distance, resolved };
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
    return float4(saturate(colour) * smoothstep(0.0, 0.5, resolved), 1);
}
