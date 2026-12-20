#import "ui/CampaignScreens.h"
#import "Audio.h"

static PauseCommand CommandFor(NSString *itemId) {
    static NSDictionary<NSString *, NSNumber *> *commands;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        commands = @{ @"resume": @(PauseCommandResume), @"sound": @(PauseCommandSound),
                      @"restart": @(PauseCommandRestart), @"missions": @(PauseCommandMissions) };
    });
    return (PauseCommand)commands[itemId].integerValue;
}

@interface PauseMenu () <UIScreenDelegate>
@end

@implementation PauseMenu {
    BOOL _remote, _freeFlight;
    NSUInteger _selected;
    MenuModel *_menu;
    NSUInteger _chosen;
    BOOL _hasClick;
    CGPoint _click;
    CGSize _layoutSize;
    ScreenInsets _usedInsets;
    InputGuide *_guideSnapshot;
}

- (instancetype)initWithSize:(CGSize)size {
    if ((self = [super initWithSize:size])) {
        self.scaleMode = SKSceneScaleModeResizeFill;
        self.backgroundColor = SKColor.clearColor;
    }
    return self;
}

- (void)showRemote:(BOOL)remote freeFlight:(BOOL)freeFlight {
    _remote = remote; _selected = 0;
    _freeFlight = freeFlight;
    _controlsPanel = nil;
    _hasClick = NO;
    [self rebuild];
}

- (void)rebuild {
    [self removeAllChildren];
    _layoutSize = self.size;
    _usedInsets = self.contentInsets;
    _guideSnapshot = self.input.controlGuide;
    ScreenInsets safe = self.contentInsets;
#if TARGET_OS_IOS
    if (self.view) safe = self.view.safeAreaInsets;
#endif
    if (_controlsPanel) {
        SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIMenuNight, 0.97) size:self.size];
        shade.position = RectCenter(RectWithSize(self.size));
        [self addChild:shade];
        [_controlsPanel layoutForSize:self.size insets:safe];
        [self addChild:_controlsPanel];
        return;
    }
    SKSpriteNode *shade = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIBlack, 0.5) size:self.size];
    shade.anchorPoint = CGPointZero;
    [self addChild:shade];
    _menu = PauseMenuModel(_remote, _freeFlight, [[GameAudio shared] mixTitle]);
    _selected = MIN(_selected, _menu.choices.count ? _menu.choices.count - 1 : 0);
    // The control guide has the second column when it fits there; otherwise the menu has the screen.
    UIControlGuide *guide = nil;
    for (NSNumber *wanted in _guideSnapshot ? @[@YES, @NO] : @[@NO]) {
        _screen = [UIScreenView screenNamed:@"pause" size:self.size insets:safe values:@{
            @"title": _menu.title ?: @"", @"hint": _menu.hint ?: @"", @"choices": _menu.choices,
            @"selected": @(_selected), @"guide": wanted,
        } delegate:self];
        guide = wanted.boolValue ? [self guideIn:[_screen frameOf:@"guide"]] : nil;
        if (guide) break;
    }
    if (_screen) [self addChild:_screen];
    if (guide) [self addChild:guide];
}

- (UIControlGuide *)guideIn:(CGRect)frame {
    if (CGRectIsNull(frame) || CGRectGetWidth(frame) < 300) return nil;
    for (NSNumber *compact in @[@NO, @YES]) {
        UIControlGuide *guide = [[UIControlGuide alloc] initWithGuide:_guideSnapshot width:CGRectGetWidth(frame)
                                                              compact:compact.boolValue];
        if (guide.height > CGRectGetHeight(frame)) continue;
        guide.position = CGPointMake(CGRectGetMinX(frame), CGRectGetMidY(frame) + guide.height / 2);
        return guide;
    }
    return nil;
}

- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {}
- (void)screen:(UIScreenView *)screen chooseItem:(NSUInteger)index of:(NSString *)identifier { _chosen = index; }

- (void)pointerClick:(CGPoint)at {
    if (_controlsPanel) { [_controlsPanel pointerClick:at]; return; }
    _click = PointMultiply(at, self.size);
    _hasClick = YES;
}

- (void)pointerDown:(CGPoint)at { [_controlsPanel pointerDown:at]; }
- (void)pointerDrag:(CGPoint)at { [_controlsPanel pointerDrag:at]; }
- (void)pointerUp:(CGPoint)at { [_controlsPanel pointerUp:at]; }
- (void)pointerCancel { [_controlsPanel pointerCancel]; }

- (void)pointerScroll:(CGFloat)delta at:(CGPoint)at {
    [_controlsPanel pointerScroll:delta at:at];
}

- (void)pointerHover:(CGPoint)at { [_controlsPanel pointerHover:at]; }

- (PauseCommand)handle:(InputAction)actions {
    if (!CGSizeEqualToSize(_layoutSize, self.size) || memcmp(&_usedInsets, &_contentInsets, sizeof _usedInsets) ||
        _guideSnapshot != self.input.controlGuide) [self rebuild];
    if (_controlsPanel) {
        if ([_controlsPanel handle:actions]) {
            _controlsPanel = nil;
            [[GameAudio shared] play:@"ui-back"];
            [self rebuild];
        }
        return PauseCommandNone;
    }
    if (actions & InputActionBack) return PauseCommandResume;
    NSInteger step = (actions & (InputActionDown | InputActionNextControl) ? 1 : 0)
                   - (actions & (InputActionUp | InputActionPreviousControl) ? 1 : 0);
    if (step && _menu.choices.count) { _selected = [_menu indexByMoving:step from:_selected]; [self rebuild]; }
    if (_hasClick) {
        _hasClick = NO;
        _chosen = NSNotFound;
        [_screen activateAt:_click];
        if (_chosen != NSNotFound) {
            _selected = _chosen;
            actions |= InputActionConfirm;
        }
    }
    MenuChoice *choice = actions & InputActionConfirm ? [_menu choiceToActivateAt:_selected] : nil;
    if (!choice) return PauseCommandNone;
    if ([choice.identifier isEqualToString:@"controls"]) {
        _controlsPanel = [ControlsPanel new];
        _controlsPanel.input = self.input;
        [[GameAudio shared] play:@"ui-confirm"];
        [self rebuild];
        return PauseCommandNone;
    }
    PauseCommand command = CommandFor(choice.identifier);
    if (command == PauseCommandSound) { [[GameAudio shared] cycleMix]; [self rebuild]; }
    [[GameAudio shared] play:@"ui-confirm"];
    return command;
}

@end
