#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"

// MARK: - Street cell upload

// Positions and longitudinal UVs span the whole map. The remaining channels
// hold unit normals, ambient light, lane counts and local distances in metres.
typedef struct {
    float position[3];
    uint32_t normal;
    simd_float2 uv;
    simd_half4 color;
} StreetVertex;
_Static_assert(sizeof(StreetVertex) == 32, "Street vertex layout");

static uint32_t NormalComponent(float value) {
    return (uint32_t)lrintf(simd_clamp(value,-1.f,1.f)*511.f) & 1023u;
}

static SCNGeometrySource *StreetSource(id<MTLBuffer> buffer, SCNGeometrySourceSemantic semantic,
                                       MTLVertexFormat format, NSUInteger offset) {
    return [SCNGeometrySource geometrySourceWithBuffer:buffer vertexFormat:format semantic:semantic
        vertexCount:buffer.length/sizeof(StreetVertex) dataOffset:offset dataStride:sizeof(StreetVertex)];
}

static NSUInteger StreetBufferSize(id<MTLDevice> device, NSUInteger length, MTLResourceOptions options) {
    MTLSizeAndAlign layout = [device heapBufferSizeAndAlignWithLength:length options:options];
    return (layout.size + layout.align - 1) & ~(layout.align - 1);
}

SCNNode *LCStreetMeshNode(LCMesh *mesh, NSArray<SCNMaterial *> *palette, id<MTLDevice> device) {
    NSUInteger count = mesh.vertices.length/LCMeshStride;
    if (!count || !mesh.groups.count) return nil;
    BOOL narrow = count <= UINT16_MAX + 1u;
    NSUInteger width = narrow ? sizeof(uint16_t) : sizeof(uint32_t);
    // SceneKit needs a separate index buffer starting at zero for each
    // material. Allocate them beside the vertices in a single cell heap.
    MTLResourceOptions options = MTLResourceStorageModeShared | MTLResourceCPUCacheModeWriteCombined;
    MTLHeapDescriptor *descriptor = [MTLHeapDescriptor new];
    descriptor.resourceOptions = options;
    descriptor.size = StreetBufferSize(device,count*sizeof(StreetVertex),options);
    for (LCMeshGroup *group in mesh.groups)
        descriptor.size += StreetBufferSize(device,group.indices.length/sizeof(uint32_t)*width,options);
    id<MTLHeap> heap = [device newHeapWithDescriptor:descriptor];
    heap.label = @"City street cell";
    id<MTLBuffer> vertices = [heap newBufferWithLength:count*sizeof(StreetVertex) options:options];
    if (!vertices) [NSException raise:NSMallocException format:@"Cannot allocate street cell vertices"];
    vertices.label = @"City street vertices";

    const float *source = mesh.vertices.bytes;
    const simd_float4 *color = mesh.colors.bytes;
    StreetVertex *out = vertices.contents;
    simd_float3 low = {INFINITY,INFINITY,INFINITY}, high = -low;
    for (NSUInteger i=0; i<count; ++i, source+=LCMeshStride/sizeof(float)) {
        simd_float3 p = {source[0],source[1],source[2]};
        low = simd_min(low,p);
        high = simd_max(high,p);
        uint32_t normal = NormalComponent(source[3]) | NormalComponent(source[4])<<10 | NormalComponent(source[5])<<20;
        out[i] = (StreetVertex){{p.x,p.y,p.z},normal,{source[6],source[7]},__builtin_convertvector(color[i],simd_half4)};
    }
    NSArray *sources = @[
        StreetSource(vertices,SCNGeometrySourceSemanticVertex,MTLVertexFormatFloat3,offsetof(StreetVertex,position)),
        StreetSource(vertices,SCNGeometrySourceSemanticNormal,MTLVertexFormatInt1010102Normalized,offsetof(StreetVertex,normal)),
        StreetSource(vertices,SCNGeometrySourceSemanticTexcoord,MTLVertexFormatFloat2,offsetof(StreetVertex,uv)),
        StreetSource(vertices,SCNGeometrySourceSemanticColor,MTLVertexFormatHalf4,offsetof(StreetVertex,color))
    ];

    NSMutableArray *elements = [NSMutableArray arrayWithCapacity:mesh.groups.count];
    NSMutableArray *materials = [NSMutableArray arrayWithCapacity:mesh.groups.count];
    for (LCMeshGroup *group in mesh.groups) {
        const uint32_t *src = group.indices.bytes;
        NSUInteger n = group.indices.length/sizeof(*src);
        id<MTLBuffer> indices = [heap newBufferWithLength:n*width options:options];
        if (!indices) [NSException raise:NSMallocException format:@"Cannot allocate street cell indices"];
        indices.label = @"City street indices";
        if (narrow) {
            uint16_t *dst = indices.contents;
            for (NSUInteger i=0; i<n; ++i) dst[i] = (uint16_t)src[i];
        } else {
            memcpy(indices.contents,src,group.indices.length);
        }
        SCNGeometryElement *element = [SCNGeometryElement geometryElementWithBuffer:indices
            primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:n/3 bytesPerIndex:width];
        [elements addObject:element];
        [materials addObject:palette[group.slot]];
    }
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:elements];
    geometry.materials = materials;
    // SceneKit cannot infer the culling volume from a GPU-backed source.
    SCNVector3 minimum = SCNVector3FromFloat3(low), maximum = SCNVector3FromFloat3(high);
    [geometry setBoundingBoxMin:&minimum max:&maximum];
    return [SCNNode nodeWithGeometry:geometry];
}
