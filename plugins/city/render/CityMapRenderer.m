#import "CityRender.h"
#import "CitySectionAssets.h"
#import "../src/City.h"
#import "../../buildings/scene-kit/LCScene.h"

void LCRenderMember(LCMeshBatch *batch,simd_float3 a,simd_float3 b,float half,NSInteger slot,BOOL capped) {
    if (simd_distance(a,b)<=.01f) return;
    simd_float3 axis = simd_normalize(b-a);
    simd_float3 u = fabsf(axis.y)>.99f ? (simd_float3){1,0,0} :
        simd_normalize(simd_cross(axis,(simd_float3){0,1,0}));
    simd_float3 v = simd_cross(axis,u);
    simd_float3 normals[] = {u,v,-u,-v};
    for (unsigned i=0;i<4;++i) {
        simd_float3 n = normals[i], w = simd_cross(axis,n)*half;
        simd_float3 points[] = {a-w,a+w,b+w,b-w};
        for (unsigned j=0;j<4;++j) {
            simd_float3 p = points[j];
            [batch vertex:p+n*half normal:n uv:p.xz+(simd_float2){0,p.y} light:1];
        }
        [batch quad:slot];
    }
    if (!capped) return;
    for (unsigned i=0;i<2;++i) {
        simd_float3 p = i ? b : a, n = i ? axis : -axis, w = simd_cross(n,u);
        simd_float3 offsets[] = {u+w,w-u,-u-w,u-w};
        for (unsigned j=0;j<4;++j) {
            simd_float3 end = p+offsets[j]*half;
            [batch vertex:end normal:n uv:end.xz+(simd_float2){0,end.y} light:1];
        }
        [batch quad:slot];
    }
}

static simd_float3 FixtureLocal(LCFixture *fixture,float x,float y,float z) {
    float c = cosf(fixture.yaw), s = sinf(fixture.yaw);
    return fixture.position+(simd_float3){x*c+z*s,y,z*c-x*s};
}

static void StreetBench(LCMeshBatch *batch,LCFixture *fixture) {
    NSInteger finish = fixture.seatFinish==0 ? LCMeshWoodWalk : fixture.seatFinish==1 ? LCMeshStone : 8;
    NSInteger support = fixture.seatFinish==0 ? 7 : finish;
    for (int sign=-1;sign<=1;sign+=2) {
        float x = sign*.69f;
        LCRenderMember(batch,FixtureLocal(fixture,x,0,0),FixtureLocal(fixture,x,.4f,0),.08f,support,YES);
        if (fixture.backrest) LCRenderMember(batch,FixtureLocal(fixture,x,.4f,-.2f),FixtureLocal(fixture,x,.9f,-.2f),.04f,support,YES);
    }
    float pitch = fixture.seatFinish==0 ? .115f : .1f;
    for (int i=-2;i<=2;++i) {
        LCRenderMember(batch,FixtureLocal(fixture,-.94f,.44f,i*pitch),FixtureLocal(fixture,.94f,.44f,i*pitch),.05f,finish,YES);
    }
    if (fixture.backrest) {
        for (int i=0;i<3;++i) {
            float y = .63f+i*pitch;
            LCRenderMember(batch,FixtureLocal(fixture,-.94f,y,-.14f),FixtureLocal(fixture,.94f,y,-.14f),.05f,finish,YES);
        }
    }
}

static void ShelterSheet(LCMeshBatch *batch,const simd_float3 points[4],simd_float3 normal,NSInteger slot) {
    for (int side=0;side<2;++side) {
        for (int i=0;i<4;++i) {
            simd_float3 v = points[side ? 3-i : i];
            [batch vertex:v normal:side ? -normal : normal uv:v.xz+(simd_float2){0,v.y} light:1];
        }
        [batch quad:slot];
    }
}

// Reuse the building glass shader's packed UV convention: 100% exterior
// exposure, one worn pane, ordinary .125–.875 atlas coordinates. Keeping
// glass in its own batch prevents the shelter from casting a solid black wall.
static void ShelterPane(LCMeshBatch *glass,const simd_float3 points[4],simd_float3 normal) {
    const simd_float2 uv[]={{100.125f,1.875f},{100.125f,1.125f},{100.875f,1.125f},{100.875f,1.875f}};
    for (int side=0;side<2;++side) {
        for (int i=0;i<4;++i) {
            int k=side ? 3-i : i;
            [glass vertex:points[k] normal:side ? -normal : normal uv:uv[k] light:1];
        }
        [glass quad:45]; // WindowGlass: reflective CC0 pane stain map and translucent pass
    }
}

static void StreetShelter(LCMeshBatch *batch,LCMeshBatch *glass,LCFixture *fixture) {
    float w = fixture.canopy.x/2, front = fixture.canopy.y-.06f;
    if (w<=0 || front<=0) return;
    for (int side=-1;side<=1;side+=2) {
        float x = side*(w-.06f);
        LCRenderMember(batch,FixtureLocal(fixture,x,0,0),FixtureLocal(fixture,x,2.4f,0),.06f,7,YES);
    }
    simd_float3 roof[] = {FixtureLocal(fixture,-w,2.4f,-.06f),FixtureLocal(fixture,-w,2.4f,front),
                         FixtureLocal(fixture,w,2.4f,front),FixtureLocal(fixture,w,2.4f,-.06f)};
    ShelterSheet(batch,roof,(simd_float3){0,1,0},7);
    for (int i=0;i<=2;++i) {
        float x=-w+.06f+i*(w-.06f);
        LCRenderMember(batch,FixtureLocal(fixture,x,.16f,0),FixtureLocal(fixture,x,2.4f,0),.04f,11,YES);
    }
    for (float y=.18f;y<2.5f;y+=2.16f)
        LCRenderMember(batch,FixtureLocal(fixture,-w,y,0),FixtureLocal(fixture,w,y,0),.035f,11,YES);
    for (int i=0;i<2;++i) {
        float l=-w+.10f+i*(w-.06f),r=l+w-.14f;
        simd_float3 pane[]={FixtureLocal(fixture,l,.22f,0),FixtureLocal(fixture,l,2.3f,0),
                            FixtureLocal(fixture,r,2.3f,0),FixtureLocal(fixture,r,.22f,0)};
        ShelterPane(glass,pane,(simd_float3){-sinf(fixture.yaw),0,-cosf(fixture.yaw)});
    }
}

// Actual Scener stop board: centre y=2.24m, height .54m. The source
// places numeral ink at .82 from the TOP. Mask only that existing strip;
// keep both original bus pictograms, collision and LODs unchanged.
static void TransitPrint(LCMeshBatch *batch,LCFixture *f) {
    BOOL pole=f.kind==LCFixtureStop;
    if(!pole&&!f.transitLabel.length)return;
    const float s=pole?f.scale:1, hw=(pole?.185f:fminf(.55f,f.canopy.x*.42f))*s;
    const float hh=(pole?.065f:.095f)*s, y=(pole?2.0672f:2.315f)*s;
    NSString *line=pole?(f.transitLabel ?: @"BUS"):[@"BUS  " stringByAppendingString:f.transitLabel];
    simd_float3 base=f.position+(simd_float3){0,y,0},fwd={sinf(f.yaw),0,cosf(f.yaw)},across={cosf(f.yaw),0,-sinf(f.yaw)};
    for(int side=-1;side<=1;side+=2) {
        simd_float3 n=fwd*side,t=across*side,c=base+n*((pole?.0255f:.045f)*s),v={0,hh,0};
        simd_float3 points[]={c-t*hw-v,c+t*hw-v,c+t*hw+v,c-t*hw+v};
        for(int i=0;i<4;i++)[batch vertex:points[i] normal:n uv:(simd_float2){(i==1||i==2),i>=2} light:1];
        [batch quad:41]; // existing dark road-sign enamel, not a bespoke material
        LCRoadLabel(batch,c+n*(.0017f*s),t,n,line,2*hw*.94f,2*hh*.91f);
    }
}

@interface LCStreetJob : NSOperation
@property(nonatomic,strong) LCCityMap *city;
@property(nonatomic) NSInteger key;
@property(nonatomic) BOOL detail;
@property(nonatomic,strong) LCMesh *mesh;
@property(nonatomic,strong) NSError *error;
@end
@implementation LCStreetJob
- (void)main {
    @autoreleasepool {
        if (self.cancelled) return;
        NSError *error;
        self.mesh = [_city terrainMesh:_key detail:_detail error:&error];
        self.error = error;
    }
}
@end

@interface LCHousingJob : NSOperation
@property(nonatomic,strong) NSArray<LCRegionalBuilding *> *plans;
@property(nonatomic,strong) NSArray<NSNumber *> *levels;
@property(nonatomic,strong) NSArray<LCGarage *> *garages;
@property(nonatomic,strong) LCBuildingDamage *broken;
@property(nonatomic,strong) LCBuildingOutput *geometry;
@end
@implementation LCHousingJob
- (void)main {
    @autoreleasepool {
        if (!self.cancelled) self.geometry = LCBuildingGenerate(_plans,_levels,_broken,_garages);
    }
}
@end

@interface LCHousingCell : NSObject
@property(nonatomic) NSInteger key;
@property(nonatomic,strong) SCNNode *node;
@property(nonatomic,strong) NSArray<LCRegionalBuilding *> *plans;
@property(nonatomic,strong) NSArray<NSNumber *> *levels,*requested;
@property(nonatomic,strong) LCHousingJob *job;
@property(nonatomic) float distance;
@property(nonatomic) BOOL dirty;
- (void)measure:(simd_float3)eye;
- (void)install:(LCBuildingOutput *)geometry palette:(NSArray<SCNMaterial *> *)palette;
@end
static NSArray<NSNumber *> *LCMeasuredLevels(NSArray<LCRegionalBuilding *> *plans,NSArray<NSNumber *> *previous,simd_float3 eye,float *nearest) {
    NSMutableArray *levels=[NSMutableArray arrayWithCapacity:plans.count];float distance=INFINITY;
    for(NSUInteger i=0;i<plans.count;++i){LCRegionalBuilding *plan=plans[i];float d=simd_distance(eye,simd_clamp(eye,plan.low,plan.high));distance=fminf(distance,d);[levels addObject:@(LCBuildingDetailLevel(previous[i].integerValue,d))];}
    if(nearest)*nearest=distance;return levels;
}
@implementation LCHousingCell
- (void)measure:(simd_float3)eye {
    _requested=LCMeasuredLevels(_plans,_requested,eye,&_distance);
}
- (void)install:(LCBuildingOutput *)geometry palette:(NSArray<SCNMaterial *> *)palette {
    for (SCNNode *child in _node.childNodes) [child removeFromParentNode];
    LCSceneInstallBuilding(geometry,_node,palette);
}
@end

@interface LCSignalBank : NSObject
@property(nonatomic) LCSignalCycle cycle;
@property(nonatomic) NSInteger stage, shown;
@property(nonatomic,strong) NSDictionary<NSNumber *,SCNMaterial *> *lamps;
@end
@implementation LCSignalBank
@end

typedef struct { simd_float3 center,right,normal; } SignalFace;

static void SignalPlate(LCMeshBatch *batch,SignalFace face,NSInteger slot,const simd_float2 *points,int count,float depth) {
    for (int i=2;i<count;++i) {
        const simd_float2 triangle[] = {points[0],points[i-1],points[i]};
        for (int j=0;j<3;++j) {
            simd_float2 q = triangle[j];
            simd_float3 p = face.center+face.right*q.x+face.normal*depth+(simd_float3){0,q.y,0};
            [batch vertex:p normal:face.normal uv:q light:1];
        }
        [batch triangle:slot];
    }
}

static void SignalRect(LCMeshBatch *batch,SignalFace face,NSInteger slot,float x,float y,float w,float h,float depth) {
    simd_float2 points[] = {{x-w/2,y-h/2},{x+w/2,y-h/2},{x+w/2,y+h/2},{x-w/2,y+h/2}};
    SignalPlate(batch,face,slot,points,4,depth);
}

static void SignalDisc(LCMeshBatch *batch,SignalFace face,NSInteger slot,float x,float y,float radius,float depth,int count) {
    simd_float2 points[12];
    for (int i=0;i<count;++i) {
        float t = (float)i*2*M_PI/count;
        points[i] = (simd_float2){x+radius*cosf(t),y+radius*sinf(t)};
    }
    SignalPlate(batch,face,slot,points,count,depth);
}

static void SignalBody(LCMeshBatch *batch,SignalFace face,float w,float d,float h) {
    SignalRect(batch,face,41,0,0,w,h,d+.001f);
    SignalFace back = {face.center,-face.right,-face.normal};
    SignalRect(batch,back,41,0,0,w,h,d+.001f);
    simd_float2 corners[] = {{-w/2,d},{w/2,d},{w/2,-d},{-w/2,-d}};
    for (int i=0;i<4;++i) {
        simd_float2 a = corners[(i+3)%4], b = corners[i];
        simd_float3 n = simd_normalize(face.right*(a.y-b.y)+face.normal*(b.x-a.x));
        simd_float3 pa = face.center+face.right*a.x+face.normal*a.y, pb = face.center+face.right*b.x+face.normal*b.y;
        simd_float3 y = {0,h/2,0};
        [batch vertex:pa-y normal:n uv:(simd_float2){a.x,-h/2} light:1];
        [batch vertex:pb-y normal:n uv:(simd_float2){b.x,-h/2} light:1];
        [batch vertex:pb+y normal:n uv:(simd_float2){b.x,h/2} light:1];
        [batch vertex:pa+y normal:n uv:(simd_float2){a.x,h/2} light:1];
        [batch quad:41];
    }
}

static void SignalHead(LCMeshBatch *batch,LCCityMap *city,NSDictionary *head,NSInteger stage) {
    simd_float2 p = LCJSONRenderPoint(head[@"point"]), travel = LCJSONRenderPoint(head[@"travel"]);
    simd_float3 base = LCAtHeight(p,[city bed:p]), center = base+(simd_float3){0,stage<0 ? 2.15f : 3.25f,0};
    simd_float3 normal = LCAtHeight(-travel,0);
    SignalFace face = {center+normal*.25f,{-travel.y,0,travel.x},normal};
    LCRenderMember(batch,base-(simd_float3){0,.12f,0},center,.065f,11,NO);
    LCRenderMember(batch,center,center+normal*.18f,.055f,11,NO);
    if (stage<0) {
        SignalBody(batch,face,.66f,.125f,.54f);
        SignalRect(batch,face,LCMeshHand,-.13f,-.02f,.13f,.15f,.134f);
        for (int i=0;i<4;++i) SignalRect(batch,face,LCMeshHand,i*.034f-.18f,.11f,.023f,.12f,.134f);
        SignalDisc(batch,face,LCMeshWalk,.13f,.13f,.04f,.134f,8);
        SignalRect(batch,face,LCMeshWalk,.13f,.02f,.06f,.13f,.134f);
        for (int side=-1;side<=1;side+=2) {
            float x = .13f+.07f*side;
            const simd_float2 points[] = {{.11f,-.03f},{x-.02f,-.15f},{x+.02f,-.15f},{.15f,-.03f}};
            SignalPlate(batch,face,LCMeshWalk,points,4,.134f);
        }
    } else {
        SignalBody(batch,face,.46f,.13f,1.14f);
        for (int i=0;i<3;++i) {
            float y = .34f-i*.34f;
            SignalDisc(batch,face,42+i,0,y,.135f,.146f,12);
            const simd_float2 visor[] = {{-.15f,.14f},{-.15f,.32f},{.15f,.32f},{.15f,.14f}};
            for (int j=0;j<4;++j) {
                simd_float3 v = face.center+face.right*visor[j].x+face.normal*visor[j].y+(simd_float3){0,y+.15f,0};
                [batch vertex:v normal:(simd_float3){0,1,0} uv:visor[j] light:1];
            }
            [batch quad:41];
        }
    }
}

// Survey geometry is in global metres. Re-centre each landmark cell before
// attaching a SceneKit distance LOD, so the distance is to the actual
// bridge rather than the city origin.
static LCMesh *LCCenteredLandmark(LCMesh *mesh,simd_float3 origin) {
    NSMutableData *vertices=[mesh.vertices mutableCopy];
    for (NSUInteger i=0;i<vertices.length;i+=LCMeshStride) {
        float xyz[3];memcpy(xyz,(const uint8_t *)vertices.bytes+i,sizeof(xyz));
        for (int j=0;j<3;j++) xyz[j]-=origin[j];
        memcpy((uint8_t *)vertices.mutableBytes+i,xyz,sizeof(xyz));
    }
    return [[LCMesh alloc] initWithVertices:vertices colors:mesh.colors groups:mesh.groups];
}

static SCNNode *LCLandmarkNode(LCMesh *near,LCMesh *far,NSArray<SCNMaterial *> *palette) {
    simd_float3 low={INFINITY,INFINITY,INFINITY},high=-low;
    for (NSUInteger i=0;i<near.vertices.length;i+=LCMeshStride) {
        float xyz[3];memcpy(xyz,(const uint8_t *)near.vertices.bytes+i,sizeof(xyz));
        simd_float3 p={xyz[0],xyz[1],xyz[2]};low=simd_min(low,p);high=simd_max(high,p);
    }
    simd_float3 origin=(low+high)*.5f;
    SCNNode *node=LCSceneMeshNode(LCCenteredLandmark(near,origin),palette);
    node.name=@"CityMap:suspension-bridge";node.simdPosition=origin;
    if (far) {
        SCNGeometry *simplified=LCSceneMeshNode(LCCenteredLandmark(far,origin),palette).geometry;
        node.geometry.levelsOfDetail=@[[SCNLevelOfDetail levelOfDetailWithGeometry:simplified worldSpaceDistance:100]];
    }
    return node;
}

typedef struct { uint32_t baseRequests,detailRequests,housingRequests,cookedPrepares,cookedMounts,cookedRetirements,cookedInvalidations; } LCSectionWork;
@implementation LCCityScenery {
    LCCityMap *_city;
    LCCitySectionCatalogue *_sectionCatalogue;
    NSMutableDictionary<NSNumber *,LCCookedCitySection *> *_cookedOwners,*_preparedSections;
    NSMutableDictionary<NSNumber *,LCHousingCell *> *_replacementHousing;
    NSMutableSet<NSNumber *> *_failedSections;
    NSMutableData *_sectionWork;
    NSDictionary *_industrialHorizon,*_woodlandHorizon;
    NSArray<LCGarage *> *_garages;
    NSArray<SCNMaterial *> *_streetPalette,*_buildingPalette;
    NSMutableArray<LCSignalBank *> *_banks;
    NSMutableDictionary<NSNumber *,SCNNode *> *_loaded,*_close;
    NSMutableDictionary<NSNumber *,LCHousingCell *> *_housing;
    NSMutableDictionary<NSNumber *,LCBuildingDamage *> *_damage;
    NSMutableDictionary<NSNumber *,LCStreetJob *> *_streetJobs;
    NSMutableSet<NSNumber *> *_streetRequests;
    NSMutableDictionary<NSString *,SCNGeometry *> *_kit;
    NSMutableArray<LCHousingCell *> *_pending;
    NSOperationQueue *_streetQueue,*_housingQueue;
    SCNNode *_fragments,*_node;
    NSMutableArray<SCNNode *> *_tunnelLights;
    SCNMaterial *_streetLampLens;
    NSArray<SCNMaterial *> *_nightWindows,*_nightMarquees,*_skyReflection;
    NSMutableDictionary<NSValue *,SCNMaterial *> *_foliageFinishes;
    float _streetGlow,_foliageNight;
    simd_float3 _lastEye;
    simd_int2 _lastCell;
    BOOL _hasLastEye,_hasLastCell;
    NSInteger _seenHits;
}

- (SCNNode *)node { return _node; }
- (BOOL)buildingsReady { return _pending.count==0; }
- (LCSectionWork *)workForKey:(NSInteger)key {
    NSAssert(key>=0&&key<LCSurveyGridCount(_city.grid),@"Invalid section work key");return ((LCSectionWork *)_sectionWork.mutableBytes)+key;
}
- (NSDictionary *)sectionResidencyForKey:(NSInteger)key {
    LCSectionWork w=*[self workForKey:key];NSNumber *box=@(key);LCCookedCitySection *owner=_cookedOwners[box];LCHousingCell *housing=_housing[box];
    return @{@"key":box,@"catalogued":@([_sectionCatalogue variantForKey:key]!=nil),@"prepared":@(_preparedSections[box]!=nil),@"mounted":@(owner!=nil),@"nativeBaseRequests":@(w.baseRequests),@"nativeDetailRequests":@(w.detailRequests),@"nativeHousingRequests":@(w.housingRequests),@"cookedPrepares":@(w.cookedPrepares),@"cookedMounts":@(w.cookedMounts),@"cookedRetirements":@(w.cookedRetirements),@"cookedInvalidations":@(w.cookedInvalidations),@"sourceTriangles":@(owner.originalTriangles),@"selectedTriangles":@(owner.selectedTriangles),@"residualTriangles":@(owner.residualTriangles),@"levels":housing.levels?:@[],@"requested":housing.requested?:@[]};
}

- (instancetype)initWithCity:(LCCityMap *)city landCover:(id)landCover garages:(NSArray<LCGarage *> *)garages {
    return [self initWithCity:city landCover:landCover garages:garages sectionLoader:nil];
}
- (instancetype)initWithCity:(LCCityMap *)city landCover:(id)landCover garages:(NSArray<LCGarage *> *)garages sectionLoader:(id<WorldRenderLoaderV1>)sectionLoader {
    if (!(self = [super init])) return nil;
    _city = city;
    _sectionWork=[NSMutableData dataWithLength:LCSurveyGridCount(city.grid)*sizeof(LCSectionWork)];
    if(sectionLoader){NSError *sectionError=nil;_sectionCatalogue=[[LCCitySectionCatalogue alloc]initWithCity:city loader:sectionLoader error:&sectionError];if(sectionError)NSLog(@"City: cooked sections rejected; retaining native scenery: %@",sectionError.localizedDescription);}
    if(_sectionCatalogue){_cookedOwners=[NSMutableDictionary dictionary];_preparedSections=[NSMutableDictionary dictionary];_replacementHousing=[NSMutableDictionary dictionary];_failedSections=[NSMutableSet set];}
    NSDictionary *layout=LCReadCityJSON(city.directory,@"layout.json",nil);
    _industrialHorizon=LCIndustrialHorizonRecipe(layout[@"industrialHorizon"],city.low,city.high);
    _woodlandHorizon=LCWoodlandHorizonRecipe(layout[@"woodlandHorizon"],city.low,city.high);
    _garages = garages;
    _node = [SCNNode node];
    _node.name = @"City";
    _loaded = [NSMutableDictionary dictionary];
    _close = [NSMutableDictionary dictionary];
    _housing = [NSMutableDictionary dictionary];
    _damage = [NSMutableDictionary dictionary];
    _streetJobs = [NSMutableDictionary dictionary];
    _streetRequests = [NSMutableSet set];
    _kit = [NSMutableDictionary dictionary];
    _foliageFinishes=[NSMutableDictionary dictionary];
    _pending = [NSMutableArray array];
    _banks = [NSMutableArray array];
    _streetQueue = [NSOperationQueue new];
    _housingQueue = [NSOperationQueue new];
    _streetQueue.maxConcurrentOperationCount = _housingQueue.maxConcurrentOperationCount = 2;
    NSMutableArray *materials = LCCityPalette(city,landCover);
    _palette = [materials copy];
    _buildingPalette = LCBuildingLightPalette(_palette,city);
    _vehicleOcclusion = [LCVehicleOcclusion new];
    NSMutableArray *ground = [@[@0,@1,@2,@3,@9,@10,@(LCMeshPavers),@(LCMeshCycleway),@(LCMeshBikeLane),@46,@47,@48,
        @(LCMeshGroundConcrete),@(LCMeshYellowPaint),@(LCMeshWarning),@(LCMeshSoil),
        @(LCMeshManholeA),@(LCMeshManholeB),@(LCMeshStormDrain),@(LCMeshYardRepair),@(LCMeshYardDust),
        @(LCMeshYardWhitePaint),@(LCMeshYardYellowPaint)] mutableCopy];
    for (NSInteger slot=LCMeshPaverWalk;slot<=LCMeshSand;++slot) [ground addObject:@(slot)];
    [_vehicleOcclusion bind:materials slots:ground];
    _streetPalette = materials;
    NSMutableSet *windows=[NSMutableSet set],*marquees=[NSMutableSet set],*glass=[NSMutableSet set];
    for (NSArray<SCNMaterial *> *palette in @[_streetPalette,_buildingPalette]) for (SCNMaterial *material in palette) {
        if ([material.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"nightWindows"]) [windows addObject:material];
        if ([material.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"nightMarquee"]) [marquees addObject:material];
        if ([material.shaderModifiers[SCNShaderModifierEntryPointFragment] containsString:@"skyReflection"]) [glass addObject:material];
    }
    _nightWindows=windows.allObjects;_nightMarquees=marquees.allObjects;_skyReflection=glass.allObjects;
    [self installSignals];
    return self;
}

- (void)dealloc {
    [_streetQueue cancelAllOperations];
    [_housingQueue cancelAllOperations];
}

- (void)installSignals {
    [_city.signals enumerateObjectsUsingBlock:^(NSDictionary *junction, NSUInteger index, BOOL *stop) {
        NSMutableDictionary<NSNumber *,NSMutableArray *> *headsByStage = [NSMutableDictionary dictionary];
        for (NSDictionary *head in junction[@"heads"]) {
            NSNumber *key = head[@"stage"];
            if (!headsByStage[key]) headsByStage[key] = [NSMutableArray array];
            [headsByStage[key] addObject:head];
        }
        [headsByStage enumerateKeysAndObjectsUsingBlock:^(NSNumber *stage, NSArray *heads,BOOL *stopStages) {
            LCMeshBatch *batch = [LCMeshBatch new];
            for (NSDictionary *head in heads) SignalHead(batch,self->_city,head,stage.integerValue);
            LCSignalBank *bank = [LCSignalBank new];
            bank.cycle = [self->_city signalCycle:index];
            bank.stage = stage.integerValue;
            bank.shown = -1;
            NSMutableArray *palette = [self->_streetPalette mutableCopy];
            NSMutableDictionary *lamps = [NSMutableDictionary dictionary];
            NSArray *slots = bank.stage<0 ? @[@(LCMeshHand),@(LCMeshWalk)] : @[@42,@43,@44];
            NSArray *aspects = bank.stage<0 ? @[@(LCSignalRed),@(LCSignalWalk)] : @[@(LCSignalRed),@(LCSignalAmber),@(LCSignalGreen)];
            for (NSUInteger i=0;i<slots.count;++i) {
                SCNMaterial *bulb = LCCityMaterial(0x343a3f,YES);
                palette[[slots[i] unsignedIntegerValue]] = bulb;
                lamps[aspects[i]] = bulb;
            }
            bank.lamps = lamps;
            [self->_banks addObject:bank];
            LCMesh *mesh = batch.mesh;
            if (mesh) [self->_node addChildNode:LCSceneMeshNode(mesh,palette)];
        }];
    }];
    [self updateSignals:0];
}

- (void)updateSignals:(float)time {
    static const uint32_t colors[] = {0xff2519,0xff9010,0x00ff79,0x36ff92};
    for (LCSignalBank *bank in _banks) {
        LCSignalAspect aspect = LCSignalAspectAt(bank.cycle,bank.stage,time);
        if (bank.shown==aspect) continue;
        bank.shown = aspect;
        [bank.lamps enumerateKeysAndObjectsUsingBlock:^(NSNumber *key,SCNMaterial *lens,BOOL *stop) {
            BOOL on = key.integerValue==aspect;
            lens.diffuse.contents = LCCityPaint(on ? colors[aspect] : 0x343a3f,1);
            lens.emission.contents = LCCityPaint(on ? colors[aspect] : 0,1);
        }];
    }
}

- (void)prepareStreet:(NSInteger)key detail:(BOOL)detail {
    NSNumber *request = @(2*key+detail);
    [_streetRequests addObject:request];
    if (_streetJobs[request]) return;
    LCSectionWork *work=[self workForKey:key];if(detail)work->detailRequests++;else work->baseRequests++;
    LCStreetJob *job = [LCStreetJob new];
    job.city = _city;
    job.key = key;
    job.detail = detail;
    _streetJobs[request] = job;
    [_streetQueue addOperation:job];
}

- (LCMesh *)takeStreet:(NSInteger)key detail:(BOOL)detail {
    NSNumber *request = @(2*key+detail);
    LCStreetJob *job = _streetJobs[request];
    [_streetJobs removeObjectForKey:request];
    if (job.finished) {
        NSAssert(!job.error,@"Invalid map cell %@: %@",@(key),job.error);
        return job.mesh;
    }
    [job cancel];
    LCSectionWork *work=[self workForKey:key];if(detail)work->detailRequests++;else work->baseRequests++;
    NSError *error;
    LCMesh *mesh = [_city terrainMesh:key detail:detail error:&error];
    NSAssert(!error,@"Invalid map cell %@: %@",@(key),error);
    return mesh;
}

// Only the two photo leaf finishes receive the clock. Each scene shares
// its own materials across nine species/variants and both LODs, never
// mutating PlantKit's globally cached day art for other scenes.
- (SCNGeometry *)foliageCopy:(SCNGeometry *)source {
    SCNGeometry *copy=[source copy];
    NSMutableArray *materials=[source.materials mutableCopy];
    for (NSUInteger i=0;i<materials.count;i++) {
        SCNMaterial *base=materials[i];
        if (![base.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"nightFoliage"]) continue;
        NSValue *key=[NSValue valueWithNonretainedObject:base];
        SCNMaterial *material=_foliageFinishes[key];
        if (!material) {
            material=[base copy];[material setValue:@(_foliageNight) forKey:@"nightFoliage"];
            _foliageFinishes[key]=material;
        }
        materials[i]=material;
    }
    copy.materials=materials;
    return copy;
}
- (SCNGeometry *)scenePlant:(NSUInteger)variant bush:(BOOL)bush {
    NSString *key=[NSString stringWithFormat:@"plant:%d:%lu",bush,(unsigned long)variant];
    SCNGeometry *model=_kit[key];
    if (model) return model;
    SCNGeometry *source=bush ? LCStreetBush(_city.roots,variant) : LCStreetTree(_city.roots,variant);
    model=[self foliageCopy:source];
    NSMutableArray *levels=[NSMutableArray array];
    for (SCNLevelOfDetail *lod in source.levelsOfDetail) if (lod.geometry)
        [levels addObject:[SCNLevelOfDetail levelOfDetailWithGeometry:[self foliageCopy:lod.geometry] worldSpaceDistance:lod.worldSpaceDistance]];
    model.levelsOfDetail=levels;_kit[key]=model;return model;
}

// Broad industrial landmarks belong to every visible terrain cell, not
// just the close street-furniture ring. Their own distant meshes preserve
// the silhouette when approaching the industrial district by road.
- (void)industrialLandmarks:(NSInteger)key parent:(SCNNode *)parent {
    for (LCFixture *f in [_city fixturesForKey:key]) {
        if (f.kind!=LCFixtureDecoration || ![f.decorationName hasPrefix:@"industrial"]) continue;
        SCNGeometry *model=_kit[f.decorationName];
        if (!model) {
            model=LCStreetProp(_city.roots,f.decorationName);
            _kit[f.decorationName]=model;
        }
        SCNNode *node=[SCNNode nodeWithGeometry:model];
        node.name=@"CityMap:industrial-landmark";
        node.simdPosition=f.position;
        node.eulerAngles=SCNVector3Make(0,f.yaw,0);
        node.simdScale=(simd_float3){f.scale,f.scale,f.scale};
        [parent addChildNode:node];
    }
}

- (void)fixtures:(NSInteger)key parent:(SCNNode *)parent {
    NSArray *names = @[@"lamp",@"bin",@"bench",@"hydrant",@"meter",@"news",@"tree",@"post",@"stop",@"phone",@"palm",@"bollard",@"shelter",
                      @"parasol",@"lounger",@"loungerRaised",@"picnicTable",@"lifeRing",@"pierLight",
                      @"crate",@"pierBench",@"pierBin",@"launchPier",@"linerPier",@"container",@"gantry"];
    LCMeshBatch *furniture = [LCMeshBatch new], *shelterGlass = [LCMeshBatch new];
    NSArray<LCFixture *> *fixtures = [[_city fixturesForKey:key] arrayByAddingObjectsFromArray:[_city streetlightsForKey:key]];
    for (LCFixture *fixture in fixtures) {
        LCFixtureKind kind = fixture.kind;
        if (kind==LCFixturePost || (kind==LCFixtureDecoration && [fixture.decorationName hasPrefix:@"industrial"])) continue;
        if (kind==LCFixtureBollard) {
            LCRenderMember(furniture,fixture.position,fixture.position+(simd_float3){0,.9f,0},.1f*fixture.scale,7,YES);
            continue;
        }
        if(kind==LCFixtureStop || kind==LCFixtureShelter)TransitPrint(furniture,fixture);
        if (kind==LCFixtureShelter) {
            StreetShelter(furniture,shelterGlass,fixture);
            continue;
        }
        if (kind==LCFixtureBench && fixture.seatFinish>=0) {
            StreetBench(furniture,fixture);
            continue;
        }
        SCNGeometry *model;
        if (kind==LCFixtureBush) {
            model=[self scenePlant:fixture.treeModel bush:YES];
        } else if (kind==LCFixtureTree || kind==LCFixturePalm) {
            model = [self scenePlant:fixture.treeModel+(kind==LCFixturePalm ? 3 : 0) bush:NO];
        } else {
            NSString *lamp=LCStreetLampModel(fixture);
            NSString *name = lamp ?: (
                kind==LCFixtureContainer ? [NSString stringWithFormat:@"container%ld",(long)fixture.containerVariant] :
                kind==LCFixtureDecoration ? fixture.decorationName : names[kind]);
            model = _kit[name];
            if (!model) {
                model=LCStreetProp(_city.roots,name);
                if (lamp) [self prepareStreetLamp:model];
                _kit[name]=model;
            }
        }
        SCNNode *node = [SCNNode nodeWithGeometry:model];
        node.simdPosition = fixture.position;
        node.eulerAngles = SCNVector3Make(0,fixture.yaw,0);
        float s = fixture.scale;
        node.simdScale = (simd_float3){s,s,s};
        if (kind==LCFixtureDecoration && [fixture.decorationName isEqual:@"stonePlanter"]) {
            // Two shared low-poly shrub crowns sit inside the existing trough.
            // Their roots and collider remain part of the one planted fixture.
            NSUInteger choice=(NSUInteger)fabsf(fixture.position.x*17+fixture.position.z*31)%3;
            for (int i=0;i<2;++i) {
                SCNNode *plant=[SCNNode nodeWithGeometry:[self scenePlant:(choice+i)%3 bush:YES]];
                plant.simdPosition=(simd_float3){i ? .33f : -.33f,.49f,0};
                plant.simdScale=(simd_float3){.45f,.45f,.44f};
                [node addChildNode:plant];
            }
        }
        [parent addChildNode:node];
    }
    LCMesh *mesh = furniture.mesh;
    if (mesh) [parent addChildNode:LCSceneMeshNode(mesh,_palette)];
    if (shelterGlass.mesh) {
        SCNNode *panes=LCSceneMeshNode(shelterGlass.mesh,_palette);
        panes.castsShadow=NO;
        [parent addChildNode:panes];
    }
}

- (void)prepareStreetLamp:(SCNGeometry *)model {
    NSMutableArray<SCNGeometry *> *levels=[NSMutableArray arrayWithObject:model];
    for (SCNLevelOfDetail *lod in model.levelsOfDetail) if (lod.geometry) [levels addObject:lod.geometry];
    for (SCNGeometry *mesh in levels) {
        NSMutableArray<SCNMaterial *> *materials=[mesh.materials mutableCopy];
        for (NSUInteger i=0;i<materials.count;i++) if ([materials[i].name isEqualToString:@"lampLens"]) {
            // Scene-local shared lens, instead of mutating the global HPR
            // material cache (other review worlds may have another clock).
            if (!_streetLampLens) {
                _streetLampLens=[materials[i] copy];_streetLampLens.emission.intensity=_streetGlow;
            }
            materials[i]=_streetLampLens;
        }
        mesh.materials=materials;
    }
}

- (void)updateNight:(float)street reflection:(float)reflection windows:(float)windows {
    _streetGlow=1.15f*street;
    _foliageNight=street;
    for (SCNMaterial *material in _foliageFinishes.allValues) [material setValue:@(street) forKey:@"nightFoliage"];
    _streetLampLens.emission.intensity=_streetGlow;
    for (SCNMaterial *material in _nightWindows) [material setValue:@(windows) forKey:@"nightWindows"];
    for (SCNMaterial *material in _nightMarquees) [material setValue:@(street) forKey:@"nightMarquee"];
    for (SCNMaterial *material in _skyReflection) [material setValue:@(reflection) forKey:@"skyReflection"];
}

- (LCHousingCell *)initialHousing:(NSNumber *)key eye:(simd_float3)eye {
    NSError *error=nil;NSArray *plans=[_city.architecture residentPlansForKey:key.integerValue error:&error];
    NSAssert(!error,@"Invalid building plans for cell %@: %@",key,error);if(!plans.count)return nil;
    LCHousingCell *cell=[LCHousingCell new];cell.key=key.integerValue;cell.plans=plans;
    NSMutableArray *initial=[NSMutableArray arrayWithCapacity:plans.count];for(NSUInteger i=0;i<plans.count;++i)[initial addObject:@(LCBuildingDetailSkyline)];
    cell.requested=initial;[cell measure:eye];cell.levels=[cell.requested containsObject:@(LCBuildingDetailClose)]?cell.requested:initial;return cell;
}
- (void)loadHousing:(LCHousingCell *)cell parent:(SCNNode *)parent cooked:(LCCookedCitySection *)owner {
    if(!cell)return;NSNumber *key=@(cell.key);LCBuildingDamage *damage=[_city damageForKey:cell.key];if(damage)_damage[key]=[damage copy];
    if(owner){NSAssert(!damage&&[owner.variant matchesPlans:cell.plans levels:cell.levels],@"Cooked housing changed before installation");cell.node=owner.buildings;}
    else{cell.node=SCNNode.node;cell.node.name=@"CityMap:buildings";[self workForKey:cell.key]->housingRequests++;[cell install:LCBuildingGenerate(cell.plans,cell.levels,damage,_garages) palette:_buildingPalette];}
    [parent addChildNode:cell.node];_housing[key]=cell;_hasLastEye=NO;
}

- (void)updateGlass:(float)time {
    NSInteger hits = _city.windowHitCount;
    if (hits!=_seenHits) {
        _seenHits = hits;
        for (NSNumber *key in _housing) {
            LCBuildingDamage *current = [_city damageForKey:key.integerValue];
            LCBuildingDamage *previous = _damage[key];
            if (current==previous || [current isEqual:previous]) continue;
            _damage[key] = [current copy];
            LCHousingCell *cell = _housing[key];
            [cell.job cancel];
            cell.job = nil;
            cell.dirty = YES;
            _hasLastEye = NO;
        }
    }
    [_fragments removeFromParentNode];
    _fragments = nil;
    if (!hits || time-[_city windowHitTime:hits-1]>=.9f) return;
    LCMesh *debris = [_city debrisAt:time];
    if (debris) {
        _fragments = LCSceneMeshNode(debris,_palette);
        _fragments.castsShadow = NO;
        [_node addChildNode:_fragments];
    }
}

// Discard complete presentation ownership, not the authoritative map, plans,
// collision or damage. Cancel obsolete uploads before another variant mounts.
- (void)cancelStreetForKey:(NSInteger)key {
    for(NSInteger detail=0;detail<=1;++detail){NSNumber *request=@(2*key+detail);[_streetJobs[request] cancel];[_streetJobs removeObjectForKey:request];[_streetRequests removeObject:request];}
}
- (void)detachCell:(NSNumber *)key {
    [_close[key] removeFromParentNode];[_close removeObjectForKey:key];
    LCHousingCell *housing=_housing[key];[housing.job cancel];if(housing)[_pending removeObjectIdenticalTo:housing];
    [_housing removeObjectForKey:key];[_damage removeObjectForKey:key];
    // The container can survive in the renderer's prior presentation graph.
    // Explicitly detach the complete cooked owner's own subtrees before
    // dropping the container, so that obsolete provider children do not stay
    // retained merely because SceneKit still holds the old parent node.
    LCCookedCitySection *owner=_cookedOwners[key];
    if(owner){[owner.renderer.node removeFromParentNode];[owner.buildings removeFromParentNode];[owner.detail removeFromParentNode];[_cookedOwners removeObjectForKey:key];[self workForKey:key.integerValue]->cookedRetirements++;}
    [_loaded[key] removeFromParentNode];[_loaded removeObjectForKey:key];
    _hasLastEye=NO;
}
- (LCCookedCitySection *)prepareSection:(NSNumber *)key {
    if(!_sectionCatalogue||[_failedSections containsObject:key]||[_city damageForKey:key.integerValue])return nil;
    LCCookedCitySection *owner=_preparedSections[key];if(owner)return owner;
    LCCitySectionVariant *variant=[_sectionCatalogue variantForKey:key.integerValue];if(!variant)return nil;
    NSError *error=nil;owner=[_sectionCatalogue prepare:variant streetPalette:_streetPalette buildingPalette:_buildingPalette error:&error];
    if(!owner){[_failedSections addObject:key];NSLog(@"City: section %@ rejected; retaining native scenery: %@",key,error.localizedDescription);return nil;}
    _preparedSections[key]=owner;[self workForKey:key.integerValue]->cookedPrepares++;return owner;
}
- (LCHousingCell *)replacementFor:(LCHousingCell *)old levels:(NSArray<NSNumber *> *)levels {
    if(!old)return nil;LCHousingCell *cell=[LCHousingCell new];cell.key=old.key;cell.plans=old.plans;cell.requested=levels;cell.levels=levels;cell.distance=old.distance;return cell;
}
- (void)replaceCell:(NSNumber *)key housing:(LCHousingCell *)replacement {
    if(replacement)_replacementHousing[key]=replacement;
    [self cancelStreetForKey:key.integerValue];[self detachCell:key];_hasLastCell=NO;
}
- (BOOL)reconcileSectionLOD:(simd_float3)eye {
    if(!_sectionCatalogue)return NO;BOOL changed=NO;simd_int2 center=[_city cell:eye.xz];LCSurveyGrid grid=_city.grid;
    for(NSNumber *key in _sectionCatalogue.keys)@autoreleasepool{
        LCHousingCell *housing=_housing[key];if(!housing)continue;NSInteger n=key.integerValue;
        LCCityStreamDemand demand=LCCityStreamDemandAt((simd_int2){(int)(n%grid.columns-center.x),(int)(n/grid.columns-center.y)});
        if(!(demand&LCStreamDetail))continue;
        LCCitySectionVariant *variant=[_sectionCatalogue variantForKey:n];BOOL compatible=![_city damageForKey:n]&&[variant matchesPlans:housing.plans levels:housing.requested];
        if(_cookedOwners[key]){
            if(compatible)continue;
            [_preparedSections removeObjectForKey:key];[self workForKey:n]->cookedInvalidations++;[self replaceCell:key housing:[self replacementFor:housing levels:housing.requested]];changed=YES;
        }else if(compatible&&[self prepareSection:key]){
            // Prepare the entire compatible asset off the scene, then retire
            // the obsolete native variant before publishing the replacement.
            [self replaceCell:key housing:[self replacementFor:housing levels:housing.requested]];changed=YES;
        }
    }return changed;
}
- (void)updateHousing:(simd_float3)eye {
    if (!_hasLastEye || simd_distance_squared(_lastEye,eye)>=16) {
        _lastEye = eye;
        _hasLastEye = YES;
        for(LCHousingCell *cell in _housing.allValues)[cell measure:eye];
        // Use the ordinary measured LOD/hysteresis before scheduling native
        // geometry. A cooked owner is never overwritten by a partial job.
        if([self reconcileSectionLOD:eye]){[self updateEye:eye];_lastEye=eye;_hasLastEye=YES;for(LCHousingCell *cell in _housing.allValues)[cell measure:eye];}
        [_pending removeAllObjects];
        for (LCHousingCell *cell in _housing.allValues) {
            if (cell.dirty || ![cell.requested isEqual:cell.levels] || cell.job) [_pending addObject:cell];
        }
        [_pending sortUsingComparator:^NSComparisonResult(LCHousingCell *a,LCHousingCell *b) {
            return a.distance<b.distance ? NSOrderedAscending : a.distance>b.distance ? NSOrderedDescending : NSOrderedSame;
        }];
    }
    unsigned uploads = 0;
    for (LCHousingCell *cell in _pending) {
        LCHousingJob *job = cell.job;
        if (job) {
            if (!job.finished) continue;
            cell.job = nil;
            if (job.geometry && [job.levels isEqual:cell.requested]) {
                [cell install:job.geometry palette:_buildingPalette];
                cell.levels = job.levels;
                cell.dirty = NO;
                if (++uploads==2) break;
            }
        }
        if ((cell.dirty || ![cell.levels isEqual:cell.requested]) && _housingQueue.operationCount<2) {
            NSAssert(!_cookedOwners[@(cell.key)],@"Cooked variant must be retired before native geometry work");
            [self workForKey:cell.key]->housingRequests++;
            job = [LCHousingJob new];
            job.plans = cell.plans;
            job.levels = cell.requested;
            job.broken = [_city damageForKey:cell.key];
            job.garages = _garages;
            cell.job = job;
            [_housingQueue addOperation:job];
        }
    }
    NSIndexSet *finished = [_pending indexesOfObjectsPassingTest:^BOOL(LCHousingCell *cell,NSUInteger index,BOOL *stop) {
        return !cell.dirty && !cell.job && [cell.levels isEqual:cell.requested];
    }];
    [_pending removeObjectsAtIndexes:finished];
}

- (void)updateEye:(simd_float3)eye {
    simd_int2 center = [_city cell:eye.xz];
    if (_hasLastCell && simd_all(center==_lastCell)) return;
    _lastCell = center;
    _hasLastCell = YES;
    LCSurveyGrid grid = _city.grid;
    NSMutableSet *visible=[NSMutableSet set],*detailed=[NSMutableSet set],*usefulJobs=[NSMutableSet set];
    typedef struct { NSInteger key,x,z; LCCityStreamDemand demand; } StreamCell;
    StreamCell cells[15*15];NSUInteger count=0;
    for (NSInteger x=MAX(0,center.x-7);x<MIN(grid.columns,center.x+8);++x) {
        for (NSInteger z=MAX(0,center.y-7);z<MIN(grid.rows,center.y+8);++z) {
            LCCityStreamDemand demand=LCCityStreamDemandAt((simd_int2){(int)(x-center.x),(int)(z-center.y)});
            if(!demand)continue;
            NSInteger key=LCSurveyGridKey(grid,x,z);NSNumber *box=@(key);
            cells[count++]=(StreamCell){key,x,z,demand};
            if(demand&LCStreamBase)[visible addObject:box];
            if(demand&LCStreamDetail)[detailed addObject:box];
            if(demand&(LCStreamBase|LCStreamPrefetchBase))[usefulJobs addObject:@(2*key)];
            if(demand&(LCStreamDetail|LCStreamPrefetchDetail))[usefulJobs addObject:@(2*key+1)];
        }
    }
    // Detach the old out-of-window geometry and cancel obsolete work before
    // generating the next ring. No old+new mesh crest on camera jumps, and
    // no discarded cell kept alive by the LOD upload queue. This is purely
    // presentation residency: the city survey and collision remain available.
    for(NSNumber *request in _streetJobs.allKeys) {
        if([usefulJobs containsObject:request])continue;
        [_streetJobs[request] cancel];
        [_streetJobs removeObjectForKey:request];
    }
    if(_sectionCatalogue){
        for(NSNumber *key in _preparedSections.allKeys){NSInteger n=key.integerValue;LCCityStreamDemand demand=LCCityStreamDemandAt((simd_int2){(int)(n%grid.columns-center.x),(int)(n/grid.columns-center.y)});if(!(demand&(LCStreamDetail|LCStreamPrefetchDetail))||[_city damageForKey:n])[_preparedSections removeObjectForKey:key];}
        for(NSNumber *key in _cookedOwners.allKeys){if(![visible containsObject:key]||[detailed containsObject:key])continue;LCHousingCell *old=_housing[key];NSArray *levels=old?LCMeasuredLevels(old.plans,old.requested,eye,NULL):nil;[self workForKey:key.integerValue]->cookedInvalidations++;[self replaceCell:key housing:[self replacementFor:old levels:levels]];}
        // Reconciled demand is this same update; do not rebuild the ring again.
        _hasLastCell=YES;
    }
    for(NSNumber *key in _close.allKeys) {
        if([detailed containsObject:key])continue;
        [_close[key] removeFromParentNode];
        [_close removeObjectForKey:key];
    }
    for(NSNumber *key in _loaded.allKeys) {
        if([visible containsObject:key])continue;
        [self detachCell:key];
    }
    // Preserve the original ordered demand/prefetch requests. The synchronous
    // path still installs every required cell (a missing prefetch is a rebuild,
    // never a hole). Completed outputs retain their geometry, temporary
    // decoding/building/SceneKit objects end at this one-cell boundary.
    for (NSUInteger i=0;i<count;++i) {
        @autoreleasepool {
            StreamCell cell=cells[i];NSInteger key=cell.key,x=cell.x,z=cell.z;NSNumber *box=@(key);
            if(!(cell.demand&LCStreamBase)) {
                if(cell.demand&LCStreamPrefetchBase)[self prepareStreet:key detail:NO];
                continue;
            }
            SCNNode *terrain = _loaded[box];LCCookedCitySection *owner=_cookedOwners[box];
            if (!terrain) {
                // The normal native path is unchanged when there is no compatible
                // section catalogue. A complete cooked variant starts before any
                // source terrain or building mesh is requested or generated.
                LCHousingCell *housing=_replacementHousing[box];
                LCCitySectionVariant *variant=[_sectionCatalogue variantForKey:key];
                if(variant&&(cell.demand&LCStreamDetail)&&![_city damageForKey:key]){
                    if(!housing)housing=[self initialHousing:box eye:eye];
                    if(housing&&[housing.levels isEqual:housing.requested]&&[variant matchesPlans:housing.plans levels:housing.levels])owner=[self prepareSection:box];
                }
                LCMesh *base=nil;
                if(owner){[self cancelStreetForKey:key];[_preparedSections removeObjectForKey:box];terrain=owner.terrain;_cookedOwners[box]=owner;[self workForKey:key]->cookedMounts++;}
                else{base=[self takeStreet:key detail:NO];NSAssert(base,@"Missing ground geometry for cell %@",box);terrain=LCSceneMeshNode(base,_streetPalette);terrain.name=@"CityMap:terrain";}
                if (x==0 || z==0 || x+1==grid.columns || z+1==grid.rows) {
                    LCMesh *horizon=LCCoastHorizon(base,_city.low,_city.high);
                    if (horizon) {
                        SCNNode *sea=LCSceneMeshNode(horizon,_streetPalette);
                        sea.name=@"CityMap:sea-horizon"; sea.castsShadow=NO;
                        [terrain addChildNode:sea];
                    }
                    LCMesh *land=LCWoodlandLandHorizon(base,_city.low,_city.high,_industrialHorizon,_woodlandHorizon);
                    if (land) {
                        SCNNode *outside=LCSceneMeshNode(land,_streetPalette);
                        outside.name=@"CityMap:land-horizon";outside.castsShadow=NO;
                        [terrain addChildNode:outside];
                    }
                    // Explicit far-only broadleaf kit; all roots lie on
                    // the sampled visual extension beyond the actual map.
                    for(NSArray *row in LCWoodlandHorizonTrees(base,land,_city.low,_city.high,_woodlandHorizon)){
                        SCNGeometry *far=[self scenePlant:[row[4] unsignedIntegerValue] bush:NO].levelsOfDetail.firstObject.geometry;
                        if(!far)continue;
                        SCNNode *plant=[SCNNode nodeWithGeometry:far];
                        plant.name=@"CityMap:woodland-horizon";plant.castsShadow=NO;
                        plant.simdPosition=(simd_float3){[row[0] floatValue],[row[1] floatValue],[row[2] floatValue]};
                        float scale=[row[3] floatValue];plant.simdScale=(simd_float3){scale,scale,scale};
                        plant.eulerAngles=SCNVector3Make(0,[row[5] floatValue],0);
                        [terrain addChildNode:plant];
                    }
                    LCMesh *industry=LCIndustrialHorizonBuildings(base,_city.low,_city.high,_industrialHorizon);
                    if (industry) {
                        SCNNode *sheds=LCSceneMeshNode(industry,_streetPalette);
                        sheds.name=@"CityMap:industrial-horizon";sheds.castsShadow=NO;
                        [terrain addChildNode:sheds];
                    }
                }
                terrain.castsShadow = NO;
                LCMesh *bridges = [_city bridgeGeometry:key];
                if (bridges) {
                    SCNNode *spans = LCSceneMeshNode(bridges,_streetPalette);
                    spans.name = @"CityMap:bridges";
                    [terrain addChildNode:spans];
                }
                LCMesh *landmark=[_city landmarkBridgeGeometry:key detail:YES];
                if (landmark) [terrain addChildNode:LCLandmarkNode(landmark,[_city landmarkBridgeGeometry:key detail:NO],_streetPalette)];
                [self industrialLandmarks:key parent:terrain];
                if(!housing)housing=[self initialHousing:box eye:eye];
                [self loadHousing:housing parent:terrain cooked:owner];[_replacementHousing removeObjectForKey:box];
                [_node addChildNode:terrain];
                _loaded[box] = terrain;
            }
            if(!(cell.demand&LCStreamDetail)) {
                if(cell.demand&LCStreamPrefetchDetail){if(![self prepareSection:box])[self prepareStreet:key detail:YES];}
                continue;
            }
            if (!_close[box]) {
                SCNNode *node = [SCNNode node];
                if(owner){if(owner.detail)[node addChildNode:owner.detail];}
                else{LCMesh *controls=[self takeStreet:key detail:YES];if(controls)[node addChildNode:LCSceneMeshNode(controls,_streetPalette)];}
                [self fixtures:key parent:node];
                node.name = @"CityMap:fixtures";
                [terrain addChildNode:node];
                _close[box] = node;
            }
        }
    }
    for (NSNumber *key in _streetJobs.allKeys) {
        if ([_streetRequests containsObject:key]) continue;
        [_streetJobs[key] cancel];
        [_streetJobs removeObjectForKey:key];
    }
    [_streetRequests removeAllObjects];
    NSAssert(!_replacementHousing.count,@"Compatible section replacement missed its actual demand cell");
}

- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    simd_float3 eye = [_node simdConvertPosition:(simd_float3){0} fromNode:camera];
    [self updateTunnelLights:eye];
    [self updateGlass:(float)time];
    [self updateEye:eye];
    [self updateHousing:eye];
    for(LCCookedCitySection *owner in _cookedOwners.allValues)if([owner.renderer respondsToSelector:@selector(updateForCamera:viewport:time:)])[owner.renderer updateForCamera:camera viewport:viewport time:time];
}

- (void)updateTunnelLights:(simd_float3)eye {
    NSData *lamps=[_city tunnelLightsNear:eye];
    NSUInteger count=MIN((NSUInteger)4,lamps.length/sizeof(simd_float3));
    if (count && !_tunnelLights) _tunnelLights=[NSMutableArray arrayWithCapacity:4];
    while (_tunnelLights.count<count) {
        SCNNode *node=[SCNNode node];node.name=@"CityMap:tunnel-light";
        SCNLight *light=[SCNLight light];light.type=SCNLightTypeOmni;
        light.color=LCCityPaint(0xffedcf,1);light.castsShadow=NO;
        light.attenuationStartDistance=1.5f;light.attenuationEndDistance=15.f;
        light.attenuationFalloffExponent=1.45f;
        node.light=light;[_node addChildNode:node];[_tunnelLights addObject:node];
    }
    const simd_float3 *positions=lamps.bytes;
    for (NSUInteger i=0;i<_tunnelLights.count;i++) {
        SCNNode *node=_tunnelLights[i];BOOL active=i<count;
        node.hidden=!active;node.light.intensity=active?620:0;
        if (active) node.simdPosition=positions[i];
    }
}
@end
