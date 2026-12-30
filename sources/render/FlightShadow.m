#import "Render.h"
#import <stdlib.h>
#import <string.h>

// Depth-fail volumes for flight hulls. The near cap is the light-facing
// surface, shifted a centimetre along the light ray so the lit shell stays
// outside the volume. Odd vertices extrude a finite distance: space has no
// ground plane to stop them. Rendering order is after opaque hulls and
// before dust, exhaust and bloom.

static const float kBias = 0.01f;

typedef struct {
    simd_float3 *positions;
    uint32_t *faces, *neighbors;
    uint32_t vertices, facesCount;
} ShadowMesh;

typedef struct {
    simd_float3 *points;
    uint32_t *indices;
    uint32_t pointCount, pointCap, indexCount, indexCap;
} ShadowScratch;

static void MeshFree(ShadowMesh *mesh) {
    if (!mesh) return;
    free(mesh->positions);
    free(mesh->faces);
    free(mesh->neighbors);
    free(mesh);
}

static uint32_t TableSize(uint32_t minimum) {
    if (minimum < 2) minimum = 2;
    return 1u << (32 - __builtin_clz(minimum - 1));
}

static BOOL Grow(void **ptr, uint32_t *cap, uint32_t need, size_t elem) {
    if (need <= *cap) return YES;
    uint32_t n = *cap ? *cap : 64;
    while (n < need) {
        if (n > UINT32_MAX / 2) return NO;
        n *= 2;
    }
    void *next = realloc(*ptr, (size_t)n * elem);
    if (!next) return NO;
    *ptr = next;
    *cap = n;
    return YES;
}

static uint32_t Hash3(simd_float3 p) {
    uint32_t bits[3];
    memcpy(bits, &p, sizeof(bits));
    return bits[0] * 0x9e3779b1u ^ bits[1] * 0x85ebca6bu ^ bits[2];
}

static BOOL SamePoint(simd_float3 a, simd_float3 b) {
    return memcmp(&a, &b, sizeof(float) * 3) == 0;
}

// Shading seams repeat a position. Weld those before adjacency so a smooth
// hull does not grow a fin on every normal split.
static ShadowMesh *MeshFrom(const simd_float3 *points, uint32_t vertexCount,
                            const uint32_t *faces, uint32_t faceCount) {
    if (!vertexCount || !faceCount || vertexCount > 1000000 || faceCount > 400000) return NULL;
    uint32_t slotsN = TableSize(vertexCount * 2);
    uint32_t *slots = calloc(slotsN, sizeof(*slots));
    uint32_t *weld = malloc(vertexCount * sizeof(*weld));
    simd_float3 *welded = malloc(vertexCount * sizeof(*welded));
    uint32_t *kept = malloc(faceCount * 3 * sizeof(*kept));
    if (!slots || !weld || !welded || !kept) {
        free(slots); free(weld); free(welded); free(kept);
        return NULL;
    }
    uint32_t used = 0, mask = slotsN - 1;
    for (uint32_t i = 0; i < vertexCount; i++) {
        simd_float3 p = points[i];
        if (!isfinite(p.x) || !isfinite(p.y) || !isfinite(p.z)) {
            free(slots); free(weld); free(welded); free(kept);
            return NULL;
        }
        uint32_t slot = Hash3(p) & mask;
        for (;;) {
            uint32_t found = slots[slot];
            if (!found) {
                slots[slot] = ++used;
                welded[used - 1] = p;
                weld[i] = used - 1;
                break;
            }
            if (SamePoint(welded[found - 1], p)) {
                weld[i] = found - 1;
                break;
            }
            slot = (slot + 1) & mask;
        }
    }
    free(slots);
    uint32_t keptFaces = 0;
    for (uint32_t i = 0; i < faceCount; i++) {
        uint32_t a = faces[3 * i], b = faces[3 * i + 1], c = faces[3 * i + 2];
        if (a >= vertexCount || b >= vertexCount || c >= vertexCount) {
            free(weld); free(welded); free(kept);
            return NULL;
        }
        a = weld[a]; b = weld[b]; c = weld[c];
        if (a == b || b == c || c == a) continue;
        simd_float3 e1 = welded[b] - welded[a], e2 = welded[c] - welded[a];
        if (simd_length_squared(simd_cross(e1, e2)) == 0) continue;
        kept[3 * keptFaces] = a;
        kept[3 * keptFaces + 1] = b;
        kept[3 * keptFaces + 2] = c;
        keptFaces++;
    }
    free(weld);
    if (!keptFaces) {
        free(welded); free(kept);
        return NULL;
    }
    uint32_t edgeSlotsN = TableSize(keptFaces * 4);
    typedef struct { uint32_t a, b, face, slot; } Edge;
    Edge *edges = malloc(keptFaces * 3 * sizeof(*edges));
    uint32_t *table = calloc(edgeSlotsN, sizeof(*table));
    uint32_t *neighbors = malloc(keptFaces * 3 * sizeof(*neighbors));
    if (!edges || !table || !neighbors) {
        free(welded); free(kept); free(edges); free(table); free(neighbors);
        return NULL;
    }
    for (uint32_t i = 0; i < keptFaces * 3; i++) neighbors[i] = keptFaces;
    uint32_t edgeCount = 0, edgeMask = edgeSlotsN - 1;
    for (uint32_t i = 0; i < keptFaces; i++) {
        uint32_t v[4] = {kept[3 * i], kept[3 * i + 1], kept[3 * i + 2], kept[3 * i]};
        for (uint32_t j = 0; j < 3; j++) {
            uint32_t a = v[j], b = v[j + 1];
            uint32_t key = MIN(a, b) * 0x9e3779b1u + MAX(a, b) * 0x85ebca6bu;
            uint32_t slot = (key ^ (key >> 16)) & edgeMask;
            for (;;) {
                uint32_t found = table[slot];
                if (!found) {
                    table[slot] = edgeCount + 1;
                    edges[edgeCount++] = (Edge){a, b, i, j};
                    break;
                }
                Edge *edge = &edges[found - 1];
                if (edge->a == b && edge->b == a && neighbors[3 * edge->face + edge->slot] == keptFaces) {
                    neighbors[3 * edge->face + edge->slot] = i;
                    neighbors[3 * i + j] = edge->face;
                    break;
                }
                slot = (slot + 1) & edgeMask;
            }
        }
    }
    free(edges);
    free(table);
    ShadowMesh *mesh = calloc(1, sizeof(*mesh));
    if (!mesh) {
        free(welded); free(kept); free(neighbors);
        return NULL;
    }
    mesh->positions = welded;
    mesh->vertices = used;
    mesh->faces = kept;
    mesh->facesCount = keptFaces;
    mesh->neighbors = neighbors;
    return mesh;
}

static void Emit(uint32_t *dst, uint32_t a, uint32_t b, uint32_t c, BOOL side) {
    dst[0] = a;
    dst[1] = b;
    dst[2] = c;
    dst[3] = side ? a : a + 1;
    dst[4] = side ? c : c + 1;
    dst[5] = side ? a + 1 : b + 1;
}

static BOOL Append(ShadowScratch *out, const ShadowMesh *mesh, simd_float4x4 transform, simd_float3 sun,
                   uint32_t *remap, uint32_t remapCap) {
    if (!mesh || !mesh->facesCount || mesh->vertices > remapCap) return NO;
    simd_float3x3 basis = {.columns = {transform.columns[0].xyz, transform.columns[1].xyz, transform.columns[2].xyz}};
    float det = simd_determinant(basis);
    if (!isfinite(det) || fabsf(det) < 1e-20f) return NO;
    simd_float3 light = simd_mul(simd_inverse(basis), sun);
    uint8_t *front = malloc((size_t)mesh->facesCount + 1);
    if (!front) return NO;
    memset(remap, 0, mesh->vertices * sizeof(*remap));
    uint32_t caps = 0;
    for (uint32_t i = 0; i < mesh->facesCount; i++) {
        uint32_t a = mesh->faces[3 * i], b = mesh->faces[3 * i + 1], c = mesh->faces[3 * i + 2];
        front[i] = simd_dot(simd_cross(mesh->positions[b] - mesh->positions[a], mesh->positions[c] - mesh->positions[a]), light) > 0;
        caps += front[i];
    }
    front[mesh->facesCount] = 0;
    if (!caps) {
        free(front);
        return YES;
    }
    uint32_t sides = 0;
    for (uint32_t i = 0; i < mesh->facesCount; i++) if (front[i]) {
        uint32_t n0 = mesh->neighbors[3 * i], n1 = mesh->neighbors[3 * i + 1], n2 = mesh->neighbors[3 * i + 2];
        sides += (n0 >= mesh->facesCount || !front[n0]);
        sides += (n1 >= mesh->facesCount || !front[n1]);
        sides += (n2 >= mesh->facesCount || !front[n2]);
    }
    uint32_t needPoints = out->pointCount + mesh->vertices;
    uint32_t needIndices = out->indexCount + 6 * (caps + sides);
    if (!Grow((void **)&out->points, &out->pointCap, needPoints, sizeof(simd_float3)) ||
        !Grow((void **)&out->indices, &out->indexCap, needIndices, sizeof(uint32_t))) {
        free(front);
        return NO;
    }
    for (uint32_t i = 0; i < mesh->facesCount; i++) if (front[i]) {
        uint32_t src[3] = {mesh->faces[3 * i], mesh->faces[3 * i + 1], mesh->faces[3 * i + 2]};
        uint32_t cap[3];
        for (int j = 0; j < 3; j++) {
            uint32_t v = src[j];
            if (!remap[v]) {
                simd_float3 world = simd_mul(transform, simd_make_float4(mesh->positions[v], 1)).xyz - kBias * sun;
                out->points[out->pointCount] = world;
                remap[v] = ++out->pointCount;
            }
            cap[j] = 2 * (remap[v] - 1);
        }
        uint32_t n0 = mesh->neighbors[3 * i], n1 = mesh->neighbors[3 * i + 1], n2 = mesh->neighbors[3 * i + 2];
        unsigned mask = (n0 >= mesh->facesCount || !front[n0]) | ((n1 >= mesh->facesCount || !front[n1]) << 1) |
                        ((n2 >= mesh->facesCount || !front[n2]) << 2);
        Emit(out->indices + out->indexCount, cap[0], cap[1], cap[2], NO);
        out->indexCount += 6;
        if (mask & 1) { Emit(out->indices + out->indexCount, cap[1], cap[0], cap[0] + 1, YES); out->indexCount += 6; }
        if (mask & 2) { Emit(out->indices + out->indexCount, cap[2], cap[1], cap[1] + 1, YES); out->indexCount += 6; }
        if (mask & 4) { Emit(out->indices + out->indexCount, cap[0], cap[2], cap[2] + 1, YES); out->indexCount += 6; }
    }
    free(front);
    return YES;
}

static BOOL Closed(const uint32_t *indices, uint32_t indexCount) {
    if (!indexCount || indexCount % 3) return NO;
    uint32_t triangles = indexCount / 3;
    uint32_t slotsN = TableSize(triangles * 4);
    typedef struct { uint32_t a, b, paired; } Edge;
    Edge *edges = malloc(triangles * 3 * sizeof(*edges));
    uint32_t *table = calloc(slotsN, sizeof(*table));
    if (!edges || !table) {
        free(edges); free(table);
        return NO;
    }
    uint32_t used = 0, pairs = 0, mask = slotsN - 1;
    BOOL closed = YES;
    for (uint32_t i = 0; i < triangles && closed; i++) {
        uint32_t v[4] = {indices[3 * i], indices[3 * i + 1], indices[3 * i + 2], indices[3 * i]};
        for (uint32_t j = 0; j < 3 && closed; j++) {
            uint32_t a = v[j], b = v[j + 1];
            uint32_t key = MIN(a, b) * 0x9e3779b1u + MAX(a, b) * 0x85ebca6bu;
            uint32_t slot = (key ^ (key >> 16)) & mask;
            for (;;) {
                uint32_t found = table[slot];
                if (!found) {
                    table[slot] = ++used;
                    edges[used - 1] = (Edge){a, b, 0};
                    break;
                }
                Edge *edge = &edges[found - 1];
                if (edge->a == b && edge->b == a && !edge->paired) {
                    edge->paired = 1;
                    pairs++;
                    break;
                }
                if (edge->a == a && edge->b == b) {
                    closed = NO;
                    break;
                }
                slot = (slot + 1) & mask;
            }
        }
    }
    free(edges);
    free(table);
    return closed && 2 * pairs == indexCount;
}

static BOOL Hits(simd_float3 origin, simd_float3 direction, simd_float3 a, simd_float3 b, simd_float3 c) {
    simd_float3 e1 = b - a, e2 = c - a, p = simd_cross(direction, e2);
    float det = simd_dot(e1, p);
    if (fabsf(det) < 1e-7f) return NO;
    float inv = 1.0f / det;
    simd_float3 tvec = origin - a;
    float u = simd_dot(tvec, p) * inv;
    if (u < -1e-5f || u > 1.0f + 1e-5f) return NO;
    simd_float3 q = simd_cross(tvec, e1);
    float v = simd_dot(direction, q) * inv;
    if (v < -1e-5f || u + v > 1.0f + 1e-5f) return NO;
    return simd_dot(e2, q) * inv > 1e-4f;
}

static int Inside(const ShadowScratch *volume, simd_float3 sun, float extrusion, simd_float3 point) {
    simd_float3 direction = simd_normalize(simd_make_float3(0.37f, 0.71f, 0.19f));
    int hits = 0;
    simd_float4 extrusion4 = simd_make_float4(sun * extrusion, 0);
    for (uint32_t i = 0; i < volume->indexCount; i += 3) {
        simd_float3 v[3];
        for (int j = 0; j < 3; j++) {
            uint32_t id = volume->indices[i + j];
            simd_float3 p = volume->points[id >> 1];
            if (id & 1) p -= extrusion4.xyz;
            v[j] = p;
        }
        hits += Hits(point, direction, v[0], v[1], v[2]);
    }
    return hits % 2;
}

static BOOL BuildCase(const simd_float3 *points, uint32_t vertices, const uint32_t *faces, uint32_t faceCount,
                      simd_float3 sun, float extrusion, uint32_t expectTriangles, const simd_float3 *inside,
                      NSUInteger insideCount, const simd_float3 *outside, NSUInteger outsideCount, const char *name) {
    ShadowMesh *mesh = MeshFrom(points, vertices, faces, faceCount);
    if (!mesh) {
        fprintf(stderr, "FAIL shadow volume %s: no mesh\n", name);
        return NO;
    }
    ShadowScratch scratch = {0};
    uint32_t *remap = calloc(mesh->vertices, sizeof(*remap));
    BOOL ok = remap && Append(&scratch, mesh, matrix_identity_float4x4, sun, remap, mesh->vertices);
    ok = ok && Closed(scratch.indices, scratch.indexCount);
    ok = ok && scratch.indexCount / 3 == expectTriangles;
    for (NSUInteger i = 0; ok && i < insideCount; i++) ok = Inside(&scratch, sun, extrusion, inside[i]) == 1;
    for (NSUInteger i = 0; ok && i < outsideCount; i++) ok = Inside(&scratch, sun, extrusion, outside[i]) == 0;
    if (!ok) fprintf(stderr, "FAIL shadow volume %s: triangles %u\n", name, scratch.indexCount / 3);
    free(remap);
    free(scratch.points);
    free(scratch.indices);
    MeshFree(mesh);
    return ok;
}

BOOL FlightShadowVolumesPass(void) {
    simd_float3 tri[3] = {{0, 0, 0}, {1, 0, 0}, {0, 1, 0}};
    uint32_t triFaces[3] = {0, 1, 2};
    simd_float3 sun = {0, 0, 1};
    simd_float3 triIn[] = {{0.2f, 0.2f, -1}};
    simd_float3 triOut[] = {{0.2f, 0.2f, 1}, {0.2f, 0.2f, 0}, {0.2f, 0.2f, -6}, {2, 2, -1}};
    if (!BuildCase(tri, 3, triFaces, 1, sun, 4, 8, triIn, 1, triOut, 4, "triangle")) return NO;

    // The shared diagonal is stored twice, the way a shading seam splits a quad.
    simd_float3 seam[6] = {{0, 0, 0}, {1, 0, 0}, {1, 1, 0}, {0, 0, 0}, {1, 1, 0}, {0, 1, 0}};
    uint32_t seamFaces[6] = {0, 1, 2, 3, 4, 5};
    simd_float3 seamIn[] = {{0.7f, 0.2f, -1}, {0.2f, 0.7f, -1}};
    if (!BuildCase(seam, 6, seamFaces, 2, sun, 4, 12, seamIn, 2, triOut, 2, "seam")) return NO;

    simd_float3 box[8] = {
        {-1, -1, -1}, {1, -1, -1}, {1, 1, -1}, {-1, 1, -1},
        {-1, -1, 1}, {1, -1, 1}, {1, 1, 1}, {-1, 1, 1},
    };
    uint32_t boxFaces[] = {
        3, 6, 2, 3, 7, 6,
        0, 1, 5, 0, 5, 4,
        1, 2, 6, 1, 6, 5,
        4, 7, 3, 4, 3, 0,
        4, 6, 7, 4, 5, 6,
        0, 3, 2, 0, 2, 1,
    };
    simd_float3 up = {0, 1, 0};
    simd_float3 boxIn[] = {{0, -2, 0}, {0, 0, 0}};
    simd_float3 boxOut[] = {{0, 2, 0}, {0, 0.995f, 0}, {3, -2, 0}};
    if (!BuildCase(box, 8, boxFaces, 12, up, 10, 12, boxIn, 2, boxOut, 3, "box")) return NO;
    uint32_t empty[3] = {0, 0, 0};
    if (MeshFrom(tri, 3, empty, 1) != NULL) {
        fprintf(stderr, "FAIL shadow volume degenerate\n");
        return NO;
    }
    return YES;
}

// MARK: - Scene pass

static id<MTLDepthStencilState> VolumeState(id<MTLDevice> device, BOOL reverseZ) {
    MTLDepthStencilDescriptor *state = [MTLDepthStencilDescriptor new];
    state.depthCompareFunction = reverseZ ? MTLCompareFunctionGreaterEqual : MTLCompareFunctionLessEqual;
    state.depthWriteEnabled = NO;
    MTLStencilDescriptor *front = [MTLStencilDescriptor new];
    front.stencilCompareFunction = MTLCompareFunctionAlways;
    front.depthFailureOperation = MTLStencilOperationDecrementWrap;
    front.writeMask = 0xff;
    MTLStencilDescriptor *back = [front copy];
    back.depthFailureOperation = MTLStencilOperationIncrementWrap;
    state.frontFaceStencil = front;
    state.backFaceStencil = back;
    return [device newDepthStencilStateWithDescriptor:state];
}

static id<MTLDepthStencilState> ResolveState(id<MTLDevice> device) {
    MTLDepthStencilDescriptor *state = [MTLDepthStencilDescriptor new];
    state.depthCompareFunction = MTLCompareFunctionAlways;
    state.depthWriteEnabled = NO;
    MTLStencilDescriptor *test = [MTLStencilDescriptor new];
    test.stencilCompareFunction = MTLCompareFunctionNotEqual;
    test.readMask = 0xff;
    state.frontFaceStencil = state.backFaceStencil = test;
    return [device newDepthStencilStateWithDescriptor:state];
}

static uint32_t ReadIndex(const uint8_t *bytes, NSUInteger bytesPerIndex, NSUInteger i) {
    if (bytesPerIndex == 2) return ((const uint16_t *)bytes)[i];
    if (bytesPerIndex == 4) return ((const uint32_t *)bytes)[i];
    return UINT32_MAX;
}

@implementation FlightShadowPass {
    id<MTLDevice> _device;
    id<MTLLibrary> _library;
    id<MTLRenderPipelineState> _volume, _resolve;
    id<MTLDepthStencilState> _reverse, _forward, _inShadow;
    MTLPixelFormat _colorFormat, _depthFormat, _stencilFormat;
    NSUInteger _samples;
    BOOL _pipelineReverse, _logged;
    NSMapTable<SCNGeometry *, id> *_meshes;
    ShadowScratch _scratch;
    uint32_t *_remap;
    uint32_t _remapCap;
    id<MTLBuffer> _vertices, _indices;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if (!(self = [super init])) return nil;
    _device = device;
    _extrusion = 600;
    _litScale = 0.15f;
    _sunDirection = simd_normalize(simd_make_float3(-0.4f, 0.7f, -0.5f));
    NSURL *url = [NSBundle.mainBundle URLForResource:@"FlightShadow" withExtension:@"metal" subdirectory:@"shaders"];
    NSString *source = url ? [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:nil] : nil;
    NSError *error = nil;
    if (source) _library = [device newLibraryWithSource:source options:nil error:&error];
    if (!_library) NSLog(@"Flight shadows: shader unavailable %@", error);
    _node = [SCNNode node];
    _node.name = @"Shadow volumes";
    _node.castsShadow = NO;
    _node.renderingOrder = 45;
    _node.rendererDelegate = self;
    _node.hidden = YES;
    SCNVector3 low = SCNVector3Make(-1, -1, -1), high = SCNVector3Make(1, 1, 1);
    [_node setBoundingBoxMin:&low max:&high];
    _reverse = VolumeState(device, YES);
    _forward = VolumeState(device, NO);
    _inShadow = ResolveState(device);
    _meshes = [NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality | NSPointerFunctionsWeakMemory
                                    valueOptions:NSPointerFunctionsStrongMemory];
    return self;
}
- (void)dealloc {
    _node.rendererDelegate = nil;
    for (id value in _meshes.objectEnumerator)
        if ([value isKindOfClass:NSValue.class]) MeshFree([value pointerValue]);
    free(_scratch.points);
    free(_scratch.indices);
    free(_remap);
}
- (BOOL)available { return _library != nil && _reverse && _forward && _inShadow; }
- (void)setActive:(BOOL)active {
    _active = active && self.available;
    _node.hidden = !_active;
}
- (void)setSunDirection:(simd_float3)sunDirection {
    float length = simd_length(sunDirection);
    if (length > 1e-6f) _sunDirection = sunDirection / length;
}
- (void)setExtrusion:(float)extrusion {
    if (extrusion > 1) _extrusion = extrusion;
}
- (void)setLitScale:(float)litScale {
    _litScale = MIN(MAX(litScale, 0), 1);
}
- (NSDictionary *)sceneTechnique {
    if (!_active) return nil;
    return @{
        @"sequence": @[@"scene"],
        @"passes": @{
            @"scene": @{
                @"draw": @"DRAW_SCENE",
                @"outputs": @{@"color": @"COLOR", @"depth": @"shadowDepth", @"stencil": @"shadowDepth"},
                @"colorStates": @{@"clear": @YES, @"clearColor": @"sceneBackground"},
                @"depthStates": @{@"clear": @YES},
                @"stencilStates": @{@"clear": @YES, @"enable": @NO},
            },
        },
        @"targets": @{@"shadowDepth": @{@"type": @"depth", @"format": @"depth32Float_stencil8"}},
    };
}
- (void)placeWithCamera:(SCNNode *)camera {
    _node.simdWorldTransform = camera.simdWorldTransform;
    float far = camera.camera.zFar > 1 ? camera.camera.zFar : 40000;
    SCNVector3 low = SCNVector3Make(-far, -far, -far), high = SCNVector3Make(far, far, 1);
    [_node setBoundingBoxMin:&low max:&high];
}

- (ShadowMesh *)meshForGeometry:(SCNGeometry *)geometry {
    id cached = [_meshes objectForKey:geometry];
    if (cached) return cached == [NSNull null] ? NULL : [cached pointerValue];
    SCNGeometrySource *source = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    ShadowMesh *mesh = NULL;
    if (source.floatComponents && source.bytesPerComponent == 4 && source.componentsPerVector >= 3 &&
        source.vectorCount > 0 && source.vectorCount <= 1000000 && source.data) {
        uint32_t vertices = (uint32_t)source.vectorCount;
        simd_float3 *points = malloc(vertices * sizeof(*points));
        uint32_t faceCap = 0, faceCount = 0, *faces = NULL;
        const uint8_t *base = (const uint8_t *)source.data.bytes + source.dataOffset;
        BOOL ok = points != NULL;
        for (uint32_t i = 0; ok && i < vertices; i++) {
            const float *f = (const float *)(base + (size_t)i * source.dataStride);
            if ((const uint8_t *)(f + 3) > (const uint8_t *)source.data.bytes + source.data.length) ok = NO;
            else points[i] = simd_make_float3(f[0], f[1], f[2]);
        }
        for (NSUInteger e = 0; ok && e < geometry.geometryElementCount; e++) {
            SCNGeometryElement *element = [geometry geometryElementAtIndex:e];
            if (element.primitiveType != SCNGeometryPrimitiveTypeTriangles ||
                (element.bytesPerIndex != 2 && element.bytesPerIndex != 4) || !element.data) continue;
            NSUInteger start = 0, count = element.primitiveCount * 3;
            if (element.primitiveRange.length > 0) {
                start = element.primitiveRange.location * 3;
                count = element.primitiveRange.length * 3;
            }
            if (start + count > element.data.length / element.bytesPerIndex) { ok = NO; break; }
            if (!Grow((void **)&faces, &faceCap, faceCount + (uint32_t)count, sizeof(uint32_t))) { ok = NO; break; }
            const uint8_t *idx = element.data.bytes;
            for (NSUInteger i = 0; i < count; i++) {
                uint32_t id = ReadIndex(idx, element.bytesPerIndex, start + i);
                if (id >= vertices) { ok = NO; break; }
                faces[faceCount++] = id;
            }
        }
        if (ok && faceCount >= 3) mesh = MeshFrom(points, vertices, faces, faceCount / 3);
        free(points);
        free(faces);
    }
    [_meshes setObject:mesh ? [NSValue valueWithPointer:mesh] : [NSNull null] forKey:geometry];
    return mesh;
}

- (void)addNode:(SCNNode *)node {
    if (node.skinner) return;
    ShadowMesh *mesh = [self meshForGeometry:node.geometry];
    if (!mesh) return;
    if (mesh->vertices > _remapCap) {
        uint32_t *next = realloc(_remap, mesh->vertices * sizeof(*_remap));
        if (!next) return;
        _remap = next;
        _remapCap = mesh->vertices;
    }
    SCNNode *pose = node.presentationNode ?: node;
    Append(&_scratch, mesh, pose.simdWorldTransform, _sunDirection, _remap, _remapCap);
}

- (void)gather:(SCNNode *)node {
    if (!node || node.hidden || node == _node) return;
    if (node.geometry && node.castsShadow) [self addNode:node];
    for (SCNNode *child in node.childNodes) [self gather:child];
}

- (BOOL)preparePipeline:(MTLRenderPassDescriptor *)pass reverseZ:(BOOL)reverseZ {
    id<MTLTexture> color = pass.colorAttachments[0].texture;
    id<MTLTexture> depth = pass.depthAttachment.texture;
    id<MTLTexture> stencil = pass.stencilAttachment.texture;
    if (!color || !depth || !stencil) return NO;
    if (_volume && _colorFormat == color.pixelFormat && _depthFormat == depth.pixelFormat &&
        _stencilFormat == stencil.pixelFormat && _samples == color.sampleCount && _pipelineReverse == reverseZ) return YES;
    MTLRenderPipelineDescriptor *spec = [MTLRenderPipelineDescriptor new];
    spec.vertexFunction = [_library newFunctionWithName:@"flightShadowVolume"];
    spec.fragmentFunction = [_library newFunctionWithName:@"flightShadowShade"];
    spec.colorAttachments[0].pixelFormat = _colorFormat = color.pixelFormat;
    spec.colorAttachments[0].writeMask = MTLColorWriteMaskNone;
    spec.depthAttachmentPixelFormat = _depthFormat = depth.pixelFormat;
    spec.stencilAttachmentPixelFormat = _stencilFormat = stencil.pixelFormat;
    spec.rasterSampleCount = _samples = color.sampleCount;
    MTLRenderPipelineDescriptor *resolve = [spec copy];
    resolve.vertexFunction = [_library newFunctionWithName:@"flightShadowResolve"];
    resolve.colorAttachments[0].writeMask = MTLColorWriteMaskAll;
    resolve.colorAttachments[0].blendingEnabled = YES;
    resolve.colorAttachments[0].sourceRGBBlendFactor = MTLBlendFactorZero;
    resolve.colorAttachments[0].destinationRGBBlendFactor = MTLBlendFactorBlendColor;
    resolve.colorAttachments[0].sourceAlphaBlendFactor = MTLBlendFactorZero;
    resolve.colorAttachments[0].destinationAlphaBlendFactor = MTLBlendFactorOne;
    NSError *error = nil;
    _volume = [_device newRenderPipelineStateWithDescriptor:spec error:&error];
    _resolve = _volume ? [_device newRenderPipelineStateWithDescriptor:resolve error:&error] : nil;
    _pipelineReverse = reverseZ;
    if (!_resolve && !_logged) {
        _logged = YES;
        NSLog(@"Flight shadows: %@", error);
    }
    return _resolve != nil;
}

- (void)renderNode:(SCNNode *)node renderer:(SCNRenderer *)renderer arguments:(NSDictionary<NSString *,id> *)arguments {
    id<MTLRenderCommandEncoder> encoder = renderer.currentRenderCommandEncoder;
    MTLRenderPassDescriptor *pass = renderer.currentRenderPassDescriptor;
    if (!_active || !encoder || !renderer.scene) return;
    BOOL reverseZ = renderer.usesReverseZ;
    if (![self preparePipeline:pass reverseZ:reverseZ]) return;
    _scratch.pointCount = 0;
    _scratch.indexCount = 0;
    [self gather:renderer.scene.rootNode];
    if (!_scratch.indexCount) return;
    NSUInteger vbytes = _scratch.pointCount * sizeof(simd_float3);
    NSUInteger ibytes = _scratch.indexCount * sizeof(uint32_t);
    if (!_vertices || _vertices.length < vbytes)
        _vertices = [_device newBufferWithLength:MAX(vbytes, (NSUInteger)1 << 20) options:MTLResourceStorageModeShared];
    if (!_indices || _indices.length < ibytes)
        _indices = [_device newBufferWithLength:MAX(ibytes, (NSUInteger)1 << 20) options:MTLResourceStorageModeShared];
    if (!_vertices || !_indices) return;
    memcpy(_vertices.contents, _scratch.points, vbytes);
    memcpy(_indices.contents, _scratch.indices, ibytes);
    simd_float4x4 view = SCNMatrix4ToMat4([arguments[SCNViewTransform] SCNMatrix4Value]);
    simd_float4x4 projection = SCNMatrix4ToMat4([arguments[SCNProjectionTransform] SCNMatrix4Value]);
    simd_float4x4 clip = simd_mul(projection, view);
    simd_float4 extrusion = simd_make_float4(_sunDirection * _extrusion, 0);
    [encoder pushDebugGroup:@"Shadow volumes"];
    [encoder setCullMode:MTLCullModeNone];
    [encoder setFrontFacingWinding:MTLWindingCounterClockwise];
    [encoder setDepthClipMode:MTLDepthClipModeClamp];
    [encoder setRenderPipelineState:_volume];
    [encoder setDepthStencilState:reverseZ ? _reverse : _forward];
    [encoder setStencilReferenceValue:0];
    [encoder setVertexBuffer:_vertices offset:0 atIndex:0];
    [encoder setVertexBytes:&clip length:sizeof(clip) atIndex:1];
    [encoder setVertexBytes:&extrusion length:sizeof(extrusion) atIndex:2];
    [encoder drawIndexedPrimitives:MTLPrimitiveTypeTriangle indexCount:_scratch.indexCount
                         indexType:MTLIndexTypeUInt32 indexBuffer:_indices indexBufferOffset:0];
    float keep = _litScale;
    [encoder setRenderPipelineState:_resolve];
    [encoder setDepthStencilState:_inShadow];
    [encoder setBlendColorRed:keep green:keep blue:keep alpha:1];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:3];
    [encoder setDepthClipMode:MTLDepthClipModeClip];
    [encoder popDebugGroup];
}
@end
