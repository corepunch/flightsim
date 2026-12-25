#import "Review.h"

static LCTerrainPlan *Terrain(NSString *path) {
    NSData *data=[NSData dataWithContentsOfFile:[path stringByAppendingPathComponent:@"terrain.plan"]];
    NSError *error=nil;
    LCTerrainPlan *p=[[LCTerrainPlan alloc] initWithData:data error:&error];
    ReviewRequire(p!=nil,[NSString stringWithFormat:@"Invalid terrain: %@",error]);
    return p;
}
static LCMeshGroup *Group(LCMesh *mesh, NSInteger slot) {
    for(LCMeshGroup *g in mesh.groups) if(g.slot==slot)return g;
    return nil;
}
static void SameGroup(LCMesh *before, LCMesh *after, LCMeshGroup *old) {
    LCMeshGroup *current=Group(after,old.slot);
    ReviewRequire(current && current.indexCount==old.indexCount,@"Existing detail triangles changed");
    MeshIndexSpan a=old.indexSpan;MeshIndexSpan b=current.indexSpan;
    const uint8_t *v=before.vertices.bytes,*w=after.vertices.bytes;
    const simd_float4 *c=before.colors.bytes,*d=after.colors.bytes;
    for(NSUInteger i=0;i<a.count;++i){
        ReviewRequire(!memcmp(v+MeshIndexAt(a,i)*LCMeshStride,w+MeshIndexAt(b,i)*LCMeshStride,LCMeshStride) &&
                      simd_equal(c[MeshIndexAt(a,i)],d[MeshIndexAt(b,i)]),@"A road fitting changed existing detail coordinates, UVs or exposure");
    }
}
static double Area(simd_float3 a,simd_float3 b,simd_float3 c){
    return fabs((double)(a.x-b.x)*(a.z-c.z)-(double)(a.z-b.z)*(a.x-c.x))*.5;
}
static void CheckHardware(LCTerrainPlan *plan,LCMesh *mesh, LCMeshGroup *group, NSUInteger *count,double *area) {
    MeshIndexSpan indices=group.indexSpan;
    const float *v=mesh.vertices.bytes;
    const simd_float4 *colors=mesh.colors.bytes;
    for(NSUInteger i=0;i<indices.count;i+=3){
        simd_float3 p[3];
        for(int j=0;j<3;j++){
            uint32_t n=MeshIndexAt(indices,i+j);const float *x=v+n*(LCMeshStride/sizeof(float));
            p[j]=(simd_float3){x[0],x[1],x[2]};
            ReviewRequire(x[4]>.85f && x[6]>=-.0001f && x[6]<=1.0001f && x[7]>=-.0001f && x[7]<=1.0001f,
                          @"Invalid road hardware surface normal or unbounded photo UV");
            float y=[plan bed:LCXZ(p[j])];
            ReviewRequire(fabsf(p[j].y-y-.014f)<.004f,@"Road fitting floats or intersects the actual graded road");
            simd_float4 ao=colors[n];
            ReviewRequire(ao.x>=0 && ao.x<=1 && ao.x==ao.y && ao.x==ao.z,@"Unexpected road hardware ambient visibility");
        }
        *area+=Area(p[0],p[1],p[2]);(*count)++;
    }
}
// VTP4 includes each crossing stamp in every intersecting tile. Derive
// the expected full rectangle area from unique packed records, independently
// of the renderer's clipping path. No external scratch placement file needed.
static NSDictionary *PackedHardware(NSString *path, LCSurveyGrid grid, NSUInteger *count) {
    NSData *data=[NSData dataWithContentsOfFile:[path stringByAppendingPathComponent:@"terrain.plan"]];
    LCCityReader reader=LCCityRead(data);
    ReviewRequire(LCCityWord(&reader)==0x34505456,@"Road hardware requires a VTP4 terrain packet");
    LCCityWord(&reader);LCCityWord(&reader);
    NSUInteger relief=LCCityWord(&reader),n=grid.columns*grid.rows;
    NSMutableArray *sizes=[NSMutableArray arrayWithCapacity:n];
    for(NSUInteger i=0;i<n;++i)[sizes addObject:@(LCCityWord(&reader))];
    LCCityTake(&reader,relief);
    NSMutableSet<NSData*> *records=[NSMutableSet set];
    for(NSNumber *size in sizes){ @autoreleasepool {
        const void *packet=LCCityTake(&reader,size.unsignedLongValue);
        ReviewRequire(packet!=NULL,@"Truncated terrain packet");
        NSData *z=[NSData dataWithBytes:packet length:size.unsignedLongValue];
        NSData *tile=[z decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
        ReviewRequire(tile!=nil,@"Invalid terrain packet compression");
        LCCityReader r=LCCityRead(tile);
        NSUInteger step=LCCityByte(&r),rings=LCCityShort(&r),axes=LCCityShort(&r),marks=LCCityShort(&r);
        LCCityShort(&r);LCCityShort(&r);NSUInteger slopes=LCCityShort(&r);
        ReviewRequire(step && 100%step==0,@"Invalid terrain cell size");
        LCCityTake(&r,slopes*20+(100/step)*(100/step));
        for(NSUInteger i=0;i<rings;++i){LCCityByte(&r);NSUInteger vertices=LCCityShort(&r);LCCityTake(&r,vertices*4);}
        LCCityTake(&r,axes*33);
        for(NSUInteger i=0;i<marks;++i){
            const uint8_t *raw=LCCityTake(&r,25);ReviewRequire(raw!=NULL,@"Truncated road stamp");
            if(LCRoadStampIsHardware(raw[0]))[records addObject:[NSData dataWithBytes:raw length:25]];
        }
        ReviewRequire(!r.failed,@"Invalid road hardware packet");
    }}
    ReviewRequire(!reader.failed && reader.offset==reader.length,@"Invalid terrain packet lengths");
    NSMutableDictionary *expected=[NSMutableDictionary dictionary];
    for(NSData *record in records){
        LCRoadStamp stamp;ReviewRequire(LCRoadStampDecode(record,&stamp),@"Invalid packed road hardware");
        double length=1.0/simd_length(stamp.v),width=1.0/simd_length(stamp.u);
        ReviewRequire(width>.38 && width<.8 && length>.59 && length<.8,@"Implausible street fitting dimensions");
        NSNumber *slot=@(stamp.slot);expected[slot]=@([expected[slot] doubleValue]+width*length);
    }
    *count=records.count;
    return expected;
}
static void CheckSlots(void) {
    uint8_t bytes[25]={0};float axes[]={0,0,1.25f,0,0,1.25f};memcpy(bytes+1,axes,sizeof(axes));
    const uint8_t valid[]={46,47,LCMeshManholeA,LCMeshManholeB,LCMeshStormDrain};LCRoadStamp stamp;
    for(int i=0;i<sizeof(valid);++i){bytes[0]=valid[i];ReviewRequire(LCRoadStampDecode([NSData dataWithBytes:bytes length:sizeof(bytes)],&stamp),@"Reserved road detail slot not readable");}
    bytes[0]=LCMeshStreetArt;
    ReviewRequire(!LCRoadStampDecode([NSData dataWithBytes:bytes length:sizeof(bytes)],&stamp),@"Façade graffiti should not be a road stamp");
}
int main(int argc,const char *argv[]){ @autoreleasepool {
    CheckSlots();
    if(argc!=2 && argc!=3)return 2;
    NSString *path=@(argv[1]);
    LCTerrainPlan *before=argc==3?Terrain(@(argv[2])):nil,*after=Terrain(path);
    ReviewRequire(!before || (simd_equal(before.low,after.low) && simd_equal(before.high,after.high)),@"Terrain extent changed");
    NSMutableDictionary *counts=[NSMutableDictionary dictionary],*areas=[NSMutableDictionary dictionary];
    NSUInteger base=0,maxDetail=0; CFTimeInterval start=CACurrentMediaTime();
    for(NSInteger k=0;k<after.grid.columns*after.grid.rows;++k) @autoreleasepool {
        NSError *error=nil;
        if(before){
            LCMesh *a=[before mesh:k detail:NO error:&error],*b=[after mesh:k detail:NO error:&error];
            ReviewRequire(a && b && [a.vertices isEqualToData:b.vertices] && [a.colors isEqualToData:b.colors] && a.groups.count==b.groups.count,@"Surface mesh changed");
            for(LCMeshGroup *g in a.groups){
                LCMeshGroup *h=Group(b,g.slot);ReviewRequire(h && g.maximumIndex==h.maximumIndex && [g.indexData isEqualToData:h.indexData],@"Road or sidewalk topology changed");
                base+=g.indexCount/3;
            }
        }
        LCMesh *a=before?[before mesh:k detail:YES error:&error]:nil,*b=[after mesh:k detail:YES error:&error];
        ReviewRequire(!error,@"Could not stream terrain detail");
        for(LCMeshGroup *old in a.groups)SameGroup(a,b,old);
        NSUInteger cellDetail=0;
        for(LCMeshGroup *g in b.groups){
            if(!LCRoadStampIsHardware(g.slot)){ReviewRequire(!before || Group(a,g.slot)!=nil,@"Unexpected nonhardware material");continue;}
            NSUInteger n=0;double area=0;CheckHardware(after,b,g,&n,&area);cellDetail+=n;
            counts[@(g.slot)]=@([counts[@(g.slot)] unsignedLongValue]+n);
            areas[@(g.slot)]=@([areas[@(g.slot)] doubleValue]+area);
        }
        maxDetail=MAX(maxDetail,cellDetail);
    }
    NSUInteger placements=0;
    NSDictionary *expected=PackedHardware(path,after.grid,&placements);
    NSUInteger total=0;
    for(NSNumber *slot in expected){
        double want=[expected[slot] doubleValue],got=[areas[slot] doubleValue];
        NSUInteger n=[counts[slot] unsignedLongValue]; total+=n;
        ReviewRequire(want>0 && fabs(got-want)/want<.001,@"Fitting footprint not completely and uniquely streamed");
        printf("slot %ld: %lu triangles %.3f/%.3f square metres\n",(long)slot.integerValue,(unsigned long)n,got,want);
    }
    ReviewRequire(counts.count==3 && expected.count==3 && total<placements*12,@"Road hardware missing or exceeds near-detail budget");
    LCCityMap *city=(LCCityMap*)ReviewWorld([NSURL fileURLWithPath:path isDirectory:YES]).city;
    NSArray *palette=ReviewPalette(city);
    for(NSNumber *slot in expected){
        SCNMaterial *m=palette[slot.integerValue];
        NSString *name=slot.integerValue==LCMeshManholeA?@"manhole-a":slot.integerValue==LCMeshManholeB?@"manhole-b":@"storm-drain";
        NSString *clip=m.shaderModifiers[SCNShaderModifierEntryPointFragment];
        ReviewRequire([m.name isEqual:[@"StreetBlock:" stringByAppendingString:name]] && m.diffuse.contents &&
                      m.writesToDepthBuffer && m.readsFromDepthBuffer && [clip containsString:@"#pragma opaque"] &&
                      [clip containsString:@"discard_fragment()"] && [m.lightingModelName isEqual:SCNLightingModelLambert],
                      @"Photographic fitting missing or not depth-tested opaque metal");
        CGImageRef photo=(__bridge CGImageRef)m.diffuse.contents;
        ReviewRequire(CGImageGetWidth(photo)==(slot.integerValue==LCMeshStormDrain?64:128) && CGImageGetHeight(photo)==128,
                      @"Hardware photo dimensions changed");
    }
    printf("PASS road hardware: %lu placements, %lu detail triangles (max %lu per cell), %lu unchanged base triangles; %.2fs; full graded contact and unique seam coverage.\n",
           (unsigned long)placements,(unsigned long)total,(unsigned long)maxDetail,(unsigned long)base,CACurrentMediaTime()-start);
} return 0;}
