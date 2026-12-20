#import "ui/CampaignScreens.h"
#import "Audio.h"
#import "Story.h"

// The setup form owns scrolling and keeps its selected row visible. Its
// controls are the same production controls used by flight settings.
@interface LANSetupPanel : SKCropNode
- (instancetype)initWithRegion:(CGRect)region settings:(LANMatchSettings)settings change:(void (^)(LANMatchSettings))change;
@property (nonatomic, readonly) UISettingsForm *form;
- (void)click:(CGPoint)point;
- (void)scroll:(CGFloat)delta;
- (void)select:(NSUInteger)index;
- (void)adjust:(NSInteger)direction;
@end
@implementation LANSetupPanel {
    CGRect _region;
    CGFloat _offset;
    LANMatchSettings _settings;
    void (^_change)(LANMatchSettings);
}
- (instancetype)initWithRegion:(CGRect)region settings:(LANMatchSettings)settings change:(void (^)(LANMatchSettings))change {
    if ((self = [super init])) {
        _region=region; _settings=settings; _change=[change copy];
        SKShapeNode *mask = [SKShapeNode shapeNodeWithRect:region]; mask.fillColor=SKColor.whiteColor; mask.strokeColor=SKColor.whiteColor;
        self.maskNode=mask;
        [self rebuild];
    }
    return self;
}
- (void)cycle:(NSUInteger)index direction:(NSInteger)direction {
    _settings = LANMatchSettingsStep(_settings, index, direction);
    if (_change) _change(_settings);
    [self rebuild]; [self select:index];
}
- (void)rebuild {
    NSUInteger selected=_form ? _form.selectedIndex : 0;
    [self removeAllChildren];
    NSMutableArray *items=[NSMutableArray array];
    __weak LANSetupPanel *owner=self;
    NSArray<SettingRow *> *rows = LANSetupRows(_settings);
    for (NSUInteger i = 0; i < rows.count; i++) {
        UISettingItem *item = [UISettingItem choice:rows[i].title value:rows[i].value detail:nil
                                             action:^{ [owner cycle:i direction:1]; }];
        item.enabled = rows[i].enabled;
        [items addObject:item];
    }
    _form=[[UISettingsForm alloc] initWithItems:items width:CGRectGetWidth(_region) compact:YES];
    _form.selectedIndex=selected;
    [self addChild:_form]; [self scroll:0];
}
- (void)scroll:(CGFloat)delta {
    _offset=MIN(MAX(0,_offset+delta),MAX(0,_form.height-CGRectGetHeight(_region)));
    _form.position=UIScrollContentPosition(_region,CGSizeMake(CGRectGetWidth(_region),_form.height),_offset);
}
- (void)select:(NSUInteger)index {
    _form.selectedIndex=index;
    if (_form.height<=CGRectGetHeight(_region)) return;
    CGRect row=UnboxRect(_form.rowRects[_form.selectedIndex]);
    CGFloat top=CGRectGetMaxY(row)+_offset, bottom=CGRectGetMinY(row)+_offset;
    if (top>0) [self scroll:-top];
    else if (bottom < -CGRectGetHeight(_region)) [self scroll:-CGRectGetHeight(_region)-bottom];
}
- (void)adjust:(NSInteger)direction { [self cycle:_form.selectedIndex direction:direction]; }
- (void)click:(CGPoint)point {
    if (!CGRectContainsPoint(_region,point)) return;
    [_form clickAt:[_form convertPoint:point fromNode:self]];
}
@end

@interface LANGame () <UIMotionScene, UIScreenDelegate>
@end
@implementation LANGame {
    SKNode *_root;
    UIHover *_hover;
    NSArray<NSString *> *_lines;
    BOOL _clicked, _confirmEnabled;
    CGPoint _click;
    CGSize _laidOut;
    ScreenInsets _usedInsets;
    UIScreenView *_screen;
    NSString *_toolbarFocus;
    InputAction _barInput;
    BOOL _settingsRequested;
    LANSetupPanel *_setup;
    NSInteger _settingIndex;
    LANMatchResult _result;
    NSString *_resultArena;
    NSUInteger _points;
    BOOL _gameCenterResults;
}

- (BOOL)keepsDisplayAwake { return YES; }

- (instancetype)initWithSize:(CGSize)size {
    if ((self=[super initWithSize:size])) {
        self.scaleMode=SKSceneScaleModeResizeFill; self.backgroundColor=SKColor.clearColor;
        self.speed=1/UIMotionTimeScale(); _root=[SKNode node]; [self addChild:_root]; _hover=[UIHover new];
        _settings=LANMatchSettingsCurrent(); _settingIndex=-1; [self showSetup];
    }
    return self;
}
- (UISettingsForm *)settingsForm { return _setup.form; }
- (void)showSetup {
    _toolbarFocus = nil;
    _editingLobby=_stage==LANGameLobby && _hosting; _stage=LANGameSetup; _hosting=YES;
    _lines=@[]; _clicked=NO; _settingIndex=-1; [self rebuild];
}
- (void)showPilots:(NSArray<NSString *> *)pilots {
    if (_stage==LANGameLobby && _hosting && [_lines isEqual:pilots]) return;
    if (_stage != LANGameLobby || !_hosting) _toolbarFocus = nil;
    _settings=LANMatchSettingsCurrent();
    _stage=LANGameLobby; _hosting=YES; _editingLobby=NO; _lines=[pilots copy]; [self rebuild];
}
- (void)showGuestLobby:(LANServer *)server {
    NSArray *pilots=server.pilots ?: @[];
    BOOL same=_stage==LANGameLobby && !_hosting && [_lines isEqual:pilots] &&
        [LANMatchSettingsEncode(_settings) isEqualToString:LANMatchSettingsEncode(server.settings)];
    if (_stage != LANGameLobby || _hosting) _toolbarFocus = nil;
    _settings=server.settings; _stage=LANGameLobby; _hosting=NO; _lines=[pilots copy];
    if (!same) [self rebuild];
}
- (void)showResults:(LANMatchResult)result arena:(NSString *)arena points:(NSUInteger)points hosting:(BOOL)hosting gameCenter:(BOOL)gameCenter {
    _toolbarFocus = nil;
    _stage = LANGameResults;
    _hosting = hosting;
    _result = result;
    _resultArena = [arena copy];
    _points = points;
    _gameCenterResults = gameCenter;
    _clicked = NO;
    [self rebuild];
}
- (void)refreshProgress {
    if (_stage == LANGameResults) [self rebuild];
}
- (void)rebuild {
    [_root removeAllChildren]; [_hover reset]; _setup=nil; _statusLabel=nil; _pilotRects=@[];
    _laidOut=self.size; _usedInsets=self.contentInsets;
    [_root addChild:[self motionBackdropWithSize:self.size]];
    _confirmEnabled=_stage==LANGameSetup || (_stage==LANGameLobby && _hosting && _lines.count>=2) || _stage==LANGameResults;
    __weak LANGame *owner=self;
    if (_stage==LANGameSetup) {
        _screen=[self screen:@"match-setup" values:@{
            @"confirm": L10n(_editingLobby ? @"browser.save" : @"browser.create"),
            @"confirmIcon": _editingLobby ? @"save" : @"create",
        }];
        _setup=[[LANSetupPanel alloc] initWithRegion:[_screen frameOf:@"settings"] settings:_settings change:^(LANMatchSettings changed) { LANGame *screen=owner; if (screen) screen->_settings=changed; }];
        [_root addChild:_setup];
    } else if (_stage==LANGameResults) {
        const LevelDef *arena=_resultArena.length ? LevelNamed(_resultArena) : NULL;
        _screen=[self screen:@"match-results" values:@{
            @"arena": arena ? L10nExpand(arena->title) : L10n(@"browser.kicker"),
            @"confirm": L10n(_gameCenterResults ? @"menu.game_center" : @"browser.lobby"),
            @"scores": MatchReport(_result, ProgressPilotScore(), _points),
        }];
    } else {
        _screen=[self screen:@"match-lobby" values:@{
            @"pilots": LobbyModel(_lines, _hosting, _settings), @"hosting": @(_hosting), @"canStart": @(_confirmEnabled),
            @"canInvite": @(_hosting && self.invitePilot != nil),
        }];
        UIListView *lobby=(UIListView *)[_screen viewOf:@"pilots"];
        _pilotRects=lobby.rowRects;
        _statusLabel=lobby.messageLabel;
    }
    _bodyRect=_screen.body;
    [_screen focusAction:_toolbarFocus];
}
- (UIScreenView *)screen:(NSString *)name values:(NSDictionary<NSString *, id> *)values {
    UIScreenView *screen=[UIScreenView screenNamed:name size:self.size insets:self.contentInsets values:values delegate:self];
    if (screen) [_root addChild:screen];
    [screen registerHover:_hover];
    return screen;
}
- (void)screen:(UIScreenView *)screen performAction:(NSString *)action {
    if ([action isEqualToString:@"settings"]) _settingsRequested=YES;
    else if ([action isEqualToString:@"invite"]) { if (self.invitePilot) self.invitePilot(); }
    else _barInput|=[action isEqualToString:@"back"] ? InputActionBack : InputActionConfirm;
}
- (SKNode *)motionBackdropWithSize:(CGSize)size {
    if (_stage == LANGameResults) return UIResultsBackdrop(size);
    SKSpriteNode *shade=[SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIBackground,0.96) size:size]; shade.anchorPoint=CGPointZero; return shade;
}
- (void)motionEnter { [_root removeAllActions]; _root.position=CGPointZero; _root.alpha=1; _clicked=NO; [self rebuild]; UIMotionSlideIn(_root,CGVectorMake(0,-12),0,0.25); }
- (NSTimeInterval)motionExit { [_root runAction:[SKAction fadeOutWithDuration:0.18]]; return 0.18; }
- (void)pointerDown:(CGPoint)point { [_screen beginAt:PointMultiply(point,self.size)]; }
- (void)pointerUp:(CGPoint)point { [_screen endPress]; }
- (void)pointerCancel { [_screen endPress]; }
- (void)pointerHover:(CGPoint)point { [_hover queuePointAtFraction:point]; }
- (void)pointerClick:(CGPoint)point { _click=point; _clicked=YES; }
- (void)pointerScroll:(CGFloat)delta at:(CGPoint)point {
    CGPoint at=PointMultiply(point,self.size);
    if (!CGRectContainsPoint(_bodyRect,at)) return;
    [_setup scroll:delta];
    [_screen scrollBy:delta at:at];
}
- (LANGameCommand)handle:(InputAction)actions {
    if(!CGSizeEqualToSize(_laidOut,self.size)||memcmp(&_usedInsets,&_contentInsets,sizeof _usedInsets)) [self rebuild];
    [_hover updateInScene:self]; _settingsRequested=NO;
    _barInput = 0;
    InputAction previous = InputActionPreviousControl, next = InputActionNextControl;
    if (_stage != LANGameSetup) { previous |= InputActionLeft; next |= InputActionRight; }
    if (actions & (previous | next)) {
        _toolbarFocus = [_screen toolbarActionAfter:_toolbarFocus step:actions & previous ? -1 : 1];
        [_screen focusAction:_toolbarFocus];
        [[GameAudio shared] play:@"ui-hover"];
        actions &= ~(previous | next);
    }
    if(_clicked) {
        CGPoint at=PointMultiply(_click,self.size); _clicked=NO;
        BOOL header=[_screen activateAt:at];
        if(!header) [_setup click:at];
    } else if (_toolbarFocus && (actions & InputActionConfirm)) {
        actions &= ~InputActionConfirm;
        [_screen activateAction:_toolbarFocus];
    }
    actions |= _barInput;
    BOOL headerConfirm = (_barInput & InputActionConfirm) != 0;
    if(_settingsRequested) return LANGameCommandSettings;
    if(actions&InputActionBack) { [[GameAudio shared] play:@"ui-back"]; return LANGameCommandBack; }
    if (_stage == LANGameResults) {
        if (actions & InputActionUp) [_screen scrollBy:-44 at:RectCenter(_bodyRect)];
        if (actions & InputActionDown) [_screen scrollBy:44 at:RectCenter(_bodyRect)];
    }
    if(_stage==LANGameSetup) {
        if(actions&(InputActionDown|InputActionUp)) {
            _toolbarFocus = nil;
            [_screen focusAction:nil];
            NSInteger count=(NSInteger)_setup.form.rowRects.count;
            _settingIndex=actions&InputActionDown ? (_settingIndex+2)%(count+1)-1 : (_settingIndex+count+1)%(count+1)-1;
            if(_settingIndex>=0) [_setup select:(NSUInteger)_settingIndex];
        }
        if(_settingIndex>=0 && ((actions&(InputActionLeft|InputActionRight)) || ((actions&InputActionConfirm)&&!headerConfirm))) {
            [_setup adjust:actions&InputActionLeft ? -1 : 1];
            return LANGameCommandNone;
        }
    }
    if((actions&InputActionConfirm)&&_confirmEnabled) { [[GameAudio shared] play:@"ui-confirm"]; return LANGameCommandConfirm; }
    return LANGameCommandNone;
}
@end
