#ifndef ShaderTypes_h
#define ShaderTypes_h

#include <simd/simd.h>

typedef enum {
    OutcomeNoData = 0,
    OutcomeHit = 1,
    OutcomeSwept = 2,
    OutcomeHorizon = 3,
} OutcomeKind;

typedef enum {
    FrameFlagDelayMap = 1,
    FrameFlagReal = 2,
    FrameFlagReduceMotion = 4,
    FrameFlagRedShift = 8,
    FrameFlagHeadlight = 16,
    FrameFlagStandIn = 32,
} FrameFlag;

/// The delay map's colour for a fraction of the longest delay, from yellow for none to deep blue.
/// The shader and the legend share it.
static inline simd_float3 delayColour(float fraction) {
    const float stops[5][3] = {
        {1.00f, 0.88f, 0.45f}, {0.98f, 0.56f, 0.36f}, {0.80f, 0.32f, 0.55f}, {0.44f, 0.30f, 0.76f}, {0.13f, 0.28f, 0.66f},
    };
    float at = (fraction < 0 ? 0 : fraction > 1 ? 1 : fraction) * 4;
    int i = at < 3 ? (int)at : 3;
    float f = at - (float)i;
    simd_float3 colour;
    colour.x = stops[i][0] + (stops[i + 1][0] - stops[i][0]) * f;
    colour.y = stops[i][1] + (stops[i + 1][1] - stops[i][1]) * f;
    colour.z = stops[i][2] + (stops[i + 1][2] - stops[i][2]) * f;
    return colour;
}

typedef struct {
    simd_float4x4 sliceFromNow;
    simd_float4 intrinsics;  // fu fv cu cv
    float age, reach, eps, colourScale;
    uint32_t layer;
    uint32_t earlier, earliest;  // rows to measure recession against, 0: none
    uint32_t pad;
} SliceRow;

typedef struct {
    simd_float4 nowIntrinsics;
    simd_float4 sensorFromView;  // 2x2, column major
    simd_float2 sensorOffset;
    uint32_t rowCount, flags;
    float dmax, speed, pulseAge, pulseWidth;  // pulseAge < 0: no pulse
    float legendSeconds;
    uint32_t firstRow, layerCount;
    simd_float3 pulseOrigin;  // in the current camera's space
} FrameUniforms;

typedef struct {
    simd_float4 intrinsics;
    float dmax;
    uint32_t layer, colourWidth, colourHeight;
    float zoom;
    uint32_t referenceCount;  // slices that tell what was there before
} IngestUniforms;

/// What the colour says about a depth, see ingest_doubt.
typedef enum {
    DoubtMover = 1,      // something that came since, and the depth camera is sure of it
    DoubtPossible = 2,   // may be a part of a mover beside it
    DoubtMissed = 4,     // is one, as far as colour tells
    DoubtFalseDepth = 8, // the depth is neither what was here before nor sure
} Doubt;

typedef struct {
    uint16_t k;
    uint16_t outcome;
    float distance;
} MarchTexel;

typedef enum {
    ShapeBox = 0,
    ShapeCapsule = 1,
} ShapeKind;

typedef enum {
    SurfacePlain = 0,
    SurfaceUnlit = 1,
    SurfaceWall = 2,
    SurfaceWood = 3,
    SurfaceRug = 4,
    SurfaceWindow = 5,      // low confidence depth, as glass gives
    SurfaceBlackGlass = 6,  // no depth at all
    SurfaceArt = 7,
    SurfaceBooks = 8,
    SurfaceKnit = 9,
} SurfaceKind;

typedef struct {
    simd_float4 a;       // box: centre, cosine of its yaw. capsule: one end, radius
    simd_float4 b;       // box: half size, sine of its yaw. capsule: other end
    simd_float4 colour;  // linear rgb; already encoded rgb for SurfaceUnlit
    uint32_t shape;
    uint32_t surface;
    uint32_t pad[2];
} ScenePrimitive;

typedef struct {
    simd_float4 bound;  // sphere around the group's primitives: centre, radius
    uint32_t first, count;
    uint32_t pad[2];
} SceneGroup;

typedef struct {
    simd_float4x4 worldFromCamera;
    simd_float4 intrinsics;  // fu fv cu cv
    uint32_t groupCount;
    uint32_t pad[3];
} SceneUniforms;

#endif
