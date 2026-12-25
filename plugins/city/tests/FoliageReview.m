#import "PropReview.h"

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
    SCNMaterial *proxy=[material copy];
    // This cutout shadow fixture uses the authored 0..1 SCNPlane, not a
    // packed prop. Undo only the integer UV scale for this proxy geometry.
    proxy.diffuse.contentsTransform=SCNMatrix4Mult(SCNMatrix4MakeScale(MeshPropUVTicks,MeshPropUVTicks,1),material.diffuse.contentsTransform);
    card.geometry.firstMaterial = proxy;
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
        HRenderer *view = ReviewRenderer(world,NULL);
        [view updateWorld:world dt:0 viewport:CGSizeZero];
        LCCityMap *city = (LCCityMap *)world.city;
        NSMutableSet<NSString *> *trees = [NSMutableSet set];
        NSMutableDictionary<NSString *,MeshStaticPropStream *> *drawn=[NSMutableDictionary dictionary];
        for (int i=0; i<6; i++) {
            SCNGeometry *g = [LCReviewProps(city) tree:i];
            NSCAssert(g.name.length,@"No source prop identity");[trees addObject:g.name];
            NSInteger near = Validate(g,i>=3), far = Validate(g.levelsOfDetail.firstObject.geometry,i>=3);
            NSCAssert(near>far && near<=130 && far<=82,@"Tree triangle budget");
        }
        NSUInteger count = 0;
        for (SCNNode *cell in ReviewNodes(view.scene.rootNode,@"CityMap:fixtures")) for (SCNNode *node in cell.childNodes) {
            if (!node.geometry.name || ![trees containsObject:node.geometry.name]) continue;
            MeshStaticPropStream *actual=MeshStaticPropData(node.geometry);
            NSCAssert(actual && (!drawn[node.geometry.name] || drawn[node.geometry.name]==actual),@"Tree instances rebuilt their shared vertex data");
            drawn[node.geometry.name]=actual;
            NSCAssert(ReviewPlacement(city,node,YES),@"Misplaced tree");
            count++;
        }
        NSCAssert(count && trees.count==6,@"Missing foliage");
        CheckShadow([LCReviewProps(city) tree:3].materials.lastObject);
        puts("PASS: mapped plantings, six shared variants, both detail levels and cutout shadows.");
    }
}
