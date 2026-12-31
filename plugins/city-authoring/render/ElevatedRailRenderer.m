#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"
#import "../../buildings/scene-kit/LCScene.h"

@interface LCRailLine : NSObject
@property(nonatomic,readonly) LCRailTrack *path;
- (instancetype)initWithTrack:(NSDictionary *)track art:(LCRailCoach *)art parent:(SCNNode *)parent;
- (void)update:(float)time height:(float)height;
- (void)enumerateCoachAnchors:(void (^)(SCNNode *,SCNNode *,SCNNode *))visit;
@end

static LCRailCoachMotion CoachMotion(LCRailCoach *art) {
    return (LCRailCoachMotion){art.pitch,art.axleSpacing,art.halfGauge,art.firstBogie,art.lastBogie};
}

@implementation LCRailLine {
    LCRailSchedule _schedule;
    LCRailCoachMotion _shape;
    NSArray<SCNNode *> *_cars;
    NSArray<NSArray<SCNNode *> *> *_trucks;
}

- (instancetype)initWithTrack:(NSDictionary *)track art:(LCRailCoach *)art parent:(SCNNode *)parent {
    if (!(self = [super init])) return nil;
    _schedule = LCRailScheduleForTrack(track);
    _shape = CoachMotion(art);
    _path = [[LCRailTrack alloc] initWithPoints:track[@"points"] halfGauge:_shape.halfGauge];
    NSUInteger count = LCRailCarCount(_path,_schedule);
    NSMutableArray *cars = [NSMutableArray arrayWithCapacity:count], *trucks = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i=0;i<count;++i) {
        NSArray *pair;
        SCNNode *coach = [art mountWithTrucks:&pair];
        [parent addChildNode:coach];
        [cars addObject:coach];
        [trucks addObject:pair];
    }
    _cars = cars;
    _trucks = trucks;
    return self;
}

- (void)update:(float)time height:(float)height {
    float first = LCRailLeadingStation(_schedule,time);
    for (NSUInteger i=0;i<_cars.count;++i) {
        LCRailCarPose pose;
        SCNNode *car = _cars[i];
        car.hidden = !LCRailPose(_path,_shape,_schedule,first,i,&pose);
        if (car.hidden) continue;
        car.simdPosition = LCAtHeight(pose.center,height);
        car.eulerAngles = SCNVector3Make(0,pose.yaw,0);
        for (int j=0;j<2;++j) {
            SCNNode *truck = _trucks[i][j];
            RailTruckPose axle = pose.trucks[j];
            truck.simdPosition = [car simdConvertPosition:LCAtHeight(axle.center,height) fromNode:nil];
            truck.eulerAngles = SCNVector3Make(0,atan2f(axle.travel.x,-axle.travel.y)-pose.yaw,0);
        }
    }
}

- (void)enumerateCoachAnchors:(void (^)(SCNNode *,SCNNode *,SCNNode *))visit {
    for (NSUInteger i=0;i<_cars.count;++i) visit(_cars[i],_trucks[i][0],_trucks[i][1]);
}
@end

static simd_float2 TrackOffset(LCRailTrack *path,float d,float x) {
    simd_float2 u = simd_normalize([path point:d+.4f]-[path point:d-.4f]);
    return [path point:d]+(simd_float2){-u.y,u.x}*x;
}

static void DrawTrack(LCRailTrack *path,LCRailAssembly *assembly,float height) {
    const float *stations = path.stationData.bytes;
    NSUInteger count = path.stationData.length/sizeof(*stations);
    [assembly sweepFrom:1 to:count step:1 build:^(LCRailSteelwork *steel,float sample) {
        NSUInteger i=(NSUInteger)sample;
        float a = stations[i-1], b = stations[i], headDepth = .084f;
        for (int side=0;side<2;++side) {
            [steel beam:LCAtHeight([path head:a side:side],height-headDepth/2)
                     to:LCAtHeight([path head:b side:side],height-headDepth/2) width:.084f depth:headDepth
                   slot:LCRailGirder segments:1 capped:NO overhead:NO];
            float offset = side ? 1.03f : -1.03f;
            simd_float2 p = TrackOffset(path,a,offset), q = TrackOffset(path,b,offset);
            int samples = MAX(1,(int)ceilf(simd_distance(p,q)/3.6f));
            [steel beam:LCAtHeight(p,height-.57f) to:LCAtHeight(q,height-.57f) width:.15f depth:.68f
                   slot:LCRailGirder segments:samples capped:NO overhead:NO];
            float levels[] = {height-.93f,height-.24f};
            for (int j=0;j<2;++j) {
                [steel beam:LCAtHeight(p,levels[j]) to:LCAtHeight(q,levels[j]) width:.48f depth:.09f
                       slot:LCRailGirder segments:samples capped:NO overhead:levels[j]<height-.5f];
            }
        }
    }];
    [assembly sweepFrom:.35f to:path.length step:.72f build:^(LCRailSteelwork *steel,float d) {
        simd_float2 u = simd_normalize([path point:d+.35f]-[path point:d-.35f]);
        [steel box:LCAtHeight([path point:d],height-.13f) along:LCAtHeight(u,0) size:(simd_float3){2.68f,.18f,.20f}
              slot:LCRailSleeper divisions:(simd_int3){1,1,1} capped:YES overhead:NO];
    }];
    [assembly sweepFrom:1.44f to:path.length-2.9f step:4.32f build:^(LCRailSteelwork *steel,float d) {
        simd_float3 left = LCAtHeight(TrackOffset(path,d,-1.03f),height-.66f);
        simd_float3 right = LCAtHeight(TrackOffset(path,d,1.03f),height-.66f);
        [steel beam:left to:right width:.23f depth:.24f slot:LCRailGirder segments:2 capped:YES overhead:NO];
        [steel beam:left to:LCAtHeight(TrackOffset(path,d+2.88f,1.03f),height-.66f) width:.16f depth:.19f
               slot:LCRailGirder segments:2 capped:YES overhead:NO];
    }];
}

static void DrawDeck(LCRailTrack *path,NSArray<LCRailTrack *> *paths,LCRailAssembly *assembly,float height) {
    const simd_float2 *points = path.pointsData.bytes;
    NSUInteger count = path.pointsData.length/sizeof(*points);
    NSMutableData *normalData = [NSMutableData dataWithLength:(count-1)*sizeof(simd_float2)];
    NSMutableData *miterData = [NSMutableData dataWithLength:count*sizeof(simd_float2)];
    simd_float2 *across = normalData.mutableBytes, *miter = miterData.mutableBytes;
    for (NSUInteger i=0;i+1<count;++i) {
        simd_float2 u = simd_normalize(points[i+1]-points[i]);
        across[i] = (simd_float2){u.y,-u.x};
    }
    miter[0] = across[0];
    miter[count-1] = across[count-2];
    for (NSUInteger i=1;i+1<count;++i) {
        simd_float2 a = across[i-1], b = across[i];
        simd_float2 u = simd_normalize(a+b);
        miter[i] = simd_dot(a,b)<0 ? b : u/simd_dot(u,b);
    }
    // Find the outside edge once. Keep only the cross-sections and the
    // side flags, without capturing train nodes or rescanning the other line.
    NSMutableData *sideData=[NSMutableData dataWithLength:count-1];
    int8_t *sides=sideData.mutableBytes;
    for (NSUInteger i=0;i+1<count;++i) {
        simd_float2 a = points[i], b = points[i+1], mid = (a+b)/2;
        int inner = 0;
        float nearest = 5.5f;
        for (LCRailTrack *other in paths) {
            if (other==path) continue;
            const simd_float2 *neighbor = other.pointsData.bytes;
            NSUInteger total = other.pointsData.length/sizeof(*neighbor);
            for (NSUInteger j=0;j+1<total;++j) {
                simd_float2 p = neighbor[j], edge = neighbor[j+1]-p;
                float t = simd_clamp(simd_dot(mid-p,edge)/simd_length_squared(edge),0.f,1.f);
                simd_float2 delta = p+edge*t-mid;
                float gap = simd_length(delta), side = simd_dot(delta,across[i]);
                if (gap<nearest && fabsf(side)>2.5f) {
                    nearest = gap;
                    inner = side<0 ? -1 : 1;
                }
            }
        }
        sides[i]=(int8_t)inner;
    }
    [assembly sweepFrom:0 to:count-1 step:1 build:^(LCRailSteelwork *steel,float sample) {
        NSUInteger i=(NSUInteger)sample;
        const simd_float2 *points=path.pointsData.bytes, *miter=miterData.bytes;
        const int8_t *sides=sideData.bytes;
        int inner=sides[i];
        simd_float2 a=points[i], b=points[i+1];
        simd_float2 left = miter[i], right = miter[i+1];
        void (^plate)(float,float,float,float,BOOL) = ^(float offset,float y,float width,float depth,BOOL overhead) {
            [steel strip:LCAtHeight(a+left*offset,y) to:LCAtHeight(b+right*offset,y)
             startAcross:LCAtHeight(left,0) endAcross:LCAtHeight(right,0) width:width depth:depth overhead:overhead];
        };
        plate(0,height-.18f,2.88f,.12f,YES);
        for (int side=-1;side<=1;side+=2) {
            if (side==inner) continue;
            plate(side*1.43f,height+.18f,.14f,.68f,NO);
            plate(side*1.43f,height+.52f,.27f,.07f,NO);
        }
    }];
}

static void DrawPortal(NSArray *portal,LCRailSteelwork *steel,float height) {
    simd_float2 a = LCJSONRenderPoint(portal[0]), b = LCJSONRenderPoint(portal[1]), across = simd_normalize(b-a);
    simd_float3 axis = {-across.y,0,across.x};
    float cap = height-1.42f;
    void (^box)(simd_float3,simd_float3,LCRailFinish,simd_int3) =
        ^(simd_float3 center,simd_float3 size,LCRailFinish slot,simd_int3 div) {
            [steel box:center along:axis size:size slot:slot divisions:div capped:YES overhead:NO];
        };
    for (NSUInteger i=0;i<portal.count;++i) {
        simd_float2 foot = LCJSONRenderPoint(portal[i]), inward = across*(i==0 ? 1 : -1);
        box(LCAtHeight(foot,.10f),(simd_float3){.52f,.20f,.64f},LCRailConcrete,(simd_int3){1,1,1});
        box(LCAtHeight(foot,.24f),(simd_float3){.47f,.085f,.57f},LCRailConcrete,(simd_int3){1,1,1});
        box(LCAtHeight(foot,.33f),(simd_float3){.50f,.10f,.62f},LCRailGirder,(simd_int3){1,1,1});
        float column = cap-.28f;
        box(LCAtHeight(foot,.28f+column/2),(simd_float3){.20f,column,.51f},LCRailGirder,(simd_int3){1,4,1});
        for (int side=-1;side<=1;side+=2) {
            box(LCAtHeight(foot+across*(.21f*side),.28f+column/2),
                (simd_float3){.10f,column,.64f},LCRailGirder,(simd_int3){1,4,1});
        }
        box(LCAtHeight(foot,cap-.10f),(simd_float3){.66f,.20f,.75f},LCRailGirder,(simd_int3){2,1,2});
        simd_float3 lower = LCAtHeight(foot+inward*.21f,cap-1.16f), upper = LCAtHeight(foot+inward*1.47f,cap+.03f);
        [steel beam:lower to:upper width:.16f depth:.26f slot:LCRailGirder segments:4 capped:YES overhead:NO];
        for (int side=-1;side<=1;side+=2) {
            simd_float3 shift = axis*(side*.13f);
            [steel beam:lower+shift to:upper+shift width:.065f depth:.34f slot:LCRailGirder segments:4 capped:YES overhead:NO];
            box(LCAtHeight(foot+inward*.12f,cap-1.13f)+shift,(simd_float3){.46f,.44f,.078f},LCRailGirder,(simd_int3){1,1,1});
        }
    }
    simd_float2 left = a-across*.26f, right = b+across*.26f;
    int segments = MAX(2,(int)ceilf(simd_distance(left,right)/2.1f));
    [steel beam:LCAtHeight(left,cap+.39f) to:LCAtHeight(right,cap+.39f) width:.19f depth:.78f
           slot:LCRailGirder segments:segments capped:YES overhead:NO];
    float levels[] = {cap+.03f,cap+.76f};
    for (int i=0;i<2;++i) {
        [steel beam:LCAtHeight(left,levels[i]) to:LCAtHeight(right,levels[i]) width:.70f depth:.10f
               slot:LCRailGirder segments:segments capped:YES overhead:levels[i]<cap+.4f];
    }
}

void LCRailBuildSurvey(LCRailAssembly *assembly,NSDictionary *survey,NSArray<LCRailTrack *> *paths,SCNNode *parent) {
    float height=[survey[@"height"] floatValue];
    for (LCRailTrack *path in paths) {
        DrawTrack(path,assembly,height);
        DrawDeck(path,paths,assembly,height);
    }
    NSArray *portals=survey[@"portals"];
    [assembly sweepFrom:0 to:portals.count step:1 build:^(LCRailSteelwork *steel,float sample) {
        DrawPortal(portals[(NSUInteger)sample],steel,height);
    }];
    for (NSDictionary *station in survey[@"stations"]) {
        // Nameplates have a separate material and are built just once.
        __block LCMeshBatch *signs=parent ? [LCMeshBatch new] : nil;
        [assembly sweepFrom:0 to:1 step:1 build:^(LCRailSteelwork *steel,float sample) {
            LCRailStationBuild(station,height,steel,signs);
        }];
        LCMesh *mesh=signs.mesh;
        signs=nil;
        if (mesh) [parent addChildNode:LCSceneMeshNode(mesh,@[LCRailNameplate(station[@"name"])])];
    }
}

@implementation LCElevatedRail {
    float _height;
    LCRailCoachMotion _coachMotion;
    NSArray<LCRailLine *> *_lines;
    LCRailAssembly *_stream;
    NSArray<SCNMaterial *> *_finishes;
    id<MTLDevice> _device;
}

- (instancetype)initWithSurvey:(NSDictionary *)survey roots:(NSArray<NSURL *> *)roots
                       palette:(NSArray<SCNMaterial *> *)palette art:(LCRailCoach *)art {
    return [self initWithSurvey:survey roots:roots palette:palette art:art device:nil];
}

- (instancetype)initWithSurvey:(NSDictionary *)survey roots:(NSArray<NSURL *> *)roots
                       palette:(NSArray<SCNMaterial *> *)palette art:(LCRailCoach *)art device:(id<MTLDevice>)device {
    if (!(self = [super init])) return nil;
    _height = [survey[@"height"] floatValue];
    _coachMotion = CoachMotion(art);
    _root = [SCNNode node];
    NSMutableArray *lines = [NSMutableArray array];
    NSMutableArray *paths = [NSMutableArray array];
    for (NSDictionary *track in survey[@"tracks"]) {
        LCRailLine *line=[[LCRailLine alloc] initWithTrack:track art:art parent:_root];
        [lines addObject:line];
        [paths addObject:line.path];
    }
    _lines = lines;
    BOOL streaming=LCCompactView(LCCityViewDistance());
    LCRailAssembly *assembly=[[LCRailAssembly alloc] initStreaming:streaming];
    LCRailBuildSurvey(assembly,survey,paths,_root);
    LCRailSteelwork *steel=[assembly finish];
    _covers=steel.covers;
    _cameraClearance = [[LCRailClearance alloc] initWithCovers:_covers];
    if(streaming){
        _stream=assembly;
        _finishes=LCRailPalette(roots,palette);
        _device=device;
    } else [_root addChildNode:[steel nodeWithPalette:LCRailPalette(roots,palette) device:device]];
    return self;
}

- (void)update:(float)time eye:(simd_float2)eye {
    [_stream mountAround:eye distance:LCCityViewDistance() parent:_root palette:_finishes device:_device];
    [self update:time];
}

- (void)update:(float)time {
    for (LCRailLine *line in _lines) [line update:time height:_height];
}
- (LCRailCoachMotion)coachMotion { return _coachMotion; }

- (void)enumerateCoachAnchors:(void (^)(SCNNode *,SCNNode *,SCNNode *))visit {
    for (LCRailLine *line in _lines) [line enumerateCoachAnchors:visit];
}
@end
