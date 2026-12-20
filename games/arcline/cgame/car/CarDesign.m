#import "../Racing.h"
#import "../../../../plugins/procedural/Procedural.h"
#import <math.h>

@implementation CarSpec
+ (NSArray<NSString *> *)statNames {
    return @[ @"SPEED", @"THRUST", @"AGILITY", @"ARMOR" ];
}
- (instancetype)initWithRatings:(NSArray<NSNumber *> *)ratings {
    if ((self = [super init])) {
        _ratings = [ratings copy];
        float a = ratings[0].floatValue, b = ratings[1].floatValue, c = ratings[2].floatValue;
        _topSpeed = 84 + 20 * a;
        _thrust = 15 + 8 * b;
        _steeringLock = 0.46f + 0.16f * c;
        _grip = 4.8f + 1.5f * c;
        _armor = ratings[3].floatValue;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    CarSpec *s = [[[self class] allocWithZone:zone] initWithRatings:_ratings];
    s.topSpeed = _topSpeed;
    s.thrust = _thrust;
    s.steeringLock = _steeringLock;
    s.grip = _grip;
    s.armor = _armor;
    return s;
}
@end

static float RandomFloat(SplitMix64 *rng, float lo, float hi) {
    const uint32_t count = (1u << 24) + 1;
    const uint32_t threshold = (uint32_t)(-count) % count;
    uint64_t product;
    do {
        product = (uint64_t)(uint32_t)SplitMix64Next(rng) * count;
    } while ((uint32_t)product < threshold);
    float r = (float)(product >> 32) / (float)(1u << 24);
    return lo + (hi - lo) * r;
}
static NSUInteger RandomIndex(SplitMix64 *rng, NSUInteger count) {
    uint64_t x, low, threshold = (uint64_t)(-count) % count;
    __uint128_t product;
    do {
        x = SplitMix64Next(rng);
        product = (__uint128_t)x * count;
        low = (uint64_t)product;
    } while (low < threshold);
    return (NSUInteger)(product >> 64);
}
static simd_float3 HSV(float h, float s, float v) {
    float hue = (h - floorf(h)) * 6, f = hue - floorf(hue), p = v * (1 - s), q = v * (1 - s * f),
          t = v * (1 - s * (1 - f));
    switch ((int)hue % 6) {
    case 0:
        return (simd_float3){v, t, p};
    case 1:
        return (simd_float3){q, v, p};
    case 2:
        return (simd_float3){p, v, t};
    case 3:
        return (simd_float3){p, q, v};
    case 4:
        return (simd_float3){t, p, v};
    default:
        return (simd_float3){v, p, q};
    }
}

@implementation CarDesign {
    GarageDimensions *_dimensions;
    GarageBuild *_build;
}
- (instancetype)initWithGarage:(GarageBuild *)garage {
    if (!(self = [super init])) return nil;
    _build = [garage copy];
    _dimensions = [[GarageDimensions alloc] initWithBuild:_build];
    _seed = 0;
    _name = @"MY RACER";
    CarPart frame = CarPartSprint;
    [_build partAt:CarSlotFrame result:&frame];
    _maker = CarPartTitle(frame).uppercaseString;
    _className = [_maker stringByAppendingString:@" FRAME"];
    NSMutableString *parts = [NSMutableString string];
    for (NSNumber *slot in CarSlotAllCases()) {
        CarPart part;
        if ([_build partAt:(CarSlot)slot.integerValue result:&part]) [parts appendString:CarPartString(part)];
    }
    NSUInteger hash = 0;
    NSData *data = [parts dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *bytes = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) hash = (hash * 31 + bytes[i]) % 98;
    _number = 2 + hash;
    _spec = [_dimensions.spec copy];
    _hasLivery = NO;
    _primary = GaragePaintRGB([_build paintFor:CarSlotFrame wheel:nil]);
    _accent = GaragePaintRGB([_build paintFor:CarSlotFront wheel:nil]);
    _glow = (simd_float3){.67, .86, 1};
    return self;
}
- (instancetype)initWithSeed:(uint64_t)seed focus:(NSInteger)focus hue:(float)hue budget:(float)budget {
    if (!(self = [super init])) return nil;
    _seed = seed;
    SplitMix64 rng = SplitMix64Make(seed * UINT64_C(0x9E3779B97F4A7C15) + UINT64_C(0xD1B54A32));
    float raw[4], ratings[4], sum = 0;
    for (int i = 0; i < 4; i++) raw[i] = RandomFloat(&rng, 0.25f, 0.75f);
    raw[focus % 4] += RandomFloat(&rng, 0.45f, 0.6f);
    raw[(focus + 1 + RandomIndex(&rng, 3)) % 4] -= 0.12f;
    for (int i = 0; i < 4; i++) sum += raw[i];
    float total = 0;
    int weakest = 0, strongest = 0;
    for (int i = 0; i < 4; i++) {
        ratings[i] = fmaxf(0.12f, fminf(1, raw[i] * budget / sum));
        total += ratings[i];
        if (ratings[i] < ratings[weakest]) weakest = i;
    }
    if (budget - total > 0) ratings[weakest] = fminf(1, ratings[weakest] + budget - total);
    for (int i = 1; i < 4; i++)
        if (ratings[i] > ratings[strongest]) strongest = i;
    _spec = [[CarSpec alloc] initWithRatings:@[ @(ratings[0]), @(ratings[1]), @(ratings[2]), @(ratings[3]) ]];
    NSInteger tail = RandomIndex(&rng, 3);
    float nose = RandomFloat(&rng, 0, 1), rims = RandomFloat(&rng, 0, 1), lip = RandomFloat(&rng, 0, 1),
          aero = RandomFloat(&rng, 0, 1);
    float mean = (ratings[0] + ratings[1] + ratings[2] + ratings[3]) / 4, fast = ratings[0] / mean,
          strong = ratings[1] / mean, agile = ratings[2] / mean, tough = ratings[3] / mean;
    GarageBuild *parts = [GarageBuild new];
    BOOL nimble = agile > 1.1f && agile > tough;
    [parts equip:@(nimble || tough < 0.75f ? CarPartSprint
                   : tough > 1.15f         ? CarPartAtlas
                                           : CarPartVector)
              at:CarSlotFrame];
    [parts equip:@(strong > 1.25f  ? CarPartReactor
                   : strong > 0.9f ? CarPartTwinJet
                                   : CarPartPulse)
              at:CarSlotMotor];
    [parts equip:@(strong > 1.2f                 ? CarPartWideTrack
                   : fast > 1.05f || rims > 0.6f ? CarPartAero
                                                 : CarPartSlick)
              at:CarSlotWheels];
    [parts equip:@(nimble         ? CarPartFork
                   : tough > 1.2f ? CarPartPlow
                   : nose < 0.5f  ? CarPartNeedle
                   : nose < 0.8f  ? CarPartFork
                                  : CarPartPlow)
              at:CarSlotFront];
    [parts equip:@(tail == 2                   ? CarPartTwinTail
                   : tail == 1 || agile > 1.1f ? CarPartFlightDeck
                                               : CarPartCutTail)
              at:CarSlotRear];
    [parts equip:agile > 1.25f                  ? @(CarPartDoubleDeck)
                 : agile > 0.95f || aero > 0.6f ? @(CarPartBridge)
                                                : nil
              at:CarSlotWing];
    [parts equip:fast > 1.15f    ? @(CarPartBlade)
                 : agile > 1.15f ? @(CarPartDivePlanes)
                 : lip > 0.7f    ? @(CarPartBlade)
                                 : nil
              at:CarSlotSplitter];
    float saturation = RandomFloat(&rng, 0.47f, 0.82f), value = RandomFloat(&rng, 0.53f, .91f);
    _primary = HSV(hue, saturation, value);
    float accentShift = RandomFloat(&rng, 0, 1) < 0.5f ? 0.5f : 0.08f;
    float accentJitter = RandomFloat(&rng, -0.04f, 0.04f);
    float accentHue = hue + accentShift + accentJitter;
    _accent = RandomFloat(&rng, 0, 1) < 0.4f ? (simd_float3){.78, .77, .73} : HSV(accentHue, .48f, .53f);
    _glow = HSV(hue + RandomFloat(&rng, 0.42f, 0.58f), 0.31f, 1);
    for (NSNumber *slot in CarSlotAllCases()) {
        CarSlot s = (CarSlot)slot.integerValue;
        [parts paint:GaragePaintMakeRGB(s == CarSlotFrame || s == CarSlotFront || s == CarSlotRear ? _primary
                                                                                                   : _accent)
                  at:s
               wheel:nil];
    }
    _build = parts;
    _dimensions = [[GarageDimensions alloc] initWithBuild:parts];
    _hasLivery = YES;
    _livery = (CarLivery){(NSInteger)(seed % ProceduralTexturesCarLiveryStyles), _accent};
    NSArray *classes = @[ @"INTERCEPTOR", @"DRAGSTER", @"SLIDER", @"BRUISER" ],
            *makers = @[ @"VANTA", @"KORR", @"LYRA", @"BRUNT" ];
    NSArray *models = @[
        @[ @"COMET", @"JAVELIN", @"MERIDIAN", @"ZEPHYR", @"MISTRAL", @"TRACER", @"AURORA", @"PHOTON" ],
        @[ @"SURGE", @"RAMJET", @"TORQUE", @"FURNACE", @"STAMPEDE", @"DYNAMO", @"HOWL", @"PISTON" ],
        @[ @"KITE", @"DART", @"WISP", @"SWALLOW", @"HAIRPIN", @"RIBBON", @"MANTIS", @"FERRET" ],
        @[ @"BULWARK", @"RAMPART", @"MASTIFF", @"IRONSIDE", @"CITADEL", @"BOULDER", @"RHINO", @"GRANITE" ]
    ];
    _className = classes[strongest];
    _maker = makers[strongest];
    _name = [NSString stringWithFormat:@"%@ %@", _maker, models[strongest][RandomIndex(&rng, 8)]];
    _number = 2 + RandomIndex(&rng, 98);
    return self;
}
- (GarageBuild *)build {
    return [_build copy];
}
- (float)halfWidth {
    return fmaxf(_dimensions.track + _dimensions.tyreWidth / 2, _dimensions.bodyHalfWidth);
}
- (float)axle {
    return _dimensions.axle;
}
- (float)frontCollisionExtent {
    return _dimensions.frontExtent;
}
- (float)rearCollisionExtent {
    return _dimensions.rearExtent;
}
- (float)length {
    return _dimensions.frontExtent + _dimensions.rearExtent;
}
- (id)copyWithZone:(NSZone *)zone {
    CarDesign *d = [[[self class] allocWithZone:zone] initWithGarage:_build];
    d->_seed = _seed;
    d->_name = [_name copy];
    d->_className = _className;
    d->_maker = _maker;
    d->_number = _number;
    d->_spec = [_spec copy];
    d->_hasLivery = _hasLivery;
    d->_livery = _livery;
    d->_primary = _primary;
    d->_accent = _accent;
    d->_glow = _glow;
    return d;
}
@end
@implementation CarRoster
+ (NSArray<CarDesign *> *)all {
    NSMutableArray *cars = [NSMutableArray arrayWithCapacity:6];
    for (NSInteger i = 0; i < 6; i++)
        [cars addObject:[[CarDesign alloc] initWithSeed:101 + i * 37
                                                  focus:i
                                                    hue:(float)i * 0.618f + 0.52f
                                                 budget:2.3f]];
    return cars;
}
@end
