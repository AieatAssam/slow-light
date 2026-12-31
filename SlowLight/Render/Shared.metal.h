#ifndef Shared_metal_h
#define Shared_metal_h

#include <metal_stdlib>
#include "ShaderTypes.h"

using namespace metal;

constant float unknownDepth = -1;

// Same conventions as Camera.swift.
static inline float3 cameraRay(float2 uv, float4 intrinsics) {
    return normalize(float3((uv.x - intrinsics.z) / intrinsics.x, -(uv.y - intrinsics.w) / intrinsics.y, -1));
}

/// `point` must be in front of the camera (negative z).
static inline float2 project(float3 point, float4 intrinsics) {
    return intrinsics.zw + intrinsics.xy * float2(point.x, -point.y) / max(-point.z, 1e-4);
}

static inline bool isOneSurface(float a, float b) { return abs(a - b) < 0.05 + 0.04 * min(a, b); }

// BT.601 full range, as ARKit delivers.
constant float3 lumaWeights = float3(0.299, 0.587, 0.114);

static inline float3 yccFromRGB(float3 rgb) {
    float y = dot(rgb, lumaWeights);
    return float3(y, (rgb.b - y) / 1.772 + 0.5, (rgb.r - y) / 1.402 + 0.5);
}

static inline float3 rgbFromYCC(float3 ycc) {
    float cb = ycc.y - 0.5, cr = ycc.z - 0.5;
    return float3(ycc.x + 1.402 * cr, ycc.x - 0.344136 * cb - 0.714136 * cr, ycc.x + 1.772 * cb);
}

#endif
