#import "Route.h"
#include <math.h>
#include <string.h>

@implementation RCPart @end
@implementation RCMesh @end
@implementation RCInstance @end

// MARK: - Geometry uploads
// Most city geometry already carries a shared immutable normal + lighting
// buffer. Other models (props, rail, garage) use plain SceneKit attributes.
typedef struct { float normal[3], color[4]; } RCShading;
typedef struct { const uint8_t *base; NSUInteger stride, width, count; } RCChannel;
static RCChannel Channel(SCNGeometry *g,NSString *semantic,NSUInteger vertices,NSUInteger components) {
    SCNGeometrySource *s=[g geometrySourcesForSemantic:semantic].firstObject;
    if (!s) return (RCChannel){0};
    NSUInteger length=0, width=s.bytesPerComponent, n=MIN(components,s.componentsPerVector);
    const uint8_t *bytes=MeshAttributeBytes(g,s,&length);
    NSUInteger stride=s.dataStride ?: width*s.componentsPerVector;
    if (!bytes || !n || vertices>s.vectorCount || !stride || s.dataOffset>length ||
        !(width==1 || (s.floatComponents && (width==2 || width==4))) ||
        length-s.dataOffset<n*width || vertices-1>(length-s.dataOffset-n*width)/stride ||
        (n<components && ![semantic isEqual:SCNGeometrySourceSemanticColor]))
        [NSException raise:@"CityChannel" format:@"Invalid %@ source in %@",semantic,g.name];
    return (RCChannel){bytes+s.dataOffset,stride,width,n};
}

static void Read(RCChannel channel,NSUInteger i,float *result,BOOL sign) {
    if (!channel.base) return;
    const uint8_t *p=channel.base+i*channel.stride;
    if (channel.width==4) {
        memcpy(result,p,channel.count*4);
        return;
    }
    for (NSUInteger k=0;k<channel.count;k++) {
        if (channel.width==2) {
            __fp16 value; memcpy(&value,p+k*2,2); result[k]=value;
        } else result[k]=sign ? ((const int8_t *)p)[k]/127.f : p[k]/255.f;
    }
}

@implementation RCStream {
    id<MTLDevice> _device;
    NSMutableArray<id<MTLHeap>> *_heaps;
    NSMapTable<SCNGeometry *,RCMesh *> *_meshes;
    NSMapTable<SCNNode *,RCInstance *> *_mounted,*_next;
    NSMutableArray<RCInstance *> *_instances;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device {
    if (!(self=[super init]) || !device) return nil;
    _device=device;
    _heaps=[NSMutableArray array];
    _meshes=[NSMapTable weakToWeakObjectsMapTable];
    _mounted=[NSMapTable strongToStrongObjectsMapTable];
    _next=[NSMapTable strongToStrongObjectsMapTable];
    _instances=[NSMutableArray array];
    return self;
}

// Suballocate small meshes instead of paying a VM page per vertex/index list.
- (id<MTLBuffer>)allocate:(NSUInteger)size {
    MTLResourceOptions options=MTLResourceStorageModeShared;
    MTLSizeAndAlign layout=[_device heapBufferSizeAndAlignWithLength:size options:options];
    for (id<MTLHeap> heap in _heaps)
        if ([heap maxAvailableSizeWithAlignment:layout.align]>=layout.size)
            return [heap newBufferWithLength:size options:options];
    MTLHeapDescriptor *desc=[MTLHeapDescriptor new];
    desc.storageMode=MTLStorageModeShared;
    desc.size=MAX(2u<<20,layout.size);
    id<MTLHeap> heap=[_device newHeapWithDescriptor:desc];
    if (!heap) [NSException raise:@"CityGeometry" format:@"Cannot allocate %lu byte mesh heap",desc.size];
    [_heaps addObject:heap];
    return [heap newBufferWithLength:size options:options];
}

- (void)prepare:(RCMesh *)mesh {
    SCNGeometry *g=mesh->geometry;
    NSUInteger count=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount;
    if (!count || count>UINT32_MAX/(sizeof(RCVertex)+sizeof(RCShading)))
        [NSException raise:@"CityGeometry" format:@"Invalid vertex count in %@",g.name];
    RCChannel position=Channel(g,SCNGeometrySourceSemanticVertex,count,3);
    RCChannel uv=Channel(g,SCNGeometrySourceSemanticTexcoord,count,2);
    RCChannel normal=Channel(g,SCNGeometrySourceSemanticNormal,count,3);
    RCChannel color=Channel(g,SCNGeometrySourceSemanticColor,count,4);
    SCNGeometrySource *source=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    id<MTLBuffer> shared=MeshAttributeBuffer(g,source);
    if (shared && (normal.width!=1 || color.stride!=normal.stride ||
        !(normal.stride==sizeof(MeshShadingVertex) || normal.stride==sizeof(MeshTerrainShading) ||
          normal.stride==sizeof(MeshTerrainFloatShading))))
        [NSException raise:@"CityGeometry" format:@"Unknown packed geometry layout in %@",g.name];

    NSUInteger size=count*sizeof(RCVertex);
    mesh->shadeOffset=shared ? source.dataOffset : size;
    mesh->shadeWords=(uint32_t)((shared ? source.dataStride : sizeof(RCShading))/4);
    if (!shared) size+=count*sizeof(RCShading);
    NSMutableArray<RCPart *> *parts=[NSMutableArray array];
    NSArray *materials=g.materials;
    for (SCNGeometryElement *e in g.geometryElements) {
        if (e.primitiveType!=SCNGeometryPrimitiveTypeTriangles || !materials.count ||
            (e.bytesPerIndex!=2 && e.bytesPerIndex!=4) || e.primitiveCount<=0 ||
            e.primitiveCount>UINT32_MAX/(3*e.bytesPerIndex))
            [NSException raise:@"CityGeometry" format:@"Unsupported triangle list in %@",g.name];
        NSUInteger bytes=e.primitiveCount*3*e.bytesPerIndex;
        size=(size+3)&~(NSUInteger)3;
        if (bytes>e.data.length || size>UINT32_MAX-bytes)
            [NSException raise:@"CityGeometry" format:@"Missing CPU indices in %@",g.name];
        RCPart *part=[RCPart new];
        part->material=materials[parts.count%materials.count];
        NSString *fragment=part->material.shaderModifiers[SCNShaderModifierEntryPointFragment];
        part->alphaTest=[fragment containsString:@"discard_fragment"];
        part->offset=(uint32_t)size;
        part->count=(uint32_t)(e.primitiveCount*3);
        part->type=e.bytesPerIndex==2 ? MTLIndexTypeUInt16 : MTLIndexTypeUInt32;
        [parts addObject:part];
        size+=bytes;
    }
    mesh->data=[self allocate:size];
    if (!mesh->data || !parts.count || !position.base)
        [NSException raise:@"CityGeometry" format:@"Missing geometry %@",g.name];
    mesh->shading=shared ?: mesh->data;
    mesh->parts=parts;
    uint8_t *base=mesh->data.contents;
    RCVertex *vertices=(RCVertex *)base;
    if (position.stride==sizeof(RCVertex) && uv.stride==sizeof(RCVertex) &&
        uv.base==position.base+offsetof(RCVertex,uv)) {
        memcpy(vertices,position.base,count*sizeof(RCVertex));
    } else for (NSUInteger i=0;i<count;i++) {
        Read(position,i,vertices[i].xyz,NO);
        vertices[i].uv[0]=vertices[i].uv[1]=0;
        Read(uv,i,vertices[i].uv,NO);
    }
    if (!shared) {
        RCShading *shade=(RCShading *)(base+mesh->shadeOffset);
        for (NSUInteger i=0;i<count;i++) {
            shade[i]=(RCShading){{0,1,0},{1,1,1,1}};
            Read(normal,i,shade[i].normal,YES);
            Read(color,i,shade[i].color,NO);
        }
    }
    NSUInteger i=0;
    for (SCNGeometryElement *e in g.geometryElements) {
        RCPart *part=parts[i++];
        memcpy(base+part->offset,e.data.bytes,part->count*e.bytesPerIndex);
    }
}

// MARK: - Mount and retire the production stream
- (NSArray<RCInstance *> *)update:(SCNNode *)root camera:(SCNNode *)camera {
    simd_float3 eye=camera.simdWorldPosition,front=camera.simdWorldFront;
    [_instances removeAllObjects];
    for (NSInteger i=_heaps.count-1;i>=0;i--)
        if (!_heaps[i].usedSize) [_heaps removeObjectAtIndex:i];
    [root enumerateChildNodesUsingBlock:^(SCNNode *node,BOOL *stop) {
        SCNGeometry *geometry=node.geometry;
        if (!geometry || [node.name isEqual:@"HorizonTileSky"]) return;
        for (SCNNode *p=node;p;p=p.parentNode) if (p.hidden) return;
        // The zero-distance pooled-index alias has the same triangles as
        // the pickable source. Positive thresholds are actual model LODs.
        for (SCNLevelOfDetail *lod in geometry.levelsOfDetail) {
            if (lod.worldSpaceDistance<=0) continue;
            // The threshold is view-space depth. A lateral camera shift at
            // the same depth must not drop a tree to its more distant LOD.
            if (simd_dot(node.simdWorldPosition-eye,front)>lod.worldSpaceDistance) {
                geometry=lod.geometry;
                if (!geometry) return;
            }
        }
        simd_float4x4 transform=node.simdWorldTransform;
        RCInstance *item=[self->_mounted objectForKey:node];
        if (!item || item->mesh->geometry!=geometry ||
            memcmp(&item->model,&transform,sizeof(transform))) {
            RCMesh *mesh=[self->_meshes objectForKey:geometry];
            if (!mesh) {
                mesh=[RCMesh new];
                mesh->geometry=geometry;
                [self->_meshes setObject:mesh forKey:geometry];
            }
            item=[RCInstance new];
            item->mesh=mesh;
            item->model=transform;
            SCNVector3 lo,hi;
            [geometry getBoundingBoxMin:&lo max:&hi];
            simd_float3 low=(simd_float3)INFINITY,high=(simd_float3)-INFINITY;
            for (int mask=0;mask<8;mask++) {
                simd_float4 p={mask&1?hi.x:lo.x,mask&2?hi.y:lo.y,mask&4?hi.z:lo.z,1};
                simd_float3 w=simd_mul(transform,p).xyz;
                low=simd_min(low,w); high=simd_max(high,w);
            }
            item->low=low; item->high=high;
        }
        item->castsShadow=node.castsShadow;
        [self->_next setObject:item forKey:node];
        [self->_instances addObject:item];
    }];
    NSMapTable *old=_mounted;
    _mounted=_next;
    _next=old;
    [_next removeAllObjects];
    return _instances;
}
@end
