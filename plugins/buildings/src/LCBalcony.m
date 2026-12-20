#import "LCBuilding.h"

static void LCBalconyRail(LCElevation e, vector_float3 a, vector_float3 b, vector_float3 first, vector_float3 next,
                          float base, float size) {
    vector_float3 up = LC3(0, 1, 0), offset = up * (2 * size);
    a += base * up;
    b += base * up;
    vector_float3 outside = simd_normalize(simd_cross(up, b - a));
    vector_float3 p = a + first * size, q = b + next * size, s = a - first * size, t = b - next * size;
    vector_float2 uv = LC2(simd_length(b - a), 2 * size), start = LC2(a.x + a.z, base);
    LCMeshBatch *batch = e.balconies;
    LCEmitFace(e, batch, 1, p, p + offset, q + offset, q, outside, uv, start, LCWHITE);
    LCEmitFace(e, batch, 1, t, t + offset, s + offset, s, -outside, uv, start, LCWHITE);
    LCEmitFace(e, batch, 1, p + offset, s + offset, t + offset, q + offset, up, uv, start, LCWHITE);
    LCEmitFace(e, batch, 1, s, p, q, t, -up, uv, start, LCWHITE);
}

static void LCBalconyUpright(LCElevation e, vector_float3 point, float half, float base, float end) {
    float a = point.x - half, b = point.x + half, front = point.z - half, back = point.z + half;
    vector_float2 uv = LC2(2 * half, end - base), origin = LC2(a + front, base);
    LCMeshBatch *batch = e.balconies;
    LCPanelMesh(e, batch, 1, a, b, base, end, front, uv, origin, LCWHITE);
    LCEmitFace(e, batch, 1, LC3(b, base, back), LC3(b, end, back), LC3(a, end, back), LC3(a, base, back),
           LC3(0, 0, 1), uv, origin, LCWHITE);
    LCEmitSide(e, batch, 1, a, base, end, back, front, LCUNIT);
    LCEmitSide(e, batch, 1, b, base, end, front, back, LCUNIT);
}

void LCBalcony(LCElevation e, LCFacadeRect door, float depth) {
    float span = fminf(LCFacadeRectHeight(door), fminf(LCFacadeRectWidth(door), depth * 3));
    float h = fminf(1.04f, span * 0.52f), thickness = fminf(0.17f, span * 0.085f);
    LCLedgeAO(e, e.balconies, door.l, door.r, door.b, depth, thickness, 0, 0, YES, LC3(1,1,1), LCZERO, nil);
    if (e.detail == LCBuildingDetailSkyline) return;
    float radius = h * 0.028f, inset = radius * 2;
    float l = door.l + inset, r = door.r - inset, z = inset - depth;
    float floor = door.b, level = floor + h - 2 * radius;
    const vector_float3 path[] = {{l, 0, 0}, {l, 0, z}, {r, 0, z}, {r, 0, 0}};
    const vector_float3 corners[] = {{-1, 0, 0}, {-1, 0, -1}, {1, 0, -1}, {1, 0, 0}};
    for (int i = 0; i < 3; i++) {
        LCBalconyRail(e, path[i], path[i + 1], corners[i], corners[i + 1], level, radius);
        if (i > 0) LCBalconyUpright(e, path[i], radius, floor, level);
        if (LCClose(e)) {
            LCBalconyRail(e, path[i], path[i + 1], corners[i], corners[i + 1], floor + 0.09f * h, radius * 0.58f);
            vector_float3 delta = path[i + 1] - path[i];
            int count = MAX(1, (int)ceilf(simd_length(delta) / 0.18f));
            for (int j = 1; j < count; j++) {
                LCBalconyUpright(e, path[i] + delta * ((float)j / count), radius * 0.47f,
                                  floor + 0.09f * h + 1.16f * radius, level);
            }
        }
    }
}
