#import "Driftline.h"
#import "App.h"
#import "Render.h"
#import "Common.h"
#import "../../plugins/space/render/SpaceRender.h"

static PlatformImage *DImage(NSURL *url) {
    if (!url) return nil;
#if TARGET_OS_OSX
    return [[NSImage alloc] initWithContentsOfURL:url];
#else
    return [UIImage imageWithContentsOfFile:url.path];
#endif
}

static void DRepeat(SCNMaterialProperty *property) {
    property.wrapS = property.wrapT = SCNWrapModeRepeat;
    property.mipFilter = SCNFilterModeLinear;
}

static SCNMaterial *DTexture(NSString *set, BOOL emit) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelPhysicallyBased;
    NSURL *color = FSURL(@"textures", [set stringByAppendingString:@"_color"], @"jpg");
    NSURL *normal = FSURL(@"textures", [set stringByAppendingString:@"_normal"], @"png");
    NSURL *rough = FSURL(@"textures", [set stringByAppendingString:@"_rough"], @"png");
    NSURL *metal = FSURL(@"textures", [set stringByAppendingString:@"_metal"], @"png");
    material.diffuse.contents = DImage(color) ?: [SKColor colorWithWhite:0.28 alpha:1];
    if (normal) {
        material.normal.contents = DImage(normal);
        material.normal.intensity = 1.15;
    }
    material.roughness.contents = DImage(rough) ?: @0.62;
    material.metalness.contents = DImage(metal) ?: @0.55;
    material.metalness.intensity = 0.72;
    DRepeat(material.diffuse);
    DRepeat(material.normal);
    DRepeat(material.roughness);
    DRepeat(material.metalness);
    if (emit) {
        NSURL *glow = FSURL(@"textures", @"lights_emit", @"jpg");
        material.emission.contents = DImage(glow) ?: [SKColor colorWithRed:0.95 green:0.62 blue:0.22 alpha:1];
        material.emission.intensity = 1.4;
        DRepeat(material.emission);
    }
    return material;
}

static NSString *DSetForMaterial(NSString *name) {
    if ([name isEqualToString:@"Deck"]) return @"deck";
    if ([name isEqualToString:@"Bulkhead"]) return @"bulkhead";
    if ([name isEqualToString:@"Hazard"]) return @"hazard";
    if ([name isEqualToString:@"Marking"]) return @"marking";
    if ([name isEqualToString:@"Vent"]) return @"vent";
    if ([name isEqualToString:@"Light"]) return @"lights";
    return nil;
}

static void DDressHangar(SCNNode *node) {
    for (SCNMaterial *material in node.geometry.materials) {
        NSString *set = DSetForMaterial(material.name);
        if (!set) continue;
        SCNMaterial *dressed = DTexture(set, [set isEqualToString:@"lights"]);
        material.lightingModelName = dressed.lightingModelName;
        material.diffuse.contents = dressed.diffuse.contents;
        material.normal.contents = dressed.normal.contents;
        material.normal.intensity = dressed.normal.intensity;
        material.roughness.contents = dressed.roughness.contents;
        material.metalness.contents = dressed.metalness.contents;
        material.metalness.intensity = dressed.metalness.intensity;
        material.emission.contents = dressed.emission.contents;
        material.emission.intensity = dressed.emission.intensity;
        DRepeat(material.diffuse);
        DRepeat(material.normal);
    }
    for (SCNNode *child in node.childNodes) DDressHangar(child);
}

static SCNNode *DBox(SCNVector3 size, simd_float3 position, SCNMaterial *material) {
    SCNBox *box = [SCNBox boxWithWidth:size.x height:size.y length:size.z chamferRadius:0];
    box.materials = @[material];
    SCNNode *node = [SCNNode nodeWithGeometry:box];
    node.simdPosition = position;
    return node;
}

@implementation DRenderer {
    DWorld *_world;
    SCNNode *_camera, *_parent, *_hangar, *_stars;
    NSMutableArray<ShipView *> *_ships;
    NSMutableDictionary<NSString *, SCNNode *> *_people, *_bodies;
}

- (instancetype)initWithWorld:(DWorld *)world scene:(SCNScene *)scene camera:(SCNNode *)camera parent:(SCNNode *)parent {
    if (!(self = [super init])) return nil;
    _world = world;
    _camera = camera;
    _parent = parent;
    _ships = [NSMutableArray array];
    _people = [NSMutableDictionary dictionary];
    _bodies = [NSMutableDictionary dictionary];
    camera.camera.zFar = 20000;
    camera.camera.zNear = 0.2;
    camera.camera.fieldOfView = 68;
    [self buildLights:scene];
    [self buildHangar];
    [self buildStars];
    [self buildBodies];
    [self buildCraft];
    [self buildPeople];
    return self;
}

- (void)buildLights:(SCNScene *)scene {
    scene.background.contents = [SKColor blackColor];
    SCNNode *ambient = [SCNNode node];
    ambient.light = [SCNLight light];
    ambient.light.type = SCNLightTypeAmbient;
    ambient.light.intensity = 170;
    ambient.light.color = [SKColor colorWithWhite:0.55 alpha:1];
    [_parent addChildNode:ambient];
    SCNNode *sun = [SCNNode node];
    sun.light = [SCNLight light];
    sun.light.type = SCNLightTypeDirectional;
    sun.light.intensity = 1100;
    sun.eulerAngles = SCNVector3Make(-0.7, 0.5, 0);
    [_parent addChildNode:sun];
    for (NSNumber *z in @[@(-30), @(-10), @10, @30]) {
        SCNNode *lamp = [SCNNode node];
        lamp.light = [SCNLight light];
        lamp.light.type = SCNLightTypeOmni;
        lamp.light.intensity = 980;
        lamp.light.color = [SKColor colorWithRed:0.78 green:0.9 blue:1 alpha:1];
        lamp.simdPosition = simd_make_float3(0, 14.5f, z.floatValue);
        [_parent addChildNode:lamp];
    }
}

- (void)buildHangarFallback {
    SCNMaterial *deck = DTexture(@"deck", NO);
    SCNMaterial *wall = DTexture(@"bulkhead", NO);
    SCNMaterial *hazard = DTexture(@"hazard", NO);
    SCNMaterial *light = DTexture(@"lights", YES);
    [_hangar addChildNode:DBox(SCNVector3Make(72, 0.4, 96), simd_make_float3(0, -0.2f, 0), deck)];
    [_hangar addChildNode:DBox(SCNVector3Make(72, 0.4, 96), simd_make_float3(0, 16.2f, 0), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(0.4, 16, 96), simd_make_float3(-36, 8, 0), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(0.4, 16, 96), simd_make_float3(36, 8, 0), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(72, 16, 0.4), simd_make_float3(0, 8, 48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(22, 16, 0.4), simd_make_float3(-25, 8, -48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(22, 16, 0.4), simd_make_float3(25, 8, -48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(28, 4, 0.4), simd_make_float3(0, 14, -48), wall)];
    [_hangar addChildNode:DBox(SCNVector3Make(28, 0.08, 1.4), simd_make_float3(0, 0.04f, -47.2f), hazard)];
    for (NSNumber *z in @[@(-30), @(-10), @10, @30])
        [_hangar addChildNode:DBox(SCNVector3Make(20, 0.08, 2.2), simd_make_float3(0, 15.9f, z.floatValue), light)];
}

- (void)buildHangar {
    _hangar = [SCNNode node];
    NSURL *baked = FSURL(@"models", @"HangarBay", @"scn");
    SCNScene *scene = baked ? [SCNScene sceneWithURL:baked options:nil error:nil] : nil;
    if (scene.rootNode.childNodes.count) {
        for (SCNNode *child in scene.rootNode.childNodes) {
            SCNNode *clone = child.clone;
            DDressHangar(clone);
            [_hangar addChildNode:clone];
        }
    } else {
        [self buildHangarFallback];
    }
    [self buildHangarCues];
    [_parent addChildNode:_hangar];
}

- (void)buildHangarCues {
    SCNMaterial *hazard = DTexture(@"hazard", NO);
    SCNMaterial *mark = DTexture(@"marking", NO);
    SCNMaterial *light = DTexture(@"lights", YES);
    SCNMaterial *deck = DTexture(@"deck", NO);
    for (DCraft *craft in _world.craft) {
        DShipFit *fit = [_world.trade fitNamed:craft.identifier];
        SCNNode *pad = DBox(SCNVector3Make(14, 0.05, 16), fit.bay + simd_make_float3(0, -0.85f, 0), mark);
        [_hangar addChildNode:pad];
        SCNNode *lip = DBox(SCNVector3Make(14.4, 0.04, 0.35), fit.bay + simd_make_float3(0, -0.82f, -8.1f), hazard);
        [_hangar addChildNode:lip];
    }
    for (int i = 0; i < 6; i++) {
        float z = 28.0f - i * 12.0f;
        [_hangar addChildNode:DBox(SCNVector3Make(1.2, 0.04, 3.2), simd_make_float3(0, 0.05f, z), mark)];
    }
    [_hangar addChildNode:DBox(SCNVector3Make(28, 0.06, 1.6), simd_make_float3(0, 0.06f, -46.4f), hazard)];
    for (NSNumber *x in @[@(-13.4), @13.4]) {
        SCNNode *guide = DBox(SCNVector3Make(0.28, 11.2, 0.28), simd_make_float3(x.floatValue, 5.6f, -47.6f), light);
        [_hangar addChildNode:guide];
        SCNNode *lamp = [SCNNode node];
        lamp.light = [SCNLight light];
        lamp.light.type = SCNLightTypeOmni;
        lamp.light.intensity = 700;
        lamp.light.color = [SKColor colorWithRed:0.35 green:0.95 blue:1 alpha:1];
        lamp.simdPosition = simd_make_float3(x.floatValue, 6.0f, -46.5f);
        [_hangar addChildNode:lamp];
    }
    simd_float3 terminal = _world.marketTerminal;
    [_hangar addChildNode:DBox(SCNVector3Make(3.2, 1.4, 1.6), terminal + simd_make_float3(0, 0.7f, 0), deck)];
    [_hangar addChildNode:DBox(SCNVector3Make(2.6, 0.9, 0.12), terminal + simd_make_float3(0, 1.7f, -0.7f), light)];
    SCNNode *desk = [SCNNode node];
    desk.light = [SCNLight light];
    desk.light.type = SCNLightTypeOmni;
    desk.light.intensity = 520;
    desk.light.color = [SKColor colorWithRed:1 green:0.82 blue:0.4 alpha:1];
    desk.simdPosition = terminal + simd_make_float3(0, 2.2f, 0);
    [_hangar addChildNode:desk];
}

- (void)buildStars {
    _stars = [SCNNode node];
    for (int i = 0; i < 180; i++) {
        float u = (i * 37 % 180) / 180.0f, v = (i * 53 % 180) / 180.0f;
        SCNNode *star = [SCNNode nodeWithGeometry:[SCNSphere sphereWithRadius:1.6 + (i % 3)]];
        star.geometry.firstMaterial.lightingModelName = SCNLightingModelConstant;
        star.geometry.firstMaterial.diffuse.contents = [SKColor whiteColor];
        float theta = u * 2 * (float)M_PI, phi = v * (float)M_PI;
        star.simdPosition = simd_make_float3(sinf(phi) * cosf(theta), cosf(phi), sinf(phi) * sinf(theta)) * 8000;
        [_stars addChildNode:star];
    }
    [_parent addChildNode:_stars];
}

- (SCNNode *)capital:(DBody *)body {
    CapitalView *view = [[CapitalView alloc] initWithAsset:body.asset style:body.style];
    SCNNode *node = view.node ?: [SCNNode node];
    if (!view.node) {
        SCNNode *fallback = [SCNNode nodeWithGeometry:[SCNSphere sphereWithRadius:MAX(4, body.radius * 0.4f)]];
        fallback.geometry.firstMaterial.diffuse.contents = [SKColor grayColor];
        [node addChildNode:fallback];
    }
    node.name = body.identifier;
    return node;
}

- (void)buildBodies {
    for (DBody *body in _world.bodies) {
        SCNNode *node = [self capital:body];
        node.simdPosition = body.position;
        [_parent addChildNode:node];
        _bodies[body.identifier] = node;
    }
}

- (ShipView *)shipView:(NSString *)identifier {
    const ShipDef *def = ShipDefNamed(identifier);
    ShipView *view = def ? [ShipView shipWithDefinition:def smoke:NO] : nil;
    if (view.node) return view;
    return nil;
}

- (void)buildCraft {
    for (DCraft *craft in _world.craft) {
        ShipView *view = [self shipView:craft.identifier];
        if (view) {
            [_ships addObject:view];
            [_parent addChildNode:view.node];
        } else {
            SCNNode *fallback = [SCNNode nodeWithGeometry:[SCNBox boxWithWidth:4 height:1.4 length:8 chamferRadius:0.2]];
            fallback.geometry.firstMaterial.diffuse.contents = [SKColor lightGrayColor];
            [_parent addChildNode:fallback];
            [_ships addObject:(ShipView *)fallback];
        }
    }
}

- (void)buildPeople {
    NSMutableArray *people = [NSMutableArray arrayWithObject:_world.player];
    [people addObjectsFromArray:_world.crew];
    for (DPerson *person in people) {
        SCNNode *node = [DPeople nodeForAppearance:person.appearance];
        if (!node) {
            node = [SCNNode nodeWithGeometry:[SCNCapsule capsuleWithCapRadius:0.28 height:1.7]];
            node.geometry.firstMaterial.diffuse.contents = [SKColor orangeColor];
        }
        [_parent addChildNode:node];
        _people[person.identifier] = node;
    }
}

- (SCNNode *)craftNode:(NSUInteger)index {
    id item = _ships[index];
    return [item isKindOfClass:ShipView.class] ? ((ShipView *)item).node : (SCNNode *)item;
}

- (void)sync:(float)dt {
    NSUInteger i = 0;
    BOOL inside = YES;
    if (_world.activity != DOnFoot) {
        simd_float3 p = _world.cameraFocus;
        inside = p.z > -60 && fabsf(p.x) < 50 && p.y < 24;
    }
    _hangar.hidden = !inside && _world.activity != DOnFoot;
    for (DCraft *craft in _world.craft) {
        SCNNode *node = [self craftNode:i];
        BOOL flyingThis = _world.activity != DOnFoot && [craft.identifier isEqualToString:_world.trade.ledger.ship];
        node.hidden = !(craft.parked || flyingThis);
        node.simdPosition = craft.position;
        node.simdOrientation = craft.orientation;
        id item = _ships[i];
        if ([item isKindOfClass:ShipView.class])
            [(ShipView *)item updateThrottle:craft.move.throttle boost:craft.move.boosting hull:1 alive:YES dt:dt];
        i++;
    }
    NSMutableArray *people = [NSMutableArray arrayWithObject:_world.player];
    [people addObjectsFromArray:_world.crew];
    for (DPerson *person in people) {
        SCNNode *node = _people[person.identifier];
        BOOL show = person.crew || _world.activity == DOnFoot;
        node.hidden = !show;
        node.simdPosition = person.position;
        node.simdEulerAngles = (simd_float3){0, person.yaw + (float)M_PI, 0};
        [DPeople pose:node speed:person.speed dt:dt];
    }
    for (DBody *body in _world.bodies) {
        SCNNode *node = _bodies[body.identifier];
        node.simdPosition = body.position;
        if ([body.identifier isEqualToString:@"drift"]) node.hidden = _world.activity == DOnFoot;
        if (simd_length_squared(body.velocity) > 1)
            node.simdOrientation = LookRotation(simd_normalize(body.velocity), simd_make_float3(0, 1, 0));
    }
    _stars.simdPosition = _camera.simdPosition;
    simd_float3 focus = _world.cameraFocus;
    if (_world.activity != DOnFoot) {
        simd_float3 back = -QuatForward(_world.shipOrientation);
        simd_float3 up = QuatUp(_world.shipOrientation);
        _camera.simdPosition = focus + back * 18 + up * 5;
        _camera.simdOrientation = LookRotation(focus - _camera.simdPosition, up);
    } else {
        simd_float3 back = simd_make_float3(sinf(_world.lookYaw), 0, cosf(_world.lookYaw));
        _camera.simdPosition = focus - back * 6.5f + simd_make_float3(0, 1.8f + _world.lookPitch * 2, 0);
        _camera.simdOrientation = LookRotation(focus - _camera.simdPosition, simd_make_float3(0, 1, 0));
    }
}

@end
