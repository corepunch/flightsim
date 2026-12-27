#import "Review.h"

static SCNNode *Add(SCNScene *scene, SCNGeometry *geometry) {
    SCNNode *node = [SCNNode nodeWithGeometry:geometry];
    [scene.rootNode addChildNode:node];
    return node;
}

static CGFloat Light(NSBitmapImageRep *pixels, NSInteger x, NSInteger y) {
    return [[pixels colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace].redComponent;
}

// A tilted sun projects the frond to the right of the card. Check the receiver
// so a surface-only discard or missing shadow caster fails.
static void CheckShadow(SCNMaterial *material) {
    SCNScene *scene = [SCNScene scene];
    SCNNode *receiver = Add(scene,[SCNPlane planeWithWidth:6 height:6]);
    receiver.geometry.firstMaterial.lightingModelName = SCNLightingModelLambert;
    SCNNode *card = Add(scene,[SCNPlane planeWithWidth:1.6 height:3]);
    card.geometry.firstMaterial = material;
    card.simdPosition = (simd_float3){-1,0,2};
    SCNNode *sun = Add(scene,nil);
    sun.light = [SCNLight light];
    sun.light.type = SCNLightTypeDirectional;
    sun.light.castsShadow = YES;
    sun.light.shadowColor = NSColor.blackColor;
    sun.light.orthographicScale = 5;
    sun.light.maximumShadowDistance = 20;
    sun.simdEulerAngles = (simd_float3){0,-M_PI_4,0};
    SCNNode *camera = Add(scene,nil);
    camera.camera = [SCNCamera camera];
    camera.camera.usesOrthographicProjection = YES;
    camera.camera.orthographicScale = 2;
    camera.simdPosition = (simd_float3){0,0,8};
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
    renderer.scene = scene;
    renderer.pointOfView = camera;
    NSImage *image = [renderer snapshotAtTime:0 withSize:CGSizeMake(256,256) antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *pixels = [NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    CGFloat clear = Light(pixels,128,128);
    NSCAssert(clear>.4 && Light(pixels,192,128)<clear*.6,@"Missing frond shadow");
    NSCAssert(Light(pixels,151,46)>clear*.9 && Light(pixels,233,210)>clear*.9,@"Solid card shadow");
}

static NSInteger Validate(SCNGeometry *g, BOOL palm) {
    NSCAssert([SCNNode nodeWithGeometry:g].castsShadow && g.geometryElementCount==2,@"Missing tree geometry");
    NSCAssert([g geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count &&
              [g geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count,@"Missing vertex data");
    for (SCNMaterial *m in g.materials) NSCAssert(m.diffuse.contents,@"Missing texture");
    SCNMaterial *m = g.materials.lastObject;
    NSCAssert(m.doubleSided && m.writesToDepthBuffer,@"Invalid frond material");
    NSCAssert([m.shaderModifiers[SCNShaderModifierEntryPointFragment] containsString:@"discard_fragment"] &&
              m.shaderModifiers[SCNShaderModifierEntryPointGeometry] && m.shaderModifiers[SCNShaderModifierEntryPointLightingModel],
              @"Missing cutout or wind shader");
    if (palm) {
        CGImageRef map = (__bridge CGImageRef)m.diffuse.contents;
        NSCAssert(CGImageGetWidth(map)==128 && CGImageGetHeight(map)==256,@"Frond dimensions");
    }
    return ReviewTriangles(g);
}

int main(void) {
    @autoreleasepool {
        HWorld *world = ReviewWorld(nil);
        WorldScene *scene=nil;
        HRenderer *view = ReviewRenderer(world,&scene);
        [view updateWorld:world dt:0 viewport:CGSizeZero];
        LCCityMap *city = (LCCityMap *)world.city;
        LCPlantCatalog *plants=[(LCCityScenery *)scene.renderer plants];
        LCPlantCatalog *other=[[LCPlantCatalog alloc] initWithRoots:city.roots];
        [other setNight:.75f];
        NSMutableSet *trees = [NSMutableSet set];
        for (int i=0; i<6; i++) {
            SCNGeometry *g=[plants plant:i bush:NO];
            SCNVector3 high;
            ReviewRequire([g getBoundingBoxMin:NULL max:&high] && fabsf(high.y-LCStreetTreeTop(city.roots,i))<.00001f,
                          @"Canopy height differs from the original mesh bounds");
            SCNGeometry *second=[other plant:i bush:NO];
            ReviewRequire(g!=second && g.materials.lastObject!=second.materials.lastObject &&
                          [[second.materials.lastObject valueForKey:@"nightFoliage"] floatValue]==.75f,
                          @"Independent scenes need independent foliage lighting");
            ReviewRequire([plants distantTree:i]==g.levelsOfDetail.firstObject.geometry,@"Lost the shared distant tree");
            [trees addObject:g];
            NSInteger near = Validate(g,i>=3), far = Validate(g.levelsOfDetail.firstObject.geometry,i>=3);
            NSCAssert(near>far && near<=130 && far<=82,@"Tree triangle budget");
        }
        NSUInteger count = 0;
        for (SCNNode *cell in ReviewNodes(view.scene.rootNode,@"CityMap:fixtures")) for (SCNNode *node in cell.childNodes) {
            if (![trees containsObject:node.geometry]) continue;
            NSCAssert(ReviewPlacement(city,node,YES),@"Misplaced tree");
            count++;
        }
        NSCAssert(count && trees.count==6,@"Missing foliage");
        CheckShadow([plants plant:3 bush:NO].materials.lastObject);
        puts("PASS: mapped plantings, six shared variants, both detail levels and cutout shadows.");
    }
}
