#import "Render.h"
#import "Common.h"
#import "ShopCore/ShopCore.h"

static const float ShowroomModelRadius = 1.65f;
static const CGFloat ShowroomDeckRadius = 1.30;
static const CGFloat ShowroomDeckHeight = 0.16;

static SKColor *ShowroomColor(simd_float3 rgb) {
    return [SKColor colorWithRed:rgb.x green:rgb.y blue:rgb.z alpha:1];
}

static SCNMaterial *ShowroomMaterial(SKColor *color, CGFloat metalness, CGFloat emission) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelPhysicallyBased;
    material.diffuse.contents = color;
    material.metalness.contents = @(metalness);
    material.roughness.contents = @0.43;
    if (emission > 0) {
        material.emission.contents = color;
        material.emission.intensity = emission;
    }
    return material;
}

static SCNNode *ReflectiveDeck(void) {
    const CGFloat radius = 1.255;
    SCNFloor *floor = [SCNFloor floor];
    floor.width = 2 * radius;
    floor.length = 2 * radius;
    floor.reflectivity = 0.36;
    floor.reflectionFalloffStart = 0.20;
    floor.reflectionFalloffEnd = 1.90;
    floor.reflectionResolutionScaleFactor = ShopReflectionResolutionScale;
    floor.reflectionCategoryBitMask = ShopReflectionCategory;

    SCNMaterial *surface = [SCNMaterial material];
    surface.lightingModelName = SCNLightingModelBlinn;
    surface.diffuse.contents = ShowroomColor(simd_make_float3(0.25f, 0.31f, 0.39f));
    surface.specular.contents = [SKColor colorWithWhite:0.11 alpha:1];
    surface.shininess = 0.20;
    surface.shaderModifiers = @{ SCNShaderModifierEntryPointFragment : @(ShopReflectionDeckMask()) };
    [surface setValue:@(radius) forKey:@"deckRadius"];
    floor.firstMaterial = surface;

    SCNNode *node = [SCNNode nodeWithGeometry:floor];
    node.position = SCNVector3Make(0, ShowroomDeckHeight / 2 + 0.002, 0);
    node.castsShadow = NO;
    return node;
}

static SCNGeometry *EquipmentGeometry(NSString *shape, simd_float3 size) {
    if (!isfinite(simd_length_squared(size)) || simd_any(size < 0)) return nil;
    if ([shape isEqualToString:@"box"] && simd_reduce_min(size) > 0) {
        return [SCNBox boxWithWidth:size.x height:size.y length:size.z
                     chamferRadius:fminf(0.055f, simd_reduce_min(size) * 0.18f)];
    }
    if ([shape isEqualToString:@"cylinder"] && size.x > 0 && size.y > 0)
        return [SCNCylinder cylinderWithRadius:size.x height:size.y];
    if ([shape isEqualToString:@"tube"] && size.x > size.y && size.z > 0)
        return [SCNTube tubeWithInnerRadius:size.y outerRadius:size.x height:size.z];
    if ([shape isEqualToString:@"cone"] && size.z > 0)
        return [SCNCone coneWithTopRadius:size.x bottomRadius:size.y height:size.z];
    return nil;
}

static NSDictionary<NSString *, SCNNode *> *ReadEquipment(NSURL *url) {
    id data = FSJSON(url);
    NSDictionary *palette = JSONObject(data, @"materials"), *models = JSONObject(data, @"models");
    NSMutableDictionary<NSString *, SCNMaterial *> *materials = [NSMutableDictionary dictionary];
    for (NSString *key in palette) {
        id material = JSONObject(palette, key);
        materials[key] = ShowroomMaterial(ShowroomColor(JSONVec3(material, @"color", simd_make_float3(0.5f, 0.5f, 0.5f))),
                                         JSONFloat(material, @"metalness", 0), JSONFloat(material, @"emission", 0));
    }
    NSMutableDictionary<NSString *, SCNNode *> *equipment = [NSMutableDictionary dictionary];
    for (NSString *name in models) {
        SCNNode *model = [SCNNode node];
        for (id part in JSONArray(models, name)) {
            SCNGeometry *geometry = EquipmentGeometry(JSONString(part, @"shape"), JSONVec3(part, @"size", 0));
            NSString *materialName = JSONString(part, @"material");
            SCNMaterial *material = materialName ? materials[materialName] : nil;
            if (!geometry || !material) {
                NSLog(@"Showroom %@: invalid shape or material in %@", url.lastPathComponent, name);
                continue;
            }
            geometry.firstMaterial = material;
            SCNNode *node = [SCNNode nodeWithGeometry:geometry];
            node.simdPosition = JSONVec3(part, @"position", 0);
            node.simdEulerAngles = JSONVec3(part, @"rotation", 0) * (float)(M_PI / 180);
            [model addChildNode:node];
        }
        if (model.childNodes.count) equipment[name] = model;
    }
    return [equipment copy];
}

static SCNNode *EquipmentModel(NSString *name) {
    if (!name.length) return nil;
    NSURL *url = FSURL(@"Data", @"showroom", @"json");
    if (!url) return nil;
    static NSMutableDictionary<NSURL *, NSDictionary<NSString *, SCNNode *> *> *sets;
    @synchronized (ShopShowroom.class) {
        if (!sets) sets = [NSMutableDictionary dictionary];
        NSDictionary *models = sets[url];
        if (!models) sets[url] = models = ReadEquipment(url);
        return [models[name] clone];
    }
}

static SCNLight *AddStudioLight(SCNNode *parent, SCNLightType type, SKColor *color, CGFloat intensity, simd_float3 angles) {
    SCNNode *node = [SCNNode node];
    node.light = [SCNLight light];
    node.light.type = type;
    node.light.color = color;
    node.light.intensity = intensity;
    node.simdEulerAngles = angles;
    [parent addChildNode:node];
    return node.light;
}

// The farthest hull vertex from the rotation axis bounds every yaw angle.
static float ShipTurnRadius(SCNGeometry *geometry, simd_float3 center, float fallback) {
    SCNGeometrySource *vertices = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    if (!vertices.floatComponents || vertices.bytesPerComponent != sizeof(float) || vertices.componentsPerVector < 3)
        return fallback;
    const unsigned char *data = vertices.data.bytes;
    float radius = 0;
    for (NSInteger i = 0; i < vertices.vectorCount; i++) {
        NSUInteger offset = vertices.dataOffset + i * vertices.dataStride;
        float coordinates[3];
        if (offset > vertices.data.length || vertices.data.length - offset < sizeof(coordinates)) return fallback;
        memcpy(coordinates, data + offset, sizeof(coordinates));
        simd_float3 vertex = simd_make_float3(coordinates[0], coordinates[1], coordinates[2]) - center;
        radius = fmaxf(radius, simd_length(vertex.xz));
    }
    return radius > 0 ? radius : fallback;
}

@implementation ShopShowroom {
    SCNNode *_camera, *_turntable, *_plinth;
    NSString *_ship, *_equipment, *_game;
    NSTimeInterval _rotationStart;
    float _turnRadius, _halfHeight;
}

- (instancetype)initWithViewportSize:(CGSize)size {
    if ((self = [super initWithViewportSize:size])) {
        SCNScene *scene = [SCNScene scene];
        scene.background.contents = SKColor.clearColor;
        scene.lightingEnvironment.contents = [SKColor colorWithWhite:0.35 alpha:1];
        scene.lightingEnvironment.intensity = 1.15;
        SCNLight *key = AddStudioLight(scene.rootNode, SCNLightTypeDirectional, SKColor.whiteColor,
                                      1750, simd_make_float3(-0.96f, -0.42f, 0));
        key.castsShadow = YES;
        key.shadowMode = SCNShadowModeForward;
        key.shadowMapSize = CGSizeMake(1024, 1024);
        key.shadowSampleCount = 12;
        key.shadowRadius = 4;
        key.shadowColor = [SKColor colorWithWhite:0 alpha:0.66];
        AddStudioLight(scene.rootNode, SCNLightTypeDirectional, ShowroomColor(simd_make_float3(0.32f, 0.62f, 1)),
                       960, simd_make_float3(-0.35f, 2.6f, 0));
        AddStudioLight(scene.rootNode, SCNLightTypeAmbient, SKColor.whiteColor, 320, 0);

        _camera = [SCNNode node];
        _camera.camera = [SCNCamera camera];
        _camera.camera.usesOrthographicProjection = YES;
        _camera.camera.wantsHDR = NO;
        _camera.camera.zNear = 0.1;
        _camera.camera.zFar = 25;
        _camera.simdPosition = simd_make_float3(0, 3.8f, 7);
        [_camera lookAt:SCNVector3Make(0, -0.18, 0)];
        [scene.rootNode addChildNode:_camera];

        _turntable = [SCNNode node];
        [scene.rootNode addChildNode:_turntable];
        _plinth = [SCNNode node];
        SCNCylinder *deck = [SCNCylinder cylinderWithRadius:ShowroomDeckRadius height:ShowroomDeckHeight];
        deck.radialSegmentCount = 64;
        deck.firstMaterial = ShowroomMaterial(ShowroomColor(simd_make_float3(0.18f, 0.23f, 0.31f)), 0.20, 0);
        SCNNode *deckNode = [SCNNode nodeWithGeometry:deck];
        deckNode.castsShadow = NO;
        [_plinth addChildNode:deckNode];
        [_plinth addChildNode:ReflectiveDeck()];
        SCNTube *rim = [SCNTube tubeWithInnerRadius:1.235 outerRadius:1.255 height:0.025];
        rim.radialSegmentCount = 64;
        rim.firstMaterial = ShowroomMaterial(ShowroomColor(simd_make_float3(0.11f, 0.64f, 0.88f)), 0.22, 0.34);
        SCNNode *ring = [SCNNode nodeWithGeometry:rim];
        ring.castsShadow = NO;
        ring.simdPosition = simd_make_float3(0, 0.09f, 0);
        [_plinth addChildNode:ring];
        [scene.rootNode addChildNode:_plinth];

        self.scnScene = scene;
        self.pointOfView = _camera;
    }
    return self;
}

- (void)fitCamera {
    CGFloat aspect = self.viewportSize.width / MAX(1, self.viewportSize.height);
    // Include the elevated camera's view of the ship and the platform beneath it.
    CGFloat horizontal = MAX(ShowroomDeckRadius, _turnRadius) + 0.085;
    CGFloat vertical = 0.50 * horizontal + 0.87 * _halfHeight + 0.27;
    _camera.camera.orthographicScale = MAX(MAX(1.40, vertical), horizontal / MAX(0.15, aspect));
}

- (void)layoutIn:(CGRect)area {
    CGFloat scale = MAX(1, MAX(CGRectGetWidth(area), CGRectGetHeight(area)) / 760);
    self.viewportSize = CGSizeMake(CGRectGetWidth(area) / scale, CGRectGetHeight(area) / scale);
    [self setScale:scale];
    self.position = RectCenter(area);
    [self fitCamera];
}

- (void)showShip:(NSString *)ship equipment:(NSString *)equipment {
    NSString *game = FSGame();
    if ([_game isEqualToString:game] && (_ship == ship || [_ship isEqualToString:ship]) &&
        (_equipment == equipment || [_equipment isEqualToString:equipment])) return;
    _game = game;
    _ship = [ship copy];
    _equipment = [equipment copy];
    for (SCNNode *node in _turntable.childNodes) [node removeFromParentNode];
    SCNNode *model = EquipmentModel(equipment);
    if (ship.length) {
        SCNGeometry *geometry = [ShipView geometryForDefinition:ShipDefNamed(ship)];
        model = geometry ? [SCNNode nodeWithGeometry:geometry] : nil;
    }
    SCNVector3 lo, hi;
    _plinth.hidden = ![model getBoundingBoxMin:&lo max:&hi];
    if (_plinth.hidden) return;
    simd_float3 min = SCNVector3ToFloat3(lo), max = SCNVector3ToFloat3(hi);
    simd_float3 half = (max - min) / 2, center = (min + max) / 2;
    float scale = ShowroomModelRadius / fmaxf(0.001f, simd_length(half));
    float radius = simd_length(half.xz);
    if (model.geometry) radius = ShipTurnRadius(model.geometry, center, radius);
    _turnRadius = radius * scale;
    _halfHeight = half.y * scale;
    model.simdScale = simd_make_float3(scale, scale, scale);
    model.simdPosition = -center * scale;
    [model enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
        node.castsShadow = YES;
        if (node.geometry) node.categoryBitMask |= ShopReflectionCategory;
    }];
    [_turntable addChildNode:model];
    _plinth.simdPosition = simd_make_float3(0, -_halfHeight - 0.25f, 0);
    [self fitCamera];
    _rotationStart = 0;
    [self rotateAtTime:0];
}

- (void)rotateAtTime:(NSTimeInterval)time {
    if (!_rotationStart && time > 0) _rotationStart = time;
    NSTimeInterval angle = time > 0 ? fmod((time - _rotationStart) * 0.38, M_PI * 2) : 0;
    _turntable.simdEulerAngles = simd_make_float3(0, 0.58f + (float)angle, 0);
}
@end
