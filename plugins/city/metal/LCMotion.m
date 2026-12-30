#import "../native/CityNative.h"
#import "../src/City.h"

typedef struct {
    LCRailSchedule schedule;
    uint16_t carCount;
} LCMetalMotionLine;

typedef struct {
    simd_float3 origin;
    float height, lift;
    BOOL visible;
} LCMetalMotionGate;

static simd_float4x4 RailTransform(simd_float2 point,float height,float yaw) {
    float s=sinf(yaw),c=cosf(yaw);
    return (simd_float4x4){{{c,0,-s,0},{0,1,0,0},{s,0,c,0},{point.x,height,point.y,1}}};
}

static simd_float4x4 RailPartDelta(simd_float4x4 pose,const LCMetalMotionPart *part) {
    simd_float4x4 inverse;
    for (int c=0;c<4;++c)
        inverse.columns[c]=(simd_float4){part->inverse[c][0],part->inverse[c][1],part->inverse[c][2],c==3};
    return simd_mul(pose,inverse);
}

static BOOL ValidRailShape(LCRailCoachMotion shape) {
    return isfinite(shape.pitch) && shape.pitch>0 &&
           isfinite(shape.axleSpacing) && shape.axleSpacing>0 &&
           isfinite(shape.halfGauge) && shape.halfGauge>0 &&
           isfinite(shape.firstBogie) && isfinite(shape.lastBogie) && shape.firstBogie!=shape.lastBogie;
}

@implementation LCMetalMotion {
    NSData *_file;
    const LCMetalMotionPart *_parts;
    const LCMetalMotionBinding *_bindings;
    uint32_t _bindingCount;
    LCRailCoachMotion _coach;
    float _height,_lastTrainTime;
    NSArray<LCRailTrack *> *_paths;
    NSData *_lines;
    NSMutableData *_transforms,*_carVisible;
    NSArray<id<HCityGate>> *_gates;
    NSMutableData *_garageState;
    LCRailClearance *_clearance;
}

- (instancetype)initWithDirectory:(NSString *)directory city:(LCCityMap *)city gates:(NSArray<id<HCityGate>> *)gates {
    if (!(self=[super init])) return nil;
    _file=[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:LC_METAL_MOTION_FILE]
                                options:NSDataReadingMappedIfSafe error:NULL];
    LCCityReader reader=LCCityRead(_file);
    const LCMetalMotionHeader *header=LCCityTake(&reader,sizeof(*header));
    NSUInteger garageCount=MIN(gates.count,city.garages.count);
    if (!header || header->magic!=LCMetalMotionMagic || header->version!=LCMetalMotionVersion ||
        header->reserved || header->partCount>UINT16_MAX || header->garageCount!=garageCount) return nil;
    _parts=LCCityTake(&reader,(NSUInteger)header->partCount*sizeof(*_parts));
    _bindings=LCCityTake(&reader,(NSUInteger)header->bindingCount*sizeof(*_bindings));
    const LCRailCover *covers=LCCityTake(&reader,(NSUInteger)header->coverCount*sizeof(*covers));
    if (reader.failed || reader.offset!=reader.length) return nil;
    _bindingCount=header->bindingCount;
    for (NSUInteger i=0;i<_bindingCount;++i) {
        LCMetalMotionBinding binding=_bindings[i];
        if ((i && binding.item<=_bindings[i-1].item) || binding.kind>LCMetalGarageShutter ||
            binding.index>=(binding.kind==LCMetalRailPart ? header->partCount : garageCount)) return nil;
    }

    NSDictionary *rail=city.elevatedRail;
    _coach=header->coach;
    if (rail && !ValidRailShape(_coach)) return nil;
    if (!rail && (header->partCount || header->coverCount)) return nil;
    _height=[rail[@"height"] floatValue];
    _lastTrainTime=NAN;
    NSMutableData *lines=[NSMutableData data];
    NSMutableArray *paths=[NSMutableArray array];
    NSUInteger carCount=0;
    for (NSDictionary *track in rail[@"tracks"]) {
        LCRailTrack *path=[[LCRailTrack alloc] initWithPoints:track[@"points"] halfGauge:_coach.halfGauge];
        LCRailSchedule schedule=LCRailScheduleForTrack(track);
        NSUInteger count=LCRailCarCount(path,schedule);
        if (count>UINT16_MAX/3-carCount) return nil;
        LCMetalMotionLine line={schedule,(uint16_t)count};
        [lines appendBytes:&line length:sizeof(line)];
        [paths addObject:path];
        carCount+=count;
    }
    if (3*carCount!=header->partCount) return nil;
    _paths=paths;
    _lines=lines;
    _transforms=[NSMutableData dataWithLength:(NSUInteger)header->partCount*sizeof(simd_float4x4)];
    _carVisible=[NSMutableData dataWithLength:carCount*sizeof(uint8_t)];

    _gates=garageCount==gates.count ? [gates copy] : [gates subarrayWithRange:NSMakeRange(0,garageCount)];
    _garageState=[NSMutableData dataWithLength:garageCount*sizeof(LCMetalMotionGate)];
    LCMetalMotionGate *state=_garageState.mutableBytes;
    for (NSUInteger i=0;i<garageCount;++i) {
        LCGarage *bay=city.garages[i];
        float floor=_gates[i].floor;
        state[i].origin=LCAtHeight(bay.center,floor);
        state[i].height=bay.lintel-floor;
    }

    if (header->coverCount) {
        simd_float2 low=city.low,high=city.high;
        float span=simd_length(high-low);
        for (NSUInteger i=0;i<header->coverCount;++i) {
            LCRailCover cover=covers[i];
            if (!simd_all(cover.center>=low-span) || !simd_all(cover.center<=high+span) ||
                !simd_all(simd_abs(cover.along)<=1.001f) ||
                !simd_all(cover.half>=0.f) || !simd_all(cover.half<=span) || !isfinite(cover.underside)) return nil;
        }
        NSData *coverage=[NSData dataWithBytesNoCopy:(void *)covers
                                             length:(NSUInteger)header->coverCount*sizeof(*covers) freeWhenDone:NO];
        _clearance=[[LCRailClearance alloc] initWithCovers:coverage];
    }
    return self;
}

- (void)updateEye:(simd_float3)eye time:(float)time {
    LCMetalMotionGate *gates=_garageState.mutableBytes;
    for (NSUInteger i=0;i<_gates.count;++i) {
        LCMetalMotionGate *gate=&gates[i];
        gate->visible=LCGarageVisible(eye,gate->origin);
        if (gate->visible) gate->lift=fmaxf(0,fminf(1,_gates[i].lift));
    }
    if (time==_lastTrainTime) return;
    _lastTrainTime=time;
    const LCMetalMotionLine *lines=_lines.bytes;
    simd_float4x4 *transforms=_transforms.mutableBytes;
    uint8_t *visible=_carVisible.mutableBytes;
    NSUInteger car=0;
    for (NSUInteger i=0;i<_paths.count;++i) {
        LCMetalMotionLine line=lines[i];
        LCRailTrack *path=_paths[i];
        float leading=LCRailLeadingStation(line.schedule,time);
        for (NSUInteger j=0;j<line.carCount;++j,++car) {
            LCRailCarPose pose;
            visible[car]=LCRailPose(path,_coach,line.schedule,leading,j,&pose);
            if (!visible[car]) continue;
            NSUInteger part=3*car;
            transforms[part]=RailPartDelta(RailTransform(pose.center,_height,pose.yaw),&_parts[part]);
            for (int k=0;k<2;++k) {
                RailTruckPose truck=pose.trucks[k];
                float yaw=atan2f(truck.travel.x,-truck.travel.y);
                ++part;
                transforms[part]=RailPartDelta(RailTransform(truck.center,_height,yaw),&_parts[part]);
            }
        }
    }
}

- (BOOL)resolveItem:(uint32_t)index model:(simd_float4x4 *)model shutter:(simd_float2 *)shutter {
    *shutter=(simd_float2){0};
    if (!_bindingCount || index<_bindings[0].item || index>_bindings[_bindingCount-1].item) return YES;
    NSUInteger lo=0,hi=_bindingCount;
    while (lo<hi) {
        NSUInteger mid=lo+(hi-lo)/2;
        uint32_t bound=_bindings[mid].item;
        if (bound<index) lo=mid+1;
        else hi=mid;
    }
    if (lo==_bindingCount || _bindings[lo].item!=index) return YES;
    LCMetalMotionBinding binding=_bindings[lo];
    if (binding.kind==LCMetalRailPart) {
        const uint8_t *visible=_carVisible.bytes;
        if (!visible[binding.index/3]) return NO;
        const simd_float4x4 *transforms=_transforms.bytes;
        *model=simd_mul(transforms[binding.index],*model);
        return YES;
    }
    const LCMetalMotionGate *gates=_garageState.bytes;
    LCMetalMotionGate gate=gates[binding.index];
    if (!gate.visible) return NO;
    if (binding.kind==LCMetalGarageShutter) {
        if (gate.lift==1) return NO;
        *shutter=(simd_float2){gate.lift*gate.height,gate.height};
    }
    return YES;
}

- (simd_float3)fitCamera:(simd_float3)focus boom:(simd_float3)boom {
    return _clearance ? [_clearance fit:focus boom:boom] : boom;
}
@end
