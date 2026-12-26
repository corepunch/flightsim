#import "Harbor.h"
#import <CommonCrypto/CommonDigest.h>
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

@end

@implementation HMotionSet {
    NSDictionary<NSString *,NSDictionary *> *_cast;
}
- (instancetype)initFamily:(NSDictionary *)data female:(BOOL)female {
    NSString *suffix=female ? @"-female" : @"";
    NSString *idle=[@"idle" stringByAppendingString:suffix];
    if (![idle isEqualToString:HMotionString(data[@"idle"])]) return nil;
    if ((self=[super init])) {
        _idle=idle;
        _jump=@"jump";
        _walk=[[HMovement alloc] initWithJSON:data[@"walk"] take:[@"walk" stringByAppendingString:suffix]];
        _run=[[HMovement alloc] initWithJSON:data[@"run"] take:[@"run" stringByAppendingString:suffix]];
        if (!_walk || !_run) return nil;
        _civilianCast=@[];
    }
    return self;
}

- (instancetype)initWithJSON:(id)json {
    NSDictionary *data=HMotionDictionary(json);
    if (![@"jump" isEqualToString:HMotionString(data[@"jump"])]) return nil;
    if ((self=[self initFamily:data female:NO])) {
        _female=[[HMotionSet alloc] initFamily:HMotionDictionary(data[@"female"]) female:YES];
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
NSString *HAppearanceFamily(NSString *appearance) {
    HMotionSet *library=HCharacterLibrary(), *family=[library motionForAppearance:appearance];
    return family == library ? @"male" : family == library.female ? @"female" : nil;
}

@interface HBenchMotion ()
@property(nonatomic, readwrite, copy) NSString *take;
@property(nonatomic, readwrite) NSURL *takeURL;
@property(nonatomic, readwrite) float frames,idleStart,idleEnd;
@property(nonatomic, copy) NSData *root;
@end
@implementation HBenchMotion
- (simd_float2)rootAtFrame:(float)frame {
    float f=HClamp(frame,0,self.frames-1);NSInteger lo=(NSInteger)floorf(f),hi=MIN((NSInteger)self.frames-1,lo+1);
    const simd_float2 *points=self.root.bytes;return points[lo]+(f-lo)*(points[hi]-points[lo]);
}
@end

// Optional but fail-closed. A missing or corrupt clip does not create a seated
// actor. The only approved runtime take is the exact cooked CC BY recording.
static BOOL HBenchFileMatches(NSURL *url,NSString *hash,NSUInteger maximum) {
    if(!HString(hash)||hash.length!=64)return NO;
    NSData *file=[NSData dataWithContentsOfURL:url];if(file.length<32||file.length>maximum)return NO;
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(file.bytes,(CC_LONG)file.length,digest);
    NSMutableString *hex=[NSMutableString string];for(int i=0;i<CC_SHA256_DIGEST_LENGTH;++i)[hex appendFormat:@"%02x",digest[i]];
    return [hex isEqual:hash];
}
static HBenchMotion *HReadBenchMotion(NSString *appearance,NSDictionary *manifest,NSURL *directory) {
    NSDictionary *row=HMotionDictionary(HMotionDictionary(manifest[@"cast"])[appearance]);
    NSString *take=HMotionString(row[@"take"]),*hash=HMotionString(row[@"sha256"]);
    if(![take isEqual:[@"bench-" stringByAppendingString:appearance]]||hash.length!=64||
       !HNumber(row[@"height"])||fabsf([row[@"height"] floatValue]-HAppearanceHeight(appearance))>.001f||
       !HBenchFileMatches([directory URLByAppendingPathComponent:[appearance stringByAppendingPathExtension:@"usdz"]],row[@"bodySha256"],4*1024*1024))return nil;
    if(!HNumber(manifest[@"frames"])||!HNumber(manifest[@"idleStart"])||!HNumber(manifest[@"idleEnd"]))return nil;
    NSInteger frames=[manifest[@"frames"] integerValue],a=[manifest[@"idleStart"] integerValue],b=[manifest[@"idleEnd"] integerValue];
    NSArray *samples=row[@"rootMM"];if(frames<31||frames>300||a<20||b<=a||b>=frames-20||![samples isKindOfClass:NSArray.class]||samples.count!=frames)return nil;
    NSMutableData *points=[NSMutableData dataWithCapacity:frames*sizeof(simd_float2)];simd_float2 previous={0,0};
    for(NSArray *pair in samples){if(![pair isKindOfClass:NSArray.class]||pair.count!=2||!HNumber(pair[0])||!HNumber(pair[1]))return nil;
        simd_float2 q={[pair[0] floatValue]*.001f,[pair[1] floatValue]*.001f};
        if(fabsf(q.x)>.12f||q.y<.13f||q.y>.82f||(points.length&&simd_distance(previous,q)>.07f))return nil;
        [points appendBytes:&q length:sizeof(q)];previous=q;}
    const simd_float2 *q=points.bytes;if(simd_distance(q[a],q[b])>.02f||fabsf(q[0].y-.68f)>.02f||q[frames-1].y<.7f)return nil;
    NSURL *takeURL=[directory URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]];
    if(!HBenchFileMatches(takeURL,hash,1024*1024))return nil;
    HBenchMotion *motion=[HBenchMotion new];motion.take=take;motion.takeURL=takeURL;motion.frames=frames;motion.idleStart=a;motion.idleEnd=b;motion.root=points;return motion;
}

HBenchMotion *HBenchMotionForAppearance(NSString *appearance) {
    if(!appearance||[appearance isEqualToString:@"player"])return nil;
    static NSDictionary *manifest;static NSURL *directory;static NSMutableDictionary *cache;static dispatch_once_t once;
    dispatch_once(&once,^{
        cache=[NSMutableDictionary dictionary];
        for(NSURL *root in HDataDirectories()) {
            NSURL *dir=[root URLByAppendingPathComponent:@"people"];
            if(![NSFileManager.defaultManager fileExistsAtPath:[dir URLByAppendingPathComponent:@"motions.json"].path])continue;
            directory=dir;NSData *data=[NSData dataWithContentsOfURL:[dir URLByAppendingPathComponent:@"bench-motion.json"]];
            if(data)manifest=HMotionDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:nil]);break;
        }
        if(!HNumber(manifest[@"version"])||[manifest[@"version"] intValue]!=1||![manifest[@"source"] isKindOfClass:NSDictionary.class]||
           ![manifest[@"source"][@"sha256"] isEqual:@"1acd3e21201c577a182d2ac144d3f513ee5e6cb7e7510e3dfbce991a21817b63"]||
           !HNumber(manifest[@"fps"])||[manifest[@"fps"] intValue]!=30||
           !HBenchFileMatches([[directory URLByDeletingLastPathComponent] URLByAppendingPathComponent:@"street-props/bench.hprop"],manifest[@"benchMeshSha256"],1024*1024))manifest=nil;
    });
    if (!manifest) return nil;
    @synchronized(cache) {
        id existing=cache[appearance];
        if (existing) return existing==NSNull.null ? nil : existing;
    }
    HBenchMotion *motion=HReadBenchMotion(appearance,manifest,directory);
    @synchronized(cache) {
        id existing=cache[appearance];
        if (existing) return existing==NSNull.null ? nil : existing;
        cache[appearance]=motion ?: NSNull.null;
    }
    return motion;
}

// Resident clothing is a stable visual subdivision of an existing
// appearance; it does not change the actor's casting, movement or route.
NSUInteger HResidentClothVariant(NSString *identity) {
    if (![identity hasPrefix:@"resident-"] || identity.length<=9) return 0;
    const unsigned char *p=(const unsigned char *)identity.UTF8String+9;
    uint32_t h=2166136261u;
    while (*p) {
        if (*p<'0'||*p>'9') return 0;
        h^=*p++; h*=16777619u;
    }
    h^=h>>16;h*=0x7feb352du;h^=h>>15;h*=0x846ca68bu;h^=h>>16;
    return h&3u;
}

