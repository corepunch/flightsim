// Diagnostic only. Authoritative requests come from the original HPR5 file,
// not from the candidate's quantized points or its generated axis bounds.
static uint32_t PickWord(NSData*d,NSUInteger*off){ReviewRequire(*off+4<=d.length,@"pick source truncated");uint32_t v;memcpy(&v,(const uint8_t*)d.bytes+*off,4);*off+=4;return v;}
static simd_float3 PickPoint(const uint8_t*p,uint16_t i){float f[3];memcpy(f,p+32u*i,12);return(simd_float3){f[0],f[1],f[2]};}
static NSArray*NativePropHits(NSURL*file,NSArray<SCNGeometry*>*gs,NSArray<SCNNode*>*mountedParents){
 NSData*data=[NSData dataWithContentsOfURL:file];ReviewRequire(data.length>4&&!memcmp(data.bytes,"HPR5",4),@"actual original prop input");
 NSUInteger off=4;NSMutableArray*out=[NSMutableArray new];
 for(SCNGeometry*g in gs)@autoreleasepool{
   uint32_t nv=PickWord(data,&off),ng=PickWord(data,&off);ReviewRequire(nv&&ng&&ng==(uint32_t)g.geometryElementCount,@"source topology");
   NSMutableArray<NSNumber*>*counts=[NSMutableArray new];NSUInteger total=0;
   for(uint32_t j=0;j<ng;j++){PickWord(data,&off);uint32_t n=PickWord(data,&off);[counts addObject:@(n)];total+=n;}
   NSUInteger ix=off+(NSUInteger)nv*32;ReviewRequire(ix+2*total+nv<=data.length,@"source/triangle extents");
   const uint8_t*vs=(const uint8_t*)data.bytes+off;
   SCNNode*root=mountedParents[[gs indexOfObjectIdenticalTo:g]],*n=root.childNodes.firstObject;
   ReviewRequire(root.parentNode&&n&&n.geometry==g,@"expected camera-rendered real child");
   // Apple specifies endpoints in the receiving node's local space, with
   // returned worldCoordinates in scene space. Root is the genuine mounted
   // parent of the prop, not a second detached duplicate at an arbitrary offset.
   NSDictionary*opts=@{SCNHitTestOptionBackFaceCulling:@NO,SCNHitTestOptionSearchMode:@(SCNHitTestSearchModeAll),SCNHitTestOptionBoundingBoxOnly:@NO};
   for(unsigned group=0;group<ng;group++){
     uint32_t ct=counts[group].unsignedIntValue;float area=0;simd_float3 norm={0,1,0},cent={0,0,0};
     for(uint32_t j=0;j<ct;j+=3){uint16_t ids[3];memcpy(ids,(const uint8_t*)data.bytes+ix+j*2,6);simd_float3 a=PickPoint(vs,ids[0]),b=PickPoint(vs,ids[1]),c=PickPoint(vs,ids[2]),cross=simd_cross(b-a,c-a);float ar=simd_length(cross);if(ar>area){area=ar;cent=(a+b+c)/3.f;norm=cross/ar;}}
     ReviewRequire(area>0,@"no real triangle in material");ix+=ct*2;simd_float3 target=cent;
     SCNVector3 from=SCNVector3FromFloat3(target+norm*.60f),to=SCNVector3FromFloat3(target-norm*.60f);
     NSArray<SCNHitTestResult*>*hits=[root hitTestWithSegmentFromPoint:from toPoint:to options:opts];SCNHitTestResult*best=nil;float distance=INFINITY;
     for(SCNHitTestResult*h in hits)if(h.node==n&&h.geometryIndex==group){float dd=simd_distance(SCNVector3ToFloat3([root convertPosition:h.worldCoordinates fromNode:nil]),target);if(dd<distance){distance=dd;best=h;}}
     if(best){simd_float3 point=SCNVector3ToFloat3([root convertPosition:best.worldCoordinates fromNode:nil]);CGPoint uv=[best textureCoordinatesWithMappingChannel:0];SCNVector3 norm=best.localNormal;
        ReviewRequire(isfinite(uv.x)&&isfinite(uv.y)&&isfinite(norm.x)&&isfinite(norm.y)&&isfinite(norm.z),@"finite real hit normal and UV");
        [out addObject:@[@(group),@(best.faceIndex),@(point.x),@(point.y),@(point.z),@(distance),@(norm.x),@(norm.y),@(norm.z),@(uv.x),@(uv.y)]];}
     else [out addObject:NSNull.null];
   }off=(ix+nv+3)&~(NSUInteger)3;
 }
 ReviewRequire(off==data.length,@"unexpected extra HPR bytes");return out;
}
