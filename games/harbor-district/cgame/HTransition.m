#import "Harbor.h"

static simd_float2 HLocalPoint(HCar *car, simd_float2 point) {
    simd_float2 nose = HForward(car.yaw), delta = point - car.position;
    return (simd_float2){simd_dot(delta, (simd_float2){-nose.y, nose.x}), -simd_dot(delta, nose)};
}

static float HPathLength(NSArray<NSValue *> *path, simd_float2 origin) {
    float length = 0;
    for (NSValue *value in path) {
        simd_float2 point = HVec(value);
        length += simd_distance(origin, point);
        origin = point;
    }
    return length;
}

static float HClearance(simd_float2 point, simd_float2 bounds) {
    return fmaxf(fabsf(point.x) - bounds.x, fabsf(point.y) - bounds.y);
}

@implementation HCar (Transition)
- (simd_float2)worldPoint:(simd_float2)offset {
    simd_float2 nose = HForward(self.yaw);
    return self.position + (simd_float2){-nose.y, nose.x} * offset.x - nose * offset.y;
}

- (float)bodySignedDistanceTo:(simd_float2)point {
    simd_float2 q=simd_abs(HLocalPoint(self,point))-self.model.halfSize;
    return simd_length(simd_max((simd_float2){0},q))+fminf(fmaxf(q.x,q.y),0);
}

- (float)bodyDistanceTo:(simd_float2)point {
    return fmaxf(0,[self bodySignedDistanceTo:point]);
}

- (NSArray<NSValue *> *)approachFrom:(simd_float2)start to:(simd_float2)stance clear:(HCarClear)clear {
    simd_float2 origin = HLocalPoint(self, start);
    simd_float2 extent = self.model.halfSize + (simd_float2){0.53f, 0.46f};
    simd_float2 bounds = self.model.halfSize + (simd_float2){0.35f, 0.29f};
    float side = stance.x < 0 ? -1 : 1;
    NSValue *last = HBox(stance);
    NSMutableArray *paths = [NSMutableArray arrayWithObject:@[last]];
    for (int end = -1; end <= 1; end += 2) {
        NSValue *near = HBox(extent * (simd_float2){side, end});
        NSValue *far = HBox(extent * (simd_float2){-side, end});
        [paths addObject:@[near, last]];
        [paths addObject:@[far, near, last]];
    }
    [paths sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(NSArray *a, NSArray *b) {
        return [@(HPathLength(a, origin)) compare:@(HPathLength(b, origin))];
    }];
    for (NSArray<NSValue *> *path in paths) {
        simd_float2 a = origin;
        NSMutableArray<NSValue *> *points = [NSMutableArray array];
        for (NSValue *value in path) {
            simd_float2 b = HVec(value);
            int steps = MAX(1, (int)ceilf(simd_distance(a, b) * 6));
            float limit = fminf(0, HClearance(a, bounds));
            BOOL free = YES;
            for (int i = 1; i <= steps; ++i) {
                simd_float2 p = a + (b - a) * ((float)i / steps);
                float clearance = HClearance(p, bounds);
                if (clearance < limit || !clear([self worldPoint:p])) {
                    free = NO;
                    break;
                }
                limit = fminf(0, clearance);
            }
            if (!free) break;
            [points addObject:HBox([self worldPoint:b])];
            a = b;
        }
        if (points.count == path.count) return points;
    }
    return nil;
}
@end

NSString *HCarEntryTake(HCarSide side) { return side == HCarSideLeft ? @"car-entry" : @"car-entry-right"; }
NSString *HCarExitTake(HCarSide side) { return side == HCarSideLeft ? @"car-exit" : @"car-exit-right"; }
HDamageZone HCarDoorZone(HCarSide side) { return side == HCarSideLeft ? HDamageFrontLeftDoor : HDamageFrontRightDoor; }

static simd_float2 HFromLeft(HCarSide side, simd_float2 p) {
    return side == HCarSideLeft ? p : p * (simd_float2){-1, 1};
}

static const NSUInteger HDoorSamples = 36;

@implementation HCarPose
@end

@interface HCarTracks ()
@property(nonatomic) HCarSide side;
@property(nonatomic, copy) NSArray<NSValue *> *entry;
@property(nonatomic, readonly) float contactFrame;
@end

static NSValue *HWrapSample(HCarSample sample) {
    float values[] = {sample.offset.x, sample.offset.y, sample.opening, sample.lift, sample.seatBlend};
    return [NSValue valueWithBytes:&values objCType:@encode(float[5])];
}

static HCarSample HReadSample(NSValue *value) {
    float values[5];
    [value getValue:values size:sizeof(values)];
    return (HCarSample){{values[0], values[1]}, values[2], values[3], values[4]};
}

static NSArray<HCarTracks *> *HLoadTracks(NSError **error) {
    NSURL *directory = [HDataDirectory() URLByAppendingPathComponent:@"characters"];
    NSMutableArray<HCarTracks *> *tracks = [NSMutableArray array];
    for (HCarSide side = HCarSideLeft; side <= HCarSideRight; ++side) {
        NSURL *url = [directory URLByAppendingPathComponent:[HCarEntryTake(side) stringByAppendingPathExtension:@"json"]];
        NSData *bytes = [NSData dataWithContentsOfURL:url options:0 error:error];
        if (!bytes) return nil;
        id json = [NSJSONSerialization JSONObjectWithData:bytes options:0 error:error];
        if (!json) return nil;
        NSUInteger count = HDoorSamples + (side == HCarSideLeft ? 0 : 12);
        if (![json isKindOfClass:NSArray.class] || [json count] != count) break;
        NSMutableArray<NSValue *> *frames = [NSMutableArray array];
        for (id row in json) {
            if (![row isKindOfClass:NSDictionary.class]) break;
            id offset = row[@"offset"], opening = row[@"opening"];
            if (![offset isKindOfClass:NSArray.class] || [offset count] != 2 ||
                ![offset[0] isKindOfClass:NSNumber.class] || ![offset[1] isKindOfClass:NSNumber.class] ||
                ![opening isKindOfClass:NSNumber.class]) break;
            HCarSample sample = {{[offset[0] floatValue], [offset[1] floatValue]}, [opening floatValue], 0, 0};
            if (!(sample.opening >= 0 && sample.opening <= 1 && simd_length(sample.offset) < 2.5f)) break;
            [frames addObject:HWrapSample(sample)];
        }
        if (frames.count != count || HReadSample(frames.firstObject).opening != 0 ||
            HReadSample(frames.lastObject).opening != 0) break;
        HCarTracks *track = [HCarTracks new];
        track.side = side;
        track.entry = frames;
        [tracks addObject:track];
    }
    if (tracks.count == 2) {
        HCarSample left = tracks[0].seat, right = tracks[1].seat;
        if (simd_equal(left.offset, right.offset) && left.opening == right.opening && left.offset.x < 0 &&
            tracks[0].stance.x < left.offset.x && tracks[1].stance.x > -right.offset.x) return tracks.copy;
    }
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
    return nil;
}

@implementation HCarTracks
+ (NSArray<HCarTracks *> *)entryTracksWithError:(NSError **)error {
    static NSArray<HCarTracks *> *tracks;
    static NSError *loadError;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSError *failure = nil;
        tracks = HLoadTracks(&failure);
        loadError = failure;
    });
    if (!tracks && error) *error = loadError;
    return tracks;
}
- (NSUInteger)frameCount { return _entry.count; }
- (HCarSample)frame:(NSUInteger)index { return HReadSample(_entry[index]); }
- (simd_float2)stance { return HReadSample(_entry.firstObject).offset; }
- (HCarSample)seat { return HReadSample(_entry.lastObject); }
- (float)contactFrame { return _side == HCarSideLeft ? 21 : _entry.count - 2; }

- (HCarTracks *)fittedTo:(HCarModel *)model {
    simd_float2 seat = self.seat.offset, stance = self.stance;
    simd_float2 seatDelta = (simd_float2){model.seat.x, model.seat.z} - seat;
    simd_float2 doorSeat = HFromLeft(_side, seat), doorSeatDelta = HFromLeft(_side, seatDelta);
    NSMutableArray<NSValue *> *frames = [NSMutableArray arrayWithCapacity:_entry.count];
    for (NSUInteger i = 0; i < _entry.count; ++i) {
        HCarSample sample = HReadSample(_entry[i]);
        if (i+1==_entry.count) {
            // Both door paths end at the same exact model datum. Do not
            // accumulate float cancellation from the cross-seat blend.
            sample.offset=(simd_float2){model.seat.x,model.seat.z};
            sample.lift=model.seatLift;sample.seatBlend=1;
        } else if (i >= HDoorSamples) {
            float t = (sample.offset.x - doorSeat.x) / (seat.x - doorSeat.x);
            sample.offset += doorSeatDelta + (seatDelta - doorSeatDelta) * t;
            sample.lift = model.seatLift;sample.seatBlend=1;
        } else {
            float t = HClamp((sample.offset.x - stance.x) / (doorSeat.x - stance.x), 0, 1);
            simd_float2 doorDelta=HFromLeft(_side,[model doorGripAtOpening:sample.opening]-
                                                      [HCarModel.sedan doorGripAtOpening:sample.opening]);
            sample.offset += doorDelta + (doorSeatDelta - doorDelta) * t;
            sample.lift = t * model.seatLift;sample.seatBlend=t;
        }
        [frames addObject:HWrapSample(sample)];
    }
    HCarTracks *tracks = [HCarTracks new];
    tracks.side = _side;
    tracks.entry = frames;
    return tracks;
}

- (BOOL)doorClearOn:(HCar *)car free:(HCarClear)free {
    // The actor now walks around the actual open edge. Clearance must
    // cover the occupied external root path as well as the rotating door.
    for(NSValue *row in _entry) {
        HCarSample sample=HReadSample(row);
        if(fabsf(sample.offset.x)>car.model.halfSize.x+.05f &&
           !free([car worldPoint:sample.offset]))return NO;
    }
    if(HDamageAt(car.damage,HCarDoorZone(_side))==7)return YES;
    for(int i=1;i<=4;++i) {
        float opening=i*.25f;
        simd_float2 grip=[car.model doorGripAtOpening:opening];
        float a=car.model.doorAngle*opening;
        // Handle is 13.5cm ahead of trailing edge; allow its real sweep.
        simd_float2 edge=grip+(simd_float2){sinf(a),cosf(a)}*.135f;
        if(!free([car worldPoint:HFromLeft(_side,edge)]))return NO;
    }
    return YES;
}
@end

@implementation HCarTransition {
    NSArray<NSValue *> *_frames, *_route;
    NSUInteger _next;
    float _contactFrame;
}
- (instancetype)initEntering:(NSString *)identifier route:(NSArray<NSValue *> *)route tracks:(HCarTracks *)tracks {
    if ((self = [super init])) {
        _side = tracks.side;
        _direction = HCarEntry;
        _frames = tracks.entry;
        _contactFrame = tracks.contactFrame;
        _identifier = identifier.copy;
        _route = route.copy;
    }
    return self;
}
- (instancetype)initExiting:(NSString *)identifier tracks:(HCarTracks *)tracks {
    if ((self = [super init])) {
        _side = tracks.side;
        _direction = HCarExit;
        _frames = tracks.entry.reverseObjectEnumerator.allObjects;
        _contactFrame = tracks.contactFrame;
        _identifier = identifier.copy;
        _route = @[];
        _progress = @0;
        _sample = tracks.seat;
    }
    return self;
}
- (simd_float2)stance {
    return HReadSample(_direction == HCarEntry ? _frames.firstObject : _frames.lastObject).offset;
}
- (BOOL)onSeat {
    float t = _progress.floatValue;
    return (_direction == HCarEntry ? t : 1 - t) >= _contactFrame / (_frames.count - 1);
}
- (BOOL)needsSuspension {
    return _direction == HCarEntry ? self.onSeat : _progress.floatValue != 1;
}

- (BOOL)routeStillFitsCar:(HCar *)car {
    if (_direction != HCarEntry || _progress) return YES;
    return _route.count && simd_distance(HVec(_route.lastObject),[car worldPoint:self.stance]) <= .12f;
}

- (void)step:(HPerson *)player car:(HCar *)car dt:(float)dt {
    if (dt <= 0) return;
    if (_next < _route.count) {
        simd_float2 delta = HVec(_route[_next]) - player.position;
        float remaining = simd_length(delta);
        if (remaining > 0.001f) {
            float yaw = HBearing(delta);
            [player turnToward:yaw dt:dt];
            player.speed = fminf(remaining / dt, 4.4f * fmaxf(0, cosf(yaw - player.yaw)));
            player.position += delta * (player.speed * dt / remaining);
            return;
        }
        if (++_next < _route.count) {
            player.speed = 0;
            return;
        }
    }
    player.speed = 0;
    float facing = HShortAngle(car.yaw + (_side == HCarSideLeft ? (float)M_PI_2 : -(float)M_PI_2));
    if (_direction == HCarEntry) {
        [player turnToward:facing dt:dt];
        if (fabsf(HShortAngle(facing - player.yaw)) >= 0.001f) return;
    } else {
        player.yaw = facing;
    }
    float duration = (float)(_frames.count - 1) / 15;
    float t = fminf(1, _progress.floatValue + dt / duration);
    _progress = @(t);
    float frame = t * (_frames.count - 1);
    NSUInteger i = MIN((NSUInteger)frame, _frames.count - 2);
    HCarSample a = HReadSample(_frames[i]), b = HReadSample(_frames[i + 1]);
    float f = frame - i;
    _sample = (HCarSample){a.offset + (b.offset - a.offset) * f,
                           a.opening + (b.opening - a.opening) * f,
                           a.lift + (b.lift - a.lift) * f,a.seatBlend+(b.seatBlend-a.seatBlend)*f};
    player.position = [car worldPoint:_sample.offset];
}
@end
