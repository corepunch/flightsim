#import "../Racing.h"

static const float GaragePlatformRadius = 2.48f;
static const float GaragePlatformClearance = 0.14f;

@interface GarageStudio : SCNView
@property(nonatomic, strong) SCNNode *cameraNode, *model;
@property(nonatomic) float angle, span;
- (void)display:(CarDesign *)design;
- (void)focusOn:(CarSlot)slot;
+ (UIImage *)thumbnailFor:(CarPart)part;
@end
@implementation GarageStudio
- (instancetype)init {
    if (!(self = [super initWithFrame:CGRectZero options:nil])) return nil;
    self.angle = M_PI + 0.73f;
    self.span = 2.22f;
    SCNScene *scene = GarageStudio.makeScene;
    scene.background.contents = [UIColor colorWithRed:0.046 green:0.072 blue:0.115 alpha:1];
    [scene.rootNode addChildNode:GarageStudio.platform];
    self.scene = scene;
    self.cameraNode = [SCNNode new];
    self.cameraNode.camera = [SCNCamera new];
    self.cameraNode.camera.usesOrthographicProjection = YES;
    self.cameraNode.camera.zNear = 0.1;
    self.cameraNode.camera.zFar = 36;
    [scene.rootNode addChildNode:self.cameraNode];
    self.pointOfView = self.cameraNode;
    self.layer.cornerRadius = 14;
    self.clipsToBounds = YES;
    self.preferredFramesPerSecond = 30;
    self.antialiasingMode = SCNAntialiasingModeMultisampling4X;
    [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                       action:@selector(rotate:)]];
    self.accessibilityLabel = @"3D car preview";
    return self;
}
- (void)display:(CarDesign *)design {
    [self.model removeFromParentNode];
    SCNNode *car = [CarMesh build:design].node;
    [CarMesh setThrust:0 on:car];
    SCNVector3 position = car.position;
    position.y = CarMeshAxleHeight;
    car.position = position;
    [self.scene.rootNode addChildNode:car];
    self.model = car;
    self.span =
        MAX(2.22f, MAX(MAX(design.frontCollisionExtent, design.rearCollisionExtent), design.halfWidth));
    [self placeCamera];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    [self placeCamera];
}
- (void)focusOn:(CarSlot)slot {
    self.angle = (slot == CarSlotRear || slot == CarSlotMotor || slot == CarSlotWing) ? -0.60f
                 : slot == CarSlotWheels                     ? -M_PI / 2
                                                             : M_PI + 0.73f;
    [self placeCamera];
}
- (void)rotate:(UIPanGestureRecognizer *)drag {
    self.angle -= [drag translationInView:self].x * 0.012f;
    [drag setTranslation:CGPointZero inView:self];
    [self placeCamera];
}
- (void)placeCamera {
    float aspect = MAX(0.15f, self.bounds.size.width / MAX(self.bounds.size.height, 1));
    float halfWidth = MAX(self.span, GaragePlatformRadius + GaragePlatformClearance);
    self.cameraNode.camera.orthographicScale = MAX(self.span * 0.8f, halfWidth / aspect);
    self.cameraNode.simdPosition = (simd_float3){sinf(self.angle) * 9, 5.5, cosf(self.angle) * 9};
    [self.cameraNode simdLookAt:(simd_float3){0, 0.55, 0}];
}
+ (SCNScene *)makeScene {
    SCNScene *scene = [SCNScene new];
    scene.lightingEnvironment.contents = ProceduralTextures.studio;
    scene.lightingEnvironment.intensity = 0.33;
    NSArray *colors = @[ UIColor.whiteColor, [UIColor colorWithRed:0.29 green:0.71 blue:1 alpha:1] ];
    SCNVector3 rotations[] = {{-0.94, -0.55, 0}, {-0.41, 2.28, 0}};
    for (NSInteger i = 0; i < 2; i++) {
        SCNNode *fixture = [SCNNode new];
        SCNLight *light = [SCNLight new];
        light.type = SCNLightTypeDirectional;
        light.color = colors[i];
        light.intensity = i == 0 ? 1500 : 550;
        if (i == 0) {
            light.castsShadow = YES;
            light.shadowMode = SCNShadowModeDeferred;
            light.shadowMapSize = CGSizeMake(2048, 2048);
            light.shadowSampleCount = 16;
            light.shadowRadius = 4;
            light.shadowColor = [UIColor colorWithWhite:0 alpha:0.6];
        }
        fixture.light = light;
        fixture.eulerAngles = rotations[i];
        [scene.rootNode addChildNode:fixture];
    }
    return scene;
}
+ (SCNNode *)platform {
    SCNNode *stage = [SCNNode new];
    SCNCylinder *pad = [SCNCylinder cylinderWithRadius:GaragePlatformRadius height:0.065];
    pad.radialSegmentCount = 64;
    pad.firstMaterial.lightingModelName = SCNLightingModelPhysicallyBased;
    pad.firstMaterial.diffuse.contents = [UIColor colorWithRed:0.08 green:0.14 blue:0.20 alpha:1];
    pad.firstMaterial.roughness.contents = @0.71;
    SCNNode *base = [SCNNode nodeWithGeometry:pad];
    base.position = SCNVector3Make(0, -0.036, 0);
    [stage addChildNode:base];
    CGFloat radii[] = {GaragePlatformRadius * 0.96, GaragePlatformRadius * 0.74};
    CGFloat widths[] = {0.028, 0.016};
    NSArray *tints = @[
        [UIColor colorWithRed:0.18 green:0.52 blue:0.67 alpha:1], [UIColor colorWithRed:0.14
                                                                                  green:0.29
                                                                                   blue:0.40
                                                                                  alpha:1]
    ];
    for (NSInteger i = 0; i < 2; i++) {
        SCNTube *ring = [SCNTube tubeWithInnerRadius:radii[i] - widths[i] outerRadius:radii[i] height:0.005];
        ring.radialSegmentCount = 64;
        ring.firstMaterial.lightingModelName = SCNLightingModelConstant;
        ring.firstMaterial.diffuse.contents = tints[i];
        SCNNode *node = [SCNNode nodeWithGeometry:ring];
        node.position = SCNVector3Make(0, 0.004, 0);
        [stage addChildNode:node];
    }
    return stage;
}
+ (UIImage *)thumbnailFor:(CarPart)part {
    static NSMutableDictionary<NSNumber *, UIImage *> *thumbnails;
    static SCNRenderer *renderer;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        thumbnails = [NSMutableDictionary dictionary];
        renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
    });
    UIImage *cached = thumbnails[@(part)];
    if (cached) return cached;
    SCNScene *scene = self.makeScene;
    scene.background.contents = UIColor.clearColor;
    SCNNode *object = [GarageMesh preview:part];
    [scene.rootNode addChildNode:object];
    SCNVector3 lower, upper;
    [object getBoundingBoxMin:&lower max:&upper];
    simd_float3 min = {lower.x, lower.y, lower.z}, max = {upper.x, upper.y, upper.z};
    simd_float3 center = (min + max) / 2, dimensions = max - min;
    SCNNode *camera = [SCNNode new];
    camera.camera = [SCNCamera new];
    camera.camera.usesOrthographicProjection = YES;
    CarSlot slot = CarPartSlot(part);
    float rear = slot == CarSlotRear || slot == CarSlotMotor || slot == CarSlotWing ? 1 : -1;
    simd_float3 direction =
        slot == CarSlotWheels ? (simd_float3){1, 0.47, 0.64} : (simd_float3){-0.68, 0.66, rear};
    simd_float3 normal = simd_normalize(direction),
                right = simd_normalize(simd_cross((simd_float3){0, 1, 0}, normal)),
                up = simd_cross(normal, right), half = dimensions / 2;
    float width = simd_dot(simd_abs(right), half), height = simd_dot(simd_abs(up), half);
    camera.camera.orthographicScale = MAX(MAX(width / 2, height), 0.13f) * 1.10;
    camera.simdPosition = center + direction * 6;
    [camera simdLookAt:center];
    [scene.rootNode addChildNode:camera];
    renderer.scene = scene;
    renderer.pointOfView = camera;
    UIImage *image = [renderer snapshotAtTime:0
                                     withSize:CGSizeMake(224, 112)
                             antialiasingMode:SCNAntialiasingModeMultisampling4X];
    renderer.scene = nil;
    renderer.pointOfView = nil;
    if (image) thumbnails[@(part)] = image;
    return image;
}
@end

typedef struct {
    BOOL available, fitted, selected, owned;
} GaragePartState;

static GaragePartState PartState(GarageBuild *build, Profile *profile, CarSlot selectedSlot,
                                 NSNumber *part, CarSlot slot) {
    CarPart installed;
    BOOL hasPart = [build partAt:slot result:&installed];
    BOOL fitted = part && hasPart && installed == part.integerValue;
    return (GaragePartState){
        .available = part ? [build hasMountForSlot:slot] : hasPart,
        .fitted = fitted,
        .selected = fitted && slot == selectedSlot,
        .owned = !part || [profile owns:part.integerValue],
    };
}

@interface GaragePartCard : UIButton
@property(nonatomic, readonly, copy) NSNumber *part;
@property(nonatomic, readonly) CarSlot slot;
- (instancetype)initWithPart:(NSNumber *)part slot:(CarSlot)slot action:(void (^)(void))action;
- (void)showState:(GaragePartState)state;
@end

@implementation GaragePartCard {
    UILabel *_titleText, *_detail;
}
- (instancetype)initWithPart:(NSNumber *)part slot:(CarSlot)slot action:(void (^)(void))action {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    _part = [part copy];
    _slot = slot;
    self.layer.cornerRadius = 8;
    NSString *title = part ? CarPartTitle(part.integerValue)
                           : [NSString stringWithFormat:@"Remove %@", CarSlotTitle(slot).lowercaseString];
    _titleText = [UI label:title font:[UI font:15 weight:UIFontWeightBold wide:NO]
                      color:UIColor.whiteColor align:NSTextAlignmentLeft];
    _titleText.numberOfLines = 0;
    _titleText.adjustsFontSizeToFitWidth = NO;
    _detail = [UI label:@"" font:[UIFont systemFontOfSize:12 weight:UIFontWeightMedium]
                   color:UI.dim align:NSTextAlignmentLeft];
    _detail.numberOfLines = 0;
    _detail.adjustsFontSizeToFitWidth = NO;
    UIImage *image = part ? ShopPartArtwork(part.integerValue) ?: [GarageStudio thumbnailFor:part.integerValue]
                          : [UI symbol:@"minus.circle" size:21 weight:UIImageSymbolWeightMedium];
    UIImageView *picture = [[UIImageView alloc] initWithImage:image];
    picture.translatesAutoresizingMaskIntoConstraints = NO;
    picture.contentMode = part ? UIViewContentModeScaleAspectFit : UIViewContentModeCenter;
    picture.tintColor = UI.dim;
    picture.layer.cornerRadius = 5;
    picture.clipsToBounds = YES;
    UIStackView *text = [UI stack:@[ _titleText, _detail ]
                             axis:UILayoutConstraintAxisVertical
                          spacing:3
                        alignment:UIStackViewAlignmentFill];
    self.accessibilityLabel = title;
    [self addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) { action(); }]
        forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:picture];
    [self addSubview:text];
    [NSLayoutConstraint activateConstraints:@[
        [picture.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:8],
        [picture.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [picture.widthAnchor constraintEqualToConstant:56],
        [picture.heightAnchor constraintEqualToAnchor:picture.widthAnchor],
        [text.leadingAnchor constraintEqualToAnchor:picture.trailingAnchor constant:12],
        [text.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12],
        [text.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
        [text.topAnchor constraintGreaterThanOrEqualToAnchor:self.topAnchor constant:8],
        [text.bottomAnchor constraintLessThanOrEqualToAnchor:self.bottomAnchor constant:-8],
        [self.heightAnchor constraintGreaterThanOrEqualToConstant:64]
    ]];
    return self;
}
- (void)showState:(GaragePartState)state {
    self.enabled = state.available;
    self.selected = state.selected;
    self.backgroundColor = state.selected ? [UI.cyan colorWithAlphaComponent:0.12] : UIColor.clearColor;
    _titleText.textColor = state.selected ? UI.cyan : UIColor.whiteColor;
    NSString *slotName = CarSlotTitle(self.slot).localizedCapitalizedString;
    NSString *status = nil;
    if (self.part) {
        if (!state.available) {
            CarSlot parent;
            CarSlotParent(self.slot, &parent);
            status = [NSString stringWithFormat:@"Needs a compatible %@",
                      CarSlotTitle(parent).localizedLowercaseString];
        } else if (!state.owned) status = EconomyCredits(CarPartPrice(self.part.integerValue));
        else status = state.fitted ? @"Fitted" : @"Owned";
    }
    _detail.text = status ? [NSString stringWithFormat:@"%@  ·  %@", slotName, status] : slotName;
    _detail.textColor = state.available && !state.owned ? UI.amber : UI.dim;
    self.accessibilityValue = _detail.text;
    self.alpha = state.available ? 1 : 0.6;
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    if (self.enabled) self.alpha = highlighted ? 0.7 : 1;
}
@end

@interface GarageSwatch : UIButton
@property(nonatomic) GaragePaint color;
@property(nonatomic) BOOL active;
- (instancetype)initWithColor:(GaragePaint)color action:(void (^)(void))action;
@end
@implementation GarageSwatch {
    UIImageView *_checkmark;
}
- (instancetype)initWithColor:(GaragePaint)color action:(void (^)(void))action {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.color = color;
    self.layer.cornerRadius = 8;
    self.backgroundColor = [UI color:GaragePaintRGB(color)];
    UIImage *check = [UI symbol:@"checkmark" size:17 weight:UIImageSymbolWeightBold];
    _checkmark = [[UIImageView alloc] initWithImage:check];
    _checkmark.translatesAutoresizingMaskIntoConstraints = NO;
    _checkmark.tintColor = UI.ink;
    _checkmark.hidden = YES;
    [self addSubview:_checkmark];
    [NSLayoutConstraint activateConstraints:@[
        [_checkmark.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
        [_checkmark.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
    ]];
    self.accessibilityLabel = [NSString stringWithFormat:@"Paint #%06X", color.hex];
    [self addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) { action(); }]
        forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)setActive:(BOOL)active {
    _active = active;
    _checkmark.hidden = !active;
    self.accessibilityTraits = UIAccessibilityTraitButton | (active ? UIAccessibilityTraitSelected : 0);
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.7 : 1;
}
@end

@interface GarageViewController ()
@property(nonatomic, strong) GarageBuild *build;
@property(nonatomic, copy) void (^onApply)(GarageBuild *);
@property(nonatomic) CarSlot slot;
@property(nonatomic, copy) NSNumber *wheelPosition;
@property(nonatomic, strong) GarageStudio *studio;
@property(nonatomic, strong) UILabel *dimensions;
@property(nonatomic, strong) UIStackView *options, *paintRail;
@property(nonatomic, strong) UISegmentedControl *wheelControl;
@property(nonatomic, copy) NSArray<GaragePartCard *> *cards;
@property(nonatomic, copy) NSArray<GarageSwatch *> *swatches;
@end
@implementation GarageViewController
- (instancetype)initWithBuild:(GarageBuild *)build onApply:(void (^)(GarageBuild *))onApply {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _build = [build copy];
        _onApply = [onApply copy];
        _slot = CarSlotFrame;
        self.modalPresentationStyle = UIModalPresentationFullScreen;
        self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = UI.ink;
    self.studio = [GarageStudio new];
    self.dimensions = [UI label:@""
                           font:[UI digits:11 weight:UIFontWeightMedium]
                          color:[UIColor colorWithWhite:1 alpha:0.78]
                          align:NSTextAlignmentLeft];
    self.options = [UI stack:@[] axis:UILayoutConstraintAxisVertical
                        spacing:2 alignment:UIStackViewAlignmentFill];
    NSMutableArray *wheelItems = [NSMutableArray arrayWithObject:@"ALL"];
    for (NSNumber *position in WheelPositionAllCases())
        [wheelItems addObject:WheelPositionString(position.integerValue)];
    self.wheelControl = [[UISegmentedControl alloc] initWithItems:wheelItems];
    self.cards = @[];
    self.swatches = @[];
    [self buildLayout];
    [self buildPartList];
    [self updateBuild];
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if ([action isEqualToString:@"apply"]) self.onApply([self.build copy]);
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    self.studio.playing = YES;
}
- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    self.studio.playing = NO;
}
- (void)buildLayout {
    __weak typeof(self) weak = self;
    NSMutableArray *swatches = [NSMutableArray array];
    for (NSNumber *value in @[ @0xCEE1EF, @0x35D2DD, @0xEA548B, @0xF7B85E, @0x9D86E9 ]) {
        GaragePaint paint = GaragePaintMake(value.unsignedIntValue);
        GarageSwatch *swatch = [[GarageSwatch alloc] initWithColor:paint action:^{ [weak setPaint:paint]; }];
        [swatches addObject:swatch];
    }
    self.swatches = swatches;
    self.paintRail = [UI stack:swatches
                          axis:UILayoutConstraintAxisVertical
                       spacing:6
                     alignment:UIStackViewAlignmentFill];
    self.paintRail.distribution = UIStackViewDistributionFillEqually;
    UIScrollView *partsScroll = [UI shopColumn:self.options];
    UIStackView *parts = [UI stack:@[ partsScroll, self.wheelControl ]
                              axis:UILayoutConstraintAxisVertical
                           spacing:6
                         alignment:UIStackViewAlignmentFill];
    self.wheelControl.translatesAutoresizingMaskIntoConstraints = NO;
    self.wheelControl.selectedSegmentTintColor = UI.cyan;
    [self.wheelControl setTitleTextAttributes:@{
        NSFontAttributeName : [UI font:10 weight:UIFontWeightBold wide:YES],
        NSForegroundColorAttributeName : UIColor.whiteColor
    }
                                     forState:UIControlStateNormal];
    [self.wheelControl setTitleTextAttributes:@{
        NSFontAttributeName : [UI font:10 weight:UIFontWeightBold wide:YES],
        NSForegroundColorAttributeName : UI.ink
    }
                                     forState:UIControlStateSelected];
    self.wheelControl.accessibilityLabel = @"Wheel paint position";
    [self.wheelControl addTarget:self
                          action:@selector(selectWheel)
                forControlEvents:UIControlEventValueChanged];
    self.studio.translatesAutoresizingMaskIntoConstraints = NO;
    self.dimensions.accessibilityLabel = @"Car length and width";
    [self show:@"workshop"
        values:@{}
         views:@{@"studio" : self.studio, @"parts" : parts, @"paint" : self.paintRail}];
    [self.view addSubview:self.dimensions];
    [NSLayoutConstraint activateConstraints:@[
        [self.dimensions.leadingAnchor constraintEqualToAnchor:self.studio.leadingAnchor constant:12],
        [self.dimensions.bottomAnchor constraintEqualToAnchor:self.studio.bottomAnchor constant:-8],
    ]];
}
- (void)buildPartList {
    NSMutableArray<GaragePartCard *> *cards = [NSMutableArray array];
    __weak typeof(self) weak = self;
    for (NSNumber *item in CarPartAllCases()) {
        CarSlot slot = CarPartSlot(item.integerValue);
        GaragePartCard *card = [[GaragePartCard alloc] initWithPart:item slot:slot action:^{
            [weak equip:item at:slot];
        }];
        [cards addObject:card];
        [self.options addArrangedSubview:card];
    }
    for (NSNumber *item in CarSlotAllCases()) {
        CarSlot slot = item.integerValue;
        if (!CarSlotParent(slot, NULL)) continue;
        GaragePartCard *card = [[GaragePartCard alloc] initWithPart:nil slot:slot action:^{
            [weak equip:nil at:slot];
        }];
        [cards addObject:card];
    }
    self.cards = cards;
}
- (void)equip:(NSNumber *)part at:(CarSlot)slot {
    if (![self.build hasMountForSlot:slot]) return;
    if (self.slot != slot) [self.studio focusOn:slot];
    self.slot = slot;
    [self.build equip:part at:slot];
    [self updateBuild];
}
- (void)updateBuild {
    Profile *profile = Profile.shared;
    for (GaragePartCard *card in self.cards) {
        GaragePartState state = PartState(self.build, profile, self.slot, card.part, card.slot);
        if (!card.part) {
            if (state.available && !card.superview) [self.options addArrangedSubview:card];
            if (!state.available) [card removeFromSuperview];
        }
        [card showState:state];
    }
    NSInteger cost = [Profile.shared costOf:self.build];
    NSMutableDictionary *values = [self.screen.values mutableCopy];
    values[@"apply"] =
        cost > 0 ? [@"BUY & APPLY  ·  " stringByAppendingString:EconomyCredits(cost)] : @"APPLY BUILD";
    values[@"canApply"] = @(cost <= Profile.shared.credits);
    self.screen.values = values;
    [self updatePaint];
    [self showCar];
}
- (void)showCar {
    CarDesign *design = [[CarDesign alloc] initWithGarage:self.build];
    [self.studio display:design];
    self.dimensions.text = [NSString stringWithFormat:@"%.2f × %.2f M", design.length, design.halfWidth * 2];
    self.dimensions.accessibilityValue =
        [NSString stringWithFormat:@"%.2f by %.2f metres", design.length, design.halfWidth * 2];
}
- (void)updatePaint {
    self.wheelControl.hidden = self.slot != CarSlotWheels;
    NSUInteger index =
        self.wheelPosition ? [WheelPositionAllCases() indexOfObject:self.wheelPosition] : NSNotFound;
    self.wheelControl.selectedSegmentIndex = index == NSNotFound ? 0 : (NSInteger)index + 1;
    CarPart part;
    BOOL canPaint = [self.build partAt:self.slot result:&part];
    self.paintRail.userInteractionEnabled = canPaint;
    self.paintRail.accessibilityElementsHidden = !canPaint;
    self.paintRail.alpha = canPaint ? 1 : 0.26;
    GaragePaint color = [self.build paintFor:self.slot wheel:self.wheelPosition];
    BOOL mixed = NO;
    if (self.slot == CarSlotWheels && !self.wheelPosition)
        for (NSNumber *wheel in WheelPositionAllCases())
            if ([self.build paintFor:CarSlotWheels wheel:wheel].hex != color.hex) {
                mixed = YES;
                break;
            }
    for (GarageSwatch *swatch in self.swatches)
        swatch.active = canPaint && !mixed && swatch.color.hex == color.hex;
}
- (void)selectWheel {
    NSInteger index = self.wheelControl.selectedSegmentIndex - 1;
    NSArray *wheels = WheelPositionAllCases();
    self.wheelPosition = index >= 0 && index < (NSInteger)wheels.count ? wheels[index] : nil;
    [self updatePaint];
}
- (void)setPaint:(GaragePaint)color {
    CarPart part;
    if (![self.build partAt:self.slot result:&part]) return;
    [self.build paint:color at:self.slot wheel:self.wheelPosition];
    [self updatePaint];
    [self showCar];
}
@end
