#import "Route.h"
#import "../../src/City.h"

static void Check(BOOL valid,NSString *reason) {
    if (!valid) [NSException raise:@"CityPlan" format:@"%@",reason];
}

uint8_t RCPlanLevel(uint8_t previous,float distance) {
    return LCBuildingDetailLevel(previous,distance);
}

// Each LCMesh owns its vertices once. Decals share the shell and only opt
// their own index range out of the depth pass. Never duplicate the shell.
static void Upload(LCMesh *mesh,NSData *palette,BOOL shell,simd_float3 low,simd_float3 high,
                   void *(^allocate)(NSUInteger)) {
    if (!mesh) return;
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    Check(count && count<=UINT32_MAX && mesh.vertices.length==count*LCMeshStride &&
          mesh.colors.length==count*16 && mesh.groups.count<=UINT16_MAX,@"Invalid generated attributes");
    const uint8_t *base=mesh.vertices.bytes;
    RCPackChannel position={base,LCMeshStride,4,3,YES},normal={base+12,LCMeshStride,4,3,YES},
                  uv={base+24,LCMeshStride,4,2,YES},color={mesh.colors.bytes,16,4,4,YES};
    RCPMeshHeader h=RCVertexLayout(position,normal,uv,color,(uint32_t)count,low,high);
    h.partCount=(uint16_t)mesh.groups.count;
    uint16_t width=count<=UINT16_MAX+1u ? 2 : 4;
    NSUInteger indexCount=0;
    for (LCMeshGroup *g in mesh.groups) {
        Check(g.indices.length%12==0,@"Invalid triangle stream");
        indexCount+=g.indices.length/4;
    }
    Check(indexCount>0 && indexCount<=UINT32_MAX/width,@"Invalid generated index count");
    h.indexBytes=(uint32_t)(width*indexCount);
    NSUInteger vertexStart=sizeof(h)+h.partCount*sizeof(RCPPart);
    RCVertexPalette table=RCIndexColors(&h,color);
    NSUInteger colorStart=(vertexStart+count*h.stride+3)&~(NSUInteger)3;
    NSUInteger indexStart=colorStart+table.bytes;
    uint8_t *out;
    @try {
        out=allocate(indexStart+h.indexBytes);
        memcpy(out,&h,sizeof(h));
        RCWriteVertices(out+vertexStart,&h,position,normal,uv,color,table.codes);
        if (table.bytes) memcpy(out+colorStart,table.colors,table.bytes);
    } @finally {
        free(table.codes);
    }
    RCPPart *parts=(RCPPart *)(out+sizeof(h));
    uint32_t cursor=0;
    for (LCMeshGroup *g in mesh.groups) {
        Check((NSUInteger)g.slot<palette.length/4,@"Generated slot exceeds palette");
        uint32_t material=((const uint32_t *)palette.bytes)[g.slot];
        Check(material!=UINT32_MAX,@"Missing generated material");
        uint32_t n=(uint32_t)(g.indices.length/4);
        *parts++=(RCPPart){material,cursor*width,n,width,shell && LCMeshIsStreetArt(g.slot)};
        const uint32_t *source=g.indices.bytes;
        for (uint32_t i=0;i<n;i++,cursor++) {
            if (source[i]>=count) Check(NO,@"Generated index exceeds vertex count");
            if (width==2) ((uint16_t *)(out+indexStart))[cursor]=(uint16_t)source[i];
            else ((uint32_t *)(out+indexStart))[cursor]=source[i];
        }
    }
}

// MARK: - Directional shadow experiment
static void BuildingVolume(LCRegionalBuilding *plan,LCMesh *balconies,simd_float3 sun,RCVolumeUpload upload) {
    RCShadowBatch *batch=[[RCShadowBatch alloc] initWithSun:sun];
    [batch add:[RCShadowMesh prism:plan.outline.bytes count:plan.outline.length/sizeof(simd_float2)
                            roof:plan.roof.bytes count:plan.roof.length/2 top:plan.top bottom:plan.bottom]
        transform:matrix_identity_float4x4];
    // LCBalcony emits LCLedgeAO's top, underside, front and two ends.
    // Read the indexed top quad, since the mesh may have welded vertices.
    const float *rows=balconies.vertices.bytes;
    for (LCMeshGroup *group in balconies.groups) {
        const uint32_t *idx=group.indices.bytes;
        for (NSUInteger i=0;i<group.indices.length/4;i+=30) {
            const float *top=rows+8*idx[i],*under=rows+8*idx[i+6];
            Check(top[4]>.99f && under[4]<-.99f,@"Missing balcony slab faces");
            simd_float2 corners[4];
            for (int j=0;j<4;j++) {
                const float *v=rows+8*idx[i+(j==3 ? 5 : j)];
                corners[j]=(simd_float2){v[0],v[2]};
            }
            const uint16_t cap[]={0,1,2,0,2,3};
            [batch add:[RCShadowMesh prism:corners count:4 roof:cap count:6 top:top[1] bottom:under[1]]
                transform:matrix_identity_float4x4];
        }
    }
    upload(batch);
}

// MARK: - Plan generation
@implementation RCPlanGeometry {
    simd_float3 _sun;
    LCTerrainPlan *_terrain;
    LCRegionalPlans *_plans;
    NSArray *_garages;
    NSData *_streets,*_housing,*_balconies;
    NSCache *_decoded;
    LCBuildingFacadeRenderStyle _facadeStyle;
}

- (instancetype)initWithDirectory:(NSString *)directory map:(NSString *)map world:(const RCPWorld *)world {
    if (!(self=[super init])) return nil;
    NSDictionary *tables=[NSDictionary dictionaryWithContentsOfFile:[directory stringByAppendingPathComponent:@"plans.plist"]];
    _facadeStyle=[tables[@"facadeStyle"] unsignedCharValue];
    Check(_facadeStyle<=LCBuildingFacadeRenderStyleProceduralUpper,@"Invalid facade style");
    _streets=tables[@"streets"]; _housing=tables[@"housing"]; _balconies=tables[@"balconies"];
    Check(_streets.length && _housing.length && _balconies.length,@"Missing plan palettes");
    NSMutableArray *garages=[NSMutableArray array];
    for (NSDictionary *entry in tables[@"garages"]) {
        LCGarage *gate=[[LCGarage alloc] initWithDictionary:entry];
        Check(gate!=nil,@"Invalid garage plan");
        [garages addObject:gate];
    }
    _garages=garages;
    NSError *error=nil;
    NSData *ground=[NSData dataWithContentsOfFile:[map stringByAppendingPathComponent:@"terrain.plan"]
                                           options:NSDataReadingMappedAlways error:&error];
    Check(ground!=nil,error.localizedDescription);
    _sun=world->sunWorld.columns[2].xyz;
    _terrain=[[LCTerrainPlan alloc] initWithData:ground error:&error];
    Check(_terrain!=nil,error.localizedDescription);
    NSData *plans=[NSData dataWithContentsOfFile:[map stringByAppendingPathComponent:@"buildings.plan"]
                                          options:NSDataReadingMappedAlways error:&error];
    Check(plans!=nil,error.localizedDescription);
    _plans=[[LCRegionalPlans alloc] initWithData:plans error:&error];
    Check(_plans!=nil,error.localizedDescription);
    Check(_terrain.grid.columns==world->columns && _terrain.grid.rows==world->rows &&
          simd_equal(_plans.low,world->origin) && simd_equal(_terrain.low,world->origin),@"Mismatched city plans");
    LCTerrainPlan *terrain=_terrain;
    _plans.siteGround=^float(simd_float2 point){return [terrain bed:point];};
    _decoded=[NSCache new];
    _decoded.countLimit=8;
    return self;
}

- (BOOL)canDeferWithMaterials:(RCMetalMaterials *)materials {
    return [materials canDeferPalette:_streets] && [materials canDeferPalette:_housing] &&
           [materials canDeferPalette:_balconies];
}

- (uint32_t)generate:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level
          timing:(RCJobTiming *)timing volume:(RCVolumeUpload)volume allocate:(void *(^)(NSUInteger size))allocate {
    NSError *error=nil;
    if (item->layer!=RCPBuilding) {
        if (timing) timing->decoded=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        LCMesh *mesh=[_terrain mesh:cell detail:item->layer==RCPRoad error:&error];
        Check(mesh!=nil,error.localizedDescription ?: @"Missing terrain");
        if (timing) timing->built=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
        Upload(mesh,_streets,NO,RCPVector(item->low),RCPVector(item->high),allocate);
        return 0;
    }
    NSArray *plans=[_decoded objectForKey:@(cell)];
    if (!plans) {
        plans=[_plans residentPlansForKey:cell error:&error];
        Check(plans!=nil,error.localizedDescription ?: @"Missing house plans");
        [_decoded setObject:plans forKey:@(cell)];
    }
    Check(item->building<plans.count,@"Invalid house plan index");
    if (timing) timing->decoded=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    LCBuildingOutput *geometry=LCBuildingGenerateWithFacadeStyle(@[plans[item->building]],@[@(level)],nil,_garages,_facadeStyle);
    if (timing) timing->built=clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    uint32_t slabs=0;
    for (LCMeshGroup *group in geometry.balconies.groups) {
        Check(group.indices.length%(30*sizeof(uint32_t))==0,@"Unexpected balcony slab topology");
        slabs+=group.indices.length/(30*sizeof(uint32_t));
    }
    if (volume) BuildingVolume(plans[item->building],geometry.balconies,_sun,volume);
    LCMesh *pieces[]={geometry.shell,geometry.upper,geometry.street,geometry.balconies};
    // All parts meeting along a facade edge need the same rounding grid.
    simd_float3 low=(simd_float3)INFINITY,high=-low;
    for (int i=0;i<4;i++) {
        const float *row=pieces[i].vertices.bytes;
        NSUInteger count=pieces[i].vertices.length/LCMeshStride;
        for (NSUInteger j=0;j<count;j++,row+=8) {
            simd_float3 point=RCPVector(row);
            low=simd_min(low,point);
            high=simd_max(high,point);
        }
    }
    for (int i=0;i<4;i++) Upload(pieces[i],i==3 ? _balconies : _housing,i==0,low,high,allocate);
    return slabs;
}
@end
