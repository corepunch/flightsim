#import "Harbor.h"
#import <CommonCrypto/CommonDigest.h>
#include <math.h>

static NSDictionary *CharacterData(NSString *file) {
    NSURL *url = [[HDataDirectory() URLByAppendingPathComponent:@"characters"] URLByAppendingPathComponent:file];
    NSData *data = [NSData dataWithContentsOfURL:url];
    id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    return [root isKindOfClass:NSDictionary.class] ? root : nil;
}

static double HJumpDuration(NSDictionary *clock) {
    if (![clock isKindOfClass:NSDictionary.class] || !HNumber(clock[@"frames"]) || !HNumber(clock[@"fps"])) return 0;
    double fps = [clock[@"fps"] doubleValue], count = [clock[@"frames"] doubleValue];
    return fps > 0 && count >= 2 && count == floor(count) ? (count - 1) / fps : 0;
}

@implementation HCharacterRole
- (instancetype)initWithFamily:(NSString *)family rig:(NSString *)rig variants:(NSArray<NSString *> *)variants {
    if (!(self = [super init])) return nil;
    _family = family.copy;
    _rig = rig.copy;
    _variants = variants.copy;
    return self;
}
@end

@implementation HCharacterRoster
+ (instancetype)shared {
    static HCharacterRoster *roster;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ roster = [[self alloc] initWithData:CharacterData(@"cast.json")]; });
    return roster;
}
- (instancetype)initWithData:(NSDictionary *)data {
    if (!(self = [super init])) return nil;
    NSDictionary *families = data[@"families"], *jumps = data[@"jumps"];
    NSArray *civilians = data[@"civilians"];
    NSString *directory = data[@"directory"];
    if (![families isKindOfClass:NSDictionary.class] || families.count != 2 ||
        ![jumps isKindOfClass:NSDictionary.class] || ![civilians isKindOfClass:NSArray.class] ||
        !civilians.count || !HString(directory) || ![directory isEqual:directory.lastPathComponent] ||
        [directory hasPrefix:@"."] || ![data[@"privateLocalOnly"] isEqual:@YES] ||
        !HString(data[@"manifestSHA256"]) || [data[@"manifestSHA256"] length] != 64) return nil;
    _directory = directory.copy;
    _manifestSHA256 = [data[@"manifestSHA256"] copy];
    _patrolFamily = [([NSUserDefaults.standardUserDefaults stringForKey:@"HarborPatrol"] ?: data[@"player"]) copy];
    _standingJump = HJumpDuration(jumps[@"jump"]);
    _runningJump = HJumpDuration(jumps[@"jump-running"]);
    if (!HString(_patrolFamily) || !families[_patrolFamily] || !_standingJump || !_runningJump) return nil;
    NSMutableDictionary *roles = [NSMutableDictionary dictionary];
    NSMutableArray *order = [NSMutableArray array];
    for (NSString *family in @[@"male", @"female"]) {
        NSDictionary *description = families[family];
        if (![description isKindOfClass:NSDictionary.class] || !HString(description[@"rig"]) ||
            !HString(description[@"patrol"])) return nil;
        NSString *key = [@"patrol-" stringByAppendingString:family];
        roles[key] = [[HCharacterRole alloc] initWithFamily:family rig:description[@"rig"]
                                                  variants:@[description[@"patrol"]]];
    }
    if ([families[@"male"][@"rig"] isEqual:families[@"female"][@"rig"]]) return nil;
    for (NSDictionary *row in civilians) {
        if (![row isKindOfClass:NSDictionary.class]) return nil;
        NSString *role = row[@"id"], *family = row[@"family"];
        NSArray *variants = row[@"variants"];
        if (!HString(role) || [role isEqual:@"player"] || roles[role] ||
            !HString(family) || !families[family] || ![variants isKindOfClass:NSArray.class] || !variants.count) return nil;
        for (id model in variants) if (!HString(model)) return nil;
        [order addObject:role];
        roles[role] = [[HCharacterRole alloc] initWithFamily:family rig:families[family][@"rig"]
                                                   variants:variants];
    }
    if (!roles[@"street"] || !roles[@"local"]) return nil;
    _civilianCast = order.copy;
    _roles = roles.copy;
    return self;
}
@end

NSDictionary<NSString *, NSString *> *HGroundMotionPin(void) {
    NSDictionary *pin = CharacterData(@"ground-motion.json");
    for (NSString *key in @[@"directory", @"file"])
        if (!HString(pin[key]) || ![pin[key] isEqual:[pin[key] lastPathComponent]] || [pin[key] hasPrefix:@"."]) return nil;
    return [pin[@"privateLocalOnly"] isEqual:@YES] && HString(pin[@"SHA256"]) ? pin : nil;
}

NSArray<NSString *> *HCivilianCast(void) { return HCharacterRoster.shared.civilianCast; }
NSString *HAppearanceFamily(NSString *appearance) {
    HCharacterRoster *roster = HCharacterRoster.shared;
    return [appearance isEqual:@"player"] ? roster.patrolFamily : roster.roles[appearance].family;
}

@interface HBenchMotion ()
@property(nonatomic, readwrite) float frames,idleStart,idleEnd;
@property(nonatomic, copy) NSData *root;
@end
@implementation HBenchMotion
- (simd_float2)rootAtFrame:(float)frame {
    float f = HClamp(frame, 0, self.frames - 1);
    NSInteger lo = (NSInteger)floorf(f), hi = MIN((NSInteger)self.frames - 1, lo + 1);
    const simd_float2 *points = self.root.bytes;
    return points[lo] + (f - lo) * (points[hi] - points[lo]);
}
@end

// The recorded contact path requires this exact street fixture.
static BOOL HBenchFileMatches(NSURL *url, NSString *hash) {
    if (!HString(hash) || hash.length != 64) return NO;
    NSData *file = [NSData dataWithContentsOfURL:url];
    if (file.length < 32 || file.length > 1024 * 1024) return NO;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];
    CC_SHA256(file.bytes, (CC_LONG)file.length, digest);
    NSMutableString *hex = [NSMutableString string];
    for (int i = 0; i < CC_SHA256_DIGEST_LENGTH; ++i) [hex appendFormat:@"%02x", digest[i]];
    return [hex isEqual:hash];
}

static HBenchMotion *HBenchPath(NSDictionary *data, NSArray *samples) {
    if (!HNumber(data[@"frames"]) || !HNumber(data[@"idleStart"]) || !HNumber(data[@"idleEnd"])) return nil;
    NSInteger frames = [data[@"frames"] integerValue];
    NSInteger start = [data[@"idleStart"] integerValue], end = [data[@"idleEnd"] integerValue];
    if (frames < 31 || frames > 300 || start < 20 || end <= start || end >= frames - 20 ||
        ![samples isKindOfClass:NSArray.class] || samples.count != frames) return nil;

    NSMutableData *points = [NSMutableData dataWithLength:frames * sizeof(simd_float2)];
    simd_float2 *path = points.mutableBytes;
    for (NSInteger i = 0; i < frames; ++i) {
        NSArray *pair = samples[i];
        if (![pair isKindOfClass:NSArray.class] || pair.count != 2 || !HNumber(pair[0]) || !HNumber(pair[1])) return nil;
        simd_float2 point = { [pair[0] floatValue] * .001f, [pair[1] floatValue] * .001f };
        if (fabsf(point.x) > .12f || point.y < .13f || point.y > .82f ||
            (i && simd_distance(path[i - 1], point) > .07f)) return nil;
        path[i] = point;
    }
    if (simd_distance(path[start], path[end]) > .02f ||
        fabsf(path[0].y - .68f) > .02f || path[frames - 1].y < .7f) return nil;

    HBenchMotion *motion = [HBenchMotion new];
    motion.frames = frames;
    motion.idleStart = start;
    motion.idleEnd = end;
    motion.root = points;
    return motion;
}

// The city advances horizontal travel. The character pack owns the seated poses.
HBenchMotion *HBenchMotionForAppearance(NSString *appearance) {
    if (!appearance || [appearance isEqual:@"player"]) return nil;
    static NSDictionary<NSString *, HBenchMotion *> *paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSDictionary *data = CharacterData(@"bench.json");
        NSURL *mesh = [HDataDirectory() URLByAppendingPathComponent:@"street-props/bench.hprop"];
        if (![data[@"paths"] isKindOfClass:NSDictionary.class] ||
            ![data[@"source"] isKindOfClass:NSDictionary.class] ||
            ![data[@"source"][@"sha256"] isEqual:@"1acd3e21201c577a182d2ac144d3f513ee5e6cb7e7510e3dfbce991a21817b63"] ||
            ![data[@"fps"] isEqual:@30] || !HBenchFileMatches(mesh, data[@"benchMeshSha256"])) return;
        NSMutableDictionary *valid = [NSMutableDictionary dictionary];
        for (NSString *role in HCivilianCast()) {
            HBenchMotion *motion = HBenchPath(data, data[@"paths"][role]);
            if (motion) valid[role] = motion;
        }
        paths = valid.copy;
    });
    return paths[appearance];
}
