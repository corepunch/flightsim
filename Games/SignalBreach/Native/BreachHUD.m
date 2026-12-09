#import "BreachHUD.h"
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
static NSString *WeaponName(BreachWeapon weapon) {
    switch (weapon) {
        case BreachPulse: return L10n(@"breach.weapon.pulse");
        case BreachScatter: return L10n(@"breach.weapon.scatter");
        case BreachArc: return L10n(@"breach.weapon.arc");
    }
}

static SKNode *AimReticle(void) {
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathMoveToPoint(path, NULL, -10, 0); CGPathAddLineToPoint(path, NULL, -4, 0);
    CGPathMoveToPoint(path, NULL, 4, 0); CGPathAddLineToPoint(path, NULL, 10, 0);
    CGPathMoveToPoint(path, NULL, 0, -10); CGPathAddLineToPoint(path, NULL, 0, -4);
    CGPathMoveToPoint(path, NULL, 0, 4); CGPathAddLineToPoint(path, NULL, 0, 10);
    SKShapeNode *outline = [SKShapeNode shapeNodeWithPath:path];
    outline.strokeColor = [SKColor colorWithWhite:0 alpha:.85];
    outline.lineWidth = 4;
    SKShapeNode *cross = [SKShapeNode shapeNodeWithPath:path];
    cross.strokeColor = SKColor.whiteColor;
    cross.lineWidth = 1.5;
    [outline addChild:cross];
    CGPathRelease(path);
    outline.zPosition = 1;
    outline.hidden = YES;
    return outline;
}

@implementation BreachHUD {
    UIScreenView *_screen;
    SKLabelNode *_health, *_wave, *_weapon, *_ammo, *_alert, *_title, *_detail, *_controls;
    SKNode *_reticle;
    ScreenInsets _lastInsets;
    BOOL _reloadLayout;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        self.scaleMode = SKSceneScaleModeResizeFill;
        self.backgroundColor = SKColor.clearColor;
        _reticle = AimReticle();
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
- (void)clearRequest { _deployRequested = NO; }
- (void)showAimAt:(CGPoint)point visible:(BOOL)visible {
    _reticle.hidden = !visible;
    if (visible) _reticle.position = point;
}
- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    if ([action isEqualToString:@"deploy"] && self.page != BreachAction && self.page != BreachUnavailable) _deployRequested = YES;
}
- (void)pointerClick:(CGPoint)at { [_screen activateAt:PointMultiply(at, self.size)]; }
- (void)pointerDown:(CGPoint)at { [_screen beginAt:PointMultiply(at, self.size)]; }
- (void)pointerCancel { [_screen endPress]; }
- (void)pointerUp:(CGPoint)at { [_screen endPress]; }
- (void)rebuildWithInsets:(ScreenInsets)safe {
    [self removeAllChildren];
    const CGFloat mid = self.size.width * .5;
    const CGFloat top = self.size.height - safe.top;
    const CGFloat centreY = (self.size.height + safe.bottom - safe.top) * .5;
    BOOL action = self.page == BreachAction;
    if (action) {
        CGFloat x = MAX(20, safe.left + 12), right = self.size.width - MAX(20, safe.right + 12);
        SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:[SKColor colorWithWhite:0 alpha:.62]
                                                          size:CGSizeMake(self.size.width, safe.top + 61)];
        shade.anchorPoint = CGPointMake(0.5, 1);
        shade.position = CGPointMake(mid, self.size.height);
        [self addChild:shade];
        _health = BreachLabel(13, SKLabelHorizontalAlignmentModeLeft);
        _wave = BreachLabel(14, SKLabelHorizontalAlignmentModeCenter);
        _weapon = BreachLabel(12, SKLabelHorizontalAlignmentModeRight);
        _ammo = BreachLabel(13, SKLabelHorizontalAlignmentModeRight);
        _alert = BreachLabel(11, SKLabelHorizontalAlignmentModeCenter);
        _health.position = CGPointMake(x, top - 31);
        _wave.position = CGPointMake(mid, top - 28);
        _alert.position = CGPointMake(mid, top - 47);
        _weapon.position = CGPointMake(right, top - 24);
        _ammo.position = CGPointMake(right, top - 45);
        for (SKNode *label in @[_health, _wave, _alert, _weapon, _ammo]) [self addChild:label];
        [self addChild:_reticle];
        _screen = nil;
        return;
    }
    _title = BreachLabel(MIN(56, self.size.width * .08), SKLabelHorizontalAlignmentModeCenter);
    _title.position = CGPointMake(mid, centreY + 13);
    _title.fontColor = [SKColor colorWithRed:.72 green:1 blue:.95 alpha:1];
    _detail = BreachLabel(14, SKLabelHorizontalAlignmentModeCenter);
    _detail.position = CGPointMake(mid, centreY - 18);
    _controls = BreachLabel(11, SKLabelHorizontalAlignmentModeCenter);
    _controls.numberOfLines = 2; _controls.preferredMaxLayoutWidth = MAX(200, self.size.width - safe.left - safe.right - 32);
    _controls.position = CGPointMake(mid, centreY - 49);
    SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:[SKColor colorWithRed:.02 green:.03 blue:.07 alpha:.67] size:self.size];
    shade.anchorPoint = CGPointZero;
    shade.position = CGPointZero;
    [self addChild:shade];
    for (SKNode *label in @[_title, _detail, _controls]) [self addChild:label];
    NSString *button = self.page == BreachPause ? L10n(@"breach.resume")
                       : self.page == BreachTitle ? L10n(@"breach.ready") : L10n(@"breach.retry");
    _screen = [UIScreenView screenNamed:@"breach" size:self.size insets:safe
                                values:@{@"status": L10n(@"breach.location"), @"action": button,
                                         @"showAction": @(self.page != BreachUnavailable)} delegate:self];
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
        [self rebuildWithInsets:safe];
    }
    if (self.page == BreachAction) {
        _health.text = L10nFormat(@"breach.health", (int)ceilf(game->player.hp));
        NSArray<NSString *> *keys = @[@"breach.sector.spillway", @"breach.sector.pumps",
                                     @"breach.sector.foundry", @"breach.sector.lift"];
        _wave.text = L10nFormat(@"breach.stage", game->sector+1, L10n(keys[game->sector]));
        _weapon.text = WeaponName(game->player.weapon);
        _ammo.text = game->player.reload > 0 ? L10n(@"breach.reload")
                    : L10nFormat(@"breach.ammo", game->player.ammo, game->player.reserve);
        _alert.text = game->sector == BreachSectorCount-1 ? L10n(@"breach.extract")
                    : game->waveState == BreachIncoming ? L10nFormat(@"breach.incoming", (int)ceilf(game->waveTimer))
                    : game->waveState == BreachClear
                        ? L10n(@"breach.clear")
                        : L10n(@"breach.action");
    } else {
        BOOL unavailable = self.page == BreachUnavailable;
        BOOL title = unavailable || self.page == BreachTitle;
        _title.text = L10n(title ? @"breach.title" : self.page == BreachPause ? @"breach.paused"
                          : self.page == BreachVictory ? @"breach.won" : @"breach.lost");
        _detail.text = unavailable ? L10n(@"breach.unavailable")
                     : title ? L10n(@"breach.hold") : L10nFormat(@"breach.report", game->kills, game->score);
        _controls.text = unavailable ? @"" : L10n(@"breach.controls");
    }
}
@end
