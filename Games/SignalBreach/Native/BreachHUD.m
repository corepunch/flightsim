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
static NSString *SectorName(int sector) {
    NSArray<NSString *> *keys = @[@"breach.sector.spillway", @"breach.sector.pumps",
                                 @"breach.sector.foundry", @"breach.sector.lift"];
    return L10nFormat(@"breach.stage", sector + 1, L10n(keys[sector]));
}

static NSString *SectorObjective(const BreachGame *game) {
    if (game->sector == BreachSectorCount - 1) return L10n(@"breach.extract");
    if (game->waveState == BreachIncoming)
        return L10nFormat(@"breach.incoming", (int)ceilf(game->waveTimer));
    return L10n(game->waveState == BreachClear ? @"breach.clear" : @"breach.action");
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
    SKLabelNode *_title, *_detail, *_controls;
    BreachCombatHUD *_combatHUD;
    SKNode *_reticle;
    ScreenInsets _lastInsets;
    BOOL _reloadLayout;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        self.scaleMode = SKSceneScaleModeResizeFill;
        self.backgroundColor = SKColor.clearColor;
        _combatHUD = [BreachCombatHUD new];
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
    if (self.page == BreachAction) {
        [_combatHUD layoutIn:RectWithSize(self.size)];
        [self addChild:_combatHUD];
        [self addChild:_reticle];
        _screen = nil;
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
        [_combatHUD showReadout:BreachCombatReadoutMake(&game->player)];
    } else {
        BOOL unavailable = self.page == BreachUnavailable;
        BOOL title = unavailable || self.page == BreachTitle;
        _title.text = L10n(title ? @"breach.title" : self.page == BreachPause ? @"breach.paused"
                          : self.page == BreachVictory ? @"breach.won" : @"breach.lost");
        _detail.text = unavailable ? L10n(@"breach.unavailable")
                     : self.page == BreachPause ? SectorName(game->sector)
                     : title ? L10n(@"breach.hold") : L10nFormat(@"breach.report", game->kills, game->score);
        _controls.text = unavailable ? @""
                       : self.page == BreachPause ? [NSString stringWithFormat:@"%@\n%@", SectorObjective(game), L10n(@"breach.controls")]
                       : L10n(@"breach.controls");
    }
}
@end
