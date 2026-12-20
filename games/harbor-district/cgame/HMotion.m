#import "Harbor.h"
#include "../../../plugins/locomotion/Locomotion.h"
#include <math.h>

static NSString *HMotionString(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}

static NSDictionary *HMotionDictionary(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static NSNumber *HMotionNumber(id value) {
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) return nil;
    return value;
}

@implementation HMovement
- (instancetype)initWithJSON:(id)json take:(NSString *)take {
    NSDictionary *data = HMotionDictionary(json);
    NSNumber *speed = HMotionNumber(data[@"metresPerSecond"]);
    NSNumber *strides = HMotionNumber(data[@"strides"]);
    NSNumber *stance = HMotionNumber(data[@"leftStance"]);
    if (![take isEqualToString:HMotionString(data[@"take"])] ||
        !speed || !isfinite(speed.floatValue) || speed.floatValue <= 0 ||
        !strides || strides.integerValue <= 0 || strides.doubleValue != strides.integerValue ||
        !stance || !(stance.doubleValue >= 0 && stance.doubleValue < 1)) return nil;
    if ((self = [super init])) {
        _take = take;
        _metresPerSecond = speed.floatValue;
        _strides = strides.integerValue;
        _leftStance = stance.doubleValue;
    }
    return self;
}

- (double)offsetForPhase:(double)phase duration:(double)duration {
    return LocomotionPhaseOffset(phase, _strides, _leftStance, duration);
}
@end

@implementation HMotionSet
- (instancetype)initWithJSON:(id)json idle:(NSString *)idle walk:(NSString *)walk run:(NSString *)run {
    NSDictionary *data = HMotionDictionary(json);
    if (![idle isEqualToString:HMotionString(data[@"idle"])]) return nil;
    if ((self = [super init])) {
        _idle = idle;
        _walk = [[HMovement alloc] initWithJSON:data[@"walk"] take:walk];
        _run = [[HMovement alloc] initWithJSON:data[@"run"] take:run];
        if (!_walk || !_run) return nil;
    }
    return self;
}

- (HMovement *)movement:(NSString *)slot {
    if ([slot isEqualToString:@"walk"]) return _walk;
    if ([slot isEqualToString:@"run"]) return _run;
    return nil;
}
- (NSString *)slotForGait:(HGait)gait speed:(float)speed scale:(float)scale rate:(float *)rate {
    if (gait == HGaitIdle) {
        *rate = 1;
        return @"idle";
    }
    HMovement *movement = gait == HGaitRun ? self.run : self.walk;
    *rate = LocomotionPlaybackRate(speed, scale, movement.metresPerSecond);
    if (gait == HGaitRun) *rate = fminf(1.6f, *rate);
    return gait == HGaitRun ? @"run" : @"walk";
}

@end

@implementation HMotionLibrary {
    HMotionSet *_male, *_female;
}
+ (instancetype)load:(NSURL *)directory error:(NSError **)error {
    NSData *data = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"motions.json"] options:0 error:error];
    return data ? [self decode:data error:error] : nil;
}

+ (instancetype)decode:(NSData *)data error:(NSError **)error {
    NSDictionary *json = HMotionDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:error]);
    HMotionLibrary *library = [self new];
    library->_male = [[HMotionSet alloc] initWithJSON:json[@"male"] idle:@"idle-male" walk:@"walk-male" run:@"run-male"];
    library->_female = [[HMotionSet alloc] initWithJSON:json[@"female"] idle:@"idle-female" walk:@"walk" run:@"run-female"];
    if (!library->_male || !library->_female || ![@"jump" isEqualToString:HMotionString(json[@"jump"])]) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
        return nil;
    }
    library->_jump = @"jump";
    return library;
}

- (HMotionSet *)motions:(NSString *)appearance {
    return [appearance isEqualToString:@"woman"] ? _female : _male;
}
@end
