#import "../Racing.h"

@implementation GameViewController {
    RaceConfig *_config;
    RaceGameAudio *_audio;
    SCNView *_scnView;
    GameScene *_gameScene;
    HUDView *_hud;
    RaceControls *_controls;
    MenuNavigationController *_menuRoot;
    BOOL _menuWasPressed, _paused, _raceIsVisible, _shownOnlineResults;
    UIButton *_pauseButton;
    PanelView *_panel;
    void (^_resumeRace)(void);
    NSTimer *_hudTimer;
    UIView *_loading;
    NSTimeInterval _lastImpactFeedback;
#if ARCLINE_LIVE_CAPTURE && TARGET_OS_TV && TARGET_OS_SIMULATOR
    NSTimeInterval _stillTime;
#endif
}
- (instancetype)initWithConfig:(RaceConfig *)config {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _config = [config copy];
        _audio = RaceGameAudio.shared;
        _controls = [RaceControls new];
        _lastImpactFeedback = -INFINITY;
    }
    return self;
}
- (instancetype)initWithCoder:(NSCoder *)coder {
    [NSException raise:NSInternalInconsistencyException format:@"initWithCoder is not supported"];
    return nil;
}
- (RaceClient *)online {
    return _config.online.client;
}
- (BOOL)raceIsForeground {
    return _raceIsVisible && UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}
- (void)startIn:(UIWindow *)window {
#if TARGET_OS_TV
    if (!_config.online && !self.autoDrive && !self.debugDriver && !_controls.hasGamepad) {
        UIViewController *presenter = window.rootViewController;
        while (presenter.presentedViewController) presenter = presenter.presentedViewController;
        UIAlertController *notice = [UIAlertController alertControllerWithTitle:@"Connect a Game Controller"
            message:@"Pair a controller in Settings → Remotes and Devices → Bluetooth, then try again."
            preferredStyle:UIAlertControllerStyleAlert];
        [notice addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
        [presenter presentViewController:notice animated:YES completion:nil];
        return;
    }
#endif
    _menuRoot = (MenuNavigationController *)window.rootViewController;
    _menuRoot.driver = self;
    window.rootViewController = self;
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [_audio startRace];
    [_audio setRacePaused:_paused];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    _raceIsVisible = YES;
    [self updateRaceControls];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    _raceIsVisible = NO;
    [_controls setActive:NO];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    [_hudTimer invalidate];
    [_audio endRace];
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UI.ink;
    _scnView = _menuRoot.gameView;
    // The track owns the entire window. Only the HUD uses display safe-area
    // insets; those must never reduce the SceneKit render area.
    _scnView.translatesAutoresizingMaskIntoConstraints = NO;
    _scnView.backgroundColor = UI.ink;
    [self.view addSubview:_scnView];
    [NSLayoutConstraint activateConstraints:@[
        [_scnView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [_scnView.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
        [_scnView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_scnView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor]
    ]];
    UIView *cover = [[UIView alloc] initWithFrame:self.view.bounds];
    cover.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    cover.backgroundColor = UI.ink;
    UILabel *name = [UI label:_config.definition.name.uppercaseString
                         font:[UI font:30 weight:UIFontWeightBlack wide:YES]
                        color:UIColor.whiteColor
                        align:NSTextAlignmentCenter];
    UILabel *sub = [UI label:@"BUILDING CIRCUIT"
                        font:[UI font:12 weight:UIFontWeightBold wide:YES]
                       color:UI.cyan
                       align:NSTextAlignmentCenter];
    [cover addSubview:name];
    [cover addSubview:sub];
    [NSLayoutConstraint activateConstraints:@[
        [name.centerXAnchor constraintEqualToAnchor:cover.centerXAnchor],
        [name.centerYAnchor constraintEqualToAnchor:cover.centerYAnchor],
        [name.widthAnchor constraintLessThanOrEqualToAnchor:cover.widthAnchor constant:-32],
        [sub.centerXAnchor constraintEqualToAnchor:cover.centerXAnchor],
        [sub.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:10]
    ]];
    [UIView animateWithDuration:.7
                          delay:0
                        options:UIViewAnimationOptionRepeat | UIViewAnimationOptionAutoreverse
                     animations:^{ sub.alpha = .25; }
                     completion:nil];
    [self.view addSubview:cover];
    _loading = cover;
    RaceConfig *config = _config;
    BOOL autoDrive = self.autoDrive;
    NSNumber *debugDriver = self.debugDriver;
    __weak typeof(self) weak = self;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        GameScene *scene = [[GameScene alloc] initWithConfig:config];
        scene.autoDrive = autoDrive;
        scene.debugDriver = debugDriver;
#if ARCLINE_LIVE_CAPTURE
        if (debugDriver.integerValue == GameSceneDebugDriverFilming && debugDriver) [scene restart];
#endif
        dispatch_async(dispatch_get_main_queue(), ^{ [weak installScene:scene]; });
    });
}
#if TARGET_OS_TV
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    RaceLayoutTVView(_hud, self.view);
    RaceLayoutTVView(_panel, self.view);
}
#endif
- (void)installScene:(GameScene *)scene {
    // Resolve the root controller's final bounds before SceneKit starts drawing.
    [self.view layoutIfNeeded];
    _gameScene = scene;
    _scnView.scene = scene.scene;
    _menuRoot.race = scene;
    _scnView.pointOfView = scene.cameraNode;
    _scnView.playing = YES;
    _scnView.antialiasingMode = SCNAntialiasingModeNone;
    _scnView.rendersContinuously = YES;
    _hud = [[HUDView alloc] initWithFrame:self.view.bounds];
#if TARGET_OS_TV
    RaceLayoutTVView(_hud, self.view);
#else
    _hud.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
#endif
    [_hud setTrack:scene.track];
    [self.view addSubview:_hud];
    _pauseButton = RaceMakeButton(UIButtonTypeSystem);
    [_pauseButton setImage:[UIImage systemImageNamed:@"pause.fill"] forState:UIControlStateNormal];
    _pauseButton.tintColor = UIColor.whiteColor;
    _pauseButton.accessibilityLabel = @"Pause";
    _pauseButton.backgroundColor = [UIColor colorWithWhite:0 alpha:.35];
    _pauseButton.layer.cornerRadius = 20;
    _pauseButton.translatesAutoresizingMaskIntoConstraints = NO;
    [_pauseButton addTarget:self
                     action:@selector(pauseButtonPressed)
           forControlEvents:RacePrimaryAction];
    [self.view addSubview:_pauseButton];
    [NSLayoutConstraint activateConstraints:@[
        [_pauseButton.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor
                                                    constant:-12],
        [_pauseButton.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
        [_pauseButton.widthAnchor constraintEqualToConstant:40],
        [_pauseButton.heightAnchor constraintEqualToConstant:40]
    ]];
#if ARCLINE_LIVE_CAPTURE
#if TARGET_OS_TV && TARGET_OS_SIMULATOR
    _stillTime = [NSUserDefaults.standardUserDefaults doubleForKey:@"captureStillAt"];
#endif
    if ([NSUserDefaults.standardUserDefaults boolForKey:@"captureCleanHUD"]) {
        _hud.hidden = YES;
        _pauseButton.hidden = YES;
    }
#endif
    if (_raceIsVisible && !self.raceIsForeground) [self appInactive];
    __weak typeof(self) weak = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:1.0 / 60
                                            repeats:YES
                                              block:^(NSTimer *timer) { [weak poll]; }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    _hudTimer = timer;
    RaceClient *client = self.online;
    if (client) {
        [client reportLoaded];
        if (client.phase.kind == NetPhaseKindLoading)
            [_hud announce:@"WAITING FOR THE OTHER DRIVERS" color:UI.cyan hold:4];
    }
    if (_loading) {
        UIView *cover = _loading;
        [self.view bringSubviewToFront:cover];
        [UIView animateWithDuration:.35
            animations:^{ cover.alpha = 0; }
            completion:^(BOOL done) { [cover removeFromSuperview]; }];
        _loading = nil;
    }
    [self updateRaceControls];
}
- (void)updateRaceControls {
    [_controls setActive:self.raceIsForeground && _gameScene && !_paused && !_panel && !_pauseButton.hidden &&
                         !self.autoDrive];
}
- (void)poll {
    if (!_gameScene) return;
    BOOL foreground = self.raceIsForeground;
#if TARGET_OS_TV
    if (foreground && !_config.online && !_panel && !_paused && !self.autoDrive && !self.debugDriver &&
        !_controls.hasGamepad && !_pauseButton.hidden)
        [self pauseTapped];
#endif
    BOOL pressed = foreground && _controls.menuPressed;
    if (pressed && !_menuWasPressed && !_pauseButton.hidden) {
        if (!_panel)
            [self pauseTapped];
        else if (_resumeRace)
            _resumeRace();
    }
    _menuWasPressed = pressed;
    if (_paused) return;
    HUDState *state = _gameScene.hud;
    _gameScene.controls = foreground && !_panel && !_pauseButton.hidden
                              ? _controls.input : CarInputMake(0, 0, 0, NO);
    [_hud setControlHint:_controls.instruction];
    [_hud update:state];
#if ARCLINE_LIVE_CAPTURE && TARGET_OS_TV && TARGET_OS_SIMULATOR
    // Signal the host only after a live, moving race has its normal HUD.
    if (_stillTime > 0 && foreground && !_panel && !_hud.hidden && !_pauseButton.hidden &&
        state.racing && state.raceTime >= _stillTime && state.speedKMH > 30) {
        _stillTime = 0;
        NSURL *cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory
                                                          inDomains:NSUserDomainMask].firstObject;
        [@"ready" writeToURL:[cache URLByAppendingPathComponent:@"arcline-still-ready"]
                  atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
#endif
    float speed = fminf(1, fabsf(state.speedKMH) / (3.6f * _config.player.spec.topSpeed));
    [_audio updateCarSpeed:speed
                  skidding:state.skidding
                  boosting:state.boosting
             engineRunning:state.engineRunning];
    for (RaceEvent *event in [_gameScene drainEvents]) [self handle:event];
    RaceClient *client = self.online;
    if (client && !_shownOnlineResults && client.phase.kind == NetPhaseKindResults && client.results.count) {
        _shownOnlineResults = YES;
        [self showOnlineResults:client];
    }
}
- (void)handle:(RaceEvent *)event {
    switch (event.kind) {
    case RaceEventKindCountdown:
        if (event.countdown > 0) {
            [UI haptic:RaceFeedbackStyleSoft intensity:nil];
        } else {
            [UI haptic:RaceFeedbackStyleHeavy intensity:nil];
            __weak typeof(self) weak = self;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 6 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                typeof(self) self = weak;
                if (self) [self->_hud setHintVisible:NO];
            });
        }
        break;
    case RaceEventKindCollision:
        [self impactFeedback:RaceFeedbackStyleRigid intensity:fminf(1, .35f + event.strength / 25)];
        [_audio playImpactStrength:event.strength];
        break;
    case RaceEventKindHardLanding:
        [self impactFeedback:RaceFeedbackStyleHeavy intensity:fminf(1, event.strength / 12)];
        break;
    case RaceEventKindBoost:
        [_hud announce:@"BOOST" color:UI.amber hold:.9];
        [UI haptic:RaceFeedbackStyleSoft intensity:nil];
        break;
    case RaceEventKindLap:
        if (event.lapsLeft > 0) {
            NSString *text = [NSString stringWithFormat:@"%@%@",
                                                        event.lapsLeft == 1 ? @"FINAL LAP  ·  "
                                                        : event.best        ? @"BEST LAP  "
                                                                            : @"LAP  ",
                                                        [UI time:@(event.time)]];
            [_hud announce:text color:event.lapsLeft == 1 ? UI.magenta : UI.cyan hold:2.2];
        }
        break;
    case RaceEventKindFinished:
        if (self.online)
            [self showWaiting:event.result];
        else
            [self showResults:event.result];
        break;
    }
}
- (void)impactFeedback:(RaceFeedbackStyle)style intensity:(float)intensity {
    NSTimeInterval now = CACurrentMediaTime();
    if (_panel || now - _lastImpactFeedback < .18) return;
    _lastImpactFeedback = now;
    [UI haptic:style intensity:@(intensity)];
}
- (GlowButton *)button:(NSString *)title
                  tint:(UIColor *)tint
                filled:(BOOL)filled
                action:(void (^)(void))action {
    GlowButton *b = [[GlowButton alloc] initWithTitle:title tint:tint filled:filled size:17];
    b.onTap = action;
    return b;
}
- (void)pauseButtonPressed {
    [UI haptic:RaceFeedbackStyleLight intensity:nil];
    [self pauseTapped];
}
- (void)pauseTapped {
    if (_panel || !_gameScene) return;
    __weak typeof(self) weak = self;
    if (self.online) {
        _resumeRace = ^{
            typeof(self) self = weak;
            [self closePanel];
            [self updateRaceControls];
        };
        GlowButton *resume = [self button:@"RESUME" tint:UI.cyan filled:YES action:_resumeRace];
        GlowButton *leave = [self button:@"LEAVE RACE"
                                    tint:UI.magenta
                                  filled:NO
                                  action:^{ [weak leaveOnline]; }];
        [self show:[[PanelView alloc] initWithTitle:@"ONLINE"
                                           subtitle:@"THE RACE KEEPS RUNNING"
                                               rows:@[]
                                              money:@[]
                                            buttons:@[ resume, [self soundButton], leave ]]];
        return;
    }
    [self setPaused:YES];
    _resumeRace = ^{
        typeof(self) self = weak;
        [self closePanel];
        [self setPaused:NO];
    };
    GlowButton *resume = [self button:@"RESUME" tint:UI.cyan filled:YES action:_resumeRace];
    GlowButton *restart = [self button:@"RESTART" tint:UI.cyan filled:NO action:^{ [weak restart]; }];
    GlowButton *quit = [self button:@"QUIT TO MENU" tint:UI.magenta filled:NO action:^{ [weak quit]; }];
    [self show:[[PanelView alloc] initWithTitle:@"PAUSED"
                                       subtitle:nil
                                           rows:@[]
                                          money:@[]
                                        buttons:@[ resume, restart, [self soundButton], quit ]]];
}
- (GlowButton *)soundButton {
    RaceGameAudio *audio = _audio;
    GlowButton *b = [self button:audio.isEnabled ? @"SOUND ON" : @"SOUND OFF"
                            tint:UI.cyan
                          filled:NO
                          action:nil];
    b.accessibilityHint = @"Toggles music and sound effects";
    __weak GlowButton *weak = b;
    b.onTap = ^{
        audio.isEnabled = !audio.isEnabled;
        [weak setTitleText:audio.isEnabled ? @"SOUND ON" : @"SOUND OFF"];
    };
    return b;
}
- (void)showResults:(RaceResult *)result {
    [UI haptic:RaceFeedbackStyleHeavy intensity:nil];
    [_controls setActive:NO];
    _pauseButton.hidden = YES;
    [_hud setHintVisible:NO];
    NSNumber *winner = result.standings.firstObject.time;
    NSMutableArray *rows = [NSMutableArray array];
    [result.standings enumerateObjectsUsingBlock:^(RaceStanding *s, NSUInteger i, BOOL *stop) {
        NSString *right =
            s.time ? (i == 0 || !winner
                          ? [UI time:s.time]
                          : [NSString stringWithFormat:@"+%.2f", s.time.floatValue - winner.floatValue])
                   : @"RACING";
        [rows addObject:[[PanelRow alloc]
                            initWithLeft:[NSString stringWithFormat:@"%lu  %@", (unsigned long)i + 1, s.name]
                                   right:right
                               highlight:s.isPlayer]];
    }];
    NSString *subtitle =
        [NSString stringWithFormat:@"TIME %@  ·  BEST LAP %@%@", [UI time:@(result.time)],
                                   [UI time:result.bestLap], result.isRecord ? @"  ·  NEW RECORD" : @""];
    NSArray *money = self.onFinish ? self.onFinish(result) : @[];
    CareerLine *story = result.position == 1 ? self.careerStory.win
                                           : (self.careerStory ? CareerStory.shared.retry : nil);
    NSMutableArray *buttons = [NSMutableArray array];
    __weak typeof(self) weak = self;
    if (self.allowsRetry || !self.onFinish)
        [buttons addObject:[self button:@"RACE AGAIN" tint:UI.cyan filled:YES action:^{ [weak restart]; }]];
    [buttons addObject:[self button:@"CONTINUE"
                               tint:UI.cyan
                             filled:buttons.count == 0
                             action:^{ [weak quit]; }]];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(),
                   ^{
                       typeof(self) self = weak;
                       if (!self || self->_panel) return;
                       [self show:[[PanelView alloc] initWithTitle:[UI ordinal:result.position]
                                                          subtitle:subtitle
                                                              rows:rows
                                                             money:money
                                                             story:story
                                                           buttons:buttons]];
                   });
}
- (void)showWaiting:(RaceResult *)result {
    [UI haptic:RaceFeedbackStyleHeavy intensity:nil];
    [_controls setActive:NO];
    _pauseButton.hidden = YES;
    [_hud setHintVisible:NO];
    [_hud flash:@"FINISHED" color:UI.cyan hold:1.6];
    [_hud announce:[NSString stringWithFormat:@"TIME %@  ·  WAITING FOR THE OTHERS", [UI time:@(result.time)]]
             color:UI.cyan
              hold:30];
}
- (void)showOnlineResults:(RaceClient *)client {
    NSArray<NetResult *> *results = client.results;
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (OnlineRaceEntry *entry in _config.online.entries) names[@(entry.id)] = entry.name;
    NSNumber *mine = _config.online.entries.count ? @(_config.online.entries.firstObject.id) : nil;
    NSNumber *winner = results.firstObject.time;
    NSMutableArray *rows = [NSMutableArray array];
    __block NSInteger position = results.count + 1;
    [results enumerateObjectsUsingBlock:^(NetResult *r, NSUInteger i, BOOL *stop) {
        NSString *right =
            r.time ? (i == 0 || !winner
                          ? [UI time:r.time]
                          : [NSString stringWithFormat:@"+%.2f", r.time.floatValue - winner.floatValue])
                   : @"DNF";
        BOOL local = [@(r.carID) isEqual:mine];
        if (local) position = i + 1;
        [rows addObject:[[PanelRow alloc]
                            initWithLeft:[NSString stringWithFormat:@"%lu  %@", (unsigned long)i + 1,
                                                                    names[@(r.carID)] ?: @"DRIVER"]
                                   right:right
                               highlight:local]];
    }];
    NSArray *money = self.onOnlineResults ? self.onOnlineResults(results) : @[];
    __weak typeof(self) weak = self;
    GlowButton *back = [self button:@"BACK TO LOBBY"
                               tint:UI.cyan
                             filled:YES
                             action:^{
                                 if (client.isHost) [client returnToLobby];
                                 [weak quit];
                             }];
    [self closePanel];
    [_hud announce:@"" color:UI.cyan hold:0];
    [self show:[[PanelView alloc] initWithTitle:[UI ordinal:position]
                                       subtitle:@"FREE ENTRY"
                                           rows:rows
                                          money:money
                                        buttons:@[ back ]]];
}
- (void)leaveOnline {
    void (^leave)(void) = self.onLeave;
    [self quit];
    if (leave) leave();
}
- (void)connectionLost:(NSString *)reason {
    if (!self.isViewLoaded) return;
    [self closePanel];
    __weak typeof(self) weak = self;
    GlowButton *ok = [self button:@"OK" tint:UI.cyan filled:YES action:^{ [weak leaveOnline]; }];
    [self show:[[PanelView alloc] initWithTitle:@"DISCONNECTED"
                                       subtitle:reason.uppercaseString
                                           rows:@[]
                                          money:@[]
                                        buttons:@[ ok ]]];
}
- (void)show:(PanelView *)panel {
    [_controls setActive:NO];
    _gameScene.controls = CarInputMake(0, 0, 0, NO);
    panel.frame = self.view.bounds;
#if TARGET_OS_TV
    RaceLayoutTVView(panel, self.view);
#endif
    panel.alpha = 0;
    [self.view addSubview:panel];
    _panel = panel;
    [UIView animateWithDuration:.25 animations:^{ panel.alpha = 1; } completion:^(BOOL finished) {
#if TARGET_OS_TV
        [self setNeedsFocusUpdate];
        [self updateFocusIfNeeded];
#endif
    }];
}
- (void)closePanel {
    [_panel removeFromSuperview];
    _panel = nil;
    _resumeRace = nil;
}
- (void)restart {
    [self closePanel];
    _pauseButton.hidden = NO;
    [_hud setHintVisible:YES];
    [_gameScene restart];
    [_audio startRace];
    [self setPaused:NO];
}
- (void)quit {
    UIWindow *window = self.view.window;
    if (!window || window.rootViewController != self || !_menuRoot) return;
    [_controls setActive:NO];
    [_hudTimer invalidate];
    _scnView.playing = NO;
    _scnView.rendersContinuously = NO;
    _menuRoot.race = nil;
    _menuRoot.driver = nil;
    _scnView.pointOfView = nil;
    _scnView.scene = nil;
    [_scnView removeFromSuperview];
    UIViewController *menu = _menuRoot;
    _menuRoot = nil;
    window.rootViewController = menu;
}
- (void)setPaused:(BOOL)value {
    _paused = value;
    [_audio setRacePaused:value];
    _gameScene.controls = CarInputMake(0, 0, 0, NO);
    [_gameScene setActive:!value];
    _scnView.playing = !value;
    _scnView.rendersContinuously = !value;
    [self updateRaceControls];
}
- (void)appInactive {
    [_controls setActive:NO];
    _gameScene.controls = CarInputMake(0, 0, 0, NO);
    if (!_gameScene || self.online) return;
    if (!_panel)
        [self pauseTapped];
    else
        [self setPaused:YES];
}
- (void)appActive {
    if (_gameScene && !_paused) {
        _scnView.playing = YES;
        _scnView.rendersContinuously = YES;
    }
    if (_gameScene && !self.online && _pauseButton.hidden)
        [self setPaused:NO];
    else
        [self updateRaceControls];
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskLandscape;
}
- (BOOL)prefersStatusBarHidden {
    return YES;
}
- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}
@end
