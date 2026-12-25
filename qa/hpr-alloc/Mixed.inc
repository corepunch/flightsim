// Exact CPU-readable hit position. GPU attributes share one compact allocation
// across both LODs; the one position backing has no unused legacy XYZ/normal/UV.
typedef struct {int8_t normal[3];uint8_t visibility;__fp16 uv[2];} Mixed8;
_Static_assert(sizeof(Mixed8)==8,"normal/visibility/half UV attribute ABI");
static NSArray*Mixed(NSArray<SCNGeometry*>*levels,id<MTLDevice>dev,BOOL cpuUV,NSHashTable*owned){
    NSUInteger total=0;for(SCNGeometry*g in levels)total+=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject.vectorCount;
    const NSUInteger ds=cpuUV?20:12,ms=cpuUV?4:8;
    NSMutableData*data=[NSMutableData dataWithLength:total*ds];
    id<MTLBuffer>buf=[dev newBufferWithLength:total*ms options:MTLResourceStorageModeShared];
    ReviewRequire(buf&&data,@"need genuine mixed source allocations");
    [owned addObject:buf];buf.label=@"HPR: shared immutable compact normal / ambient visibility / optional UV";
    NSMutableArray *out=[NSMutableArray new];NSUInteger off=0;
    for(SCNGeometry*g in levels){
        SCNGeometrySource *pos=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject,*normal=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject,*uv=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject,*ao=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
        for(SCNGeometrySource*x in @[pos,normal,uv,ao])ReviewRequire(x.floatComponents&&x.bytesPerComponent==4&&x.vectorCount==pos.vectorCount,@"source semantics");
        for(NSUInteger i=0;i<pos.vectorCount;i++){
           float n[3],u[2],color;uint8_t *dst=(uint8_t*)data.mutableBytes+(off+i)*ds;
           memcpy(dst,(const uint8_t*)pos.data.bytes+pos.dataOffset+i*pos.dataStride,12);
           memcpy(n,(const uint8_t*)normal.data.bytes+normal.dataOffset+i*normal.dataStride,12);
           memcpy(u,(const uint8_t*)uv.data.bytes+uv.dataOffset+i*uv.dataStride,8);
           memcpy(&color,(const uint8_t*)ao.data.bytes+ao.dataOffset+i*ao.dataStride,4);
           Mixed8 q={0};for(unsigned k=0;k<3;k++){
              ReviewRequire(isfinite(n[k])&&fabsf(n[k])<1.00001f,@"valid authored normal");q.normal[k]=(int8_t)lrintf(fmaxf(-1,fminf(1,n[k]))*127.f);
           }
           ReviewRequire(color>=0&&color<=1,@"real ambient visibility");q.visibility=(uint8_t)lrintf(color*255);
           for(unsigned k=0;k<2;k++){q.uv[k]=(__fp16)u[k];ReviewRequire(isfinite((float)q.uv[k]),@"finite unbounded tiled UV");}
           memcpy((uint8_t*)buf.contents+(off+i)*ms,&q,ms);if(cpuUV)memcpy(dst+12,u,8);
        }
        off+=pos.vectorCount;
    }
    // Build the immutable CPU owner once, after both LODs are filled. Avoid
    // SceneKit copying a partially-filled mutable range for every semantic.
    NSData *cpu=[data copy];data=nil;off=0;
    for(SCNGeometry*g in levels) {
        SCNGeometrySource *pos=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        NSUInteger c=pos.vectorCount;
        SCNGeometrySource*P=[SCNGeometrySource geometrySourceWithData:cpu semantic:SCNGeometrySourceSemanticVertex vectorCount:c floatComponents:YES componentsPerVector:3 bytesPerComponent:4 dataOffset:off*ds dataStride:ds];
        SCNGeometrySource*N=[SCNGeometrySource geometrySourceWithBuffer:buf vertexFormat:MTLVertexFormatChar3Normalized semantic:SCNGeometrySourceSemanticNormal vertexCount:c dataOffset:off*ms dataStride:ms];
        SCNGeometrySource*C=[SCNGeometrySource geometrySourceWithBuffer:buf vertexFormat:MTLVertexFormatUCharNormalized semantic:SCNGeometrySourceSemanticColor vertexCount:c dataOffset:off*ms+3 dataStride:ms];
        SCNGeometrySource*U=cpuUV?[SCNGeometrySource geometrySourceWithData:cpu semantic:SCNGeometrySourceSemanticTexcoord vectorCount:c floatComponents:YES componentsPerVector:2 bytesPerComponent:4 dataOffset:off*ds+12 dataStride:ds]:[SCNGeometrySource geometrySourceWithBuffer:buf vertexFormat:MTLVertexFormatHalf2 semantic:SCNGeometrySourceSemanticTexcoord vertexCount:c dataOffset:off*ms+4 dataStride:ms];
        SCNGeometry*n=[SCNGeometry geometryWithSources:@[P,N,U,C] elements:g.geometryElements];n.materials=g.materials;
        [out addObject:n];off+=c;
    }return out;
}
