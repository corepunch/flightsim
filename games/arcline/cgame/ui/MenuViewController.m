#import "../Racing.h"

@interface MenuViewController ()
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) ShowroomView *showroom;
@property(nonatomic, strong) ClassBadge *badge;
@property(nonatomic, strong) UILabel *carName, *carLine;
@property(nonatomic, strong) PageDots *dots;
@property(nonatomic, strong) StatBars *stats;
@property(nonatomic, copy) NSArray<OwnedCar *> *shown;
@property(nonatomic) BOOL didAutostart;
@end

@implementation MenuViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.profile = Profile.shared;
    self.shown = @[];
    self.showroom = [[ShowroomView alloc] initWithShowsStudio:NO];
    self.badge = [ClassBadge new];
    self.carName = [UI label:@""
                        font:[UI font:26 weight:UIFontWeightBlack wide:YES]
                       color:UIColor.whiteColor
                       align:NSTextAlignmentLeft];
    self.carLine = [UI caps:@"" size:10 color:UI.cyan];
    self.dots = [PageDots new];
    self.stats = [[StatBars alloc] initWithCompact:YES showsComparison:NO];
    [self buildLayout];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(profileChanged)
                                               name:ProfileDidChange
                                             object:nil];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.showroom.playing = YES;
    [self refreshCars];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    self.showroom.playing = NO;
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self autostartIfAsked];
}
- (void)buildLayout {
    UIImageView *backdrop = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"PitLane"]];
    backdrop.frame = self.view.bounds;
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    backdrop.contentMode = UIViewContentModeScaleAspectFill;
    backdrop.clipsToBounds = YES;
    [self.view addSubview:backdrop];
    UIStackView *nameRow = [UI stack:@[ self.badge, self.carName ]
                                axis:UILayoutConstraintAxisHorizontal
                             spacing:10
                           alignment:UIStackViewAlignmentCenter];
    [self.badge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [self.badge setContentCompressionResistancePriority:UILayoutPriorityRequired
                                                forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *info = [UI stack:@[ self.carLine, nameRow, self.stats ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:6
                        alignment:UIStackViewAlignmentFill];
    [info setCustomSpacing:14 afterView:nameRow];
    info.backgroundColor = UI.panel;
    info.layer.cornerRadius = 10;
    info.layoutMarginsRelativeArrangement = YES;
    info.directionalLayoutMargins = NSDirectionalEdgeInsetsMake(6, 14, 6, 14);
    UIStackView *preview = [UI stack:@[ self.showroom, self.dots, info ]
                                axis:UILayoutConstraintAxisVertical
                             spacing:4
                           alignment:UIStackViewAlignmentFill];
    self.carName.adjustsFontSizeToFitWidth = YES;
    self.carName.minimumScaleFactor = 0.65;
    __weak typeof(self) weak = self;
    self.showroom.onIndexChange = ^(NSInteger i) { [weak showInfo:i animated:YES]; };
    self.showroom.onSettle = ^(NSInteger i) {
        typeof(self) self = weak;
        if (i >= 0 && i < (NSInteger)self.shown.count) [self.profile select:self.shown[i].id];
    };
    [self show:@"home"
        values:@{@"destinations" : self.destinations, @"selected" : @0, @"toolbarActions" : @(!TARGET_OS_TV)}
         views:@{@"showroom" : preview}];
}
- (NSArray<ScreenMenuItem *> *)destinations {
    return @[
        [[ScreenMenuItem alloc] initWithID:@"race"
                                     title:self.profile.hasStartedRace ? @"CONTINUE" : @"RACE"
                                   enabled:YES],
        [[ScreenMenuItem alloc] initWithID:@"garage" title:@"GARAGE" enabled:YES],
        [[ScreenMenuItem alloc] initWithID:@"shop" title:@"SHOP" enabled:YES],
        [[ScreenMenuItem alloc] initWithID:@"online" title:@"ONLINE" enabled:YES],
#if TARGET_OS_TV
        // Keep every home action on one axis for the Siri Remote and D-pad.
        [[ScreenMenuItem alloc] initWithID:@"credits"
                                     title:[@"CREDITS  " stringByAppendingString:EconomyCredits(self.profile.credits)]
                                   enabled:YES],
        [[ScreenMenuItem alloc] initWithID:@"settings" title:@"SETTINGS" enabled:YES],
#endif
    ];
}
- (UIButton *)defaultActionButton {
    return [self.screen buttonForMenu:@"destinations" index:0];
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if ([action isEqualToString:@"settings"])
        [self presentViewController:[SettingsViewController new] animated:YES completion:nil];
}
- (void)screen:(ScreenTreeView *)screen choose:(NSInteger)index of:(NSString *)identifier {
    NSArray<ScreenMenuItem *> *items = self.destinations;
    if (index < 0 || index >= (NSInteger)items.count) return;
    NSString *choice = [items[index] id];
#if TARGET_OS_TV
    if ([choice isEqualToString:@"credits"]) {
        [self showCredits];
        return;
    }
    if ([choice isEqualToString:@"settings"]) {
        [self screen:screen perform:choice];
        return;
    }
#endif
    if ([choice isEqualToString:@"race"] && !self.profile.hasStartedRace && Events.all.count && self.profile.selectedCar) {
        [RaceLauncher circuit:Events.all.firstObject car:self.profile.selectedCar from:self];
        return;
    }
    UIViewController *next = [choice isEqualToString:@"race"]     ? [EventsViewController new]
                             : [choice isEqualToString:@"garage"] ? [TuneViewController new]
                             : [choice isEqualToString:@"shop"]   ? [DealerViewController new]
                                                                  : [OnlineViewController new];
    [self.navigationController pushViewController:next animated:YES];
}
- (void)profileChanged {
    if (self.viewIfLoaded.window) [self refreshCars];
}
- (void)refreshCars {
    NSArray<OwnedCar *> *cars = self.profile.cars;
    BOOL sameSet = cars.count == self.shown.count;
    if (sameSet)
        for (NSUInteger i = 0; i < cars.count; i++)
            if (![cars[i].id isEqual:self.shown[i].id]) {
                sameSet = NO;
                break;
            }
    if (!sameSet) {
        NSMutableArray *designs = [NSMutableArray array];
        for (OwnedCar *car in cars) [designs addObject:car.design];
        [self.showroom setCars:designs selected:self.profile.selectedIndex];
    } else {
        for (NSUInteger i = 0; i < cars.count; i++)
            if (![[cars[i].loadout encoded] isEqual:[self.shown[i].loadout encoded]])
                [self.showroom update:cars[i].design at:i];
    }
    NSMutableArray *snapshots = [NSMutableArray array];
    for (OwnedCar *car in cars) [snapshots addObject:[car copy]];
    self.shown = snapshots;
    if (self.showroom.index != self.profile.selectedIndex)
        [self.showroom scrollTo:self.profile.selectedIndex animated:NO];
    [self showInfo:self.showroom.index animated:NO];
    NSMutableDictionary *values = [self.screen.values mutableCopy];
    values[@"destinations"] = self.destinations;
    values[@"record"] = [NSString
        stringWithFormat:@"%ld WINS  ·  %ld RACES", (long)self.profile.wins, (long)self.profile.races];
    self.screen.values = values;
}
- (void)showInfo:(NSInteger)i animated:(BOOL)animated {
    if (i < 0 || i >= (NSInteger)self.shown.count) return;
    OwnedCar *car = self.shown[i];
    CarDesign *design = car.design;
    self.carName.text = design.name;
    NSInteger upgrades = 0;
    for (NSNumber *n in car.loadout.upgrades) upgrades += n.integerValue;
    NSString *line = design.className;
    if (upgrades > 0) line = [line stringByAppendingFormat:@"  ·  +%ld UPGRADES", (long)upgrades];
    self.carLine.attributedText = [[NSAttributedString alloc] initWithString:line
                                                                  attributes:@{NSKernAttributeName : @1.4}];
    self.carLine.textColor = [UI color:design.glow];
    [self.badge set:design.spec];
    [self.stats set:design.spec.ratings preview:nil comparison:nil tint:[UI color:design.primary] animated:animated];
    [self.dots setCount:self.shown.count current:i];
    self.dots.hidden = self.shown.count < 2;
}
- (void)autostartIfAsked {
    if (self.didAutostart) return;
    self.didAutostart = YES;
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSInteger grant = [defaults integerForKey:@"grant"];
    if (grant > 0) [self.profile earn:grant];
    NSString *screen = [defaults stringForKey:@"screen"];
    UIViewController *next = nil;
    if ([screen isEqualToString:@"race"])
        next = [EventsViewController new];
    else if ([screen isEqualToString:@"garage"] || [screen isEqualToString:@"workshop"])
        next = [TuneViewController new];
    else if ([screen isEqualToString:@"shop"])
        next = [DealerViewController new];
    else if ([screen isEqualToString:@"online"])
        next = [OnlineViewController new];
    else if ([screen isEqualToString:@"settings"])
        [self presentViewController:[SettingsViewController new] animated:NO completion:nil];
    if (next) [self.navigationController pushViewController:next animated:NO];
    if ([defaults boolForKey:@"mpHost"] || [defaults stringForKey:@"mpJoin"] != nil) {
        [self.navigationController pushViewController:[OnlineViewController new] animated:NO];
        return;
    }
    UIWindow *window = self.view.window;
    if (![defaults boolForKey:@"autostart"] || !window) return;
    NSArray<TrackDefinition *> *tracks = TrackLibrary.all;
    TrackDefinition *definition =
        tracks[MIN(MAX([defaults integerForKey:@"track"], 0), (NSInteger)tracks.count - 1)];
    NSInteger seed = [defaults integerForKey:@"seed"];
    if (seed > 0) definition = [TrackLibrary generatedSeed:(uint64_t)seed];
    RaceConfig *config = [[RaceConfig alloc] initWithDefinition:definition
                                                       carIndex:[defaults integerForKey:@"car"]];
#if ARCLINE_LIVE_CAPTURE
    if ([defaults boolForKey:@"captureUseRecipe"]) {
        NSInteger idx = [defaults integerForKey:@"track"] - (NSInteger)tracks.count;
        if (idx >= 0 && idx < (NSInteger)TrackLibrary.career.count && idx < (NSInteger)Events.all.count) {
            CircuitEvent *event = Events.all[idx];
            CarDesign *player = BlueprintDesign(BlueprintMake(1401, 0, .54, CarClassBudget(event.carClass)));
            config = [[RaceConfig alloc] initWithDefinition:TrackLibrary.career[idx] player:player event:event];
        }
    }
#endif
    config.assist = self.profile.assist;
    NSInteger laps = [defaults integerForKey:@"laps"];
    if (laps > 0) config.laps = laps;
    GameViewController *game = [[GameViewController alloc] initWithConfig:config];
    game.autoDrive = [defaults boolForKey:@"autoDrive"];
    GameSceneDebugDriver driver;
    NSString *driverName = [defaults stringForKey:@"driver"];
    if (driverName && GameSceneDebugDriverFromString(driverName, &driver)) game.debugDriver = @(driver);
    [game startIn:window];
}
@end
