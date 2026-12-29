#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"
#import "../../buildings/scene-kit/LCScene.h"

static simd_float2 TrackSample(const simd_float2 *points,const float *stations,NSUInteger count,float station) {
    NSUInteger a = 0,b = count-1;
    while (b-a>1) {
        NSUInteger m = (a+b)/2;
        if (stations[m]<=station) a=m;
        else b=m;
    }
    float t = (station-stations[a])/(stations[b]-stations[a]);
    return points[a]+(points[b]-points[a])*t;
}

@implementation LCRailTrack {
    NSData *_heads[2];
    NSUInteger _count;
}

- (instancetype)initWithPoints:(NSArray *)points halfGauge:(float)halfGauge {
    if (!(self = [super init])) return nil;
    _count = points.count;
    NSMutableData *pointData = [NSMutableData dataWithLength:_count*sizeof(simd_float2)];
    NSMutableData *stationData = [NSMutableData dataWithLength:_count*sizeof(float)];
    simd_float2 *p = pointData.mutableBytes;
    float *stations = stationData.mutableBytes;
    for (NSUInteger i=0;i<_count;++i) {
        p[i] = LCJSONRenderPoint(points[i]);
        if (i) stations[i] = stations[i-1]+simd_distance(p[i-1],p[i]);
    }
    _pointsData = pointData;
    _stationData = stationData;
    _length = stations[_count-1];
    for (int side=0;side<2;++side) {
        NSMutableData *heads = [NSMutableData dataWithLength:pointData.length];
        simd_float2 *out = heads.mutableBytes;
        float offset = side ? halfGauge : -halfGauge;
        for (NSUInteger i=0;i<_count;++i) {
            float d = stations[i];
            simd_float2 u = simd_normalize(TrackSample(p,stations,_count,d+.4f)-TrackSample(p,stations,_count,d-.4f));
            out[i] = p[i]+(simd_float2){-u.y,u.x}*offset;
        }
        _heads[side] = heads;
    }
    return self;
}

- (simd_float2)point:(float)station {
    return TrackSample(_pointsData.bytes,_stationData.bytes,_count,station);
}
- (simd_float2)head:(float)station side:(int)side {
    return TrackSample(_heads[side].bytes,_stationData.bytes,_count,station);
}
- (RailTruckPose)truck:(float)station axleSpacing:(float)spacing {
    float a = station-spacing/2,b = station+spacing/2;
    simd_float2 first = ([self head:a side:0]+[self head:a side:1])/2;
    simd_float2 last = ([self head:b side:0]+[self head:b side:1])/2;
    return (RailTruckPose){(first+last)/2,simd_normalize(last-first)};
}
@end

@interface LCRailLine : NSObject
@property(nonatomic,readonly) LCRailTrack *path;
- (instancetype)initWithTrack:(NSDictionary *)track art:(LCRailCoach *)art parent:(SCNNode *)parent;
- (void)update:(float)time height:(float)height;
@end

@implementation LCRailLine {
    float _speed,_phase,_headway;
    NSArray<SCNNode *> *_cars;
    NSArray<NSArray<SCNNode *> *> *_trucks;
    LCRailCoach *_art;
}
enum { CarsPerTrain = 4 };

- (instancetype)initWithTrack:(NSDictionary *)track art:(LCRailCoach *)art parent:(SCNNode *)parent {
    if (!(self = [super init])) return nil;
    _speed = [track[@"speed"] floatValue];
    _phase = [track[@"phase"] floatValue];
    _headway = [track[@"headway"] floatValue];
    _art = art;
    _path = [[LCRailTrack alloc] initWithPoints:track[@"points"] halfGauge:art.halfGauge];
    NSUInteger count = ((NSUInteger)ceilf(_path.length/(_speed*_headway))+1)*CarsPerTrain;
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
    float spacing = _speed*_headway, phase = _phase+time*_speed;
    float first = phase-spacing*floorf(phase/spacing);
    for (NSUInteger i=0;i<_cars.count;++i) {
        float d = first+(i/CarsPerTrain)*spacing-(i%CarsPerTrain)*_art.pitch;
        SCNNode *car = _cars[i];
        car.hidden = d<-_art.pitch/2 || d>_path.length+_art.pitch/2;
        if (car.hidden) continue;
        RailTruckPose axle[] = {
            [_path truck:d-_art.firstBogie axleSpacing:_art.axleSpacing],
            [_path truck:d-_art.lastBogie axleSpacing:_art.axleSpacing],
        };
        simd_float2 p = (axle[0].center+axle[1].center)/2, axis = axle[0].center-axle[1].center;
        float yaw = atan2f(axis.x,-axis.y);
        car.simdPosition = LCAtHeight(p,height);
        car.eulerAngles = SCNVector3Make(0,yaw,0);
        for (int j=0;j<2;++j) {
            SCNNode *truck = _trucks[i][j];
            truck.simdPosition = [car simdConvertPosition:LCAtHeight(axle[j].center,height) fromNode:nil];
            truck.eulerAngles = SCNVector3Make(0,atan2f(axle[j].travel.x,-axle[j].travel.y)-yaw,0);
        }
    }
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
@end
