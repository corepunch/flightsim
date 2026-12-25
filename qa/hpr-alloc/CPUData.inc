// Isolated capability probe: genuine NSData U16 position, normal SceneKit element,
// authored placement parent. No float position source or CPU collision surrogate.
typedef struct {simd_float3 low, high, origin;float ticks;BOOL normalized;} UFrame;
static NSMapTable<SCNGeometry*,NSData*>*Frames;
static BOOL CPUFrame(SCNGeometry*g,UFrame *out){NSData*v=[Frames objectForKey:g];if(!v)return NO;ReviewRequire(v.length==sizeof(*out),@"full SIMD frame storage");memcpy(out,v.bytes,sizeof(*out));return YES;}
static NSArray*U16Positions(NSArray *levels,BOOL normalized){
    simd_float3 lo={INFINITY,INFINITY,INFINITY},hi=-lo;
    for(SCNGeometry*g in levels){SCNGeometrySource*s=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        const uint8_t*p=s.data.bytes;ReviewRequire(p&&s.floatComponents&&s.bytesPerComponent==4,@"real input positions");
        for(NSUInteger i=0;i<s.vectorCount;i++){float u[3];memcpy(u,p+s.dataOffset+i*s.dataStride,12);simd_float3 v={u[0],u[1],u[2]};lo=simd_min(lo,v);hi=simd_max(hi,v);}
    }
    MeshPropFrame f={0};float l[3]={lo.x,lo.y,lo.z},h[3]={hi.x,hi.y,hi.z};ReviewRequire(MeshPropFrameForBounds(l,h,&f),@"inventory frame");
    simd_float3 origin={(f.center[0]-32768.f)/f.ticks,(f.center[1]-32768.f)/f.ticks,(f.center[2]-32768.f)/f.ticks};
    NSMutableArray *out=[NSMutableArray new];
    for(SCNGeometry*g in levels){
        SCNGeometrySource *pos=[g geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        NSMutableData*encoded=[NSMutableData dataWithLength:6*pos.vectorCount];uint16_t*dst=encoded.mutableBytes;
        simd_float3 mini={INFINITY,INFINITY,INFINITY},maxi=-mini;
        for(NSUInteger i=0;i<pos.vectorCount;i++){
           float u[3];memcpy(u,(const uint8_t*)pos.data.bytes+pos.dataOffset+i*pos.dataStride,12);
           simd_float3 v={u[0],u[1],u[2]};mini=simd_min(mini,v);maxi=simd_max(maxi,v);
           for(unsigned j=0;j<3;j++){int q=(int)lrintf(u[j]*f.ticks)-f.center[j]+32768;ReviewRequire(q>=0&&q<=65535,@"U16 fit");dst[3*i+j]=(uint16_t)q;}
        }
        SCNGeometrySource*s=[SCNGeometrySource geometrySourceWithData:encoded semantic:SCNGeometrySourceSemanticVertex vectorCount:pos.vectorCount floatComponents:NO componentsPerVector:3 bytesPerComponent:2 dataOffset:0 dataStride:6];
        ReviewRequire([s.data isEqual:encoded]&&!s.floatComponents&&s.bytesPerComponent==2,@"actual CPU-backed ushort descriptor");
        NSMutableArray*attrs=[NSMutableArray arrayWithObject:s];for(SCNGeometrySource*old in g.geometrySources)if(![old.semantic isEqual:SCNGeometrySourceSemanticVertex])[attrs addObject:old];
        SCNGeometry*n=[SCNGeometry geometryWithSources:attrs elements:g.geometryElements];n.materials=g.materials;
        BOOL nonfloat=NO;for(SCNGeometrySource *x in [n geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex]){ReviewRequire(!x.floatComponents&&x.bytesPerComponent==2,@"no silently expanded source exposure");nonfloat=YES;}ReviewRequire(nonfloat,@"needs real position");
        UFrame row={.low=mini,.high=maxi,.origin=origin,.ticks=(float)f.ticks,.normalized=normalized};
        [Frames setObject:[NSData dataWithBytes:&row length:sizeof(row)] forKey:n];
        float inv=normalized?1.f/65535.f:1.f;
        SCNVector3 a=SCNVector3FromFloat3((mini-origin)*f.ticks*inv),b=SCNVector3FromFloat3((maxi-origin)*f.ticks*inv);[n setBoundingBoxMin:&a max:&b];
        [out addObject:n];
    }return out;
}
static SCNNode*CPUNode(SCNGeometry*g,UFrame f){
    SCNNode*n=[SCNNode nodeWithGeometry:g];
    float scale=(f.normalized?65535.f:1.f)/f.ticks;
    n.simdScale=(simd_float3){scale,scale,scale};n.simdPosition=f.origin;
    return n;
}
