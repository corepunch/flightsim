#import "../Racing.h"
#import <math.h>

static NSArray<NSString *> *SlotNames(void) {
    return @[ @"frame", @"front", @"rear", @"motor", @"wheels", @"splitter", @"wing" ];
}
static NSArray<NSString *> *WheelNames(void) {
    return @[ @"FL", @"FR", @"RL", @"RR" ];
}
static NSArray<NSString *> *PartNames(void) {
    return @[
        @"sprint", @"vector", @"atlas", @"needle", @"plow", @"fork", @"cutTail", @"flightDeck", @"twinTail",
        @"pulse", @"twinJet", @"reactor", @"slick", @"aero", @"wideTrack", @"blade", @"divePlanes", @"bridge",
        @"doubleDeck"
    ];
}
static NSArray<NSNumber *> *Cases(NSUInteger count) {
    NSMutableArray *result = [NSMutableArray arrayWithCapacity:count];
    for (NSUInteger i = 0; i < count; i++) [result addObject:@(i)];
    return result;
}
NSString *CarSlotString(CarSlot s) {
    return SlotNames()[(NSUInteger)s];
}
BOOL CarSlotFromString(NSString *s, CarSlot *out) {
    NSUInteger i = [SlotNames() indexOfObject:s];
    if (i == NSNotFound) return NO;
    if (out) *out = (CarSlot)i;
    return YES;
}
NSString *CarSlotJSONObject(CarSlot slot) {
    return CarSlotString(slot);
}
BOOL CarSlotFromJSONObject(id json, CarSlot *slot) {
    return [json isKindOfClass:NSString.class] && CarSlotFromString(json, slot);
}
NSArray<NSNumber *> *CarSlotAllCases(void) {
    return Cases(7);
}
NSArray<NSNumber *> *CarSlotPrimary(void) {
    return Cases(5);
}
NSString *CarSlotTitle(CarSlot s) {
    return CarSlotString(s).uppercaseString;
}
BOOL CarSlotParent(CarSlot s, CarSlot *out) {
    if (s != CarSlotSplitter && s != CarSlotWing) return NO;
    if (out) *out = s == CarSlotSplitter ? CarSlotFront : CarSlotRear;
    return YES;
}
NSArray<NSNumber *> *WheelPositionAllCases(void) {
    return Cases(4);
}
NSString *WheelPositionString(WheelPosition p) {
    return WheelNames()[(NSUInteger)p];
}
BOOL WheelPositionFromString(NSString *s, WheelPosition *out) {
    NSUInteger i = [WheelNames() indexOfObject:s];
    if (i == NSNotFound) return NO;
    if (out) *out = (WheelPosition)i;
    return YES;
}
NSString *WheelPositionJSONObject(WheelPosition position) {
    return WheelPositionString(position);
}
BOOL WheelPositionFromJSONObject(id json, WheelPosition *position) {
    return [json isKindOfClass:NSString.class] && WheelPositionFromString(json, position);
}
BOOL WheelPositionIsFront(WheelPosition p) {
    return p == WheelPositionFrontLeft || p == WheelPositionFrontRight;
}
float WheelPositionSide(WheelPosition p) {
    return p == WheelPositionFrontLeft || p == WheelPositionRearLeft ? -1 : 1;
}
GaragePaint GaragePaintMake(uint32_t hex) {
    return (GaragePaint){hex};
}
GaragePaint GaragePaintMakeRGB(simd_float3 rgb) {
    simd_float3 c = simd_clamp(rgb, (simd_float3){0, 0, 0}, (simd_float3){1, 1, 1}) * 255;
    return GaragePaintMake(((uint32_t)roundf(c.x) << 16) | ((uint32_t)roundf(c.y) << 8) |
                           (uint32_t)roundf(c.z));
}
simd_float3 GaragePaintRGB(GaragePaint p) {
    return (simd_float3){(p.hex >> 16) & 255, (p.hex >> 8) & 255, p.hex & 255} / 255.0f;
}
GaragePaint CarSlotFactoryPaint(CarSlot s) {
    static const uint32_t colors[] = {0x42BBD5, 0xC6DAE9, 0x777FBA, 0xE59253, 0xC8CEDC, 0x9C9CE9, 0xEC4B91};
    return GaragePaintMake(colors[s]);
}
NSArray<NSNumber *> *CarPartAllCases(void) {
    return Cases(19);
}
NSString *CarPartString(CarPart p) {
    return PartNames()[(NSUInteger)p];
}
BOOL CarPartFromString(NSString *s, CarPart *out) {
    NSUInteger i = [PartNames() indexOfObject:s];
    if (i == NSNotFound) return NO;
    if (out) *out = (CarPart)i;
    return YES;
}
NSString *CarPartJSONObject(CarPart part) {
    return CarPartString(part);
}
BOOL CarPartFromJSONObject(id json, CarPart *part) {
    return [json isKindOfClass:NSString.class] && CarPartFromString(json, part);
}
CarSlot CarPartSlot(CarPart p) {
    if (p < CarPartNeedle) return CarSlotFrame;
    if (p < CarPartCutTail) return CarSlotFront;
    if (p < CarPartPulse) return CarSlotRear;
    if (p < CarPartSlick) return CarSlotMotor;
    if (p < CarPartBlade) return CarSlotWheels;
    if (p < CarPartBridge) return CarSlotSplitter;
    return CarSlotWing;
}
NSString *CarPartTitle(CarPart p) {
    return (@[
        @"Sprint", @"Vector", @"Atlas", @"Needle", @"Plow", @"Fork", @"Cut Tail", @"Flight Deck",
        @"Twin Tail", @"Pulse", @"Twin Jet", @"Reactor", @"Slick", @"Aero", @"Wide Track", @"Blade",
        @"Dive Planes", @"Bridge", @"Double Deck"
    ])[p];
}
BOOL CarPartAttachment(CarPart p, CarSlot *out) {
    CarSlot s;
    if (p == CarPartPlow || p == CarPartFork)
        s = CarSlotSplitter;
    else if (p == CarPartFlightDeck || p == CarPartTwinTail)
        s = CarSlotWing;
    else
        return NO;
    if (out) *out = s;
    return YES;
}

NSDictionary *GaragePaintJSONObject(GaragePaint paint) {
    return @{@"hex" : @(paint.hex)};
}
static NSNumber *DecodePaint(id value);
BOOL GaragePaintFromJSONObject(id json, GaragePaint *paint) {
    NSNumber *value = DecodePaint(json);
    if (!value) return NO;
    if (paint) *paint = GaragePaintMake(value.unsignedIntValue);
    return YES;
}

@implementation GarageBuild {
    NSMutableDictionary<NSNumber *, NSNumber *> *_parts, *_paints, *_wheelPaints;
}
- (instancetype)init {
    if ((self = [super init])) {
        _parts = [NSMutableDictionary dictionary];
        _paints = [NSMutableDictionary dictionary];
        _wheelPaints = [NSMutableDictionary dictionary];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    GarageBuild *b = [[[self class] allocWithZone:zone] init];
    b->_parts = [_parts mutableCopy];
    b->_paints = [_paints mutableCopy];
    b->_wheelPaints = [_wheelPaints mutableCopy];
    return b;
}
- (BOOL)partAt:(CarSlot)slot result:(CarPart *)result {
    CarSlot parent, attached;
    CarPart p;
    if (CarSlotParent(slot, &parent) &&
        (![self partAt:parent result:&p] || !CarPartAttachment(p, &attached) || attached != slot))
        return NO;
    NSNumber *value = _parts[@(slot)];
    if (value && CarPartSlot((CarPart)value.integerValue) == slot)
        p = (CarPart)value.integerValue;
    else {
        static const CarPart starter[] = {CarPartSprint, CarPartNeedle, CarPartCutTail, CarPartPulse,
                                          CarPartSlick};
        if (slot > CarSlotWheels) return NO;
        p = starter[slot];
    }
    if (result) *result = p;
    return YES;
}
- (void)equip:(NSNumber *)part at:(CarSlot)slot {
    if (part) {
        CarPart p = (CarPart)part.integerValue;
        CarSlot parent, attachment;
        CarPart parentPart;
        if (p < 0 || p > CarPartDoubleDeck || CarPartSlot(p) != slot) return;
        if (CarSlotParent(slot, &parent) &&
            (![self partAt:parent result:&parentPart] || !CarPartAttachment(parentPart, &attachment) ||
             attachment != slot))
            return;
    }
    _parts[@(slot)] = part;
    for (NSNumber *v in CarSlotAllCases()) {
        CarSlot child = (CarSlot)v.integerValue, parent, attachment;
        CarPart p;
        if (CarSlotParent(child, &parent) && parent == slot &&
            (![self partAt:slot result:&p] || !CarPartAttachment(p, &attachment) || attachment != child))
            [_parts removeObjectForKey:v];
    }
}
- (GaragePaint)paintFor:(CarSlot)slot wheel:(NSNumber *)wheel {
    NSNumber *value = slot == CarSlotWheels && wheel ? _wheelPaints[wheel] : nil;
    value = value ?: _paints[@(slot)];
    return value ? GaragePaintMake(value.unsignedIntValue) : CarSlotFactoryPaint(slot);
}
- (void)paint:(GaragePaint)color at:(CarSlot)slot wheel:(NSNumber *)wheel {
    if (slot == CarSlotWheels) {
        if (wheel) {
            _wheelPaints[wheel] = @(color.hex);
            return;
        }
        [_wheelPaints removeAllObjects];
    }
    _paints[@(slot)] = @(color.hex);
}
- (NSDictionary *)JSONObject {
    NSMutableArray *parts = [NSMutableArray array], *paints = [NSMutableArray array],
                   *wheels = [NSMutableArray array];
    for (NSNumber *key in _parts) {
        [parts addObject:CarSlotString((CarSlot)key.integerValue)];
        [parts addObject:CarPartString((CarPart)_parts[key].integerValue)];
    }
    for (NSNumber *key in _paints) {
        [paints addObject:CarSlotString((CarSlot)key.integerValue)];
        [paints addObject:GaragePaintJSONObject(GaragePaintMake(_paints[key].unsignedIntValue))];
    }
    for (NSNumber *key in _wheelPaints) {
        [wheels addObject:WheelPositionString((WheelPosition)key.integerValue)];
        [wheels addObject:GaragePaintJSONObject(GaragePaintMake(_wheelPaints[key].unsignedIntValue))];
    }
    return @{@"parts" : parts, @"paints" : paints, @"wheelPaints" : wheels};
}
static NSNumber *DecodePaint(id value) {
    if (![value isKindOfClass:NSDictionary.class]) return nil;
    id n = value[@"hex"];
    if (![n isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)n) == CFBooleanGetTypeID())
        return nil;
    double d = [n doubleValue];
    if (!isfinite(d) || d < 0 || d > UINT32_MAX || floor(d) != d) return nil;
    return @((uint32_t)d);
}
- (instancetype)initWithJSONObject:(id)object {
    if (![object isKindOfClass:NSDictionary.class]) return nil;
    id parts = object[@"parts"], paints = object[@"paints"], wheels = object[@"wheelPaints"];
    if (![parts isKindOfClass:NSArray.class] || ![paints isKindOfClass:NSArray.class] ||
        ![wheels isKindOfClass:NSArray.class] || [parts count] % 2 || [paints count] % 2 ||
        [wheels count] % 2)
        return nil;
    if (!(self = [self init])) return nil;
    for (NSUInteger i = 0; i < [parts count]; i += 2) {
        CarSlot s;
        CarPart p;
        if (![parts[i] isKindOfClass:NSString.class] || ![parts[i + 1] isKindOfClass:NSString.class] ||
            !CarSlotFromString(parts[i], &s) || !CarPartFromString(parts[i + 1], &p))
            return nil;
        _parts[@(s)] = @(p);
    }
    for (NSUInteger i = 0; i < [paints count]; i += 2) {
        CarSlot s;
        NSNumber *p = DecodePaint(paints[i + 1]);
        if (![paints[i] isKindOfClass:NSString.class] || !CarSlotFromString(paints[i], &s) || !p) return nil;
        _paints[@(s)] = p;
    }
    for (NSUInteger i = 0; i < [wheels count]; i += 2) {
        WheelPosition w;
        NSNumber *p = DecodePaint(wheels[i + 1]);
        if (![wheels[i] isKindOfClass:NSString.class] || !WheelPositionFromString(wheels[i], &w) || !p)
            return nil;
        _wheelPaints[@(w)] = p;
    }
    return self;
}
+ (instancetype)loadFrom:(NSUserDefaults *)defaults {
    NSData *data = [defaults dataForKey:@"garage.build.v1"];
    id object = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [[self alloc] initWithJSONObject:object] ?: [[self alloc] init];
}
- (void)saveTo:(NSUserDefaults *)defaults {
    NSData *data = [NSJSONSerialization dataWithJSONObject:self.JSONObject options:0 error:nil];
    if (data) [defaults setObject:data forKey:@"garage.build.v1"];
}
@end

NSDictionary *GarageBuildJSONObject(GarageBuild *build) {
    return build.JSONObject;
}
GarageBuild *GarageBuildFromJSONObject(id json) {
    return [[GarageBuild alloc] initWithJSONObject:json];
}

@implementation GarageDimensions
- (instancetype)initWithBuild:(GarageBuild *)build {
    if (!(self = [super init])) return nil;
    CarPart frame = CarPartSprint, wheels = CarPartSlick, front = CarPartNeedle, rear = CarPartCutTail,
            motor = CarPartPulse, splitter, wing;
    [build partAt:CarSlotFrame result:&frame];
    [build partAt:CarSlotWheels result:&wheels];
    [build partAt:CarSlotFront result:&front];
    [build partAt:CarSlotRear result:&rear];
    [build partAt:CarSlotMotor result:&motor];
    BOOL hasSplitter = [build partAt:CarSlotSplitter result:&splitter], hasWing = [build partAt:CarSlotWing
                                                                                         result:&wing];
    simd_float4 rating, wheelRating = {0, 0, 0, 0}, motorRating = {0, 0, 0, 0};
    float offset = 0, depth, width, armor, rearDepth, rearWidth;
    if (frame == CarPartAtlas) {
        _axle = 1.77;
        _bodyWidth = 0.86;
        _deckHeight = 0.67;
        _track = 1.39;
        rating = (simd_float4){0.48, 0.47, 0.38, 0.79};
    } else if (frame == CarPartVector) {
        _axle = 1.41;
        _bodyWidth = 0.72;
        _deckHeight = 0.59;
        _track = 1.17;
        rating = (simd_float4){0.51, 0.51, 0.52, 0.61};
    } else {
        _axle = 1.02;
        _bodyWidth = 0.54;
        _deckHeight = 0.51;
        _track = 0.94;
        rating = (simd_float4){0.48, 0.52, 0.68, 0.35};
    }
    if (wheels == CarPartWideTrack) {
        _frontRadius = 0.49;
        _rearRadius = 0.55;
        _tyreWidth = 0.52;
        offset = 0.17;
        wheelRating = (simd_float4){-0.04, -0.03, 0.12, 0.04};
    } else if (wheels == CarPartAero) {
        _frontRadius = 0.39;
        _rearRadius = 0.43;
        _tyreWidth = 0.33;
        offset = 0.04;
        wheelRating = (simd_float4){0.05, 0, -0.03, 0};
    } else {
        _frontRadius = 0.34;
        _rearRadius = 0.37;
        _tyreWidth = 0.30;
    }
    if (front == CarPartPlow) {
        depth = 0.72;
        width = 0.99;
        armor = 0.11;
    } else if (front == CarPartFork) {
        depth = 0.87;
        width = 1.16;
        armor = 0.07;
    } else {
        depth = 0.40;
        width = 0.54;
        armor = 0;
    }
    if (rear == CarPartFlightDeck) {
        rearDepth = 0.76;
        rearWidth = 1.04;
    } else if (rear == CarPartTwinTail) {
        rearDepth = 0.86;
        rearWidth = 1.14;
    } else {
        rearDepth = 0.39;
        rearWidth = 0.49;
    }
    if (motor == CarPartReactor)
        motorRating = (simd_float4){0.23, 0.11, -0.06, 0};
    else if (motor == CarPartTwinJet)
        motorRating = (simd_float4){0.11, 0.18, 0, 0};
    _track += offset;
    _frontExtent = _axle + 0.23 + depth + (hasSplitter ? 0.27 : 0);
    _rearExtent = _axle + 0.23 + rearDepth + (hasWing && wing == CarPartDoubleDeck ? 0.09 : 0);
    _bodyHalfWidth =
        fmaxf(fmaxf(width, rearWidth), fmaxf(hasSplitter && splitter == CarPartDivePlanes ? 1.27 : 0,
                                             hasWing && wing == CarPartDoubleDeck ? 1.31 : 0));
    rating += wheelRating + motorRating +
              (simd_float4){hasWing && wing == CarPartDoubleDeck ? -0.025f : 0, 0,
                            (hasSplitter ? 0.045f : 0) + (hasWing ? 0.065f : 0), armor};
    _spec = [[CarSpec alloc] initWithRatings:@[
        @(fminf(1, fmaxf(0, rating.x))), @(fminf(1, fmaxf(0, rating.y))), @(fminf(1, fmaxf(0, rating.z))),
        @(fminf(1, fmaxf(0, rating.w)))
    ]];
    return self;
}
- (float)end {
    return _axle + 0.23f;
}
@end
