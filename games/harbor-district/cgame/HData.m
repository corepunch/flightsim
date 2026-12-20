#import "Harbor.h"

NSArray<NSURL *> *HDataDirectories(void) {
    NSMutableArray *roots = [NSMutableArray array];
    NSURL *bundle = NSBundle.mainBundle.resourceURL;
    if (bundle) [roots addObject:[bundle URLByAppendingPathComponent:@"games/harbor-district/data" isDirectory:YES]];
    NSURL *repo = [NSURL fileURLWithPath:NSFileManager.defaultManager.currentDirectoryPath isDirectory:YES];
    [roots addObject:[repo URLByAppendingPathComponent:@"games/harbor-district/data" isDirectory:YES]];
    return roots;
}

NSURL *HDataDirectory(void) {
    NSArray *roots = HDataDirectories();
    for (NSURL *root in roots) if ([NSFileManager.defaultManager fileExistsAtPath:root.path]) return root;
    return roots.lastObject;
}

BOOL HInvalid(NSError **error, NSString *description) {
    if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileReadCorruptFileError
                                       userInfo:@{NSLocalizedDescriptionKey:description}];
    return NO;
}

BOOL HGarageAccessRestricted(NSString *access) {
    return access && [@[@"private", @"customers", @"permit", @"no", @"delivery"] containsObject:access];
}

BOOL HBoolean(id v) { return [v isKindOfClass:NSNumber.class] && CFGetTypeID((__bridge CFTypeRef)v) == CFBooleanGetTypeID(); }
BOOL HNumber(id v) { return [v isKindOfClass:NSNumber.class] && !HBoolean(v) && isfinite([v floatValue]); }
BOOL HString(id v) { return [v isKindOfClass:NSString.class] && [v length] > 0; }

static BOOL Vector(id a, int n) {
    if (![a isKindOfClass:NSArray.class] || [a count] != n) return NO;
    for (id v in a) if (!HNumber(v)) return NO;
    return YES;
}
BOOL HPoint(id a, simd_float2 *v) {
    if (!Vector(a, 2)) return NO;
    *v = (simd_float2){[a[0] floatValue], [a[1] floatValue]};
    return YES;
}
static BOOL Vector3(id a, simd_float3 *v) {
    if (!Vector(a, 3)) return NO;
    *v = (simd_float3){[a[0] floatValue], [a[1] floatValue], [a[2] floatValue]};
    return YES;
}

NSDictionary *HDecodeLayout(NSData *data, NSError **error) {
    simd_float2 spawn;
    NSDictionary *layout = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    if (![layout isKindOfClass:NSDictionary.class] || ![layout[@"city"] isEqual:@"Smena"] ||
        !HString(layout[@"credit"]) || ![layout[@"player"] isKindOfClass:NSDictionary.class] ||
        !HPoint(layout[@"player"][@"position"], &spawn) || !HNumber(layout[@"player"][@"yaw"])) {
        HInvalid(error, @"Invalid district layout"); return nil;
    }
    id bays = layout[@"garages"];
    if (bays && bays != NSNull.null && ![bays isKindOfClass:NSArray.class]) {
        HInvalid(error, @"Invalid district garages"); return nil;
    }
    if ([bays isKindOfClass:NSArray.class]) for (id row in bays) {
        simd_float2 center, inward;
        if (![row isKindOfClass:NSDictionary.class] ||
            !HPoint(row[@"center"], &center) || !HPoint(row[@"inward"], &inward) ||
            fabsf(simd_length(inward)-1) >= .001f ||
            !HNumber(row[@"width"]) || [row[@"width"] floatValue] <= 2.5f ||
            !HNumber(row[@"depth"]) || [row[@"depth"] floatValue] <= 6 ||
            !HNumber(row[@"lintel"]) || [row[@"lintel"] floatValue] <= 2.5f ||
            (row[@"maxHeight"] && row[@"maxHeight"] != NSNull.null &&
                (!HNumber(row[@"maxHeight"]) || [row[@"maxHeight"] floatValue] <= 0))) {
            HInvalid(error, @"Invalid garage dimensions"); return nil;
        }
    }
    return layout;
}

@implementation HSurvey
- (instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error {
    if (!(self = [super init])) return nil;
    _directory = directory ?: [HDataDirectory() URLByAppendingPathComponent:@"maps/smena" isDirectory:YES];
    NSData *data = [NSData dataWithContentsOfURL:[_directory URLByAppendingPathComponent:@"layout.json"] options:0 error:error];
    if (!data) return nil;
    NSDictionary *layout = HDecodeLayout(data, error);
    if (!layout) return nil;
    HPoint(layout[@"player"][@"position"], &_spawn);
    _credit = layout[@"credit"];
    _yaw = [layout[@"player"][@"yaw"] floatValue];
    _city = HCityOpen(_directory, HDataDirectories(), data, error);
    if (!_city) return nil;
    NSMutableArray *gates = [NSMutableArray array];
    NSArray *bays = layout[@"garages"];
    if ([bays isKindOfClass:NSArray.class]) for (NSDictionary *row in bays) {
        HGarageGate *gate = [HGarageGate new];
        simd_float2 center, inward;
        HPoint(row[@"center"], &center);
        HPoint(row[@"inward"], &inward);
        gate.center = center; gate.inward = inward;
        gate.width = [row[@"width"] floatValue]; gate.depth = [row[@"depth"] floatValue];
        gate.lintel = [row[@"lintel"] floatValue]; gate.floor = [_city bed:center];
        gate.maxHeight = HNumber(row[@"maxHeight"]) ? [row[@"maxHeight"] floatValue] : INFINITY;
        gate.restricted = HGarageAccessRestricted(row[@"access"]);
        [gates addObject:gate];
    }
    _gates = [gates copy];
    return self;
}
- (NSData *)missions:(NSError **)error {
    return [NSData dataWithContentsOfURL:[_directory URLByAppendingPathComponent:@"missions.json"] options:0 error:error];
}
@end

@implementation HCarModel {
    simd_float3 _centers[4];
}
- (simd_float3)center:(int)index { return _centers[index]; }
- (float)rearOffset { return _centers[2].z; }
- (float)wheelbase { return self.rearOffset - _centers[0].z; }
- (float)lift { return _seat.y - HCarModel.sedan.seat.y; }

+ (instancetype)sedan {
    static HCarModel *sedan;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        sedan = [HCarModel new];
        sedan.identifier = @"harbor-panel-sedan";
        sedan.radius = .34f;
        sedan.halfSize = (simd_float2){.95f,2.536f};
        sedan.seat = (simd_float3){-.405f,.70f,.06f};
        sedan.hinge = (simd_float2){-.898f,-.89f};
        sedan.height = 1.44055f;
        for (int i = 0; i < 4; i++)
            sedan->_centers[i] = (simd_float3){i%2 ? .8f : -.8f, .34f, i < 2 ? -1.32f : 1.24f};
    });
    return sedan;
}

- (BOOL)read:(NSDictionary *)row bus:(BOOL)bus {
    if (![row isKindOfClass:NSDictionary.class] || !HString(row[@"id"]) ||
        !HNumber(row[@"radius"]) || !HNumber(row[@"height"]) ||
        !HPoint(row[@"halfSize"], &_halfSize) || !HPoint(row[@"hinge"], &_hinge) ||
        !Vector3(row[@"seat"], &_seat) || ![row[@"centers"] isKindOfClass:NSArray.class] ||
        [row[@"centers"] count] != 4) return NO;
    _identifier = row[@"id"]; _radius = [row[@"radius"] floatValue]; _height = [row[@"height"] floatValue];
    for (int i = 0; i < 4; i++)
        if (!Vector3(row[@"centers"][i], &_centers[i]) || _centers[i].y != _radius) return NO;
    if (bus) return _radius >= .35f && _radius <= .5f && self.wheelbase >= 3 && self.wheelbase <= 4.5f &&
        _halfSize.x >= 1 && _halfSize.x <= 1.3f && _halfSize.y >= 3 && _halfSize.y <= 4.5f &&
        _hinge.x == _halfSize.x && _hinge.y < -self.wheelbase/2;
    return [_identifier rangeOfCharacterFromSet:NSCharacterSet.letterCharacterSet.invertedSet].location == NSNotFound &&
        _height > 0 && _radius >= .25f && _radius <= .45f && self.wheelbase >= 2 && self.wheelbase <= 3.25f &&
        _halfSize.x >= .8f && _halfSize.x <= 1.1f && _halfSize.y >= 1.7f && _halfSize.y <= 2.8f &&
        fabsf(_seat.x) < .6f && fabsf(_seat.z) < 1.4f && fabsf(self.lift) < .4f && simd_length(_hinge) < 2.6f;
}
+ (NSArray *)modelsIn:(NSURL *)directory bus:(BOOL)bus error:(NSError **)error {
    NSURL *url = [directory URLByAppendingPathComponent:bus ? @"lineup/buses.json" : @"lineup/fleet.json"];
    NSData *data = [NSData dataWithContentsOfURL:url options:0 error:error];
    if (!data) return nil;
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
    NSMutableArray *models = [NSMutableArray array];
    NSMutableSet *ids = [NSMutableSet set];
    if ([rows isKindOfClass:NSArray.class]) for (NSDictionary *row in rows) {
        HCarModel *model = [self new];
        if (![model read:row bus:bus] || [ids containsObject:model.identifier]) {
            HInvalid(error, @"Invalid vehicle dimensions or duplicate model"); return nil;
        }
        [models addObject:model]; [ids addObject:model.identifier];
    }
    if (!models.count || (bus && ![[models valueForKey:@"identifier"] isEqual:@[@"bus1",@"bus2"]])) {
        HInvalid(error, @"Invalid vehicle lineup"); return nil;
    }
    if (!bus) [models addObject:self.sedan];
    return models;
}
+ (NSArray *)lineupIn:(NSURL *)directory error:(NSError **)error { return [self modelsIn:directory bus:NO error:error]; }
+ (NSArray *)busesIn:(NSURL *)directory error:(NSError **)error { return [self modelsIn:directory bus:YES error:error]; }
@end
