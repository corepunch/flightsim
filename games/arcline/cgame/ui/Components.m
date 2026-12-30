#import "UI.h"
#import "ShopCore.h"
#import "TVInterfaceMetrics.h"

// A drag may start on a merchandise button after the touch has reached it.
@interface ShopScrollView : UIScrollView
@end

@implementation ShopScrollView
- (BOOL)touchesShouldCancelInContentView:(UIView *)view {
    return [view isKindOfClass:UIControl.class] || [super touchesShouldCancelInContentView:view];
}
@end

@implementation UI (Components)
+ (UIColor *)card {
    return [UIColor colorWithRed:0.075 green:0.09 blue:0.14 alpha:1];
}
+ (UIColor *)cardRaised {
    return [UIColor colorWithRed:0.10 green:0.12 blue:0.19 alpha:1];
}
+ (UIColor *)hairline {
    return [UIColor colorWithWhite:1 alpha:0.09];
}
+ (UIColor *)faint {
    return [UIColor colorWithWhite:1 alpha:0.38];
}
+ (UIColor *)green {
    return [UIColor colorWithRed:0.30 green:0.92 blue:0.55 alpha:1];
}
+ (UILabel *)caps:(NSString *)text size:(CGFloat)size color:(UIColor *)color {
    UILabel *l = [self label:@""
                        font:[self font:size weight:UIFontWeightBold wide:YES]
                       color:color
                       align:NSTextAlignmentLeft];
    l.attributedText = [[NSAttributedString alloc] initWithString:text
                                                       attributes:@{NSKernAttributeName : @1.4}];
    return l;
}
+ (UILabel *)body:(NSString *)text size:(CGFloat)size color:(UIColor *)color {
    UILabel *l = [self label:text
                        font:[UIFont systemFontOfSize:size weight:UIFontWeightMedium]
                       color:color
                       align:NSTextAlignmentLeft];
    l.numberOfLines = 0;
    l.adjustsFontSizeToFitWidth = NO;
    return l;
}
+ (UIImage *)symbol:(NSString *)name size:(CGFloat)size weight:(UIImageSymbolWeight)weight {
    return [UIImage systemImageNamed:name
                   withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:size
                                                                                     weight:weight]];
}
+ (void)haptic:(RaceFeedbackStyle)style intensity:(NSNumber *)intensity {
#if !TARGET_OS_TV
    if (!Profile.shared.haptics) return;
    const UIImpactFeedbackStyle styles[] = {
        UIImpactFeedbackStyleLight, UIImpactFeedbackStyleMedium, UIImpactFeedbackStyleHeavy,
        UIImpactFeedbackStyleSoft, UIImpactFeedbackStyleRigid,
    };
    UIImpactFeedbackGenerator *g = [[UIImpactFeedbackGenerator alloc] initWithStyle:styles[style]];
    if (intensity)
        [g impactOccurredWithIntensity:intensity.doubleValue];
    else
        [g impactOccurred];
#endif
}
+ (UIStackView *)stack:(NSArray<UIView *> *)views
                  axis:(UILayoutConstraintAxis)axis
               spacing:(CGFloat)spacing
             alignment:(UIStackViewAlignment)alignment {
    UIStackView *s = [[UIStackView alloc] initWithArrangedSubviews:views];
    s.axis = axis;
    s.spacing = spacing;
    s.alignment = alignment;
    s.translatesAutoresizingMaskIntoConstraints = NO;
    return s;
}
static UIScrollView *InstallScrollColumn(UIScrollView *scroll, UIView *content, BOOL centered) {
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    scroll.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    UIView *column = [UIView new];
    column.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:column];
    [column addSubview:content];
    UILayoutGuide *guide = scroll.contentLayoutGuide;
    NSLayoutConstraint *fit =
        [column.heightAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.heightAnchor];
    fit.priority = UILayoutPriorityDefaultLow;
    [NSLayoutConstraint activateConstraints:@[
        [column.leadingAnchor constraintEqualToAnchor:guide.leadingAnchor],
        [column.trailingAnchor constraintEqualToAnchor:guide.trailingAnchor],
        [column.topAnchor constraintEqualToAnchor:guide.topAnchor],
        [column.bottomAnchor constraintEqualToAnchor:guide.bottomAnchor],
        [column.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor],
        [content.leadingAnchor constraintEqualToAnchor:column.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:column.trailingAnchor],
        [content.topAnchor constraintGreaterThanOrEqualToAnchor:column.topAnchor constant:4],
        [content.bottomAnchor constraintLessThanOrEqualToAnchor:column.bottomAnchor constant:-4],
        centered ? [content.centerYAnchor constraintEqualToAnchor:column.centerYAnchor]
                 : [content.topAnchor constraintEqualToAnchor:column.topAnchor constant:4],
        fit
    ]];
    return scroll;
}
+ (UIScrollView *)scrollColumn:(UIView *)content centered:(BOOL)centered {
    return InstallScrollColumn([UIScrollView new], content, centered);
}
+ (UIScrollView *)shopColumn:(UIView *)content {
    UIScrollView *scroll = [ShopScrollView new];
    scroll.alwaysBounceVertical = YES;
    scroll.decelerationRate = UIScrollViewDecelerationRateNormal;
    return InstallScrollColumn(scroll, content, NO);
}
+ (UIStackView *)columns:(UIView *)leading
                trailing:(UIView *)trailing
            leadingShare:(CGFloat)share
                 spacing:(CGFloat)spacing
               alignment:(UIStackViewAlignment)alignment {
    UIStackView *pair = [self stack:@[ leading, trailing ]
                               axis:UILayoutConstraintAxisHorizontal
                            spacing:spacing
                          alignment:alignment];
    if (share == 0.5)
        pair.distribution = UIStackViewDistributionFillEqually;
    else
        [leading.widthAnchor constraintEqualToAnchor:trailing.widthAnchor multiplier:share / (1 - share)]
            .active = YES;
    return pair;
}
@end
@implementation BackdropView
+ (Class)layerClass {
    return CAGradientLayer.class;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        CAGradientLayer *g = (id)self.layer;
        g.colors = @[
            (id)[UIColor colorWithRed:0.07 green:0.10 blue:0.19 alpha:1].CGColor, (id)UI.ink.CGColor,
            (id)[UIColor colorWithRed:0.02 green:0.025 blue:0.05 alpha:1].CGColor
        ];
        g.locations = @[ @0, @0.45, @1 ];
        self.userInteractionEnabled = NO;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}
@end
#if TARGET_OS_TV
void RaceLayoutTVView(UIView *content, UIView *host) {
    if (!content) return;
    CGFloat scale = TVInterfaceScale(host.bounds.size);
    content.bounds = (CGRect){CGPointZero, TVInterfaceSize(host.bounds.size)};
    content.center = CGPointMake(CGRectGetMidX(host.bounds), CGRectGetMidY(host.bounds));
    content.transform = CGAffineTransformMakeScale(scale, scale);
}
#endif
@implementation ScreenController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UI.ink;
    [self.view addSubview:[[BackdropView alloc] initWithFrame:self.view.bounds]];
}
- (void)show:(NSString *)name values:(NSDictionary *)values views:(NSDictionary *)views {
    NSMutableDictionary *bound = [values mutableCopy];
    bound[@"credits"] = @(Profile.shared.credits);
    ScreenTreeView *screen = [[ScreenTreeView alloc] initNamed:name values:bound views:views];
    if (!screen) return;
    screen.delegate = self;
    screen.frame = self.view.bounds;
#if TARGET_OS_TV
    RaceLayoutTVView(screen, self.view);
#else
    screen.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
#endif
    [self.view addSubview:screen];
    _screen = screen;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(walletChanged)
                                               name:ProfileDidChange
                                             object:nil];
}
- (UIButton *)defaultActionButton {
    return self.screen.primaryButton;
}
- (BOOL)activateDefaultAction {
    UIButton *button = self.defaultActionButton;
    if (!button.enabled || button.hidden || !button.window ||
        self.navigationController.topViewController != self || self.transitionCoordinator ||
        self.presentedViewController) return NO;
    [button sendActionsForControlEvents:RacePrimaryAction];
    return YES;
}
#if TARGET_OS_TV
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    RaceLayoutTVView(self.screen, self.view);
}
#endif
- (void)showCredits {
    if (self.presentedViewController) return;
    NSString *balance = [NSString stringWithFormat:@"%@ CREDITS", EconomyCredits(Profile.shared.credits)];
    UIAlertController *info = [UIAlertController alertControllerWithTitle:balance
        message:@"Finish races to earn credits. Spend them on cars in the Shop or upgrades in the Garage. Credits cannot be bought with real money."
        preferredStyle:UIAlertControllerStyleAlert];
    [info addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:info animated:YES completion:nil];
}
#if TARGET_OS_TV
- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments {
    UIButton *button = self.defaultActionButton;
    return button ? @[button] : [super preferredFocusEnvironments];
}
#endif
- (void)walletChanged {
    NSMutableDictionary *values = [self.screen.values mutableCopy];
    values[@"credits"] = @(Profile.shared.credits);
    self.screen.values = values;
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if ([action isEqualToString:@"back"]) [self.navigationController popViewControllerAnimated:YES];
}
- (void)screen:(ScreenTreeView *)screen choose:(NSInteger)index of:(NSString *)identifier {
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
@implementation CircleButton
- (instancetype)initWithSymbol:(NSString *)symbol size:(CGFloat)size {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        [self setImage:[UI symbol:symbol size:15 weight:UIImageSymbolWeightHeavy]
              forState:UIControlStateNormal];
        self.tintColor = UIColor.whiteColor;
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        self.layer.cornerRadius = size / 2;
        self.layer.borderWidth = 1;
        self.layer.borderColor = UI.hairline.CGColor;
        [self.widthAnchor constraintEqualToConstant:size].active = YES;
        [self.heightAnchor constraintEqualToConstant:size].active = YES;
        [self addTarget:self action:@selector(tapped) forControlEvents:RacePrimaryAction];
    }
    return self;
}
- (void)tapped {
    [UI haptic:RaceFeedbackStyleLight intensity:nil];
    if (self.onTap) self.onTap();
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.55 : 1;
}
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -6, -6), point);
}
@end
@implementation CreditsPill {
    UILabel *_amount;
    NSNumber *_shown;
    CADisplayLink *_link;
    NSInteger _from, _to;
    CFTimeInterval _start;
}
+ (UIFont *)amountFont {
    return [UI digits:15 weight:UIFontWeightBold];
}
+ (NSString *)text:(NSInteger)value {
    NSString *text = EconomyCredits(value);
    return text.length ? [text substringFromIndex:1] : text;
}
+ (CGFloat)width:(NSInteger)value {
    return ceil([[self text:value] sizeWithAttributes:@{NSFontAttributeName : self.amountFont}].width) + 50;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        self.layer.cornerRadius = ScreenToolbarReadoutHeight / 2;
        self.layer.borderWidth = 1;
        self.layer.borderColor = [UI.amber colorWithAlphaComponent:0.35].CGColor;
        UIView *disc = [UIView new];
        disc.translatesAutoresizingMaskIntoConstraints = NO;
#if TARGET_OS_TV
        disc.userInteractionEnabled = NO;
        self.accessibilityHint = @"Shows how to earn and spend credits";
#endif
        disc.backgroundColor = UI.amber;
        disc.layer.cornerRadius = 11;
        UILabel *coin = [UI label:@"₵"
                             font:[UI font:13 weight:UIFontWeightBlack wide:YES]
                            color:UI.ink
                            align:NSTextAlignmentCenter];
        _amount = [UI label:@""
                       font:CreditsPill.amountFont
                      color:UIColor.whiteColor
                      align:NSTextAlignmentLeft];
        _amount.adjustsFontSizeToFitWidth = NO;
        [disc addSubview:coin];
        [self addSubview:disc];
        [self addSubview:_amount];
        [NSLayoutConstraint activateConstraints:@[
            [disc.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:6],
            [disc.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [disc.widthAnchor constraintEqualToConstant:22], [disc.heightAnchor constraintEqualToConstant:22],
            [coin.centerXAnchor constraintEqualToAnchor:disc.centerXAnchor],
            [coin.centerYAnchor constraintEqualToAnchor:disc.centerYAnchor constant:0.5],
            [_amount.leadingAnchor constraintEqualToAnchor:disc.trailingAnchor constant:8],
            [_amount.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
        self.isAccessibilityElement = YES;
    }
    return self;
}
- (void)render:(NSInteger)value {
    _amount.text = [CreditsPill text:value];
    self.accessibilityLabel = [NSString stringWithFormat:@"%ld credits", (long)value];
}
- (void)show:(NSInteger)value {
    if (!_shown) {
        _shown = @(value);
        _to = value;
        [self render:value];
        return;
    }
    NSInteger current = _shown.integerValue;
    if ((value == _to && _link) || value == current) return;
    _from = current;
    _to = value;
    _start = CACurrentMediaTime();
    [_link invalidate];
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    [UIView animateWithDuration:0.12
        animations:^{ self.transform = CGAffineTransformMakeScale(1.08, 1.08); }
        completion:^(BOOL done) {
            [UIView animateWithDuration:0.25 animations:^{ self.transform = CGAffineTransformIdentity; }];
        }];
}
- (void)tick {
    double t = MIN(1, (CACurrentMediaTime() - _start) / 0.7);
    NSInteger value = _from + (NSInteger)((_to - _from) * (1 - pow(1 - t, 3)));
    _shown = @(value);
    [self render:value];
    if (t >= 1) {
        [_link invalidate];
        _link = nil;
    }
}
@end
@implementation ClassBadge {
    UILabel *_letter, *_number;
    UIView *_plate;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.07];
        self.layer.cornerRadius = 6;
        _letter = [UI label:@""
                       font:[UI font:12 weight:UIFontWeightBlack wide:YES]
                      color:UI.ink
                      align:NSTextAlignmentCenter];
        _number = [UI label:@""
                       font:[UI digits:12 weight:UIFontWeightBold]
                      color:UIColor.whiteColor
                      align:NSTextAlignmentLeft];
        _plate = [UIView new];
        _plate.translatesAutoresizingMaskIntoConstraints = NO;
        _plate.layer.cornerRadius = 5;
        [_plate addSubview:_letter];
        [self addSubview:_plate];
        [self addSubview:_number];
        NSLayoutConstraint *wrap = [self.widthAnchor constraintEqualToConstant:0];
        wrap.priority = 252;
        [NSLayoutConstraint activateConstraints:@[
            wrap, [self.heightAnchor constraintEqualToConstant:24],
            [_plate.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:2],
            [_plate.topAnchor constraintEqualToAnchor:self.topAnchor constant:2],
            [_plate.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-2],
            [_plate.widthAnchor constraintEqualToConstant:22],
            [_letter.centerXAnchor constraintEqualToAnchor:_plate.centerXAnchor],
            [_letter.centerYAnchor constraintEqualToAnchor:_plate.centerYAnchor],
            [_number.leadingAnchor constraintEqualToAnchor:_plate.trailingAnchor constant:7],
            [_number.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
            [_number.centerYAnchor constraintEqualToAnchor:self.centerYAnchor]
        ]];
    }
    return self;
}
- (void)set:(CarSpec *)spec {
    [self setClass:spec.carClass text:[NSString stringWithFormat:@"%ld", (long)spec.index]];
    self.accessibilityLabel = [NSString
        stringWithFormat:@"Class %@, performance %ld", CarClassLetter(spec.carClass), (long)spec.index];
    self.isAccessibilityElement = YES;
}
- (void)setClass:(CarClass)c text:(NSString *)text {
    _letter.text = CarClassLetter(c);
    _plate.backgroundColor = [UI color:CarClassColor(c)];
    _number.text = text;
}
@end
@interface StatBar : UIView
@property(nonatomic) float value, preview;
@property(nonatomic) UIView *fill, *ghost;
@end
@implementation StatBar
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        self.layer.cornerRadius = 2.5;
        self.clipsToBounds = YES;
        _ghost = [UIView new];
        _ghost.backgroundColor = [UI.green colorWithAlphaComponent:0.85];
        _ghost.layer.cornerRadius = 2.5;
        _fill = [UIView new];
        _fill.layer.cornerRadius = 2.5;
        [self addSubview:_ghost];
        [self addSubview:_fill];
    }
    return self;
}
- (void)setValue:(float)value {
    _value = value;
    [self setNeedsLayout];
}
- (void)setPreview:(float)preview {
    _preview = preview;
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _fill.frame =
        CGRectMake(0, 0, self.bounds.size.width * MAX(0.03, MIN(1, _value)), self.bounds.size.height);
    _ghost.frame =
        CGRectMake(0, 0, self.bounds.size.width * MAX(0.03, MIN(1, _preview)), self.bounds.size.height);
}
@end
@implementation StatBars {
    NSMutableArray<StatBar *> *_bars;
    NSMutableArray<UILabel *> *_numbers;
}
- (instancetype)initWithCompact:(BOOL)compact showsComparison:(BOOL)showsComparison {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        _tint = UI.cyan;
        _bars = [NSMutableArray new];
        _numbers = [NSMutableArray new];
        NSMutableArray *rows = [NSMutableArray new];
        for (NSString *name in CarSpec.statNames) {
            UIView *row = [UIView new];
            row.translatesAutoresizingMaskIntoConstraints = NO;
            UILabel *label = [UI caps:name size:10 color:UI.dim];
            StatBar *bar = [StatBar new];
            UILabel *number = [UI label:@""
                                   font:[UI digits:11 weight:UIFontWeightSemibold]
                                  color:UI.faint
                                  align:NSTextAlignmentRight];
            [_bars addObject:bar];
            [_numbers addObject:number];
            [row addSubview:label];
            [row addSubview:bar];
            [row addSubview:number];
            [NSLayoutConstraint activateConstraints:@[
                [row.heightAnchor constraintEqualToConstant:compact ? 14 : 16],
                [label.leadingAnchor constraintEqualToAnchor:row.leadingAnchor],
                [label.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
                [label.widthAnchor constraintEqualToConstant:72],
                [bar.leadingAnchor constraintEqualToAnchor:label.trailingAnchor constant:6],
                [bar.trailingAnchor constraintEqualToAnchor:number.leadingAnchor constant:-8],
                [bar.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
                [bar.heightAnchor constraintEqualToConstant:5],
                [number.trailingAnchor constraintEqualToAnchor:row.trailingAnchor],
                [number.centerYAnchor constraintEqualToAnchor:row.centerYAnchor],
                [number.widthAnchor constraintEqualToConstant:showsComparison ? 72 : 28]
            ]];
            [rows addObject:row];
        }
        UIStackView *stack = [UI stack:rows
                                  axis:UILayoutConstraintAxisVertical
                               spacing:compact ? 5 : 8
                             alignment:UIStackViewAlignmentFill];
        [self addSubview:stack];
        [NSLayoutConstraint activateConstraints:@[
            [stack.topAnchor constraintEqualToAnchor:self.topAnchor],
            [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
        ]];
    }
    return self;
}
- (void)set:(NSArray<NSNumber *> *)ratings
     preview:(NSArray<NSNumber *> *)preview
  comparison:(NSArray<NSNumber *> *)comparison
        tint:(UIColor *)tint
    animated:(BOOL)animated {
    if (tint) self.tint = tint;
    NSArray *previews = preview ?: ratings;
    void (^apply)(void) = ^{
        for (NSUInteger i = 0; i < self->_bars.count; i++) {
            StatBar *bar = self->_bars[i];
            bar.value = [ratings[i] floatValue];
            bar.preview = [previews[i] floatValue];
            bar.fill.backgroundColor = self.tint;
            [bar layoutIfNeeded];
        }
    };
    for (NSUInteger i = 0; i < _numbers.count; i++) {
        int value = (int)roundf(ratings[i].floatValue * 100);
        if (comparison) {
            int delta = value - (int)roundf(comparison[i].floatValue * 100);
            _numbers[i].text = [NSString stringWithFormat:@"%d   (%@%d)", value, delta > 0 ? @"+" : @"", delta];
        } else {
            _numbers[i].text = [NSString stringWithFormat:@"%d", value];
        }
        _numbers[i].textColor =
            [previews[i] floatValue] > ratings[i].floatValue + 0.001 ? UI.green : UI.faint;
    }
    if (animated)
        [UIView animateWithDuration:0.35
                              delay:0
             usingSpringWithDamping:0.9
              initialSpringVelocity:0
                            options:0
                         animations:apply
                         completion:nil];
    else
        apply();
}
@end
@implementation CardView
- (instancetype)initWithRaised:(BOOL)raised {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = raised ? UI.cardRaised : UI.card;
        self.layer.cornerRadius = 16;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1;
        self.layer.borderColor = UI.hairline.CGColor;
    }
    return self;
}
- (void)fillWith:(UIView *)content inset:(CGFloat)inset {
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:self.topAnchor constant:inset],
        [content.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-inset],
        [content.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:inset],
        [content.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-inset]
    ]];
}
@end
@implementation TileButton
- (instancetype)initWithTitle:(NSString *)title symbol:(NSString *)symbol tint:(UIColor *)tint {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = UI.card;
        self.layer.cornerRadius = 16;
        self.layer.cornerCurve = kCACornerCurveContinuous;
        self.layer.borderWidth = 1;
        self.layer.borderColor = UI.hairline.CGColor;
        UIImageView *icon = [[UIImageView alloc] initWithImage:[UI symbol:symbol
                                                                     size:18
                                                                   weight:UIImageSymbolWeightBold]];
        icon.tintColor = tint;
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        icon.contentMode = UIViewContentModeScaleAspectFit;
        UILabel *label = [UI label:title
                              font:[UI font:12 weight:UIFontWeightBlack wide:NO]
                             color:UIColor.whiteColor
                             align:NSTextAlignmentCenter];
        UIStackView *content = [UI stack:@[ icon, label ]
                                    axis:UILayoutConstraintAxisVertical
                                 spacing:8
                               alignment:UIStackViewAlignmentCenter];
        content.userInteractionEnabled = NO;
        [self addSubview:content];
        [NSLayoutConstraint activateConstraints:@[
            [content.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [content.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [content.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-8],
            [icon.heightAnchor constraintEqualToConstant:22]
        ]];
        self.isAccessibilityElement = YES;
        self.accessibilityLabel = title;
        self.accessibilityTraits = UIAccessibilityTraitButton;
        [self addTarget:self action:@selector(tapped) forControlEvents:RacePrimaryAction];
    }
    return self;
}
- (void)tapped {
    [UI haptic:RaceFeedbackStyleLight intensity:nil];
    if (self.onTap) self.onTap();
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.12
                     animations:^{
                         self.transform =
                             highlighted ? CGAffineTransformMakeScale(0.96, 0.96) : CGAffineTransformIdentity;
                         self.backgroundColor = highlighted ? UI.cardRaised : UI.card;
                     }];
}
@end
@implementation PageDots {
    UIStackView *_stack;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.userInteractionEnabled = NO;
        _stack = [UI stack:@[]
                      axis:UILayoutConstraintAxisHorizontal
                   spacing:ShopPageDotSize
                 alignment:UIStackViewAlignmentCenter];
        [self addSubview:_stack];
        [NSLayoutConstraint activateConstraints:@[
            [_stack.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_stack.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
            [self.heightAnchor constraintEqualToConstant:8]
        ]];
    }
    return self;
}
- (void)setCount:(NSInteger)count current:(NSInteger)current {
    if (_stack.arrangedSubviews.count != count) {
        for (UIView *v in _stack.arrangedSubviews) [v removeFromSuperview];
        for (NSInteger i = 0; i < count; i++) {
            UIView *dot = [UIView new];
            dot.layer.cornerRadius = 3;
            dot.translatesAutoresizingMaskIntoConstraints = NO;
            [dot.heightAnchor constraintEqualToConstant:ShopPageDotSize].active = YES;
            NSLayoutConstraint *w = [dot.widthAnchor constraintEqualToConstant:ShopPageDotSize];
            w.identifier = @"w";
            w.active = YES;
            [_stack addArrangedSubview:dot];
        }
    }
    for (NSUInteger i = 0; i < _stack.arrangedSubviews.count; i++) {
        UIView *dot = _stack.arrangedSubviews[i];
        BOOL on = i == current;
        for (NSLayoutConstraint *c in dot.constraints)
            if ([c.identifier isEqualToString:@"w"])
                c.constant = on ? ShopPageDotSelectedWidth : ShopPageDotSize;
        dot.backgroundColor = on ? UI.cyan : [UIColor colorWithWhite:1 alpha:0.22];
    }
    [UIView animateWithDuration:0.2 animations:^{ [self layoutIfNeeded]; }];
}
@end
@implementation SegmentSwitch {
    NSMutableArray<UIButton *> *_buttons;
    UIView *_thumb;
}
- (instancetype)initWithTitles:(NSArray<NSString *> *)titles {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = UI.card;
        self.layer.cornerRadius = 12;
        self.layer.borderWidth = 1;
        self.layer.borderColor = UI.hairline.CGColor;
        _thumb = [UIView new];
        _thumb.backgroundColor = UI.cyan;
        _thumb.layer.cornerRadius = 9;
        [self addSubview:_thumb];
        _buttons = [NSMutableArray new];
        for (NSString *title in titles) {
            UIButton *b = RaceMakeButton(UIButtonTypeCustom);
            b.layer.cornerRadius = 9;
            [b setTitle:title forState:UIControlStateNormal];
            b.titleLabel.font = [UI font:12 weight:UIFontWeightBlack wide:YES];
            b.tag = _buttons.count;
            [b addTarget:self action:@selector(tapped:) forControlEvents:RacePrimaryAction];
            [_buttons addObject:b];
        }
        UIStackView *row = [UI stack:_buttons
                                axis:UILayoutConstraintAxisHorizontal
                             spacing:0
                           alignment:UIStackViewAlignmentFill];
        row.distribution = UIStackViewDistributionFillEqually;
        [self addSubview:row];
        [NSLayoutConstraint activateConstraints:@[
            [self.heightAnchor constraintEqualToConstant:44],
            [row.topAnchor constraintEqualToAnchor:self.topAnchor],
            [row.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
            [row.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
            [row.trailingAnchor constraintEqualToAnchor:self.trailingAnchor]
        ]];
        [self select:0 notify:NO];
    }
    return self;
}
- (void)tapped:(UIButton *)b {
    [self select:b.tag notify:YES];
}
- (void)select:(NSInteger)i notify:(BOOL)notify {
    if (notify && i != _selectedIndex) [UI haptic:RaceFeedbackStyleLight intensity:nil];
    _selectedIndex = i;
    for (NSUInteger k = 0; k < _buttons.count; k++) {
        UIButton *b = _buttons[k];
        [b setTitleColor:k == i ? UI.ink : UI.dim forState:UIControlStateNormal];
        b.accessibilityTraits = UIAccessibilityTraitButton | (k == i ? UIAccessibilityTraitSelected : 0);
    }
    [UIView animateWithDuration:0.25
                          delay:0
         usingSpringWithDamping:0.85
          initialSpringVelocity:0
                        options:0
                     animations:^{
                         [self setNeedsLayout];
                         [self layoutIfNeeded];
                     }
                     completion:nil];
    if (notify && self.onChange) self.onChange(i);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    if (!_buttons.count) return;
    CGFloat w = self.bounds.size.width / _buttons.count;
    _thumb.frame = CGRectMake(_selectedIndex * w + 4, 4, w - 8, self.bounds.size.height - 8);
}
@end
@implementation SheetController {
    UIView *_content, *_dim;
    CardView *_card;
}
- (instancetype)initWithContent:(UIView *)content {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _content = content;
        _card = [[CardView alloc] initWithRaised:YES];
        _dim = [UIView new];
        self.modalPresentationStyle = UIModalPresentationOverFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    _dim.backgroundColor = [UIColor colorWithRed:0 green:0.01 blue:0.03 alpha:0.7];
    _dim.frame = self.view.bounds;
    _dim.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_dim addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                       action:@selector(closeTapped)]];
    [self.view addSubview:_dim];
    [self.view addSubview:_card];
    CircleButton *close = [[CircleButton alloc] initWithSymbol:@"xmark" size:36];
    close.accessibilityLabel = @"Close";
    __weak typeof(self) weak = self;
    close.onTap = ^{ [weak closeTapped]; };
    _content.translatesAutoresizingMaskIntoConstraints = NO;
    UIScrollView *scroll = [UI scrollColumn:_content centered:NO];
    [_card addSubview:scroll];
    [_card addSubview:close];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *width = [_card.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-64];
    width.priority = UILayoutPriorityDefaultHigh;
    NSLayoutConstraint *fit = [scroll.heightAnchor constraintEqualToAnchor:_content.heightAnchor constant:8];
    fit.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        [_card.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
        [_card.centerYAnchor constraintEqualToAnchor:safe.centerYAnchor],
        [_card.topAnchor constraintGreaterThanOrEqualToAnchor:safe.topAnchor constant:8],
        [_card.bottomAnchor constraintLessThanOrEqualToAnchor:safe.bottomAnchor constant:-8],
        [_card.widthAnchor constraintLessThanOrEqualToConstant:720], width,
        [close.topAnchor constraintEqualToAnchor:_card.topAnchor constant:8],
        [close.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-10],
        [scroll.topAnchor constraintEqualToAnchor:close.bottomAnchor],
        [scroll.leadingAnchor constraintEqualToAnchor:_card.leadingAnchor constant:18],
        [scroll.trailingAnchor constraintEqualToAnchor:_card.trailingAnchor constant:-18],
        [scroll.bottomAnchor constraintEqualToAnchor:_card.bottomAnchor constant:-14], fit
    ]];
}
- (void)closeTapped {
    [self closeThen:nil];
}
- (void)closeThen:(void (^)(void))action {
    void (^dismiss)(void) = self.onDismiss;
    [self dismissViewControllerAnimated:YES
                             completion:^{
                                 if (dismiss) dismiss();
                                 if (action) action();
                             }];
}
+ (instancetype)confirmTitle:(NSString *)title
                     message:(NSString *)message
                     confirm:(NSString *)confirm
                        tint:(UIColor *)tint
                      cancel:(NSString *)cancel
                      action:(void (^)(void))action {
    UILabel *heading = [UI label:title
                            font:[UI font:22 weight:UIFontWeightBlack wide:YES]
                           color:UIColor.whiteColor
                           align:NSTextAlignmentLeft];
    heading.numberOfLines = 2;
    UILabel *body = [UI body:message size:14 color:UI.dim];
    GlowButton *go = [[GlowButton alloc] initWithTitle:confirm tint:tint filled:YES size:15];
    [go.heightAnchor constraintEqualToConstant:48].active = YES;
    NSMutableArray *buttons = [NSMutableArray arrayWithObject:go];
    GlowButton *cancelButton = nil;
    if (cancel) {
        cancelButton = [[GlowButton alloc] initWithTitle:cancel
                                                    tint:[UIColor colorWithWhite:1 alpha:0.7]
                                                  filled:NO
                                                    size:13];
        [cancelButton.heightAnchor constraintEqualToConstant:48].active = YES;
        [buttons insertObject:cancelButton atIndex:0];
    }
    UIStackView *actions = [UI stack:buttons
                                axis:UILayoutConstraintAxisHorizontal
                             spacing:10
                           alignment:UIStackViewAlignmentFill];
    actions.distribution = UIStackViewDistributionFillEqually;
    UIStackView *stack = [UI stack:@[ heading, body, actions ]
                              axis:UILayoutConstraintAxisVertical
                           spacing:12
                         alignment:UIStackViewAlignmentFill];
    SheetController *sheet = [[self alloc] initWithContent:stack];
    __weak SheetController *weak = sheet;
    go.onTap = ^{ [weak closeThen:action]; };
    cancelButton.onTap = ^{ [weak closeThen:nil]; };
    return sheet;
}
@end
@implementation Toast
+ (void)show:(NSString *)text in:(UIView *)view color:(UIColor *)color {
    UILabel *label = [UI label:text
                          font:[UI font:12 weight:UIFontWeightBlack wide:YES]
                         color:UI.ink
                         align:NSTextAlignmentCenter];
    UIView *pill = [UIView new];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = color;
    pill.layer.cornerRadius = 18;
    [pill addSubview:label];
    [view addSubview:pill];
    [NSLayoutConstraint activateConstraints:@[
        [pill.centerXAnchor constraintEqualToAnchor:view.centerXAnchor],
        [pill.topAnchor constraintEqualToAnchor:view.safeAreaLayoutGuide.topAnchor constant:64],
        [pill.heightAnchor constraintEqualToConstant:36],
        [pill.widthAnchor constraintLessThanOrEqualToAnchor:view.widthAnchor constant:-40],
        [label.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:18],
        [label.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-18],
        [label.centerYAnchor constraintEqualToAnchor:pill.centerYAnchor]
    ]];
    pill.alpha = 0;
    pill.transform = CGAffineTransformMakeTranslation(0, -12);
    [UIView animateWithDuration:0.25
                     animations:^{
                         pill.alpha = 1;
                         pill.transform = CGAffineTransformIdentity;
                     }];
    [UIView animateWithDuration:0.3
        delay:2
        options:0
        animations:^{ pill.alpha = 0; }
        completion:^(BOOL done) { [pill removeFromSuperview]; }];
    UIAccessibilityPostNotification(UIAccessibilityAnnouncementNotification, text);
}
@end
