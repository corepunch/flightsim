#import "MeshPickableAttributes.h"
#import <objc/runtime.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>
static char MeshAttributeOwnerKey;
id<MTLBuffer> MeshAttributeBuffer(SCNGeometry *geometry,SCNGeometrySource *source){
    if(![source.semantic isEqual:SCNGeometrySourceSemanticNormal] && ![source.semantic isEqual:SCNGeometrySourceSemanticColor])return nil;
    return objc_getAssociatedObject(geometry,&MeshAttributeOwnerKey);
}
const void *MeshAttributeBytes(SCNGeometry *geometry,SCNGeometrySource *source,NSUInteger *length){
    id<MTLBuffer> bytes=MeshAttributeBuffer(geometry,source);
    if(bytes){if(length)*length=bytes.length;return bytes.contents;}
    NSData *cpu=source.data;if(length)*length=cpu.length;return cpu.bytes;
}
SCNGeometry *MeshPickableGeometry(NSData *surface,id<MTLBuffer> shading,NSUInteger first,NSUInteger count,NSArray<SCNGeometryElement *> *elements){
    return MeshPickableGeometryRange(surface,first,shading,first,count,elements);
}
SCNGeometry *MeshPickableGeometryRange(NSData *surface,NSUInteger surfaceFirst,id<MTLBuffer> shading,
                                      NSUInteger shadingFirst,NSUInteger count,NSArray<SCNGeometryElement *> *elements) {
    NSUInteger surfaceCount=surface.length/sizeof(MeshPickableVertex);
    NSUInteger shadingCount=shading.length/sizeof(MeshShadingVertex);
    if(!count || !shading || shading.storageMode!=MTLStorageModeShared ||
       surfaceFirst>surfaceCount || count>surfaceCount-surfaceFirst ||
       shadingFirst>shadingCount || count>shadingCount-shadingFirst) return nil;
    NSUInteger cpu=surfaceFirst*sizeof(MeshPickableVertex),gpu=shadingFirst*sizeof(MeshShadingVertex);
    SCNGeometrySource*P=[SCNGeometrySource geometrySourceWithData:surface semantic:SCNGeometrySourceSemanticVertex vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:cpu dataStride:sizeof(MeshPickableVertex)];
    SCNGeometrySource*N=[SCNGeometrySource geometrySourceWithBuffer:shading vertexFormat:MTLVertexFormatChar3Normalized semantic:SCNGeometrySourceSemanticNormal vertexCount:count dataOffset:gpu dataStride:sizeof(MeshShadingVertex)];
    SCNGeometrySource*U=[SCNGeometrySource geometrySourceWithData:surface semantic:SCNGeometrySourceSemanticTexcoord vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:4 dataOffset:cpu+offsetof(MeshPickableVertex,uv) dataStride:sizeof(MeshPickableVertex)];
    SCNGeometrySource*C=[SCNGeometrySource geometrySourceWithBuffer:shading vertexFormat:MTLVertexFormatUCharNormalized semantic:SCNGeometrySourceSemanticColor vertexCount:count dataOffset:gpu+offsetof(MeshShadingVertex,ambientVisibility) dataStride:sizeof(MeshShadingVertex)];
    if(!P||!N||!U||!C)return nil;
    SCNGeometry *geometry=[SCNGeometry geometryWithSources:@[P,N,U,C] elements:elements];
    // SceneKit may vend fresh SCNGeometrySource wrappers on enumeration.
    // The owning geometry is stable; both LODs point to the same Metal bytes.
    if(geometry)objc_setAssociatedObject(geometry,&MeshAttributeOwnerKey,shading,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return geometry;
}

SCNGeometry *MeshTerrainGeometry(NSData *vertices, NSData *colors,
                                 NSArray<SCNGeometryElement *> *elements, id<MTLDevice> device) {
    const NSUInteger stride = 8*sizeof(float);
    NSUInteger count = vertices.length / stride;
    if (!device || !count || vertices.length%stride || colors.length!=count*4*sizeof(float) || !elements.count)
        return nil;

    const float *v=vertices.bytes, *c=colors.bytes;
    BOOL wide = NO;
    for (NSUInteger i=0; i<count; ++i) {
        for (int j=0; j<4; ++j) {
            float x=c[4*i+j];
            if (!isfinite(x) || fabsf(x)>65504.f) return nil;
            if ((j==3 || x==truncf(x)) && (float)(__fp16)x!=x) wide=YES;
        }
    }
    NSUInteger step = wide ? sizeof(MeshTerrainFloatShading) : sizeof(MeshTerrainShading);
    id<MTLBuffer> shading = [device newBufferWithLength:count*step
                                               options:MTLResourceStorageModeShared];
    uint8_t *gpu = shading.contents;
    if (!gpu) return nil;
    MeshPickableVertex *cpu = malloc(count*sizeof(*cpu));
    if (!cpu) return nil;
    for (NSUInteger i=0; i<count; ++i, v+=8, c+=4, gpu+=step) {
        memcpy(cpu[i].xyz,v,sizeof(cpu[i].xyz));
        memcpy(cpu[i].uv,v+6,sizeof(cpu[i].uv));
        int8_t normal[4] = {0};
        for (int j=0; j<3; ++j) {
            float n = v[3+j];
            if (!isfinite(n) || fabsf(n)>1.000001f) { free(cpu); return nil; }
            normal[j] = (int8_t)lrintf(n*127.f);
        }
        memcpy(gpu,normal,sizeof(normal));
        if (wide) {
            memcpy(gpu+offsetof(MeshTerrainFloatShading,channels),c,4*sizeof(float));
        } else {
            MeshTerrainShading *row = (MeshTerrainShading *)gpu;
            for (int j=0; j<4; ++j) row->channels[j] = (__fp16)c[j];
        }
    }

    NSData *surface = [[NSData alloc] initWithBytesNoCopy:cpu length:count*sizeof(*cpu) freeWhenDone:YES];
    SCNGeometrySource *pos = [SCNGeometrySource geometrySourceWithData:surface semantic:SCNGeometrySourceSemanticVertex
        vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:sizeof(float)
        dataOffset:0 dataStride:sizeof(*cpu)];
    SCNGeometrySource *uv = [SCNGeometrySource geometrySourceWithData:surface semantic:SCNGeometrySourceSemanticTexcoord
        vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:sizeof(float)
        dataOffset:offsetof(MeshPickableVertex,uv) dataStride:sizeof(*cpu)];
    SCNGeometrySource *normal = [SCNGeometrySource geometrySourceWithBuffer:shading vertexFormat:MTLVertexFormatChar3Normalized
        semantic:SCNGeometrySourceSemanticNormal vertexCount:count dataOffset:0 dataStride:step];
    SCNGeometrySource *color = [SCNGeometrySource geometrySourceWithBuffer:shading vertexFormat:wide ? MTLVertexFormatFloat4 : MTLVertexFormatHalf4
        semantic:SCNGeometrySourceSemanticColor vertexCount:count dataOffset:offsetof(MeshTerrainShading,channels) dataStride:step];
    if (!pos || !uv || !normal || !color) return nil;
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:@[pos,normal,uv,color] elements:elements];
    if (geometry) objc_setAssociatedObject(geometry,&MeshAttributeOwnerKey,shading,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return geometry;
}

// SceneKit only exposes the buffer-based element constructor on newer
// systems. Test the selector at runtime and retain the data path elsewhere.
@interface SCNGeometryElement (MeshMetalElements)
+ (instancetype)geometryElementWithBuffer:(id<MTLBuffer>)buffer primitiveType:(SCNGeometryPrimitiveType)type
                           primitiveCount:(NSInteger)count bytesPerIndex:(NSInteger)width;
@end

// The caller passes newly created static triangle groups with one material
// per element. A single cell owns the heap, so unloading it retires all of
// the allocations together. Never change buffers after publication.
BOOL MeshPoolStaticIndices(NSArray<SCNNode *> *parts,id<MTLDevice> device) {
    if (!device || ![SCNGeometryElement respondsToSelector:@selector(geometryElementWithBuffer:primitiveType:primitiveCount:bytesPerIndex:)]) return NO;
    NSUInteger required=0,small=0;
    for (SCNNode *part in parts) {
        SCNGeometry *g=part.geometry;
        if (!g || g.levelsOfDetail.count || !g.geometryElements.count ||
            g.geometryElements.count!=g.materials.count) return NO;
        for (SCNGeometryElement *e in g.geometryElements) {
            NSUInteger bytes=e.data.length;
            if (e.primitiveType!=SCNGeometryPrimitiveTypeTriangles || !bytes ||
                (e.bytesPerIndex!=2 && e.bytesPerIndex!=4) || e.primitiveCount<=0 ||
                bytes%(3*e.bytesPerIndex) || bytes/(3*e.bytesPerIndex)!=(NSUInteger)e.primitiveCount) return NO;
            MTLSizeAndAlign info=[device heapBufferSizeAndAlignWithLength:bytes options:MTLResourceStorageModeShared];
            if (!info.align || !info.size || required>NSUIntegerMax-(info.align-1)) return NO;
            required=((required+info.align-1)/info.align)*info.align;
            if (required>NSUIntegerMax-info.size) return NO;
            required+=info.size;
            if (bytes<=4096) ++small;
        }
    }
    if (small<4) return NO;
    MTLHeapDescriptor *desc=[MTLHeapDescriptor new];
    desc.storageMode=MTLStorageModeShared;
    desc.size=required;
    id<MTLHeap> heap=[device newHeapWithDescriptor:desc];
    if (!heap) return NO;
    heap.label=@"Static cell triangle indices";
    NSMutableArray *replacement=[NSMutableArray arrayWithCapacity:parts.count];
    for (SCNNode *part in parts) {
        SCNGeometry *g=part.geometry;
        NSMutableArray *draw=[NSMutableArray array],*pick=[NSMutableArray array];
        for (SCNGeometryElement *e in g.geometryElements) {
            NSData *indices=e.data;
            id<MTLBuffer> buffer=[heap newBufferWithLength:indices.length options:MTLResourceStorageModeShared];
            if (!buffer || !buffer.contents) return NO;
            memcpy(buffer.contents,indices.bytes,indices.length);
            SCNGeometryElement *element=[SCNGeometryElement geometryElementWithBuffer:buffer primitiveType:e.primitiveType
                                                                    primitiveCount:e.primitiveCount bytesPerIndex:e.bytesPerIndex];
            if (!element) return NO;
            [draw addObject:element];
            // Native segment tests require NSData. This immutable view keeps
            // the Metal allocation alive without retaining the builder bytes.
            NSData *view=[[NSData alloc] initWithBytesNoCopy:buffer.contents length:indices.length
                                        deallocator:^(void *p,NSUInteger n){ (void)buffer.length; }];
            SCNGeometryElement *query=[SCNGeometryElement geometryElementWithData:view primitiveType:e.primitiveType
                                                                  primitiveCount:e.primitiveCount bytesPerIndex:e.bytesPerIndex];
            // Compare against a fresh element. SceneKit can use a sentinel
            // for the default range even when every triangle is active.
            if (!query || !NSEqualRanges(e.primitiveRange,query.primitiveRange)) return NO;
            [pick addObject:query];
        }
        // SceneKit tests the root geometry, but renders the selected LOD.
        // Both views use identical vertices, triangle order and materials.
        SCNGeometry *cpu=[SCNGeometry geometryWithSources:g.geometrySources elements:pick];
        SCNGeometry *gpu=[SCNGeometry geometryWithSources:g.geometrySources elements:draw];
        // Compact normals and AO have a borrowed inspection API on both
        // views. Keep the original allocation and its device identity.
        id<MTLBuffer> shading=objc_getAssociatedObject(g,&MeshAttributeOwnerKey);
        if (shading) {
            if (shading.device!=device) return NO;
            objc_setAssociatedObject(cpu,&MeshAttributeOwnerKey,shading,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            objc_setAssociatedObject(gpu,&MeshAttributeOwnerKey,shading,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        cpu.materials=g.materials;
        gpu.materials=g.materials;
        // A positive threshold lets SceneKit upload the query elements as
        // standalone buffers when a new view selects distance zero. The
        // heap-backed view is valid at every distance, including zero.
        cpu.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:gpu worldSpaceDistance:0]];
        [replacement addObject:cpu];
    }
    for (NSUInteger i=0;i<parts.count;++i) parts[i].geometry=replacement[i];
    return YES;
}
