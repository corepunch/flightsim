#import "Harbor.h"
#import "Shared.h"

NSArray<NSURL *> *HDataDirectories(void) {
    return FSGameResourceDirectories(@"harbor-district", @"data");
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

static NSDictionary *HCheckedLayout(NSDictionary *layout, NSError **error) {
    simd_float2 spawn;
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

NSDictionary *HDecodeLayout(NSData *data,NSError **error) {
    return HCheckedLayout([[[HCityLayoutInput alloc]initWithData:data] dictionaryWithError:error],error);
}
@implementation HSurvey
- (instancetype)initWithDirectory:(NSURL *)directory error:(NSError **)error {
    if (!(self = [super init])) return nil;
    NSError *failure=nil;BOOL ready=NO;
    // Do not keep the transient decoded JSON alive during actor creation
    // and initial renderer upload, even on a caller's long-lived event pool.
    @autoreleasepool {ready=[self readSurvey:directory error:&failure];}
    if(!ready){if(error)*error=failure;return nil;}
    return self;
}
- (BOOL)readSurvey:(NSURL *)directory error:(NSError **)error {
    _directory = directory ?: [HDataDirectory() URLByAppendingPathComponent:@"maps/smena" isDirectory:YES];
    NSData *data = [NSData dataWithContentsOfURL:[_directory URLByAppendingPathComponent:@"layout.json"] options:0 error:error];
    if (!data) return NO;
    HCityLayoutInput *input=[[HCityLayoutInput alloc]initWithData:data];
    NSDictionary *layout=HCheckedLayout([input dictionaryWithError:error],error);
    if (!layout) return NO;
    HPoint(layout[@"player"][@"position"], &_spawn);
    _credit = layout[@"credit"];
    _yaw = [layout[@"player"][@"yaw"] floatValue];
    _city = HCityOpenLayout(_directory,HDataDirectories(),input,error);
    if (!_city) return NO;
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
    return YES;
}
- (NSData *)missions:(NSError **)error {
    return [NSData dataWithContentsOfURL:[_directory URLByAppendingPathComponent:@"missions.json"] options:0 error:error];
}
@end

// The original kinematic cookbook uses the nominal 1.79m actor and
// actual .48m front cushion. The model's existing physics datum is unchanged.
const float HVehicleSeatReferenceHeight=1.79f,HVehicleSeatReferenceCushion=.48f;

NSArray<NSString *> *HVehicleEntryProfiles(void) {
    return @[@"normal",@"low",@"short",@"van",@"raised",@"raised-short"];
}
NSArray<NSString *> *HVehicleSeatProfiles(void) {
    return @[@"normal",@"low",@"short",@"van"];
}
NSString *HVehicleTake(NSString *base,NSString *profile) {
    return !profile.length||[profile isEqualToString:@"normal"] ? base :
           [NSString stringWithFormat:@"%@-%@",base,profile];
}

NSArray<NSString *> *HVehicleOccupantCast(HCarModel *model,BOOL passenger) {
    // Public buses have no authored player door tracks; retain their
    // normal existing cast. Passenger cars use actual skin/roof/grip fits.
    if([model.identifier hasPrefix:@"bus"])return HCivilianCast();
    static NSDictionary *fits;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        NSURL *url=[[HDataDirectory() URLByAppendingPathComponent:@"people"] URLByAppendingPathComponent:@"vehicle-motion.json"];
        NSData *bytes=[NSData dataWithContentsOfURL:url];
        id json=bytes?[NSJSONSerialization JSONObjectWithData:bytes options:0 error:NULL]:nil;
        if(![json isKindOfClass:NSDictionary.class]||[json[@"version"] integerValue]!=1||
           fabsf([json[@"referenceHeight"] floatValue]-HVehicleSeatReferenceHeight)>.0001f||
           fabsf([json[@"referenceCushion"] floatValue]-HVehicleSeatReferenceCushion)>.0001f||
           ![json[@"vehicles"] isKindOfClass:NSDictionary.class])return;
        fits=json[@"vehicles"];
    });
    id row=fits[model.identifier];
    if(![row isKindOfClass:NSDictionary.class])return @[];
    id cast=row[passenger?@"passenger":@"driver"];
    if(![cast isKindOfClass:NSArray.class]||[NSSet setWithArray:cast].count!=[cast count])return @[];
    for(id key in cast)if(![key isKindOfClass:NSString.class]||![HCivilianCast() containsObject:key])return @[];
    return cast;
}

@implementation HCarModel {
    simd_float3 _centers[4];
}
- (simd_float3)center:(int)index { return _centers[index]; }
- (float)rearOffset { return _centers[2].z; }
- (float)wheelbase { return self.rearOffset - _centers[0].z; }
- (float)lift { return _seat.y - HCarModel.sedan.seat.y; }
- (float)seatLift { return _seatCushion-HVehicleSeatReferenceCushion; }
- (simd_float2)doorGripAtOpening:(float)opening {
    float a=_doorAngle*opening,c=cosf(a),s=sinf(a);
    simd_float2 d=_doorHandle-_hinge;
    return _hinge+(simd_float2){c*d.x+s*d.y,-s*d.x+c*d.y};
}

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
        sedan.seatCushion=.48f;sedan.doorAngle=-1.08f;
        sedan.doorHandle=(simd_float2){-.948f,-.025f};
        sedan.seatProfile=@"normal";sedan.entryProfile=@"normal";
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
    if (bus) {
        // Bus driver's actual fabric top is 1.01m; no player door motion.
        _seatCushion=_seat.y-.01f;_doorAngle=-1.08f;_doorHandle=_hinge;
        _seatProfile=@"van";_entryProfile=@"van";
        return _radius >= .35f && _radius <= .5f && self.wheelbase >= 3 && self.wheelbase <= 4.5f &&
        _halfSize.x >= 1 && _halfSize.x <= 1.3f && _halfSize.y >= 3 && _halfSize.y <= 4.5f &&
        _hinge.x == _halfSize.x && _hinge.y < -self.wheelbase/2;
    }
    id o=row[@"occupant"];simd_float2 anchor;simd_float3 handle;
    if(![o isKindOfClass:NSDictionary.class]||!HNumber(o[@"cushion"])||
       !HNumber(o[@"angle"])||!HString(o[@"seatProfile"])||!HString(o[@"entryProfile"])||!HPoint(o[@"seatXZ"],&anchor)||!Vector3(o[@"outer"],&handle)||
       simd_distance(anchor,(simd_float2){_seat.x,_seat.z})>.0001f||
       ![HVehicleSeatProfiles() containsObject:o[@"seatProfile"]]||
       ![HVehicleEntryProfiles() containsObject:o[@"entryProfile"]])return NO;
    _seatCushion=[o[@"cushion"] floatValue];_doorAngle=[o[@"angle"] floatValue];
    _doorHandle=(simd_float2){handle.x,handle.z};
    _seatProfile=[o[@"seatProfile"] copy];_entryProfile=[o[@"entryProfile"] copy];
    if(_seatCushion<.25f||_seatCushion>1.2f||_doorAngle>-.6f||_doorAngle< -1.6f||
       simd_distance(_doorHandle,_hinge)>1.6f||simd_distance(_doorHandle,_hinge)<.2f)return NO;
    if(![_entryProfile isEqual:_seatProfile]&&!([_seatProfile isEqual:@"normal"]&&[_entryProfile isEqual:@"raised"])&&
       !([_seatProfile isEqual:@"short"]&&[_entryProfile isEqual:@"raised-short"]))return NO;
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
    if (!bus) {
        [models addObject:self.sedan];
        for(HCarModel *model in models)
            if(!HVehicleOccupantCast(model,NO).count||!HVehicleOccupantCast(model,YES).count) {
                HInvalid(error,@"Missing measured vehicle occupant fit");return nil;
            }
    }
    return models;
}
+ (NSArray *)lineupIn:(NSURL *)directory error:(NSError **)error { return [self modelsIn:directory bus:NO error:error]; }
+ (NSArray *)busesIn:(NSURL *)directory error:(NSError **)error { return [self modelsIn:directory bus:YES error:error]; }
@end
