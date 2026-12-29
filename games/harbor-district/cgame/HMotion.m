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

@interface HMotionSet ()
@property(nonatomic, readwrite, copy) NSString *localManifestSHA256;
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
        BOOL roles=data[@"player"] || data[@"ward"] || data[@"pike"];
        _playerAppearance=roles ? HMotionString(data[@"player"]) : @"player";
        _wardAppearance=roles ? HMotionString(data[@"ward"]) : @"local";
        _pikeAppearance=roles ? HMotionString(data[@"pike"]) : @"street";
        if (!_playerAppearance.length || !_wardAppearance.length || !_pikeAppearance.length) return nil;
        NSCharacterSet *invalid=[NSCharacterSet characterSetWithCharactersInString:
            roles ? @"abcdefghijklmnopqrstuvwxyz-" : @"abcdefghijklmnopqrstuvwxyz"].invertedSet;
        NSMutableDictionary *cast=[NSMutableDictionary dictionary];
        NSMutableArray *civilians=[NSMutableArray array];
        for (id raw in data[@"cast"]) {
            NSDictionary *row=HMotionDictionary(raw);
            NSString *key=HMotionString(row[@"key"]),*motion=HMotionString(row[@"motion"]);
            NSNumber *height=HMotionNumber(row[@"height"]);
            if (!key.length || [key rangeOfCharacterFromSet:invalid].location!=NSNotFound ||
                (roles && (!motion || ![key hasPrefix:[motion stringByAppendingString:@"-"]] ||
                           [key hasSuffix:@"-"] || [key containsString:@"--"])) ||
                cast[key] || !height || !(height.floatValue>=1.45f && height.floatValue<=2.10f) ||
                !([motion isEqualToString:@"male"] || [motion isEqualToString:@"female"])) return nil;
            cast[key]=row;
            if (![key isEqualToString:_playerAppearance]) [civilians addObject:key];
        }
        if (![cast[_playerAppearance][@"motion"] isEqualToString:@"male"] ||
            ![civilians containsObject:_wardAppearance] || ![civilians containsObject:_pikeAppearance] ||
            [_wardAppearance isEqualToString:_pikeAppearance]) return nil;
        _cast=[cast copy];_civilianCast=[civilians copy];
    }
    return self;
}

// An explicit roster must supply the same roles, native heights and calibrated
// actions to the simulation and the renderer. The stock USDZ catalog remains
// independent, including for older packs that only replace visual profiles.
+ (instancetype)motionsForLocalManifest:(NSDictionary *)manifest {
    if (!HMotionDictionary(manifest)) return nil;
    NSNumber *schema=HMotionNumber(manifest[@"schema"]);
    if ((![schema isEqual:@2] && ![schema isEqual:@3]) ||
        manifest[@"privateLocalOnly"] != (__bridge id)kCFBooleanTrue) return nil;
    NSDictionary *config=HMotionDictionary(manifest[@"harbor"]);
    NSDictionary *motions=HMotionDictionary(config[@"motions"]);
    NSDictionary *vehicles=HMotionDictionary(config[@"vehicleMotion"]);
    NSDictionary *fits=HMotionDictionary(vehicles[@"vehicles"]);
    NSDictionary *bench=HMotionDictionary(config[@"bench"]);
    NSDictionary *looks=HMotionDictionary(manifest[@"appearances"]);
    NSDictionary *profiles=HMotionDictionary(manifest[@"profiles"]);
    if (![HMotionNumber(config[@"version"]) isEqual:@1] || !motions[@"player"] ||
        ![HMotionNumber(vehicles[@"version"]) isEqual:@2] ||
        !HMotionNumber(vehicles[@"referenceCushion"]) ||
        fabsf([vehicles[@"referenceCushion"] floatValue]-HVehicleSeatReferenceCushion)>.0001f ||
        !fits.count || !bench || !looks.count || looks.count!=profiles.count) return nil;
    HMotionSet *result=[[self alloc] initWithJSON:motions];
    if (!result || result->_cast.count!=looks.count || result.civilianCast.count!=bench.count) return nil;
    for (NSString *key in result->_cast) {
        NSDictionary *row=result->_cast[key], *look=HMotionDictionary(looks[key]);
        NSDictionary *profile=HMotionDictionary(profiles[key]);
        if (![row[@"motion"] isEqual:look[@"family"]] || ![row[@"motion"] isEqual:profile[@"family"]] ||
            ![look[@"variants"] isEqual:@[key]] ||
            !HMotionNumber(profile[@"height"]) || fabs([profile[@"height"] doubleValue]-[row[@"height"] doubleValue])>1e-6) return nil;
        if ([key isEqual:result.playerAppearance]) {
            if (bench[key] || look[@"actionSet"]) return nil;
        } else if (!HMotionString(bench[key]).length || ![bench[key] isEqual:look[@"actionSet"]]) return nil;
    }
    for (NSString *model in fits) {
        NSDictionary *fit=HMotionDictionary(fits[model]);
        for (NSString *slot in @[@"driver",@"passenger"]) {
            NSArray *keys=fit[slot];
            if (![keys isKindOfClass:NSArray.class] || !keys.count || keys.count>result.civilianCast.count ||
                [NSSet setWithArray:keys].count!=keys.count) return nil;
            for (id key in keys) if (![result.civilianCast containsObject:key]) return nil;
        }
    }
    result->_vehicleFits=fits;
    result->_benchSources=bench;
    return result;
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

static HMotionSet *HStockMotions(void) {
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
NSURL *HLocalCharacterPackURL(void) {
#if TARGET_OS_OSX
    static NSURL *url;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSString *path=[NSUserDefaults.standardUserDefaults stringForKey:@"HarborCharacterPack"] ?:
                       NSProcessInfo.processInfo.environment[@"HARBOR_LOCAL_CHARACTER_PACK"];
        if (path.length) url=[NSURL fileURLWithPath:path];
    });
    return url;
#else
    return nil;
#endif
}

static NSString *HMotionDigest(NSData *file) {
    unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(file.bytes,(CC_LONG)file.length,digest);
    NSMutableString *hex=[NSMutableString stringWithCapacity:64];
    for (int i=0;i<CC_SHA256_DIGEST_LENGTH;++i) [hex appendFormat:@"%02x",digest[i]];
    return hex;
}

// Only the immutable simulation catalog lives across sessions. The selected
// skins and their Metal resources belong to each character visual library.
HMotionSet *HActiveMotions(void) {
    static HMotionSet *library;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSURL *url=HLocalCharacterPackURL();
        if (url) {
            NSNumber *size=nil;
            if (![url getResourceValue:&size forKey:NSURLFileSizeKey error:NULL] || size.unsignedLongLongValue>256*1024) return;
            NSData *data=[NSData dataWithContentsOfURL:url];
            NSDictionary *pack=data ? HMotionDictionary([NSJSONSerialization JSONObjectWithData:data options:0 error:NULL]) : nil;
            if (!pack) return;
            if (pack[@"harbor"]) {
                library=[HMotionSet motionsForLocalManifest:pack];
                library.localManifestSHA256=HMotionDigest(data);
                return;
            }
        }
        library=HStockMotions();
    });
    return library;
}
NSString *HPlayerAppearance(void) { return HActiveMotions().playerAppearance; }
NSString *HWardAppearance(void) { return HActiveMotions().wardAppearance; }
NSString *HPikeAppearance(void) { return HActiveMotions().pikeAppearance; }
NSArray<NSString *> *HCivilianCast(void) { return HActiveMotions().civilianCast; }
float HAppearanceHeight(NSString *appearance) { return [HActiveMotions() heightForAppearance:appearance]; }
NSString *HAppearanceFamily(NSString *appearance) {
    HMotionSet *library=HActiveMotions(), *family=[library motionForAppearance:appearance];
    if (!family) return nil;
    return family == library ? @"male" : family == library.female ? @"female" : nil;
}

@interface HBenchMotion ()
@property(nonatomic, readwrite, copy) NSString *take;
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
    return [HMotionDigest(file) isEqual:hash];
}
HBenchMotion *HBenchMotionForAppearance(NSString *appearance) {
    if(!appearance||[appearance isEqualToString:HPlayerAppearance()])return nil;
    // The local rig uses an authored action set matched to the same seat
    // path. Validate the original capture and body under their original key.
    NSDictionary *sources=HActiveMotions().benchSources;
    if (sources) {
        NSString *source=sources[appearance];
        HMotionSet *stock=HStockMotions();
        if (!source || [source isEqual:stock.playerAppearance] ||
            ![stock motionForAppearance:source] ||
            ([stock motionForAppearance:source]==stock.female)!=[HAppearanceFamily(appearance) isEqual:@"female"]) return nil;
        appearance=source;
    }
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
    if(!manifest)return nil;id existing=cache[appearance];if(existing)return existing==NSNull.null?nil:existing;
    cache[appearance]=NSNull.null;NSDictionary *row=HMotionDictionary(HMotionDictionary(manifest[@"cast"])[appearance]);
    NSString *take=HMotionString(row[@"take"]),*hash=HMotionString(row[@"sha256"]);
    if(![take isEqual:[@"bench-" stringByAppendingString:appearance]]||hash.length!=64||
       !HNumber(row[@"height"])||fabsf([row[@"height"] floatValue]-[HStockMotions() heightForAppearance:appearance])>.001f||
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
    if(!HBenchFileMatches([directory URLByAppendingPathComponent:[take stringByAppendingPathExtension:@"usdz"]],hash,1024*1024))return nil;
    HBenchMotion *motion=[HBenchMotion new];motion.take=take;motion.frames=frames;motion.idleStart=a;motion.idleEnd=b;motion.root=points;cache[appearance]=motion;return motion;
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

