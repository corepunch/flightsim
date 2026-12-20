#import "Refresh.h"
#import "Render.h"
#import "UI.h"
#import "Common.h"

#define MAX_TARGETS 64

static SKColor *HUDColor(CGFloat a) { return UIColorWithOpacity(UIInk, a); }

static CGFloat ScannerScale(CGSize size) {
    return MIN(1, MAX(.61, size.height / 755));
}

static SKColor *EnemyColor(CGFloat a) { return UIColorWithOpacity(UIRed, a); }
static SKColor *FriendColor(CGFloat a) { return UIColorWithOpacity(UIFriendly, a); }
static SKColor *NeutralColor(CGFloat a) { return UIColorWithOpacity(UIHUDNeutral, a); }
static SKColor *PickupColor(CGFloat a) { return UIColorWithOpacity(UIPickup, a); }
static SKColor *ReticleColor(CGFloat a) { return UIColorWithOpacity(UIReticle, a); }
static SKColor *TargetColor(CGFloat a) { return [SKColor colorWithRed:1 green:0.92 blue:0.18 alpha:a]; }
static SKColor *KindColor(HUDKind k, CGFloat a) {
    switch (k) {
        case HUDKindEnemy: return EnemyColor(a);
        case HUDKindFriend: return FriendColor(a);
        case HUDKindNeutral: return NeutralColor(a);
        case HUDKindNav: return HUDColor(a);
        case HUDKindPickup: return PickupColor(a);
    }
}

static SKLabelNode *Label(CGFloat size, SKLabelHorizontalAlignmentMode align) {
    return UIMonoLabel(size, HUDColor(0.9), align, SKLabelVerticalAlignmentModeCenter);
}

// MARK: - Gunsight

// These small moving shapes need no per-frame cubic subdivision in SpriteKit.
// A 64-edge circle differs by less than a pixel at the gunsight's drawn size.
static void SightArc(CGMutablePathRef path, CGFloat radius, CGFloat start, CGFloat end, int steps) {
    for (int i = 0; i <= steps; i++) {
        CGFloat angle = start + (end - start) * i / steps;
        CGPoint point = PointScale(CGPointMake(cos(angle), sin(angle)), radius);
        if (i == 0) CGPathMoveToPoint(path, NULL, point.x, point.y);
        else CGPathAddLineToPoint(path, NULL, point.x, point.y);
    }
}

static void SightCircle(CGMutablePathRef path, CGFloat radius) {
    SightArc(path, radius, 0, M_PI * 2, radius > 1.5 ? 64 : 16);
    CGPathCloseSubpath(path);
}

// Four spokes on the ship's axes, between two radii.
static void SightSpokes(CGMutablePathRef path, CGFloat inner, CGFloat outer) {
    for (int i = 0; i < 4; i++) {
        CGPoint along = CGPointMake(cos(i * M_PI_2), sin(i * M_PI_2));
        CGPathMoveToPoint(path, NULL, along.x * inner, along.y * inner);
        CGPathAddLineToPoint(path, NULL, along.x * outer, along.y * outer);
    }
}

// The ship's frame at a station, mapping metres there to view points, about
// `centre`. A shape `radius` metres across is never drawn smaller than
// `minimum` points, so a phone's sight stays readable.
static CGAffineTransform SightTransform(HUDStation r, CGPoint centre, CGFloat radius, CGFloat minimum) {
    CGFloat metre = MAX(PointLength(r.right), 0.001);
    CGFloat k = MAX(1, minimum / (radius * metre));
    return (CGAffineTransform){ r.right.x * k, r.right.y * k, r.up.x * k, r.up.y * k, centre.x, centre.y };
}

// The ring and bead, in metres: a spoked ring near the nose, a bead on a post far ahead.
static const CGFloat kRingRadius = 3.0, kBeadRadius = 1.2;
// The chase view's gunsight, drawn each frame at the stations the client projects
// along the line of fire. The crosshair is what a shooter draws: upright, one
// size, standing at the farthest station, so it marks where the shots go even
// while the chase camera lags the ship through a turn; flying straight that is
// the centre of the screen. The ring and bead is what a 1917 scout carried: a
// ring near the cowling and a bead beyond it, drawn in perspective, dark metal
// with a pale edge so it reads against sky and forest alike; flying straight the
// bead sits in the ring's centre, and it slides off as the nose swings.
@interface HUDGunsight : SKNode
+ (instancetype)gunsightWithStyle:(UIGunsightStyle)style;
// Stations nearest first. The sight needs them all and hides without.
- (void)showStations:(const HUDStation *)stations count:(int)count;
@end

@implementation HUDGunsight {
    UIGunsightStyle _style;
    NSArray<SKShapeNode *> *_parts;     // crosshair: the one; ring and bead: the ring, the bead
    CGPathRef _near, _far;              // the ring and the bead, in metres
}

- (void)dealloc {
    CGPathRelease(_near);
    CGPathRelease(_far);
}

// One stroked part. A backed part has the same path under it, wider and pale.
- (SKShapeNode *)partWithColor:(SKColor *)color width:(CGFloat)width backing:(SKColor *)backing {
    SKShapeNode *part = [SKShapeNode node];
    part.strokeColor = color;
    part.lineWidth = width;
    part.lineCap = kCGLineCapRound;
    if (backing) {
        SKShapeNode *under = [SKShapeNode node];
        under.strokeColor = backing;
        under.lineWidth = width + 2.5;
        under.lineCap = kCGLineCapRound;
        under.zPosition = -1;
        [part addChild:under];
    }
    [self addChild:part];
    return part;
}

static void SetPartPath(SKShapeNode *part, CGPathRef path) {
    part.path = path;
    ((SKShapeNode *)part.children.firstObject).path = path;
}

+ (instancetype)gunsightWithStyle:(UIGunsightStyle)style {
    HUDGunsight *sight = [self node];
    sight->_style = style;
    CGMutablePathRef near = CGPathCreateMutable(), far = CGPathCreateMutable();
    if (style == UIGunsightRingAndBead) {
        SKColor *edge = HUDColor(0.55);
        SightCircle(near, kRingRadius);
        SightCircle(near, kRingRadius * 0.22);
        SightSpokes(near, kRingRadius * 0.37, kRingRadius);
        SightCircle(far, kBeadRadius);
        CGPathMoveToPoint(far, NULL, 0, -kBeadRadius);
        CGPathAddLineToPoint(far, NULL, 0, -kBeadRadius * 8);
        SKShapeNode *ring = [sight partWithColor:ReticleColor(1) width:2 backing:edge];
        SKShapeNode *bead = [sight partWithColor:ReticleColor(1) width:2 backing:edge];
        bead.fillColor = ReticleColor(1);
        sight->_parts = @[ring, bead];
    } else {
        // A dark edge under the lit lines keeps them readable over a bright sun or fire.
        SKShapeNode *cross = [sight partWithColor:[SKColor colorWithRed:.77 green:.98 blue:1 alpha:.98] width:1.55 backing:[SKColor colorWithWhite:0 alpha:0.45]];
        CGMutablePathRef shape = CGPathCreateMutable();
        for (int i = 0; i < 3; i++) {
            CGFloat theta = i * (2 * M_PI / 3) + M_PI_2;
            SightArc(shape, 12, theta - .60, theta + .60, 16);
        }
        for (int sign = -1; sign <= 1; sign += 2) {
            CGPathMoveToPoint(shape, NULL, sign * 11, 0);
            CGPathAddLineToPoint(shape, NULL, sign * 23, 0);
        }
        SightCircle(shape, 1.5);
        SetPartPath(cross, shape);
        CGPathRelease(shape);
        sight->_parts = @[cross];
    }
    sight->_near = near;
    sight->_far = far;
    sight.hidden = YES;
    return sight;
}

- (void)showStations:(const HUDStation *)stations count:(int)count {
    self.hidden = count < HUD_SIGHT_STATIONS;
    if (self.hidden) return;
    HUDStation last = stations[HUD_SIGHT_STATIONS - 1];
    if (_style == UIGunsightRingAndBead) {
        HUDStation cowl = stations[0];
        CGAffineTransform ring = SightTransform(cowl, cowl.level, kRingRadius, 20);
        CGAffineTransform bead = SightTransform(last, last.centre, kBeadRadius, 3);
        CGPathRef ringPath = CGPathCreateCopyByTransformingPath(_near, &ring);
        CGPathRef beadPath = CGPathCreateCopyByTransformingPath(_far, &bead);
        SetPartPath(_parts[0], ringPath);
        SetPartPath(_parts[1], beadPath);
        CGPathRelease(ringPath);
        CGPathRelease(beadPath);
        return;
    }
    _parts[0].position = last.centre;
}

@end

// Four corner marks of a square of side `size`, centred on the origin.
static CGPathRef BracketPath(CGFloat size) {
    CGMutablePathRef p = CGPathCreateMutable();
    const CGFloat s = size * 0.5, k = MAX(size * 0.22, 5);
    CGPoint corners[4] = { {-s, -s}, {s, -s}, {s, s}, {-s, s} };
    for (int i = 0; i < 4; i++) {
        CGFloat sx = corners[i].x > 0 ? -1 : 1, sy = corners[i].y > 0 ? -1 : 1;
        CGPathMoveToPoint(p, NULL, corners[i].x + sx * k, corners[i].y);
        CGPathAddLineToPoint(p, NULL, corners[i].x, corners[i].y);
        CGPathAddLineToPoint(p, NULL, corners[i].x, corners[i].y + sy * k);
    }
    return p;
}

static SKShapeNode *Bracket(void) {
    SKShapeNode *n = [SKShapeNode node];
    n.strokeColor = EnemyColor(0.9);
    n.lineWidth = 1.5;
    return n;
}

#pragma mark - Condition bars

// One row of the ship's condition on the right: a label, then a skewed bar
// filling a dark track that shows the bar's full length even when empty.
// What the next second of recharge adds is drawn just ahead of the fill in a
// fainter shade of the same colour, so a fast-filling bar shows a long chunk.
// All instruments use the same local coordinates. Only the complete strip
// scales to fit between the controller shoulders on short screens.
static void InstrumentBar(SKShapeNode *node, CGFloat width, CGFloat height) {
    CGFloat slant = MIN(width * .4, height * .38);
    CGPoint corners[] = {{0, 0}, {width - slant, 0}, {width, height}, {slant, height}};
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddLines(path, NULL, corners, 4);
    CGPathCloseSubpath(path);
    node.path = path;
    CGPathRelease(path);
}

static void FitInstrumentText(SKLabelNode *label, CGFloat width) {
    label.xScale = 1;
    label.xScale = MIN(1, width / MAX(1, CGRectGetWidth(label.frame)));
}

@interface ConditionBar : SKNode
- (instancetype)initWithTitle:(NSString *)title;
- (void)setLevel:(float)level recharge:(float)perSecond color:(SKColor *)color;
@end

static const CGFloat GaugeWidth = 87;
@implementation ConditionBar {
    SKShapeNode *_fill, *_chunk;
}

- (instancetype)initWithTitle:(NSString *)title {
    if ((self = [super init])) {
        SKLabelNode *label = Label(13, SKLabelHorizontalAlignmentModeRight);
        label.text = title;
        label.fontName = UIMonoBoldFont;
        label.fontColor = [SKColor colorWithWhite:.96 alpha:1];
        FitInstrumentText(label, 65);
        label.position = CGPointMake(-8, 0);
        [self addChild:label];
        SKShapeNode *track = [SKShapeNode node];
        track.fillColor = HUDColor(.18);
        InstrumentBar(track, GaugeWidth, 6);
        _fill = [SKShapeNode node];
        _chunk = [SKShapeNode node];
        for (SKShapeNode *n in @[track, _fill, _chunk]) {
            n.strokeColor = SKColor.clearColor;
            n.position = CGPointMake(0, -3);
            [self addChild:n];
        }
    }
    return self;
}

- (void)setLevel:(float)level recharge:(float)perSecond color:(SKColor *)color {
    level = clampf(level, 0, 1);
    float ahead = fminf(1 - level, fmaxf(perSecond, 0));
    InstrumentBar(_fill, GaugeWidth * level, 6);
    _fill.fillColor = color;
    _chunk.hidden = ahead < .001f;
    _chunk.position = CGPointMake(GaugeWidth * level, -3);
    InstrumentBar(_chunk, GaugeWidth * ahead, 6);
    _chunk.fillColor = [color colorWithAlphaComponent:.38];
}
@end

@implementation HUD {
    SKNode *_root;
    SensorScope *_forwardScope, *_rearScope;
    ConditionBar *_hullBar, *_shieldBar, *_laserBar;
    SKNode *_instruments;
    SKShapeNode *_boresight, *_cursor, *_cursorLine, *_ring;
    HUDGunsight *_gunsight;     // the chase view's, in the game's style
    ConditionBar *_thrust, *_boost;
    SKLabelNode *_scoreLabel, *_inputLabel, *_deadLabel;
    SKNode *_help;
    SKShapeNode *_damage;
    NSMutableArray<SKShapeNode *> *_brackets, *_arrows, *_leads;
    NSMutableArray<SKLabelNode *> *_distLabels;
    NSMutableArray<SKShapeNode *> *_navMarks;
    SKShapeNode *_aimMark;
    SKShapeNode *_selectedOutline, *_selectedLeadOutline, *_selectedLabelBacking;
    SKLabelNode *_statusLabel, *_secondaryLabel, *_bannerLabel;
    UIObjectiveList *_objectivePanel;
    SKNode *_messagePanel;
    SKNode *_secondaryRack;
    UIHorizontalStack *_secondaryRow;
    NSMutableArray<SKShapeNode *> *_secondarySegments;
    NSMutableArray<SKLabelNode *> *_messages;
    CGSize _laidOut;
    HUDInsets _laidOutInsets;
    NSString *_statusBar;
    BOOL _deathmatch, _visible[FlightHUDCount];
    HUDProgram _layout;
    NSMutableArray<SKLabelNode *> *_readouts;
    CGRect _safe;
    CGPoint _readout;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        self.scaleMode = SKSceneScaleModeResizeFill;
        self.backgroundColor = [SKColor clearColor];
        _root = [SKNode node];
        [self addChild:_root];
        [self build];
    }
    return self;
}

- (void)build {
    _forwardScope = [[SensorScope alloc] initRear:NO];
    _rearScope = [[SensorScope alloc] initRear:YES];
    for (SKNode *instrument in @[_forwardScope, _rearScope]) {
        instrument.zPosition = 25; [_root addChild:instrument];
    }

    _damage = [SKShapeNode shapeNodeWithRect:CGRectMake(0, 0, 10, 10)];
    _damage.fillColor = [SKColor colorWithRed:1 green:0.15 blue:0.1 alpha:1];
    _damage.strokeColor = [SKColor clearColor];
    _damage.alpha = 0;
    _damage.blendMode = SKBlendModeAdd;
    [_root addChild:_damage];

    _boresight = [SKShapeNode shapeNodeWithCircleOfRadius:9];
    _boresight.strokeColor = HUDColor(0.9);
    _boresight.lineWidth = 1.5;
    SKShapeNode *dot = [SKShapeNode shapeNodeWithCircleOfRadius:1.5];
    dot.fillColor = HUDColor(1);
    dot.strokeColor = [SKColor clearColor];
    [_boresight addChild:dot];
    for (int i = 0; i < 4; i++) {
        CGMutablePathRef p = CGPathCreateMutable();
        CGFloat a = i * M_PI_2;
        CGPathMoveToPoint(p, NULL, cos(a) * 13, sin(a) * 13);
        CGPathAddLineToPoint(p, NULL, cos(a) * 21, sin(a) * 21);
        SKShapeNode *tick = [SKShapeNode shapeNodeWithPath:p];
        CGPathRelease(p);
        tick.strokeColor = HUDColor(0.9);
        tick.lineWidth = 1.5;
        [_boresight addChild:tick];
    }
    [_root addChild:_boresight];
    _gunsight = [HUDGunsight gunsightWithStyle:UIThemeGunsight()];
    [_root addChild:_gunsight];

    _ring = [SKShapeNode shapeNodeWithCircleOfRadius:100];
    _ring.strokeColor = HUDColor(0.12);
    _ring.lineWidth = 1;
    [_root addChild:_ring];
    _cursorLine = [SKShapeNode node];
    _cursorLine.strokeColor = HUDColor(0.25);
    _cursorLine.lineWidth = 1;
    [_root addChild:_cursorLine];
    CGMutablePathRef cp = CGPathCreateMutable();
    CGPathMoveToPoint(cp, NULL, 0, 7); CGPathAddLineToPoint(cp, NULL, 7, 0);
    CGPathAddLineToPoint(cp, NULL, 0, -7); CGPathAddLineToPoint(cp, NULL, -7, 0);
    CGPathCloseSubpath(cp);
    _cursor = [SKShapeNode shapeNodeWithPath:cp];
    CGPathRelease(cp);
    _cursor.strokeColor = HUDColor(0.85);
    _cursor.lineWidth = 1.5;
    [_root addChild:_cursor];

    _instruments = [SKNode node];
    _instruments.zPosition = 24;
    [_root addChild:_instruments];
    CGPoint rim[] = {{-287, 58}, {-263, 6}, {-99, 6}, {-88, 0}, {88, 0},
                     {99, 6}, {263, 6}, {287, 58}, {99, 58}, {88, 64}, {-88, 64}, {-99, 58}};
    CGMutablePathRef path = CGPathCreateMutable();
    CGPathAddLines(path, NULL, rim, sizeof(rim) / sizeof(*rim));
    CGPathCloseSubpath(path);
    SKShapeNode *face = [SKShapeNode shapeNodeWithPath:path];
    CGPathRelease(path);
    face.fillColor = [SKColor colorWithRed:.012 green:.042 blue:.075 alpha:.84];
    face.strokeColor = HUDColor(.34);
    [_instruments addChild:face];
    _thrust = [[ConditionBar alloc] initWithTitle:L10n(@"hud.thrust")];
    _boost = [[ConditionBar alloc] initWithTitle:L10n(@"cockpit.lamp.boost")];
    _hullBar = [[ConditionBar alloc] initWithTitle:L10n(@"hud.hull")];
    _shieldBar = [[ConditionBar alloc] initWithTitle:L10n(@"hud.shield")];
    _laserBar = [[ConditionBar alloc] initWithTitle:L10n(@"hud.laser")];
    for (ConditionBar *bar in @[_hullBar, _shieldBar, _laserBar, _thrust, _boost]) [_instruments addChild:bar];

    _scoreLabel = Label(16, SKLabelHorizontalAlignmentModeRight);
    [_root addChild:_scoreLabel];
    _inputLabel = Label(12, SKLabelHorizontalAlignmentModeLeft);
    _inputLabel.fontColor = HUDColor(0.55);
    [_root addChild:_inputLabel];
    _deadLabel = Label(30, SKLabelHorizontalAlignmentModeCenter);
    _deadLabel.text = L10n(@"hud.destroyed");
    _deadLabel.fontColor = EnemyColor(0.95);
    _deadLabel.hidden = YES;
    [_root addChild:_deadLabel];

    _help = [SKNode node];
    NSArray *lines = L10nList(@"hud.help");
    for (NSUInteger i = 0; i < lines.count; i++) {
        SKLabelNode *l = Label(12, SKLabelHorizontalAlignmentModeLeft);
        l.text = lines[i];
        l.fontColor = HUDColor(0.7);
        l.position = CGPointMake(0, -(CGFloat)i * 17);
        [_help addChild:l];
    }
    _help.hidden = YES;
    _help.zPosition = 200;
    [_root addChild:_help];

    _navMarks = [NSMutableArray array];
    _aimMark = [SKShapeNode node];
    CGMutablePathRef am = CGPathCreateMutable();
    CGPathMoveToPoint(am, NULL, 0, 12); CGPathAddLineToPoint(am, NULL, 12, 0); CGPathAddLineToPoint(am, NULL, 0, -12); CGPathAddLineToPoint(am, NULL, -12, 0);
    CGPathCloseSubpath(am);
    _aimMark.path = am;
    CGPathRelease(am);
    _aimMark.strokeColor = TargetColor(1);
    _aimMark.lineWidth = 1;
    SKShapeNode *aimOutline = [SKShapeNode shapeNodeWithPath:_aimMark.path];
    aimOutline.strokeColor = [SKColor colorWithWhite:0 alpha:0.9];
    aimOutline.lineWidth = 3;
    aimOutline.zPosition = -1;
    [_aimMark addChild:aimOutline];
    _aimMark.zPosition = 20;
    [_root addChild:_aimMark];
    _statusLabel = Label(13, SKLabelHorizontalAlignmentModeCenter);
    [_root addChild:_statusLabel];
    _secondaryLabel = Label(12, SKLabelHorizontalAlignmentModeRight);
    _secondaryLabel.fontColor = UIColorWithOpacity(UIAmber, 0.9);
    _secondaryRow = [UIHorizontalStack node];
    _secondaryLabel.fontName = UIMonoBoldFont;
    _secondaryRow.spacing = 8;
    _secondaryRow.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;
    [_secondaryRow addArrangedNode:_secondaryLabel];
    _secondaryRack = [SKNode node];
    [_secondaryRow addArrangedNode:_secondaryRack layoutBounds:CGRectMake(0, 0, 200, 6)];
    _secondarySegments = [NSMutableArray array];
    [_instruments addChild:_secondaryRow];
    _bannerLabel = Label(30, SKLabelHorizontalAlignmentModeCenter);
    _bannerLabel.fontName = UIMonoBoldFont;
    _bannerLabel.alpha = 0;
    [_root addChild:_bannerLabel];
    _objectivePanel = [[UIObjectiveList alloc] initWithTitle:nil fontSize:14];
    [_root addChild:_objectivePanel];
    _messagePanel = [SKNode node];
    [_root addChild:_messagePanel];
    _messages = [NSMutableArray array];

    // One selected contact: dark outlines retain contrast against both the
    // starfield and bright hulls, without making every contact louder.
    _selectedOutline = [SKShapeNode node];
    _selectedLeadOutline = [SKShapeNode node];
    for (SKShapeNode *outline in @[_selectedOutline, _selectedLeadOutline]) {
        outline.strokeColor = [SKColor colorWithWhite:0 alpha:0.9];
        outline.lineWidth = 3;
        outline.zPosition = 19;
        outline.hidden = YES;
        [_root addChild:outline];
    }
    CGMutablePathRef leadOutline = CGPathCreateMutable();
    CGPathAddEllipseInRect(leadOutline, NULL, CGRectMake(-5, -5, 10, 10));
    for (int i = 0; i < 4; i++) {
        CGFloat a = i * M_PI_2;
        CGPathMoveToPoint(leadOutline, NULL, cos(a) * 5, sin(a) * 5);
        CGPathAddLineToPoint(leadOutline, NULL, cos(a) * 9, sin(a) * 9);
    }
    _selectedLeadOutline.path = leadOutline;
    CGPathRelease(leadOutline);
    _selectedLabelBacking = [SKShapeNode node];
    _selectedLabelBacking.fillColor = [SKColor colorWithWhite:0.015 alpha:0.85];
    _selectedLabelBacking.strokeColor = TargetColor(0.35);
    _selectedLabelBacking.lineWidth = 0.75;
    _selectedLabelBacking.zPosition = 21;
    _selectedLabelBacking.hidden = YES;
    [_root addChild:_selectedLabelBacking];

    _brackets = [NSMutableArray array];
    _arrows = [NSMutableArray array];
    _leads = [NSMutableArray array];
    _distLabels = [NSMutableArray array];
    for (int i = 0; i < MAX_TARGETS; i++) {
        SKShapeNode *b = Bracket();
        b.hidden = YES;
        [_root addChild:b];
        [_brackets addObject:b];

        CGMutablePathRef ap = CGPathCreateMutable();
        CGPathMoveToPoint(ap, NULL, 14, 0);
        CGPathAddLineToPoint(ap, NULL, -6, 8);
        CGPathAddLineToPoint(ap, NULL, -2, 0);
        CGPathAddLineToPoint(ap, NULL, -6, -8);
        CGPathCloseSubpath(ap);
        SKShapeNode *a = [SKShapeNode shapeNodeWithPath:ap];
        CGPathRelease(ap);
        a.fillColor = EnemyColor(0.8);
        a.strokeColor = [SKColor clearColor];
        a.hidden = YES;
        [_root addChild:a];
        [_arrows addObject:a];

        SKShapeNode *lead = [SKShapeNode shapeNodeWithCircleOfRadius:5];
        lead.strokeColor = EnemyColor(0.95);
        lead.lineWidth = 1.5;
        SKShapeNode *cross = [SKShapeNode node];
        CGMutablePathRef xp = CGPathCreateMutable();
        CGPathMoveToPoint(xp, NULL, -9, 0); CGPathAddLineToPoint(xp, NULL, -5, 0);
        CGPathMoveToPoint(xp, NULL, 9, 0); CGPathAddLineToPoint(xp, NULL, 5, 0);
        CGPathMoveToPoint(xp, NULL, 0, -9); CGPathAddLineToPoint(xp, NULL, 0, -5);
        CGPathMoveToPoint(xp, NULL, 0, 9); CGPathAddLineToPoint(xp, NULL, 0, 5);
        cross.path = xp;
        CGPathRelease(xp);
        cross.strokeColor = EnemyColor(0.95);
        cross.lineWidth = 1.5;
        [lead addChild:cross];
        lead.hidden = YES;
        [_root addChild:lead];
        [_leads addObject:lead];

        SKLabelNode *d = Label(11, SKLabelHorizontalAlignmentModeLeft);
        d.fontColor = EnemyColor(0.85);
        d.hidden = YES;
        [_root addChild:d];
        [_distLabels addObject:d];
    }
}

- (void)applyLayout:(HUDFrame)frame {
    NSString *source = frame.statusBar ?: @"";
    if (_deathmatch != frame.respawning || ![_statusBar isEqualToString:source]) {
        _statusBar = [source copy];
        _deathmatch = frame.respawning;
        if (!FlightHUDCompile(source, &_layout))
            FlightHUDCompile(@(FlightStatusBar(_deathmatch)), &_layout);
        if (!_readouts) _readouts = [NSMutableArray array];
        while (_readouts.count > _layout.textCount) {
            [_readouts.lastObject removeFromParent];
            [_readouts removeLastObject];
        }
        while (_readouts.count < _layout.textCount) {
            SKLabelNode *label = Label(16, SKLabelHorizontalAlignmentModeLeft);
            [_root addChild:label];
            [_readouts addObject:label];
        }
        _laidOut = CGSizeZero;
    }
    for (int i = 0; i < FlightHUDCount; i++)
        _visible[i] = HUDVisible(_layout.commands[i], frame.stats);
}

- (CGPoint)positionFor:(int)widget native:(CGPoint)point {
    return HUDPosition(_layout.commands[widget], _safe, point, _readout);
}

- (CGPoint)stripPosition:(int)widget {
    CGPoint point = [self positionFor:widget native:CGPointZero];
    if (_layout.commands[widget].anchor == HUDAnchorNative) return point;
    return [_instruments convertPoint:point fromNode:_root];
}

- (void)layoutIfNeeded {
    CGSize s = self.size;
    HUDInsets insets = self.contentInsets;
    if (CGSizeEqualToSize(s, _laidOut) &&
        insets.left == _laidOutInsets.left && insets.right == _laidOutInsets.right &&
        insets.top == _laidOutInsets.top && insets.bottom == _laidOutInsets.bottom) return;
    _laidOutInsets = insets;
    _laidOut = s;
    _safe = CGRectMake(insets.left, insets.bottom, MAX(0, s.width - insets.left - insets.right),
                       MAX(0, s.height - insets.top - insets.bottom));
    CGFloat lane = MAX(1, s.width - MAX(376, insets.left + insets.right + 300));
    CGFloat scale = MIN(1.35, MIN(lane / 574, MAX(.76, s.height / 710)));
    [_instruments setScale:scale];

    _help.position = CGPointMake(40, s.height - 40);
    _messagePanel.position = CGPointMake(s.width / 2, s.height - 110);
    _bannerLabel.position = CGPointMake(s.width / 2, s.height * 0.68);
    BOOL compact = s.height < 550;
    CGFloat scopeScale = ScannerScale(s);
    [_forwardScope setScale:scopeScale]; [_rearScope setScale:scopeScale];
    CGFloat scopeInset = 84 * scopeScale + 10;
    CGPoint forward = CGPointMake(insets.left + scopeInset, s.height - insets.top - scopeInset);
    CGPoint rear = CGPointMake(s.width - insets.right - scopeInset, forward.y);
    _forwardScope.position = forward;
    _rearScope.position = rear;
    CGFloat topMargin = insets.top + (compact ? 12 : 28);
    // The objective rows hang from the top margin, clear of the forward
    // scope's drawn edge, whatever its scale.
    CGFloat objectivesLeft = CGRectGetMaxX(_forwardScope.discFrame) + (compact ? 20 : 28);
    CGFloat objectivesRight = CGRectGetMinX(_rearScope.discFrame) - 12;
    _readout = CGPointMake(objectivesLeft, s.height - topMargin);
    _forwardScope.position = [self positionFor:HUDForward native:forward];
    _rearScope.position = [self positionFor:HUDRear native:rear];
    _instruments.position = [self positionFor:HUDInstruments native:CGPointMake(s.width / 2, MAX(10, insets.bottom + 5))];
    // Strip controls live in instrument coordinates so the complete assembly
    // scales together on phones. Screen anchors can also place individual rows.
    _hullBar.position = [self stripPosition:HUDHull];
    _shieldBar.position = [self stripPosition:HUDShield];
    _laserBar.position = [self stripPosition:HUDLaser];
    _thrust.position = [self stripPosition:HUDThrust];
    _boost.position = [self stripPosition:HUDBoost];
    _secondaryRow.position = [self stripPosition:HUDAmmo];
    _objectivePanel.position = [self positionFor:HUDObjectives native:_readout];
    _scoreLabel.position = [self positionFor:HUDScore native:_readout];
    _deadLabel.position = [self positionFor:_layout.commands[HUDRespawn].present ? HUDRespawn : HUDDestroyed
                                      native:RectCenter(_safe)];
    _inputLabel.position = [self positionFor:HUDInput native:CGPointMake(insets.left + 12, insets.bottom + 12)];
    for (int i = 0; i < _layout.textCount; i++) {
        HUDCommand draw = _layout.text[i].draw;
        _readouts[i].position = HUDPosition(draw, _safe, _readout, _readout);
        _readouts[i].fontSize = compact ? 12 : 16;
        _readouts[i].horizontalAlignmentMode = draw.anchor == HUDAnchorTopRight || draw.anchor == HUDAnchorBottomRight
            ? SKLabelHorizontalAlignmentModeRight : SKLabelHorizontalAlignmentModeLeft;
    }
    _objectivePanel.maximumWidth = MAX(80, objectivesRight - objectivesLeft);
    CGFloat helpWidth = MAX(1, MIN(760, s.width - insets.left - insets.right - 48));
    CGFloat helpY = 0;
    for (SKNode *node in _help.children) if ([node isKindOfClass:SKLabelNode.class]) {
        SKLabelNode *label = (SKLabelNode *)node;
        label.numberOfLines = 0;
        label.preferredMaxLayoutWidth = MAX(1, helpWidth - 32);
        label.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
        label.position = CGPointMake(16, -16 + helpY);
        helpY -= CGRectGetHeight(label.frame) + 8;
    }
    [[_help childNodeWithName:@"help-backdrop"] removeFromParent];
    CGFloat helpHeight = -helpY + 24;
    SKSpriteNode *helpBackdrop = [SKSpriteNode spriteNodeWithColor:[SKColor colorWithWhite:0 alpha:0.92]
        size:CGSizeMake(helpWidth, helpHeight)];
    helpBackdrop.name = @"help-backdrop"; helpBackdrop.anchorPoint = CGPointMake(0, 1); helpBackdrop.zPosition = -1;
    [_help addChild:helpBackdrop];
    _help.position = CGPointMake(insets.left + (s.width - insets.left - insets.right - helpWidth) / 2,
        insets.bottom + (s.height - insets.top - insets.bottom + helpHeight) / 2);
    CGPathRef dp = CGPathCreateWithRect(CGRectMake(0, 0, s.width, s.height), NULL);
    _damage.path = dp;
    CGPathRelease(dp);
    _ring.position = _cursor.position = CGPointMake(s.width / 2, s.height / 2);
    [self layoutMessages];
}

- (void)layoutMessages {
    CGSize size = self.size;
    BOOL compact = size.height < 550;
    CGFloat width = compact ? MAX(160, size.width - _contentInsets.left - _contentInsets.right - 400)
                            : MIN(760, size.width - _contentInsets.left - _contentInsets.right - 48);
    CGRect objectives = [_objectivePanel calculateAccumulatedFrame];
    CGFloat top = size.height - _contentInsets.top - 100;
    if (!_objectivePanel.hidden && _objectivePanel.items.count) top = MIN(top, CGRectGetMinY(objectives) - 12);
    _messagePanel.position = CGPointMake(size.width / 2, top);
    CGFloat y = 0;
    for (NSUInteger i = 0; i < _messages.count; i++) {
        SKLabelNode *label = _messages[i];
        // Short phone screens reserve the central lane for the latest radio
        // line; older lines have already had their time on screen.
        label.hidden = compact && i > 0;
        label.numberOfLines = 0;
        label.preferredMaxLayoutWidth = MAX(1, width);
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
        label.position = CGPointMake(0, y);
        y -= CGRectGetHeight(label.frame) + 8;
    }
}

- (void)layoutSecondary {
    NSUInteger count = _secondarySegments.count;
    CGFloat width = GaugeWidth;
    [_secondaryRow setLayoutBounds:CGRectMake(0, 0, width, 6) forArrangedNode:_secondaryRack];
    [_secondaryRow layout];
    if (!count) return;
    CGFloat gap = MIN(2, width / (count * 8));
    CGFloat segmentWidth = (width - gap * (count - 1)) / count;
    for (NSUInteger i = 0; i < count; i++) {
        SKShapeNode *segment = _secondarySegments[i];
        segment.position = CGPointMake(i * (segmentWidth + gap), 0);
        InstrumentBar(segment, segmentWidth, 6);
    }
}

- (void)updateSecondary:(int)remaining capacity:(int)capacity name:(NSString *)name {
    capacity = MIN(256, MAX(0, MAX(capacity, remaining)));
    remaining = MAX(0, remaining);
    if (_secondarySegments.count != (NSUInteger)capacity) {
        [_secondaryRack removeAllChildren];
        [_secondarySegments removeAllObjects];
        for (int i = 0; i < capacity; i++) {
            SKShapeNode *segment = [SKShapeNode node];
            segment.lineWidth = 0.75;
            [_secondaryRack addChild:segment];
            [_secondarySegments addObject:segment];
        }
        [self layoutSecondary];
    }
    for (NSUInteger i = 0; i < _secondarySegments.count; i++) {
        BOOL loaded = i < (NSUInteger)remaining;
        _secondarySegments[i].fillColor = UIColorWithOpacity(UIAmber, loaded ? 0.9 : 0.04);
        _secondarySegments[i].strokeColor = UIColorWithOpacity(UIAmber, loaded ? 0.95 : 0.4);
    }
    if (UISetLabelText(_secondaryLabel, name.length ? name : @"")) {
        FitInstrumentText(_secondaryLabel, 65);
        [_secondaryRow layout];
    }
}

- (void)updateInstruments:(CockpitFrame)frame contacts:(const CockpitContact *)contacts count:(NSUInteger)count cockpit:(BOOL)cockpit {
    [self layoutIfNeeded];
    [_forwardScope updateFrame:frame contacts:contacts count:count];
    [_rearScope updateFrame:frame contacts:contacts count:count];
    _hullBar.hidden = cockpit || !_visible[HUDHull];
    _laserBar.hidden = cockpit || !_visible[HUDLaser];
    _shieldBar.hidden = cockpit || !_visible[HUDShield] || frame.shieldRecharge <= 0;     // a ship with no shield shows none
    [_hullBar setLevel:frame.hull recharge:0 color:frame.hull < 0.3 ? EnemyColor(0.9) : HUDColor(0.8)];
    [_shieldBar setLevel:frame.shield recharge:frame.shieldRecharge color:UIColorWithOpacity(UIShield, 0.85)];
    [_laserBar setLevel:frame.weaponEnergy recharge:frame.weaponRecharge
                  color:frame.weaponEnergy < frame.weaponShotEnergy ? EnemyColor(0.9) : UIColorWithOpacity(UIYellow, 0.85)];
}

- (NSArray<SKNode *> *)conditionRows { return @[_hullBar, _shieldBar, _laserBar, _secondaryRow]; }
- (SKLabelNode *)scoreLabel { return _scoreLabel; }
- (SKNode *)forwardScope { return _forwardScope; }
- (SKNode *)rearScope { return _rearScope; }
- (BOOL)helpVisible { return !_help.hidden; }
- (CGRect)helpRect { return _help.frame; }
- (CGRect)objectivesRect { return _objectivePanel.hidden ? CGRectZero : [_objectivePanel calculateAccumulatedFrame]; }
- (CGRect)messagesRect { return _messagePanel.hidden ? CGRectZero : [_messagePanel calculateAccumulatedFrame]; }

- (BOOL)showsInput { return !_inputLabel.hidden; }
- (void)setInputText:(NSString *)text { _inputLabel.text = text; }
- (void)toggleHelp {
    [self setHelpVisible:_help.hidden];
}
- (void)setHelpVisible:(BOOL)visible {
    _help.hidden = !visible;
    _objectivePanel.hidden = !_visible[HUDObjectives] || visible || !_objectivePanel.items.count;
    [self layoutMessages];
}

- (void)setObjectives:(NSArray<ObjectiveReadout *> *)objectives {
    CGFloat previousHeight = _objectivePanel.contentSize.height;
    _objectivePanel.items = objectives;
    [self layoutIfNeeded];
    if (_objectivePanel.contentSize.height != previousHeight) [self layoutMessages];
}

- (void)showMessage:(NSString *)text from:(NSString *)from {
    SKLabelNode *l = Label(TARGET_OS_TV ? 20 : 15, SKLabelHorizontalAlignmentModeCenter);
    l.text = from.length ? [NSString stringWithFormat:@"%@: %@", [from uppercaseString], text] : text;
    l.fontColor = [SKColor colorWithRed:0.85 green:0.95 blue:1 alpha:1];
    [_messagePanel addChild:l];
    [_messages insertObject:l atIndex:0];
    while (_messages.count > 3) { [_messages.lastObject removeFromParent]; [_messages removeLastObject]; }
    [self layoutIfNeeded];
    [self layoutMessages];
    [l runAction:[SKAction sequence:@[[SKAction waitForDuration:7], [SKAction fadeOutWithDuration:1.5]]]];
}

- (void)clearMessages {
    [_messagePanel removeAllChildren];
    [_messages removeAllObjects];
}

- (void)showBanner:(NSString *)text color:(SKColor *)color {
    _bannerLabel.text = text;
    _bannerLabel.fontColor = color ?: HUDColor(1);
    [_bannerLabel removeAllActions];
    _bannerLabel.alpha = 1;
    [_bannerLabel runAction:[SKAction sequence:@[[SKAction waitForDuration:2.5], [SKAction fadeOutWithDuration:1.0]]]];
}

- (void)updateFrame:(HUDFrame)f targets:(const HUDTarget *)targets count:(NSUInteger)count {
    [self applyLayout:f];
    [self layoutIfNeeded];
    _forwardScope.hidden = !_visible[HUDForward];
    _rearScope.hidden = !_visible[HUDRear];
    _thrust.hidden = !_visible[HUDThrust];
    _boost.hidden = !_visible[HUDBoost];
    _secondaryRow.hidden = !_visible[HUDAmmo];
    _statusLabel.hidden = !_visible[HUDStatus];
    _inputLabel.hidden = !_visible[HUDInput] || !_help.hidden;
    for (int i = 0; i < _layout.textCount; i++) {
        HUDText *text = &_layout.text[i];
        SKLabelNode *label = _readouts[i];
        label.hidden = !_help.hidden || !HUDVisible(text->draw, f.stats);
        if (!label.hidden) UISetLabelText(label, HUDTextValue(text, f.stats, f.configStrings));
    }
    if (!_visible[HUDTargets]) count = 0;
    CGSize s = self.size;
    CGPoint center = CGPointMake(s.width / 2, s.height / 2);

    BOOL perspective = !f.cockpit && f.sightStations > 0;
    _boresight.hidden = !_visible[HUDSight] || !f.boresightVisible || f.playerDead || perspective;
    _boresight.position = f.boresight;
    [_gunsight showStations:f.sight count:_visible[HUDSight] && perspective && !f.playerDead ? f.sightStations : 0];

    CGFloat ringR = MIN(s.width, s.height) * 0.22;
    _ring.hidden = _cursor.hidden = _cursorLine.hidden = !f.mouseCaptured || f.playerDead;
    _ring.xScale = _ring.yScale = ringR / 100.0;
    CGPoint cur = PointAdd(center, PointScale(f.mouseStick, ringR));
    _cursor.position = cur;
    if (!_cursorLine.hidden) {
        CGMutablePathRef lp = CGPathCreateMutable();
        CGPathMoveToPoint(lp, NULL, center.x, center.y);
        CGPathAddLineToPoint(lp, NULL, cur.x, cur.y);
        _cursorLine.path = lp;
        CGPathRelease(lp);
    }

    _instruments.hidden = !_visible[HUDInstruments] || f.cockpit || f.playerDead;
    [_thrust setLevel:f.throttle recharge:0 color:f.boosting ? UIColorWithOpacity(UIBoost, 1) : HUDColor(.95)];
    [_boost setLevel:f.boostEnergy recharge:0 color:UIColorWithOpacity(UIBoost, .92)];
    HUDCommand score = _layout.commands[HUDScore];
    _scoreLabel.hidden = !_visible[HUDScore] || !_help.hidden;
    if (!_scoreLabel.hidden)
        UISetLabelText(_scoreLabel, L10nFormat(@"hud.score", HUDValue(score, 0, f.stats), HUDValue(score, 1, f.stats)));
    UISetLabelText(_deadLabel, L10n(_visible[HUDRespawn] ? @"hud.destroyed" : @"hud.destroyed_campaign"));
    _scoreLabel.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    _scoreLabel.fontSize = MIN(s.width, s.height) < 550 ? 12 : 16;
    BOOL objectivesWereHidden = _objectivePanel.hidden;
    _objectivePanel.hidden = !_visible[HUDObjectives] || !_help.hidden || !_objectivePanel.items.count;
    if (objectivesWereHidden != _objectivePanel.hidden) [self layoutMessages];
    HUDCommand ammo = _layout.commands[HUDAmmo];
    if (!_secondaryRow.hidden)
        [self updateSecondary:HUDValue(ammo, 0, f.stats) capacity:HUDValue(ammo, 1, f.stats) name:f.secondaryName];
    _aimMark.hidden = !_visible[HUDSight] || !f.aimVisible || f.playerDead;
    _aimMark.position = f.aim;
    _aimMark.zRotation = 0.0;
    UISetLabelText(_statusLabel, f.status ?: @"");
    _statusLabel.position = [self positionFor:HUDStatus native:CGPointMake(f.boresight.x, f.boresight.y - 40)];
    _deadLabel.hidden = !f.playerDead || !(_visible[HUDRespawn] || _visible[HUDDestroyed]);
    _damage.alpha = f.damageFlash * 0.35;

    _selectedOutline.hidden = _selectedLeadOutline.hidden = _selectedLabelBacking.hidden = YES;
    for (NSUInteger i = 0; i < MAX_TARGETS; i++) {
        SKShapeNode *b = _brackets[i], *a = _arrows[i], *l = _leads[i];
        SKLabelNode *d = _distLabels[i];
        if (i >= count || f.playerDead) { b.hidden = a.hidden = l.hidden = d.hidden = YES; continue; }
        HUDTarget t = targets[i];
        SKColor *c = t.selected ? TargetColor(1) : KindColor(t.kind, 0.9);
        BOOL nav = t.kind == HUDKindNav;
        b.hidden = !t.onScreen;
        d.hidden = !t.onScreen;
        // Off-screen arrows only for what matters: hostile fighters, navs, the selection.
        a.hidden = t.onScreen || !(t.selected || nav || (t.kind == HUDKindEnemy && !t.capital));
        l.hidden = !(t.onScreen && t.hasLead && (t.selected || (t.kind == HUDKindEnemy && !t.capital)));
        b.strokeColor = c;
        b.lineWidth = t.selected ? 1 : 1.5;
        b.zPosition = a.zPosition = l.zPosition = t.selected ? 20 : 0;
        a.fillColor = t.selected ? c : KindColor(t.kind, 0.7);
        a.strokeColor = t.selected ? [SKColor colorWithWhite:0 alpha:0.9] : SKColor.clearColor;
        a.lineWidth = t.selected ? 2 : 0;
        [a setScale:t.selected ? 1.4 : 1];
        l.strokeColor = t.selected ? c : EnemyColor(0.8);
        [l setScale:t.selected ? 1.35 : 1];
        // The stroke scales with the node: the selection's stays 1 pt.
        l.lineWidth = t.selected ? 1 / l.xScale : 1.5;
        for (SKShapeNode *tick in l.children) {
            tick.strokeColor = l.strokeColor;
            tick.lineWidth = l.lineWidth;
        }
        d.fontColor = c;
        d.fontName = t.selected ? UIMonoBoldFont : UIMonoFont;
        d.fontSize = t.selected ? 14 : 11;
        d.zPosition = t.selected ? 22 : 0;
        d.numberOfLines = t.selected ? 2 : 1;
        d.preferredMaxLayoutWidth = t.selected ? MIN(320, s.width - 24) : 0;
        if (t.onScreen) {
            b.position = t.point;
            CGPathRef bp;
            if (nav) {
                CGMutablePathRef np = CGPathCreateMutable();
                CGPathMoveToPoint(np, NULL, 0, 12); CGPathAddLineToPoint(np, NULL, 12, 0);
                CGPathAddLineToPoint(np, NULL, 0, -12); CGPathAddLineToPoint(np, NULL, -12, 0);
                CGPathCloseSubpath(np);
                bp = np;
            } else {
                bp = BracketPath(roundf(t.selected ? MAX(44, t.size) : t.size));
            }
            b.path = bp;
            CGPathRelease(bp);
            NSString *dist = t.distance >= 1000 ? L10nFormat(@"units.km1_short", t.distance / 1000.0)
                                                : L10nFormat(@"units.m_short", (int)t.distance);
            BOOL named = t.label && (t.selected || t.capital || nav);
            NSString *text = named ? [NSString stringWithFormat:@"%@ %@", t.label, dist] : dist;
            UISetLabelText(d, t.selected ? L10nFormat(@"hud.target_prefix", text) : text);
            CGFloat half = nav ? 12 : (t.selected ? MAX(44, t.size) : t.size) * 0.5;
            d.position = PointAdd(t.point, CGPointMake(half + 6, half + (t.selected ? 10 : -4)));
            if (t.selected) {
                CGRect text = d.frame;
                // Keep the larger label below the contact, away from the
                // forward lead marker. Flip above near the bottom edge.
                CGFloat labelY = t.point.y - half - 12 - text.size.height / 2;
                if (labelY - text.size.height / 2 < 12)
                    labelY = t.point.y + half + 12 + text.size.height / 2;
                d.position = CGPointMake(MAX(12, MIN(t.point.x - text.size.width / 2, s.width - text.size.width - 12)),
                                         MAX(text.size.height / 2 + 12, MIN(labelY, s.height - text.size.height / 2 - 12)));
                CGPathRef plate = CGPathCreateWithRoundedRect(CGRectInset(d.frame, -6, -4), 3, 3, NULL);
                _selectedLabelBacking.path = plate;
                CGPathRelease(plate);
                _selectedLabelBacking.hidden = NO;
                _selectedOutline.path = b.path;
                _selectedOutline.position = b.position;
                _selectedOutline.hidden = NO;
                _selectedLeadOutline.position = t.lead;
                [_selectedLeadOutline setScale:l.xScale];
                _selectedLeadOutline.lineWidth = 3 / l.xScale;
                _selectedLeadOutline.hidden = l.hidden;
            }
            l.position = t.lead;
        } else {
            a.position = t.point;
            a.zRotation = t.angle;
        }
    }
}

@end
