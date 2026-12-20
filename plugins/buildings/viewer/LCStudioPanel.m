#import "LCStudioPanel.h"
#import <errno.h>
#import <math.h>

/// The clip view is flipped. A document that is not flipped pins its top
/// anchor to the visual bottom, so the form would sit above the footer.
@interface LCFlippedView : NSView
@end

@implementation LCFlippedView
- (BOOL)isFlipped { return YES; }
@end

// Names and order match LCDistrictPlan in LCDistrictPreview.swift.
static const float kWidthMin = 8.f;
static const float kWidthMax = 60.f;
static const float kStoreyMin = 2.80f;
static const float kStoreyMax = 4.60f;
static const float kGapMin = 0.40f;
static const float kGapMax = 4.f;
static const int kFloorsMin = 2;
static const int kFloorsMax = 24;

@interface LCStudioPanel ()
@property (nonatomic, strong) NSView *rule;
@property (nonatomic, strong) NSScrollView *scroll;
@property (nonatomic, strong) NSView *documentView;
@property (nonatomic, strong) NSStackView *stack;
@property (nonatomic, strong) NSStackView *streetSection;
@property (nonatomic, strong) NSPopUpButton *stylePopup;
@property (nonatomic, strong) NSPopUpButton *usePopup;
@property (nonatomic, strong) NSSegmentedControl *wallControl;
@property (nonatomic, strong) NSSlider *widthSlider;
@property (nonatomic, strong) NSSlider *storeySlider;
@property (nonatomic, strong) NSSlider *gapSlider;
@property (nonatomic, strong) NSStepper *floorStepper;
@property (nonatomic, strong) NSSegmentedControl *rowControl;
@property (nonatomic, strong) NSTextField *widthValue;
@property (nonatomic, strong) NSTextField *floorValue;
@property (nonatomic, strong) NSTextField *storeyValue;
@property (nonatomic, strong) NSTextField *heightValue;
@property (nonatomic, strong) NSTextField *gapValue;
@property (nonatomic, strong) NSTextField *seedField;
@property (nonatomic, strong) NSTextField *plateHeading;
@property (nonatomic, strong) NSTextField *platesLabel;
@property (nonatomic, assign) uint32_t appliedSeed;
@property (nonatomic, assign) BOOL presentsRow;
@end

@implementation LCStudioPanel

+ (NSArray<NSString *> *)styleNames {
    return @[@"tenement", @"stucco", @"office", @"factory", @"weathered", @"modern", @"villa", @"historic"];
}

+ (NSArray<NSString *> *)useNames {
    return @[@"enclosed", @"retail", @"hotel", @"apartments"];
}

+ (NSString *)displayNameForKey:(NSString *)name {
    if (name.length == 0) {
        return @"";
    }
    NSString *head = [[name substringToIndex:1] localizedUppercaseString];
    return [head stringByAppendingString:[name substringFromIndex:1]];
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        self.material = NSVisualEffectMaterialSidebar;
        self.blendingMode = NSVisualEffectBlendingModeBehindWindow;
        self.state = NSVisualEffectStateFollowsWindowActiveState;
        _appliedSeed = 1;
        [self build];
    }
    return self;
}

- (void)build {
    self.rule = [[NSView alloc] initWithFrame:NSZeroRect];
    self.rule.translatesAutoresizingMaskIntoConstraints = NO;
    self.rule.wantsLayer = YES;
    [self addSubview:self.rule];

    self.scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    self.scroll.translatesAutoresizingMaskIntoConstraints = NO;
    self.scroll.drawsBackground = NO;
    self.scroll.borderType = NSNoBorder;
    self.scroll.hasVerticalScroller = YES;
    self.scroll.autohidesScrollers = YES;
    self.scroll.automaticallyAdjustsContentInsets = NO;
    [self addSubview:self.scroll];

    self.documentView = [[LCFlippedView alloc] initWithFrame:NSZeroRect];
    self.scroll.documentView = self.documentView;
    self.documentView.translatesAutoresizingMaskIntoConstraints = NO;

    self.stack = [[NSStackView alloc] initWithFrame:NSZeroRect];
    self.stack.translatesAutoresizingMaskIntoConstraints = NO;
    self.stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.stack.alignment = NSLayoutAttributeLeading;
    self.stack.spacing = 8;
    self.stack.detachesHiddenViews = YES;
    [self.documentView addSubview:self.stack];

    NSTextField *foot = [NSTextField labelWithString:@"Drag to orbit. Scroll to zoom."];
    foot.translatesAutoresizingMaskIntoConstraints = NO;
    foot.font = [NSFont systemFontOfSize:11 weight:NSFontWeightRegular];
    foot.textColor = [NSColor tertiaryLabelColor];
    [self addSubview:foot];

    NSBox *footRule = [[NSBox alloc] initWithFrame:NSZeroRect];
    footRule.boxType = NSBoxSeparator;
    footRule.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:footRule];

    NSTextField *building = [self heading:@"BUILDING"];
    [self addArranged:building span:NO];
    self.stylePopup = [self popupWithNames:[LCStudioPanel styleNames]];
    [self addArranged:self.stylePopup span:YES];
    self.usePopup = [self popupWithNames:[LCStudioPanel useNames]];
    [self addArranged:self.usePopup span:YES];
    self.wallControl = [self segments:@[@"Front", @"Return"] tags:@[@0, @1]];
    [self addArranged:self.wallControl span:YES];

    NSTextField *size = [self heading:@"SIZE"];
    [self addArranged:size span:NO];
    self.widthValue = [self readout];
    NSStackView *widthRow = [self titledRow:@"Width" value:self.widthValue extra:nil];
    [self addArranged:widthRow span:YES];
    self.widthSlider = [self sliderMin:kWidthMin max:kWidthMax];
    [self addArranged:self.widthSlider span:YES];
    self.floorValue = [self readout];
    self.floorStepper = [[NSStepper alloc] initWithFrame:NSZeroRect];
    self.floorStepper.minValue = kFloorsMin;
    self.floorStepper.maxValue = kFloorsMax;
    self.floorStepper.increment = 1;
    self.floorStepper.valueWraps = NO;
    self.floorStepper.controlSize = NSControlSizeRegular;
    self.floorStepper.target = self;
    self.floorStepper.action = @selector(edited:);
    NSStackView *floorRow = [self titledRow:@"Floors" value:self.floorValue extra:self.floorStepper];
    [self addArranged:floorRow span:YES];
    self.storeyValue = [self readout];
    NSStackView *storeyRow = [self titledRow:@"Storey" value:self.storeyValue extra:nil];
    [self addArranged:storeyRow span:YES];
    self.storeySlider = [self sliderMin:kStoreyMin max:kStoreyMax];
    [self addArranged:self.storeySlider span:YES];
    self.heightValue = [self readout];
    NSStackView *heightRow = [self titledRow:@"Height" value:self.heightValue extra:nil];
    [self addArranged:heightRow span:YES];

    self.streetSection = [[NSStackView alloc] initWithFrame:NSZeroRect];
    self.streetSection.orientation = NSUserInterfaceLayoutOrientationVertical;
    self.streetSection.alignment = NSLayoutAttributeLeading;
    self.streetSection.spacing = 8;
    self.streetSection.translatesAutoresizingMaskIntoConstraints = NO;
    NSTextField *street = [self heading:@"ROW"];
    [self.streetSection addArrangedSubview:street];
    self.rowControl = [self segments:@[@"3", @"5", @"7"] tags:@[@3, @5, @7]];
    [self.streetSection addArrangedSubview:self.rowControl];
    self.gapValue = [self readout];
    NSStackView *gapRow = [self titledRow:@"Gap" value:self.gapValue extra:nil];
    [self.streetSection addArrangedSubview:gapRow];
    self.gapSlider = [self sliderMin:kGapMin max:kGapMax];
    [self.streetSection addArrangedSubview:self.gapSlider];
    [self addArranged:self.streetSection span:YES];
    [self span:self.rowControl in:self.streetSection];
    [self span:gapRow in:self.streetSection];
    [self span:self.gapSlider in:self.streetSection];
    [self.streetSection setCustomSpacing:4 afterView:street];
    [self.streetSection setCustomSpacing:4 afterView:gapRow];

    NSTextField *seedHeading = [self heading:@"SEED"];
    [self addArranged:seedHeading span:NO];
    self.seedField = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.seedField.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    self.seedField.placeholderString = @"Seed";
    self.seedField.accessibilityLabel = @"Seed";
    self.seedField.target = self;
    self.seedField.action = @selector(seedCommitted:);
    self.seedField.cell.sendsActionOnEndEditing = YES;
    self.seedField.stringValue = @"1";
    [self addArranged:self.seedField span:YES];

    self.plateHeading = [self heading:@"PLATES"];
    [self addArranged:self.plateHeading span:NO];
    self.platesLabel = [[NSTextField alloc] initWithFrame:NSZeroRect];
    self.platesLabel.editable = NO;
    self.platesLabel.bezeled = NO;
    self.platesLabel.drawsBackground = NO;
    self.platesLabel.selectable = YES;
    self.platesLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightRegular];
    self.platesLabel.textColor = [NSColor secondaryLabelColor];
    self.platesLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.platesLabel.maximumNumberOfLines = 0;
    self.platesLabel.preferredMaxLayoutWidth = 240;
    self.platesLabel.cell.wraps = YES;
    ((NSTextFieldCell *)self.platesLabel.cell).scrollable = NO;
    self.platesLabel.stringValue = @"";
    [self.platesLabel setContentCompressionResistancePriority:NSLayoutPriorityRequired
                                                forOrientation:NSLayoutConstraintOrientationVertical];
    [self addArranged:self.platesLabel span:YES];

    [self.stack setCustomSpacing:4 afterView:building];
    [self.stack setCustomSpacing:18 afterView:self.wallControl];
    [self.stack setCustomSpacing:4 afterView:size];
    [self.stack setCustomSpacing:4 afterView:widthRow];
    [self.stack setCustomSpacing:4 afterView:storeyRow];
    [self.stack setCustomSpacing:18 afterView:heightRow];
    [self.stack setCustomSpacing:18 afterView:self.streetSection];
    [self.stack setCustomSpacing:4 afterView:seedHeading];
    [self.stack setCustomSpacing:18 afterView:self.seedField];
    [self.stack setCustomSpacing:4 afterView:self.plateHeading];

    [NSLayoutConstraint activateConstraints:@[
        [self.rule.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [self.rule.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.rule.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
        [self.rule.widthAnchor constraintEqualToConstant:1],

        [foot.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
        [foot.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        [foot.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-14],

        [footRule.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
        [footRule.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [footRule.bottomAnchor constraintEqualToAnchor:foot.topAnchor constant:-10],
        [footRule.heightAnchor constraintEqualToConstant:1],

        [self.scroll.leadingAnchor constraintEqualToAnchor:self.rule.trailingAnchor],
        [self.scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
        [self.scroll.topAnchor constraintEqualToAnchor:self.topAnchor],
        [self.scroll.bottomAnchor constraintEqualToAnchor:footRule.topAnchor],

        [self.documentView.leadingAnchor constraintEqualToAnchor:self.scroll.contentView.leadingAnchor],
        [self.documentView.trailingAnchor constraintEqualToAnchor:self.scroll.contentView.trailingAnchor],
        [self.documentView.topAnchor constraintEqualToAnchor:self.scroll.contentView.topAnchor],

        [self.stack.leadingAnchor constraintEqualToAnchor:self.documentView.leadingAnchor constant:16],
        [self.stack.trailingAnchor constraintEqualToAnchor:self.documentView.trailingAnchor constant:-16],
        [self.stack.topAnchor constraintEqualToAnchor:self.documentView.topAnchor constant:16],
        [self.stack.bottomAnchor constraintEqualToAnchor:self.documentView.bottomAnchor constant:-16],
    ]];
    [self refreshChrome];
    [self refreshReadouts];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self refreshChrome];
}

- (void)layout {
    [super layout];
    CGFloat width = NSWidth(self.stack.bounds);
    if (width > 40 && fabs(self.platesLabel.preferredMaxLayoutWidth - width) > 0.5) {
        self.platesLabel.preferredMaxLayoutWidth = width;
    }
}

- (void)refreshChrome {
    self.rule.layer.backgroundColor = NSColor.separatorColor.CGColor;
}

- (NSTextField *)heading:(NSString *)title {
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
    label.textColor = [NSColor secondaryLabelColor];
    return label;
}

- (NSTextField *)readout {
    NSTextField *label = [NSTextField labelWithString:@""];
    label.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
    label.textColor = [NSColor secondaryLabelColor];
    label.alignment = NSTextAlignmentRight;
    [label setContentHuggingPriority:NSLayoutPriorityDefaultHigh
                       forOrientation:NSLayoutConstraintOrientationHorizontal];
    return label;
}

- (NSStackView *)titledRow:(NSString *)title value:(NSTextField *)value extra:(nullable NSView *)extra {
    NSTextField *label = [NSTextField labelWithString:title];
    label.font = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
    NSView *flex = [[NSView alloc] initWithFrame:NSZeroRect];
    [flex setContentHuggingPriority:NSLayoutPriorityFittingSizeCompression
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSMutableArray<NSView *> *views = [NSMutableArray arrayWithObjects:label, flex, value, nil];
    if (extra) {
        [views addObject:extra];
    }
    NSStackView *row = [NSStackView stackViewWithViews:views];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    row.alignment = NSLayoutAttributeCenterY;
    row.spacing = 8;
    return row;
}

- (NSPopUpButton *)popupWithNames:(NSArray<NSString *> *)names {
    NSPopUpButton *popup = [[NSPopUpButton alloc] initWithFrame:NSZeroRect pullsDown:NO];
    popup.controlSize = NSControlSizeRegular;
    popup.font = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
    popup.target = self;
    popup.action = @selector(edited:);
    for (NSString *name in names) {
        NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:[LCStudioPanel displayNameForKey:name]
                                                      action:nil
                                               keyEquivalent:@""];
        item.representedObject = name;
        [popup.menu addItem:item];
    }
    return popup;
}

- (NSSegmentedControl *)segments:(NSArray<NSString *> *)labels tags:(NSArray<NSNumber *> *)tags {
    NSSegmentedControl *control = [NSSegmentedControl segmentedControlWithLabels:labels
                                                                     trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                           target:self
                                                                           action:@selector(edited:)];
    control.segmentStyle = NSSegmentStyleRounded;
    control.segmentDistribution = NSSegmentDistributionFillEqually;
    control.controlSize = NSControlSizeRegular;
    for (NSUInteger i = 0; i < tags.count && i < (NSUInteger)control.segmentCount; i++) {
        [control setTag:tags[i].integerValue forSegment:(NSInteger)i];
    }
    return control;
}

- (NSSlider *)sliderMin:(double)minValue max:(double)maxValue {
    NSSlider *slider = [NSSlider sliderWithValue:minValue
                                        minValue:minValue
                                        maxValue:maxValue
                                          target:self
                                          action:@selector(edited:)];
    slider.controlSize = NSControlSizeRegular;
    slider.continuous = YES;
    return slider;
}

- (void)addArranged:(NSView *)view span:(BOOL)span {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.stack addArrangedSubview:view];
    if (span) {
        [self span:view in:self.stack];
    }
}

- (void)span:(NSView *)view in:(NSStackView *)stack {
    view.translatesAutoresizingMaskIntoConstraints = NO;
    [view setContentHuggingPriority:NSLayoutPriorityDefaultLow
                     forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                   forOrientation:NSLayoutConstraintOrientationHorizontal];
    [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
}

- (void)applyStyle:(NSString *)style
               use:(NSString *)use
        returnWall:(BOOL)returnWall
             width:(float)width
            floors:(int)floors
            storey:(float)storey
              seed:(uint32_t)seed
       presentsRow:(BOOL)presentsRow
          rowCount:(int)rowCount
               gap:(float)gap {
    [self selectName:style inPopup:self.stylePopup fallback:[LCStudioPanel styleNames].firstObject];
    [self selectName:use inPopup:self.usePopup fallback:[LCStudioPanel useNames].firstObject];
    [self.wallControl selectSegmentWithTag:returnWall ? 1 : 0];
    [self adopt:width slider:self.widthSlider floor:kWidthMin ceiling:kWidthMax];
    if (floors < kFloorsMin) {
        floors = kFloorsMin;
    }
    if (floors > self.floorStepper.maxValue) {
        self.floorStepper.maxValue = floors;
    }
    self.floorStepper.integerValue = floors;
    [self adopt:storey slider:self.storeySlider floor:kStoreyMin ceiling:kStoreyMax];
    [self adopt:gap slider:self.gapSlider floor:kGapMin ceiling:kGapMax];
    [self selectRowCount:rowCount];
    [self setSeedValue:seed == 0 ? 1 : seed];
    [self setPresentsRow:presentsRow];
    [self refreshReadouts];
}

- (void)selectName:(NSString *)name inPopup:(NSPopUpButton *)popup fallback:(NSString *)fallback {
    NSString *wanted = name.length ? name : fallback;
    for (NSMenuItem *item in popup.itemArray) {
        if ([item.representedObject isEqual:wanted]) {
            [popup selectItem:item];
            return;
        }
    }
    NSMenuItem *extra = [[NSMenuItem alloc] initWithTitle:wanted action:nil keyEquivalent:@""];
    extra.representedObject = wanted;
    [popup.menu addItem:extra];
    [popup selectItem:extra];
}

- (void)adopt:(double)value slider:(NSSlider *)slider floor:(double)floor ceiling:(double)ceiling {
    if (slider.minValue > floor) {
        slider.minValue = floor;
    }
    if (slider.maxValue < ceiling) {
        slider.maxValue = ceiling;
    }
    if (value < slider.minValue) {
        slider.minValue = value;
    }
    if (value > slider.maxValue) {
        slider.maxValue = value;
    }
    slider.doubleValue = value;
}

- (void)selectRowCount:(int)count {
    NSInteger tag = 5;
    if (count <= 3) {
        tag = 3;
    } else if (count >= 7) {
        tag = 7;
    }
    [self.rowControl selectSegmentWithTag:tag];
}

- (void)setSeedValue:(uint32_t)seed {
    if (seed == 0) {
        seed = 1;
    }
    self.appliedSeed = seed;
    self.seedField.stringValue = [NSString stringWithFormat:@"%u", seed];
}

- (void)setPresentsRow:(BOOL)presentsRow {
    _presentsRow = presentsRow;
    self.streetSection.hidden = !presentsRow;
    self.plateHeading.stringValue = presentsRow ? @"CENTER PLATES" : @"PLATES";
}

- (void)setPlateCaption:(NSString *)caption failed:(BOOL)failed {
    self.platesLabel.stringValue = caption.length ? caption : @"";
    self.platesLabel.textColor = failed ? [NSColor systemRedColor] : [NSColor secondaryLabelColor];
}

- (NSString *)nameInPopup:(NSPopUpButton *)popup fallback:(NSString *)fallback {
    id represented = popup.selectedItem.representedObject;
    if ([represented isKindOfClass:[NSString class]] && [represented length] > 0) {
        return represented;
    }
    return fallback;
}

- (NSString *)styleName {
    return [self nameInPopup:self.stylePopup fallback:@"modern"];
}

- (NSString *)useName {
    return [self nameInPopup:self.usePopup fallback:@"hotel"];
}

- (BOOL)returnWall {
    NSInteger segment = self.wallControl.selectedSegment;
    if (segment < 0) {
        return NO;
    }
    return [self.wallControl tagForSegment:segment] == 1;
}

- (float)stepped:(double)value places:(float)places {
    return roundf((float)value * places) / places;
}

- (float)widthMeters {
    return [self stepped:self.widthSlider.doubleValue places:10.f];
}

- (int)floorCount {
    return (int)self.floorStepper.integerValue;
}

- (float)storeyHeight {
    return [self stepped:self.storeySlider.doubleValue places:100.f];
}

- (uint32_t)seedValue {
    return self.appliedSeed == 0 ? 1 : self.appliedSeed;
}

- (int)rowCount {
    NSInteger segment = self.rowControl.selectedSegment;
    if (segment < 0) {
        return 5;
    }
    NSInteger tag = [self.rowControl tagForSegment:segment];
    if (tag == 3 || tag == 5 || tag == 7) {
        return (int)tag;
    }
    return 5;
}

- (float)gapMeters {
    return [self stepped:self.gapSlider.doubleValue places:20.f];
}

- (void)refreshReadouts {
    self.widthValue.stringValue = [NSString stringWithFormat:@"%.1f m", self.widthMeters];
    self.floorValue.stringValue = [NSString stringWithFormat:@"%d", self.floorCount];
    self.storeyValue.stringValue = [NSString stringWithFormat:@"%.2f m", self.storeyHeight];
    self.heightValue.stringValue = [NSString stringWithFormat:@"%.1f m", self.floorCount * self.storeyHeight];
    self.gapValue.stringValue = [NSString stringWithFormat:@"%.2f m", self.gapMeters];
}

- (IBAction)edited:(id)sender {
    (void)sender;
    [self refreshReadouts];
    [self.delegate studioPanel:self changedWithFraming:NO];
}

- (BOOL)parseSeedField:(uint32_t *)seed {
    const char *text = self.seedField.stringValue.UTF8String;
    if (!text) {
        return NO;
    }
    errno = 0;
    char *end = NULL;
    unsigned long long value = strtoull(text, &end, 10);
    if (end == text || errno == ERANGE || value == 0 || value > UINT32_MAX) {
        return NO;
    }
    while (*end == ' ' || *end == '\t') {
        end++;
    }
    if (*end != '\0') {
        return NO;
    }
    *seed = (uint32_t)value;
    return YES;
}

- (IBAction)seedCommitted:(id)sender {
    (void)sender;
    uint32_t seed = 0;
    if (![self parseSeedField:&seed]) {
        self.seedField.stringValue = [NSString stringWithFormat:@"%u", self.seedValue];
        return;
    }
    self.seedField.stringValue = [NSString stringWithFormat:@"%u", seed];
    if (seed == self.appliedSeed) {
        return;
    }
    self.appliedSeed = seed;
    [self.delegate studioPanel:self changedWithFraming:YES];
}

@end
