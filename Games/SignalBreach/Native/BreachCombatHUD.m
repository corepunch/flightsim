#import "BreachCombatHUD.h"
#import "Common.h"
#import "UI.h"

static const CGFloat BadgeRadius = 28;
static const CGFloat BadgeInset = 12;

BreachCombatReadout BreachCombatReadoutMake(const BreachPlayer *player) {
    const BreachWeaponSpec weapon = BreachWeapons[player->weapon];
    const BOOL reloading = player->reload > 0;
    return (BreachCombatReadout){
        .health = (int)ceilf(player->hp),
        .ammo = player->ammo,
        .coins = player->coins,
        .healthFraction = player->hp / player->maxHp,
        .weaponFraction = reloading ? 1 - player->reload / weapon.reloadTime : (float)player->ammo / weapon.capacity,
        .weapon = player->weapon,
        .reloading = reloading,
    };
}

@interface BreachBadge : SKNode
@property(nonatomic, readonly) SKNode *glyph;
@property(nonatomic, readonly) SKLabelNode *value;
- (void)setMeter:(float)fraction tint:(SKColor *)tint;
@end

@implementation BreachBadge {
    SKShapeNode *_meter;
    float _fraction;
}

- (instancetype)init {
    if ((self = [super init])) {
        SKShapeNode *plate = [SKShapeNode shapeNodeWithCircleOfRadius:BadgeRadius];
        plate.fillColor = UIColorWithOpacity(UIBackground, .87);
        plate.strokeColor = UIColorWithOpacity(UIInk, .42);
        plate.lineWidth = 1;
        [self addChild:plate];

        CGFloat meterRadius = BadgeRadius - 4;
        SKShapeNode *track = [SKShapeNode shapeNodeWithCircleOfRadius:meterRadius];
        track.strokeColor = UIColorWithOpacity(UIInk, .17);
        track.lineWidth = 2;
        track.zPosition = 1;
        [self addChild:track];
        _meter = [SKShapeNode node];
        _meter.lineWidth = 2;
        _meter.zPosition = 2;
        _fraction = -1;
        [self addChild:_meter];

        _glyph = [SKNode node];
        _glyph.position = CGPointMake(0, 7);
        _glyph.zPosition = 2;
        [self addChild:_glyph];
        _value = [SKLabelNode labelNodeWithFontNamed:UIMonoBoldFont];
        _value.fontColor = UIColorWithOpacity(UIInk, 1);
        _value.fontSize = 12;
        _value.verticalAlignmentMode = SKLabelVerticalAlignmentModeCenter;
        _value.position = CGPointMake(0, -11);
        _value.zPosition = 2;
        [self addChild:_value];
    }
    return self;
}

- (void)setMeter:(float)fraction tint:(SKColor *)tint {
    fraction = fminf(1, fmaxf(0, fraction));
    if (![_meter.strokeColor isEqual:tint]) _meter.strokeColor = tint;
    if (fraction == _fraction) return;
    _fraction = fraction;
    CGMutablePathRef path = CGPathCreateMutable();
    if (fraction > 0)
        CGPathAddArc(path, NULL, 0, 0, BadgeRadius - 4, M_PI_2, M_PI_2 - fraction * 2 * M_PI, true);
    _meter.path = path;
    CGPathRelease(path);
}
@end

static const CGPoint HealthCross[] = {
    {-3,8},{3,8},{3,3},{8,3},{8,-3},{3,-3},{3,-8},{-3,-8},{-3,-3},{-8,-3},{-8,3},{-3,3},
};

// The carbine has a thin barrel, the lance has twin bores, and the driver has a fork.
static const CGPoint Carbine[] = {
    {-15,3},{-10,3},{-8,5},{4,5},{5,2},{16,2},{16,0},{6,0},{4,-2},
    {-2,-2},{-4,-6},{-8,-6},{-6,-1},{-10,-1},{-13,-4},{-15,-4},
};
static const CGPoint Lance[] = {
    {-15,3},{-9,3},{-7,6},{12,6},{12,4},{16,4},{16,1},{5,1},{5,-1},
    {16,-1},{16,-4},{1,-4},{-2,-2},{-5,-7},{-9,-7},{-7,-2},{-15,-4},
};
static const CGPoint Driver[] = {
    {-16,3},{-10,3},{-8,5},{-4,5},{-4,7},{2,7},{2,5},{7,5},{14,8},{16,8},
    {16,5},{9,2},{6,2},{6,-1},{9,-1},{16,-4},{16,-7},{14,-7},{7,-4},
    {-2,-4},{-5,-7},{-9,-7},{-7,-2},{-16,-4},
};

static SKShapeNode *FilledGlyph(const CGPoint *points, size_t count) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddLines(path, NULL, points, count);
    CGPathCloseSubpath(path);
    SKShapeNode *glyph = [SKShapeNode shapeNodeWithPath:path];
    glyph.lineWidth = 0;
    CGPathRelease(path);
    return glyph;
}

@implementation BreachCombatHUD {
    BreachBadge *_health, *_weapon;
    SKLabelNode *_coins;
    SKShapeNode *_cross;
    NSArray<SKShapeNode *> *_guns;
    NSArray<SKColor *> *_weaponTints;
    SKColor *_healthy, *_danger, *_reload;
    BreachCombatReadout _shown;
    BOOL _hasReadout;
}

- (instancetype)init {
    if ((self = [super init])) {
        _health = [BreachBadge new];
        _weapon = [BreachBadge new];
        [self addChild:_health];
        [self addChild:_weapon];
        _coins = [SKLabelNode labelNodeWithFontNamed:UIMonoBoldFont];
        _coins.fontColor = UIColorWithOpacity(UIAmber, 1);
        _coins.fontSize = 14;
        [self addChild:_coins];
        _cross = FilledGlyph(HealthCross, sizeof HealthCross / sizeof *HealthCross);
        [_health.glyph addChild:_cross];
        _guns = @[FilledGlyph(Carbine, sizeof Carbine / sizeof *Carbine),
                  FilledGlyph(Lance, sizeof Lance / sizeof *Lance),
                  FilledGlyph(Driver, sizeof Driver / sizeof *Driver)];
        NSMutableArray<SKColor *> *tints = [NSMutableArray arrayWithCapacity:BreachWeaponCount];
        for (int i = 0; i < BreachWeaponCount; i++) {
            const uint32_t rgb = BreachWeapons[i].color;
            SKColor *tint = [SKColor colorWithRed:(rgb >> 16 & 255) / 255.0
                                           green:(rgb >> 8 & 255) / 255.0 blue:(rgb & 255) / 255.0 alpha:1];
            [tints addObject:tint];
            _guns[i].fillColor = tint;
            [_weapon.glyph addChild:_guns[i]];
        }
        _weaponTints = [tints copy];
        _healthy = UIColorWithOpacity(UIFriendly, 1);
        _danger = UIColorWithOpacity(UIRed, 1);
        _reload = UIColorWithOpacity(UIAmber, 1);
        self.zPosition = 2;
    }
    return self;
}

- (void)layoutIn:(CGRect)playfield {
    const CGFloat offset = BadgeInset + BadgeRadius;
    const CGFloat y = CGRectGetMaxY(playfield) - offset;
    _health.position = CGPointMake(CGRectGetMinX(playfield) + offset, y);
    _weapon.position = CGPointMake(CGRectGetMaxX(playfield) - offset, y);
    _coins.position = CGPointMake(CGRectGetMidX(playfield), y);
}

- (void)showReadout:(BreachCombatReadout)readout {
    if (!_hasReadout || readout.health != _shown.health)
        _health.value.text = L10nFormat(@"breach.health", readout.health);
    if (!_hasReadout || readout.ammo != _shown.ammo)
        _weapon.value.text = L10nFormat(@"breach.ammo", readout.ammo);
    if (!_hasReadout || readout.coins != _shown.coins)
        _coins.text = L10nFormat(@"breach.coins", readout.coins);
    if (!_hasReadout || readout.weapon != _shown.weapon)
        for (int i = 0; i < BreachWeaponCount; i++) _guns[i].hidden = i != readout.weapon;

    SKColor *healthTint = readout.healthFraction <= .25f ? _danger : _healthy;
    if (![_cross.fillColor isEqual:healthTint]) _cross.fillColor = healthTint;
    [_health setMeter:readout.healthFraction tint:healthTint];
    [_weapon setMeter:readout.weaponFraction tint:readout.reloading ? _reload : _weaponTints[readout.weapon]];
    _shown = readout;
    _hasReadout = YES;
}
@end
