#import "LocomotionReview.h"
#import <AppKit/AppKit.h>

// MARK: - One repeating square metre

static NSImage *Grid(void) {
    // Texel centres straddle the metre seam. The two boundary half-lines
    // form a single major line when the sampler repeats the tile.
    const int size = 200;
    NSBitmapImageRep *tile = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:size pixelsHigh:size bitsPerSample:8 samplesPerPixel:1 hasAlpha:NO isPlanar:NO
        colorSpaceName:NSCalibratedWhiteColorSpace bytesPerRow:size bitsPerPixel:8];
    for (int y=0; y<size; ++y) for (int x=0; x<size; ++x) {
        BOOL major = x==0 || y==0 || x==size-1 || y==size-1;
        tile.bitmapData[y*size+x] = major ? 118 : (x%20==0 || y%20==0 ? 161 : 184);
    }
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(size,size)];
    [image addRepresentation:tile];
    return image;
}

static SCNNode *Light(SCNNode *parent, SCNLightType type, CGFloat intensity) {
    SCNNode *node = SCNNode.node;
    node.light = SCNLight.light;
    node.light.type = type;
    node.light.intensity = intensity;
    [parent addChildNode:node];
    return node;
}

// MARK: - Terrain meshes

typedef struct {
    simd_float3 position, normal;
} ReviewVertex;

static void Triangle(NSMutableData *vertices, simd_float3 a, simd_float3 b, simd_float3 c) {
    simd_float3 cross = simd_cross(b-a,c-a);
    if (simd_length_squared(cross)<1e-10f) return;
    simd_float3 normal = simd_normalize(cross);
    ReviewVertex triangle[] = {{a,normal},{b,normal},{c,normal}};
    [vertices appendBytes:triangle length:sizeof triangle];
}

static void Quad(NSMutableData *vertices, simd_float3 a, simd_float3 b, simd_float3 c, simd_float3 d) {
    Triangle(vertices,a,b,c);
    Triangle(vertices,a,c,d);
}

static void Top(NSMutableData *vertices, float x0, float y0, float x1, float y1) {
    const float w = LOCOMOTION_REVIEW_HALF_WIDTH;
    Quad(vertices,(simd_float3){x0,y0,-w},(simd_float3){x0,y0,w},
         (simd_float3){x1,y1,w},(simd_float3){x1,y1,-w});
}

static SCNGeometry *TerrainGeometry(const LocomotionReviewSurface *surfaces, unsigned count) {
    NSMutableData *tops = [NSMutableData data], *sides = [NSMutableData data], *edges = [NSMutableData data];
    const float w = LOCOMOTION_REVIEW_HALF_WIDTH;
    for (unsigned i=0; i<count; ++i) {
        LocomotionReviewSurface surface = surfaces[i];
        const float x0 = surface.startX, x1 = surface.endX, y0 = surface.startY, y1 = surface.endY;
        const float previousY = i && surfaces[i-1].endX==x0 ? surfaces[i-1].endY : 0;
        const float nextY = i+1<count && surfaces[i+1].startX==x1 ? surfaces[i+1].startY : 0;
        const float slope = (y1-y0)/(x1-x0);
        const float inset = .026f;
        const float topStart = y0 > previousY ? x0+inset : x0, topEnd = y1 > nextY ? x1-inset : x1;
        const float startY = y0+slope*(topStart-x0), endY = y1-slope*(x1-topEnd);
        Top(tops,topStart,startY,topEnd,endY);
        if (topStart>x0) Top(edges,x0,y0,topStart,startY);
        if (topEnd<x1) Top(edges,topEnd,endY,x1,y1);
        if (y0>previousY) Quad(sides,(simd_float3){x0,previousY,-w},(simd_float3){x0,previousY,w},
            (simd_float3){x0,y0,w},(simd_float3){x0,y0,-w});
        if (y1>nextY) Quad(sides,(simd_float3){x1,nextY,w},(simd_float3){x1,nextY,-w},
            (simd_float3){x1,y1,-w},(simd_float3){x1,y1,w});
        Quad(sides,(simd_float3){x0,0,w},(simd_float3){x1,0,w},(simd_float3){x1,y1,w},(simd_float3){x0,y0,w});
        Quad(sides,(simd_float3){x1,0,-w},(simd_float3){x0,0,-w},(simd_float3){x0,y0,-w},(simd_float3){x1,y1,-w});
    }
    NSMutableData *vertices = [NSMutableData data];
    NSMutableArray *elements = [NSMutableArray arrayWithCapacity:3], *materials = [NSMutableArray arrayWithCapacity:3];
    NSArray *colors = @[[NSColor colorWithRed:.39 green:.52 blue:.57 alpha:1],
        [NSColor colorWithRed:.27 green:.35 blue:.38 alpha:1],
        [NSColor colorWithRed:.81 green:.83 blue:.70 alpha:1]];
    NSArray *groups = @[tops,sides,edges];
    for (unsigned i=0; i<3; ++i) {
        NSData *group = groups[i];
        const unsigned count = (unsigned)(group.length/sizeof(ReviewVertex));
        if (!count) continue;
        const uint16_t start = (uint16_t)(vertices.length/sizeof(ReviewVertex));
        NSMutableData *indices = [NSMutableData dataWithLength:count*sizeof(uint16_t)];
        uint16_t *index = indices.mutableBytes;
        for (unsigned j=0; j<count; ++j) index[j] = start+j;
        [vertices appendData:group];
        [elements addObject:[SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
            primitiveCount:count/3 bytesPerIndex:sizeof(uint16_t)]];
        SCNMaterial *material = SCNMaterial.material;
        material.lightingModelName = SCNLightingModelLambert;
        material.diffuse.contents = colors[i];
        [materials addObject:material];
    }
    const NSInteger vertexCount = vertices.length/sizeof(ReviewVertex);
    SCNGeometrySource *positions = [SCNGeometrySource geometrySourceWithData:vertices
        semantic:SCNGeometrySourceSemanticVertex vectorCount:vertexCount floatComponents:YES
        componentsPerVector:3 bytesPerComponent:sizeof(float) dataOffset:offsetof(ReviewVertex,position) dataStride:sizeof(ReviewVertex)];
    SCNGeometrySource *normals = [SCNGeometrySource geometrySourceWithData:vertices
        semantic:SCNGeometrySourceSemanticNormal vectorCount:vertexCount floatComponents:YES
        componentsPerVector:3 bytesPerComponent:sizeof(float) dataOffset:offsetof(ReviewVertex,normal) dataStride:sizeof(ReviewVertex)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:@[positions,normals] elements:elements];
    geometry.materials = materials;
    return geometry;
}

// MARK: - Inspection markers

static SCNNode *ReviewMarker(SCNNode *parent, SCNGeometry *shape, NSColor *color) {
    SCNMaterial *material = SCNMaterial.material;
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = color;
    material.readsFromDepthBuffer = NO;
    material.writesToDepthBuffer = NO;
    shape.materials = @[material];
    SCNNode *node = [SCNNode nodeWithGeometry:shape];
    node.castsShadow = NO;
    node.renderingOrder = 100;
    [parent addChildNode:node];
    return node;
}

@implementation LocomotionReviewStage {
    SCNNode *_sun, *_terrain, *_markers, *_links[2][2], *_shoe[2], *_target, *_balance, *_support;
}
- (instancetype)init {
    if (!(self=[super init])) return nil;
    _scene = SCNScene.scene;
    NSColor *grey = [NSColor colorWithWhite:.71 alpha:1];
    _scene.background.contents = grey;
    _scene.fogColor = grey;
    _scene.fogStartDistance = 7;
    _scene.fogEndDistance = 20;
    SCNNode *parent = _scene.rootNode;
    SCNPlane *plane = [SCNPlane planeWithWidth:50 height:50];
    SCNMaterial *floor = SCNMaterial.material;
    floor.lightingModelName = SCNLightingModelLambert;
    floor.diffuse.contents = Grid();
    floor.diffuse.wrapS = floor.diffuse.wrapT = SCNWrapModeRepeat;
    floor.diffuse.contentsTransform = SCNMatrix4MakeScale(50,50,1);
    floor.diffuse.mipFilter = SCNFilterModeLinear;
    floor.diffuse.maxAnisotropy = 8;
    plane.materials = @[floor];
    SCNNode *ground = [SCNNode nodeWithGeometry:plane];
    ground.name = @"50m grid";
    ground.castsShadow = NO;
    ground.simdEulerAngles = (simd_float3){-M_PI_2,0,0};
    [parent addChildNode:ground];
    Light(parent,SCNLightTypeAmbient,560);
    _sun = Light(parent,SCNLightTypeDirectional,970);
    _sun.light.castsShadow = YES;
    _sun.light.shadowColor = [NSColor colorWithWhite:0 alpha:.54];
    _sun.light.shadowMapSize = CGSizeMake(1024,1024);
    _sun.light.orthographicScale = 3;
    _sun.light.zNear = .1;
    _sun.light.zFar = 15;
    _sun.light.shadowBias = .002;
    _sun.light.shadowRadius = 2;
    _sun.light.shadowSampleCount = 8;
    _sun.light.automaticallyAdjustsShadowProjection = NO;
    _root = SCNNode.node;
    [parent addChildNode:_root];
    _camera = SCNNode.node;
    _camera.camera = SCNCamera.camera;
    _camera.camera.zNear = .05;
    _camera.camera.zFar = 50;
    _camera.camera.projectionDirection = SCNCameraProjectionDirectionVertical;
    [parent addChildNode:_camera];
    [self observe:@"side"];
    return self;
}
+ (NSArray<NSString *> *)views {
    return @[@"front",@"three-quarter",@"side",@"rear",@"feet",@"overhead"];
}
- (void)prepareCourse:(const char *)course {
    [_terrain removeFromParentNode];
    _terrain = nil;
    unsigned count;
    const LocomotionReviewSurface *surfaces = LocomotionReviewSurfaces(course,&count);
    if (!count) return;
    _terrain = [SCNNode nodeWithGeometry:TerrainGeometry(surfaces,count)];
    _terrain.name = @"Review terrain";
    [_scene.rootNode addChildNode:_terrain];
}
- (void)lightSubject:(simd_float3)origin {
    _sun.simdPosition = origin + (simd_float3){3,6,2};
    [_sun simdLookAt:origin];
}
- (void)followYaw:(float)yaw pitch:(float)pitch distance:(float)distance {
    const simd_float3 origin = _root.simdPosition;
    [self lightSubject:origin];
    const simd_float3 aim = origin + (simd_float3){0,.95f,0};
    const float horizontal = cosf(pitch)*distance;
    _camera.camera.fieldOfView = 42;
    _camera.simdPosition = aim + (simd_float3){sinf(yaw)*horizontal,sinf(pitch)*distance,cosf(yaw)*horizontal};
    // An incremental look-at transports the previous roll around the orbit.
    _camera.simdOrientation = simd_mul(simd_quaternion(yaw,(simd_float3){0,1,0}),
                                      simd_quaternion(-pitch,(simd_float3){1,0,0}));
}
- (void)observe:(NSString *)view {
    simd_float3 origin = _root.simdPosition;
    // The light follows the subject to preserve shadow resolution on the long course.
    [self lightSubject:origin];
    BOOL close = [view isEqual:@"feet"], top = [view isEqual:@"overhead"];
    float angle = [view isEqual:@"front"] ? 0 : [view isEqual:@"rear"] ? M_PI :
                  [view isEqual:@"three-quarter"] ? .68f : close ? 1.94f : M_PI_2;
    simd_float3 aim = origin + (simd_float3){0,close ? .64f : .91f,0};
    float distance = close ? 2.45f : 4;
    _camera.camera.fieldOfView = close ? 43 : 32;
    const float rise = _terrain ? (close ? .46f : .59f) : (close ? .24f : .32f);
    _camera.simdPosition = aim + (top ? (simd_float3){0,5,0} :
        (simd_float3){cosf(angle)*distance,rise,sinf(angle)*distance});
    [_camera simdLookAt:aim up:top ? (simd_float3){0,0,-1} : (simd_float3){0,1,0}
              localFront:(simd_float3){0,0,-1}];
}
- (void)hideBiped { _markers.hidden = YES; }
- (void)showBiped:(LocomotionBipedPose)pose landing:(simd_float3)landing {
    if (!_target) {
        SCNNode *parent = _markers = SCNNode.node;
        [_scene.rootNode addChildNode:parent];
        _target = ReviewMarker(parent,[SCNTorus torusWithRingRadius:.058 pipeRadius:.006],NSColor.systemOrangeColor);
        _balance = ReviewMarker(parent,[SCNSphere sphereWithRadius:.021],NSColor.systemPinkColor);
        _support = ReviewMarker(parent,[SCNTorus torusWithRingRadius:.043 pipeRadius:.006],NSColor.systemPurpleColor);
        for (int i=0; i<2; ++i) {
            _shoe[i] = ReviewMarker(parent,[SCNSphere sphereWithRadius:.026],NSColor.systemGreenColor);
            for (int j=0; j<2; ++j)
                _links[i][j] = ReviewMarker(parent,[SCNCylinder cylinderWithRadius:.006 height:1],NSColor.cyanColor);
        }
    }
    _markers.hidden = NO;
    _target.hidden = LocomotionBipedSupportMask(&pose) == 3;
    _target.simdPosition = landing;
    _balance.hidden = _support.hidden = !pose.valid;
    _balance.simdPosition = pose.balancePoint + (simd_float3){0,.024f,0};
    _support.simdPosition = pose.supportPoint + (simd_float3){0,.014f,0};
    for (int i=0; i<2; ++i) {
        _shoe[i].simdPosition = pose.contacts[i];
        _shoe[i].geometry.firstMaterial.diffuse.contents = pose.soles[i].planted ?
            NSColor.systemGreenColor : pose.soles[i].pivot ? NSColor.systemBlueColor : NSColor.systemYellowColor;
        simd_float3 joints[] = {pose.legs[i].hip,pose.legs[i].knee,pose.legs[i].foot};
        for (int j=0; j<2; ++j) {
            SCNNode *link = _links[i][j];
            simd_float3 axis = joints[j+1]-joints[j];
            link.simdPosition = (joints[j]+joints[j+1])*.5f;
            link.simdScale = (simd_float3){1,simd_length(axis),1};
            link.simdOrientation = simd_quaternion((simd_float3){0,1,0},simd_normalize(axis));
        }
    }
}
@end
