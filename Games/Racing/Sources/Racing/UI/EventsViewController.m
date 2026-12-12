#import "../Racing.h"

@implementation TrackMaps
+ (TrackPath *)path:(TrackDefinition *)definition {
    static NSMutableDictionary<NSNumber *, TrackPath *> *paths;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ paths = [NSMutableDictionary dictionary]; });
    TrackPath *path = paths[@(definition.seed)];
    if (!path) {
        path = [[TrackPath alloc] initWithDefinition:definition spacing:8];
        paths[@(definition.seed)] = path;
    }
    return path;
}
+ (TrackDefinition *)definition:(NSInteger)track {
    NSInteger index = track - (NSInteger)TrackLibrary.all.count;
    if (index >= 0 && index < (NSInteger)TrackLibrary.career.count) return TrackLibrary.career[index];
    return TrackLibrary.all[MAX(0, track) % TrackLibrary.all.count];
}
+ (TrackMapView *)map:(NSInteger)track size:(CGFloat)size {
    TrackDefinition *definition = [self definition:track];
    TrackMapView *map = [TrackMapView new];
    map.lineColor = [UI color:definition.theme.neonA];
    [map setTrack:[self path:definition] every:2];
    [map.widthAnchor constraintEqualToConstant:size].active = YES;
    [map.heightAnchor constraintEqualToConstant:size].active = YES;
    return map;
}
@end
@implementation RaceLauncher
+ (NSString *)lockReason:(CircuitEvent *)event {
    return event.previous && ![Profile.shared hasWonID:event.previous] ? @"WIN THE PREVIOUS RACE" : nil;
}
+ (void)circuit:(CircuitEvent *)event car:(OwnedCar *)car from:(UIViewController *)controller {
    UIWindow *window = controller.viewIfLoaded.window;
    if ([self lockReason:event] || !window) return;
    Profile *profile = Profile.shared;
    RaceConfig *config = [[RaceConfig alloc] initWithDefinition:[TrackMaps definition:event.track]
                                                         player:car.design
                                                          event:event];
    config.assist = profile.assist;
    config.playerBoostMultiplier = car.loadout.soloBoostMultiplier;
    config.playerName = profile.driver;
    GameViewController *game = [[GameViewController alloc] initWithConfig:config];
    game.careerStory = event.story;
    game.onFinish = ^NSArray<ResultLine *> *(RaceResult *result) {
        ProfilePrize prize = [profile recordEvent:event position:result.position];
        NSString *title = result.position <= 3
                              ? [NSString stringWithFormat:@"%@ PLACE PRIZE", [UI ordinal:result.position]]
                              : @"FINISH PRIZE";
        NSMutableArray *lines = [NSMutableArray
            arrayWithObject:[[ResultLine alloc] initWithTitle:title
                                                        value:EconomyCredits(prize.prize)
                                                        color:prize.prize > 0 ? UI.amber : UI.dim]];
        if (prize.bonus > 0)
            [lines addObject:[[ResultLine alloc] initWithTitle:@"FIRST WIN BONUS"
                                                         value:EconomyCredits(prize.bonus)
                                                         color:UI.green]];
        [lines addObject:[[ResultLine alloc] initWithTitle:@"BALANCE"
                                                     value:EconomyCredits(profile.credits)
                                                     color:UIColor.whiteColor]];
        return lines;
    };
    game.allowsRetry = YES;
    [game startIn:window];
    // A missing controller on Apple TV can leave the player at the menu.
    if (window.rootViewController == game) [profile markRaceStarted];
}
+ (void)street:(Challenger *)challenger car:(OwnedCar *)car from:(UIViewController *)controller {
    UIWindow *window = controller.viewIfLoaded.window;
    if (!window) return;
    Profile *profile = Profile.shared;
    RaceConfig *config = [[RaceConfig alloc]
        initWithDefinition:[TrackMaps definition:challenger.track]
                    player:car.design
                    rivals:@[ [[Entrant alloc] initWithName:challenger.driver design:challenger.design] ]];
    config.isStreetRace = YES;
    config.laps = 2;
    config.difficulty = challenger.isKing ? 2 : 1;
    config.assist = profile.assist;
    config.playerBoostMultiplier = car.loadout.soloBoostMultiplier;
    config.playerName = profile.driver;
    GameViewController *game = [[GameViewController alloc] initWithConfig:config];
    game.onFinish = ^NSArray<ResultLine *> *(RaceResult *result) {
        NSInteger prize = [profile recordChallenger:challenger won:result.position == 1];
        return @[
            [[ResultLine alloc] initWithTitle:@"PRIZE"
                                        value:EconomyCredits(prize)
                                        color:prize > 0 ? UI.amber : UI.dim],
            [[ResultLine alloc] initWithTitle:@"BALANCE"
                                        value:EconomyCredits(profile.credits)
                                        color:UIColor.whiteColor]
        ];
    };
    [game startIn:window];
}
@end

@interface EventCard : RaceFocusButton
@property(nonatomic, copy) void (^onTap)(void);
- (instancetype)initWithEvent:(CircuitEvent *)event;
@end
@implementation EventCard
- (instancetype)initWithEvent:(CircuitEvent *)event {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.translatesAutoresizingMaskIntoConstraints = NO;
    self.backgroundColor = UI.card;
    self.layer.cornerRadius = 16;
    self.layer.cornerCurve = kCACornerCurveContinuous;
    self.layer.borderWidth = 1;
    self.layer.borderColor = UI.hairline.CGColor;
    TrackMapView *map = [TrackMaps map:event.track size:62];
    UILabel *name = [UI label:event.name
                         font:[UI font:15 weight:UIFontWeightBlack wide:YES]
                        color:UIColor.whiteColor
                        align:NSTextAlignmentLeft];
    UILabel *place =
        [UI caps:[NSString stringWithFormat:@"%@  ·  %ld LAPS",
                                            [TrackMaps definition:event.track].name.uppercaseString,
                                            (long)event.laps]
             size:9
            color:UI.faint];
    UILabel *entry = [UI caps:@"FREE ENTRY" size:9 color:UI.dim];
    UIStackView *text = [UI stack:@[ name, place, entry ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:3
                        alignment:UIStackViewAlignmentFill];
    UILabel *prizeLabel = [UI caps:@"1ST" size:9 color:UI.faint];
    prizeLabel.textAlignment = NSTextAlignmentRight;
    UILabel *prize = [UI label:EconomyCredits(event.purse)
                          font:[UI digits:15 weight:UIFontWeightHeavy]
                         color:UI.amber
                         align:NSTextAlignmentRight];
    UIStackView *right = [UI stack:@[ prizeLabel, prize ]
                              axis:UILayoutConstraintAxisVertical
                           spacing:2
                         alignment:UIStackViewAlignmentTrailing];
    [right setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [prize setContentCompressionResistancePriority:UILayoutPriorityRequired
                                           forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *row = [UI stack:@[ map, text, right ]
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:12
                       alignment:UIStackViewAlignmentCenter];
    row.userInteractionEnabled = NO;
    [self addSubview:row];
    [NSLayoutConstraint activateConstraints:@[
        [row.topAnchor constraintEqualToAnchor:self.topAnchor constant:10],
        [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10],
        [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:10],
        [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-14]
    ]];
    NSString *status = [RaceLauncher lockReason:event];
    NSString *symbol = nil;
    UIColor *color = nil;
    if (status) {
        symbol = @"lock.fill";
        color = UI.faint;
        self.alpha = 0.65;
    } else if ([Profile.shared hasWon:event]) {
        status = @"WON";
        symbol = @"checkmark.seal.fill";
        color = UI.green;
    }
    if (status) {
        UIImageView *icon = [[UIImageView alloc] initWithImage:[UI symbol:symbol
                                                                     size:10
                                                                   weight:UIImageSymbolWeightBold]];
        icon.tintColor = color;
        UIStackView *chip = [UI stack:@[ icon, [UI caps:status size:8 color:color] ]
                                 axis:UILayoutConstraintAxisHorizontal
                              spacing:4
                            alignment:UIStackViewAlignmentCenter];
        chip.userInteractionEnabled = NO;
        [self addSubview:chip];
        [NSLayoutConstraint activateConstraints:@[
            [chip.topAnchor constraintEqualToAnchor:self.topAnchor constant:8],
            [chip.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12]
        ]];
        prizeLabel.hidden = YES;
    }
    self.isAccessibilityElement = YES;
    self.accessibilityTraits = UIAccessibilityTraitButton;
    self.accessibilityLabel =
        [NSString stringWithFormat:@"%@, %@, first prize %ld credits", event.name,
                                   [TrackMaps definition:event.track].name, (long)event.purse];
    self.accessibilityValue = status;
    __weak typeof(self) weak = self;
    [self addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
              [UI haptic:RaceFeedbackStyleLight intensity:nil];
              if (weak.onTap) weak.onTap();
          }]
        forControlEvents:RacePrimaryAction];
    return self;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12
                     animations:^{
                         self.transform =
                             highlighted ? CGAffineTransformMakeScale(0.98, 0.98) : CGAffineTransformIdentity;
                     }];
}
@end

@interface ChallengeCard : CardView
@property(nonatomic, copy) void (^onRace)(void);
- (instancetype)initWithChallenger:(Challenger *)challenger profile:(Profile *)profile;
@end
@implementation ChallengeCard
- (instancetype)initWithChallenger:(Challenger *)challenger profile:(Profile *)profile {
    if (!(self = [super initWithRaised:NO])) return nil;
    if (challenger.isKing) self.layer.borderColor = [UI.amber colorWithAlphaComponent:0.6].CGColor;
    CarDesign *design = challenger.design;
    UILabel *driver = [UI label:challenger.driver
                           font:[UI font:18 weight:UIFontWeightBlack wide:YES]
                          color:challenger.isKing ? UI.amber : UIColor.whiteColor
                          align:NSTextAlignmentLeft];
    ClassBadge *badge = [ClassBadge new];
    [badge set:design.spec];
    [badge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *head = [UI stack:@[ driver, badge ]
                             axis:UILayoutConstraintAxisHorizontal
                          spacing:8
                        alignment:UIStackViewAlignmentCenter];
    UILabel *car =
        [UI caps:[NSString stringWithFormat:@"%@  ·  %@  ·  %@", design.name, design.className,
                                            [TrackMaps definition:challenger.track].name.uppercaseString]
             size:9
            color:[UI color:design.glow]];
    NSArray *mine = profile.selectedCar.design.spec.ratings;
    NSMutableArray *columns = [NSMutableArray array];
    [CarSpec.statNames enumerateObjectsUsingBlock:^(NSString *name, NSUInteger i, BOOL *stop) {
        NSInteger diff = lroundf((design.spec.ratings[i].floatValue - [mine[i] floatValue]) * 100);
        UILabel *label = [UI caps:[name substringToIndex:MIN(name.length, 5)] size:8 color:UI.faint];
        label.textAlignment = NSTextAlignmentCenter;
        NSString *string =
            diff == 0 ? @"=" : [NSString stringWithFormat:diff > 0 ? @"+%ld" : @"%ld", (long)diff];
        UILabel *value = [UI label:string
                              font:[UI digits:13 weight:UIFontWeightBold]
                             color:diff > 0   ? UI.magenta
                                   : diff < 0 ? UI.green
                                              : UI.dim
                             align:NSTextAlignmentCenter];
        [columns addObject:[UI stack:@[ value, label ]
                                    axis:UILayoutConstraintAxisVertical
                                 spacing:1
                               alignment:UIStackViewAlignmentFill]];
    }];
    UIStackView *compare = [UI stack:columns
                                axis:UILayoutConstraintAxisHorizontal
                             spacing:4
                           alignment:UIStackViewAlignmentFill];
    compare.distribution = UIStackViewDistributionFillEqually;
    UILabel *compareTitle = [UI caps:@"THEIR CAR VS YOURS" size:8 color:UI.faint];
    UILabel *prize =
        [UI caps:[NSString stringWithFormat:@"WIN %@  ·  FREE ENTRY", EconomyCredits(challenger.victoryPrize)]
             size:10
            color:UI.amber];
    GlowButton *race = [[GlowButton alloc] initWithTitle:@"RACE" tint:UI.cyan filled:YES size:14];
    [race.heightAnchor constraintEqualToConstant:46].active = YES;
    __weak typeof(self) weak = self;
    race.onTap = ^{
        if (weak.onRace) weak.onRace();
    };
    UIStackView *stack = [UI stack:@[ head, car, compareTitle, compare, prize, race ]
                              axis:UILayoutConstraintAxisVertical
                           spacing:8
                         alignment:UIStackViewAlignmentFill];
    [stack setCustomSpacing:2 afterView:head];
    [stack setCustomSpacing:14 afterView:car];
    [stack setCustomSpacing:4 afterView:compareTitle];
    [stack setCustomSpacing:14 afterView:compare];
    [self fillWith:stack inset:16];
    return self;
}
@end

// The final step owns its car choice. Back never changes the player's garage selection.
@interface StartingGridController : ScreenController
- (instancetype)initWithEvent:(CircuitEvent *)event rival:(Challenger *)rival;
@end
@implementation StartingGridController {
    CircuitEvent *_event;
    Challenger *_rival;
    NSArray<OwnedCar *> *_cars;
    NSInteger _index;
    ShowroomView *_showroom;
    UILabel *_carName;
    ClassBadge *_badge;
    StatBars *_stats;
    GlowButton *_previous, *_next;
}
- (instancetype)initWithEvent:(CircuitEvent *)event rival:(Challenger *)rival {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _event = event;
        _rival = rival;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    _cars = Profile.shared.cars;
    _index = MIN(MAX(0, Profile.shared.selectedIndex), (NSInteger)_cars.count - 1);
    _showroom = [[ShowroomView alloc] initWithShowsStudio:YES];
    _carName = [UI label:@"" font:[UI font:24 weight:UIFontWeightBlack wide:YES]
                  color:UIColor.whiteColor align:NSTextAlignmentCenter];
    _badge = [ClassBadge new];
    _stats = [[StatBars alloc] initWithCompact:YES showsComparison:NO];
    NSMutableArray<CarDesign *> *designs = [NSMutableArray new];
    for (OwnedCar *car in _cars) [designs addObject:car.design];
    [_showroom setCars:designs selected:MAX(0, _index)];
    __weak typeof(self) weak = self;
    _showroom.onIndexChange = ^(NSInteger index) { [weak showCar:index]; };
    _previous = [[GlowButton alloc] initWithTitle:@"‹  Previous" tint:UI.cyan filled:NO size:13];
    _next = [[GlowButton alloc] initWithTitle:@"Next  ›" tint:UI.cyan filled:NO size:13];
    _previous.accessibilityLabel = @"Previous car";
    _next.accessibilityLabel = @"Next car";
    _previous.onTap = ^{ [weak stepCar:-1]; };
    _next.onTap = ^{ [weak stepCar:1]; };
    UIStackView *buttons = [UI stack:@[_previous, _next] axis:UILayoutConstraintAxisHorizontal
                             spacing:8 alignment:UIStackViewAlignmentFill];
    buttons.distribution = UIStackViewDistributionFillEqually;
    [buttons.heightAnchor constraintEqualToConstant:40].active = YES;
    buttons.hidden = _cars.count < 2;
    NSString *name = _event ? _event.name : _rival.driver;
    NSInteger laps = _event ? _event.laps : 2;
    NSInteger track = _event ? _event.track : _rival.track;
    UILabel *details = [UI body:[NSString stringWithFormat:@"%@  ·  %ld LAPS",
                             [TrackMaps definition:track].name.uppercaseString, (long)laps]
                           size:13 color:UI.cyan];
    details.textAlignment = NSTextAlignmentCenter;
    UIStackView *info = [UI stack:@[[UI caps:@"YOUR CAR" size:11 color:UI.cyan], _carName, _badge,
                                      _stats, details, buttons]
                            axis:UILayoutConstraintAxisVertical spacing:10 alignment:UIStackViewAlignmentFill];
    CardView *card = [[CardView alloc] initWithRaised:NO];
    [card fillWith:info inset:14];
    [self show:@"starting-grid"
        values:@{@"event": name ?: @"", @"canRace": @(_cars.count > 0)}
         views:@{@"showroom": _showroom, @"car": [UI scrollColumn:card centered:YES]}];
    [self showCar:_index];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    _showroom.playing = YES;
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    _showroom.playing = NO;
}
- (void)showCar:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)_cars.count) return;
    _index = index;
    CarDesign *design = _cars[index].design;
    _carName.text = design.name;
    [_badge set:design.spec];
    [_stats set:design.spec.ratings preview:nil comparison:nil tint:[UI color:design.primary] animated:NO];
}
- (void)stepCar:(NSInteger)direction {
    NSInteger count = _cars.count;
    if (count < 2) return;
    NSInteger index = (_index + count + direction) % count;
    [self showCar:index];
    [_showroom scrollTo:index animated:NO];
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if (![action isEqualToString:@"race"]) { [super screen:screen perform:action]; return; }
    if (_index < 0 || _index >= (NSInteger)_cars.count || self.transitionCoordinator) return;
    OwnedCar *car = _cars[_index];
    if (_event) [RaceLauncher circuit:_event car:car from:self];
    else if (_rival) [RaceLauncher street:_rival car:car from:self];
}
@end

@interface CareerBriefingController : ScreenController
- (instancetype)initWithEvent:(CircuitEvent *)event;
@end

@implementation CareerBriefingController {
    CircuitEvent *_event;
}
- (instancetype)initWithEvent:(CircuitEvent *)event {
    if ((self = [super initWithNibName:nil bundle:nil])) _event = event;
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    CircuitEvent *event = _event;
    NSString *problem = [RaceLauncher lockReason:event];
    TrackPath *path = [TrackMaps path:[TrackMaps definition:event.track]];
    UILabel *place =
        [UI caps:[NSString stringWithFormat:@"%@  ·  %ld LAPS  ·  %.1f KM",
                                            [TrackMaps definition:event.track].name.uppercaseString,
                                            (long)event.laps, path.totalLength / 1000]
             size:10
            color:UI.cyan];
    TrackMapView *map = [TrackMaps map:event.track size:120];
    UIStackView *mapRow = [UI stack:@[ [UIView new], map, [UIView new] ]
                               axis:UILayoutConstraintAxisHorizontal
                            spacing:8
                          alignment:UIStackViewAlignmentCenter];
    mapRow.distribution = UIStackViewDistributionEqualCentering;
    NSMutableArray *cards = [NSMutableArray array];
    for (NSInteger p = 1; p <= 3; p++) {
        CardView *card = [[CardView alloc] initWithRaised:NO];
        UILabel *label = [UI caps:[UI ordinal:p] size:10 color:p == 1 ? UI.amber : UI.dim];
        label.textAlignment = NSTextAlignmentCenter;
        UILabel *value = [UI label:EconomyCredits([event payoutPosition:p])
                              font:[UI digits:15 weight:UIFontWeightHeavy]
                             color:p == 1 ? UI.amber : UIColor.whiteColor
                             align:NSTextAlignmentCenter];
        [card fillWith:[UI stack:@[ label, value ]
                                axis:UILayoutConstraintAxisVertical
                             spacing:4
                           alignment:UIStackViewAlignmentFill]
                 inset:10];
        [cards addObject:card];
    }
    UIStackView *payouts = [UI stack:cards
                                axis:UILayoutConstraintAxisHorizontal
                             spacing:8
                           alignment:UIStackViewAlignmentFill];
    payouts.distribution = UIStackViewDistributionFillEqually;
    NSMutableArray<UIView *> *briefing = [NSMutableArray array];
    if (problem) {
        [briefing addObject:[UI body:@"Win the previous race to unlock this briefing." size:15 color:UI.dim]];
    } else {
        for (CareerLine *line in event.story.briefing)
            [briefing addObject:[[CareerDialogueView alloc] initWithLine:line compact:NO]];
        NSMutableArray<NSString *> *names = [NSMutableArray array];
        for (EventRival *rival in event.rivals) [names addObject:rival.driver];
        [briefing addObject:[UI caps:@"STARTING GRID" size:11 color:UI.cyan]];
        [briefing addObject:[UI body:[names componentsJoinedByString:@"  ·  "] size:13 color:UI.dim]];
    }
    NSMutableArray<UIView *> *details = [NSMutableArray arrayWithArray:@[place, mapRow, payouts]];
    if (![Profile.shared hasWon:event])
        [details addObject:[UI body:[NSString stringWithFormat:@"First win bonus  %@",
                                                         EconomyCredits(EconomyRound((float)event.purse * 0.5f))]
                                     size:13 color:UI.dim]];
    place.numberOfLines = 0;
    [self show:@"briefing"
        values:@{@"title": event.name, @"kicker": problem ?: @"CAREER  ·  FREE ENTRY", @"canContinue": @(!problem)}
         views:@{
            @"dialogue": [UI scrollColumn:[UI stack:briefing axis:UILayoutConstraintAxisVertical
                                           spacing:9 alignment:UIStackViewAlignmentFill] centered:NO],
            @"circuit": [UI scrollColumn:[UI stack:details axis:UILayoutConstraintAxisVertical
                                          spacing:10 alignment:UIStackViewAlignmentFill] centered:NO]
         }];
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if (![action isEqualToString:@"next"]) { [super screen:screen perform:action]; return; }
    if ([RaceLauncher lockReason:_event] || self.transitionCoordinator) return;
    [self.navigationController pushViewController:[[StartingGridController alloc] initWithEvent:_event rival:nil]
                                         animated:YES];
}
@end

@interface EventsViewController ()
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) SegmentSwitch *switcher;
@property(nonatomic, strong) UIScrollView *scroll;
@property(nonatomic, strong) UIStackView *content;
@property(nonatomic, strong) UILabel *carName;
@property(nonatomic, strong) ClassBadge *carBadge;
@property(nonatomic, strong) CircuitEvent *recommendedEvent;
@property(nonatomic, strong) Challenger *recommendedRival;
@end
@implementation EventsViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.profile = Profile.shared;
    self.switcher = [[SegmentSwitch alloc] initWithTitles:@[ @"CAMPAIGN", @"QUICK RACE" ]];
    self.content = [UI stack:@[]
                        axis:UILayoutConstraintAxisVertical
                     spacing:12
                   alignment:UIStackViewAlignmentFill];
    self.carName = [UI label:@""
                        font:[UI font:14 weight:UIFontWeightBlack wide:YES]
                       color:UIColor.whiteColor
                       align:NSTextAlignmentLeft];
    self.carBadge = [ClassBadge new];
    [self buildLayout];
    __weak typeof(self) weak = self;
    self.switcher.onChange = ^(NSInteger i) { [weak reload:YES]; };
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(changed)
                                               name:ProfileDidChange
                                             object:nil];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reload:NO];
}
- (void)changed {
    if (self.viewIfLoaded.window && !self.presentedViewController) [self reload:NO];
}
- (void)buildLayout {
    CardView *strip = [[CardView alloc] initWithRaised:NO];
    UILabel *label = [UI caps:@"RACING IN" size:9 color:UI.faint];
    UIStackView *text = [UI stack:@[ label, self.carName ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:1
                        alignment:UIStackViewAlignmentFill];
    UIButton *change = RaceMakeButton(UIButtonTypeSystem);
    [change setTitle:@"CHANGE" forState:UIControlStateNormal];
    change.titleLabel.font = [UI font:11 weight:UIFontWeightBlack wide:YES];
    change.tintColor = UI.cyan;
    __weak typeof(self) weak = self;
    [change addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
                [weak.navigationController popViewControllerAnimated:YES];
            }]
        forControlEvents:RacePrimaryAction];
    UIStackView *row = [UI stack:@[ text, self.carBadge, change ]
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:10
                       alignment:UIStackViewAlignmentCenter];
    [self.carBadge setContentHuggingPriority:UILayoutPriorityRequired
                                     forAxis:UILayoutConstraintAxisHorizontal];
    [change setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    [strip fillWith:row inset:12];
    self.scroll = [UI scrollColumn:self.content centered:NO];
    UIView *selection = [UI scrollColumn:[UI stack:@[ self.switcher, strip ]
                                                  axis:UILayoutConstraintAxisVertical
                                               spacing:10
                                             alignment:UIStackViewAlignmentFill]
                                centered:NO];
    [self show:@"race" values:@{} views:@{@"selection" : selection, @"events" : self.scroll}];
}
- (void)reload:(BOOL)animated {
    CarDesign *car = self.profile.selectedCar.design;
    self.carName.text = car.name;
    [self.carBadge set:car.spec];
    self.recommendedEvent = nil;
    self.recommendedRival = nil;
    for (UIView *view in self.content.arrangedSubviews) [view removeFromSuperview];
    if (self.switcher.selectedIndex == 0)
        [self buildCircuit];
    else
        [self buildStreet];
    NSMutableDictionary *values = [self.screen.values mutableCopy];
    values[@"canContinue"] = @(self.recommendedEvent != nil || self.recommendedRival != nil);
    self.screen.values = values;
    if (animated) {
        self.content.alpha = 0;
        self.content.transform =
            CGAffineTransformMakeTranslation(self.switcher.selectedIndex == 0 ? -24 : 24, 0);
        [UIView animateWithDuration:0.3
                              delay:0
             usingSpringWithDamping:0.9
              initialSpringVelocity:0
                            options:0
                         animations:^{
                             self.content.alpha = 1;
                             self.content.transform = CGAffineTransformIdentity;
                         }
                         completion:nil];
        [self.scroll setContentOffset:CGPointZero animated:NO];
    }
}
- (void)buildCircuit {
    NSURL *url = [NSBundle.mainBundle URLForResource:@"MaraVoss" withExtension:@"jpg" subdirectory:@"Story"];
    UIImageView *story =
        [[UIImageView alloc] initWithImage:url ? [UIImage imageWithContentsOfFile:url.path] : nil];
    story.contentMode = UIViewContentModeScaleAspectFill;
    story.clipsToBounds = YES;
    [story.heightAnchor constraintEqualToConstant:134].active = YES;
    story.accessibilityLabel = @"Mara Voss in her workshop";
    story.isAccessibilityElement = YES;
    if (self.recommendedEvent) {
        CircuitEvent *event = self.recommendedEvent;
        [self.content addArrangedSubview:[UI body:[NSString stringWithFormat:@"Up next: %@", event.name]
                                              size:16 color:UI.cyan]];
    }
    [self.content addArrangedSubview:story];
    CircuitEvent *lastUnlocked = nil;
    for (CircuitEvent *event in Events.all) {
        if ([RaceLauncher lockReason:event]) continue;
        lastUnlocked = event;
        if (![self.profile hasWon:event]) { self.recommendedEvent = event; break; }
    }
    if (!self.recommendedEvent) self.recommendedEvent = lastUnlocked;
    NSArray *tiers = @[ @(CarClassC), @(CarClassB), @(CarClassA), @(CarClassS) ];
    for (NSUInteger chapter = 0; chapter < tiers.count; chapter++) {
        CarClass tier = [tiers[chapter] integerValue];
        UIStackView *header = [UI stack:@[]
                                   axis:UILayoutConstraintAxisHorizontal
                                spacing:8
                              alignment:UIStackViewAlignmentCenter];
        ClassBadge *badge = [ClassBadge new];
        [badge setClass:tier text:@"CLASS"];
        [header addArrangedSubview:badge];
        EventChapter *storyChapter = chapter < Events.chapters.count ? Events.chapters[chapter] : nil;
        if (storyChapter.title.length)
            [header addArrangedSubview:[UI caps:storyChapter.title size:10 color:UI.faint]];
        [header addArrangedSubview:[UIView new]];
        [self.content addArrangedSubview:header];
        if (storyChapter.briefing.length)
            [self.content addArrangedSubview:[UI body:storyChapter.briefing size:13 color:UI.dim]];
        for (CircuitEvent *event in Events.all)
            if (event.carClass == tier) {
                EventCard *card = [[EventCard alloc] initWithEvent:event];
                __weak typeof(self) weak = self;
                card.onTap = ^{ [weak openEvent:event]; };
                [self.content addArrangedSubview:card];
            }
        [self.content setCustomSpacing:26 afterView:self.content.arrangedSubviews.lastObject];
    }
}
- (void)openEvent:(CircuitEvent *)event {
    if (self.transitionCoordinator) return;
    [self.navigationController pushViewController:[[CareerBriefingController alloc] initWithEvent:event]
                                         animated:YES];
}
- (void)buildStreet {
    UILabel *intro =
        [UI body:@"Night rivals. One on one, two laps, free entry. The board changes after every street race."
             size:13
            color:UI.dim];
    [self.content addArrangedSubview:intro];
    [self.content setCustomSpacing:16 afterView:intro];
    __weak typeof(self) weak = self;
    NSArray<Challenger *> *rivals = [Street boardRound:self.profile.streetRound
                                        playerIndex:self.profile.selectedCar.design.spec.index];
    self.recommendedRival = rivals.firstObject;
    if (self.recommendedRival)
        [self.content addArrangedSubview:[UI body:[NSString stringWithFormat:@"Up next: %@", self.recommendedRival.driver]
                                              size:16 color:UI.cyan]];
    for (Challenger *challenger in rivals) {
        ChallengeCard *card = [[ChallengeCard alloc] initWithChallenger:challenger profile:self.profile];
        card.onRace = ^{ [weak confirmStreet:challenger]; };
        [self.content addArrangedSubview:card];
    }
    UILabel *kingHeader = [UI caps:@"THE KING" size:10 color:UI.amber];
    [self.content setCustomSpacing:26 afterView:self.content.arrangedSubviews.lastObject];
    [self.content addArrangedSubview:kingHeader];
    if (self.profile.kingBeaten)
        [self.content addArrangedSubview:[UI body:@"You beat the King. The crown is yours."
                                              size:13
                                             color:UI.dim]];
    else if (self.profile.wins < StreetWinsForKing) {
        CardView *card = [[CardView alloc] initWithRaised:NO];
        UIImageView *lock = [[UIImageView alloc] initWithImage:[UI symbol:@"lock.fill"
                                                                     size:16
                                                                   weight:UIImageSymbolWeightBold]];
        lock.tintColor = UI.amber;
        UILabel *text =
            [UI body:[NSString stringWithFormat:@"The King only races drivers with %ld wins. You have %ld.",
                                                (long)StreetWinsForKing, (long)self.profile.wins]
                 size:13
                color:UI.dim];
        [card fillWith:[UI stack:@[ lock, text ]
                                axis:UILayoutConstraintAxisHorizontal
                             spacing:12
                           alignment:UIStackViewAlignmentCenter]
                 inset:16];
        [self.content addArrangedSubview:card];
    } else {
        ChallengeCard *card = [[ChallengeCard alloc] initWithChallenger:Street.king profile:self.profile];
        card.onRace = ^{ [weak confirmStreet:Street.king]; };
        [self.content addArrangedSubview:card];
    }
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if (![action isEqualToString:@"next"]) { [super screen:screen perform:action]; return; }
    if (self.transitionCoordinator) return;
    if (self.recommendedEvent) [self openEvent:self.recommendedEvent];
    else if (self.recommendedRival) [self confirmStreet:self.recommendedRival];
}
- (void)confirmStreet:(Challenger *)challenger {
    if (self.transitionCoordinator) return;
    [self.navigationController pushViewController:[[StartingGridController alloc] initWithEvent:nil rival:challenger]
                                         animated:YES];
}
@end
