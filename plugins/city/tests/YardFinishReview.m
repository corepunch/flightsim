#import "Review.h"

static LCTerrainPlan *Terrain(NSString *path) {
    NSData *data=[NSData dataWithContentsOfFile:[path stringByAppendingPathComponent:@"terrain.plan"]];
    NSError *error=nil;
    LCTerrainPlan *p=[[LCTerrainPlan alloc]initWithData:data error:&error];
    ReviewRequire(p!=nil,[NSString stringWithFormat:@"Invalid terrain: %@",error]);return p;
}

static double Area(simd_float3 a,simd_float3 b,simd_float3 c) {
    return fabs((double)(a.x-b.x)*(a.z-c.z)-(double)(a.z-b.z)*(a.x-c.x))*.5;
}

// Distinct packed records can cross tile boundaries. Verify the total
// clipped native mesh area against each unique full rectangular footprint.
static NSDictionary *PackedYardMarks(NSString *path,LCSurveyGrid grid,NSMutableIndexSet *tiles,NSUInteger *count) {
    NSData *data=[NSData dataWithContentsOfFile:[path stringByAppendingPathComponent:@"terrain.plan"]];
    LCCityReader reader=LCCityRead(data);
    ReviewRequire(LCCityWord(&reader)==0x34505456,@"Yard marks require VTP4");
    LCCityWord(&reader);LCCityWord(&reader);
    NSUInteger relief=LCCityWord(&reader),n=grid.columns*grid.rows;
    NSMutableArray *sizes=[NSMutableArray arrayWithCapacity:n];
    for(NSUInteger i=0;i<n;++i)[sizes addObject:@(LCCityWord(&reader))];
    LCCityTake(&reader,relief);
    NSMutableSet<NSData *> *records=[NSMutableSet set];
    for(NSUInteger index=0;index<n;++index) @autoreleasepool {
        NSUInteger size=[sizes[index] unsignedIntegerValue];
        const void *packet=LCCityTake(&reader,size);
        ReviewRequire(packet!=NULL,@"Truncated terrain packet");
        NSData *z=[NSData dataWithBytes:packet length:size];
        NSData *tile=[z decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:NULL];
        ReviewRequire(tile!=nil,@"Invalid terrain packet compression");
        LCCityReader r=LCCityRead(tile);
        NSUInteger step=LCCityByte(&r),rings=LCCityShort(&r),axes=LCCityShort(&r),marks=LCCityShort(&r);
        LCCityShort(&r);LCCityShort(&r);NSUInteger slopes=LCCityShort(&r);
        ReviewRequire(step&&100%step==0,@"Invalid terrain cell size");
        LCCityTake(&r,slopes*20+(100/step)*(100/step));
        for(NSUInteger i=0;i<rings;++i){LCCityByte(&r);NSUInteger vertices=LCCityShort(&r);LCCityTake(&r,vertices*4);}
        LCCityTake(&r,axes*33);
        for(NSUInteger i=0;i<marks;++i) {
            const uint8_t *raw=LCCityTake(&r,25);ReviewRequire(raw!=NULL,@"Truncated yard stamp");
            if(LCRoadStampIsYard(raw[0])) {
                [tiles addIndex:index];[records addObject:[NSData dataWithBytes:raw length:25]];
            }
        }
        ReviewRequire(!r.failed,@"Invalid yard detail packet");
    }
    ReviewRequire(!reader.failed&&reader.offset==reader.length,@"Invalid terrain packet lengths");
    NSMutableDictionary *expected=[NSMutableDictionary dictionary];
    for(NSData *record in records) {
        LCRoadStamp stamp;ReviewRequire(LCRoadStampDecode(record,&stamp),@"Invalid packed yard detail");
        double w=1.0/simd_length(stamp.u),h=1.0/simd_length(stamp.v);
        ReviewRequire(w>.1&&w<2.1&&h>.3&&h<4.2,@"Implausible fitted yard detail dimensions");
        NSNumber *slot=@(stamp.slot);expected[slot]=@([expected[slot] doubleValue]+w*h);
    }
    *count=records.count;return expected;
}

static void CheckDetail(LCTerrainPlan *plan,LCMesh *mesh,LCMeshGroup *group,NSUInteger *count,double *area) {
    const uint32_t *indices=group.indices.bytes;const float *v=mesh.vertices.bytes;
    const simd_float4 *colors=mesh.colors.bytes;
    float lift=group.slot==LCMeshYardRepair?.007f:group.slot==LCMeshYardDust?.009f:.011f;
    for(NSUInteger i=0;i<group.indices.length/sizeof(*indices);i+=3) {
        simd_float3 p[3];
        for(int j=0;j<3;++j) {
            uint32_t n=indices[i+j];const float *x=v+n*(LCMeshStride/sizeof(float));
            p[j]=(simd_float3){x[0],x[1],x[2]};
            ReviewRequire(x[4]>.85f&&x[6]>=-.0001f&&x[6]<=1.0001f&&x[7]>=-.0001f&&x[7]<=1.0001f,@"Yard detail normal or photo UV out of bounds");
            float y=[plan bed:LCXZ(p[j])];
            ReviewRequire(fabsf(p[j].y-y-lift)<.004f,@"Yard paint/repair floats or intersects actual ground");
            simd_float4 ao=colors[n];
            ReviewRequire(ao.x>=0&&ao.x<=1&&ao.w==1,@"Yard ambient visibility invalid");
            if(group.slot==LCMeshYardRepair)ReviewRequire(ao.y>0&&ao.z>0,@"Yard repair lost physical dimensions");
            else ReviewRequire(ao.x==ao.y&&ao.x==ao.z,@"Yard photo AO not scalar");
        }
        *area+=Area(p[0],p[1],p[2]);(*count)++;
    }
}

static NSUInteger CheckSupport(LCTerrainPlan *before,LCTerrainPlan *after) {
    NSData *raw=[NSData dataWithContentsOfFile:@"games/harbor-district/maps/Smena.json"];
    NSDictionary *plan=raw?[NSJSONSerialization JSONObjectWithData:raw options:0 error:NULL]:nil;
    NSArray *yards=plan[@"industrialYards"];ReviewRequire(yards.count>0,@"Missing authored industrial parcels");
    NSUInteger tested=0;
    for(NSDictionary *yard in yards) {
        NSArray *corners=yard[@"points"],*access=yard[@"access"];
        simd_float2 a,b,d,entry,inside;
        ReviewRequire(corners.count==4&&access.count==2&&LCJSONPoint(corners[0],&a)&&LCJSONPoint(corners[1],&b)&&
                      LCJSONPoint(corners[3],&d)&&LCJSONPoint(access[0],&entry)&&LCJSONPoint(access[1],&inside),@"Invalid authored yard");
        simd_float2 u=simd_normalize(b-a),v=simd_normalize(d-a);float width=simd_length(b-a),depth=simd_length(d-a);
        for(float x=.35f;x<width;x+=.85f)for(float z=.35f;z<depth;z+=.85f) {
            simd_float2 p=a+u*x+v*z;float old=[before bed:p],now=[after bed:p];
            NSNumber *oldSupport=[before playableGroundAt:p],*newSupport=[after playableGroundAt:p];
            ReviewRequire(fabsf(old-now)<.0005f&&oldSupport&&newSupport&&fabsf(oldSupport.floatValue-newSupport.floatValue)<.0005f,
                          @"Visual hardstand changed actual collision support");tested++;
        }
        simd_float2 travel=simd_normalize(inside-entry),across={-travel.y,travel.x};
        for(float z=.1f;z<simd_length(inside-entry);z+=.25f)for(float x=-2.9f;x<=2.9f;x+=.65f) {
            simd_float2 p=entry+travel*z+across*x;
            NSNumber *old=[before playableGroundAt:p],*now=[after playableGroundAt:p];
            ReviewRequire((old==nil)==(now==nil)&&(!old||fabsf(old.floatValue-now.floatValue)<.0005f)&&
                          fabsf([before bed:p]-[after bed:p])<.0005f,@"Driveway crossing support changed");tested++;
        }
    }
    return tested;
}

int main(int argc,const char *argv[]) {@autoreleasepool {
    if(argc!=2&&argc!=3)return 2;
    NSString *path=@(argv[1]);LCTerrainPlan *after=Terrain(path),*before=argc==3?Terrain(@(argv[2])):nil;
    NSMutableIndexSet *tiles=[NSMutableIndexSet indexSet];NSUInteger placements=0;
    NSDictionary *expected=PackedYardMarks(path,after.grid,tiles,&placements);
    ReviewRequire(expected.count==4&&placements>0,@"Missing actual yard photograph details");
    if(before){ReviewRequire(simd_equal(before.low,after.low)&&simd_equal(before.high,after.high),@"Terrain extent changed");}
    __block NSUInteger total=0,maxDetail=0;
    NSMutableDictionary *areas=[NSMutableDictionary dictionary];
    [tiles enumerateIndexesUsingBlock:^(NSUInteger index,BOOL *stop){ @autoreleasepool {
        NSError *error=nil;LCMesh *mesh=[after mesh:index detail:YES error:&error];ReviewRequire(mesh&&!error,@"Could not build actual yard detail mesh");
        NSUInteger details=0;
        for(LCMeshGroup *g in mesh.groups)if(LCRoadStampIsYard(g.slot)){
            NSUInteger n=0;double area=0;CheckDetail(after,mesh,g,&n,&area);
            details+=n;areas[@(g.slot)]=@([areas[@(g.slot)] doubleValue]+area);
        }
        total+=details;maxDetail=MAX(maxDetail,details);
    }}];
    for(NSNumber *slot in expected) {
        double got=[areas[slot] doubleValue],want=[expected[slot] doubleValue];
        ReviewRequire(want>0&&fabs(got-want)/want<.005,@"Yard photo footprint not completely and uniquely streamed");
        printf("Yard detail slot %ld: %.3f/%.3f square metres.\n",(long)slot.integerValue,got,want);
    }
    LCCityMap *city=(LCCityMap *)ReviewWorld([NSURL fileURLWithPath:path isDirectory:YES]).city;
    NSArray *palette=ReviewPalette(city);
    for(NSNumber *slot in expected) {
        SCNMaterial *m=palette[slot.integerValue];CGImageRef image=(__bridge CGImageRef)m.diffuse.contents;
        ReviewRequire(image&&!m.writesToDepthBuffer&&m.readsFromDepthBuffer&&
                      CGImageGetWidth(image)==192&&CGImageGetHeight(image)==192,@"Yard stamp did not reuse transparent CC0-derived street photograph");
    }
    NSUInteger support=before?CheckSupport(before,after):0;
    printf("PASS yard finishes: %lu real photo placements, %lu detail triangles, max %lu per tile, %lu unchanged native support samples.\n",
           (unsigned long)placements,(unsigned long)total,(unsigned long)maxDetail,(unsigned long)support);
}return 0;}
