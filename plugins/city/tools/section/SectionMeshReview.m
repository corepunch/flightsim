// Native extraction/inspection of the actual City mesh provider, before a
// presenting renderer. Exported vertices are the original 8-float LCMesh
// stream, colors are original RGBA floats, groups original uint32 triangles.
// This review never modifies cooked inputs or the authoritative city survey.
#import "../../src/City.h"
#import <CommonCrypto/CommonDigest.h>
#include <assert.h>
#define CHECK(x) do { if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);} } while(0)

static NSArray *V2(simd_float2 p){return @[@(p.x),@(p.y)];}
static NSArray *V3(simd_float3 p){return @[@(p.x),@(p.y),@(p.z)];}
static uint64_t Hash(uint64_t h,const void *bytes,NSUInteger n){const uint8_t *p=bytes;for(NSUInteger i=0;i<n;++i)h=(h^p[i])*UINT64_C(1099511628211);return h;}
static uint64_t Value(uint64_t h,uint64_t n){return Hash(h,&n,sizeof(n));}
static NSString *Digest(NSData *data){CHECK(data&&data.length<=UINT32_MAX);unsigned char sha[CC_SHA256_DIGEST_LENGTH];CC_SHA256(data.bytes,(CC_LONG)data.length,sha);NSMutableString *hex=[NSMutableString stringWithCapacity:64];for(int i=0;i<CC_SHA256_DIGEST_LENGTH;++i)[hex appendFormat:@"%02x",sha[i]];return hex;}
static NSString *HashFile(NSURL *url){NSData *d=[NSData dataWithContentsOfURL:url options:NSDataReadingMappedIfSafe error:NULL];return d?Digest(d):@"missing";}
static LCCityMap *Open(NSURL *map,NSURL *data){NSError *e=nil;NSData *layout=[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"layout.json"] options:0 error:&e];CHECK(layout&&!e);LCCityMap *city=[LCCityMap open:map roots:@[data] layout:layout error:&e];if(!city)fprintf(stderr,"%s\n",e.description.UTF8String);CHECK(city&&!e);return city;}

static uint64_t GroupDigest(LCMesh *mesh,LCMeshGroup *group){
    const uint32_t *ids=group.indices.bytes;const uint8_t *v=mesh.vertices.bytes,*c=mesh.colors.bytes;NSUInteger count=mesh.vertices.length/LCMeshStride;
    CHECK(mesh.vertices.length%LCMeshStride==0&&mesh.colors.length==count*4*sizeof(float)&&group.indices.length%12==0);
    uint64_t h=Value(Value(UINT64_C(14695981039346656037),group.slot),group.indices.length/4);
    for(NSUInteger i=0;i<group.indices.length/4;++i){CHECK(ids[i]<count);h=Hash(Hash(h,v+ids[i]*LCMeshStride,LCMeshStride),c+ids[i]*4*sizeof(float),4*sizeof(float));}
    return h;
}
static LCMeshGroup *FindGroup(LCMesh *mesh,NSInteger slot){for(LCMeshGroup *g in mesh.groups)if(g.slot==slot)return g;return nil;}
static NSArray *Levels(NSArray<LCRegionalBuilding *> *plans,simd_float3 eye){NSMutableArray *levels=[NSMutableArray arrayWithCapacity:plans.count];for(LCRegionalBuilding *p in plans){float d=simd_distance(eye,simd_clamp(eye,p.low,p.high));[levels addObject:@(LCBuildingDetailLevel(LCBuildingDetailSkyline,d))];}return levels;}

// Enumerate the actual measured bays using the same native facade/house
// descriptors as the damage query. The comparison below is conservative:
// any group changed by this full pane-removal stress remains a live City
// group, even if its material happens to be opaque.
static void AddBay(NSMutableDictionary *damage,LCWindowBay bay,LCBuildingWall *wall){
    if(!bay.measured)return;NSData *panes=LCWindowBayPanes(bay);if(!panes.length)return;
    NSData *key=LCWindowBayKey(bay,wall);NSMutableSet *set=damage[key];if(!set)damage[key]=set=[NSMutableSet set];
    const LCFacadeRect *p=panes.bytes;for(NSUInteger i=0;i<panes.length/sizeof(*p);++i)[set addObject:LCFacadeRectKey(p[i])];
}
static LCBuildingDamage *AllDamage(NSArray<LCRegionalBuilding *> *plans,NSUInteger *panes){
    NSMutableDictionary *damage=[NSMutableDictionary dictionary];
    for(LCRegionalBuilding *plan in plans)for(LCBuildingWall *wall in plan.walls)@autoreleasepool{
        if(plan.open||!wall.runs.count)continue;
        if(LCDetachedUse(plan.use)){for(NSInteger floor=0;floor<plan.floors;++floor)LCHouseWindowBays(plan,wall,floor,^(LCWindowBay bay,NSUInteger sequence){AddBay(damage,bay,wall);});continue;}
        if(wall.front||[wall hasBase:plan]){NSData *tiles=LCStreetTiles(plan,wall);const LCStreetTile *t=tiles.bytes;for(NSUInteger j=0;j<tiles.length/sizeof(*t);++j)AddBay(damage,t[j].window,wall);}
        if(plan.use==LCBuildingUseGarage)continue;
        for(NSInteger floor=MAX(0,[wall firstFloor:plan]);floor<plan.floors;++floor){
            if(NSLocationInRange(floor,[wall roofBand:plan])||(!floor&&(wall.front||[wall hasBase:plan])))continue;
            NSRange range=[wall exposure:plan floor:floor];if(range.location==NSNotFound)continue;LCWindowRepairRun repair=LCWindowRepairForWall(plan,wall);
            for(LCBuildingRun *run in wall.runs)for(LCPhotoTile *tile in LCPhotoElevationTiles(plan,run,range)){
                LCPlate *plate=LCPhotoElevationPlateForWall(tile,LCBuildingDetailClose,repair,floor);const LCPlateOpening *open=plate.openings.bytes;
                for(NSUInteger j=0;j<plate.openings.length/sizeof(*open);++j)if(!open[j].through)AddBay(damage,open[j].bay,wall);
            }
        }
    }
    for(NSSet *set in damage.allValues)*panes+=set.count;return damage;
}

static BOOL NightMarquee(NSInteger slot){for(NSNumber *name in LCNightMarqueeSources())if(LCNightMarqueeSlot(name.integerValue)==slot)return YES;return NO;}
static NSString *Exclude(LCMesh *mesh,LCMeshGroup *group,LCMesh *damaged,BOOL ground){
    NSInteger s=group.slot;
    if(s==LCMeshStreetArt)return @"decal";
    if(s==LCMeshWater)return @"dynamic-water";
    if(s==LCMeshWindowRecess||s==31||s==45||s==LCMeshStreetWindow||LCMeshIsFittedWindow(s))return @"live-glazing";
    if(s==42||s==43||s==44||s==LCMeshDeckLight||NightMarquee(s))return @"live-emissive";
    if(!ground){LCMeshGroup *other=FindGroup(damaged,s);if(!other||GroupDigest(mesh,group)!=GroupDigest(damaged,other))return @"damage-sensitive";}
    const float *rgba=mesh.colors.bytes;const uint32_t *ids=group.indices.bytes;NSUInteger count=mesh.vertices.length/LCMeshStride;
    for(NSUInteger i=0;i<group.indices.length/4;++i){CHECK(ids[i]<count);if(rgba[4*ids[i]+3]!=1.f)return @"nonopaque-alpha";}
    return nil;
}
static NSString *Write(NSURL *out,NSString *filename,NSData *bytes){CHECK([bytes writeToURL:[out URLByAppendingPathComponent:filename] options:NSDataWritingAtomic error:NULL]);return filename;}
static NSDictionary *ExportMesh(NSURL *out,NSString *identifier,NSString *role,NSString *palette,LCMesh *mesh,LCMesh *damaged){
    if(!mesh||!mesh.groups.count)return nil;
    NSString *vertices=Write(out,[identifier stringByAppendingString:@".vertices.f32"],mesh.vertices),*colors=Write(out,[identifier stringByAppendingString:@".colors.rgba.f32"],mesh.colors);
    NSMutableArray *groups=[NSMutableArray array],*excluded=[NSMutableArray array];NSUInteger selected=0,omitted=0;
    for(LCMeshGroup *group in mesh.groups){NSString *reason=Exclude(mesh,group,damaged,[role isEqual:@"ground"]);NSString *indices=Write(out,[NSString stringWithFormat:@"%@-slot-%ld.indices.u32",identifier,(long)group.slot],group.indices);NSMutableDictionary *row=[@{@"slot":@(group.slot),@"indices":indices,@"triangles":@(group.indices.length/12),@"sha256":Digest(group.indices),@"semanticDigest":[NSString stringWithFormat:@"%016llx",GroupDigest(mesh,group)]} mutableCopy];if(reason){row[@"reason"]=reason;[excluded addObject:row];omitted+=group.indices.length/12;}else{[groups addObject:row];selected+=group.indices.length/12;}}
    printf("%s original triangles=%lu BSP-eligible=%lu retained City=%lu\n",identifier.UTF8String,(unsigned long)(selected+omitted),(unsigned long)selected,(unsigned long)omitted);
    return @{@"id":identifier,@"role":role,@"palette":palette,@"vertices":vertices,@"colors":colors,@"verticesSHA256":Digest(mesh.vertices),@"colorsSHA256":Digest(mesh.colors),@"vertexCount":@(mesh.vertices.length/LCMeshStride),@"groups":groups,@"excludedGroups":excluded,@"selectedTriangles":@(selected),@"retainedTriangles":@(omitted)};
}
static void Append(NSMutableArray *a,id row){if(row)[a addObject:row];}
static void Export(LCCityMap *city,NSURL *out,NSInteger key,NSString *revision){
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
    simd_float2 origin2=city.low+(simd_float2){key%city.grid.columns,key/city.grid.columns}*100;simd_float3 origin={origin2.x,0,origin2.y};
    // Same physical Skyline East eye and horizontal bearing used in the
    // certified descent board, evaluated against current native road bed.
    simd_float2 at={699,-377.9f};float y=[city bed:at]+1.72f;simd_float3 eye={at.x,y,at.y},look={818,y-1.f,at.y};
    NSArray<LCRegionalBuilding *> *plans=[city.architecture residentPlansForKey:key error:NULL];CHECK(plans.count);NSArray *levels=Levels(plans,eye);NSUInteger panes=0;LCBuildingDamage *damage=AllDamage(plans,&panes);
    LCBuildingOutput *o=LCBuildingGenerate(plans,levels,nil,city.garages),*d=LCBuildingGenerate(plans,levels,damage,city.garages);CHECK(o&&d);
    NSError *error=nil;LCMesh *base=[city terrainMesh:key detail:NO error:&error],*detail=[city terrainMesh:key detail:YES error:&error];CHECK(base&&!error);
    NSMutableArray *streams=[NSMutableArray array];Append(streams,ExportMesh(out,@"ground-base",@"ground",@"street",base,nil));Append(streams,ExportMesh(out,@"ground-detail",@"ground",@"street",detail,nil));Append(streams,ExportMesh(out,@"building-shell",@"shell",@"building",o.shell,d.shell));Append(streams,ExportMesh(out,@"building-upper",@"shell",@"building",o.upper,d.upper));Append(streams,ExportMesh(out,@"building-street",@"shell",@"building",o.street,d.street));
    // Balcony materials are the separately owned existing Buildings palette.
    // Keep this group out of the first opaque World material experiment.
    NSMutableArray *planRows=[NSMutableArray array];float lowY=INFINITY,highY=-INFINITY;for(NSUInteger i=0;i<plans.count;++i){LCRegionalBuilding *p=plans[i];lowY=fminf(lowY,p.bottom);highY=fmaxf(highY,p.top);[planRows addObject:@{@"seed":@(p.seed),@"use":@(p.use),@"open":@(p.open),@"bounds":@[V3(p.low),V3(p.high)],@"level":levels[i],@"walls":@(p.walls.count)}];}
    // No collision proxy is automatically treated as an opaque BSP brush.
    // Record actual nearby solid contours separately for a later certified
    // structural-occluder analysis; do not invent a building AABB portal.
    NSMutableArray *physical=[NSMutableArray array];simd_float2 end=origin2+100;
    for(LCCitySolid *solid in city.buildings){if(simd_any(solid.high<=origin2)||simd_any(solid.low>=end))continue;const simd_float2 *points=solid.points.bytes;const NSUInteger *ends=solid.ends.bytes;NSMutableArray *loops=[NSMutableArray array];NSUInteger start=0;for(NSUInteger r=0;r<solid.ends.length/sizeof(*ends);++r){NSMutableArray *loop=[NSMutableArray array];for(NSUInteger i=start;i<ends[r];++i)[loop addObject:V2(points[i])];[loops addObject:loop];start=ends[r];}[physical addObject:@{@"contours":loops,@"bottom":@(solid.bottom),@"top":@(solid.top)}];}
    NSMutableDictionary *hashes=[NSMutableDictionary dictionary];for(NSString *file in @[@"terrain.plan",@"buildings.plan",@"routes.json",@"layout.json",@"buildings.bin",@"traffic.bin",@"world.bin",@"activity.json"])hashes[file]=HashFile([city.directory URLByAppendingPathComponent:file]);
    NSDictionary *manifest=@{@"schema":@1,@"geometryABI":@(LCCitySectionGeometryABI),@"key":@(key),@"origin":V3(origin),@"bounds":@[V3((simd_float3){origin2.x,lowY,origin2.y}),V3((simd_float3){end.x,highY,end.y})],@"streams":streams,@"opaqueOccluders":@[],@"physicalSolidCandidates":physical,@"plans":planRows,@"damageStress":@{@"actualWindowBays":@(damage.count),@"actualPanes":@(panes),@"note":@"only semantically unchanged groups selected; apply explicit section invalidation for runtime edits"},@"retainedBalconies":@(o.balconies!=nil),@"camera":@{@"eye":V3(eye),@"lookAt":V3(look),@"hour":@12},@"source":@{@"nativeRevision":revision,@"mapPacketSHA256":hashes,@"buildingCatalogueSHA256":HashFile(LCBuildingTextureFile(@"catalog.json")),@"districtArtSHA256":HashFile(LCBuildingTextureFile(@"district-art.json"))}};
    NSData *json=[NSJSONSerialization dataWithJSONObject:manifest options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];CHECK(json);Write(out,@"section.json",json);
    printf("section owner=%ld origin %.2f %.2f plans=%lu measured damage bays=%lu panes=%lu opaque occluders=0 (not certified) actual physical candidate solids=%lu\n",(long)key,origin2.x,origin2.y,(unsigned long)plans.count,(unsigned long)damage.count,(unsigned long)panes,(unsigned long)physical.count);
}
int main(int argc,const char *argv[]){@autoreleasepool{
    CHECK(argc==7&&!strcmp(argv[4],"export"));setvbuf(stdout,NULL,_IONBF,0);NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],*data=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];NSInteger key=atoi(argv[3]);LCCityMap *city=Open(map,data);CHECK(key>=0&&key<LCSurveyGridCount(city.grid));Export(city,[NSURL fileURLWithPath:@(argv[5]) isDirectory:YES],key,@(argv[6]));return 0;
}}
