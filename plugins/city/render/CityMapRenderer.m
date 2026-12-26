#import "CityRender.h"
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
@property(nonatomic) BOOL keepBoundaryMesh;
@property(nonatomic,strong) LCMesh *mesh;
@property(nonatomic,strong) LCPreparedSceneMesh *prepared;
@property(nonatomic,strong) NSError *error;
@end
@implementation LCStreetJob
- (void)main {
    @autoreleasepool {
        if (self.cancelled) return;
        NSError *error;
        LCMesh *mesh = [_city terrainMesh:_key detail:_detail error:&error];
        if (self.cancelled) return;
        // The coastal extension inspects the full CPU triangle stream only
        // for outer base cells. Other cells publish their final index width.
        if (_keepBoundaryMesh) self.mesh = mesh;
        else if (mesh) self.prepared = [[LCPreparedSceneMesh alloc] initWithMesh:mesh];
        self.error = error;
    }
}
@end

@interface LCHousingJob : NSOperation
@property(nonatomic,strong) NSArray<LCRegionalBuilding *> *plans;
@property(nonatomic,strong) NSArray<NSNumber *> *levels;
@property(nonatomic,strong) NSArray<LCGarage *> *garages;
@property(nonatomic,strong) LCBuildingDamage *broken;
@property(nonatomic,strong) LCPreparedSceneBuilding *geometry;
@end
@implementation LCHousingJob
- (void)main {
    @autoreleasepool {
        if (self.cancelled) return;
        LCBuildingOutput *output = LCBuildingGenerate(_plans,_levels,_broken,_garages);
        if (!self.cancelled) self.geometry = [[LCPreparedSceneBuilding alloc] initWithOutput:output];
    }
}
@end

@interface LCHousingCell : NSObject
@property(nonatomic) NSInteger key;
@property(nonatomic,strong) SCNNode *node;
@property(nonatomic,strong) NSArray<LCRegionalBuilding *> *plans;
@property(nonatomic,strong) NSArray<NSNumber *> *levels,*requested;
@property(nonatomic,strong) LCHousingJob *job;
@property(nonatomic,strong) LCPreparedSceneBuilding *geometry;
@property(nonatomic) float distance;
@property(nonatomic) BOOL dirty;
@property(nonatomic,readonly) BOOL mounted;
@property(nonatomic) simd_float3 cachedLow,cachedHigh;
- (void)measure:(simd_float3)eye;
- (void)publish:(BOOL)show palette:(NSArray<SCNMaterial *> *)palette;
@end
@implementation LCHousingCell {
    BOOL _needsInstall;
}
- (void)measure:(simd_float3)eye {
    NSMutableArray *levels = [NSMutableArray arrayWithCapacity:_plans.count];
    _distance = INFINITY;
    for (NSUInteger i=0;i<_plans.count;++i) {
        LCRegionalBuilding *plan = _plans[i];
        float d = simd_distance(eye,simd_clamp(eye,plan.low,plan.high));
        _distance = fminf(_distance,d);
        [levels addObject:@(LCBuildingDetailLevel(_requested[i].integerValue,d))];
    }
    _requested = levels;
}
- (void)setGeometry:(LCPreparedSceneBuilding *)geometry {
    if (geometry) { _cachedLow=geometry.low; _cachedHigh=geometry.high; }
    _geometry = geometry;
    _needsInstall = YES;
}
- (void)publish:(BOOL)show palette:(NSArray<SCNMaterial *> *)palette {
    if (show == _mounted && (!show || !_needsInstall)) return;
    for (SCNNode *child in _node.childNodes) [child removeFromParentNode];
    if (show) [_geometry installOn:_node palette:palette];
    _mounted = show;
    _needsInstall = NO;
}
@end

typedef struct {
    simd_float3 planes[5];
    NSUInteger count;
    simd_float3 sunlight;
    float shadowDistance, farDistance;
} LCCityView;

typedef struct { simd_float3 low, high; } LCCityBounds;

// Does the moving support interval enter this receiver half-space? Combining
// the permissible ray distances from all planes is conservative for an AABB:
// each plane can use a different corner, so there can be false positives.
static BOOL LCShadowClip(float support, float slope, float *first, float *last) {
    if (slope > 0) *first = fmaxf(*first, -support / slope);
    else if (slope < 0) *last = fminf(*last, -support / slope);
    else if (support < 0) return NO;
    return *first <= *last;
}

static BOOL LCCityBoundsVisible(LCCityBounds bounds, simd_float3 eye, const LCCityView *view,
                                BOOL mounted, float distance) {
    if (!view) return YES;
    if (!simd_all(bounds.low <= bounds.high)) return NO;
    simd_float3 center = .5f * (bounds.low + bounds.high) - eye;
    simd_float3 radius = .5f * (bounds.high - bounds.low);
    // Keep an approach margin for a turn, with a larger release margin.
    float margin = mounted ? 34 : 18;
    float supports[5];
    BOOL directlyVisible = YES;
    for (NSUInteger i = 0; i < view->count; i++) {
        simd_float3 plane = view->planes[i];
        supports[i] = simd_dot(plane, center) + simd_dot(simd_abs(plane), radius) + margin;
        directlyVisible &= supports[i] >= 0;
    }
    simd_float3 far = -view->planes[0];
    float farSupport = simd_dot(far, center) + simd_dot(simd_abs(far), radius) + margin;
    if (directlyVisible && farSupport + distance >= 0) return YES;
    if (view->shadowDistance <= 0) return NO;
    float first = 0, last = INFINITY;
    for (NSUInteger i = 0; i < view->count; i++)
        if (!LCShadowClip(supports[i], simd_dot(view->planes[i], view->sunlight), &first, &last))
            return NO;
    return LCShadowClip(farSupport + view->shadowDistance, simd_dot(far, view->sunlight), &first, &last);
}

@interface LCSignalBank : NSObject
@property(nonatomic) NSInteger stage, shown;
@property(nonatomic,strong) NSDictionary<NSNumber *,SCNMaterial *> *lamps;
@end
@implementation LCSignalBank
@end

@interface LCSignalJunction : NSObject
@property(nonatomic,strong) SCNNode *node;
@property(nonatomic,strong) NSArray<LCSignalBank *> *banks;
@property(nonatomic) LCSignalCycle cycle;
- (void)updateTime:(float)time;
@end
@implementation LCSignalJunction
- (void)updateTime:(float)time {
    static const uint32_t colors[] = {0xff2519,0xff9010,0x00ff79,0x36ff92};
    for (LCSignalBank *bank in _banks) {
        LCSignalAspect aspect = LCSignalAspectAt(_cycle,bank.stage,time);
        if (bank.shown==aspect) continue;
        bank.shown = aspect;
        [bank.lamps enumerateKeysAndObjectsUsingBlock:^(NSNumber *key,SCNMaterial *lens,BOOL *stop) {
            BOOL on = key.integerValue==aspect;
            lens.diffuse.contents = LCCityPaint(on ? colors[aspect] : 0x343a3f,1);
            lens.emission.contents = LCCityPaint(on ? colors[aspect] : 0,1);
        }];
    }
}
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

static LCCityBounds SignalBounds(LCCityMap *city, NSArray<NSDictionary *> *heads) {
    LCCityBounds bounds = {{INFINITY,INFINITY,INFINITY},{-INFINITY,-INFINITY,-INFINITY}};
    for (NSDictionary *head in heads) {
        simd_float2 point = LCJSONRenderPoint(head[@"point"]);
        simd_float2 height = [city terrainHeightBoundsAt:point];
        // The widest head and deepest visor fit within .7 m of the post
        // horizontally. The pole starts .12 m below bed and reaches 3.82 m.
        bounds.low = simd_min(bounds.low, LCAtHeight(point,height.x) - (simd_float3){.7f,.12f,.7f});
        bounds.high = simd_max(bounds.high, LCAtHeight(point,height.y) + (simd_float3){.7f,3.82f,.7f});
    }
    return bounds;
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

@implementation LCCityScenery {
    LCCityMap *_city;
    NSDictionary *_industrialHorizon,*_woodlandHorizon;
    NSArray<LCGarage *> *_garages;
    NSArray<SCNMaterial *> *_streetPalette,*_buildingPalette;
    NSData *_signalBounds;
    NSMutableDictionary<NSNumber *,LCSignalJunction *> *_signalJunctions;
    float _signalTime;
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
    NSHashTable<SCNMaterial *> *_nightWindows,*_nightMarquees,*_skyReflection;
    float _windowStrength,_reflectionStrength;
    NSMutableDictionary<NSValue *,SCNMaterial *> *_foliageFinishes;
    float _foliageNight;
    simd_float3 _lastEye;
    simd_int2 _lastCell;
    BOOL _hasLastEye,_hasLastCell;
    NSInteger _seenHits;
}

- (SCNNode *)node { return _node; }
- (BOOL)buildingsReady { return _pending.count==0; }

- (instancetype)initWithCity:(LCCityMap *)city landCover:(id)landCover garages:(NSArray<LCGarage *> *)garages {return [self initWithCity:city landCover:landCover garages:garages device:nil];}
- (instancetype)initWithCity:(LCCityMap *)city landCover:(id)landCover garages:(NSArray<LCGarage *> *)garages device:(id<MTLDevice>)device {
    if (!(self = [super init])) return nil;
    _city = city;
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
    _streetProps=[[LCStreetPropCatalog alloc] initWithRoots:city.roots device:device];
    [_streetProps setLampIntensity:0];
    _foliageFinishes=[NSMutableDictionary dictionary];
    _pending = [NSMutableArray array];
    _signalJunctions = [NSMutableDictionary dictionary];
    NSMutableData *signalBounds = [NSMutableData data];
    for (NSDictionary *junction in city.signals) {
        LCCityBounds bounds = SignalBounds(city,junction[@"heads"]);
        [signalBounds appendBytes:&bounds length:sizeof(bounds)];
    }
    _signalBounds = signalBounds;
    _streetQueue = [NSOperationQueue new];
    _housingQueue = [NSOperationQueue new];
    _streetQueue.maxConcurrentOperationCount = _housingQueue.maxConcurrentOperationCount = 2;
    LCMaterialSlots *materials = LCCityPalette(city,landCover);
    _palette = materials;
    _buildingPalette = LCBuildingLightPalette(_palette,city);
    _vehicleOcclusion = [LCVehicleOcclusion new];
    NSMutableArray *ground = [@[@0,@1,@2,@3,@9,@10,@(LCMeshPavers),@(LCMeshCycleway),@(LCMeshBikeLane),@46,@47,@48,
        @(LCMeshGroundConcrete),@(LCMeshYellowPaint),@(LCMeshWarning),@(LCMeshSoil),
        @(LCMeshManholeA),@(LCMeshManholeB),@(LCMeshStormDrain),@(LCMeshYardRepair),@(LCMeshYardDust),
        @(LCMeshYardWhitePaint),@(LCMeshYardYellowPaint)] mutableCopy];
    for (NSInteger slot=LCMeshPaverWalk;slot<=LCMeshSand;++slot) [ground addObject:@(slot)];
    NSMutableIndexSet *receivers=[NSMutableIndexSet indexSet];
    for (NSNumber *index in ground) [receivers addIndex:index.unsignedIntegerValue];
    LCVehicleOcclusion *occlusion=_vehicleOcclusion;
    _streetPalette=[[LCMaterialSlots alloc] initWithCount:materials.count resolve:^SCNMaterial *(NSArray *slots, NSUInteger index) {
        SCNMaterial *surface=materials[index];
        return [receivers containsIndex:index] ? [occlusion receiverForSurface:surface] : surface;
    }];
    _nightWindows=[NSHashTable weakObjectsHashTable];
    _nightMarquees=[NSHashTable weakObjectsHashTable];
    _skyReflection=[NSHashTable weakObjectsHashTable];
    _reflectionStrength=1;
    __weak LCCityScenery *owner=self;
    materials.didResolve=^(SCNMaterial *material) { [owner registerLighting:material]; };
    if (_buildingPalette!=materials)
        ((LCMaterialSlots *)_buildingPalette).didResolve=materials.didResolve;
    return self;
}

- (void)dealloc {
    [_streetQueue cancelAllOperations];
    [_housingQueue cancelAllOperations];
}

// A cell can arrive between two time-of-day updates. Initialize every new
// receiver immediately, without retaining material graphs from retired cells.
- (void)registerLighting:(SCNMaterial *)material {
    NSString *surface=material.shaderModifiers[SCNShaderModifierEntryPointSurface];
    if ([surface containsString:@"nightWindows"]) {
        [_nightWindows addObject:material];
        [material setValue:@(_windowStrength) forKey:@"nightWindows"];
    }
    if ([surface containsString:@"nightMarquee"]) {
        [_nightMarquees addObject:material];
        [material setValue:@(_foliageNight) forKey:@"nightMarquee"];
    }
    if ([material.shaderModifiers[SCNShaderModifierEntryPointFragment] containsString:@"skyReflection"]) {
        [_skyReflection addObject:material];
        [material setValue:@(_reflectionStrength) forKey:@"skyReflection"];
    }
}

- (LCSignalJunction *)makeSignalJunction:(NSUInteger)index {
    LCSignalJunction *junction = [LCSignalJunction new];
    junction.node = [SCNNode node];
    junction.node.name = [NSString stringWithFormat:@"CityMap:signal-junction:%lu",(unsigned long)index];
    junction.cycle = [_city signalCycle:index];
    NSMutableArray<LCSignalBank *> *banks = [NSMutableArray array];
    NSMutableDictionary<NSNumber *,NSMutableArray *> *headsByStage = [NSMutableDictionary dictionary];
    for (NSDictionary *head in _city.signals[index][@"heads"]) {
        NSNumber *key = head[@"stage"];
        if (!headsByStage[key]) headsByStage[key] = [NSMutableArray array];
        [headsByStage[key] addObject:head];
    }
    [headsByStage enumerateKeysAndObjectsUsingBlock:^(NSNumber *stage, NSArray *heads, BOOL *stop) {
        LCMeshBatch *batch = [LCMeshBatch new];
        for (NSDictionary *head in heads) SignalHead(batch,self->_city,head,stage.integerValue);
        LCSignalBank *bank = [LCSignalBank new];
        bank.stage = stage.integerValue;
        bank.shown = -1;
        NSMutableDictionary *overrides = [NSMutableDictionary dictionary];
        NSMutableDictionary *lamps = [NSMutableDictionary dictionary];
        NSArray *slots = bank.stage<0 ? @[@(LCMeshHand),@(LCMeshWalk)] : @[@42,@43,@44];
        NSArray *aspects = bank.stage<0 ? @[@(LCSignalRed),@(LCSignalWalk)] : @[@(LCSignalRed),@(LCSignalAmber),@(LCSignalGreen)];
        for (NSUInteger i=0;i<slots.count;++i) {
            SCNMaterial *bulb = LCCityMaterial(0x343a3f,YES);
            overrides[slots[i]] = bulb;
            lamps[aspects[i]] = bulb;
        }
        NSArray *street = self->_streetPalette;
        LCMaterialSlots *palette = [[LCMaterialSlots alloc] initWithCount:street.count resolve:^SCNMaterial *(NSArray *unused, NSUInteger i) {
            return overrides[@(i)] ?: street[i];
        }];
        bank.lamps = lamps;
        [banks addObject:bank];
        SCNNode *draw = LCSceneMeshNode(batch.mesh,palette);
        draw.name = [NSString stringWithFormat:@"CityMap:signal-stage:%ld",(long)bank.stage];
        if (draw) [junction.node addChildNode:draw];
    }];
    junction.banks = banks;
    return junction;
}

- (void)publishSignalsAt:(simd_float3)eye view:(const LCCityView *)view {
    const LCCityBounds *bounds = _signalBounds.bytes;
    if (!_signalBounds.length) return;
    float distance = view ? view->farDistance : INFINITY;
    for (NSNumber *key in _signalJunctions.allKeys) {
        if (LCCityBoundsVisible(bounds[key.unsignedIntegerValue],eye,view,YES,distance)) continue;
        [_signalJunctions[key].node removeFromParentNode];
        [_signalJunctions removeObjectForKey:key];
    }
    for (NSUInteger i=0;i<_signalBounds.length/sizeof(*bounds);++i) @autoreleasepool {
        if (!(bounds[i].low.x <= bounds[i].high.x)) continue;
        NSNumber *key = @(i);
        LCSignalJunction *junction = _signalJunctions[key];
        if (junction) {
            [junction updateTime:_signalTime];
        } else if (LCCityBoundsVisible(bounds[i],eye,view,NO,distance)) {
            junction = [self makeSignalJunction:i];
            [junction updateTime:_signalTime];
            [_node addChildNode:junction.node];
            _signalJunctions[key] = junction;
        }
    }
}

- (void)prepareStreet:(NSInteger)key detail:(BOOL)detail {
    NSNumber *request = @(2*key+detail);
    [_streetRequests addObject:request];
    if (_streetJobs[request]) return;
    LCStreetJob *job = [LCStreetJob new];
    job.city = _city;
    job.key = key;
    job.detail = detail;
    LCSurveyGrid grid = _city.grid;
    NSInteger x = key % grid.columns, z = key / grid.columns;
    job.keepBoundaryMesh = !detail && (x == 0 || z == 0 || x + 1 == grid.columns || z + 1 == grid.rows);
    _streetJobs[request] = job;
    [_streetQueue addOperation:job];
}

- (SCNNode *)takeStreet:(NSInteger)key detail:(BOOL)detail boundaryMesh:(LCMesh * __strong *)boundaryMesh {
    NSNumber *request = @(2*key+detail);
    LCStreetJob *job = _streetJobs[request];
    [_streetJobs removeObjectForKey:request];
    if (job.finished && !job.cancelled) {
        NSAssert(!job.error,@"Invalid map cell %@: %@",@(key),job.error);
        if (boundaryMesh) *boundaryMesh = job.mesh;
        return job.prepared ? [job.prepared nodeWithPalette:_streetPalette] : LCSceneMeshNode(job.mesh,_streetPalette);
    }
    [job cancel];
    NSError *error;
    LCMesh *mesh = [_city terrainMesh:key detail:detail error:&error];
    NSAssert(!error,@"Invalid map cell %@: %@",@(key),error);
    if (boundaryMesh) *boundaryMesh = mesh;
    return LCSceneMeshNode(mesh,_streetPalette);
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
        SCNGeometry *model=[_streetProps geometryNamed:f.decorationName];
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
            model=[_streetProps geometryNamed:name];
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

- (void)updateNight:(float)street reflection:(float)reflection windows:(float)windows {
    [_streetProps setLampIntensity:1.15f*street];
    _foliageNight=street;
    _windowStrength=windows;
    _reflectionStrength=reflection;
    for (SCNMaterial *material in _foliageFinishes.allValues) [material setValue:@(street) forKey:@"nightFoliage"];
    for (SCNMaterial *material in _nightWindows) [material setValue:@(windows) forKey:@"nightWindows"];
    for (SCNMaterial *material in _nightMarquees) [material setValue:@(street) forKey:@"nightMarquee"];
    for (SCNMaterial *material in _skyReflection) [material setValue:@(reflection) forKey:@"skyReflection"];
}

- (void)loadHousing:(NSNumber *)key parent:(SCNNode *)parent eye:(simd_float3)eye {
    NSError *error;
    NSArray *plans = [_city.architecture residentPlansForKey:key.integerValue error:&error];
    NSAssert(!error,@"Invalid building plans for cell %@: %@",key,error);
    if (!plans.count) return;
    LCHousingCell *cell = [LCHousingCell new];
    cell.key = key.integerValue;
    cell.plans = plans;
    NSMutableArray *initial = [NSMutableArray arrayWithCapacity:plans.count];
    for (NSUInteger i=0;i<plans.count;++i) [initial addObject:@(LCBuildingDetailSkyline)];
    cell.requested = initial;
    [cell measure:eye];
    cell.levels = [cell.requested containsObject:@(LCBuildingDetailClose)] ? cell.requested : initial;
    cell.node = [SCNNode node];
    cell.node.name = @"CityMap:buildings";
    LCBuildingDamage *damage = [_city damageForKey:key.integerValue];
    if (damage) _damage[key] = [damage copy];
    LCBuildingOutput *output = LCBuildingGenerate(plans,cell.levels,damage,_garages);
    cell.geometry = [[LCPreparedSceneBuilding alloc] initWithOutput:output];
    [parent addChildNode:cell.node];
    _housing[key] = cell;
    _hasLastEye = NO;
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

- (void)updateHousing:(simd_float3)eye {
    if (!_hasLastEye || simd_distance_squared(_lastEye,eye)>=16) {
        _lastEye = eye;
        _hasLastEye = YES;
        [_pending removeAllObjects];
        for (LCHousingCell *cell in _housing.allValues) {
            [cell measure:eye];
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
                cell.geometry = job.geometry;
                cell.levels = job.levels;
                cell.dirty = NO;
                if (++uploads==2) break;
            }
        }
        if ((cell.dirty || ![cell.levels isEqual:cell.requested]) && _housingQueue.operationCount<2) {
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
    for(NSNumber *key in _close.allKeys) {
        if([detailed containsObject:key])continue;
        [_close[key] removeFromParentNode];
        [_close removeObjectForKey:key];
    }
    for(NSNumber *key in _loaded.allKeys) {
        if([visible containsObject:key])continue;
        LCHousingCell *housing=_housing[key];
        [housing.job cancel];
        if(housing)[_pending removeObjectIdenticalTo:housing];
        [_housing removeObjectForKey:key];
        [_damage removeObjectForKey:key];
        _hasLastEye=NO;
        [_loaded[key] removeFromParentNode];
        [_loaded removeObjectForKey:key];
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
            SCNNode *terrain = _loaded[box];
            if (!terrain) {
                BOOL boundary = x == 0 || z == 0 || x + 1 == grid.columns || z + 1 == grid.rows;
                LCMesh *base = nil;
                terrain = [self takeStreet:key detail:NO boundaryMesh:boundary ? &base : NULL];
                NSAssert(terrain,@"Missing ground geometry for cell %@",box);
                terrain.name = @"CityMap:terrain";
                if (boundary) {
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
                [self loadHousing:box parent:terrain eye:eye];
                [_node addChildNode:terrain];
                _loaded[box] = terrain;
            }
            if(!(cell.demand&LCStreamDetail)) {
                if(cell.demand&LCStreamPrefetchDetail)[self prepareStreet:key detail:YES];
                continue;
            }
            if (!_close[box]) {
                SCNNode *node = [SCNNode node];
                SCNNode *controls = [self takeStreet:key detail:YES boundaryMesh:NULL];
                if (controls) [node addChildNode:controls];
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
}

- (void)publishSceneryAt:(simd_float3)eye view:(const LCCityView *)view {
    [self publishSignalsAt:eye view:getenv("FULL_SIGNALS") ? NULL : view];
    BOOL retire=getenv("COLD_DRAW")!=NULL;
    NSUInteger rebuilt=0;
    CFTimeInterval rebuildTime=0;
    for (LCHousingCell *cell in _housing.objectEnumerator) @autoreleasepool {
        LCCityBounds bounds={cell.cachedLow,cell.cachedHigh};
        BOOL visible=LCCityBoundsVisible(bounds,eye,view,cell.mounted,INFINITY);
        if (visible && !cell.geometry) {
            CFTimeInterval start=CFAbsoluteTimeGetCurrent();
            LCBuildingOutput *output=LCBuildingGenerate(cell.plans,cell.levels,[_city damageForKey:cell.key],_garages);
            cell.geometry=[[LCPreparedSceneBuilding alloc] initWithOutput:output];
            rebuildTime+=CFAbsoluteTimeGetCurrent()-start;
            rebuilt++;
        }
        [cell publish:visible palette:_buildingPalette];
        if (retire && !visible && cell.geometry) cell.geometry=nil;
    }
    if (rebuilt) printf("REBUILD cells=%lu ms=%.3f\n",(unsigned long)rebuilt,1000*rebuildTime);
}

- (void)updateCityForEye:(simd_float3)eye time:(double)time {
    _signalTime = (float)time;
    [self updateTunnelLights:eye];
    [self updateGlass:(float)time];
    [self updateEye:eye];
    [self updateHousing:eye];
}

- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    simd_float3 eye = [_node simdConvertPosition:(simd_float3){0} fromNode:camera];
    [self updateCityForEye:eye time:time];
    [self publishSceneryAt:eye view:NULL];
}

- (void)updateForPerspectiveCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time sun:(SCNNode *)sun {
    simd_float3 eye = [_node simdConvertPosition:(simd_float3){0} fromNode:camera];
    [self updateCityForEye:eye time:time];
    [self publishForPerspectiveCamera:camera viewport:viewport sun:sun];
}

- (void)publishForPerspectiveCamera:(SCNNode *)camera viewport:(CGSize)viewport sun:(SCNNode *)sun {
    simd_float3 eye = [_node simdConvertPosition:(simd_float3){0} fromNode:camera];
    SCNCamera *lens = camera.camera;
    if (!lens || lens.usesOrthographicProjection || lens.projectionDirection != SCNCameraProjectionDirectionVertical ||
        !(lens.fieldOfView > 0 && lens.fieldOfView < 179)) {
        [self publishSceneryAt:eye view:NULL];
        return;
    }
    simd_float3 front = simd_normalize([_node simdConvertVector:(simd_float3){0,0,-1} fromNode:camera]);
    simd_float3 up = simd_normalize([_node simdConvertVector:(simd_float3){0,1,0} fromNode:camera]);
    float halfHeight = tanf(lens.fieldOfView * M_PI / 360);
    LCCityView view = {.planes = {front, simd_normalize(halfHeight * front + up),
                                        simd_normalize(halfHeight * front - up)}, .count = 3,
        .farDistance = !lens.automaticallyAdjustsZRange && lens.zFar > 0 ? lens.zFar : INFINITY};
    float aspect = viewport.height > 0 ? viewport.width / viewport.height : 0;
    if (aspect > 0 && isfinite(aspect)) {
        simd_float3 right = simd_normalize([_node simdConvertVector:(simd_float3){1,0,0} fromNode:camera]);
        float halfWidth = halfHeight * aspect;
        view.planes[view.count++] = simd_normalize(halfWidth * front + right);
        view.planes[view.count++] = simd_normalize(halfWidth * front - right);
    }
    if (sun.light.castsShadow) {
        // The directional cascade receives shadows from any caster whose
        // projected bounds enter the view, even when the caster is offscreen.
        view.shadowDistance = sun.light.maximumShadowDistance;
        if (!(view.shadowDistance > 0 && isfinite(view.shadowDistance))) {
            [self publishSceneryAt:eye view:NULL];
            return;
        }
        view.sunlight = simd_normalize([_node simdConvertVector:(simd_float3){0,0,-1} fromNode:sun]);
    }
    [self publishSceneryAt:eye view:&view];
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
