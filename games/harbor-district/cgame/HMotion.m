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

@implementation HMotionSet {
    NSDictionary<NSString *,NSDictionary *> *_cast;
}
- (instancetype)initFamily:(NSDictionary *)data female:(BOOL)female walk:(HMovement *)walk {
    NSString *suffix=female ? @"-female" : @"";
    NSString *idle=[@"idle" stringByAppendingString:suffix];
    if (![idle isEqualToString:HMotionString(data[@"idle"])] || (female && data[@"walk"])) return nil;
    if ((self=[super init])) {
        _idle=idle;
        _jump=@"jump";
        _walk=walk;
        _run=[[HMovement alloc] initWithJSON:data[@"run"] take:[@"run" stringByAppendingString:suffix]];
        if (!_walk || !_run) return nil;
        _civilianCast=@[];
    }
    return self;
}

- (instancetype)initWithJSON:(id)json {
    NSDictionary *data=HMotionDictionary(json);
    if (![@"jump" isEqualToString:HMotionString(data[@"jump"])]) return nil;
    HMovement *walk=[[HMovement alloc] initWithJSON:data[@"walk"] take:@"walk"];
    if ((self=[self initFamily:data female:NO walk:walk])) {
        _female=[[HMotionSet alloc] initFamily:HMotionDictionary(data[@"female"]) female:YES walk:walk];
        if (!_female || ![data[@"cast"] isKindOfClass:NSArray.class]) return nil;
        NSMutableDictionary *cast=[NSMutableDictionary dictionary];
        NSMutableArray *civilians=[NSMutableArray array];
        for (id raw in data[@"cast"]) {
            NSDictionary *row=HMotionDictionary(raw);
            NSString *key=HMotionString(row[@"key"]),*motion=HMotionString(row[@"motion"]);
            NSNumber *height=HMotionNumber(row[@"height"]);
            if (!key.length || [key rangeOfCharacterFromSet:NSCharacterSet.lowercaseLetterCharacterSet.invertedSet].location!=NSNotFound ||
                cast[key] || !height || !(height.floatValue>=1.45f && height.floatValue<=2.10f) ||
                !([motion isEqualToString:@"male"] || [motion isEqualToString:@"female"])) return nil;
            cast[key]=row;
            if (![key isEqualToString:@"player"]) [civilians addObject:key];
        }
        if (!cast[@"player"] || ![cast[@"player"][@"motion"] isEqualToString:@"male"] ||
            !cast[@"street"] || !cast[@"local"] || !civilians.count) return nil;
        _cast=[cast copy];_civilianCast=[civilians copy];
    }
    return self;
}

- (HMotionSet *)motionForAppearance:(NSString *)appearance {
    NSDictionary *row=_cast[appearance];
    if (!row) return nil;
    return [row[@"motion"] isEqualToString:@"female"] ? _female : self;
}

- (float)heightForAppearance:(NSString *)appearance { return [_cast[appearance][@"height"] floatValue]; }

- (HMovement *)movement:(NSString *)slot {
    if ([slot isEqualToString:@"walk"]) return _walk;
    if ([slot isEqualToString:@"run"]) return _run;
    return nil;
}

- (NSString *)slotForGait:(HGait)gait speed:(float)speed scale:(float)scale rate:(float *)rate {
    if (gait==HGaitIdle) {*rate=1;return @"idle";}
    NSString *slot=gait==HGaitRun ? @"run" : @"walk";
    HMovement *movement=[self movement:slot];
    *rate=LocomotionPlaybackRate(speed,scale,movement.metresPerSecond);
    return slot;
}

+ (instancetype)load:(NSURL *)directory error:(NSError **)error {
    NSData *data=[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"motions.json"] options:0 error:error];
    return data ? [self decode:data error:error] : nil;
}

+ (instancetype)decode:(NSData *)data error:(NSError **)error {
    NSDictionary *json=HMotionDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:error]);
    HMotionSet *motions=[[self alloc] initWithJSON:json];
    if (!motions && error) *error=[NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError userInfo:nil];
    return motions;
}
@end

static HMotionSet *HCharacterLibrary(void) {
    static HMotionSet *library;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSError *error=nil;
        for (NSURL *root in HDataDirectories()) {
            NSURL *directory=[root URLByAppendingPathComponent:@"people"];
            if (![NSFileManager.defaultManager fileExistsAtPath:[directory URLByAppendingPathComponent:@"motions.json"].path]) continue;
            library=[HMotionSet load:directory error:&error];break;
        }
        NSCAssert(library,@"Invalid Harbor character library: %@",error);
    });
    return library;
}
NSArray<NSString *> *HCivilianCast(void) { return HCharacterLibrary().civilianCast; }
float HAppearanceHeight(NSString *appearance) { return [HCharacterLibrary() heightForAppearance:appearance]; }
