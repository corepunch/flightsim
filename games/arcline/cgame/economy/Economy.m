#import "../Racing.h"
#import "../../../../plugins/procedural/Procedural.h"

// GarageBuild's Codable representation is provided by the Car module.
extern NSDictionary *GarageBuildJSONObject(GarageBuild *build);
extern GarageBuild *_Nullable GarageBuildFromJSONObject(id object);

NSInteger RacePrizesLAN(NSInteger position, BOOL finished) {
    return !finished       ? 0
           : position == 1 ? 900
           : position == 2 ? 500
           : position == 3 ? 300
           : position >= 4 ? 150
                           : 0;
}
NSArray<NSNumber *> *CarClassAllCases(void) {
    return @[ @0, @1, @2, @3, @4 ];
}
NSInteger CarClassCap(CarClass c) {
    static NSInteger caps[] = {449, 529, 609, 689, 999};
    return caps[c];
}
NSString *CarClassLetter(CarClass c) {
    return @[ @"D", @"C", @"B", @"A", @"S" ][c];
}
simd_float3 CarClassColor(CarClass c) {
    static const simd_float3 colors[] = {
        {.62, .66, .74}, {.35, .86, .52}, {.18, .78, 1}, {.70, .45, 1}, {1, .70, .18}};
    return colors[c];
}
CarClass CarClassFromIndex(NSInteger index) {
    for (CarClass c = CarClassD; c <= CarClassS; c++)
        if (index <= CarClassCap(c)) return c;
    return CarClassS;
}
float CarClassBudget(CarClass c) {
    return (CarClassCap(c) - 25) * 4.f / 1000;
}
@implementation CarSpec (Economy)
- (NSInteger)index {
    float sum = 0;
    for (NSNumber *n in self.ratings) sum += n.floatValue;
    return lroundf(sum / 4 * 1000);
}
- (CarClass)carClass {
    return CarClassFromIndex(self.index);
}
@end
const NSInteger UpgradeKindMaxLevel = 5;
const float UpgradeKindStep = .04f;
NSArray<NSNumber *> *UpgradeKindAllCases(void) {
    return @[ @0, @1, @2, @3 ];
}
NSString *UpgradeKindTitle(UpgradeKind k) {
    return @[ @"MAG DRIVE", @"ION CORE", @"GRIP KIT", @"PLATING" ][k];
}
NSString *UpgradeKindDetail(UpgradeKind k) {
    return @[
        @"Raises top speed", @"Quicker acceleration and longer boost in solo races",
        @"More cornering grip and steering lock", @"Glances off barriers without losing speed"
    ][k];
}
NSString *UpgradeKindSymbol(UpgradeKind k) {
    return @[ @"gauge.with.dots.needle.67percent", @"bolt.fill", @"circle.circle",
              @"shield.lefthalf.filled" ][k];
}
NSInteger UpgradeKindStat(UpgradeKind k) {
    return k;
}
NSInteger UpgradeKindPrice(UpgradeKind k, NSInteger level) {
    static const float curve[] = {1, 1.8, 3, 4.8, 7.5};
    static const int base[] = {1000, 900, 850, 700};
    return EconomyRound(base[k] * curve[MIN(MAX(level, 0), 4)]);
}
Blueprint BlueprintMake(uint64_t seed, NSInteger focus, float hue, float budget) {
    return (Blueprint){seed, focus, hue, budget};
}
CarDesign *BlueprintDesign(Blueprint b) {
    return [[CarDesign alloc] initWithSeed:b.seed focus:b.focus hue:b.hue budget:b.budget];
}

NSDictionary *LoadoutJSONObject(Loadout *l) {
    NSMutableDictionary *d = [@{@"upgrades" : l.upgrades} mutableCopy];
    if (l.hasBlueprint) {
        Blueprint b = l.blueprint;
        d[@"blueprint"] =
            @{@"seed" : @(b.seed),
              @"focus" : @(b.focus),
              @"hue" : @(b.hue),
              @"budget" : @(b.budget)};
    }
    if (l.build) d[@"build"] = GarageBuildJSONObject(l.build);
    return d;
}
Loadout *LoadoutFromJSONObject(id object) {
    if (![object isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *d = object;
    id upgrades = d[@"upgrades"];
    if (![upgrades isKindOfClass:NSArray.class]) return nil;
    for (id n in upgrades)
        if (![n isKindOfClass:NSNumber.class]) return nil;
    Loadout *l = [Loadout new];
    l.upgrades = upgrades;
    id b = d[@"blueprint"];
    if (b && b != NSNull.null) {
        if (![b isKindOfClass:NSDictionary.class]) return nil;
        for (NSString *key in @[ @"seed", @"focus", @"hue", @"budget" ])
            if (![b[key] isKindOfClass:NSNumber.class]) return nil;
        l.blueprint = BlueprintMake([b[@"seed"] unsignedLongLongValue], [b[@"focus"] integerValue],
                                    [b[@"hue"] floatValue], [b[@"budget"] floatValue]);
        l.hasBlueprint = YES;
    }
    id build = d[@"build"];
    if (build && build != NSNull.null) {
        l.build = GarageBuildFromJSONObject(build);
        if (!l.build) return nil;
    }
    return l;
}
@implementation Loadout
- (instancetype)init {
    if ((self = [super init])) _upgrades = @[ @0, @0, @0, @0 ];
    return self;
}
+ (instancetype)generated:(Blueprint)b {
    Loadout *l = [self new];
    l.hasBlueprint = YES;
    l.blueprint = b;
    return l;
}
+ (instancetype)custom:(GarageBuild *)b {
    Loadout *l = [self new];
    l.build = [b copy];
    return l;
}
- (id)copyWithZone:(NSZone *)zone {
    Loadout *l = [[[self class] allocWithZone:zone] init];
    l.hasBlueprint = _hasBlueprint;
    l.blueprint = _blueprint;
    l.build = [_build copy];
    l.upgrades = _upgrades;
    return l;
}
- (CarDesign *)baseDesign {
    if (_build) return [[CarDesign alloc] initWithGarage:_build];
    DealerCar first;
    [DealerCatalog()[0] getValue:&first size:sizeof(first)];
    return BlueprintDesign(_hasBlueprint ? _blueprint : first.blueprint);
}
- (CarDesign *)design {
    CarDesign *d = self.baseDesign;
    NSMutableArray *ratings = [d.spec.ratings mutableCopy];
    for (NSNumber *n in UpgradeKindAllCases()) {
        UpgradeKind k = n.integerValue;
        ratings[k] = @(fminf(1, [ratings[k] floatValue] + [self level:k] * UpgradeKindStep));
    }
    d.spec = [[CarSpec alloc] initWithRatings:ratings];
    return d;
}
- (NSInteger)level:(UpgradeKind)kind {
    return kind >= 0 && kind < _upgrades.count ? _upgrades[kind].integerValue : 0;
}
- (float)soloBoostMultiplier {
    return 1 + .1f * [self level:UpgradeKindCore];
}
- (NSInteger)upgradeSpend {
    NSInteger sum = 0;
    for (NSNumber *n in UpgradeKindAllCases())
        for (NSInteger i = 0; i < [self level:n.integerValue]; i++)
            sum += UpgradeKindPrice(n.integerValue, i);
    return sum;
}
- (NSInteger)resale {
    NSInteger base = _build ? EconomyBuildValue(_build) : EconomyPrice(self.baseDesign.spec.index);
    return EconomyRound(base * .55f + self.upgradeSpend * .4f);
}
- (NSData *)encoded {
    NSData *json = [NSJSONSerialization dataWithJSONObject:LoadoutJSONObject(self)
                                                   options:NSJSONWritingFragmentsAllowed
                                                     error:nil];
    if (!json) return NSData.data;
    NSMutableData *compressed = [json mutableCopy];
    return [compressed compressUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil] ? compressed : json;
}
+ (instancetype)decode:(NSData *)data {
    NSMutableData *json = [data mutableCopy];
    if (![json decompressUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil]) json = [data mutableCopy];
    id object = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    return LoadoutFromJSONObject(object);
}
@end
const NSInteger EconomyStartingCredits = 2500;
NSInteger EconomyRound(float v) {
    float step = v < 2000 ? 50 : v < 20000 ? 250 : 1000;
    return MAX((NSInteger)step, (NSInteger)(roundf(v / step) * step));
}
NSInteger EconomyPrice(NSInteger i) {
    return EconomyRound(6000 * expf((i - 487) / 100.f));
}
NSInteger EconomyBuildValue(GarageBuild *b) {
    NSInteger v = 3000;
    for (NSNumber *n in CarSlotAllCases()) {
        CarPart part;
        if ([b partAt:n.integerValue result:&part]) v += CarPartPrice(part);
    }
    return v;
}
NSString *EconomyCredits(NSInteger n) {
    NSNumberFormatter *f = [NSNumberFormatter new];
    f.numberStyle = NSNumberFormatterDecimalStyle;
    f.groupingSeparator = @",";
    return [@"₵" stringByAppendingString:[f stringFromNumber:@(n)] ?: [@(n) stringValue]];
}
NSInteger CarPartPrice(CarPart p) {
    static const NSInteger prices[] = {0,    2500, 4500, 0,    900,  1400, 0,   1000, 1600, 0,
                                       2200, 4000, 0,    1500, 2000, 600,  900, 700,  1200};
    return prices[p];
}
DealerCar DealerCarMake(Blueprint b) {
    return (DealerCar){b};
}
CarDesign *DealerCarDesign(DealerCar c) {
    return BlueprintDesign(c.blueprint);
}
NSInteger DealerCarPrice(DealerCar c) {
    return EconomyPrice(DealerCarDesign(c).spec.index);
}
NSArray<NSValue *> *DealerCatalog(void) {
    static NSArray *catalog;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSMutableArray *a = [NSMutableArray array];
        NSInteger k = 0;
        const int counts[] = {3, 3, 2, 1};
        for (NSInteger tier = 0; tier < 4; tier++)
            for (NSInteger i = 0; i < counts[tier]; i++, k++) {
                DealerCar c = DealerCarMake(BlueprintMake(5000 + k * 113, (k + i) % 4, k * .381f + .07f,
                                                          CarClassBudget((CarClass)(tier + 1))));
                [a addObject:[NSValue valueWithBytes:&c objCType:@encode(DealerCar)]];
            }
        [a sortUsingComparator:^NSComparisonResult(NSValue *x, NSValue *y) {
            DealerCar a, b;
            [x getValue:&a size:sizeof a];
            [y getValue:&b size:sizeof b];
            NSInteger p = DealerCarPrice(a), q = DealerCarPrice(b);
            return p < q ? NSOrderedAscending : p > q ? NSOrderedDescending : NSOrderedSame;
        }];
        catalog = [a copy];
    });
    return catalog;
}
@implementation EventRival
- (instancetype)initWithDriver:(NSString *)driver design:(CarDesign *)design {
    if ((self = [super init])) {
        _driver = [driver copy];
        _design = design;
    }
    return self;
}
@end
@implementation CircuitEvent
- (instancetype)initWithID:(NSString *)eventID
                      name:(NSString *)name
                     track:(NSInteger)track
                  carClass:(CarClass)carClass
                      laps:(NSInteger)laps
                     purse:(NSInteger)purse
                difficulty:(NSInteger)difficulty
               rivalsCount:(NSInteger)rivalsCount
          rivalPerformance:(NSInteger)rivalPerformance
                  previous:(NSString *)previous {
    if ((self = [super init])) {
        _id = [eventID copy];
        _name = [name copy];
        _track = track;
        _carClass = carClass;
        _laps = laps;
        _purse = purse;
        _difficulty = difficulty;
        _rivalsCount = rivalsCount;
        _rivalPerformance = rivalPerformance;
        _story = [CareerStory.shared race:eventID];
        _previous = [previous copy];
    }
    return self;
}
- (NSInteger)payoutPosition:(NSInteger)p {
    return p == 1   ? _purse
           : p == 2 ? EconomyRound(_purse * .5f)
           : p == 3 ? EconomyRound(_purse * .25f)
           : p >= 4 ? EconomyRound(_purse * .1f)
                    : 0;
}
- (NSArray<EventRival *> *)rivals {
    NSMutableArray *a = [NSMutableArray array];
    NSInteger hash = _id.hashValueStable;
    for (NSInteger i = 0; i < _rivalsCount; i++) {
        CareerCharacter *rival = i < (NSInteger)_story.rivals.count ? _story.rivals[i] : nil;
        float hue = rival ? rival.hue : i * .618f + _track * .2f;
        Blueprint b = BlueprintMake(hash % 10000 + i * 97 + 1, i % 4, hue,
                                    MAX(1.35f, (_rivalPerformance / 250.f + .25f) - .03f * i));
        [a addObject:[[EventRival alloc] initWithDriver:rival ? rival.name : DriversName(hash % 97 + i)
                                                 design:BlueprintDesign(b)]];
    }
    return a;
}
@end
@implementation EventChapter
- (instancetype)initWithTitle:(NSString *)title briefing:(NSString *)briefing {
    if ((self = [super init])) {
        _title = [title copy];
        _briefing = [briefing copy];
    }
    return self;
}
@end
@implementation Events
+ (NSArray<EventChapter *> *)chapters {
    return CareerStory.shared.chapters;
}
+ (NSArray<CircuitEvent *> *)all {
    static NSArray *all;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray<NSArray<NSString *> *> *rounds = @[
            @[ @"PIT DOOR", @"FIRST LIGHT", @"COLD START", @"DOCK TRIAL", @"SECOND SHIFT", @"QUALIFYING NIGHT" ],
            @[ @"NEON CUP", @"SPARK SERIES", @"HALO TROPHY", @"RIDGE OPEN", @"BREAKWATER", @"CITY HEAT" ],
            @[ @"VOLT GRAND PRIX", @"AURORA CLASSIC", @"IRON CROWN", @"PULSE MASTERS", @"SERVICE ROAD",
               @"WORKSHOP TROPHY" ],
            @[ @"INVITATIONAL", @"OMEGA RUN", @"SUPERNOVA", @"THE LONG NIGHT", @"LAST CALL", @"ARCLINE FINAL" ],
        ];
        NSInteger prizes[] = {1500, 4000, 8000, 15000};
        NSInteger perf[] = {0, 460, 535, 620};
        NSMutableArray *events = [NSMutableArray array];
        for (NSInteger chapter = 0; chapter < 4; chapter++)
            for (NSInteger race = 0; race < 6; race++) {
                CarClass tier = (CarClass)(chapter + 1);
                NSString *identifier =
                    race < 4 ? [NSString stringWithFormat:@"%@%ld", CarClassLetter(tier), (long)race]
                             : [NSString stringWithFormat:@"%@-career-%ld", CarClassLetter(tier), (long)race];
                CircuitEvent *event =
                    [[CircuitEvent alloc] initWithID:identifier
                                                name:rounds[chapter][race]
                                               track:chapter * 6 + race + 4
                                            carClass:tier
                                                laps:MIN(4, 1 + chapter + race % 2)
                                               purse:prizes[chapter] + race * prizes[chapter] / 6
                                          difficulty:MIN(chapter, 2)
                                         rivalsCount:MIN(5, 2 + chapter + race % 2)
                                    rivalPerformance:perf[chapter] + (chapter == 0 ? 0 : 7 * race)
                                            previous:((CircuitEvent *)events.lastObject).id];
                [events addObject:event];
            }
        all = [events copy];
    });
    return all;
}
@end
@implementation Challenger
- (instancetype)initWithDriver:(NSString *)driver
                     blueprint:(Blueprint)blueprint
                         track:(NSInteger)track
                        isKing:(BOOL)isKing {
    if ((self = [super init])) {
        _driver = [driver copy];
        _blueprint = blueprint;
        _track = track;
        _isKing = isKing;
    }
    return self;
}
- (CarDesign *)design {
    return BlueprintDesign(_blueprint);
}
- (NSInteger)victoryPrize {
    static NSInteger prizes[] = {500, 1000, 2000, 4800, 12000};
    return _isKing ? 50000 : prizes[self.design.spec.carClass];
}
@end
const NSInteger StreetWinsForKing = 12;
@implementation Street
+ (Challenger *)king {
    static Challenger *king;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        king = [[Challenger alloc] initWithDriver:@"THE KING"
                                        blueprint:BlueprintMake(1963, 0, .12f, 3.55f)
                                            track:1
                                           isKing:YES];
    });
    return king;
}
+ (NSArray<Challenger *> *)boardRound:(NSInteger)round playerIndex:(NSInteger)playerIndex {
    NSMutableArray *a = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        SplitMix64 rng = SplitMix64Make((uint64_t)(round * 31 + i * 7 + 11));
        float index = playerIndex + (i - 1) * 22 + SplitMix64Float(&rng, -8, 8);
        float budget = fmaxf(1.5f, fminf(3.6f, index * 4 / 1000));
        uint64_t seed = SplitMix64Next(&rng) % 100000;
        NSInteger focus = SplitMix64Next(&rng) % 4;
        float hue = SplitMix64Float(&rng, 0, 1);
        NSInteger track = SplitMix64Next(&rng) % 4;
        [a addObject:[[Challenger alloc] initWithDriver:DriversName(round * 3 + i + 40)
                                              blueprint:BlueprintMake(seed, focus, hue, budget)
                                                  track:track
                                                 isKing:NO]];
    }
    return a;
}
@end
NSString *DriversName(NSInteger i) {
    NSArray *first = @[
        @"VEX", @"NYLA",   @"KAI",  @"ROOK", @"SABLE", @"JUNO", @"DASH", @"ORIN", @"MIRA",  @"TACE",
        @"LUX", @"BRANDT", @"ZERO", @"IVY",  @"HOLT",  @"REX",  @"NOVA", @"CASS", @"FINCH", @"YURI"
    ];
    NSArray *last = @[
        @"KADE", @"VOSS", @"MERCER", @"OKAFOR", @"LINDQVIST", @"SATO", @"REYES", @"HALE", @"IBARRA", @"DRAKE",
        @"MORROW", @"QUILL", @"STROM", @"VANCE", @"ACHE", @"WOLFE", @"PIKE"
    ];
    NSUInteger n = (NSUInteger)labs(i);
    return [NSString stringWithFormat:@"%@ %@", first[n % first.count], last[(n * 7 + 3) % last.count]];
}
@implementation NSString (ArclineStableHash)
- (NSInteger)hashValueStable {
    uint64_t h = UINT64_C(0xcbf29ce484222325);
    NSData *data = [self dataUsingEncoding:NSUTF8StringEncoding];
    const uint8_t *b = data.bytes;
    for (NSUInteger i = 0; i < data.length; i++) h = (h ^ b[i]) * UINT64_C(0x100000001b3);
    return (NSInteger)(h >> 1);
}
@end
