#import "MeshPickableAttributes.h"
#import <objc/runtime.h>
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
