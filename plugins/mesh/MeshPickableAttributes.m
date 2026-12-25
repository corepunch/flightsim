#import "MeshPickableAttributes.h"
#import <objc/runtime.h>
static char MeshAttributeOwnerKey;
id<MTLBuffer> MeshAttributeBuffer(SCNGeometrySource *source){
    return objc_getAssociatedObject(source,&MeshAttributeOwnerKey);
}
const void *MeshAttributeBytes(SCNGeometrySource *source,NSUInteger *length){
    id<MTLBuffer> bytes=MeshAttributeBuffer(source);
    if(bytes){if(length)*length=bytes.length;return bytes.contents;}
    NSData *cpu=source.data;if(length)*length=cpu.length;return cpu.bytes;
}
NSArray<SCNGeometrySource *> *MeshPickableSources(NSData *surface,id<MTLBuffer> shading,NSUInteger first,NSUInteger count){
    if(!count||!shading||shading.storageMode!=MTLStorageModeShared ||
       first>surface.length/sizeof(MeshPickableVertex)||count>surface.length/sizeof(MeshPickableVertex)-first ||
       first>shading.length/sizeof(MeshShadingVertex)||count>shading.length/sizeof(MeshShadingVertex)-first)return nil;
    NSUInteger cpu=first*sizeof(MeshPickableVertex),gpu=first*sizeof(MeshShadingVertex);
    SCNGeometrySource*P=[SCNGeometrySource geometrySourceWithData:surface semantic:SCNGeometrySourceSemanticVertex vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:cpu dataStride:sizeof(MeshPickableVertex)];
    SCNGeometrySource*N=[SCNGeometrySource geometrySourceWithBuffer:shading vertexFormat:MTLVertexFormatChar3Normalized semantic:SCNGeometrySourceSemanticNormal vertexCount:count dataOffset:gpu dataStride:sizeof(MeshShadingVertex)];
    SCNGeometrySource*U=[SCNGeometrySource geometrySourceWithData:surface semantic:SCNGeometrySourceSemanticTexcoord vectorCount:count floatComponents:YES componentsPerVector:2 bytesPerComponent:4 dataOffset:cpu+offsetof(MeshPickableVertex,uv) dataStride:sizeof(MeshPickableVertex)];
    SCNGeometrySource*C=[SCNGeometrySource geometrySourceWithBuffer:shading vertexFormat:MTLVertexFormatUCharNormalized semantic:SCNGeometrySourceSemanticColor vertexCount:count dataOffset:gpu+offsetof(MeshShadingVertex,ambientVisibility) dataStride:sizeof(MeshShadingVertex)];
    if(!P||!N||!U||!C)return nil;
    objc_setAssociatedObject(N,&MeshAttributeOwnerKey,shading,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(C,&MeshAttributeOwnerKey,shading,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return @[P,N,U,C];
}
