#include "Shared.metal.h"

struct Surface {
    float distance;
    float3 normal;
    float3 local;
    uint index;
};

struct Scene {
    constant ScenePrimitive *primitives;
    constant SceneGroup *groups;
    uint groupCount;
};

static float3 turned(float3 v, float c, float s) {
    return float3(c * v.x + s * v.z, v.y, -s * v.x + c * v.z);
}

/// Whether the ray comes within `margin` of the group before `range`.
static bool passesNear(constant SceneGroup &group, float3 origin, float3 ray, float range, float margin) {
    float3 away = group.bound.xyz - origin;
    float reach = group.bound.w + margin;
    return length_squared(away - ray * clamp(dot(away, ray), 0.0f, range)) <= reach * reach;
}

static float2 boxSpan(float3 origin, float3 ray, float3 halfSize) {
    float3 inverse = 1 / select(ray, float3(1e-7), abs(ray) < 1e-7);
    float3 middle = -origin * inverse, reach = abs(inverse) * halfSize;
    float3 enter = middle - reach, leave = middle + reach;
    return float2(max3(enter.x, enter.y, enter.z), min3(leave.x, leave.y, leave.z));
}

static float capsuleHit(float3 origin, float3 ray, float3 a, float3 b, float radius) {
    float3 axis = b - a, fromA = origin - a;
    float axisAxis = dot(axis, axis), axisRay = dot(axis, ray), axisFrom = dot(axis, fromA);
    float nearest = INFINITY;
    if (axisAxis > 0) {
        float qa = axisAxis - axisRay * axisRay;
        float qb = axisAxis * dot(fromA, ray) - axisFrom * axisRay;
        float qc = axisAxis * dot(fromA, fromA) - axisFrom * axisFrom - radius * radius * axisAxis;
        float h = qb * qb - qa * qc;
        if (h >= 0 && qa > 0) {
            float t = (-qb - sqrt(h)) / qa;
            float along = axisFrom + t * axisRay;
            if (t > 0 && along > 0 && along < axisAxis) { return t; }
        }
    }
    float3 ends[2] = { a, b };
    for (uint i = 0; i < 2; i++) {
        float3 from = origin - ends[i];
        float half_b = dot(from, ray);
        float h = half_b * half_b - dot(from, from) + radius * radius;
        if (h >= 0) {
            float t = -half_b - sqrt(h);
            if (t > 0) { nearest = min(nearest, t); }
        }
    }
    return nearest;
}

static Surface trace(float3 origin, float3 ray, Scene scene) {
    Surface best = { INFINITY, float3(0), float3(0), 0 };
    for (uint g = 0; g < scene.groupCount; g++) {
        constant SceneGroup &group = scene.groups[g];
        if (!passesNear(group, origin, ray, 1000, 0)) { continue; }
        for (uint i = group.first; i < group.first + group.count; i++) {
            constant ScenePrimitive &p = scene.primitives[i];
            float t;
            if (p.shape == ShapeBox) {
                float2 span = boxSpan(turned(origin - p.a.xyz, p.a.w, p.b.w), turned(ray, p.a.w, p.b.w), p.b.xyz);
                t = span.x <= span.y && span.x > 0 ? span.x : INFINITY;
            } else {
                t = capsuleHit(origin, ray, p.a.xyz, p.b.xyz, p.a.w);
            }
            if (t < best.distance) { best.distance = t; best.index = i; }
        }
    }
    if (isinf(best.distance)) { return best; }
    constant ScenePrimitive &p = scene.primitives[best.index];
    float3 point = origin + ray * best.distance;
    if (p.shape == ShapeBox) {
        best.local = turned(point - p.a.xyz, p.a.w, p.b.w);
        float3 q = abs(best.local) - p.b.xyz;
        float outermost = max3(q.x, q.y, q.z);
        float3 normal = q.x == outermost ? float3(sign(best.local.x), 0, 0)
            : q.y == outermost ? float3(0, sign(best.local.y), 0) : float3(0, 0, sign(best.local.z));
        best.normal = turned(normal, p.a.w, -p.b.w);
    } else {
        float3 axis = p.b.xyz - p.a.xyz;
        float lengthSquared = dot(axis, axis);
        float along = lengthSquared > 0 ? saturate(dot(point - p.a.xyz, axis) / lengthSquared) : 0;
        best.local = point - p.a.xyz;
        best.normal = normalize(point - (p.a.xyz + axis * along));
    }
    return best;
}

/// How much light reaches `point`, with edges that soften with distance from the blocker.
static float lightReaching(float3 point, float3 toLight, float range, Scene scene) {
    float light = 1;
    for (uint g = 0; g < scene.groupCount; g++) {
        constant SceneGroup &group = scene.groups[g];
        if (!passesNear(group, point, toLight, range, 0.01 + 0.06 * range)) { continue; }
        for (uint i = group.first; i < group.first + group.count; i++) {
            constant ScenePrimitive &p = scene.primitives[i];
            if (p.surface == SurfaceWall || p.surface == SurfaceUnlit) { continue; }
            if (p.shape == ShapeBox) {
                float2 span = boxSpan(turned(point - p.a.xyz, p.a.w, p.b.w), turned(toLight, p.a.w, p.b.w), p.b.xyz);
                float inside = min(span.y, range) - max(span.x, 0.0f);
                if (inside > 0) { light *= 1 - smoothstep(0, 0.02 + 0.12 * max(span.x, 0.0f), inside); }
            } else {
                float3 axis = p.b.xyz - p.a.xyz, from = point - p.a.xyz;
                float aa = dot(axis, axis), ar = dot(axis, toLight), af = dot(axis, from), rf = dot(toLight, from);
                float denominator = aa - ar * ar;
                float along = aa > 0 ? saturate(denominator > 1e-6 ? (af - ar * rf) / denominator : 0) : 0;
                float t = clamp(along * ar - rf, 0.0f, range);
                float miss = length(from + toLight * t - axis * along);
                float blur = 0.01 + 0.06 * t;
                light *= 1 - (1 - smoothstep(p.a.w - blur, p.a.w + blur, miss)) * smoothstep(0.0f, 0.05f, t);
            }
        }
    }
    return light;
}

static float hash(float n) { return fract(sin(n * 12.9898) * 43758.5453); }

static float3 paint(constant ScenePrimitive &p, Surface s, thread float &emission) {
    float3 base = p.colour.rgb;
    float3 l = s.local;
    switch (p.surface) {
    case SurfaceWall: {
        float3 edge = p.b.xyz - abs(l);
        float3 blend = select(edge, float3(1), abs(s.normal) > 0.5);
        float corner = min3(blend.x, blend.y, blend.z);
        return base * mix(0.72, 1.0, smoothstep(0.0, 0.6, corner));
    }
    case SurfaceWood: {
        float board = floor(l.x / 0.14);
        float along = l.z / 1.1 + hash(board);
        float seam = smoothstep(0.0, 0.03, abs(fract(l.x / 0.14) - 0.5) * -1 + 0.5)
            * smoothstep(0.0, 0.006, 0.5 - abs(fract(along) - 0.5));
        float grain = 0.5 + 0.5 * sin(l.x * 210 + 5 * sin(l.z * 3.1 + board * 7));
        float tone = 0.82 + 0.3 * hash(board * 3.7 + floor(along)) + 0.05 * grain;
        return base * tone * mix(0.55, 1.0, seam);
    }
    case SurfaceRug: {
        float2 q = abs(l.xz) / p.b.xz;
        float border = max(q.x, q.y);
        float weave = step(0.5, fract(l.x * 5 + abs(fract(l.z * 4) - 0.5)));
        float3 light = float3(0.80, 0.72, 0.58);
        if (border > 0.93) { return light; }
        if (border > 0.86) { return base * 0.55; }
        return mix(base, light, weave * 0.45);
    }
    case SurfaceWindow: {
        float2 q = l.xy / p.b.xy;
        float bars = min(min(abs(q.x) * p.b.x, abs(q.y) * p.b.y), min((1 - abs(q.x)) * p.b.x, (1 - abs(q.y)) * p.b.y));
        if (bars < 0.022) { return float3(0.82, 0.80, 0.76); }
        emission = 1;
        float hill = 0.18 * sin(q.x * 2.3 + 0.6) + 0.07 * sin(q.x * 6.1) - 0.38;
        float3 sky = mix(float3(0.98, 0.86, 0.68), float3(0.40, 0.62, 0.88), saturate(q.y * 0.6 + 0.45));
        return q.y < hill ? float3(0.20, 0.36, 0.22) : sky;
    }
    case SurfaceBlackGlass:
        return base;
    case SurfaceArt: {
        float2 q = l.xy / p.b.xy;
        if (max(abs(q.x), abs(q.y)) > 0.9) { return float3(0.10, 0.08, 0.07); }
        if (max(abs(q.x), abs(q.y)) > 0.72) { return float3(0.86, 0.84, 0.79); }
        if (length(q - float2(0.15, 0.2)) < 0.3) { return float3(0.85, 0.38, 0.12); }
        return q.y < -0.15 + 0.1 * sin(q.x * 5) ? float3(0.06, 0.20, 0.30) : float3(0.78, 0.66, 0.46);
    }
    case SurfaceBooks: {
        float shelf = floor(l.x / 0.034);
        float3 hue = 0.5 + 0.5 * cos(6.283 * (hash(shelf) + float3(0.0, 0.33, 0.67)));
        float gap = smoothstep(0.0, 0.12, 0.5 - abs(fract(l.x / 0.034) - 0.5));
        return mix(float3(0.45, 0.33, 0.25), hue, 0.45) * 0.6 * gap;
    }
    case SurfaceKnit:
        return fract(l.y * 9) < 0.38 ? float3(0.86, 0.83, 0.74) : base;
    default:
        return base;
    }
}

/// Low sun through the window, which falls on the rug in front of the sofa.
static float sunReaching(float3 point, float3 normal, float3 toSun, Scene scene) {
    float range = (-4.78 - point.z) / toSun.z;
    float facing = saturate(dot(normal, toSun));
    if (facing <= 0 || range <= 0) { return 0; }
    float2 across = abs((point + toSun * range).xy - float2(-1.1, 1.68));
    float blur = 0.006 + 0.012 * range;
    float2 edge = min(float2(0.475) - across, across - 0.03);
    float2 pane = smoothstep(-blur, blur, edge);
    float opening = pane.x * pane.y;
    return opening > 0 ? opening * facing * lightReaching(point, toSun, range, scene) : 0;
}

static float3 shade(float3 origin, float3 ray, Scene scene) {
    Surface s = trace(origin, ray, scene);
    if (isinf(s.distance)) { return float3(0); }
    constant ScenePrimitive &p = scene.primitives[s.index];
    if (p.surface == SurfaceUnlit) { return p.colour.rgb; }

    float emission = 0;
    float3 albedo = paint(p, s, emission);
    if (emission > 0) { return pow(albedo, 1 / 2.2); }

    const float3 lamp = float3(0.36, 2.30, -2.45);
    float3 point = origin + ray * s.distance + s.normal * 0.004;
    float3 away = lamp - point;
    float range = length(away);
    float3 toLight = away / range;
    float facing = saturate(dot(s.normal, toLight));
    float reaching = facing > 0 ? lightReaching(point, toLight, range, scene) : 0;
    float3 key = float3(1.0, 0.90, 0.76) * facing * reaching * min(3.6 / (1 + range * range), 0.9);

    float3 fromWindow = float3(-1.1, 1.6, -4.8) - point;
    float window = saturate(0.35 + 0.65 * dot(s.normal, normalize(fromWindow))) / (1 + 0.25 * dot(fromWindow, fromWindow));
    float3 ambient = mix(float3(0.20, 0.17, 0.15), float3(0.36, 0.37, 0.40), 0.5 + 0.5 * s.normal.y);
    float3 light = ambient + key + float3(0.62, 0.74, 0.95) * 0.7 * window;
    light += float3(1.0, 0.92, 0.82) * 0.45 * saturate(s.normal.z);
    light += float3(1.0, 0.78, 0.50) * 2.6 * sunReaching(point, s.normal, normalize(float3(-0.40, 1.08, -1)), scene);
    float shine = pow(saturate(dot(reflect(ray, s.normal), toLight)), 40) * reaching * 0.12;
    float3 colour = albedo * light + shine;
    return pow(saturate(colour / (1 + 0.25 * colour)), 1 / 2.2);
}

static float3 look(float2 uv, constant SceneUniforms &view, Scene scene) {
    float3 ray = cameraRay(uv, view.intrinsics);
    return shade(view.worldFromCamera.columns[3].xyz, (view.worldFromCamera * float4(ray, 0)).xyz, scene);
}

kernel void synthetic_colour(constant SceneUniforms &view [[buffer(0)]],
                             constant ScenePrimitive *primitives [[buffer(1)]],
                             constant SceneGroup *groups [[buffer(2)]],
                             texture2d<float, access::write> luma [[texture(0)]],
                             texture2d<float, access::write> chroma [[texture(1)]],
                             uint2 at [[thread_position_in_grid]]) {
    if (at.x >= chroma.get_width() || at.y >= chroma.get_height()) { return; }
    Scene scene = { primitives, groups, view.groupCount };
    float2 size = float2(luma.get_width(), luma.get_height());
    // Four pixels share a chroma sample. Only a block that holds an edge gets a second ray for each pixel.
    float2 middle = float2(at * 2) + 1;
    float3 seen[4], low = 1, high = 0;
    for (uint i = 0; i < 4; i++) {
        seen[i] = look((middle + 0.75 * (float2(i & 1, i >> 1) * 2 - 1)) / size, view, scene);
        low = min(low, seen[i]);
        high = max(high, seen[i]);
    }
    bool edge = any(high - low > 0.04);
    float2 mean = 0;
    for (uint i = 0; i < 4; i++) {
        uint2 corner = uint2(i & 1, i >> 1);
        if (edge) { seen[i] = (seen[i] + look((middle + 0.25 * (float2(corner) * 2 - 1)) / size, view, scene)) / 2; }
        float3 ycc = yccFromRGB(seen[i]);
        luma.write(ycc.x, at * 2 + corner);
        mean += ycc.yz / 4;
    }
    chroma.write(float4(mean, 0, 0), at);
}

kernel void synthetic_depth(constant SceneUniforms &view [[buffer(0)]],
                            constant ScenePrimitive *primitives [[buffer(1)]],
                            constant SceneGroup *groups [[buffer(2)]],
                            texture2d<float, access::write> planarDepth [[texture(0)]],
                            texture2d<uint, access::write> confidence [[texture(1)]],
                            uint2 at [[thread_position_in_grid]]) {
    if (at.x >= planarDepth.get_width() || at.y >= planarDepth.get_height()) { return; }
    Scene scene = { primitives, groups, view.groupCount };
    float2 uv = (float2(at) + 0.5) / float2(planarDepth.get_width(), planarDepth.get_height());
    float3 ray = cameraRay(uv, view.intrinsics);
    float3 world = (view.worldFromCamera * float4(ray, 0)).xyz;
    Surface s = trace(view.worldFromCamera.columns[3].xyz, world, scene);
    float z = isinf(s.distance) ? 100 : s.distance * -ray.z;
    uint trust = 2;
    if (!isinf(s.distance)) {
        uint surface = scene.primitives[s.index].surface;
        if (surface == SurfaceBlackGlass) { z = 0; trust = 0; }
        if (surface == SurfaceWindow) { trust = 0; }
    }
    planarDepth.write(z, at);
    confidence.write(trust, at);
}
