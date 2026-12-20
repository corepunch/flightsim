#import "ui/CampaignScreens.h"
#import "Story.h"
#import "Audio.h"
#import "Shared.h"
#import "Common.h"

@interface ServerBrowser () <UIMotionScene, UIScreenDelegate>
@end

@implementation ServerBrowser {
    SKNode *_stage, *_root;
    UITransition _transition;
    // From the entrance until the first frame's input: the server list and
    // status arrive in that frame, and rebuilding for them keeps the entrance.
    BOOL _entering;
    UIHover *_hover;
    NSArray<LANServer *> *_servers;
    NSUInteger _index;
    NSString *_status;
    NSString *_signature;
    CGSize _laidOut;
    ScreenInsets _usedInsets;
    UIListView *_list;
    CGPoint _pendingPoint;
    BOOL _hasPendingPoint;
    BOOL _createSelected, _createRequested;
    UIScreenView *_screen;
    InputAction _barInput;
    NSUInteger _chosenRow;
}

- (BOOL)keepsDisplayAwake { return YES; }

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        self.scaleMode = SKSceneScaleModeResizeFill;
        self.backgroundColor = [SKColor clearColor];
        self.speed = 1 / UIMotionTimeScale();
        _hover = [UIHover new];
        _stage = [SKNode node];
        _root = [SKNode node];
        [_stage addChild:_root];
        [self addChild:_stage];
        _servers = @[];
        _createSelected = YES;
    }
    return self;
}

- (LANServer *)selected { return !_createSelected && _index < _servers.count ? _servers[_index] : nil; }

- (NSString *)status { return _status; }

- (void)setStatus:(NSString *)status {
    if ([_status ?: @"" isEqualToString:status ?: @""]) return;
    _status = [status copy];
    _signature = nil;
    [self rebuild];
}

- (void)pointerDown:(CGPoint)point { [_screen beginAt:PointMultiply(point, self.size)]; }
- (void)pointerUp:(CGPoint)point { [_screen endPress]; }
- (void)pointerCancel { [_screen endPress]; }
- (void)pointerHover:(CGPoint)point { [_hover queuePointAtFraction:point]; }

- (void)pointerClick:(CGPoint)point {
    _pendingPoint = point;
    _hasPendingPoint = YES;
}

- (void)showServers:(NSArray<LANServer *> *)servers {
    NSMutableString *sig = [NSMutableString string];
    for (LANServer *s in servers) [sig appendFormat:@"%@|%@|%d|%@;", s.address, s.name, s.players, s.levelName ?: @"-"];
    for (LANServer *s in servers) if (s.pilots) [sig appendString:LANMatchSettingsEncode(s.settings)];
    if ([sig isEqualToString:_signature ?: @""] && CGSizeEqualToSize(_laidOut, self.size) && _signature) return;
    _signature = sig;
    LANServer *was = self.selected;
    _servers = servers;
    _index = 0;
    for (NSUInteger i = 0; i < servers.count; i++) if ([servers[i].address isEqual:was.address]) _index = i;
    [self rebuild];
}

- (void)rebuild {
    BOOL intro = _transition == UITransitionIntro || _entering;
    _transition = UITransitionNone;
    [_root removeAllChildren];
    [_hover reset];
    _laidOut = self.size;
    _usedInsets = self.contentInsets;
    CGSize s = self.size;
    _stage.position = CGPointMake(s.width / 2, s.height / 2);
    _root.position = CGPointMake(-s.width / 2, -s.height / 2);
    [_root addChild:[self motionBackdropWithSize:s]];

    ScreenInsets safe = self.contentInsets;
#if TARGET_OS_IOS
    if (self.view) safe = self.view.safeAreaInsets;
#endif
    NSMutableArray<ListEntry *> *entries = [NSMutableArray arrayWithCapacity:_servers.count];
    for (LANServer *server in _servers) {
        const LevelDef *level = LevelNamed(server.levelName);
        [entries addObject:ServerEntry(server.name, server.players, server.maxPlayers, level ? level->title : nil,
                                       server.pilots ? LANMatchSummary(server.settings) : nil)];
    }
    BrowserSelection selection = { .create = _createSelected, .index = _index };
    _screen = [UIScreenView screenNamed:@"browser" size:s insets:safe values:@{
        @"games": ServerListModel(entries, selection, _status),
        @"creating": @(_createSelected), @"canJoin": @(self.selected != nil),
    } delegate:self];
    if (_screen) [_root addChild:_screen];
    [_screen registerHover:_hover];
    _list = (UIListView *)[_screen viewOf:@"games"];
    NSArray<SKLabelNode *> *rows = _list.titleLabels;

    if (!intro) return;
    for (NSUInteger i = 0; i < rows.count; i++) {
        UIMotionSlideIn(rows[i], CGVectorMake(-24, 0), 0.25 + i * 0.04, 0.28);
        UIMotionDecode(rows[i], 0.25 + i * 0.04, 0.35);
    }
    [_screen revealAfter:0.05];
}

- (void)motionEnter {
    _hasPendingPoint = NO;
    [_stage removeAllActions];
    _stage.alpha = 1;
    [_stage setScale:1];
    _transition = UITransitionIntro;
    _entering = YES;
    [self rebuild];
}

// The shade over whatever is behind the front end.
- (SKNode *)motionBackdropWithSize:(CGSize)size {
    SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:[SKColor colorWithWhite:0 alpha:0.72] size:size];
    shade.anchorPoint = CGPointZero;
    return shade;
}

- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    if ([action isEqualToString:@"create"]) _createRequested = YES;
    else _barInput |= [action isEqualToString:@"back"] ? InputActionBack : InputActionConfirm;
}

- (void)screen:(UIScreenView *)screen chooseItem:(NSUInteger)index of:(NSString *)identifier { _chosenRow = index; }

- (NSTimeInterval)motionExit {
    if (UIMotionReduced()) {
        [_stage runAction:[SKAction fadeOutWithDuration:0.15]];
        return 0.15;
    }
    [_stage runAction:[SKAction group:@[
        UIEased([SKAction scaleTo:1.025 duration:0.24], UICurveIn),
        [SKAction sequence:@[
            [SKAction fadeAlphaTo:0.45 duration:0.04], [SKAction fadeAlphaTo:0.85 duration:0.03],
            [SKAction fadeOutWithDuration:0.17],
        ]],
    ]]];
    return 0.24;
}

- (void)update:(NSTimeInterval)currentTime {
    if (!CGSizeEqualToSize(_laidOut, self.size) || memcmp(&_usedInsets, &_contentInsets, sizeof _usedInsets)) [self rebuild];
}

- (CGRect)serverRows { return _list.rowsRect; }
- (void)pointerScroll:(CGFloat)delta at:(CGPoint)point {
    CGPoint at = CGPointMake(point.x * self.size.width, point.y * self.size.height);
    if (!CGRectContainsPoint(_list.rowsRect, at) || !_servers.count) return;
    NSInteger next = (NSInteger)_index + (delta > 0 ? 1 : -1);
    _index = (NSUInteger)MAX(0, MIN((NSInteger)_servers.count - 1, next));
    _createSelected = NO;
    [self rebuild];
}

- (BrowserCommand)handle:(InputAction)actions {
    _entering = NO;
    [_hover updateInScene:self];
    CGPoint click = CGPointMake(-1, -1);
    if (_hasPendingPoint) click = CGPointMake(_pendingPoint.x * self.size.width, _pendingPoint.y * self.size.height);
    _hasPendingPoint = NO;
    _barInput = 0; _createRequested = NO; _chosenRow = NSNotFound;
    if ([_screen activateAt:click]) actions |= _barInput;
    if (_createRequested) return BrowserCommandCreate;
    if (_chosenRow != NSNotFound) { _index = _chosenRow; _createSelected = NO; [[GameAudio shared] play:@"ui-hover"]; [self rebuild]; }
    if (actions & InputActionBack) { [[GameAudio shared] play:@"ui-back"]; return BrowserCommandBack; }
    if (actions & (InputActionUp | InputActionDown)) [[GameAudio shared] play:@"ui-hover"];
    if (actions & InputActionConfirm) {
        [[GameAudio shared] play:@"ui-confirm"];
        return _createSelected || !_servers.count ? BrowserCommandCreate : BrowserCommandJoin;
    }
    NSInteger step = (actions & (InputActionDown | InputActionNextControl) ? 1 : 0)
                   - (actions & (InputActionUp | InputActionPreviousControl) ? 1 : 0);
    if (step && _servers.count) {
        BrowserSelection moved = BrowserSelectionMove((BrowserSelection){ _createSelected, _index }, _servers.count, step);
        _createSelected = moved.create;
        if (!moved.create) _index = moved.index;
        [self rebuild];
    }
    return BrowserCommandNone;
}

@end
