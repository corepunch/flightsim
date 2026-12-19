#import "BreachHUD.h"
#import "BreachCombatHUD.h"
#import "Common.h"
#import "UI.h"

@interface BreachHUD () <UIScreenDelegate>
@end

static SKLabelNode *BreachLabel(CGFloat size, SKLabelHorizontalAlignmentMode alignment) {
    SKLabelNode *label = [SKLabelNode labelNodeWithFontNamed:@"Menlo-Bold"];
    label.fontSize = size;
    label.horizontalAlignmentMode = alignment;
    label.fontColor = [SKColor colorWithRed:0.87 green:0.98 blue:1.0 alpha:1];
    return label;
}
static NSString *SectorName(int sector, NSArray<NSString *> *labels) {
    NSArray<NSString *> *keys = @[@"breach.sector.spillway", @"breach.sector.pumps",
                                 @"breach.sector.foundry", @"breach.sector.lift"];
    return L10nFormat(@"breach.stage", sector + 1, labels.count==BreachSectorCount ? labels[sector] : L10n(keys[sector]));
}

static NSString *SectorObjective(const BreachGame *game) {
    if (game->sector == BreachSectorCount - 1) return L10n(@"breach.extract");
    if (game->waveState == BreachIncoming)
        return L10nFormat(@"breach.incoming", (int)ceilf(game->waveTimer));
    return L10n(game->waveState == BreachClear ? @"breach.clear" : @"breach.action");
}

static ReportModel *UpgradeReport(BreachShopReadout shop) {
    NSArray<NSString *> *weapons = @[@"breach.weapon.pulse", @"breach.weapon.scatter", @"breach.weapon.arc"];
    const BreachUpgradeReadout range = shop.range, damage = shop.damage;
    NSString *rangeLine = range.tier == BreachUpgradeTierCount
        ? L10nFormat(@"breach.upgrade.range.max", range.current)
        : L10nFormat(@"breach.upgrade.range.stats", range.current, range.next, range.tier, BreachUpgradeTierCount);
    NSString *damageLine = damage.tier == BreachUpgradeTierCount
        ? L10nFormat(@"breach.upgrade.damage.max", damage.current)
        : L10nFormat(@"breach.upgrade.damage.stats", damage.current, damage.next, damage.tier, BreachUpgradeTierCount);
    return [[ReportModel alloc] initWithBlocks:@[
        [ReportBlock headline:L10n(weapons[shop.weapon]) tone:ReportToneEmphasis],
        [ReportBlock note:rangeLine],
        [ReportBlock note:damageLine],
    ]];
}

static NSString *UpgradeButton(NSString *label, int price) {
    return price > 0 ? L10nFormat(@"breach.upgrade.offer", label, price) : L10nFormat(@"breach.upgrade.max", label);
}

// The inner ring closes around a newly acquired hostile as the outer arcs orbit.
@interface BreachReticle : SKNode
- (void)showAim:(BreachAimReadout)aim dt:(float)dt;
@end

@implementation BreachReticle {
    SKNode *_ring;
    SKShapeNode *_sweep;
    uint32_t _targetID;
    float _age;
}

- (instancetype)init {
    if ((self = [super init])) {
        SKColor *lockTint = [SKColor colorWithRed:.55 green:1 blue:.91 alpha:1];
        _ring = [SKNode node];
        [self addChild:_ring];
        CGMutablePathRef segments = CGPathCreateMutable();
        for (int i = 0; i < 4; ++i) {
            const CGFloat angle = i * M_PI_2;
            const CGAffineTransform rotation = CGAffineTransformMakeRotation(angle);
            CGPathMoveToPoint(segments, &rotation, 15 * cos(.15), 15 * sin(.15));
            CGPathAddArc(segments, &rotation, 0, 0, 15, .15, M_PI_2 - .15, false);
            CGPathMoveToPoint(segments, &rotation, 12, 0);
            CGPathAddLineToPoint(segments, &rotation, 16, 0);
        }
        SKShapeNode *edge = [SKShapeNode shapeNodeWithPath:segments];
        edge.strokeColor = [SKColor colorWithWhite:0 alpha:.85];
        edge.lineWidth = 3.5;
        [_ring addChild:edge];
        SKShapeNode *face = [SKShapeNode shapeNodeWithPath:segments];
        face.strokeColor = lockTint;
        face.lineWidth = 1.5;
        face.zPosition = 1;
        [_ring addChild:face];
        CGPathRelease(segments);

        CGMutablePathRef arcs = CGPathCreateMutable();
        CGPathAddArc(arcs, NULL, 0, 0, 19, .2, 1.3, false);
        CGPathMoveToPoint(arcs, NULL, -19 * cos(.2), -19 * sin(.2));
        CGPathAddArc(arcs, NULL, 0, 0, 19, M_PI + .2, M_PI + 1.3, false);
        _sweep = [SKShapeNode shapeNodeWithPath:arcs];
        _sweep.strokeColor = lockTint;
        _sweep.lineWidth = 1.2;
        [self addChild:_sweep];
        CGPathRelease(arcs);
        self.zPosition = 1;
        self.hidden = YES;
    }
    return self;
}

- (void)showAim:(BreachAimReadout)aim dt:(float)dt {
    self.hidden = aim.targetID == 0;
    _age = _targetID == aim.targetID ? _age + dt : 0;
    _targetID = aim.targetID;
    if (self.hidden) return;
    const float settling = powf(fmaxf(0, 1 - _age / .24f), 3);
    const float pulse = .5f + .5f * sinf(_age * 5);
    const CGFloat scale = aim.radius / 15;
    self.position = aim.centre;
    [_ring setScale:scale * (1 + .58f * settling + .045f * pulse)];
    [_sweep setScale:scale * (1 + .32f * settling)];
    _sweep.zRotation = -.5f - _age * 2.2f - (1 - settling) * .8f;
    _sweep.alpha = .44f + .18f * pulse + .35f * settling;
}
@end

@implementation BreachHUD {
    UIScreenView *_screen;
    SKLabelNode *_title, *_detail, *_controls;
    BreachCombatHUD *_combatHUD;
    BreachReticle *_reticle;
    ScreenInsets _lastInsets;
    BOOL _reloadLayout;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        self.scaleMode = SKSceneScaleModeResizeFill;
        self.backgroundColor = SKColor.clearColor;
        _combatHUD = [BreachCombatHUD new];
        _reticle = [BreachReticle new];
        _purchaseRequested = BreachOfferCount;
        _reloadLayout = YES;
    }
    return self;
}
- (void)setPage:(BreachPage)page {
    if (_page == page) return;
    _page = page;
    _reloadLayout = YES;
}
- (void)didChangeSize:(CGSize)oldSize { _reloadLayout = YES; }
- (void)clearRequest {
    _deployRequested = NO;
    _purchaseRequested = BreachOfferCount;
}
- (void)showAim:(BreachAimReadout)aim dt:(float)dt { [_reticle showAim:aim dt:dt]; }
- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    if (self.page == BreachUpgrades) {
        if ([action isEqualToString:@"back"]) self.page = BreachPause;
        else if ([action isEqualToString:@"buy-range"]) _purchaseRequested = BreachBuyRange;
        else if ([action isEqualToString:@"buy-damage"]) _purchaseRequested = BreachBuyDamage;
    } else {
        if ([action isEqualToString:@"deploy"] && self.page != BreachAction && self.page != BreachUnavailable)
            _deployRequested = YES;
        if (self.page == BreachPause) {
            if ([action isEqualToString:@"upgrades"]) self.page = BreachUpgrades;
            else if ([action isEqualToString:@"buy-ammo"]) _purchaseRequested = BreachBuyAmmo;
            else if ([action isEqualToString:@"buy-repair"]) _purchaseRequested = BreachBuyRepair;
        }
    }
    if (_purchaseRequested != BreachOfferCount) _reloadLayout = YES;
}
- (void)pointerClick:(CGPoint)at { [_screen activateAt:PointMultiply(at, self.size)]; }
- (void)pointerDown:(CGPoint)at { [_screen beginAt:PointMultiply(at, self.size)]; }
- (void)pointerCancel { [_screen endPress]; }
- (void)pointerUp:(CGPoint)at { [_screen endPress]; }
- (void)rebuildWithInsets:(ScreenInsets)safe game:(const BreachGame *)game {
    [self removeAllChildren];
    if (self.page == BreachAction) {
        [_combatHUD layoutIn:RectWithSize(self.size)];
        [self addChild:_combatHUD];
        [self addChild:_reticle];
        _screen = nil;
        return;
    }
    SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:[SKColor colorWithRed:.02 green:.03 blue:.07 alpha:.67] size:self.size];
    shade.anchorPoint = CGPointZero;
    [self addChild:shade];
    const BreachShopReadout shop = BreachShopReadoutMake(game);
    NSString *wallet = L10nFormat(@"breach.coins", shop.coins);
    if (self.page == BreachUpgrades) {
        _screen = [UIScreenView screenNamed:@"breach-upgrades" size:self.size insets:safe values:@{
            @"wallet": wallet,
            @"report": UpgradeReport(shop),
            @"rangeOffer": UpgradeButton(L10n(@"breach.upgrade.range"), shop.prices[BreachBuyRange]),
            @"damageOffer": UpgradeButton(L10n(@"breach.upgrade.damage"), shop.prices[BreachBuyDamage]),
            @"canBuyRange": @(shop.available[BreachBuyRange]),
            @"canBuyDamage": @(shop.available[BreachBuyDamage]),
        } delegate:self];
        if (_screen) [self addChild:_screen];
        return;
    }
    const CGFloat mid = self.size.width * .5;
    const CGFloat centreY = (self.size.height + safe.bottom - safe.top) * .5;
    _title = BreachLabel(MIN(56, self.size.width * .08), SKLabelHorizontalAlignmentModeCenter);
    _title.position = CGPointMake(mid, centreY + 13);
    _title.fontColor = [SKColor colorWithRed:.72 green:1 blue:.95 alpha:1];
    _detail = BreachLabel(14, SKLabelHorizontalAlignmentModeCenter);
    _detail.position = CGPointMake(mid, centreY - 18);
    _controls = BreachLabel(11, SKLabelHorizontalAlignmentModeCenter);
    _controls.numberOfLines = 2; _controls.preferredMaxLayoutWidth = MAX(200, self.size.width - safe.left - safe.right - 32);
    _controls.position = CGPointMake(mid, centreY - 49);
    for (SKNode *label in @[_title, _detail, _controls]) [self addChild:label];
    NSString *button = self.page == BreachPause ? L10n(@"breach.resume")
                       : self.page == BreachTitle ? L10n(@"breach.ready") : L10n(@"breach.retry");
    const BOOL showShop = self.page == BreachPause;
    _screen = [UIScreenView screenNamed:@"breach" size:self.size insets:safe values:@{
        @"status": showShop ? wallet : (self.levelLocation ?: L10n(@"breach.location")),
        @"action": button, @"showAction": @(self.page != BreachUnavailable),
        @"showShop": @(showShop),
        @"ammoOffer": L10nFormat(@"breach.buy.ammo", shop.prices[BreachBuyAmmo]),
        @"repairOffer": L10nFormat(@"breach.buy.repair", shop.prices[BreachBuyRepair]),
        @"canBuyAmmo": @(shop.available[BreachBuyAmmo]), @"canBuyRepair": @(shop.available[BreachBuyRepair]),
    } delegate:self];
    if (_screen) [self addChild:_screen];
}
- (void)updateGame:(const BreachGame *)game {
    ScreenInsets safe = {};
#if TARGET_OS_IOS
    if (self.view) safe = self.view.safeAreaInsets;
#endif
    if (_reloadLayout || memcmp(&_lastInsets, &safe, sizeof safe)) {
        _lastInsets = safe;
        _reloadLayout = NO;
        [self rebuildWithInsets:safe game:game];
    }
    if (self.page == BreachAction) {
        [_combatHUD showReadout:BreachCombatReadoutMake(&game->player)];
    } else if (self.page != BreachUpgrades) {
        BOOL unavailable = self.page == BreachUnavailable;
        BOOL title = unavailable || self.page == BreachTitle;
#if TARGET_OS_IOS
        NSString *controls = L10n(@"breach.controls");
#else
        NSString *controls = L10n(@"breach.controls.keyboard");
#endif
        _title.text = L10n(title ? @"breach.title" : self.page == BreachPause ? @"breach.paused"
                          : self.page == BreachVictory ? @"breach.won" : @"breach.lost");
        _detail.text = unavailable ? L10n(@"breach.unavailable")
                     : self.page == BreachPause ? SectorName(game->sector,self.levelSectors)
                     : title ? (self.levelBriefing ?: L10n(@"breach.hold")) : L10nFormat(@"breach.report", game->kills, game->score);
        _controls.text = unavailable ? @""
                       : self.page == BreachPause ? [NSString stringWithFormat:@"%@\n%@", SectorObjective(game), controls]
                       : controls;
    }
}
@end
