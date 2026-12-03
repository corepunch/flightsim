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
+ (void)circuit:(CircuitEvent *)event from:(UIViewController *)controller {
    UIWindow *window = controller.viewIfLoaded.window;
    if ([self lockReason:event] || !window) return;
    Profile *profile = Profile.shared;
    OwnedCar *car = profile.selectedCar;
    NSMutableArray *rivals = [NSMutableArray array];
    for (EventRival *rival in event.rivals)
        [rivals addObject:[[Entrant alloc] initWithName:rival.driver design:rival.design]];
    RaceConfig *config = [[RaceConfig alloc] initWithDefinition:[TrackMaps definition:event.track]
                                                         player:car.design
                                                         rivals:rivals];
    config.laps = event.laps;
    config.difficulty = event.difficulty;
    config.assist = profile.assist;
    config.playerBoostMultiplier = car.loadout.soloBoostMultiplier;
    config.playerName = profile.driver;
    GameViewController *game = [[GameViewController alloc] initWithConfig:config];
    game.onFinish = ^NSArray<ResultLine *> *(RaceResult *result) {
        ProfilePrize prize = [profile recordEvent:event position:result.position];
        NSString *title = result.position <= 3
                              ? [NSString stringWithFormat:@"%@ PLACE PRIZE", [UI ordinal:result.position]]
                              : @"FINISH PRIZE";
        NSMutableArray *lines = [NSMutableArray
            arrayWithObject:[[ResultLine alloc] initWithTitle:title
                                                        value:EconomyCredits(prize.prize)
                                                        color:prize.prize > 0 ? UI.amber : UI.dim]];
        if (result.position == 1 && [event.id isEqualToString:Events.all.lastObject.id])
            [lines addObject:[[ResultLine alloc] initWithTitle:@"MARA VOSS"
                                                         value:@"The workshop is ours."
                                                         color:UI.green]];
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
}
+ (void)street:(Challenger *)challenger from:(UIViewController *)controller {
    UIWindow *window = controller.viewIfLoaded.window;
    if (!window) return;
    Profile *profile = Profile.shared;
    OwnedCar *car = profile.selectedCar;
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

@interface EventCard : UIControl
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
              [UI haptic:UIImpactFeedbackStyleLight intensity:nil];
              if (weak.onTap) weak.onTap();
          }]
        forControlEvents:UIControlEventTouchUpInside];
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

@interface EventsViewController ()
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) SegmentSwitch *switcher;
@property(nonatomic, strong) UIScrollView *scroll;
@property(nonatomic, strong) UIStackView *content;
@property(nonatomic, strong) UILabel *carName;
@property(nonatomic, strong) ClassBadge *carBadge;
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
    UIButton *change = [UIButton buttonWithType:UIButtonTypeSystem];
    [change setTitle:@"CHANGE" forState:UIControlStateNormal];
    change.titleLabel.font = [UI font:11 weight:UIFontWeightBlack wide:YES];
    change.tintColor = UI.cyan;
    __weak typeof(self) weak = self;
    [change addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
                [weak.navigationController popViewControllerAnimated:YES];
            }]
        forControlEvents:UIControlEventTouchUpInside];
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
    for (UIView *view in self.content.arrangedSubviews) [view removeFromSuperview];
    if (self.switcher.selectedIndex == 0)
        [self buildCircuit];
    else
        [self buildStreet];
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
    [self.content addArrangedSubview:story];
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
        [header addArrangedSubview:[UI caps:Events.chapters[chapter].title size:10 color:UI.faint]];
        [header addArrangedSubview:[UIView new]];
        [self.content addArrangedSubview:header];
        [self.content addArrangedSubview:[UI body:Events.chapters[chapter].briefing size:13 color:UI.dim]];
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
    TrackPath *path = [TrackMaps path:[TrackMaps definition:event.track]];
    UILabel *title = [UI label:event.name
                          font:[UI font:24 weight:UIFontWeightBlack wide:YES]
                         color:UIColor.whiteColor
                         align:NSTextAlignmentLeft];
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
    NSMutableArray *notes =
        [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"Mara Voss: “%@”", event.briefing]];
    if (![self.profile hasWon:event])
        [notes addObject:[NSString stringWithFormat:@"First win pays a bonus of %@.",
                                                    EconomyCredits(EconomyRound((float)event.purse * 0.5f))]];
    [notes addObject:[NSString stringWithFormat:@"%ld rivals. Best lap and podium shown at the finish.",
                                                (long)event.rivalsCount]];
    UILabel *body = [UI body:[notes componentsJoinedByString:@" "] size:13 color:UI.dim];
    GlowButton *start = [[GlowButton alloc] initWithTitle:@"START  ·  FREE ENTRY"
                                                     tint:UI.cyan
                                                   filled:YES
                                                     size:16];
    [start.heightAnchor constraintEqualToConstant:58].active = YES;
    NSString *problem = [RaceLauncher lockReason:event];
    UILabel *warning = [UI caps:problem ?: @"" size:10 color:UI.magenta];
    warning.numberOfLines = 2;
    warning.hidden = problem == nil;
    start.enabled = problem == nil;
    title.numberOfLines = 0;
    place.numberOfLines = 0;
    UIStackView *track = [UI stack:@[ title, place, mapRow ]
                              axis:UILayoutConstraintAxisVertical
                           spacing:8
                         alignment:UIStackViewAlignmentFill];
    UIStackView *details = [UI stack:@[ payouts, body, warning, start ]
                                axis:UILayoutConstraintAxisVertical
                             spacing:12
                           alignment:UIStackViewAlignmentFill];
    SheetController *sheet =
        [[SheetController alloc] initWithContent:[UI columns:track
                                                         trailing:details
                                                     leadingShare:0.38
                                                          spacing:20
                                                        alignment:UIStackViewAlignmentCenter]];
    __weak typeof(self) weak = self;
    __weak SheetController *weakSheet = sheet;
    start.onTap = ^{
        [weakSheet closeThen:^{
            typeof(self) self = weak;
            if (self) [RaceLauncher circuit:event from:self];
        }];
    };
    [self presentViewController:sheet animated:YES completion:nil];
}
- (void)buildStreet {
    UILabel *intro =
        [UI body:@"Night rivals. One on one, two laps, free entry. The board changes after every street race."
             size:13
            color:UI.dim];
    [self.content addArrangedSubview:intro];
    [self.content setCustomSpacing:16 afterView:intro];
    __weak typeof(self) weak = self;
    for (Challenger *challenger in [Street boardRound:self.profile.streetRound
                                          playerIndex:self.profile.selectedCar.design.spec.index]) {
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
- (void)confirmStreet:(Challenger *)challenger {
    CarDesign *car = self.profile.selectedCar.design;
    NSString *message =
        [NSString stringWithFormat:@"%@ against %@'s %@. Free entry. Win %@.", car.name, challenger.driver,
                                   challenger.design.name, EconomyCredits(challenger.victoryPrize)];
    __weak typeof(self) weak = self;
    SheetController *sheet =
        [SheetController confirmTitle:challenger.isKing ? @"CHALLENGE THE KING?" : @"CHALLENGE THIS RIVAL?"
                              message:message
                              confirm:@"RACE"
                                 tint:challenger.isKing ? UI.amber : UI.cyan
                               cancel:@"CANCEL"
                               action:^{
                                   typeof(self) self = weak;
                                   if (self) [RaceLauncher street:challenger from:self];
                               }];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end
