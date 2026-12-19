#import "LCFootprint.h"

static void AddBuildingPolygon(LCSurface *mesh, const LCSurfaceVertex *vertices, NSUInteger count) {
    if (count < 3) return;
    if (!mesh->vertices) {
        mesh->vertices = [NSMutableData data];
        mesh->indices = [NSMutableData data];
    }
    uint32_t base = (uint32_t)(mesh->vertices.length / sizeof(LCSurfaceVertex));
    [mesh->vertices appendBytes:vertices length:count * sizeof(*vertices)];
    for (uint32_t i = 1; i + 1 < count; i++) {
        uint32_t triangle[] = {base, base + i, base + i + 1};
        [mesh->indices appendBytes:triangle length:sizeof(triangle)];
    }
}

static simd_float3 BuildingRoofPoint(LCFootprint plan, simd_float2 xz, float eave) {
    float offset = fabsf(simd_dot(xz - plan.ridgeCenter, plan.ridgeNormal));
    float lift = plan.rise > 0 ? plan.rise * fmaxf(0, 1 - offset / plan.halfSpan) : 0;
    return simd_make_float3(xz.x, eave + lift, xz.y);
}

static LCSurfaceVertex BuildingRoofVertex(float mapWidth, LCFootprint plan, simd_float3 p, simd_float3 normal) {
    simd_float2 xz = p.xz;
    simd_float2 across = plan.rise > 0 ? plan.ridgeNormal : simd_make_float2(0, 1);
    simd_float2 along = {across.y, -across.x};
    simd_float2 local = xz - plan.ridgeCenter;
    // The survey sets the roof's color. Each detail repeat covers eight tile courses.
    simd_float2 detail = simd_make_float2(simd_dot(local, along), simd_dot(local, across)) / 3.2f;
    return (LCSurfaceVertex){p, normal, xz / mapWidth + 0.5f, detail};
}

typedef struct {
    simd_float2 start;
    simd_float3 normal;
    float length, datum;
} LCWallUV;

static const float BuildingFloorHeight = 2.8f;

// Keep the entrance on the ground floor with the same window spacing on
// either side of a roof ridge.
static NSUInteger ClipWall(const simd_float3 *input, NSUInteger count, float height, BOOL above, simd_float3 *output) {
    NSUInteger written = 0;
    for (NSUInteger i = 0; i < count; i++) {
        simd_float3 a = input[i], b = input[(i + 1) % count];
        BOOL keepA = above ? a.y >= height : a.y <= height;
        BOOL keepB = above ? b.y >= height : b.y <= height;
        if (keepA) output[written++] = a;
        if (keepA == keepB) continue;
        float t = (height - a.y) / (b.y - a.y);
        if (t > 0 && t < 1) {
            simd_float3 cut = simd_mix(a, b, t);
            cut.y = height;
            output[written++] = cut;
        }
    }
    return written;
}

static void DrawWall(LCSurface *mesh, const simd_float3 *positions, NSUInteger count,
                             LCWallUV wall, LCFinish facade) {
    LCSurfaceVertex vertices[6];
    for (NSUInteger i = 0; i < count; i++) {
        simd_float3 p = positions[i];
        float along = simd_distance(wall.start, p.xz);
        float spacing = facade == LCFront ? 5 : 7;
        float u = facade == LCEntrance ? along / wall.length : (along - wall.length / 2) / spacing + 0.5f;
        vertices[i] = (LCSurfaceVertex){.position = p, .normal = wall.normal, .uv = {u, 1 - (p.y - wall.datum) / BuildingFloorHeight}};
    }
    AddBuildingPolygon(mesh, vertices, count);
}

void LCBuildFootprint(LCFootprint plan, float mapWidth, LCGround ground,
                      LCSurface *roofs, LCSurface walls[LCFinishCount]) {
    const simd_float2 *points = plan.points.bytes;
    const LCWall *edges = plan.walls.bytes;
    const uint32_t *triangles = plan.roofTriangles.bytes;
    float low = INFINITY, high = -INFINITY;
    for (NSUInteger i = 0; i < plan.outlineCount; i++) {
        float y = ground(points[edges[i].start]);
        low = fminf(low, y);
        high = fmaxf(high, y);
    }
    float eave = fmaxf(low + plan.height, high + 1.5f);
    NSUInteger triangleCount = plan.roofTriangles.length / (3 * sizeof(*triangles));
    for (NSUInteger i = 0; i < triangleCount; i++, triangles += 3) {
        simd_float2 a = points[triangles[0]], b = points[triangles[1]], c = points[triangles[2]];
        simd_float3 p = BuildingRoofPoint(plan, a, eave), q = BuildingRoofPoint(plan, b, eave), r = BuildingRoofPoint(plan, c, eave);
        simd_float3 normal = simd_cross(q - p, r - p);
        if (normal.y <= 0) continue;
        normal = simd_normalize(normal);
        LCSurfaceVertex vertices[] = {
            BuildingRoofVertex(mapWidth, plan, p, normal), BuildingRoofVertex(mapWidth, plan, q, normal),
            BuildingRoofVertex(mapWidth, plan, r, normal),
        };
        AddBuildingPolygon(roofs, vertices, 3);
    }

    NSUInteger wallCount = plan.walls.length / sizeof(*edges);
    for (NSUInteger i = 0; i < wallCount; i++) {
        LCWall edge = edges[i];
        simd_float2 start = points[edge.start], end = points[edge.end];
        simd_float2 direction = end - start;
        float length = simd_length(direction);
        if (!(length > 0)) continue;
        BOOL front = (NSInteger)i == plan.front;
        float datum = front ? fmaxf(low, ground((start + end) / 2)) : low;
        simd_float3 normal = simd_make_float3(-direction.y, 0, direction.x) / length;
        LCWallUV uv = {start, normal, length, datum};
        uint32_t ends[] = {edge.start, edge.ridge, edge.end};
        NSUInteger segments = edge.ridge == edge.end ? 1 : 2;
        for (NSUInteger j = 0; j < segments; j++) {
            simd_float2 a = points[ends[j]], b = points[ends[j + 1]];
            simd_float3 quad[] = {
                BuildingRoofPoint(plan, a, eave), {a.x, ground(a) - 0.5f, a.y},
                {b.x, ground(b) - 0.5f, b.y}, BuildingRoofPoint(plan, b, eave),
            };
            if (!front) {
                DrawWall(&walls[LCSide], quad, 4, uv, LCSide);
                continue;
            }
            simd_float3 below[6], above[6], entrance[6], upper[6];
            float nextFloor = datum + BuildingFloorHeight;
            NSUInteger lowerCount = ClipWall(quad, 4, datum, NO, below);
            NSUInteger aboveCount = ClipWall(quad, 4, datum, YES, above);
            NSUInteger entryCount = ClipWall(above, aboveCount, nextFloor, NO, entrance);
            NSUInteger upperCount = ClipWall(above, aboveCount, nextFloor, YES, upper);
            DrawWall(&walls[LCFront], below, lowerCount, uv, LCFront);
            DrawWall(&walls[LCEntrance], entrance, entryCount, uv, LCEntrance);
            DrawWall(&walls[LCFront], upper, upperCount, uv, LCFront);
        }
    }
}
