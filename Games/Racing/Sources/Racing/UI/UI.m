#import "UI.h"
#import <QuartzCore/QuartzCore.h>

@implementation UI
+ (UIColor *)cyan {
    return [Skin color:@"ink"];
}
+ (UIColor *)magenta {
    return [Skin color:@"accent"];
}
+ (UIColor *)amber {
    return [Skin color:@"amber"];
}
+ (UIColor *)ink {
    return [Skin color:@"background"];
}
+ (UIColor *)panel {
    return [[Skin color:@"panel"] colorWithAlphaComponent:0.92];
}
+ (UIColor *)dim {
    return [UIColor colorWithWhite:1 alpha:0.55];
}
+ (UIFont *)font:(CGFloat)size weight:(UIFontWeight)weight wide:(BOOL)wide {
    return [UIFont systemFontOfSize:size
                             weight:weight
                              width:wide ? UIFontWidthExpanded : UIFontWidthStandard];
}
+ (UIFont *)digits:(CGFloat)size weight:(UIFontWeight)weight {
    return [UIFont monospacedDigitSystemFontOfSize:size weight:weight];
}
+ (UIColor *)color:(simd_float3)c {
    return [UIColor colorWithRed:c.x green:c.y blue:c.z alpha:1];
}
+ (UILabel *)label:(NSString *)text
              font:(UIFont *)font
             color:(UIColor *)color
             align:(NSTextAlignment)alignment {
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = font;
    label.textColor = color;
    label.textAlignment = alignment;
    label.adjustsFontSizeToFitWidth = YES;
    label.minimumScaleFactor = 0.6;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    return label;
}
+ (NSString *)time:(NSNumber *)time {
    if (!time) return @"--:--.--";
    float t = MAX(0, time.floatValue);
    return [NSString stringWithFormat:@"%d:%05.2f", (int)t / 60, fmodf(t, 60)];
}
+ (NSString *)ordinal:(NSInteger)n {
    switch (n) {
    case 1:
        return @"1ST";
    case 2:
        return @"2ND";
    case 3:
        return @"3RD";
    default:
        return [NSString stringWithFormat:@"%ldTH", (long)n];
    }
}
@end

UIButton *RaceMakeButton(UIButtonType type) {
#if TARGET_OS_TV
    return [[RaceFocusButton alloc] initWithFrame:CGRectZero];
#else
    return [UIButton buttonWithType:type];
#endif
}

@implementation RaceFocusButton {
#if TARGET_OS_TV
    CALayer *_focusOutline;
    CAShapeLayer *_darkKeyline, *_whiteKeyline;
#endif
}
#if TARGET_OS_TV
- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.focused || _focusOutline) [self updateFocusOutline:self.focused];
}
- (void)updateFocusOutline:(BOOL)focused {
    if (!focused) { _focusOutline.hidden = YES; return; }
    if (!_focusOutline) {
        _focusOutline = [CALayer layer];
        _focusOutline.name = @"controller-focus";
        _focusOutline.zPosition = 100;
        _darkKeyline = [CAShapeLayer layer];
        _darkKeyline.fillColor = nil;
        _darkKeyline.strokeColor = UIColor.blackColor.CGColor;
        _darkKeyline.lineWidth = 8;
        _whiteKeyline = [CAShapeLayer layer];
        _whiteKeyline.fillColor = nil;
        _whiteKeyline.strokeColor = UIColor.whiteColor.CGColor;
        _whiteKeyline.lineWidth = 4;
        [_focusOutline addSublayer:_darkKeyline];
        [_focusOutline addSublayer:_whiteKeyline];
        [self.layer addSublayer:_focusOutline];
    }
    CGRect rect = CGRectInset((CGRect){CGPointZero, self.bounds.size}, 4, 4);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _focusOutline.frame = self.bounds;
    _darkKeyline.frame = _focusOutline.bounds;
    _whiteKeyline.frame = _focusOutline.bounds;
    _focusOutline.hidden = CGRectIsEmpty(rect);
    if (!_focusOutline.hidden) {
        // Draw inside the item so scrolling columns do not clip the highlight.
        CGFloat radius = MAX(4, self.layer.cornerRadius - 2);
        CGPathRef path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius].CGPath;
        _darkKeyline.path = path;
        _whiteKeyline.path = path;
    }
    [CATransaction commit];
}
- (void)didUpdateFocusInContext:(UIFocusUpdateContext *)context
      withAnimationCoordinator:(UIFocusAnimationCoordinator *)coordinator {
    [super didUpdateFocusInContext:context withAnimationCoordinator:coordinator];
    [self updateFocusOutline:context.nextFocusedItem == self];
}
#endif
@end

@implementation GlowButton
- (instancetype)initWithTitle:(NSString *)title tint:(UIColor *)tint filled:(BOOL)filled size:(CGFloat)size {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        [self setTitle:title forState:UIControlStateNormal];
        self.titleLabel.font = [UI font:size weight:UIFontWeightHeavy wide:YES];
        self.titleLabel.adjustsFontSizeToFitWidth = YES;
        self.titleLabel.minimumScaleFactor = 0.6;
        self.layer.cornerRadius = Skin.cornerRadius;
        [self restyleTint:tint filled:filled];
        [self addTarget:self action:@selector(tapped) forControlEvents:RacePrimaryAction];
    }
    return self;
}
- (void)setTitleText:(NSString *)title {
    [self setTitle:title forState:UIControlStateNormal];
}
- (void)restyleTint:(UIColor *)tint filled:(BOOL)filled {
    [self setTitleColor:filled ? UI.ink : tint forState:UIControlStateNormal];
    self.backgroundColor = filled ? tint : [tint colorWithAlphaComponent:ScreenSkinTintOpacity];
    self.layer.borderWidth = filled ? 0 : ScreenSkinOutlineWidth;
    self.layer.borderColor = [tint colorWithAlphaComponent:ScreenSkinOutlineOpacity].CGColor;
    [Skin glow:self.layer color:tint on:filled];
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    [UIView animateWithDuration:0.1
                     animations:^{
                         self.transform =
                             highlighted ? CGAffineTransformMakeScale(0.97, 0.97) : CGAffineTransformIdentity;
                         self.alpha = highlighted ? 0.8 : (self.enabled ? 1 : ScreenSkinDisabledOpacity);
                     }];
}
- (void)setEnabled:(BOOL)enabled {
    [super setEnabled:enabled];
    self.alpha = enabled ? 1 : ScreenSkinDisabledOpacity;
}
- (void)tapped {
    [UI haptic:RaceFeedbackStyleLight intensity:nil];
    if (self.onTap) self.onTap();
}
@end

@implementation TrackMapView {
    CAShapeLayer *_line;
    NSMutableArray<NSValue *> *_normalized;
    NSMutableArray<CALayer *> *_dots;
    CGFloat _aspect;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.userInteractionEnabled = NO;
        _aspect = 1;
        _normalized = [NSMutableArray new];
        _dots = [NSMutableArray new];
        _lineColor = UIColor.whiteColor;
        _line = [CAShapeLayer layer];
        _line.fillColor = nil;
        _line.strokeColor = _lineColor.CGColor;
        _line.lineWidth = 2.5;
        _line.lineJoin = kCALineJoinRound;
        [self.layer addSublayer:_line];
    }
    return self;
}
- (void)setLineColor:(UIColor *)color {
    _lineColor = color;
    _line.strokeColor = color.CGColor;
}
- (void)setTrack:(TrackPath *)path every:(NSInteger)stride {
    [_normalized removeAllObjects];
    if (stride <= 0) return;
    for (NSInteger i = 0; i < path.stepCount; i += stride) {
        simd_float2 p = [path minimapPositionFor:path.samples[i].position];
        [_normalized addObject:[NSValue valueWithCGPoint:CGPointMake(p.x, p.y)]];
    }
    _aspect = (path.boundsMax.x - path.boundsMin.x) / MAX(1, path.boundsMax.y - path.boundsMin.y);
    [self setNeedsLayout];
}
- (CGPoint)place:(CGPoint)p {
    CGRect inset = CGRectInset(self.bounds, 6, 6);
    CGSize size = inset.size;
    if (size.width / MAX(size.height, 1) > _aspect)
        size.width = size.height * _aspect;
    else
        size.height = size.width / _aspect;
    return CGPointMake(CGRectGetMidX(inset) - size.width / 2 + p.x * size.width,
                       CGRectGetMidY(inset) - size.height / 2 + p.y * size.height);
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _line.frame = self.bounds;
    if (!_normalized.count) {
        _line.path = nil;
        return;
    }
    CGMutablePathRef path = CGPathCreateMutable();
    CGPoint p = [self place:_normalized[0].CGPointValue];
    CGPathMoveToPoint(path, NULL, p.x, p.y);
    for (NSUInteger i = 1; i < _normalized.count; i++) {
        p = [self place:_normalized[i].CGPointValue];
        CGPathAddLineToPoint(path, NULL, p.x, p.y);
    }
    CGPathCloseSubpath(path);
    _line.path = path;
    CGPathRelease(path);
}
- (void)setDots:(NSData *)items {
    NSUInteger count = items.length / sizeof(HUDDot);
    const HUDDot *values = items.bytes;
    while (_dots.count < count) {
        CALayer *dot = [CALayer layer];
        [self.layer addSublayer:dot];
        [_dots addObject:dot];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger i = 0; i < _dots.count; i++) {
        CALayer *dot = _dots[i];
        if (i >= count) {
            dot.hidden = YES;
            continue;
        }
        HUDDot item = values[i];
        CGFloat r = item.isPlayer ? 5 : 3.5;
        CGPoint c = [self place:CGPointMake(item.position.x, item.position.y)];
        dot.hidden = NO;
        dot.frame = CGRectMake(c.x - r, c.y - r, r * 2, r * 2);
        dot.cornerRadius = r;
        dot.backgroundColor = (item.isPlayer ? UIColor.whiteColor : [UI color:item.color]).CGColor;
        dot.borderWidth = item.isPlayer ? 1.5 : 0;
        dot.borderColor = UI.cyan.CGColor;
    }
    [CATransaction commit];
}
@end
