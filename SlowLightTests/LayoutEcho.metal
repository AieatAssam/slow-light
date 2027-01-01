#include <metal_stdlib>
#include "../SlowLight/Render/ShaderTypes.h"
using namespace metal;

/// Copies every field out as a float, in declaration order.
kernel void layout_echo(constant SliceRow *rows [[buffer(0)]],
                        constant FrameUniforms *frames [[buffer(1)]],
                        constant IngestUniforms *ingests [[buffer(2)]],
                        device const MarchTexel *texels [[buffer(3)]],
                        constant ScenePrimitive *primitives [[buffer(4)]],
                        device float *out [[buffer(5)]],
                        uint index [[thread_position_in_grid]]) {
    if (index > 0) { return; }
    uint n = 0;
    // The second element of each array, so that a wrong stride shows as well.
    constant SliceRow &row = rows[1];
    for (uint c = 0; c < 4; c++) { for (uint r = 0; r < 4; r++) { out[n++] = row.sliceFromNow.columns[c][r]; } }
    for (uint i = 0; i < 4; i++) { out[n++] = row.intrinsics[i]; }
    out[n++] = row.age; out[n++] = row.reach; out[n++] = row.eps; out[n++] = row.colourScale; out[n++] = row.layer;
    out[n++] = row.earlier; out[n++] = row.earliest;

    constant FrameUniforms &frame = frames[1];
    for (uint i = 0; i < 4; i++) { out[n++] = frame.nowIntrinsics[i]; }
    for (uint i = 0; i < 4; i++) { out[n++] = frame.sensorFromView[i]; }
    out[n++] = frame.sensorOffset.x; out[n++] = frame.sensorOffset.y;
    out[n++] = frame.rowCount; out[n++] = frame.flags;
    out[n++] = frame.dmax; out[n++] = frame.speed; out[n++] = frame.pulseAge; out[n++] = frame.pulseWidth;
    out[n++] = frame.legendSeconds; out[n++] = frame.firstRow; out[n++] = frame.layerCount;
    for (uint i = 0; i < 3; i++) { out[n++] = frame.pulseOrigin[i]; }

    constant IngestUniforms &ingest = ingests[1];
    for (uint i = 0; i < 4; i++) { out[n++] = ingest.intrinsics[i]; }
    out[n++] = ingest.dmax; out[n++] = ingest.layer; out[n++] = ingest.colourWidth; out[n++] = ingest.colourHeight; out[n++] = ingest.zoom;
    out[n++] = ingest.referenceCount;

    out[n++] = texels[1].k; out[n++] = texels[1].outcome; out[n++] = texels[1].distance;

    constant ScenePrimitive &p = primitives[1];
    for (uint i = 0; i < 4; i++) { out[n++] = p.a[i]; }
    for (uint i = 0; i < 4; i++) { out[n++] = p.b[i]; }
    for (uint i = 0; i < 4; i++) { out[n++] = p.colour[i]; }
    out[n++] = p.shape; out[n++] = p.surface;
}
