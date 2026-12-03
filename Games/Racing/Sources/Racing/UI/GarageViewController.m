#import "../Racing.h"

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
    self.layer.borderColor = [UIColor colorWithRed:0.14 green:0.24 blue:0.33 alpha:1].CGColor;
    self.layer.borderWidth = 1;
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
    self.angle = slot == CarSlotRear || slot == CarSlotMotor ? -0.60f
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
    float aspect = self.bounds.size.width / MAX(self.bounds.size.height, 1);
    self.cameraNode.camera.orthographicScale = self.span * MAX(0.8f, 1 / MAX(0.15f, aspect));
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
            light.shadowMode = SCNShadowModeForward;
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
    SCNCylinder *pad = [SCNCylinder cylinderWithRadius:3.21 height:0.065];
    pad.radialSegmentCount = 64;
    pad.firstMaterial.lightingModelName = SCNLightingModelPhysicallyBased;
    pad.firstMaterial.diffuse.contents = [UIColor colorWithRed:0.08 green:0.14 blue:0.20 alpha:1];
    pad.firstMaterial.roughness.contents = @0.71;
    SCNNode *base = [SCNNode nodeWithGeometry:pad];
    base.position = SCNVector3Make(0, -0.036, 0);
    [stage addChildNode:base];
    CGFloat radii[] = {3.08, 2.38}, widths[] = {0.028, 0.016};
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

@interface GaragePartCard : UIButton
@property(nonatomic, copy) NSNumber *part;
@property(nonatomic, strong) UILabel *titleText;
@property(nonatomic) BOOL active;
- (instancetype)initWithPart:(NSNumber *)part action:(void (^)(void))action;
@end
@implementation GaragePartCard
- (instancetype)initWithPart:(NSNumber *)part action:(void (^)(void))action {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.part = part;
    self.layer.cornerRadius = 8;
    self.layer.borderWidth = 1;
    self.titleText = [UI label:@""
                          font:[UI font:10 weight:UIFontWeightBold wide:NO]
                         color:UIColor.whiteColor
                         align:NSTextAlignmentCenter];
    NSString *title = part ? CarPartTitle(part.integerValue) : @"None";
    if (part && ![Profile.shared owns:part.integerValue])
        title = [title stringByAppendingFormat:@" · %@", EconomyCredits(CarPartPrice(part.integerValue))];
    self.titleText.text = title;
    UIImageView *picture = [UIImageView new];
    picture.translatesAutoresizingMaskIntoConstraints = NO;
    picture.contentMode = UIViewContentModeScaleAspectFit;
    if (part) picture.image = [GarageStudio thumbnailFor:part.integerValue];
    self.accessibilityLabel = title;
    [self addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) { action(); }]
        forControlEvents:UIControlEventTouchUpInside];
    [self addSubview:picture];
    [self addSubview:self.titleText];
    NSLayoutConstraint *center =
        part ? [self.titleText.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-6]
             : [self.titleText.centerYAnchor constraintEqualToAnchor:self.centerYAnchor];
    [NSLayoutConstraint activateConstraints:@[
        [picture.topAnchor constraintEqualToAnchor:self.topAnchor constant:2],
        [picture.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
        [picture.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4],
        [picture.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-20],
        [self.titleText.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:4],
        [self.titleText.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-4], center
    ]];
    [self updateAppearance];
    return self;
}
- (void)setActive:(BOOL)active {
    _active = active;
    [self updateAppearance];
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.7 : 1;
}
- (void)updateAppearance {
    self.backgroundColor = self.active ? [UIColor colorWithRed:0.08 green:0.18 blue:0.23 alpha:1] : UI.panel;
    self.layer.borderColor = (self.active ? UI.cyan : [UIColor colorWithWhite:1 alpha:0.13]).CGColor;
    self.titleText.textColor = self.active ? UI.cyan : UIColor.whiteColor;
    self.accessibilityTraits = UIAccessibilityTraitButton | (self.active ? UIAccessibilityTraitSelected : 0);
}
@end

@interface GarageSwatch : UIButton
@property(nonatomic) GaragePaint color;
@property(nonatomic) BOOL active;
- (instancetype)initWithColor:(GaragePaint)color action:(void (^)(void))action;
@end
@implementation GarageSwatch
- (instancetype)initWithColor:(GaragePaint)color action:(void (^)(void))action {
    if (!(self = [super initWithFrame:CGRectZero])) return nil;
    self.color = color;
    self.layer.cornerRadius = 8;
    self.layer.borderWidth = 1.5;
    self.backgroundColor = [UI color:GaragePaintRGB(color)];
    self.accessibilityLabel = [NSString stringWithFormat:@"Paint #%06X", color.hex];
    [self addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) { action(); }]
        forControlEvents:UIControlEventTouchUpInside];
    return self;
}
- (void)setActive:(BOOL)active {
    _active = active;
    self.layer.borderColor = (active ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.14]).CGColor;
    self.accessibilityTraits = UIAccessibilityTraitButton | (active ? UIAccessibilityTraitSelected : 0);
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.7 : 1;
}
@end

@interface GaragePaintPicker : ScreenController
@property(nonatomic, copy) NSString *heading;
@property(nonatomic) GaragePaint initial;
@property(nonatomic, copy) void (^onChoose)(GaragePaint);
@property(nonatomic, strong) UIView *sample;
@property(nonatomic, strong) UILabel *code;
@property(nonatomic, strong) NSMutableArray<UISlider *> *sliders;
- (instancetype)initWithTitle:(NSString *)title
                        color:(GaragePaint)color
                     onChoose:(void (^)(GaragePaint))onChoose;
@end
@implementation GaragePaintPicker
- (instancetype)initWithTitle:(NSString *)title
                        color:(GaragePaint)color
                     onChoose:(void (^)(GaragePaint))onChoose {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _heading = [title copy];
        _initial = color;
        _onChoose = [onChoose copy];
        self.modalPresentationStyle = UIModalPresentationFullScreen;
    }
    return self;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UI.ink;
    self.sample = [UIView new];
    self.sample.layer.cornerRadius = 7;
    [self.sample.widthAnchor constraintEqualToConstant:46].active = YES;
    [self.sample.heightAnchor constraintEqualToConstant:42].active = YES;
    self.code = [UI label:@""
                     font:[UI digits:13 weight:UIFontWeightSemibold]
                    color:UI.dim
                    align:NSTextAlignmentRight];
    self.sliders = [NSMutableArray array];
    simd_float3 rgb = GaragePaintRGB(self.initial);
    NSArray *names = @[ @"RED", @"GREEN", @"BLUE" ], *colors = @[
        [UIColor colorWithRed:1 green:0.33 blue:0.42 alpha:1],
        [UIColor colorWithRed:0.41 green:0.85 blue:0.53 alpha:1],
        [UIColor colorWithRed:0.35 green:0.65 blue:1 alpha:1]
    ];
    float values[] = {rgb.x, rgb.y, rgb.z};
    NSMutableArray *rows = [NSMutableArray array];
    for (NSInteger i = 0; i < 3; i++) {
        UILabel *label = [UI label:names[i]
                              font:[UI font:10 weight:UIFontWeightBold wide:YES]
                             color:UI.dim
                             align:NSTextAlignmentLeft];
        [label.widthAnchor constraintEqualToConstant:54].active = YES;
        UISlider *slider = [UISlider new];
        slider.maximumValue = 255;
        slider.value = values[i] * 255;
        slider.minimumTrackTintColor = colors[i];
        slider.accessibilityLabel = names[i];
        [slider addTarget:self action:@selector(updateSample) forControlEvents:UIControlEventValueChanged];
        [self.sliders addObject:slider];
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[ label, slider ]];
        row.alignment = UIStackViewAlignmentCenter;
        row.spacing = 8;
        [row.heightAnchor constraintEqualToConstant:44].active = YES;
        [rows addObject:row];
    }
    UIView *swatch = [UI stack:@[ self.code, self.sample ]
                          axis:UILayoutConstraintAxisHorizontal
                       spacing:10
                     alignment:UIStackViewAlignmentCenter];
    [self show:@"paint"
        values:@{@"title" : self.heading}
         views:@{
             @"sample" : [UI scrollColumn:swatch centered:YES],
             @"channels" : [UI scrollColumn:[UI stack:rows
                                                     axis:UILayoutConstraintAxisVertical
                                                  spacing:6
                                                alignment:UIStackViewAlignmentFill]
                                   centered:YES]
         }];
    [self updateSample];
}
- (GaragePaint)color {
    uint32_t hex = 0;
    for (UISlider *slider in self.sliders) hex = (hex << 8) | (uint32_t)roundf(slider.value);
    return GaragePaintMake(hex);
}
- (void)screen:(ScreenTreeView *)screen perform:(NSString *)action {
    if ([action isEqualToString:@"use"]) self.onChoose(self.color);
    [self dismissViewControllerAnimated:YES completion:nil];
}
- (void)updateSample {
    GaragePaint color = self.color;
    self.sample.backgroundColor = [UI color:GaragePaintRGB(color)];
    self.code.text = [NSString stringWithFormat:@"#%06X", color.hex];
    for (UISlider *slider in self.sliders)
        slider.accessibilityValue = [NSString stringWithFormat:@"%d / 255", (int)roundf(slider.value)];
}
@end

@interface GarageViewController ()
@property(nonatomic, strong) GarageBuild *build;
@property(nonatomic, copy) void (^onApply)(GarageBuild *);
@property(nonatomic) CarSlot category, slot;
@property(nonatomic, copy) NSNumber *wheelPosition;
@property(nonatomic, strong) GarageStudio *studio;
@property(nonatomic, strong) UILabel *dimensions, *mountMessage, *paintLabel, *paintCode;
@property(nonatomic, strong) UIStackView *options, *swatchRow;
@property(nonatomic, strong) UIView *context;
@property(nonatomic, strong) GlowButton *mountButton;
@property(nonatomic, strong) UISegmentedControl *wheelControl;
@property(nonatomic, strong) NSMutableDictionary<NSNumber *, UIButton *> *tabs;
@property(nonatomic, copy) NSArray<GaragePartCard *> *cards;
@property(nonatomic, copy) NSArray<GarageSwatch *> *swatches;
@end
@implementation GarageViewController
- (instancetype)initWithBuild:(GarageBuild *)build onApply:(void (^)(GarageBuild *))onApply {
    if ((self = [super initWithNibName:nil bundle:nil])) {
        _build = [build copy];
        _onApply = [onApply copy];
        _category = CarSlotFrame;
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
    self.options = [UIStackView new];
    self.context = [UIView new];
    self.mountMessage = [UI label:@""
                             font:[UI font:11 weight:UIFontWeightSemibold wide:NO]
                            color:UI.dim
                            align:NSTextAlignmentLeft];
    self.mountButton = [[GlowButton alloc] initWithTitle:@"" tint:UI.cyan filled:NO size:11];
    NSMutableArray *wheelItems = [NSMutableArray arrayWithObject:@"ALL"];
    for (NSNumber *position in WheelPositionAllCases())
        [wheelItems addObject:WheelPositionString(position.integerValue)];
    self.wheelControl = [[UISegmentedControl alloc] initWithItems:wheelItems];
    self.paintLabel = [UI label:@"PAINT"
                           font:[UI font:10 weight:UIFontWeightBold wide:YES]
                          color:UI.dim
                          align:NSTextAlignmentLeft];
    self.paintCode = [UI label:@""
                          font:[UI digits:11 weight:UIFontWeightMedium]
                         color:UI.dim
                         align:NSTextAlignmentRight];
    self.swatchRow = [UIStackView new];
    self.tabs = [NSMutableDictionary dictionary];
    self.cards = @[];
    self.swatches = @[];
    [self buildLayout];
    [self showCategory];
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
    UIStackView *tabsRow = [UIStackView new];
    tabsRow.distribution = UIStackViewDistributionFillEqually;
    tabsRow.spacing = 4;
    __weak typeof(self) weak = self;
    for (NSNumber *item in CarSlotPrimary()) {
        UIButton *tab = [UIButton buttonWithType:UIButtonTypeSystem];
        [tab setTitle:CarSlotTitle(item.integerValue) forState:UIControlStateNormal];
        tab.titleLabel.font = [UI font:10 weight:UIFontWeightBlack wide:YES];
        tab.titleLabel.adjustsFontSizeToFitWidth = YES;
        tab.titleLabel.minimumScaleFactor = 0.75;
        tab.layer.cornerRadius = 7;
        tab.layer.borderWidth = 1;
        [tab addAction:[UIAction actionWithHandler:^(__kindof UIAction *a) {
                 [weak changeCategory:item.integerValue];
             }]
            forControlEvents:UIControlEventTouchUpInside];
        self.tabs[item] = tab;
        [tabsRow addArrangedSubview:tab];
    }
    [tabsRow.heightAnchor constraintEqualToConstant:44].active = YES;
    self.options.distribution = UIStackViewDistributionFillEqually;
    self.options.spacing = 6;
    [self.options.heightAnchor constraintEqualToConstant:78].active = YES;
    UIStackView *paintHeader =
        [[UIStackView alloc] initWithArrangedSubviews:@[ self.paintLabel, self.paintCode ]];
    paintHeader.alignment = UIStackViewAlignmentCenter;
    [paintHeader.heightAnchor constraintEqualToConstant:15].active = YES;
    self.swatchRow.distribution = UIStackViewDistributionFillEqually;
    self.swatchRow.spacing = 4;
    NSMutableArray *swatches = [NSMutableArray array];
    for (NSNumber *value in @[ @0xCEE1EF, @0x35D2DD, @0xEA548B, @0xF7B85E, @0x9D86E9 ]) {
        GaragePaint paint = GaragePaintMake(value.unsignedIntValue);
        GarageSwatch *swatch = [[GarageSwatch alloc] initWithColor:paint action:^{ [weak setPaint:paint]; }];
        [swatches addObject:swatch];
        [self.swatchRow addArrangedSubview:swatch];
    }
    self.swatches = swatches;
    GlowButton *custom = [[GlowButton alloc] initWithTitle:@"CUSTOM" tint:UI.cyan filled:NO size:9];
    custom.onTap = ^{ [weak openColorPicker]; };
    custom.accessibilityLabel = @"Choose a custom paint color";
    [self.swatchRow addArrangedSubview:custom];
    [self.swatchRow.heightAnchor constraintEqualToConstant:44].active = YES;
    UIStackView *panel = [[UIStackView alloc]
        initWithArrangedSubviews:@[ tabsRow, self.context, self.options, paintHeader, self.swatchRow ]];
    panel.axis = UILayoutConstraintAxisVertical;
    panel.spacing = 6;
    [panel setCustomSpacing:12 afterView:self.options];
    [panel setCustomSpacing:3 afterView:paintHeader];
    panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.context.heightAnchor constraintEqualToConstant:44].active = YES;
    self.context.layer.cornerRadius = 8;
    self.context.backgroundColor = UI.panel;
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
    self.mountButton.onTap = ^{
        typeof(self) self = weak;
        CarPart part;
        CarSlot child;
        if (!self || ![self.build partAt:self.category result:&part] || !CarPartAttachment(part, &child))
            return;
        self.slot = self.slot == self.category ? child : self.category;
        [self showCategory];
    };
    [self.context addSubview:self.mountMessage];
    [self.context addSubview:self.mountButton];
    [self.context addSubview:self.wheelControl];
    self.studio.translatesAutoresizingMaskIntoConstraints = NO;
    self.dimensions.accessibilityLabel = @"Car length and width";
    [self show:@"workshop"
        values:@{}
         views:@{@"studio" : self.studio, @"parts" : [UI scrollColumn:panel centered:NO]}];
    [self.view addSubview:self.dimensions];
    [NSLayoutConstraint activateConstraints:@[
        [self.dimensions.leadingAnchor constraintEqualToAnchor:self.studio.leadingAnchor constant:12],
        [self.dimensions.bottomAnchor constraintEqualToAnchor:self.studio.bottomAnchor constant:-8],
        [self.mountMessage.leadingAnchor constraintEqualToAnchor:self.context.leadingAnchor constant:10],
        [self.mountMessage.centerYAnchor constraintEqualToAnchor:self.context.centerYAnchor],
        [self.mountMessage.trailingAnchor constraintLessThanOrEqualToAnchor:self.mountButton.leadingAnchor
                                                                   constant:-6],
        [self.mountButton.trailingAnchor constraintEqualToAnchor:self.context.trailingAnchor constant:-4],
        [self.mountButton.centerYAnchor constraintEqualToAnchor:self.context.centerYAnchor],
        [self.mountButton.widthAnchor constraintEqualToConstant:106],
        [self.mountButton.heightAnchor constraintEqualToConstant:44],
        [self.wheelControl.leadingAnchor constraintEqualToAnchor:self.context.leadingAnchor constant:4],
        [self.wheelControl.trailingAnchor constraintEqualToAnchor:self.context.trailingAnchor constant:-4],
        [self.wheelControl.topAnchor constraintEqualToAnchor:self.context.topAnchor constant:4],
        [self.wheelControl.bottomAnchor constraintEqualToAnchor:self.context.bottomAnchor constant:-4]
    ]];
}
- (void)changeCategory:(CarSlot)item {
    if (self.category == item) return;
    self.category = item;
    self.slot = item;
    [self showCategory];
    [self.studio focusOn:item];
}
- (void)showCategory {
    [self.tabs enumerateKeysAndObjectsUsingBlock:^(NSNumber *item, UIButton *button, BOOL *stop) {
        BOOL active = item.integerValue == self.category;
        [button setTitleColor:active ? UI.ink : UIColor.whiteColor forState:UIControlStateNormal];
        button.backgroundColor = active ? UI.cyan : UI.panel;
        button.layer.borderColor = (active ? UI.cyan : [UIColor colorWithWhite:1 alpha:0.12]).CGColor;
        button.accessibilityTraits = UIAccessibilityTraitButton | (active ? UIAccessibilityTraitSelected : 0);
    }];
    for (UIView *view in self.options.arrangedSubviews) {
        [self.options removeArrangedSubview:view];
        [view removeFromSuperview];
    }
    NSMutableArray *choices = [NSMutableArray array];
    CarSlot parent;
    if (CarSlotParent(self.slot, &parent)) [choices addObject:NSNull.null];
    for (NSNumber *part in CarPartAllCases())
        if (CarPartSlot(part.integerValue) == self.slot) [choices addObject:part];
    NSMutableArray *cards = [NSMutableArray array];
    __weak typeof(self) weak = self;
    for (id choice in choices) {
        NSNumber *part = choice == NSNull.null ? nil : choice;
        GaragePartCard *card = [[GaragePartCard alloc] initWithPart:part action:^{ [weak equip:part]; }];
        [cards addObject:card];
        [self.options addArrangedSubview:card];
    }
    self.cards = cards;
    [self updateBuild];
}
- (void)equip:(NSNumber *)part {
    [self.build equip:part at:self.slot];
    [self updateBuild];
}
- (void)updateBuild {
    CarPart current;
    BOOL hasPart = [self.build partAt:self.slot result:&current];
    for (GaragePartCard *card in self.cards)
        card.active = hasPart ? card.part && card.part.integerValue == current : card.part == nil;
    NSInteger cost = [Profile.shared costOf:self.build];
    NSMutableDictionary *values = [self.screen.values mutableCopy];
    values[@"apply"] =
        cost > 0 ? [@"BUY & APPLY  ·  " stringByAppendingString:EconomyCredits(cost)] : @"APPLY BUILD";
    values[@"canApply"] = @(cost <= Profile.shared.credits);
    self.screen.values = values;
    [self updateContext];
    [self updatePaint];
    [self showCar];
}
- (void)updateContext {
    CarPart part;
    BOOL hasPart = [self.build partAt:self.category result:&part];
    CarSlot child;
    BOOL hasChild = hasPart && CarPartAttachment(part, &child);
    self.wheelControl.hidden = self.category != CarSlotWheels;
    NSUInteger index =
        self.wheelPosition ? [WheelPositionAllCases() indexOfObject:self.wheelPosition] : NSNotFound;
    self.wheelControl.selectedSegmentIndex = index == NSNotFound ? 0 : (NSInteger)index + 1;
    self.mountMessage.hidden = self.category == CarSlotWheels;
    self.mountButton.hidden = !hasChild;
    if (hasChild) {
        CarPart addition;
        BOOL hasAddition = [self.build partAt:child result:&addition];
        self.mountMessage.text = [NSString stringWithFormat:@"%@  /  %@", hasPart ? CarPartTitle(part) : @"",
                                                            hasAddition ? CarPartTitle(addition) : @"Empty"];
        [self.mountButton setTitleText:self.slot == child
                                           ? [@"BACK TO " stringByAppendingString:CarSlotTitle(self.category)]
                                           : [CarSlotTitle(child) stringByAppendingString:@"  ›"]];
    } else if (self.category == CarSlotFront || self.category == CarSlotRear)
        self.mountMessage.text =
            [NSString stringWithFormat:@"%@  /  No add-on mount", hasPart ? CarPartTitle(part) : @""];
    else if (self.category == CarSlotFrame)
        self.mountMessage.text = @"Frame sets the wheelbase and track width.";
    else
        self.mountMessage.text = @"Motor changes speed and thrust.";
}
- (void)showCar {
    CarDesign *design = [[CarDesign alloc] initWithGarage:self.build];
    [self.studio display:design];
    self.dimensions.text = [NSString stringWithFormat:@"%.2f × %.2f M", design.length, design.halfWidth * 2];
    self.dimensions.accessibilityValue =
        [NSString stringWithFormat:@"%.2f by %.2f metres", design.length, design.halfWidth * 2];
}
- (void)updatePaint {
    CarPart part;
    BOOL canPaint = [self.build partAt:self.slot result:&part];
    self.swatchRow.userInteractionEnabled = canPaint;
    self.swatchRow.accessibilityElementsHidden = !canPaint;
    self.swatchRow.alpha = canPaint ? 1 : 0.26;
    self.paintLabel.text =
        self.slot == CarSlotWheels
            ? [NSString
                  stringWithFormat:@"%@ PAINT", self.wheelPosition
                                                    ? WheelPositionString(self.wheelPosition.integerValue)
                                                    : @"WHEEL"]
            : [CarSlotTitle(self.slot) stringByAppendingString:@" PAINT"];
    GaragePaint color = [self.build paintFor:self.slot wheel:self.wheelPosition];
    BOOL mixed = NO;
    if (self.slot == CarSlotWheels && !self.wheelPosition)
        for (NSNumber *wheel in WheelPositionAllCases())
            if ([self.build paintFor:CarSlotWheels wheel:wheel].hex != color.hex) {
                mixed = YES;
                break;
            }
    self.paintCode.text =
        canPaint ? (mixed ? @"MIXED" : [NSString stringWithFormat:@"#%06X", color.hex]) : nil;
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
- (void)openColorPicker {
    GaragePaint color = [self.build paintFor:self.slot wheel:self.wheelPosition];
    __weak typeof(self) weak = self;
    GaragePaintPicker *picker =
        [[GaragePaintPicker alloc] initWithTitle:self.paintLabel.text ?: @"PAINT"
                                           color:color
                                        onChoose:^(GaragePaint selected) { [weak setPaint:selected]; }];
    [self presentViewController:picker animated:YES completion:nil];
}
@end
