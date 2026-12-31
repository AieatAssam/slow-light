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
} FrameFlag;

typedef struct {
    simd_float4x4 sliceFromNow;
    simd_float4 intrinsics;  // fu fv cu cv
    float age, reach, eps, colourScale;
    uint32_t layer;
    uint32_t pad[3];
} SliceRow;

typedef struct {
    simd_float4 nowIntrinsics;
    simd_float4 sensorFromView;  // 2x2, column major
    simd_float2 sensorOffset;
    uint32_t rowCount, flags;
    float dmax, speed, pulseAge, pulseWidth;  // pulseAge < 0: no pulse
    float legendSeconds;
    float pad[3];
} FrameUniforms;

typedef struct {
    simd_float4 intrinsics;
    float dmax;
    uint32_t layer, colourWidth, colourHeight;
} IngestUniforms;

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
