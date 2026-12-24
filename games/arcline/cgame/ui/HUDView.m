#import "UI.h"

@implementation HUDView {
    UILabel *_position, *_positionOf, *_lap, *_time, *_speed, *_unit, *_banner, *_note, *_hint;
    TrackMapView *_map;
    NSInteger _noteToken, _bannerToken;
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.opaque = NO;
        self.backgroundColor = UIColor.clearColor;
        _position = [UI label:@""
                         font:[UI font:44 weight:UIFontWeightBlack wide:YES]
                        color:UIColor.whiteColor
                        align:NSTextAlignmentLeft];
        _positionOf = [UI label:@""
                           font:[UI font:13 weight:UIFontWeightBold wide:YES]
                          color:UI.dim
                          align:NSTextAlignmentLeft];
        _lap = [UI label:@""
                    font:[UI font:15 weight:UIFontWeightHeavy wide:YES]
                   color:UIColor.whiteColor
                   align:NSTextAlignmentRight];
        _time = [UI label:@""
                     font:[UI digits:15 weight:UIFontWeightSemibold]
                    color:UI.dim
                    align:NSTextAlignmentRight];
        _speed = [UI label:@"0"
                      font:[UI digits:40 weight:UIFontWeightBlack]
                     color:UIColor.whiteColor
                     align:NSTextAlignmentCenter];
        _unit = [UI label:@"KM/H"
                     font:[UI font:10 weight:UIFontWeightBold wide:YES]
                    color:UI.dim
                    align:NSTextAlignmentCenter];
        _banner = [UI label:@""
                       font:[UI font:64 weight:UIFontWeightBlack wide:YES]
                      color:UIColor.whiteColor
                      align:NSTextAlignmentCenter];
        _note = [UI label:@""
                     font:[UI font:17 weight:UIFontWeightHeavy wide:YES]
                    color:UI.cyan
                    align:NSTextAlignmentCenter];
        _hint = [UI label:@""
                     font:[UI font:10 weight:UIFontWeightBold wide:NO]
                    color:UIColor.whiteColor
                    align:NSTextAlignmentCenter];
        _map = [TrackMapView new];
        NSArray *labels = @[ _position, _positionOf, _lap, _time, _speed, _unit, _banner, _note, _hint ];
        for (UILabel *label in labels) {
            [self addSubview:label];
            label.layer.shadowColor = UIColor.blackColor.CGColor;
            label.layer.shadowOpacity = 0.9;
            label.layer.shadowRadius = 4;
            label.layer.shadowOffset = CGSizeZero;
        }
        [self addSubview:_map];
        _banner.alpha = 0;
        _note.alpha = 0;
        _map.lineColor = [UIColor colorWithWhite:1 alpha:0.55];
        UILayoutGuide *safe = self.safeAreaLayoutGuide;
        [NSLayoutConstraint activateConstraints:@[
            [_position.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:16],
            [_position.topAnchor constraintEqualToAnchor:safe.topAnchor constant:2],
            [_positionOf.leadingAnchor constraintEqualToAnchor:_position.trailingAnchor constant:7],
            [_positionOf.lastBaselineAnchor constraintEqualToAnchor:_position.lastBaselineAnchor],
            [_lap.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-64],
            [_lap.topAnchor constraintEqualToAnchor:safe.topAnchor constant:10],
            [_time.trailingAnchor constraintEqualToAnchor:_lap.trailingAnchor],
            [_time.topAnchor constraintEqualToAnchor:_lap.bottomAnchor constant:2],
            [_speed.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_speed.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4],
            [_unit.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_unit.topAnchor constraintEqualToAnchor:_speed.bottomAnchor constant:-4],
            [_map.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-10],
            [_map.topAnchor constraintEqualToAnchor:_time.bottomAnchor constant:10],
            [_map.widthAnchor constraintEqualToConstant:76],
            [_map.heightAnchor constraintEqualToConstant:76],
            [_banner.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_banner.centerYAnchor constraintEqualToAnchor:self.centerYAnchor constant:-45],
            [_banner.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-24],
            [_note.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_note.topAnchor constraintEqualToAnchor:_unit.bottomAnchor constant:18],
            [_note.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-24],
            [_hint.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
            [_hint.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-18],
            [_hint.widthAnchor constraintLessThanOrEqualToAnchor:self.widthAnchor constant:-24]
        ]];
    }
    return self;
}
- (void)setTrack:(TrackPath *)path {
    [_map setTrack:path every:6];
}
- (void)update:(HUDState *)state {
    _position.text = [NSString stringWithFormat:@"%ld", (long)state.position];
    _positionOf.text = [NSString stringWithFormat:@"/ %ld", (long)state.count];
    _lap.text = [NSString stringWithFormat:@"LAP %ld/%ld", (long)state.lap, (long)state.laps];
    _time.text = [UI time:@(state.raceTime)];
    _speed.text = [NSString stringWithFormat:@"%d", (int)state.speedKMH];
    _speed.textColor = state.boosting ? UI.amber : UIColor.whiteColor;
    [_map setDots:state.dots];
}
- (void)flash:(NSString *)text color:(UIColor *)color hold:(NSTimeInterval)hold {
    NSInteger token = ++_bannerToken;
    _banner.text = text;
    _banner.textColor = color;
    _banner.alpha = 1;
    _banner.transform = CGAffineTransformMakeScale(1.5, 1.5);
    [UIView animateWithDuration:0.18 animations:^{ self->_banner.transform = CGAffineTransformIdentity; }];
    [UIView animateWithDuration:0.3
                          delay:hold
                        options:0
                     animations:^{
                         if (token == self->_bannerToken) self->_banner.alpha = 0;
                     }
                     completion:nil];
}
- (void)announce:(NSString *)text color:(UIColor *)color hold:(NSTimeInterval)hold {
    NSInteger token = ++_noteToken;
    _note.text = text;
    _note.textColor = color;
    _note.alpha = 1;
    [UIView animateWithDuration:0.3
                          delay:hold
                        options:0
                     animations:^{
                         if (token == self->_noteToken) self->_note.alpha = 0;
                     }
                     completion:nil];
}
- (void)setControlHint:(NSString *)text {
    if (![_hint.text isEqualToString:text]) _hint.text = text;
}
- (void)setHintVisible:(BOOL)visible {
    [UIView animateWithDuration:0.4 animations:^{ self->_hint.alpha = visible ? 1 : 0; }];
}
@end

@implementation ResultLine
- (instancetype)initWithTitle:(NSString *)title value:(NSString *)value color:(UIColor *)color {
    if ((self = [super init])) {
        _title = [title copy];
        _value = [value copy];
        _color = color;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[ResultLine allocWithZone:zone] initWithTitle:_title value:_value color:_color];
}
@end
@implementation PanelRow
- (instancetype)initWithLeft:(NSString *)left right:(NSString *)right highlight:(BOOL)highlight {
    if ((self = [super init])) {
        _left = [left copy];
        _right = [right copy];
        _highlight = highlight;
    }
    return self;
}
@end
@implementation PanelView
+ (UIView *)line:(NSString *)left right:(NSString *)right color:(UIColor *)color {
    UILabel *label = [UI label:left
                          font:[UI font:13 weight:UIFontWeightBold wide:NO]
                         color:UIColor.whiteColor
                         align:NSTextAlignmentLeft];
    UILabel *value = [UI label:right
                          font:[UI digits:14 weight:UIFontWeightSemibold]
                         color:color
                         align:NSTextAlignmentRight];
    value.numberOfLines = 2;
    [value setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
    return [UI stack:@[ label, value ]
                axis:UILayoutConstraintAxisHorizontal
             spacing:8
           alignment:UIStackViewAlignmentCenter];
}
- (instancetype)initWithTitle:(NSString *)title
                     subtitle:(NSString *)subtitle
                         rows:(NSArray<PanelRow *> *)rows
                        money:(NSArray<ResultLine *> *)money
                      buttons:(NSArray<GlowButton *> *)buttons {
    return [self initWithTitle:title subtitle:subtitle rows:rows money:money story:nil buttons:buttons];
}
- (instancetype)initWithTitle:(NSString *)title
                     subtitle:(NSString *)subtitle
                         rows:(NSArray<PanelRow *> *)rows
                        money:(NSArray<ResultLine *> *)money
                        story:(CareerLine *)story
                      buttons:(NSArray<GlowButton *> *)buttons {
    if ((self = [super initWithFrame:CGRectZero])) {
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        self.backgroundColor = [UIColor colorWithRed:0.01 green:0.02 blue:0.05 alpha:0.82];
        NSMutableArray *standingRows = [NSMutableArray new], *payoutRows = [NSMutableArray new];
        for (PanelRow *row in rows)
            [standingRows addObject:[PanelView line:row.left
                                              right:row.right
                                              color:row.highlight ? UI.cyan : UIColor.whiteColor]];
        if (story) [payoutRows addObject:[[CareerDialogueView alloc] initWithLine:story compact:YES]];
        for (ResultLine *line in money)
            [payoutRows addObject:[PanelView line:line.title right:line.value color:line.color]];
        UIStackView *standings = [UI stack:standingRows
                                      axis:UILayoutConstraintAxisVertical
                                   spacing:8
                                 alignment:UIStackViewAlignmentFill];
        UIStackView *payouts = [UI stack:payoutRows
                                    axis:UILayoutConstraintAxisVertical
                                 spacing:8
                               alignment:UIStackViewAlignmentFill];
        UIStackView *actions = [UI stack:buttons
                                    axis:UILayoutConstraintAxisHorizontal
                                 spacing:8
                               alignment:UIStackViewAlignmentFill];
        actions.distribution = UIStackViewDistributionFillEqually;
        [actions.heightAnchor constraintEqualToConstant:48].active = YES;
        UIView *content;
        if (!standingRows.count && !payoutRows.count)
            content = [UI scrollColumn:actions centered:YES];
        else {
            UIView *results = !standingRows.count ? [UI scrollColumn:payouts centered:NO]
                              : !payoutRows.count ? [UI scrollColumn:standings centered:NO]
                                             : [UI columns:[UI scrollColumn:standings centered:NO]
                                                       trailing:[UI scrollColumn:payouts centered:NO]
                                                   leadingShare:0.5
                                                        spacing:20
                                                      alignment:UIStackViewAlignmentFill];
            content = [UI stack:@[ results, actions ]
                           axis:UILayoutConstraintAxisVertical
                        spacing:12
                      alignment:UIStackViewAlignmentFill];
        }
        ScreenTreeView *screen =
            [[ScreenTreeView alloc] initNamed:@"overlay"
                                       values:@{@"title" : title, @"kicker" : subtitle ?: @""}
                                        views:@{@"content" : content}];
        screen.frame = self.bounds;
        screen.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        if (screen) [self addSubview:screen];
    }
    return self;
}
@end
