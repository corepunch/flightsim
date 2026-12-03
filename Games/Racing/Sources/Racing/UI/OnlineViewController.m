#import "../Racing.h"

@interface OnlineViewController ()
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) LANBrowser *browser;
@property(nonatomic, strong) UIStackView *list;
@property(nonatomic, strong) UILabel *status;
@property(nonatomic, strong) UIActivityIndicatorView *spinner;
@property(nonatomic) BOOL didAutoconnect;
@end
@implementation OnlineViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.profile = Profile.shared;
    self.browser = [LANBrowser new];
    self.list = [UI stack:@[]
                     axis:UILayoutConstraintAxisVertical
                  spacing:10
                alignment:UIStackViewAlignmentFill];
    self.status = [UI body:@"" size:13 color:UI.dim];
    self.spinner =
        [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    CarDesign *car = self.profile.selectedCar.design;
    CardView *carCard = [[CardView alloc] initWithRaised:NO];
    ClassBadge *badge = [ClassBadge new];
    [badge set:car.spec];
    UIStackView *carText = [UI stack:@[
        [UI caps:@"YOU RACE AS" size:9 color:UI.faint],
        [UI label:self.profile.driver
             font:[UI font:16 weight:UIFontWeightBlack wide:YES]
            color:UIColor.whiteColor
            align:NSTextAlignmentLeft],
        [UI caps:car.name size:9 color:[UI color:car.glow]]
    ]
                                axis:UILayoutConstraintAxisVertical
                             spacing:2
                           alignment:UIStackViewAlignmentFill];
    [carCard fillWith:[UI stack:@[ carText, badge ]
                               axis:UILayoutConstraintAxisHorizontal
                            spacing:10
                          alignment:UIStackViewAlignmentCenter]
                inset:14];
    GlowButton *host = [[GlowButton alloc] initWithTitle:@"HOST A RACE" tint:UI.magenta filled:YES size:17];
    [host.heightAnchor constraintEqualToConstant:58].active = YES;
    __weak typeof(self) weak = self;
    host.onTap = ^{ [weak hostRace]; };
    UILabel *hostNote = [UI body:@"Players on the same Wi-Fi see your race here. Add bots to fill the grid."
                            size:12
                           color:UI.faint];
    self.spinner.color = UI.cyan;
    [self.spinner startAnimating];
    UIStackView *nearbyHead =
        [UI stack:@[ [UI caps:@"RACES NEARBY" size:10 color:UI.faint], self.spinner, [UIView new] ]
                 axis:UILayoutConstraintAxisHorizontal
              spacing:8
            alignment:UIStackViewAlignmentCenter];
    UIView *hosting = [UI scrollColumn:[UI stack:@[ carCard, host, hostNote ]
                                                axis:UILayoutConstraintAxisVertical
                                             spacing:10
                                           alignment:UIStackViewAlignmentFill]
                              centered:NO];
    UIView *nearby = [UI stack:@[
        nearbyHead, [UI scrollColumn:[UI stack:@[ self.list, self.status ]
                                              axis:UILayoutConstraintAxisVertical
                                           spacing:8
                                         alignment:UIStackViewAlignmentFill]
                            centered:NO]
    ]
                          axis:UILayoutConstraintAxisVertical
                       spacing:8
                     alignment:UIStackViewAlignmentFill];
    [self show:@"online" values:@{} views:@{@"hosting" : hosting, @"nearby" : nearby}];
    self.browser.onChange = ^{ [weak reload]; };
    [self reload];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self.browser start];
}
- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.browser stop];
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (self.didAutoconnect) return;
    self.didAutoconnect = YES;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if ([defaults boolForKey:@"mpHost"]) [self hostRace];
    NSString *address = [defaults stringForKey:@"mpJoin"];
    if (address)
        [self open:[RaceClient joinHost:address
                                   port:NetProtocolPort
                                   name:self.profile.driver
                                loadout:self.profile.selectedCar.loadout.encoded]];
}
- (void)reload {
    for (UIView *view in self.list.arrangedSubviews) [view removeFromSuperview];
    NSArray<LANServerInfo *> *servers = self.browser.servers;
    for (LANServerInfo *server in servers) [self.list addArrangedSubview:[self serverCard:server]];
    if (self.browser.error) {
        self.status.text = self.browser.error;
        self.status.textColor = UI.magenta;
    } else {
        self.status.text =
            servers.count == 0
                ? @"Looking for races on this network. Both devices need Local Network access in Settings."
                : nil;
        self.status.textColor = UI.faint;
    }
    self.status.hidden = self.status.text == nil;
}
- (UIView *)serverCard:(LANServerInfo *)server {
    CardView *card = [[CardView alloc] initWithRaised:NO];
    TrackMapView *map = [TrackMaps map:server.trackIndex size:46];
    UILabel *name = [UI label:server.name
                         font:[UI font:15 weight:UIFontWeightBlack wide:YES]
                        color:UIColor.whiteColor
                        align:NSTextAlignmentLeft];
    UILabel *detail =
        [UI caps:[NSString stringWithFormat:@"%@  ·  %ld/%ld",
                                            [TrackMaps definition:server.trackIndex].name.uppercaseString,
                                            (long)server.players, (long)server.maxPlayers]
             size:9
            color:UI.faint];
    UILabel *phase = [UI caps:server.phase.uppercaseString
                         size:9
                        color:[server.phase isEqualToString:@"Lobby"] ? UI.green : UI.amber];
    UIStackView *text = [UI stack:@[ name, detail, phase ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:3
                        alignment:UIStackViewAlignmentFill];
    GlowButton *join = [[GlowButton alloc] initWithTitle:server.isCompatible ? @"JOIN" : @"UPDATE"
                                                    tint:UI.cyan
                                                  filled:NO
                                                    size:12];
    join.enabled = server.isCompatible && server.players < server.maxPlayers;
    [join.widthAnchor constraintEqualToConstant:76].active = YES;
    [join.heightAnchor constraintEqualToConstant:40].active = YES;
    __weak typeof(self) weak = self;
    join.onTap = ^{ [weak joinServer:server]; };
    [card fillWith:[UI stack:@[ map, text, join ]
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:12
                       alignment:UIStackViewAlignmentCenter]
             inset:12];
    return card;
}
- (void)hostRace {
    MatchSettings settings = MatchSettingsMake();
    settings.trackIndex = 0;
    settings.trackSeed = TrackLibrary.all[0].seed;
    settings.laps = 3;
    NSError *error = nil;
    RaceClient *client = [RaceClient hostName:self.profile.driver
                                         room:[self.profile.driver stringByAppendingString:@"'S RACE"]
                                      loadout:self.profile.selectedCar.loadout.encoded
                                     settings:settings
                                        error:&error];
    if (client)
        [self open:client];
    else
        [self presentViewController:
                  [SheetController
                      confirmTitle:@"CAN'T HOST"
                           message:[NSString
                                       stringWithFormat:@"The race server couldn't open a network port. %@",
                                                        error.localizedDescription]
                           confirm:@"OK"
                              tint:UI.cyan
                            cancel:nil
                            action:^{}]
                           animated:YES
                         completion:nil];
}
- (void)joinServer:(LANServerInfo *)server {
    [self open:[RaceClient join:server
                           name:self.profile.driver
                        loadout:self.profile.selectedCar.loadout.encoded]];
}
- (void)open:(RaceClient *)client {
    [self.navigationController pushViewController:[[LobbyViewController alloc] initWithClient:client]
                                         animated:YES];
}
@end

@interface LobbyViewController ()
@property(nonatomic, strong) RaceClient *client;
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) UILabel *roomName, *rosterTitle, *hint;
@property(nonatomic, strong) CardView *settingsCard;
@property(nonatomic, strong) UIStackView *roster;
@property(nonatomic, strong) GlowButton *addBot, *action;
@property(nonatomic, weak) GameViewController *game;
@property(nonatomic) MatchSettings lastSettings;
@property(nonatomic) BOOL hasLastSettings, raceShown, didDebugSetup;
@end
@implementation LobbyViewController
- (instancetype)initWithClient:(RaceClient *)client {
    if ((self = [super initWithNibName:nil bundle:nil])) _client = client;
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.profile = Profile.shared;
    self.roomName = [UI label:@""
                         font:[UI font:13 weight:UIFontWeightBlack wide:YES]
                        color:UI.cyan
                        align:NSTextAlignmentLeft];
    self.settingsCard = [[CardView alloc] initWithRaised:NO];
    self.roster = [UI stack:@[]
                       axis:UILayoutConstraintAxisVertical
                    spacing:8
                  alignment:UIStackViewAlignmentFill];
    self.rosterTitle = [UI caps:@"" size:10 color:UI.faint];
    self.hint = [UI caps:@"" size:9 color:UI.faint];
    self.addBot = [[GlowButton alloc] initWithTitle:@"ADD BOT" tint:UI.cyan filled:NO size:11];
    self.action = [[GlowButton alloc] initWithTitle:@"" tint:UI.cyan filled:YES size:17];
    [self.addBot.widthAnchor constraintEqualToConstant:92].active = YES;
    [self.addBot.heightAnchor constraintEqualToConstant:34].active = YES;
    __weak typeof(self) weak = self;
    self.addBot.onTap = ^{ [weak addBotTapped]; };
    UIStackView *rosterHead = [UI stack:@[ self.rosterTitle, [UIView new], self.addBot ]
                                   axis:UILayoutConstraintAxisHorizontal
                                spacing:8
                              alignment:UIStackViewAlignmentCenter];
    UIView *setup = [UI scrollColumn:[UI stack:@[ self.roomName, self.settingsCard ]
                                              axis:UILayoutConstraintAxisVertical
                                           spacing:10
                                         alignment:UIStackViewAlignmentFill]
                            centered:NO];
    [self.action.heightAnchor constraintEqualToConstant:48].active = YES;
    self.action.onTap = ^{ [weak actionTapped]; };
    self.hint.textAlignment = NSTextAlignmentCenter;
    self.hint.numberOfLines = 2;
    UIView *drivers =
        [UI stack:@[ rosterHead, [UI scrollColumn:self.roster centered:NO], self.hint, self.action ]
                 axis:UILayoutConstraintAxisVertical
              spacing:8
            alignment:UIStackViewAlignmentFill];
    [self show:@"lobby" values:@{} views:@{@"race" : setup, @"drivers" : drivers}];
    self.client.onChange = ^{ [weak reload]; };
    self.client.onDisconnect = ^(NSString *reason) { [weak disconnected:reason]; };
    UIApplication.sharedApplication.idleTimerDisabled = YES;
    [self reload];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    if (!self.navigationController || self.isMovingFromParentViewController)
        UIApplication.sharedApplication.idleTimerDisabled = NO;
}
- (NetCar *)myCar {
    NSNumber *identifier = self.client.myCarIDs.firstObject;
    for (NetCar *car in self.client.cars)
        if (identifier && car.id == identifier.unsignedCharValue) return car;
    return nil;
}
- (NSNumber *)hostOwnerID {
    for (NetCar *car in self.client.cars)
        if (!car.isBot) return @(car.ownerID);
    return nil;
}
- (void)reload {
    if (!self.isViewLoaded) return;
    self.roomName.text = self.client.isConnected ? self.client.serverName.uppercaseString : @"CONNECTING…";
    MatchSettings settings = self.client.settings, old = self.lastSettings;
    if (!self.hasLastSettings || settings.trackIndex != old.trackIndex ||
        settings.trackSeed != old.trackSeed || settings.laps != old.laps) {
        self.lastSettings = settings;
        self.hasLastSettings = YES;
        [self buildSettings:settings];
    }
    [self buildRoster];
    [self updateAction];
    [self startRaceIfDue];
    [self debugSetup];
}
- (void)debugSetup {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    if (!self.client.isHost || !self.client.isConnected || self.didDebugSetup ||
        ![defaults objectForKey:@"mpBots"])
        return;
    self.didDebugSetup = YES;
    NSInteger laps = [defaults integerForKey:@"mpLaps"];
    if (laps > 0) [self changeSettings:^(MatchSettings *s) { s->laps = laps; }];
    for (NSInteger i = 0; i < [defaults integerForKey:@"mpBots"]; i++) [self addBotTapped];
    if ([defaults boolForKey:@"mpStart"]) {
        __weak typeof(self) weak = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(),
                       ^{ [weak.client startRace]; });
    }
}
- (void)changeSettings:(void (^)(MatchSettings *))edit {
    MatchSettings s = self.client.settings;
    edit(&s);
    s.trackSeed = TrackLibrary.all[MIN(MAX(s.trackIndex, 0), (NSInteger)TrackLibrary.all.count - 1)].seed;
    [self.client updateSettings:s];
}
- (void)buildSettings:(MatchSettings)s {
    for (UIView *view in self.settingsCard.subviews) [view removeFromSuperview];
    BOOL host = self.client.isHost;
    NSInteger track = MIN(MAX(s.trackIndex, 0), (NSInteger)TrackLibrary.all.count - 1);
    TrackMapView *map = [TrackMaps map:track size:48];
    TrackDefinition *definition = [TrackMaps definition:track];
    float length = [TrackMaps path:definition].totalLength;
    UIView *trackText = [UI stack:@[
        [UI caps:@"TRACK" size:9 color:UI.faint],
        [UI label:definition.name.uppercaseString
             font:[UI font:14 weight:UIFontWeightBlack wide:YES]
            color:UIColor.whiteColor
            align:NSTextAlignmentLeft],
        [UI caps:[NSString stringWithFormat:@"%.1f KM", length / 1000]
             size:9
            color:[UI color:definition.theme.neonA]]
    ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:2
                        alignment:UIStackViewAlignmentFill];
    NSMutableArray *trackViews = [NSMutableArray arrayWithArray:@[ map, trackText ]];
    if (host) {
        CircleButton *previous = [[CircleButton alloc] initWithSymbol:@"chevron.left" size:36],
                     *next = [[CircleButton alloc] initWithSymbol:@"chevron.right" size:36];
        previous.accessibilityLabel = @"Previous track";
        next.accessibilityLabel = @"Next track";
        __weak typeof(self) weak = self;
        previous.onTap = ^{
            [weak changeSettings:^(MatchSettings *s) {
                s->trackIndex = (s->trackIndex + TrackLibrary.all.count - 1) % TrackLibrary.all.count;
            }];
        };
        next.onTap = ^{
            [weak changeSettings:^(MatchSettings *s) {
                s->trackIndex = (s->trackIndex + 1) % TrackLibrary.all.count;
            }];
        };
        [trackViews addObjectsFromArray:@[ [UIView new], previous, next ]];
    }
    UIStackView *trackRow = [UI stack:trackViews
                                 axis:UILayoutConstraintAxisHorizontal
                              spacing:10
                            alignment:UIStackViewAlignmentCenter];
    UIStackView *row = [UI stack:@[]
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:6
                       alignment:UIStackViewAlignmentFill];
    row.distribution = UIStackViewDistributionFillEqually;
    for (NSInteger option = 1; option <= 5; option++) {
        UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom];
        BOOL on = option == s.laps;
        [button setTitle:[NSString stringWithFormat:@"%ld", (long)option] forState:UIControlStateNormal];
        button.titleLabel.font = [UI font:10 weight:UIFontWeightBlack wide:YES];
        button.titleLabel.adjustsFontSizeToFitWidth = YES;
        button.titleLabel.minimumScaleFactor = 0.7;
        [button setTitleColor:on ? UI.ink : (host ? UIColor.whiteColor : UI.faint)
                     forState:UIControlStateNormal];
        button.backgroundColor = on ? UI.cyan : [UIColor colorWithWhite:1 alpha:0.05];
        button.layer.cornerRadius = 8;
        [button.heightAnchor constraintEqualToConstant:34].active = YES;
        button.userInteractionEnabled = host;
        button.accessibilityTraits = UIAccessibilityTraitButton | (on ? UIAccessibilityTraitSelected : 0);
        __weak typeof(self) weak = self;
        [button addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
                    [UI haptic:UIImpactFeedbackStyleLight intensity:nil];
                    [weak changeSettings:^(MatchSettings *settings) { settings->laps = option; }];
                }]
            forControlEvents:UIControlEventTouchUpInside];
        [row addArrangedSubview:button];
    }
    UIView *laps = [UI stack:@[ [UI caps:@"LAPS" size:9 color:UI.faint], row ]
                        axis:UILayoutConstraintAxisVertical
                     spacing:6
                   alignment:UIStackViewAlignmentFill];
    UILabel *note = [UI
         body:[NSString
                  stringWithFormat:@"Free entry. Fixed prizes: %@ for first, %@ for second and %@ for third.",
                                   EconomyCredits(RacePrizesLAN(1, YES)),
                                   EconomyCredits(RacePrizesLAN(2, YES)),
                                   EconomyCredits(RacePrizesLAN(3, YES))]
         size:12
        color:UI.faint];
    [self.settingsCard fillWith:[UI stack:@[ trackRow, laps, note ]
                                         axis:UILayoutConstraintAxisVertical
                                      spacing:8
                                    alignment:UIStackViewAlignmentFill]
                          inset:12];
}
- (void)buildRoster {
    for (UIView *view in self.roster.arrangedSubviews) [view removeFromSuperview];
    NSArray<NetCar *> *cars = self.client.cars;
    self.rosterTitle.attributedText = [[NSAttributedString alloc]
        initWithString:[NSString stringWithFormat:@"DRIVERS  %lu/%ld", (unsigned long)cars.count,
                                                  (long)NetProtocolMaxCars]
            attributes:@{NSKernAttributeName : @1.4}];
    self.addBot.hidden = !self.client.isHost || cars.count >= NetProtocolMaxCars;
    NSSet *mine = [NSSet setWithArray:self.client.myCarIDs];
    for (NetCar *car in cars)
        [self.roster addArrangedSubview:[self rowFor:car mine:[mine containsObject:@(car.id)]]];
}
- (UIView *)rowFor:(NetCar *)car mine:(BOOL)mine {
    CardView *card = [[CardView alloc] initWithRaised:mine && !car.isBot];
    CarDesign *design = [Loadout decode:car.loadout].design;
    UIView *dot = [UIView new];
    dot.backgroundColor = design ? [UI color:design.primary] : UI.faint;
    dot.layer.cornerRadius = 5;
    [dot.widthAnchor constraintEqualToConstant:10].active = YES;
    [dot.heightAnchor constraintEqualToConstant:10].active = YES;
    UILabel *name = [UI label:[car.name stringByAppendingString:mine && !car.isBot ? @"  (YOU)" : @""]
                         font:[UI font:14 weight:UIFontWeightBlack wide:YES]
                        color:UIColor.whiteColor
                        align:NSTextAlignmentLeft];
    UILabel *carLine = [UI caps:design.name ?: @"—" size:9 color:design ? [UI color:design.glow] : UI.faint];
    UIView *text = [UI stack:@[ name, carLine ]
                        axis:UILayoutConstraintAxisVertical
                     spacing:2
                   alignment:UIStackViewAlignmentFill];
    ClassBadge *badge = [ClassBadge new];
    if (design) [badge set:design.spec];
    badge.hidden = design == nil;
    BOOL isHost = self.hostOwnerID && car.ownerID == self.hostOwnerID.unsignedCharValue && !car.isBot;
    NSString *state;
    UIColor *color;
    if (!car.inRace && self.client.phase.kind != NetPhaseKindLobby) {
        state = @"WAITING";
        color = UI.faint;
    } else if (car.isBot) {
        state = @"BOT";
        color = UI.dim;
    } else if (isHost) {
        state = @"HOST";
        color = UI.amber;
    } else {
        state = car.ready ? @"READY" : @"NOT READY";
        color = car.ready ? UI.green : UI.faint;
    }
    UILabel *status = [UI caps:state size:9 color:color];
    [status setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    NSMutableArray *views = [NSMutableArray arrayWithArray:@[ dot, text, badge, status ]];
    if (self.client.isHost && !(mine && !car.isBot)) {
        CircleButton *remove = [[CircleButton alloc] initWithSymbol:@"xmark" size:28];
        remove.accessibilityLabel = car.isBot ? @"Remove bot" : [@"Remove " stringByAppendingString:car.name];
        __weak typeof(self) weak = self;
        remove.onTap = ^{
            if (car.isBot)
                [weak.client removeBot:car.id];
            else
                [weak.client kickCarID:car.id];
        };
        [views addObject:remove];
    }
    [card fillWith:[UI stack:views
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:10
                       alignment:UIStackViewAlignmentCenter]
             inset:12];
    return card;
}
- (void)updateAction {
    if (!self.client.isConnected) {
        [self.action setTitleText:@"CONNECTING…"];
        self.action.enabled = NO;
        self.hint.text = nil;
        return;
    }
    switch (self.client.phase.kind) {
    case NetPhaseKindLobby:
        if (self.client.isHost) {
            [self.action setTitleText:@"START RACE"];
            [self.action restyleTint:UI.magenta filled:YES];
            self.action.enabled = self.client.canStart;
            NSInteger waiting = 0;
            NSNumber *host = self.hostOwnerID;
            for (NetCar *car in self.client.cars)
                if (!car.isBot && !car.ready && (!host || car.ownerID != host.unsignedCharValue)) waiting++;
            self.hint.text = waiting
                                 ? [NSString stringWithFormat:@"WAITING FOR %ld TO GET READY", (long)waiting]
                                 : @"EVERYONE'S READY";
        } else {
            BOOL ready = self.myCar.ready;
            [self.action setTitleText:ready ? @"READY  ·  TAP TO CANCEL" : @"READY UP"];
            [self.action restyleTint:ready ? UI.green : UI.cyan filled:!ready];
            self.action.enabled = YES;
            self.hint.text = @"THE HOST STARTS THE RACE";
        }
        break;
    case NetPhaseKindLoading:
    case NetPhaseKindCountdown:
    case NetPhaseKindRacing:
        [self.action setTitleText:self.myCar.inRace ? @"RACE STARTING" : @"RACE IN PROGRESS"];
        self.action.enabled = NO;
        self.hint.text = self.myCar.inRace ? nil : @"YOU'LL JOIN THE NEXT ONE";
        break;
    case NetPhaseKindResults:
        [self.action setTitleText:@"RESULTS ARE IN"];
        self.action.enabled = NO;
        self.hint.text = self.client.isHost ? nil : @"WAITING FOR THE HOST";
        break;
    }
}
- (void)actionTapped {
    if (self.client.isHost)
        [self.client startRace];
    else
        [self.client setReady:!self.myCar.ready];
}
- (void)addBotTapped {
    NSInteger index = self.profile.selectedCar.design.spec.index;
    Blueprint bot = BlueprintMake(1 + arc4random_uniform(999999), arc4random_uniform(4),
                                  (float)((double)arc4random() / (double)UINT32_MAX),
                                  (float)(index + (NSInteger)arc4random_uniform(41) - 25) * 4 / 1000);
    [self.client addBotName:DriversName(arc4random_uniform(1000)) loadout:[Loadout generated:bot].encoded];
}
- (void)startRaceIfDue {
    NetPhaseKind phase = self.client.phase.kind;
    if (phase == NetPhaseKindLobby) {
        self.raceShown = NO;
        return;
    }
    if (phase == NetPhaseKindResults || self.raceShown || self.game || self.presentedViewController ||
        !self.myCar.inRace || !self.view.window)
        return;
    self.raceShown = YES;
    MatchSettings settings = self.client.settings;
    NSArray<NSNumber *> *mine = self.client.myCarIDs;
    NSNumber *firstID = mine.firstObject;
    NSMutableArray<NetCar *> *cars = [NSMutableArray array];
    for (NetCar *car in self.client.cars)
        if (car.inRace) [cars addObject:car];
    [cars sortUsingComparator:^NSComparisonResult(NetCar *a, NetCar *b) {
        if (a.id == b.id) return NSOrderedSame;
        if (firstID && a.id == firstID.unsignedCharValue) return NSOrderedAscending;
        if (firstID && b.id == firstID.unsignedCharValue) return NSOrderedDescending;
        return a.id < b.id ? NSOrderedAscending : NSOrderedDescending;
    }];
    DealerCar fallback;
    [DealerCatalog().firstObject getValue:&fallback size:sizeof(fallback)];
    NSMutableArray<OnlineRaceEntry *> *entries = [NSMutableArray array];
    for (NetCar *car in cars) {
        CarDesign *design = [Loadout decode:car.loadout].design ?: DealerCarDesign(fallback);
        [entries addObject:[[OnlineRaceEntry alloc] initWithID:car.id
                                                          name:car.name
                                                        design:design
                                                        remote:![mine containsObject:@(car.id)]]];
    }
    OnlineRaceEntry *first = entries.firstObject;
    if (!first) return;
    RaceConfig *config = [[RaceConfig alloc] initWithDefinition:[TrackMaps definition:settings.trackIndex]
                                                         player:first.design
                                                         rivals:@[]];
    config.laps = settings.laps;
    config.assist = self.profile.assist;
    config.difficulty = 1;
    config.playerName = first.name;
    config.online = [[OnlineRace alloc] initWithClient:self.client entries:entries];
    GameViewController *game = [[GameViewController alloc] initWithConfig:config];
    __weak typeof(self) weak = self;
    game.onOnlineResults = ^NSArray<ResultLine *> *(NSArray<NetResult *> *results) {
        typeof(self) self = weak;
        if (!self) return @[];
        NSUInteger index =
            [results indexOfObjectPassingTest:^BOOL(NetResult *result, NSUInteger idx, BOOL *stop) {
                return result.carID == first.id;
            }];
        if (index == NSNotFound) return @[];
        NSInteger prize = [self.profile recordOnlinePosition:index + 1 finished:results[index].time != nil];
        return @[
            [[ResultLine alloc] initWithTitle:@"PRIZE"
                                        value:EconomyCredits(prize)
                                        color:prize > 0 ? UI.green : UI.dim],
            [[ResultLine alloc] initWithTitle:@"BALANCE"
                                        value:EconomyCredits(self.profile.credits)
                                        color:UIColor.whiteColor]
        ];
    };
    game.onLeave = ^{ [weak leave]; };
    GameSceneDebugDriver driver;
    NSString *driverName = [NSUserDefaults.standardUserDefaults stringForKey:@"driver"];
    if (driverName && GameSceneDebugDriverFromString(driverName, &driver)) game.debugDriver = @(driver);
    self.game = game;
    [game startIn:self.view.window];
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if ([action isEqualToString:@"back"]) [self confirmLeave];
}
- (void)confirmLeave {
    BOOL host = self.client.isHost;
    NSString *message = host ? @"Everyone in the lobby is disconnected when the host leaves."
                             : @"You can rejoin from the list if there's room.";
    __weak typeof(self) weak = self;
    SheetController *sheet = [SheetController confirmTitle:host ? @"CLOSE THE LOBBY?" : @"LEAVE THE LOBBY?"
                                                   message:message
                                                   confirm:host ? @"CLOSE LOBBY" : @"LEAVE"
                                                      tint:UI.magenta
                                                    cancel:@"CANCEL"
                                                    action:^{ [weak leave]; }];
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)leave {
    self.client.onChange = nil;
    self.client.onDisconnect = nil;
    [self.client leave];
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    [self.navigationController popViewControllerAnimated:YES];
}
- (void)disconnected:(NSString *)reason {
    self.client.onChange = nil;
    UIApplication.sharedApplication.idleTimerDisabled = NO;
    __weak typeof(self) weak = self;
    GameViewController *game = self.game;
    if (game && game.viewIfLoaded.window.rootViewController == game) {
        game.onLeave = ^{ [weak.navigationController popViewControllerAnimated:YES]; };
        [game connectionLost:reason];
        return;
    }
    SheetController *sheet =
        [SheetController confirmTitle:@"DISCONNECTED"
                              message:reason
                              confirm:@"OK"
                                 tint:UI.cyan
                               cancel:nil
                               action:^{ [weak.navigationController popViewControllerAnimated:YES]; }];
    sheet.onDismiss = ^{
        typeof(self) self = weak;
        if (self && self.navigationController.topViewController == self)
            [self.navigationController popViewControllerAnimated:YES];
    };
    [(self.presentedViewController ?: self) presentViewController:sheet animated:YES completion:nil];
}
@end
