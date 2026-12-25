#import "LCScenePackedMesh.h"
#import <Metal/Metal.h>
#import <objc/runtime.h>

static char packedLayoutKey;

static MTLVertexFormat NativeFormat(LCVertexField field) {
    switch (field.encoding) {
        case LCVertexUNorm16: return field.components==3 ? MTLVertexFormatUShort3Normalized : MTLVertexFormatUShort2Normalized;
        case LCVertexSNorm8: return MTLVertexFormatChar3Normalized;
        case LCVertexUNorm8: return MTLVertexFormatUChar4Normalized;
        case LCVertexHalf: return field.components==4 ? MTLVertexFormatHalf4 : MTLVertexFormatHalf2;
        case LCVertexFloat: return field.components==3 ? MTLVertexFormatFloat3 : field.components==4 ? MTLVertexFormatFloat4 : MTLVertexFormatFloat2;
        case LCVertexAbsent: return MTLVertexFormatInvalid;
    }
    return MTLVertexFormatInvalid;
}

static SCNGeometrySource *NativeSource(id<MTLBuffer> buffer,LCVertexLayout layout,LCVertexField field,NSString *semantic) {
    SCNGeometrySource *source=[SCNGeometrySource geometrySourceWithBuffer:buffer vertexFormat:NativeFormat(field)
        semantic:semantic vertexCount:layout.count dataOffset:field.offset dataStride:layout.stride];
    // Do not inspect source.data here (the renderer owns the immutable buffer).
    // Metal's UShort3/Char3 formats are genuinely 6/3 bytes even though
    // SceneKit may expose them as four-component vector metadata.
    if (!source || (NSUInteger)source.vectorCount!=layout.count || source.dataOffset!=field.offset || source.dataStride!=layout.stride) return nil;
    return source;
}

NSArray<SCNGeometrySource *> *LCScenePackedSources(LCMesh *mesh,id<MTLDevice> device,
                                                   LCSceneStaticVertexFlags flags,LCVertexLayout *layout) {
    if (!device || !mesh || !layout || !mesh.groups.count || mesh.vertices.length%LCMeshStride) return nil;
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    if (!count || count>SIZE_MAX/16 || mesh.colors.length!=count*16) return nil;
    const float *vertices=mesh.vertices.bytes,*colors=mesh.colors.bytes;
    LCVertexLayout packed;
    if (!LCVertexAnalyse(vertices,colors,count,flags&LCSceneStaticNeedsNormals,flags&LCSceneStaticUnitColor,
                         flags&LCSceneStaticUnitUV,&packed)) return nil;
    for (LCMeshGroup *group in mesh.groups) {
        if (group.indices.length%sizeof(uint32_t) || !LCVertexValidateTriangles(&packed,vertices,group.indices.bytes,group.indices.length/sizeof(uint32_t))) return nil;
    }
    // The tight 17/21/14-byte formats are directly verified on Apple7
    // (M1): normalized 3-component native fetch with odd row stride and
    // all data sources alias one buffer. Other Metal families use natural
    // four-byte attribute/row alignment instead; no position quantization
    // or color range is weakened by the alignment decision.
    if ([device supportsFamily:MTLGPUFamilyApple7]) LCVertexFinalizeTightLayout(&packed);
    if (packed.stride>=48 || count>SIZE_MAX/packed.stride) return nil; // no memory win, retain exact float path
    id<MTLBuffer> buffer=[device newBufferWithLength:count*packed.stride options:MTLResourceStorageModeShared];
    if (!buffer || !LCVertexPack(&packed,vertices,colors,buffer.contents,buffer.length)) return nil;
    buffer.label=@"City static building vertices";
    SCNGeometrySource *pos=NativeSource(buffer,packed,packed.position,SCNGeometrySourceSemanticVertex);
    SCNGeometrySource *uv=NativeSource(buffer,packed,packed.uv,SCNGeometrySourceSemanticTexcoord);
    SCNGeometrySource *color=NativeSource(buffer,packed,packed.color,SCNGeometrySourceSemanticColor);
    if (!pos || !uv || !color) return nil;
    NSMutableArray *sources=[NSMutableArray arrayWithObject:pos];
    if (packed.normal.encoding!=LCVertexAbsent) {
        SCNGeometrySource *normal=NativeSource(buffer,packed,packed.normal,SCNGeometrySourceSemanticNormal);
        if (!normal) return nil;
        [sources addObject:normal];
    }
    [sources addObject:uv];[sources addObject:color];
    *layout=packed;
    return sources;
}

void LCSceneBindPackedBounds(SCNNode *node,const LCVertexLayout *layout) {
    if (!node.geometry || !layout || !layout->stride) return;
    // Store just the tiny descriptor. The source retains its one immutable
    // shared MTLBuffer; no raw LCMesh, expanded vertices or duplicate data.
    objc_setAssociatedObject(node.geometry,&packedLayoutKey,[NSData dataWithBytes:layout length:sizeof(*layout)],OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    simd_float3 low=layout->low,high=layout->high;
    if (layout->position.encoding==LCVertexUNorm16) {
        simd_float3 origin={(float)(layout->origin[0]/LC_CITY_VERTEX_GRID),(float)(layout->origin[1]/LC_CITY_VERTEX_GRID),(float)(layout->origin[2]/LC_CITY_VERTEX_GRID)};
        float metres=(float)LC_CITY_VERTEX_METRES;
        // Uniform scale preserves the normal transform, and every independently
        // generated mesh decodes onto the same fixed world grid. Only static
        // leaf nodes receive this transform (never a terrain/actor parent).
        node.simdPosition=origin;
        node.simdScale=(simd_float3){metres,metres,metres};
        float pad=(float)(.5/65535.0);
        low=(low-origin)/metres-pad;
        high=(high-origin)/metres+pad;
    }
    SCNVector3 a=SCNVector3FromFloat3(low),b=SCNVector3FromFloat3(high);
    [node.geometry setBoundingBoxMin:&a max:&b];
}

BOOL LCScenePackedVertexLayout(SCNGeometry *geometry,LCVertexLayout *layout) {
    NSData *value=objc_getAssociatedObject(geometry,&packedLayoutKey);
    if (!layout || value.length!=sizeof(*layout)) return NO;
    memcpy(layout,value.bytes,sizeof(*layout));return YES;
}

static BOOL ReadFloatRow(SCNGeometry *geometry,NSString *semantic,NSUInteger index,float *values,NSUInteger components) {
    SCNGeometrySource *s=[geometry geometrySourcesForSemantic:semantic].firstObject;
    if (!s || !s.floatComponents || s.bytesPerComponent!=4 || s.componentsPerVector<(NSInteger)components || index>=(NSUInteger)s.vectorCount || !s.dataStride) return NO;
    NSUInteger offset=s.dataOffset+index*s.dataStride,bytes=components*sizeof(float);NSData *data=s.data;
    if (offset>data.length || bytes>data.length-offset) return NO;
    memcpy(values,(const uint8_t *)data.bytes+offset,bytes);return YES;
}
BOOL LCSceneReadMeshVertex(SCNGeometry *geometry,NSUInteger index,float vertex[8],float rgba[4]) {
    if (!vertex || !rgba || !geometry) return NO;
    LCVertexLayout layout;
    if (LCScenePackedVertexLayout(geometry,&layout)) {
        SCNGeometrySource *source=[geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        NSData *buffer=source.data;
        if (!buffer || layout.count>SIZE_MAX/layout.stride || buffer.length<layout.count*layout.stride) return NO;
        return LCVertexDecode(&layout,buffer.bytes,index,vertex,rgba);
    }
    return ReadFloatRow(geometry,SCNGeometrySourceSemanticVertex,index,vertex,3) &&
        ReadFloatRow(geometry,SCNGeometrySourceSemanticNormal,index,vertex+3,3) &&
        ReadFloatRow(geometry,SCNGeometrySourceSemanticTexcoord,index,vertex+6,2) &&
        ReadFloatRow(geometry,SCNGeometrySourceSemanticColor,index,rgba,4);
}
