#import "packed/SceneStatic.h"
#import <objc/runtime.h>
#include <string.h>
static char MeshPropStreamKey,MeshPropUVKey;

@implementation MeshStaticPropStream
- (instancetype)initWithBuffer:(id<MTLBuffer>)buffer offset:(NSUInteger)offset vertices:(const void *)src count:(NSUInteger)n
                    visibility:(const uint8_t *)ao frame:(MeshPropFrame)frame {
    if(!buffer||!src||!ao||!n||n>65536||!frame.ticks||frame.ticks>1048576)return nil;
    if(offset%sizeof(MeshPropVertex)||offset>buffer.length||n>(buffer.length-offset)/sizeof(MeshPropVertex))return nil;
    if(!(self=[super init]))return nil;
    _buffer=buffer;_byteOffset=offset;_byteLength=n*sizeof(MeshPropVertex);
    _count=n;_positionTicks=frame.ticks;_centerTicks=(simd_float3){frame.center[0],frame.center[1],frame.center[2]};
    _authoredLow=(simd_float3){INFINITY,INFINITY,INFINITY};_authoredHigh=-_authoredLow;
    MeshPropVertex *dst=(MeshPropVertex *)((uint8_t*)_buffer.contents+_byteOffset);
    for(NSUInteger i=0;i<n;++i){
        float v[8];memcpy(v,(const uint8_t*)src+i*32,32);
        if(!MeshPropEncode(v,ao[i],frame,dst+i))return nil;
        simd_float3 p=[self point:i];_authoredLow=simd_min(_authoredLow,p);_authoredHigh=simd_max(_authoredHigh,p);
    }
    return self;
}
- (NSArray<SCNGeometrySource *> *)sources{
    const MTLVertexFormat fmts[]={MTLVertexFormatShort3,MTLVertexFormatChar3Normalized,MTLVertexFormatShort2,MTLVertexFormatUCharNormalized};
    const NSUInteger off[]={offsetof(MeshPropVertex,position),offsetof(MeshPropVertex,normal),offsetof(MeshPropVertex,uv),offsetof(MeshPropVertex,ambientVisibility)};
    NSArray *meaning=@[SCNGeometrySourceSemanticVertex,SCNGeometrySourceSemanticNormal,SCNGeometrySourceSemanticTexcoord,SCNGeometrySourceSemanticColor];
    NSMutableArray *out=[NSMutableArray arrayWithCapacity:4];
    for(int k=0;k<4;k++){
        SCNGeometrySource *s=[SCNGeometrySource geometrySourceWithBuffer:_buffer vertexFormat:fmts[k] semantic:meaning[k]
                                      vertexCount:_count dataOffset:_byteOffset+off[k] dataStride:sizeof(MeshPropVertex)];
        if(!s)return nil;
        [out addObject:s];
    }
    return out;
}
- (const MeshPropVertex *)record:(NSUInteger)i{
    if(i>=_count)[NSException raise:NSRangeException format:@"vertex %lu beyond %lu",(unsigned long)i,(unsigned long)_count];
    return (const MeshPropVertex*)((const uint8_t*)_buffer.contents+_byteOffset)+i;
}
- (simd_float3)point:(NSUInteger)i{const int16_t *p=[self record:i]->position;return (_centerTicks+(simd_float3){p[0],p[1],p[2]})/_positionTicks;}
- (simd_float3)normal:(NSUInteger)i{const int8_t *p=[self record:i]->normal;return (simd_float3){p[0],p[1],p[2]}/127.f;}
- (simd_float2)uv:(NSUInteger)i{const int16_t *p=[self record:i]->uv;return (simd_float2){p[0],p[1]}/(float)MeshPropUVTicks;}
- (float)visibility:(NSUInteger)i{return [self record:i]->ambientVisibility/255.f;}
@end

void MeshStaticPropBind(SCNGeometry *g,MeshStaticPropStream *s){objc_setAssociatedObject(g,&MeshPropStreamKey,s,OBJC_ASSOCIATION_RETAIN_NONATOMIC);}
MeshStaticPropStream *MeshStaticPropData(SCNGeometry *g){return objc_getAssociatedObject(g,&MeshPropStreamKey);}
SCNGeometry *MeshStaticPropCopy(SCNGeometry *g){SCNGeometry *copy=[g copy];MeshStaticPropBind(copy,MeshStaticPropData(g));return copy;}
SCNNode *MeshStaticPropNode(SCNGeometry *g){
    SCNNode *n=[SCNNode nodeWithGeometry:g];MeshStaticPropStream *v=MeshStaticPropData(g);
    if(v){
        float t=v.positionTicks;simd_float3 center=v.centerTicks;
        SCNMatrix4 pivot=SCNMatrix4MakeScale(t,t,t);
        pivot.m41=-center.x;pivot.m42=-center.y;pivot.m43=-center.z;n.pivot=pivot;
    }
    return n;
}
BOOL MeshStaticPropBounds(SCNGeometry *g,SCNVector3 *low,SCNVector3 *high){
    MeshStaticPropStream *v=MeshStaticPropData(g);
    if(!v)return [g getBoundingBoxMin:low max:high];
    if(low)*low=SCNVector3FromFloat3(v.authoredLow);if(high)*high=SCNVector3FromFloat3(v.authoredHigh);
    return YES;
}
void MeshStaticPropApplyUV(SCNMaterialProperty *map){
    @synchronized(map){
        if(objc_getAssociatedObject(map,&MeshPropUVKey))return;
        // Apply only to the actual authored texture property. Keep its physical
        // repeat/clamp, filtering and transform; do not create inactive
        // material properties or generate a new shader variant.
        SCNMatrix4 s=SCNMatrix4MakeScale(1.f/MeshPropUVTicks,1.f/MeshPropUVTicks,1);
        map.contentsTransform=SCNMatrix4Mult(s,map.contentsTransform);
        objc_setAssociatedObject(map,&MeshPropUVKey,@YES,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
}
