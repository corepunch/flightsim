#import "UI.h"
#import "ShopCore.h"

static const CGFloat DeckRadius = 2.48;
static const CGFloat DeckThickness = 0.02;
static const float DeckSurface = 0.265f;

static SCNNode *ShowroomReflectionDeck(void) {
    SCNFloor *floor = [SCNFloor floor];
    floor.width = floor.length = 2 * DeckRadius;
    floor.reflectivity = .47;
    floor.reflectionFalloffStart = 0.08;
    floor.reflectionFalloffEnd = 1.65;
    floor.reflectionResolutionScaleFactor = ShopReflectionResolutionScale;
    floor.reflectionCategoryBitMask = ShopReflectionCategory;

    SCNMaterial *surface = [SCNMaterial material];
    surface.lightingModelName = SCNLightingModelBlinn;
    surface.diffuse.contents = [UIColor colorWithRed:0.087 green:0.114 blue:0.145 alpha:1];
    surface.specular.contents = [UIColor colorWithWhite:0.10 alpha:1];
    surface.shininess = 0.20;
    surface.shaderModifiers = @{ SCNShaderModifierEntryPointFragment : @(ShopReflectionDeckMask()) };
    [surface setValue:@(DeckRadius) forKey:@"deckRadius"];
    floor.firstMaterial = surface;

    SCNNode *node = [SCNNode nodeWithGeometry:floor];
    node.simdPosition = (simd_float3){0, DeckSurface + 0.002f, 0};
    node.castsShadow = NO;
    return node;
}

static void SetCarReflection(SCNNode *car, NSUInteger mask) {
    // Exhaust plumes are additive and would wash out the reflection.
    for (SCNNode *part in car.childNodes) {
        if ([part.name isEqualToString:@"flames"]) continue;
        [part enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
            if (node.geometry) node.categoryBitMask = (node.categoryBitMask & ~ShopReflectionCategory) | mask;
        }];
    }
}

static UIImage *ShowroomWash(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(4, 256)];
        image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
            NSArray *colors = @[
                (id)[UIColor colorWithRed:0.06 green:0.085 blue:0.16 alpha:1].CGColor,
                (id)[UIColor colorWithRed:0.035 green:0.045 blue:0.08 alpha:1].CGColor
            ];
            CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
            CGFloat locations[] = {0, 1};
            CGGradientRef gradient =
                CGGradientCreateWithColors(space, (__bridge CFArrayRef)colors, locations);
            CGContextDrawLinearGradient(ctx.CGContext, gradient, CGPointZero, CGPointMake(0, 256), 0);
            CGGradientRelease(gradient);
            CGColorSpaceRelease(space);
        }];
    });
    return image;
}
static SCNNode *ShowroomPodium(void) {
    SCNNode *stand = [SCNNode node];
    SCNCylinder *base = [SCNCylinder cylinderWithRadius:2.6 height:0.3];
    base.radialSegmentCount = 72;
    SCNMaterial *metal = [SCNMaterial material];
    metal.lightingModelName = SCNLightingModelPhysicallyBased;
    metal.diffuse.contents = [UIColor colorWithRed:0.07 green:0.08 blue:0.12 alpha:1];
    metal.metalness.contents = @0.85;
    metal.roughness.contents = @0.3;
    base.materials = @[ metal ];
    SCNNode *baseNode = [SCNNode nodeWithGeometry:base];
    baseNode.position = SCNVector3Make(0, 0.1, 0);
    [stand addChildNode:baseNode];
    SCNCylinder *top = [SCNCylinder cylinderWithRadius:DeckRadius height:DeckThickness];
    top.radialSegmentCount = 72;
    SCNMaterial *deck = [SCNMaterial material];
    deck.lightingModelName = SCNLightingModelPhysicallyBased;
    deck.diffuse.contents = [UIColor colorWithRed:0.11 green:0.13 blue:0.19 alpha:1];
    deck.roughness.contents = @0.55;
    deck.metalness.contents = @0.4;
    top.materials = @[ deck ];
    SCNNode *topNode = [SCNNode nodeWithGeometry:top];
    topNode.simdPosition = (simd_float3){0, DeckSurface - DeckThickness / 2, 0};
    [stand addChildNode:topNode];
    SCNTube *ring = [SCNTube tubeWithInnerRadius:2.565 outerRadius:2.595 height:0.025];
    ring.radialSegmentCount = 72;
    SCNMaterial *glow = [SCNMaterial material];
    glow.lightingModelName = SCNLightingModelConstant;
    glow.diffuse.contents = UIColor.blackColor;
    glow.emission.contents = UI.cyan;
    glow.emission.intensity = 0.35;
    ring.materials = @[ glow ];
    SCNNode *ringNode = [SCNNode nodeWithGeometry:ring];
    ringNode.name = @"ring";
    ringNode.position = SCNVector3Make(0, 0.23, 0);
    [stand addChildNode:ringNode];
    SCNBox *tooth = [SCNBox boxWithWidth:.043 height:.044 length:.104 chamferRadius:.008];
    tooth.firstMaterial = metal;
    SCNNode *detents = [SCNNode node];
    for (int i = 0; i < 72; i++) {
        float angle = i * (2 * M_PI / 72);
        SCNNode *detent = [SCNNode nodeWithGeometry:tooth];
        detent.simdPosition = (simd_float3){sinf(angle) * 2.527f, .259f, cosf(angle) * 2.527f};
        detent.eulerAngles = SCNVector3Make(0, angle, 0);
        if (i % 6 == 0) detent.scale = SCNVector3Make(3, 1, 1);
        [detents addChildNode:detent];
    }
    [stand addChildNode:detents.flattenedClone];
    return stand;
}
@implementation ShowroomView {
    SCNNode *_rig, *_cameraNode;
    SCNNode *_reflectionDeck;
    __weak SCNNode *_reflectedCar;
    NSMutableArray<SCNNode *> *_stands, *_turntables;
    NSMutableArray<SCNMaterial *> *_rings;
    NSMutableArray *_cars;
    CAGradientLayer *_fade;
    CADisplayLink *_link;
    float _offset, _velocity, _target, _dragStart;
}
- (instancetype)initWithShowsStudio:(BOOL)showsStudio {
    if ((self = [super initWithFrame:CGRectZero options:nil])) {
        self.translatesAutoresizingMaskIntoConstraints = NO;
        self.backgroundColor = UIColor.clearColor;
        self.opaque = showsStudio;
        _rig = [SCNNode node];
        _cameraNode = [SCNNode node];
        _stands = [NSMutableArray new];
        _turntables = [NSMutableArray new];
        _rings = [NSMutableArray new];
        _cars = [NSMutableArray new];
        _fade = [CAGradientLayer layer];
        _fade.colors = @[
            (id)UIColor.clearColor.CGColor, (id)UIColor.blackColor.CGColor, (id)UIColor.blackColor.CGColor,
            (id)UIColor.clearColor.CGColor
        ];
        _fade.locations = @[ @0, @0.2, @0.84, @1 ];
        SCNScene *scene = [SCNScene scene];
        if (showsStudio) {
            _reflectionDeck = ShowroomReflectionDeck();
            scene.background.contents = ShowroomWash();
            scene.fogColor = [UIColor colorWithRed:0.045 green:0.06 blue:0.11 alpha:1];
            scene.fogStartDistance = 17;
            scene.fogEndDistance = 34;
            SCNFloor *floor = [SCNFloor floor];
            floor.reflectivity = 0;
            floor.firstMaterial.lightingModelName = SCNLightingModelConstant;
            floor.firstMaterial.diffuse.contents = [UIColor colorWithRed:0.035 green:0.045 blue:0.08 alpha:1];
            SCNNode *floorNode = [SCNNode nodeWithGeometry:floor];
            floorNode.position = SCNVector3Make(0, -0.05, 0);
            [scene.rootNode addChildNode:floorNode];
        } else
            scene.background.contents = UIColor.clearColor;
        scene.lightingEnvironment.contents = ProceduralTextures.studio;
        scene.lightingEnvironment.intensity = .73;
        self.scene = scene;
        NSArray *colors = @[ UIColor.whiteColor, [UIColor colorWithRed:0.35 green:0.7 blue:1 alpha:1] ];
        for (NSUInteger i = 0; i < 2; i++) {
            SCNNode *light = [SCNNode node];
            light.light = [SCNLight light];
            light.light.type = SCNLightTypeDirectional;
            light.light.color = colors[i];
            light.light.intensity = i == 0 ? 925 : 625;
            light.eulerAngles = i == 0 ? SCNVector3Make(-0.85, 0.55, 0) : SCNVector3Make(-0.3, 2.6, 0);
            [_rig addChildNode:light];
        }
        SCNNode *rim = [SCNNode node];
        rim.light = [SCNLight light];
        rim.light.type = SCNLightTypeDirectional;
        rim.light.color = [UIColor colorWithRed:1 green:.53 blue:.24 alpha:1];
        rim.light.intensity = 710;
        rim.eulerAngles = SCNVector3Make(-.34, -2.05, 0);
        [_rig addChildNode:rim];
        SCNLight *key = _rig.childNodes.firstObject.light;
        key.castsShadow = YES;
        key.shadowMode = SCNShadowModeForward;
        key.shadowMapSize = CGSizeMake(2048, 2048);
        key.shadowSampleCount = 16;
        key.shadowRadius = 4;
        key.shadowColor = [UIColor colorWithWhite:0 alpha:0.6];
        _cameraNode.camera = [SCNCamera camera];
        _cameraNode.camera.projectionDirection = SCNCameraProjectionDirectionHorizontal;
        _cameraNode.camera.fieldOfView = 30;
        _cameraNode.camera.zNear = 0.5;
        _cameraNode.camera.zFar = 80;
        _cameraNode.camera.wantsHDR = YES;
        // Keep the dark studio backdrop from driving up exposure on glossy bodywork.
        _cameraNode.camera.wantsExposureAdaptation = NO;
        _cameraNode.camera.bloomIntensity = 0.12;
        _cameraNode.camera.bloomThreshold = 1.6;
        _cameraNode.camera.bloomBlurRadius = 8;
        _cameraNode.camera.vignettingIntensity = showsStudio ? 0.6 : 0;
        _cameraNode.camera.vignettingPower = 0.8;
        _cameraNode.position = SCNVector3Make(0, 3.78, 10.42);
        [_cameraNode lookAt:SCNVector3Make(0, 0.45, 0)];
        [_rig addChildNode:_cameraNode];
        [scene.rootNode addChildNode:_rig];
        self.pointOfView = _cameraNode;
        self.antialiasingMode = SCNAntialiasingModeMultisampling4X;
        self.preferredFramesPerSecond = 60;
        self.playing = YES;
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                              action:@selector(drag:)];
        pan.delegate = self;
        [self addGestureRecognizer:pan];
        [self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self
                                                                           action:@selector(tap:)]];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitAdjustable;
    }
    return self;
}
- (void)dealloc {
    [_link invalidate];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    _fade.frame = self.bounds;
    self.layer.mask = _fade;
}
- (void)setCars:(NSArray<CarDesign *> *)designs selected:(NSInteger)selected {
    [_reflectionDeck removeFromParentNode];
    _reflectedCar = nil;
    for (SCNNode *stand in _stands) [stand removeFromParentNode];
    [_stands removeAllObjects];
    [_turntables removeAllObjects];
    [_rings removeAllObjects];
    [_cars removeAllObjects];
    for (NSUInteger i = 0; i < designs.count; i++) {
        SCNNode *stand = ShowroomPodium();
        stand.simdPosition = (simd_float3){i * 5.4f, 0, 0};
        [self.scene.rootNode addChildNode:stand];
        [_stands addObject:stand];
        [_rings addObject:[stand childNodeWithName:@"ring" recursively:YES].geometry.firstMaterial];
        SCNNode *table = [SCNNode node];
        table.eulerAngles = SCNVector3Make(0, 0.55, 0);
        [stand addChildNode:table];
        [_turntables addObject:table];
        [_cars addObject:NSNull.null];
        [self place:designs[i] at:i];
    }
    _index = MIN(MAX(selected, 0), MAX((NSInteger)designs.count - 1, 0));
    _offset = _target = _index;
    _velocity = 0;
    [self moveRig];
    [self highlight];
}
- (void)update:(CarDesign *)design at:(NSInteger)i {
    if (i < 0 || i >= (NSInteger)_turntables.count) return;
    [self place:design at:i];
    if (i == _index) {
        self.accessibilityValue = design.name;
        [self updateReflection];
    }
}
- (void)place:(CarDesign *)design at:(NSInteger)i {
    id old = _cars[i];
    if (old != NSNull.null) [old removeFromParentNode];
    SCNNode *car = [CarMesh build:design].node;
    [CarMesh setThrust:0.12 on:car];
    SCNNode *flames = [car childNodeWithName:@"flames" recursively:NO];
    [flames removeFromParentNode];
    SCNVector3 low, high;
    [car getBoundingBoxMin:&low max:&high];
    if (flames) [car addChildNode:flames];
    float footprint = simd_length((simd_float2){MAX(-low.x, high.x), MAX(-low.z, high.z)});
    float scale = MIN(1.3, 2.5 / footprint);
    car.simdScale = (simd_float3){scale, scale, scale};
    car.simdPosition = (simd_float3){0, DeckSurface + CarMeshAxleHeight * scale, 0};
    [_turntables[i] addChildNode:car];
    _cars[i] = car;
    car.name = design.name;
}
- (void)scrollTo:(NSInteger)i animated:(BOOL)animated {
    NSInteger clamped = MIN(MAX(i, 0), MAX((NSInteger)_stands.count - 1, 0));
    _target = clamped;
    if (animated)
        [self startLink];
    else {
        _offset = _target;
        _velocity = 0;
        [self moveRig];
        [self settle];
    }
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)g
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return NO;
}
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)g {
    if (![g isKindOfClass:UIPanGestureRecognizer.class]) return YES;
    CGPoint v = [(UIPanGestureRecognizer *)g velocityInView:self];
    return fabs(v.x) > fabs(v.y);
}
- (CGFloat)pointsPerStand {
    return MAX(self.bounds.size.width * 0.78, 1);
}
- (float)rubber:(float)x {
    return 0.35 * (1 - 1 / (x * 1.6 + 1));
}
- (void)drag:(UIPanGestureRecognizer *)pan {
    float count = _stands.count;
    switch (pan.state) {
    case UIGestureRecognizerStateBegan:
        [_link invalidate];
        _link = nil;
        _dragStart = _offset;
        break;
    case UIGestureRecognizerStateChanged:
    case UIGestureRecognizerStateEnded: {
        float raw = _dragStart - [pan translationInView:self].x / self.pointsPerStand;
        if (raw < 0) raw = -[self rubber:-raw];
        if (raw > count - 1) raw = count - 1 + [self rubber:raw - (count - 1)];
        _offset = raw;
        [self moveRig];
        [self liveIndex];
        if (pan.state != UIGestureRecognizerStateEnded) break;
        _velocity = -[pan velocityInView:self].x / self.pointsPerStand;
        float nearest = roundf(_offset + _velocity * 0.18);
        if (fabsf(_velocity) > 0.6 && nearest == roundf(_dragStart)) nearest += _velocity > 0 ? 1 : -1;
        _target = MIN(MAX(nearest, MAX(0, (float)_index - 2)), MIN(count - 1, (float)_index + 2));
        _target = MIN(MAX(_target, 0), count - 1);
        [self startLink];
        break;
    }
    case UIGestureRecognizerStateCancelled:
    case UIGestureRecognizerStateFailed:
        _target = roundf(_offset);
        [self startLink];
        break;
    default:
        break;
    }
}
- (void)tap:(UITapGestureRecognizer *)g {
    CGFloat x = [g locationInView:self].x;
    if (x < self.bounds.size.width * 0.22 && _index > 0) {
        [UI haptic:RaceFeedbackStyleLight intensity:nil];
        [self scrollTo:_index - 1 animated:YES];
    }
    if (x > self.bounds.size.width * 0.78 && _index < (NSInteger)_stands.count - 1) {
        [UI haptic:RaceFeedbackStyleLight intensity:nil];
        [self scrollTo:_index + 1 animated:YES];
    }
}
- (void)accessibilityIncrement {
    [self scrollTo:_index + 1 animated:YES];
}
- (void)accessibilityDecrement {
    [self scrollTo:_index - 1 animated:YES];
}
- (void)startLink {
    [_link invalidate];
    _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(step:)];
    [_link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}
- (void)step:(CADisplayLink *)link {
    float dt = MIN(1.0 / 30, link.targetTimestamp - link.timestamp);
    float stiffness = 140, damping = 2 * sqrtf(stiffness) * 0.92;
    float accel = stiffness * (_target - _offset) - damping * _velocity;
    _velocity += accel * dt;
    _offset += _velocity * dt;
    [self moveRig];
    [self liveIndex];
    if (fabsf(_target - _offset) < 0.0015 && fabsf(_velocity) < 0.01) {
        _offset = _target;
        _velocity = 0;
        [self moveRig];
        [_link invalidate];
        _link = nil;
        [self settle];
    }
}
- (void)moveRig {
    [SCNTransaction begin];
    [SCNTransaction setDisableActions:YES];
    _rig.simdPosition = (simd_float3){_offset * 5.4f, 0, 0};
    [SCNTransaction commit];
}
- (void)liveIndex {
    NSInteger nearest = (NSInteger)MIN(MAX(roundf(_offset), 0), (float)MAX((NSInteger)_stands.count - 1, 0));
    if (nearest == _index) return;
    _index = nearest;
#if !TARGET_OS_TV
    if (Profile.shared.haptics) [[[UISelectionFeedbackGenerator alloc] init] selectionChanged];
#endif
    [self highlight];
    if (self.onIndexChange) self.onIndexChange(_index);
}
- (void)settle {
    [self liveIndex];
    if (self.onSettle) self.onSettle(_index);
}
- (void)highlight {
    self.accessibilityValue = _cars.count ? [_cars[_index] name] : nil;
    for (NSUInteger i = 0; i < _turntables.count; i++) {
        SCNNode *table = _turntables[i];
        [table removeAllActions];
        if (i == _index) {
            [table runAction:[SCNAction repeatActionForever:[SCNAction rotateByX:0
                                                                               y:-2 * M_PI
                                                                               z:0
                                                                        duration:16]]];
            _rings[i].emission.intensity = 2.2;
        } else {
            [table runAction:[SCNAction rotateToX:0 y:0.55 z:0 duration:0.5 shortestUnitArc:YES]];
            _rings[i].emission.intensity = 0.35;
        }
    }
    [self updateReflection];
}
- (void)updateReflection {
    if (!_reflectionDeck || _index < 0 || _index >= (NSInteger)_cars.count) return;
    SCNNode *car = _cars[_index];
    if (car == _reflectedCar) return;
    SetCarReflection(_reflectedCar, 0);
    SetCarReflection(car, ShopReflectionCategory);
    [_reflectionDeck removeFromParentNode];
    [_stands[_index] addChildNode:_reflectionDeck];
    _reflectedCar = car;
}
@end
