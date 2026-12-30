#import "../Racing.h"

@interface UpgradeRow : CardView
@property(nonatomic) UpgradeKind kind;
@property(nonatomic, copy) void (^onBuy)(void);
@property(nonatomic, copy) void (^onPreview)(BOOL);
@property(nonatomic, strong) NSMutableArray<UIView *> *pips;
@property(nonatomic, strong) GlowButton *price;
- (instancetype)initWithKind:(UpgradeKind)kind;
- (void)setLevel:(NSInteger)level credits:(NSInteger)credits;
@end
@implementation UpgradeRow
- (instancetype)initWithKind:(UpgradeKind)kind {
    if (!(self = [super initWithRaised:NO])) return nil;
    self.kind = kind;
    self.pips = [NSMutableArray array];
    UIImage *image = ShopUpgradeArtwork(kind) ?: [UI symbol:UpgradeKindSymbol(kind)
                                                          size:24
                                                        weight:UIImageSymbolWeightBold];
    UIImageView *icon = [[UIImageView alloc] initWithImage:image];
    icon.tintColor = UI.cyan;
    icon.contentMode = UIViewContentModeScaleAspectFit;
    [icon.widthAnchor constraintEqualToConstant:62].active = YES;
    [icon.heightAnchor constraintEqualToAnchor:icon.widthAnchor].active = YES;
    UILabel *title = [UI label:UpgradeKindTitle(kind)
                          font:[UI font:13 weight:UIFontWeightBlack wide:YES]
                         color:UIColor.whiteColor
                         align:NSTextAlignmentLeft];
    UILabel *detail = [UI label:UpgradeKindDetail(kind)
                           font:[UIFont systemFontOfSize:11 weight:UIFontWeightMedium]
                          color:UI.faint
                          align:NSTextAlignmentLeft];
    UIStackView *pipRow = [UI stack:@[]
                               axis:UILayoutConstraintAxisHorizontal
                            spacing:4
                          alignment:UIStackViewAlignmentFill];
    for (NSInteger i = 0; i < UpgradeKindMaxLevel; i++) {
        UIView *pip = [UIView new];
        pip.layer.cornerRadius = 2;
        [pip.widthAnchor constraintEqualToConstant:12].active = YES;
        [pip.heightAnchor constraintEqualToConstant:4].active = YES;
        [self.pips addObject:pip];
        [pipRow addArrangedSubview:pip];
    }
    UIStackView *text = [UI stack:@[ title, detail, pipRow ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:4
                        alignment:UIStackViewAlignmentLeading];
    [title.widthAnchor constraintEqualToAnchor:text.widthAnchor].active = YES;
    [detail.widthAnchor constraintEqualToAnchor:text.widthAnchor].active = YES;
    [text setCustomSpacing:8 afterView:detail];
    self.price = [[GlowButton alloc] initWithTitle:@"" tint:UI.amber filled:NO size:12];
    [self.price.heightAnchor constraintEqualToConstant:44].active = YES;
    title.numberOfLines = 0;
    detail.numberOfLines = 0;
    __weak typeof(self) weak = self;
    self.price.onTap = ^{
        if (weak.onBuy) weak.onBuy();
    };
    [self.price addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
                    if (weak.onPreview) weak.onPreview(YES);
                }]
         forControlEvents:UIControlEventTouchDown];
    [self.price addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
                    if (weak.onPreview) weak.onPreview(NO);
                }]
         forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside |
                          UIControlEventTouchCancel];
    UIStackView *offer = [UI stack:@[ text, self.price ]
                              axis:UILayoutConstraintAxisVertical
                           spacing:4
                         alignment:UIStackViewAlignmentFill];
    [self fillWith:[UI stack:@[ icon, offer ]
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:12
                       alignment:UIStackViewAlignmentCenter]
             inset:12];
    return self;
}
- (void)setLevel:(NSInteger)level credits:(NSInteger)credits {
    [self.pips enumerateObjectsUsingBlock:^(UIView *pip, NSUInteger i, BOOL *stop) {
        pip.backgroundColor = (NSInteger)i < level ? UI.cyan : [UIColor colorWithWhite:1 alpha:0.12];
    }];
    if (level >= UpgradeKindMaxLevel) {
        [self.price setTitleText:@"MAX"];
        self.price.enabled = NO;
        self.price.accessibilityLabel =
            [NSString stringWithFormat:@"%@ at maximum level", UpgradeKindTitle(self.kind)];
    } else {
        NSInteger cost = UpgradeKindPrice(self.kind, level);
        [self.price setTitleText:EconomyCredits(cost)];
        self.price.enabled = cost <= credits;
        self.price.accessibilityLabel =
            [NSString stringWithFormat:@"Buy %@ level %ld for %ld credits", UpgradeKindTitle(self.kind),
                                       (long)level + 1, (long)cost];
    }
}
@end

@interface TuneViewController ()
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) ShowroomView *showroom;
@property(nonatomic, strong) ClassBadge *badge;
@property(nonatomic, strong) UILabel *carName;
@property(nonatomic, strong) StatBars *stats;
@property(nonatomic, copy) NSArray<UpgradeRow *> *rows;
@property(nonatomic, strong) GlowButton *body, *sell;
@property(nonatomic, copy) NSArray<OwnedCar *> *shown;
@property(nonatomic) BOOL didOpenWorkshop;
@end
@implementation TuneViewController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.profile = Profile.shared;
    self.shown = @[];
    self.showroom = [[ShowroomView alloc] initWithShowsStudio:YES];
    self.badge = [ClassBadge new];
    self.carName = [UI label:@""
                        font:[UI font:22 weight:UIFontWeightBlack wide:YES]
                       color:UIColor.whiteColor
                       align:NSTextAlignmentLeft];
    self.stats = [[StatBars alloc] initWithCompact:YES showsComparison:NO];
    self.body = [[GlowButton alloc] initWithTitle:@"BODY & PAINT" tint:UI.cyan filled:NO size:12];
    self.sell = [[GlowButton alloc] initWithTitle:@"SELL" tint:UI.magenta filled:NO size:12];
    [self buildLayout];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(changed)
                                               name:ProfileDidChange
                                             object:nil];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.showroom.playing = YES;
    [self refresh];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    self.showroom.playing = NO;
}
- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    if (!self.didOpenWorkshop &&
        [[NSUserDefaults.standardUserDefaults stringForKey:@"screen"] isEqualToString:@"workshop"]) {
        self.didOpenWorkshop = YES;
        [self openBody];
    }
}
- (void)buildLayout {
    [self.badge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *head = [UI stack:@[ self.badge, self.carName ]
                             axis:UILayoutConstraintAxisHorizontal
                          spacing:10
                        alignment:UIStackViewAlignmentCenter];
    NSMutableArray *rows = [NSMutableArray array];
    __weak typeof(self) weak = self;
    for (NSNumber *number in UpgradeKindAllCases()) {
        UpgradeKind kind = number.integerValue;
        UpgradeRow *row = [[UpgradeRow alloc] initWithKind:kind];
        row.onBuy = ^{ [weak buy:kind]; };
        row.onPreview = ^(BOOL on) { [weak preview:on ? @(kind) : nil]; };
        [rows addObject:row];
    }
    self.rows = rows;
    self.body.onTap = ^{ [weak openBody]; };
    self.sell.onTap = ^{ [weak confirmSell]; };
    UIStackView *actions = [UI stack:@[ self.body, self.sell ]
                                axis:UILayoutConstraintAxisHorizontal
                             spacing:10
                           alignment:UIStackViewAlignmentFill];
    actions.distribution = UIStackViewDistributionFillEqually;
    [actions.heightAnchor constraintEqualToConstant:48].active = YES;
    UIStackView *preview = [UI stack:@[ self.showroom, head, self.stats ]
                                axis:UILayoutConstraintAxisVertical
                             spacing:8
                           alignment:UIStackViewAlignmentFill];
    [self.showroom.heightAnchor constraintGreaterThanOrEqualToConstant:78].active = YES;
    self.carName.adjustsFontSizeToFitWidth = YES;
    self.carName.minimumScaleFactor = 0.65;
    NSMutableArray *contents = [NSMutableArray arrayWithObject:[UI caps:@"PERFORMANCE"
                                                                    size:10
                                                                   color:UI.faint]];
    [contents addObjectsFromArray:rows];
    UIScrollView *upgrades = [UI shopColumn:[UI stack:contents
                                                axis:UILayoutConstraintAxisVertical
                                             spacing:8
                                           alignment:UIStackViewAlignmentFill]];
    UIStackView *controls = [UI stack:@[ upgrades, actions ]
                                 axis:UILayoutConstraintAxisVertical
                              spacing:8
                            alignment:UIStackViewAlignmentFill];
    self.showroom.onIndexChange = ^(NSInteger i) { [weak showCar:i]; };
    self.showroom.onSettle = ^(NSInteger i) {
        typeof(self) self = weak;
        if (i >= 0 && i < (NSInteger)self.shown.count) [self.profile select:self.shown[i].id];
    };
    [self show:@"garage" values:@{} views:@{@"car" : preview, @"upgrades" : controls}];
}
- (void)changed {
    if (self.viewIfLoaded.window) [self refresh];
}
- (void)refresh {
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
    } else
        for (NSUInteger i = 0; i < cars.count; i++)
            if (![[cars[i].loadout encoded] isEqual:[self.shown[i].loadout encoded]])
                [self.showroom update:cars[i].design at:i];
    NSMutableArray *snapshots = [NSMutableArray array];
    for (OwnedCar *car in cars) [snapshots addObject:[car copy]];
    self.shown = snapshots;
    [self showCar:self.showroom.index];
}
- (OwnedCar *)current {
    NSInteger i = self.showroom.index;
    return i >= 0 && i < (NSInteger)self.shown.count ? self.shown[i] : nil;
}
- (void)showCar:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)self.shown.count) return;
    OwnedCar *car = self.shown[i];
    CarDesign *design = car.design;
    self.carName.text = design.name;
    [self.badge set:design.spec];
    [self.stats set:design.spec.ratings preview:nil comparison:nil tint:[UI color:design.primary] animated:YES];
    for (UpgradeRow *row in self.rows)
        [row setLevel:[car.loadout level:row.kind] credits:self.profile.credits];
    self.body.hidden = car.loadout.build == nil;
    self.sell.enabled = self.shown.count > 1;
    [self.sell setTitleText:self.shown.count > 1
                                ? [@"SELL  ·  " stringByAppendingString:EconomyCredits(car.loadout.resale)]
                                : @"LAST CAR"];
}
- (void)preview:(NSNumber *)kind {
    OwnedCar *car = self.current;
    if (!car) return;
    Loadout *next = [car.loadout copy];
    if (kind && [next level:kind.integerValue] < UpgradeKindMaxLevel) {
        NSMutableArray *upgrades = [next.upgrades mutableCopy];
        while (upgrades.count < 4) [upgrades addObject:@0];
        upgrades[kind.unsignedIntegerValue] = @([upgrades[kind.unsignedIntegerValue] integerValue] + 1);
        next.upgrades = upgrades;
    }
    [self.stats set:car.design.spec.ratings preview:next.design.spec.ratings comparison:nil tint:nil animated:YES];
}
- (void)buy:(UpgradeKind)kind {
    OwnedCar *car = self.current;
    if (!car) return;
    if ([self.profile upgrade:car.id kind:kind]) {
        [UI haptic:RaceFeedbackStyleMedium intensity:nil];
        [Toast show:[NSString stringWithFormat:@"%@ LEVEL %ld FITTED", UpgradeKindTitle(kind),
                                               (long)[car.loadout level:kind] + 1]
                 in:self.view
              color:UI.green];
        CarClass before = car.design.spec.carClass;
        for (OwnedCar *updated in self.profile.cars)
            if ([updated.id isEqual:car.id] && updated.design.spec.carClass != before) {
                CarClass after = updated.design.spec.carClass;
                [Toast show:[@"NOW CLASS " stringByAppendingString:CarClassLetter(after)]
                         in:self.view
                      color:[UI color:CarClassColor(after)]];
                break;
            }
    } else
        [Toast show:@"NOT ENOUGH CREDITS" in:self.view color:UI.magenta];
}
- (void)openBody {
    OwnedCar *car = self.current;
    GarageBuild *build = car.loadout.build;
    if (!car || !build) return;
    __weak typeof(self) weak = self;
    GarageViewController *garage = [[GarageViewController alloc]
        initWithBuild:build
              onApply:^(GarageBuild *result) {
                  typeof(self) self = weak;
                  if (self && ![self.profile apply:result to:car.id])
                      [Toast show:@"NOT ENOUGH CREDITS" in:self.view color:UI.magenta];
              }];
    [self presentViewController:garage animated:YES completion:nil];
}
- (void)confirmSell {
    OwnedCar *car = self.current;
    if (!car || self.shown.count <= 1) return;
    NSString *value = EconomyCredits(car.loadout.resale);
    __weak typeof(self) weak = self;
    SheetController *sheet = [SheetController
        confirmTitle:[NSString stringWithFormat:@"SELL %@?", car.design.name]
             message:[NSString stringWithFormat:@"The dealer pays %@, including part of what went into "
                                                @"upgrades. This can't be undone.",
                                                value]
             confirm:[@"SELL FOR " stringByAppendingString:value]
                tint:UI.magenta
              cancel:@"CANCEL"
              action:^{
                  typeof(self) self = weak;
                  NSNumber *sold = [self.profile sell:car.id];
                  if (self && sold)
                      [Toast show:[@"SOLD FOR " stringByAppendingString:EconomyCredits(sold.integerValue)]
                               in:self.view
                            color:UI.amber];
              }];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end

@interface DealerViewController ()
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) ShowroomView *showroom;
@property(nonatomic, strong) ClassBadge *badge;
@property(nonatomic, strong) UILabel *carName, *carLine, *comparison, *price, *availability;
@property(nonatomic, strong) StatBars *stats;
#if TARGET_OS_TV
@property(nonatomic, strong) UIStackView *carButtons;
#else
@property(nonatomic, strong) PageDots *dots;
#endif
@property(nonatomic, copy) NSArray<NSValue *> *catalog;
@end
@implementation DealerViewController
- (DealerCar)carAt:(NSInteger)i {
    DealerCar car;
    [self.catalog[i] getValue:&car size:sizeof(car)];
    return car;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.profile = Profile.shared;
    self.catalog = DealerCatalog();
    self.showroom = [[ShowroomView alloc] initWithShowsStudio:YES];
    self.badge = [ClassBadge new];
    self.carName = [UI label:@""
                        font:[UI font:24 weight:UIFontWeightBlack wide:YES]
                       color:UIColor.whiteColor
                       align:NSTextAlignmentLeft];
    self.carLine = [UI caps:@"" size:10 color:UI.cyan];
    self.stats = [[StatBars alloc] initWithCompact:NO showsComparison:YES];
    self.comparison = [UI body:@"" size:13 color:UI.faint];
    self.price = [UI label:@"" font:[UI digits:20 weight:UIFontWeightBold] color:UI.amber align:NSTextAlignmentLeft];
    self.availability = [UI body:@"" size:14 color:UI.faint];
    [self.badge setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    UIStackView *head = [UI stack:@[ self.badge, self.carName ]
                             axis:UILayoutConstraintAxisHorizontal
                          spacing:10
                        alignment:UIStackViewAlignmentCenter];
    UIStackView *info = [UI stack:@[ self.carLine, head, self.price, self.availability, self.comparison, self.stats ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:8
                        alignment:UIStackViewAlignmentFill];
    [info setCustomSpacing:12 afterView:head];
    [info setCustomSpacing:14 afterView:self.availability];
    __weak typeof(self) weak = self;
    self.showroom.onIndexChange = ^(NSInteger i) { [weak showCar:i]; };
    NSMutableArray *designs = [NSMutableArray arrayWithCapacity:self.catalog.count];
    for (NSInteger i = 0; i < (NSInteger)self.catalog.count; i++)
        [designs addObject:DealerCarDesign([self carAt:i])];
#if TARGET_OS_TV
    // Native focus movement handles both Siri Remote swipes and directional presses.
    self.carButtons = [UI stack:@[] axis:UILayoutConstraintAxisHorizontal spacing:6
                      alignment:UIStackViewAlignmentFill];
    self.carButtons.distribution = UIStackViewDistributionFillEqually;
    [self.carButtons.heightAnchor constraintEqualToConstant:40].active = YES;
    for (NSInteger i = 0; i < (NSInteger)designs.count; i++) {
        CarDesign *design = designs[i];
        GlowButton *button = [[GlowButton alloc] initWithTitle:@(i + 1).stringValue
                                                         tint:UI.cyan filled:NO size:15];
        button.accessibilityLabel = design.name;
        button.onTap = ^{
            DealerViewController *dealer = weak;
            if (dealer.showroom.index != i) [dealer.showroom scrollTo:i animated:NO];
            [dealer confirmBuy];
        };
        [self.carButtons addArrangedSubview:button];
    }
    UIView *pages = self.carButtons;
#else
    UIView *pages = self.dots = [PageDots new];
#endif
    UIStackView *preview = [UI stack:@[ self.showroom, pages ]
                                axis:UILayoutConstraintAxisVertical
                             spacing:8
                           alignment:UIStackViewAlignmentFill];
    self.carName.adjustsFontSizeToFitWidth = YES;
    self.carName.minimumScaleFactor = 0.65;
    [self show:@"shop" values:@{@"available" : @NO} views:@{@"car" : preview, @"offer" : [UI scrollColumn:info centered:YES]}];
    [self.showroom setCars:designs selected:0];
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(changed)
                                               name:ProfileDidChange
                                             object:nil];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.showroom.playing = YES;
    [self showCar:self.showroom.index];
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    self.showroom.playing = NO;
}
#if TARGET_OS_TV
- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments {
    NSArray *cars = self.carButtons.arrangedSubviews;
    return cars.count ? @[cars[self.showroom.index]] : [super preferredFocusEnvironments];
}
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context
      withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {
    [super didUpdateFocusInContext:context withAnimationCoordinator:coordinator];
    NSUInteger index = [self.carButtons.arrangedSubviews indexOfObjectIdenticalTo:context.nextFocusedView];
    if (index != NSNotFound) [self.showroom scrollTo:index animated:YES];
}
#endif
- (void)changed {
    [self showCar:self.showroom.index];
}
- (void)showCar:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)self.catalog.count) return;
    DealerCar car = [self carAt:i];
    CarDesign *design = DealerCarDesign(car);
    self.carName.text = design.name;
    self.carLine.attributedText = [[NSAttributedString alloc] initWithString:design.className
                                                                  attributes:@{NSKernAttributeName : @1.4}];
    self.carLine.textColor = [UI color:design.glow];
    [self.badge set:design.spec];
    CarDesign *current = self.profile.selectedCar.design;
    self.comparison.text = [@"Compared with " stringByAppendingString:current.name];
    [self.stats set:design.spec.ratings preview:nil comparison:current.spec.ratings tint:[UI color:design.primary] animated:YES];
#if TARGET_OS_TV
    NSArray<GlowButton *> *buttons = (NSArray *)self.carButtons.arrangedSubviews;
    for (GlowButton *button in buttons) {
        BOOL selected = button == buttons[i];
        if (button.selected == selected) continue;
        button.selected = selected;
        [button restyleTint:UI.cyan filled:selected];
    }
#else
    [self.dots setCount:self.catalog.count current:i];
#endif
    BOOL owned = [self.profile ownsBlueprint:car.blueprint];
    NSInteger remaining = self.profile.credits - DealerCarPrice(car);
    self.price.hidden = owned;
    self.price.text = EconomyCredits(DealerCarPrice(car));
    self.availability.text = owned ? @"In your garage" :
        remaining < 0 ? [EconomyCredits(-remaining) stringByAppendingString:@" more needed · Finish races to earn credits"] :
                        [EconomyCredits(remaining) stringByAppendingString:@" after purchase"];
    self.availability.textColor = owned ? UI.green : remaining < 0 ? UI.amber : UI.faint;
    NSMutableDictionary *values = [self.screen.values mutableCopy];
    values[@"available"] = @(!owned);
    values[@"offerTitle"] = remaining < 0 ? @"Earn credits" : @"Buy car";
    values[@"offerIcon"] = remaining < 0 ? @"info" : @"confirm";
    self.screen.values = values;
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if ([action isEqualToString:@"buy"]) [self confirmBuy];
    else [super screen:screen perform:action];
}
- (void)confirmBuy {
    NSInteger index = self.showroom.index;
    if (index < 0 || index >= (NSInteger)self.catalog.count) return;
    DealerCar car = [self carAt:index];
    CarDesign *design = DealerCarDesign(car);
    NSInteger price = DealerCarPrice(car);
    if ([self.profile ownsBlueprint:car.blueprint]) {
        [Toast show:@"ALREADY IN YOUR GARAGE" in:self.view color:UI.green];
        return;
    }
    if (self.profile.credits < price) {
        [self showCredits];
        return;
    }
    __weak typeof(self) weak = self;
    SheetController *sheet = [SheetController
        confirmTitle:[NSString stringWithFormat:@"BUY %@?", design.name]
             message:[NSString
                         stringWithFormat:
                             @"Class %@, performance %ld. %@ leaves you %@. This becomes your selected car in the garage.",
                             CarClassLetter(design.spec.carClass), (long)design.spec.index,
                             EconomyCredits(price), EconomyCredits(self.profile.credits - price)]
             confirm:[@"BUY FOR " stringByAppendingString:EconomyCredits(price)]
                tint:UI.amber
              cancel:@"CANCEL"
              action:^{
                  typeof(self) self = weak;
                  if (!self) return;
                  if ([self.profile buy:car]) {
                      [UI haptic:RaceFeedbackStyleHeavy intensity:nil];
                      [Toast show:[design.name stringByAppendingString:@" IS YOURS"]
                               in:self.view
                            color:UI.green];
                  } else {
                      [self showCar:self.showroom.index];
                      [Toast show:@"PURCHASE UNAVAILABLE" in:self.view color:UI.amber];
                  }
              }];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end

@interface SettingsViewController ()
@property(nonatomic, strong) Profile *profile;
@property(nonatomic, strong) UITextField *nameField;
@end
@implementation SettingsViewController
- (instancetype)initWithNibName:(NSString *)name bundle:(NSBundle *)bundle {
    if ((self = [super initWithNibName:nil bundle:nil]))
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.profile = Profile.shared;
    self.nameField = [UITextField new];
    self.nameField.text = self.profile.driver;
    self.nameField.font = [UI font:17 weight:UIFontWeightBlack wide:YES];
    self.nameField.textColor = UIColor.whiteColor;
    self.nameField.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
    self.nameField.autocorrectionType = UITextAutocorrectionTypeNo;
    self.nameField.returnKeyType = UIReturnKeyDone;
    self.nameField.delegate = self;
    self.nameField.accessibilityLabel = @"Driver name";
    [self.nameField.heightAnchor constraintEqualToConstant:30].active = YES;
    CardView *name = [[CardView alloc] initWithRaised:NO];
    [name fillWith:[UI stack:@[ [UI caps:@"DRIVER NAME" size:9 color:UI.faint], self.nameField ]
                            axis:UILayoutConstraintAxisVertical
                         spacing:6
                       alignment:UIStackViewAlignmentFill]
             inset:14];
    __weak typeof(self) weak = self;
    UIView *assist =
        [self toggleRow:@"DRIVER ASSIST"
                 detail:@"Lifts for corners taken too fast and nudges you off barriers. Never steers for you."
                     on:self.profile.assist
                 change:^(BOOL on) { weak.profile.assist = on; }];
    RaceGameAudio *audio = RaceGameAudio.shared;
    UIView *sound = [self toggleRow:@"SOUND"
                             detail:@"Music and race sound effects."
                                 on:audio.isEnabled
                             change:^(BOOL on) { audio.isEnabled = on; }];
    NSMutableArray<UIView *> *options = [NSMutableArray arrayWithArray:@[ assist, sound ]];
#if !TARGET_OS_TV
    UIView *haptics = [self toggleRow:@"HAPTICS"
                               detail:@"Taps for the countdown, hits and menus."
                                   on:self.profile.haptics
                               change:^(BOOL on) { weak.profile.haptics = on; }];
    [options addObject:haptics];
#endif
    CardView *record = [[CardView alloc] initWithRaised:NO];
    NSArray *labels = @[ @"RACES", @"WINS", @"EARNINGS", @"CARS" ];
    NSArray *values = @[
        [NSString stringWithFormat:@"%ld", (long)self.profile.races],
        [NSString stringWithFormat:@"%ld", (long)self.profile.wins], EconomyCredits(self.profile.earnings),
        [NSString stringWithFormat:@"%lu", (unsigned long)self.profile.cars.count]
    ];
    NSMutableArray *lines = [NSMutableArray arrayWithObject:[UI caps:@"CAREER" size:9 color:UI.faint]];
    for (NSUInteger i = 0; i < labels.count; i++)
        [lines addObject:[UI stack:@[
                   [UI caps:labels[i] size:10 color:UI.dim], [UI label:values[i]
                                                                  font:[UI digits:15 weight:UIFontWeightBold]
                                                                 color:UIColor.whiteColor
                                                                 align:NSTextAlignmentRight]
               ]
                                  axis:UILayoutConstraintAxisHorizontal
                               spacing:0
                             alignment:UIStackViewAlignmentCenter]];
    [record fillWith:[UI stack:lines
                              axis:UILayoutConstraintAxisVertical
                           spacing:8
                         alignment:UIStackViewAlignmentFill]
               inset:14];
    GlowButton *reset = [[GlowButton alloc] initWithTitle:@"RESET CAREER" tint:UI.magenta filled:NO size:13];
    [reset.heightAnchor constraintEqualToConstant:48].active = YES;
    reset.onTap = ^{ [weak confirmReset]; };
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"1.0";
    UILabel *footer = [UI caps:[@"ARCLINE " stringByAppendingString:version] size:9 color:UI.faint];
    footer.textAlignment = NSTextAlignmentCenter;
    UIView *driver = [UI scrollColumn:[UI stack:@[ name, record, reset, footer ]
                                               axis:UILayoutConstraintAxisVertical
                                            spacing:10
                                          alignment:UIStackViewAlignmentFill]
                             centered:NO];
    UIView *preferences = [UI scrollColumn:[UI stack:options
                                                    axis:UILayoutConstraintAxisVertical
                                                 spacing:10
                                               alignment:UIStackViewAlignmentFill]
                                  centered:NO];
    [self show:@"settings" values:@{} views:@{@"driver" : driver, @"preferences" : preferences}];
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if ([action isEqualToString:@"back"])
        [self dismissViewControllerAnimated:YES completion:nil];
    else {
        NSURL *url = [NSURL URLWithString:@"https://corepunch.github.io/racing/privacy.html"];
        if (url) [UIApplication.sharedApplication openURL:url options:@{} completionHandler:nil];
    }
}
- (UIView *)toggleRow:(NSString *)title detail:(NSString *)detail on:(BOOL)on change:(void (^)(BOOL))change {
    CardView *card = [[CardView alloc] initWithRaised:NO];
#if TARGET_OS_TV
    __block BOOL enabled = on;
    GlowButton *toggle = [[GlowButton alloc] initWithTitle:enabled ? @"ON" : @"OFF"
                                                     tint:UI.cyan filled:enabled size:19];
    toggle.accessibilityLabel = title.capitalizedString;
    [toggle.widthAnchor constraintEqualToConstant:94].active = YES;
    [toggle.heightAnchor constraintEqualToConstant:54].active = YES;
    __weak GlowButton *weakToggle = toggle;
    toggle.onTap = ^{
        enabled = !enabled;
        [weakToggle setTitleText:enabled ? @"ON" : @"OFF"];
        [weakToggle restyleTint:UI.cyan filled:enabled];
        change(enabled);
    };
#else
    UISwitch *toggle = [UISwitch new];
    toggle.on = on;
    toggle.onTintColor = UI.cyan;
    toggle.accessibilityLabel = title.capitalizedString;
    __weak UISwitch *weakToggle = toggle;
    [toggle addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
                UISwitch *control = weakToggle;
                if (control) change(control.on);
            }]
        forControlEvents:UIControlEventValueChanged];
#endif
    UIStackView *text = [UI stack:@[
        [UI label:title
             font:[UI font:13 weight:UIFontWeightBlack wide:YES]
            color:UIColor.whiteColor
            align:NSTextAlignmentLeft],
        [UI body:detail size:12 color:UI.faint]
    ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:4
                        alignment:UIStackViewAlignmentFill];
    [card fillWith:[UI stack:@[ text, toggle ]
                            axis:UILayoutConstraintAxisHorizontal
                         spacing:12
                       alignment:UIStackViewAlignmentCenter]
             inset:14];
    return card;
}
- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}
- (void)textFieldDidEndEditing:(UITextField *)textField {
    NSString *name =
        [textField.text ?: @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    if (name.length) self.profile.driver = name;
    textField.text = self.profile.driver;
}
- (void)confirmReset {
    NSString *message = self.profile.hasCreditPurchases
                            ? @"Race records and story progress go back to the start. Your garage and credit "
                              @"balance stay with you."
                            : @"Race records, cars, upgrades, parts and credits go back to the start.";
    __weak typeof(self) weak = self;
    SheetController *sheet = [SheetController confirmTitle:@"RESET CAREER?"
                                                   message:message
                                                   confirm:@"RESET CAREER"
                                                      tint:UI.magenta
                                                    cancel:@"CANCEL"
                                                    action:^{
                                                        [weak.profile reset];
                                                        [weak dismissViewControllerAnimated:YES
                                                                                 completion:nil];
                                                    }];
    [self presentViewController:sheet animated:YES completion:nil];
}
@end
