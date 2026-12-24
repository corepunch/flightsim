#import "UI.h"
#import "Audio.h"

@interface ControlsPanel () <UIScreenDelegate>
@end

@implementation ControlsPanel {
    ScreenInsets _insets;
    CGSize _sceneSize;
    SKNode *_body;
    CGFloat _contentHeight;
    NSInteger _selected;
    BOOL _hasClick, _backRequested, _showBindings, _bindingsRequested;
#if TARGET_OS_TV
    BOOL _showPrivacy, _privacyRequested;
#endif
    UIScreenView *_screen;
    UIHover *_hover;
    CGPoint _click;
    InputGuide *_guideSnapshot;
}

- (instancetype)init {
    if ((self = [super init])) _touchNavigationEnabled = TARGET_OS_IOS;
    return self;
}

- (SKLabelNode *)label:(NSString *)text at:(CGPoint)point size:(CGFloat)size color:(UIRGB)color parent:(SKNode *)parent {
    SKLabelNode *label = [SKLabelNode labelNodeWithFontNamed:UIInterfaceFont];
    label.text = text;
    label.fontSize = size;
    label.fontColor = UIColorWithOpacity(color, 1);
    label.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
    label.verticalAlignmentMode = SKLabelVerticalAlignmentModeTop;
    label.position = point;
    [parent addChild:label];
    return label;
}

- (CGFloat)paragraph:(NSString *)text y:(CGFloat)y width:(CGFloat)width {
    SKLabelNode *label = [self label:text at:CGPointMake(0, y) size:13 color:UIInk parent:_body];
    label.numberOfLines = 0;
    label.preferredMaxLayoutWidth = width;
    label.lineBreakMode = NSLineBreakByWordWrapping;
    return CGRectGetHeight(label.frame) + 14;
}

- (NSArray<UISettingItem *> *)settings {
    FlightControls *controls = FlightControls.shared;
    NSString *(^percent)(float) = ^NSString *(float value) { return [NSString stringWithFormat:@"%.0f%%", value * 100]; };
    NSMutableArray<UISettingItem *> *items = [NSMutableArray array];
    if (self.showsSoundSetting) {
        GameAudio *audio = GameAudio.shared;
        [items addObject:[UISettingItem action:audio.mixTitle value:L10n(@"controls.change") action:^{ [audio cycleMix]; }]];
    }
#if TARGET_OS_TV
    Input *input = self.input;
    if (input) {
        NSString *layout = L10n(input.prefersDirectionalPad ? @"controls.controller_dpad" : @"controls.controller_automatic");
        [items addObject:[UISettingItem choice:L10n(@"controls.controller_layout") value:layout detail:nil
                                         action:^{ input.prefersDirectionalPad = !input.prefersDirectionalPad; }]];
    }
#endif
    [items addObjectsFromArray:@[
        [UISettingItem choice:L10n(@"controls.mode") value:L10n(controls.expert ? @"controls.expert" : @"controls.casual")
                       detail:L10n(controls.expert ? @"controls.expert_detail" : @"controls.casual_detail")
                       action:^{ controls.expert = !controls.expert; }],
        [UISettingItem choice:L10n(@"controls.invert") value:L10n(controls.invertPitch ? @"controls.on" : @"controls.off")
                       detail:nil action:^{ controls.invertPitch = !controls.invertPitch; }],
        [UISettingItem slider:L10n(@"controls.horizontal") value:controls.horizontalSensitivity minimum:0.25 maximum:2 step:0.25
                         text:percent change:^(float value) { controls.horizontalSensitivity = value; }],
        [UISettingItem slider:L10n(@"controls.vertical") value:controls.verticalSensitivity minimum:0.25 maximum:2 step:0.25
                         text:percent change:^(float value) { controls.verticalSensitivity = value; }],
        [UISettingItem choice:L10n(@"controls.camera") value:L10n(controls.dynamicCamera ? @"controls.on" : @"controls.off")
                       detail:nil action:^{ controls.dynamicCamera = !controls.dynamicCamera; }],
        [UISettingItem action:L10n(@"controls.reset") value:L10n(@"controls.restore") action:^{ [controls reset]; }],
    ]];
#if TARGET_OS_TV
    __weak ControlsPanel *weak = self;
    NSString *open = L10nIsRightToLeft() ? @"‹" : @"›";
    [items addObject:[UISettingItem action:L10n(@"app.privacy_title") value:open action:^{ [weak requestPrivacy]; }]];
#endif
    return items;
}

- (void)layoutForSize:(CGSize)size insets:(ScreenInsets)insets {
    if (_form) _selected = _form.selectedIndex;
    _insets = insets;
    _sceneSize = size;
    [self rebuild];
}

- (void)rebuild {
    [self removeAllChildren];
    if (!_hover) _hover = [UIHover new];
    [_hover reset];
#if TARGET_OS_TV
    if (_showPrivacy) {
        _guideSnapshot = self.input.controlGuide;
        _screen = [UIScreenView screenNamed:@"privacy" size:_sceneSize insets:_insets
                                     values:@{@"policy": AppPrivacyReport()} delegate:self];
        if (_screen) [self addChild:_screen];
        [_screen registerHover:_hover];
        _scrollRect = CGRectZero;
        _form = nil;
        return;
    }
#endif
    _screen = [UIScreenView screenNamed:@"controls" size:_sceneSize insets:_insets values:@{
        @"title": L10n(_showBindings ? @"controls.bindings" : self.showsSoundSetting ? @"menu.options" : @"controls.title"),
        @"settings": @(!_showBindings),
    } delegate:self];
    if (_screen) [self addChild:_screen];
    [_screen registerHover:_hover];
    _scrollRect = [_screen frameOf:@"content"];
    CGFloat width = CGRectGetWidth(_scrollRect);
    BOOL narrow = width < 540;
    BOOL compact = _screen.compact;
    SKCropNode *crop = [SKCropNode node];
    crop.maskNode = [SKShapeNode shapeNodeWithRect:_scrollRect];
    ((SKShapeNode *)crop.maskNode).fillColor = SKColor.whiteColor;
    ((SKShapeNode *)crop.maskNode).strokeColor = SKColor.whiteColor;
    [self addChild:crop];
    _body = [SKNode node];
    [crop addChild:_body];
    _scrollContent = _body;
    _form=nil; _settingRects=@[];
    CGFloat y=0;
    _guideSnapshot = self.input.controlGuide;
    if (!_showBindings) {
        _form = [[UISettingsForm alloc] initWithItems:[self settings] width:width compact:compact];
        _form.selectedIndex = _selected;
        [_body addChild:_form];
        _settingRects = _form.rowRects;
        y=-_form.height;
    } else {
    InputGuide *guide = _guideSnapshot ?: InputGuideMake(self.touchNavigationEnabled ? InputSchemeTouch : InputSchemeKeyboard, nil, (InputPadSymbols){0});
    UIControlGuide *bindings = [[UIControlGuide alloc] initWithGuide:guide width:width compact:NO];
    [_body addChild:bindings];
    y -= bindings.height + 24;
    NSArray *actions = L10nList(@"controls.desktop.actions");
    NSArray *keys = L10nList(@"controls.desktop.keys");
    BOOL desktop = guide.scheme == InputSchemeKeyboard || guide.scheme == InputSchemeJoystick;
    for (NSUInteger i = 7; desktop && i < MIN(actions.count, keys.count); i++) {
        [self label:actions[i] at:CGPointMake(0, y) size:13 color:UIMenuTitle parent:_body];
        if (narrow) {
            y -= 21;
            y -= [self paragraph:keys[i] y:y width:width];
        } else {
            SKLabelNode *binding = [self label:keys[i] at:CGPointMake(width - 4, y) size:13 color:UIInk parent:_body];
            binding.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeRight;
            y -= 30;
        }
    }
    y -= 10;
    if (guide.scheme == InputSchemeTouch || desktop)
        y -= [self paragraph:L10n(desktop ? @"controls.trackball_tip" : @"controls.touch_tip") y:y width:width - 12];
    }
    _contentHeight = -y;
    [self setOffset:_scrollOffset];
}

- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    if ([action isEqualToString:@"back"]) _backRequested = YES;
    else _bindingsRequested = YES;
}

- (void)setOffset:(CGFloat)value {
    _scrollOffset = MIN(MAX(0, value), MAX(0, _contentHeight - CGRectGetHeight(_scrollRect)));
    _body.position = UIScrollContentPosition(_scrollRect,CGSizeMake(CGRectGetWidth(_scrollRect),_contentHeight),_scrollOffset);
}

- (void)revealSelection {
    if (_contentHeight<=CGRectGetHeight(_scrollRect)) return;
    CGRect row = UnboxRect(_settingRects[_selected]);
    CGFloat bottom = CGRectGetMinY(row) + _scrollOffset, top = CGRectGetMaxY(row) + _scrollOffset;
    CGFloat height = CGRectGetHeight(_scrollRect);
    if (bottom < -height) [self setOffset:-height - CGRectGetMinY(row)];
    if (top > 0) [self setOffset:-CGRectGetMaxY(row)];
}

- (void)refreshSettings {
    _selected = _form.selectedIndex;
    [[GameAudio shared] play:@"ui-confirm"];
    [self rebuild];
    [self revealSelection];
}

- (void)showBindings { _showBindings=YES; _scrollOffset=0; [self rebuild]; }

#if TARGET_OS_TV
- (void)requestPrivacy { _privacyRequested = YES; }

- (void)showPrivacy {
    _privacyRequested = NO;
    _showPrivacy = YES;
    _scrollOffset = 0;
    [self rebuild];
}
#endif

- (BOOL)handle:(InputAction)actions {
    if (_guideSnapshot != self.input.controlGuide) [self rebuild];
#if TARGET_OS_TV
    if (_showPrivacy) {
        if (actions & InputActionBack) { _showPrivacy = NO; [self rebuild]; }
        else if (actions & (InputActionUp | InputActionDown)) {
            CGFloat delta = actions & InputActionUp ? -54 : 54;
            [_screen scrollBy:delta at:RectCenter(_screen.body)];
        }
        return NO;
    }
#endif
    if (actions & InputActionToggleHelp) { if(_showBindings) return [self handle:InputActionBack]; [self showBindings]; return NO; }
    if (actions & InputActionBack) {
        _hasClick = NO;
        if(_showBindings) { _showBindings=NO; _scrollOffset=0; [self rebuild]; return NO; }
        return YES;
    }
    if (_hasClick) {
        _hasClick = NO;
        [_screen activateAt:_click];
        if (_backRequested) { _backRequested = NO; return [self handle:InputActionBack]; }
        if (_bindingsRequested) { _bindingsRequested=NO; [self showBindings]; return NO; }
        if (CGRectContainsPoint(_scrollRect, _click)) {
            CGPoint point = PointSub(_click, _body.position);
            if ([_form clickAt:point]) [self refreshSettings];
        }
    }
    if (!_form) return NO;
    InputAction previous = InputActionUp | InputActionPreviousControl;
    if (actions & (previous | InputActionDown | InputActionNextControl)) {
        NSInteger count = (NSInteger)_settingRects.count;
        if (!count) return NO;
        _form.selectedIndex = (_form.selectedIndex + ((actions & previous) ? count - 1 : 1)) % count;
        _selected = _form.selectedIndex;
        [self revealSelection];
    }
    if (actions & (InputActionLeft | InputActionRight | InputActionConfirm)) {
        BOOL adjusted = [_form adjust:(actions & InputActionLeft) ? -1 : 1];
#if TARGET_OS_TV
        if (_privacyRequested) { [self showPrivacy]; return NO; }
#endif
        if (adjusted) [self refreshSettings];
    }
    return NO;
}

- (void)pointerClick:(CGPoint)at {
    if (_form.dragging) return;
    _click = PointMultiply(at, _sceneSize);
    _hasClick = YES;
}
- (void)pointerDown:(CGPoint)at {
    CGPoint point = PointMultiply(at, _sceneSize);
    [_screen beginAt:point];
    if (CGRectContainsPoint(_scrollRect, point)) [_form beginAt:PointSub(point, _body.position)];
}
- (void)pointerDrag:(CGPoint)at { [_form dragTo:PointSub(PointMultiply(at, _sceneSize), _body.position)]; }
- (void)pointerUp:(CGPoint)at { [_screen endPress]; [_form endDrag]; }
- (void)pointerCancel { [_screen endPress]; [_form endDrag]; _hasClick = NO; }
- (void)pointerHover:(CGPoint)at {
    [_hover queuePointAtFraction:at];
    if (self.scene) [_hover updateInScene:self.scene];
    CGPoint point = PointMultiply(at, _sceneSize);
    if (CGRectContainsPoint(_scrollRect, point)) [_form hoverAt:PointSub(point, _body.position)];
}
- (void)pointerScroll:(CGFloat)delta at:(CGPoint)at {
    if (!_form.dragging && CGRectContainsPoint(_scrollRect, PointMultiply(at, _sceneSize))) [self setOffset:_scrollOffset + delta];
}
@end
