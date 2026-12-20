#import "ui/CampaignScreens.h"
#import "Shared.h"
#import "Story.h"
#import "Audio.h"
#import "Common.h"
#import <ImageIO/ImageIO.h>

// The menu shows one page of rows at a time.
#define MenuRowLimit 6

// The menu View's own measurements, for a short screen and for a regular one.
typedef struct { CGFloat width, rowHeight, rowHeightFraction, gap, minimumHeader, headerPadding; } MenuMetrics;
static const MenuMetrics CompactMenu = { 316, 46, 1, 5, 78, 33 }, RegularMenu = { 390, 62, 0.105, 8, 150, 62 };
static const CGFloat MinimumRowHeight = 30;

@interface MainMenu () <UIMotionScene, UIScreenDelegate>
@end

@implementation MainMenu {
    // _stage sits at the scene centre so the whole menu can scale about it;
    // _root and _ghost undo that offset, so content is laid out in scene space.
    SKNode *_stage, *_scenery, *_root, *_ghost, *_target;
    SKTexture *_art;
    MainMenuFacts _facts;
    MenuModel *_menu;
    MenuModel *_freeFlightMenu;
    UIScreenView *_shortcuts;
    CGRect _rows[MenuRowLimit];
    CGSize _laidOut;
    MainMenuInsets _usedInsets;
    NSUInteger _selected, _firstRow;
    BOOL _controls;
    CGPoint _pendingPoint;
    BOOL _hasPendingPoint;

    UITransition _transition;
    BOOL _presented, _boot;
    CGSize _sceneryLaidOut;
    SKSpriteNode *_artNode, *_backdropNode;
    SKNode *_rowNodes[MenuRowLimit];
    NSMutableArray<SKLabelNode *> *_header, *_rowLabels[MenuRowLimit];
    UIHover *_hover;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        _touchNavigationEnabled = TARGET_OS_IOS || TARGET_OS_TV;
        self.scaleMode = SKSceneScaleModeResizeFill;
        // The backdrop is a sprite rather than the scene colour so the menu
        // can fade as a whole over whatever is behind it.
        self.backgroundColor = [SKColor clearColor];
        self.speed = 1 / UIMotionTimeScale();
        _hover = [UIHover new];
        _stage = [SKNode node];
        _scenery = [SKNode node];
        _root = [SKNode node];
        _ghost = [SKNode node];
        [_stage addChild:_scenery];
        [_stage addChild:_root];
        [_stage addChild:_ghost];
        [self addChild:_stage];

        [self showFacts:(MainMenuFacts){0}];
    }
    return self;
}

// The background painting is a full-screen image, decoded while the menu is
// in use and released for flight.
- (SKTexture *)artTexture {
    if (_art) return _art;
    NSURL *url = FSURL(@"menu", @"background", @"jpg");
    CGImageSourceRef source = url ? CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL) : NULL;
    if (!source) return nil;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    if (!image) return nil;
    _art = [SKTexture textureWithCGImage:image];
    CGImageRelease(image);
    return _art;
}

- (void)unload {
    [_scenery removeAllChildren];
    [_root removeAllChildren];
    _artNode = _backdropNode = nil;
    _art = nil;
}

- (void)refreshFacts:(MainMenuFacts)facts {
    _facts = facts;
    if (!_controls) [self rebuild];
}

- (void)showFacts:(MainMenuFacts)facts {
    _facts = facts;
    _freeFlightMenu = nil;
    _selected = _firstRow = 0;
    _controls = NO;
    _controlsPanel = nil;
    _hasPendingPoint = NO;
    _transition = _presented ? UITransitionIntro : UITransitionNone;
    [self rebuild];
}

- (void)showFreeFlights:(MenuModel *)menu {
    _freeFlightMenu = menu;
    _selected = _firstRow = 0;
    _transition = UITransitionPage;
    [self rebuild];
}

- (NSString *)selectedFreeFlight {
    return _freeFlightMenu ? [_menu choiceToActivateAt:_selected].identifier : nil;
}

- (void)loadLayout {
    // Quitting is a desktop command, whatever the caller knew about the device.
    MainMenuFacts facts = _facts;
    facts.canQuit = !self.touchNavigationEnabled;
    _menu = _freeFlightMenu ?: MainMenuModel(facts);
}

- (void)setTouchNavigationEnabled:(BOOL)enabled {
    if (_touchNavigationEnabled == enabled) return;
    _touchNavigationEnabled = enabled;
    [self rebuild];
}

- (NSUInteger)rowChoiceCount {
    NSUInteger shortcuts = _freeFlightMenu ? 1 : _facts.hangar + _facts.gameCenterMultiplayer + _facts.freeFlight;
    return _menu.choices.count - shortcuts;
}

- (NSUInteger)rowCount {
    return MIN(self.rowChoiceCount - _firstRow, (NSUInteger)MenuRowLimit);
}

- (NSUInteger)selectedRow {
    NSRange rows = NSMakeRange(_firstRow, self.rowCount);
    return NSLocationInRange(_selected, rows) ? _selected - rows.location : NSNotFound;
}

// The toolbar holds the choices that are not rows; choosing one highlights it.
- (UIScreenView *)buildShortcuts {
    NSString *chosen = _selected < _menu.choices.count ? _menu.choices[_selected].identifier : @"";
    return [UIScreenView screenNamed:@"menu" size:self.size insets:_usedInsets values:@{
        @"unit": _menu.title ?: @"",
        @"hangar": @(!_freeFlightMenu && _facts.hangar), @"hangarSelected": @([chosen isEqualToString:@"hangar"]),
        @"gameCenter": @(!_freeFlightMenu && _facts.gameCenterMultiplayer), @"gameCenterSelected": @([chosen isEqualToString:@"gamecenter"]),
        @"freeFlight": @(!_freeFlightMenu && _facts.freeFlight), @"freeFlightSelected": @([chosen isEqualToString:@"free-flight"]),
        @"freeFlightMenu": @(_freeFlightMenu != nil), @"backSelected": @([chosen isEqualToString:@"back"]),
        @"previousPage": @(_firstRow > 0),
        @"nextPage": @(_firstRow + self.rowCount < self.rowChoiceCount),
    } delegate:self];
}

- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    if ([action isEqualToString:@"previous-page"]) { _selected = _firstRow - MenuRowLimit; return; }
    if ([action isEqualToString:@"next-page"]) { _selected = _firstRow + MenuRowLimit; return; }
    NSUInteger index = [_menu indexOfChoice:action];
    if (index != NSNotFound) _selected = index;
}

- (SKLabelNode *)label:(NSString *)text size:(CGFloat)size color:(UIRGB)color opacity:(CGFloat)opacity
                     x:(CGFloat)x y:(CGFloat)y {
    SKLabelNode *label = UIInterfaceLabel(size, UIColorWithOpacity(color, opacity),
                                   SKLabelHorizontalAlignmentModeLeft, SKLabelVerticalAlignmentModeCenter);
    label.text = text;
    label.position = CGPointMake(x, y);
    [_target ?: _root addChild:label];
    return label;
}

- (void)drawArt {
    SKTexture *texture = self.artTexture;
    if (!texture) return;
    CGSize size = self.size, artSize = texture.size;
    BOOL driftEnabled = !UIMotionReduced();
    // Cover the viewport even at the furthest point of the idle drift.
    CGFloat scale = MAX((size.width + (driftEnabled ? 28 : 0)) / artSize.width,
                        (size.height + (driftEnabled ? 12 : 0)) / artSize.height);
    SKSpriteNode *art = [SKSpriteNode spriteNodeWithTexture:texture
                                                     size:CGSizeMake(artSize.width * scale, artSize.height * scale)];
    art.position = RectCenter((CGRect){CGPointZero, size});
    art.zPosition = -1;
    [_scenery addChild:art];
    _artNode = art;
    // The wordmark and the rows stand on the painting: shade its left side so
    // they read over a bright sky as well as over a dark one.
    SKSpriteNode *shade = UISkinSideScrim(CGSizeMake(size.width * 0.62, size.height), 0.82);
    shade.zPosition = -0.9;
    [_scenery addChild:shade];
    if (!driftEnabled) return;
    SKAction *drift = [SKAction sequence:@[
        UIEased([SKAction moveByX:-14 y:6 duration:11], UICurveInOut),
        UIEased([SKAction moveByX:14 y:-6 duration:11], UICurveInOut),
    ]];
    [art runAction:[SKAction repeatActionForever:drift] withKey:@"drift"];
}

- (SKNode *)drawButton:(NSString *)title detail:(NSString *)detail rect:(CGRect)rect selected:(BOOL)selected
                compact:(BOOL)compact labels:(NSMutableArray<SKLabelNode *> *)labels {
    // The highlighted row is the skin's filled button; its text sits on the accent.
    SKColor *ink = selected ? UISkinOnAccent() : UIColorWithOpacity(UIInk, 1);
    SKNode *row = [SKNode node];
    [_root addChild:row];
    _target = row;
    [row addChild:UISkinSurface(rect, selected ? UIButtonFilled : UIButtonQuiet)];
    [_hover addButton:row rect:rect accent:UIAccent];
    CGFloat x = CGRectGetMinX(rect) + 23, y = CGRectGetMidY(rect);
    SKLabelNode *label = [self label:title size:compact ? 14 : 17 color:UIInk opacity:1
                                  x:x y:y + (detail.length ? 8 : 0)];
    label.fontName = UIInterfaceBoldFont;
    label.fontColor = ink;
    [labels addObject:label];
    if (detail.length) {
        SKLabelNode *sub = [self label:detail size:12 color:UIInk opacity:1 x:x y:y - 11];
        sub.fontColor = [ink colorWithAlphaComponent:0.74];
        sub.numberOfLines = 1;
        sub.preferredMaxLayoutWidth = rect.size.width - 66;
        sub.lineBreakMode = NSLineBreakByTruncatingTail;
        [labels addObject:sub];
    }
    SKLabelNode *chevron = [self label:@"›" size:22 color:UIInk opacity:1 x:CGRectGetMaxX(rect) - 29 y:y];
    chevron.fontColor = [ink colorWithAlphaComponent:selected ? 1 : 0.5];
    chevron.name = @"chevron";
    _target = nil;
    // Scale about the left edge so the button can extend out of it.
    return UIMotionPivot(row, CGPointMake(CGRectGetMinX(rect), CGRectGetMidY(rect)));
}

- (void)drawControls {
    if (!_controlsPanel) _controlsPanel = [ControlsPanel new];
    _controlsPanel.touchNavigationEnabled = self.touchNavigationEnabled;
    _controlsPanel.input = self.input;
    [_controlsPanel layoutForSize:self.size insets:_usedInsets];
    [_root addChild:_controlsPanel];
}

- (MainMenuInsets)layoutInsets {
#if TARGET_OS_IOS
    if (self.view) return self.view.safeAreaInsets;
#endif
    return self.contentInsets;
}

- (void)rebuild {
    UITransition transition = _transition;
    _transition = UITransitionNone;
    if (transition == UITransitionPage && _presented) [self dismissContent];
    if (transition == UITransitionIntro) {
        [_stage removeAllActions];
        _stage.alpha = 1;
        _stage.xScale = _stage.yScale = 1;
    }
    [self loadLayout];
    if (_selected >= _menu.choices.count) _selected = 0;
    if (_selected < self.rowChoiceCount) _firstRow = _selected / MenuRowLimit * MenuRowLimit;
    [_root removeAllChildren];
    _shortcuts = nil;
    [_hover reset];
    memset(_rowNodes, 0, sizeof(_rowNodes));
    _header = [NSMutableArray array];
    for (NSUInteger i = 0; i < MenuRowLimit; i++) _rowLabels[i] = [NSMutableArray array];
    _stage.position = CGPointMake(self.size.width / 2, self.size.height / 2);
    _root.position = _ghost.position = _scenery.position = CGPointMake(-self.size.width / 2, -self.size.height / 2);
    memset(_rows, 0, sizeof(_rows));
    _laidOut = self.size;
    _usedInsets = [self layoutInsets];

    BOOL portrait = self.size.height > self.size.width;
    BOOL compact = self.size.height < 550 || portrait;
    CGFloat margin = compact ? 18 : MIN(92, self.size.width * 0.065);
    CGFloat bottom = _usedInsets.bottom + (compact ? 15 : 30);
    CGFloat top = self.size.height - _usedInsets.top - (compact ? 16 : 38);
    CGFloat left = _usedInsets.left + margin;
    CGFloat availableWidth = self.size.width - _usedInsets.right - margin - left;
    // The backdrop and art outlive rebuilds so the art's drift carries on
    // through selection changes; they are redrawn only for a new layout.
    if (!CGSizeEqualToSize(_sceneryLaidOut, self.size) || !_backdropNode) {
        [_scenery removeAllChildren];
        _artNode = nil;
        _sceneryLaidOut = self.size;
        SKSpriteNode *backdrop = (SKSpriteNode *)[self motionBackdropWithSize:self.size];
        backdrop.zPosition = -2;
        [_scenery addChild:backdrop];
        _backdropNode = backdrop;
        [self drawArt];
    }
    if (transition == UITransitionIntro) {
        _backdropNode.alpha = 1;
        [_artNode removeActionForKey:@"intro"];
        _artNode.alpha = 1;
        [_artNode setScale:1];
    }
    if (availableWidth < 120 || top - bottom < 220) return;

    if (_controls) {
        SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIMenuNight, 0.8) size:self.size];
        shade.anchorPoint = CGPointZero;
        shade.zPosition = -0.5;
        [_root addChild:shade];
        [self drawControls];
        if (transition == UITransitionIntro || transition == UITransitionPage) {
            UIMotionFlickerIn(shade, 0);
            [self animateControls];
        }
        return;
    }

    _shortcuts = [self buildShortcuts];
    CGRect menu = [_shortcuts frameOf:@"menu"];
    if (!CGRectIsNull(menu)) top = MIN(top, CGRectGetMaxY(menu));

    MenuMetrics metrics = compact ? CompactMenu : RegularMenu;
    CGFloat width = portrait ? availableWidth : MIN(metrics.width, availableWidth);
    BOOL oneLine = compact && !portrait && availableWidth >= 330;
    CGFloat rowHeight = MIN(metrics.rowHeight, (top - bottom) * metrics.rowHeightFraction);
    CGFloat gap = metrics.gap;
    NSUInteger count = MAX([self rowCount], (NSUInteger)1);
    // Leave room for the wordmark however many rows the layout has.
    rowHeight = MIN(rowHeight, MAX(MinimumRowHeight, (top - bottom - metrics.minimumHeader - gap * (count - 1)) / count));
    CGFloat stack = count * (rowHeight + gap) - gap;
    CGFloat titleSize = portrait ? MIN(52, availableWidth * 0.13) : (compact ? 34 : MIN(82, availableWidth * 0.10));
    CGFloat titleLines = oneLine ? 1 : 1.86;
    CGFloat headerPadding = metrics.headerPadding;
    titleSize = MIN(titleSize, MAX(18, (top - bottom - stack - headerPadding) / titleLines));
    CGFloat header = titleSize * titleLines + headerPadding;
    CGFloat blockHeight = stack + header;
    CGFloat stackBottom = portrait ? bottom + 8 : MAX(bottom, bottom + (top - bottom - blockHeight) * 0.5);
    CGFloat stackTop = stackBottom + stack;

    CGFloat titleY = stackTop + header - (compact ? 19 : 29);
    NSArray<NSString *> *words = L10nList(@"menu.wordmark");
    SKLabelNode *wordmark = [self label:oneLine ? [words componentsJoinedByString:@" "] : words.firstObject
                                   size:titleSize color:UIMenuTitle opacity:1 x:left y:titleY];
    wordmark.fontName = UIInterfaceBoldFont;
    wordmark.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    wordmark.name = @"wordmark";
    [_header addObject:wordmark];
    if (!oneLine && words.count > 1) {
        SKLabelNode *secondLine = [self label:[[words subarrayWithRange:NSMakeRange(1, words.count - 1)] componentsJoinedByString:@" "] size:titleSize color:UIMenuTitle opacity:1
                                          x:left y:titleY - titleSize * 0.85];
        secondLine.fontName = wordmark.fontName;
        secondLine.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
        secondLine.name = @"wordmark";
        [_header addObject:secondLine];
    }

    for (NSUInteger i = 0; i < [self rowCount]; i++) {
        CGFloat y = stackTop - (i + 1) * rowHeight - i * gap;
        _rows[i] = CGRectMake(left, y, width, rowHeight);
        NSUInteger choice = _firstRow + i;
        MenuChoice *item = _menu.choices[choice];
        _rowNodes[i] = [self drawButton:item.title detail:item.detail rect:_rows[i]
                               selected:choice == _selected compact:compact labels:_rowLabels[i]];
    }
    if (_shortcuts) [_root addChild:_shortcuts];
    [_shortcuts registerHover:_hover];
    [self startIdle];
    if (transition == UITransitionIntro || transition == UITransitionPage)
        [self animateMenuIntro:transition == UITransitionIntro && _boot];
    else if (transition == UITransitionSelect) [self animateSelection];
}

#pragma mark - Motion

// The menu powers up: the art resolves out of the dark behind a rising scan,
// the wordmark strikes, then each button extends out of its left edge and
// decodes its label.
- (void)animateMenuIntro:(BOOL)boot {
    _boot = NO;
    NSTimeInterval t = 0;
    if (boot) {
        if (_artNode && UIMotionCurrentStyle() != UIMotionStyleNone) {
            // The fade style keeps the art's fade and drops its settle.
            BOOL settle = !UIMotionReduced();
            _artNode.alpha = 0;
            if (settle) [_artNode setScale:1.08];
            [_artNode runAction:[SKAction group:@[
                UIEased([SKAction fadeInWithDuration:0.9], UICurveOut),
                UIEased([SKAction scaleTo:1 duration:settle ? 1.3 : 0], UICurveOut),
            ]] withKey:@"intro"];
        }
        UIMotionSweep(_root, CGRectMake(0, 0, self.size.width, self.size.height),
                      UIColorWithOpacity(UIInk, 0.55), NO, 0.05, 0.85);
        t = 0.15;
    }
    for (SKLabelNode *label in _header) {
        if ([label.name isEqualToString:@"wordmark"]) {
            UIMotionGlitchIn(label, t + 0.1, 0.5, UIColorWithOpacity(UIRed, 1));
            t += 0.08;
        } else UIMotionDecode(label, t, 0.45);
    }
    t += 0.3;
    for (NSUInteger i = 0; i < MenuRowLimit; i++) {
        SKNode *row = _rowNodes[i];
        if (!row) continue;
        NSTimeInterval at = t + i * 0.06;
        if (!UIMotionReduced()) {
            row.xScale = 0.001;
            [row runAction:UIAfter(at, UIEased([SKAction scaleXTo:1 duration:0.34], UICurveOutExpo))];
        }
        UIMotionFlickerIn(row, at);
        for (SKLabelNode *label in _rowLabels[i]) UIMotionDecode(label, at + 0.1, 0.35);
    }
}

// The newly highlighted button kicks forward and a glint runs across it.
- (void)animateSelection {
    NSUInteger index = self.selectedRow;
    if (index == NSNotFound || UIMotionReduced()) return;
    SKNode *row = _rowNodes[index];
    if (!row) return;
    CGPoint home = row.position;
    row.position = PointAdd(home, CGPointMake(9, 0));
    [row runAction:UIEased([SKAction moveTo:home duration:0.26], UICurveOutBack)];
    CGRect rect = _rows[index];
    SKSpriteNode *glint = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIAmber, 1)
                                                       size:CGSizeMake(18, rect.size.height * 0.92)];
    glint.blendMode = SKBlendModeAdd;
    glint.alpha = 0.45;
    glint.position = CGPointMake(12, 0);
    [row addChild:glint];
    [glint runAction:[SKAction sequence:@[
        [SKAction group:@[
            UIEased([SKAction moveToX:rect.size.width - 30 duration:0.3], UICurveInOut),
            [SKAction sequence:@[[SKAction waitForDuration:0.18], [SKAction fadeOutWithDuration:0.12]]],
        ]],
        [SKAction removeFromParent],
    ]]];
    SKLabelNode *title = _rowLabels[index].firstObject;
    if (title) UIMotionGlitchBurst(title, 0.18, 0.5, UIColorWithOpacity(UIRed, 1));
}

- (void)animateControls {
    UIMotionFlickerIn(_controlsPanel, 0);
}

// Life while the menu sits: the art drifts, the selected chevron beckons,
// and the wordmark takes an occasional hit of interference.
- (void)startIdle {
    if (UIMotionReduced() || _controls) return;
    NSUInteger index = self.selectedRow;
    SKNode *chevron = index == NSNotFound ? nil : [_rowNodes[index] childNodeWithName:@"//chevron"];
    [chevron runAction:[SKAction repeatActionForever:[SKAction sequence:@[
        UIEased([SKAction moveByX:5 y:0 duration:0.45], UICurveInOut),
        UIEased([SKAction moveByX:-5 y:0 duration:0.45], UICurveInOut),
    ]]]];
    for (SKLabelNode *label in _header) {
        if (![label.name isEqualToString:@"wordmark"]) continue;
        __weak SKLabelNode *weak = label;
        [label runAction:[SKAction repeatActionForever:[SKAction sequence:@[
            [SKAction waitForDuration:8 withRange:6],
            [SKAction runBlock:^{ if (weak) UIMotionGlitchBurst(weak, 0.22, 0.6, UIColorWithOpacity(UIRed, 1)); }],
        ]]]];
    }
}

// Move everything but the backdrop and art to the ghost layer and let it go.
- (void)dismissContent {
    for (SKNode *node in [_root.children copy]) {
        [node removeFromParent];
        [_ghost addChild:node];
        UIMotionDismiss(node, CGVectorMake(-22, 0), 0.2);
    }
}

- (NSTimeInterval)collapseRows {
    NSTimeInterval longest = 0;
    NSUInteger n = 0;
    for (NSUInteger i = MenuRowLimit; i-- > 0;) {
        SKNode *row = _rowNodes[i];
        if (!row) continue;
        NSTimeInterval at = n++ * 0.035;
        [row removeAllActions];
        [row runAction:UIAfter(at, [SKAction group:@[
            UIEased([SKAction scaleXTo:0.001 duration:0.2], UICurveIn),
            [SKAction sequence:@[[SKAction waitForDuration:0.08], [SKAction fadeOutWithDuration:0.12]]],
        ]])];
        longest = at + 0.2;
    }
    for (SKLabelNode *label in _header) {
        if ([label.name isEqualToString:@"wordmark"]) {
            [label removeAllActions];
            UIMotionGlitchBurst(label, 0.25, 1, UIColorWithOpacity(UIRed, 1));
        }
        [label runAction:UIAfter(0.08, [SKAction fadeOutWithDuration:0.16])];
    }
    [_controlsPanel runAction:[SKAction fadeOutWithDuration:0.15]];
    [_shortcuts runAction:[SKAction fadeOutWithDuration:0.15]];
    return MAX(longest, 0.24);
}

- (void)motionEnter {
    _hasPendingPoint = NO;
    _boot = YES;
    _transition = UITransitionIntro;
    [self rebuild];
    _presented = YES;
}

// The night behind the art; the art resolves out of it as the menu enters.
- (SKNode *)motionBackdropWithSize:(CGSize)size {
    SKSpriteNode *backdrop = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIMenuNight, 1) size:size];
    backdrop.anchorPoint = CGPointZero;
    return backdrop;
}

- (NSTimeInterval)motionExit {
    _presented = NO;
    NSTimeInterval rows = [self collapseRows];
    if (UIMotionReduced()) {
        [_stage runAction:[SKAction fadeOutWithDuration:0.15]];
        return 0.15;
    }
    [_artNode runAction:[SKAction group:@[
        UIEased([SKAction scaleTo:1.05 duration:0.4], UICurveIn), [SKAction fadeOutWithDuration:0.4],
    ]] withKey:@"intro"];
    [_stage runAction:UIAfter(rows, [SKAction fadeOutWithDuration:0.16])];
    return rows + 0.16;
}

- (NSTimeInterval)motionPowerDown {
    _presented = NO;
    NSTimeInterval rows = [self collapseRows];
    __weak SKNode *stage = _stage;
    CGSize size = self.size;
    const NSTimeInterval power = 0.42;
    [self runAction:[SKAction sequence:@[
        [SKAction waitForDuration:rows * 0.7],
        [SKAction runBlock:^{ if (stage) UIMotionPowerDown(stage, size); }],
    ]]];
    return rows * 0.7 + power;
}



- (void)pointerHover:(CGPoint)point {
    if (_controls) [_controlsPanel pointerHover:point];
    else [_hover queuePointAtFraction:point];
}

- (void)pointerClick:(CGPoint)point {
    if (_controls) { [_controlsPanel pointerClick:point]; return; }
    _pendingPoint = point;
    _hasPendingPoint = YES;
}

- (void)pointerDown:(CGPoint)at {
    if (_controls) [_controlsPanel pointerDown:at];
    else [_shortcuts beginAt:CGPointMake(at.x * self.size.width, at.y * self.size.height)];
}
- (void)pointerDrag:(CGPoint)at { [_controlsPanel pointerDrag:at]; }
- (void)pointerUp:(CGPoint)at {
    [_controlsPanel pointerUp:at];
    [_shortcuts endPress];
}
- (void)pointerCancel {
    [_controlsPanel pointerCancel];
    [_shortcuts endPress];
}

- (void)pointerScroll:(CGFloat)delta at:(CGPoint)at {
    if (_controls) [_controlsPanel pointerScroll:delta at:at];
}

- (void)refreshLayout {
    MainMenuInsets insets = [self layoutInsets];
    if (!CGSizeEqualToSize(_laidOut, self.size) || insets.top != _usedInsets.top || insets.bottom != _usedInsets.bottom ||
        insets.left != _usedInsets.left || insets.right != _usedInsets.right) [self rebuild];
}

- (void)reselect {
    _transition = UITransitionSelect;
    [self rebuild];
}

- (MainMenuCommand)handle:(InputAction)actions {
    [self refreshLayout];
    [_hover updateInScene:self];
    CGPoint click = CGPointMake(-1, -1);
    if (_hasPendingPoint) click = CGPointMake(_pendingPoint.x * self.size.width, _pendingPoint.y * self.size.height);
    _hasPendingPoint = NO;
    if (_controls) {
        if ([_controlsPanel handle:actions]) {
            [[GameAudio shared] play:@"ui-back"];
            _controls = NO;
            _controlsPanel = nil;
            _transition = UITransitionPage;
            [self rebuild];
        }
        return MainMenuCommandNone;
    }

    if (actions & (InputActionUp | InputActionDown)) [[GameAudio shared] play:@"ui-hover"];
    NSInteger step = (actions & (InputActionDown | InputActionNextControl) ? 1 : 0)
                   - (actions & (InputActionUp | InputActionPreviousControl) ? 1 : 0);
    if (step && _menu.choices.count) { _selected = [_menu indexByMoving:step from:_selected]; [self reselect]; }
    BOOL shortcut = [_shortcuts activateAt:click];
    if (shortcut && _selected < self.rowChoiceCount) {
        [[GameAudio shared] play:@"ui-hover"];
        [self reselect];
        return MainMenuCommandNone;
    }
    if (shortcut) actions |= InputActionConfirm;
    NSUInteger count = self.rowCount;
    for (NSUInteger i = 0; !shortcut && i < count; i++) {
        if (CGRectContainsPoint(_rows[i], click)) {
            NSUInteger choice = _firstRow + i;
            if (_selected != choice) { _selected = choice; [self reselect]; }
            actions |= InputActionConfirm;
            break;
        }
    }
    NSString *item = _freeFlightMenu && (actions & InputActionBack) ? @"back"
        : (actions & InputActionConfirm) ? [_menu choiceToActivateAt:_selected].identifier : nil;
    if (!item) return MainMenuCommandNone;
    [[GameAudio shared] play:@"ui-confirm"];
    if (_freeFlightMenu) {
        if (![item isEqualToString:@"back"]) return MainMenuCommandLaunchFreeFlight;
        [self showFacts:_facts];
        return MainMenuCommandNone;
    }
    if ([item isEqualToString:@"free-flight"]) return MainMenuCommandFreeFlight;
    if ([item isEqualToString:@"campaign"]) return MainMenuCommandCampaign;
    if ([item isEqualToString:@"hangar"]) return MainMenuCommandHangar;
    if ([item isEqualToString:@"missions"]) return MainMenuCommandMissions;
    if ([item isEqualToString:@"lan"]) return MainMenuCommandMultiplayer;
    if ([item isEqualToString:@"gamecenter"]) return MainMenuCommandGameCenter;
    if ([item isEqualToString:@"leaderboards"]) return MainMenuCommandLeaderboards;
    if ([item isEqualToString:@"quit"]) return MainMenuCommandQuit;
    if ([item isEqualToString:@"options"]) {
        _controls = YES;
        _controlsPanel = [ControlsPanel new];
        _controlsPanel.showsSoundSetting = YES;
        _transition = UITransitionPage;
        [self rebuild];
    }
    return MainMenuCommandNone;
}

#if TARGET_OS_IOS || TARGET_OS_TV
- (void)update:(NSTimeInterval)time {
    [self refreshLayout];
}
#endif

@end
