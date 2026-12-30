#import "CityMetal.h"
#import "../src/City.h"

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

static void ExtendBounds(LCMesh *mesh,simd_float3 *low,simd_float3 *high) {
    const float *row=mesh.vertices.bytes;
    NSUInteger count=mesh.vertices.length/LCMeshStride;
    for (NSUInteger j=0;j<count;j++,row+=LCMeshStride/sizeof(float)) {
        simd_float3 point=RCPVector(row);
        *low=simd_min(*low,point);
        *high=simd_max(*high,point);
    }
}

static NSArray<RCShadowMesh *> *PlanShadowMeshes(LCRegionalBuilding *plan,LCMesh *balconies) {
    NSMutableArray<RCShadowMesh *> *meshes=[NSMutableArray arrayWithCapacity:1];
    [meshes addObject:[RCShadowMesh prism:plan.outline.bytes count:plan.outline.length/sizeof(simd_float2)
                                    roof:plan.roof.bytes count:plan.roof.length/sizeof(uint16_t)
                                     top:plan.top bottom:plan.bottom]];
    const float *rows=balconies.vertices.bytes;
    for (LCMeshGroup *group in balconies.groups) {
        Check(group.indices.length%(30*sizeof(uint32_t))==0,@"Unexpected balcony slab topology");
        const uint32_t *indices=group.indices.bytes;
        for (NSUInteger i=0;i<group.indices.length/sizeof(uint32_t);i+=30) {
            const float *top=rows+LCMeshStride/sizeof(float)*indices[i];
            const float *under=rows+LCMeshStride/sizeof(float)*indices[i+6];
            Check(top[4]>.99f && under[4]<-.99f,@"Missing balcony slab faces");
            simd_float2 corners[4];
            for (NSUInteger j=0;j<4;j++) {
                const float *v=rows+LCMeshStride/sizeof(float)*indices[i+(j==3 ? 5 : j)];
                corners[j]=(simd_float2){v[0],v[2]};
            }
            static const uint16_t roof[]={0,1,2,0,2,3};
            [meshes addObject:[RCShadowMesh prism:corners count:4 roof:roof count:6 top:top[1] bottom:under[1]]];
        }
    }
    return meshes;
}

@implementation RCPlanGeometry {
    LCCityMap *_city;
    NSData *_streets,*_housing,*_balconies;
    NSCache *_decoded;
    LCBuildingFacadeRenderStyle _facadeStyle;
}

- (instancetype)initWithDirectory:(NSString *)directory city:(LCCityMap *)city world:(const RCPWorld *)world {
    if (!(self=[super init])) return nil;
    NSDictionary *tables=[NSDictionary dictionaryWithContentsOfFile:[directory stringByAppendingPathComponent:@"plans.plist"]];
    _facadeStyle=[tables[@"facadeStyle"] unsignedCharValue];
    Check(_facadeStyle<=LCBuildingFacadeRenderStyleProceduralUpper,@"Invalid facade style");
    _streets=tables[@"streets"]; _housing=tables[@"housing"]; _balconies=tables[@"balconies"];
    Check(_streets.length && _housing.length && _balconies.length,@"Missing plan palettes");
    Check(city.grid.columns==world->columns && city.grid.rows==world->rows &&
          simd_equal(city.low,world->origin),@"Mismatched city plans");
    _city=city;
    _decoded=[NSCache new];
    _decoded.countLimit=8;
    return self;
}

- (BOOL)canDeferWithMaterials:(RCMetalMaterials *)materials {
    return [materials canDeferPalette:_streets] && [materials canDeferPalette:_housing] &&
           [materials canDeferPalette:_balconies];
}

- (NSArray<RCShadowMesh *> *)shadowMeshesForItem:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level {
    if (item->layer!=RCPBuilding || !item->castsShadow) return @[];
    NSError *error=nil;
    NSArray<LCRegionalBuilding *> *plans=[_decoded objectForKey:@(cell)];
    if (!plans) {
        plans=[_city.architecture residentPlansForKey:cell error:&error];
        Check(plans!=nil,error.localizedDescription ?: @"Missing house plans");
        [_decoded setObject:plans forKey:@(cell)];
    }
    Check(item->building<plans.count, @"Invalid house plan index");
    LCRegionalBuilding *plan=plans[item->building];
    LCBuildingOutput *geometry=LCBuildingGenerateWithFacadeStyle(@[plan],@[@(level)],
        [_city damageForKey:cell],_city.garages,_facadeStyle);
    return PlanShadowMeshes(plan,geometry.balconies);
}

- (void)generate:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level
          allocate:(void *(^)(NSUInteger size))allocate {
    [self generate:item cell:cell level:level shadows:nil allocate:allocate];
}

- (void)generate:(const RCPItem *)item cell:(uint32_t)cell level:(uint8_t)level
         shadows:(NSArray<RCShadowMesh *> * __autoreleasing *)shadows
        allocate:(void *(^)(NSUInteger size))allocate {
    if (shadows) *shadows=@[];
    NSError *error=nil;
    if (item->layer!=RCPBuilding) {
        LCMesh *mesh=[_city terrainMesh:cell detail:item->layer==RCPRoad error:&error];
        Check(mesh!=nil,error.localizedDescription ?: @"Missing terrain");
        Upload(mesh,_streets,NO,RCPVector(item->low),RCPVector(item->high),allocate);
        return;
    }
    NSArray *plans=[_decoded objectForKey:@(cell)];
    if (!plans) {
        plans=[_city.architecture residentPlansForKey:cell error:&error];
        Check(plans!=nil,error.localizedDescription ?: @"Missing house plans");
        [_decoded setObject:plans forKey:@(cell)];
    }
    Check(item->building<plans.count,@"Invalid house plan index");
    LCRegionalBuilding *plan=plans[item->building];
    LCBuildingOutput *geometry=LCBuildingGenerateWithFacadeStyle(@[plan],@[@(level)],[_city damageForKey:cell],_city.garages,_facadeStyle);
    if (shadows && item->castsShadow) *shadows=PlanShadowMeshes(plan,geometry.balconies);
    LCMesh *pieces[]={geometry.shell,geometry.upper,geometry.street,geometry.balconies};
    // All parts meeting along a facade edge need the same rounding grid.
    simd_float3 low=(simd_float3)INFINITY,high=-low;
    for (int i=0;i<4;i++) ExtendBounds(pieces[i],&low,&high);
    for (int i=0;i<4;i++) Upload(pieces[i],i==3 ? _balconies : _housing,i==0,low,high,allocate);
}

- (void)generateWindowShardsAt:(float)time allocate:(void *(^)(NSUInteger size))allocate {
    LCMesh *mesh=[_city debrisAt:time];
    if (!mesh) return;
    simd_float3 low=(simd_float3)INFINITY,high=-low;
    ExtendBounds(mesh,&low,&high);
    Upload(mesh,_streets,NO,low,high,allocate);
}
@end
