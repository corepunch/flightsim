#import "Review.h"

enum { Width = 1440, Height = 900 };
static const float FOV = 39;

static id<MTLTexture> ReviewTarget(id<MTLDevice> device,MTLPixelFormat format,MTLTextureUsage usage,MTLStorageMode storage) {
    MTLTextureDescriptor *descriptor = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format
                                                                                         width:Width height:Height mipmapped:NO];
    descriptor.usage = usage;
    descriptor.storageMode = storage;
    return [device newTextureWithDescriptor:descriptor];
}

@interface ReviewMask : NSObject
@property(nonatomic,readonly) NSUInteger triangles;
- (instancetype)initWithDevice:(id<MTLDevice>)device front:(LCMesh *)front tools:(NSData *)tools;
- (void)encode:(id<MTLCommandBuffer>)command view:(simd_float4x4)view;
- (SCNMaterial *)material:(SCNMaterial *)original;
@end

@implementation ReviewMask {
    id<MTLTexture> _texture;
    MTLRenderPassDescriptor *_pass;
    id<MTLRenderPipelineState> _silent,_visible;
    id<MTLDepthStencilState> _depth,_count,_resolve;
    id<MTLBuffer> _wall,_cutters;
    NSUInteger _wallCount,_cutterCount;
}

- (instancetype)initWithDevice:(id<MTLDevice>)device front:(LCMesh *)front tools:(NSData *)tools {
    if (!(self = [super init])) return nil;
    _texture = ReviewTarget(device,MTLPixelFormatR8Unorm,MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead,MTLStorageModePrivate);
    id<MTLTexture> ds = ReviewTarget(device,MTLPixelFormatDepth32Float_Stencil8,MTLTextureUsageRenderTarget,MTLStorageModePrivate);
    _pass = [MTLRenderPassDescriptor renderPassDescriptor];
    _pass.colorAttachments[0].texture = _texture;
    _pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    _pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    _pass.depthAttachment.texture = ds;
    _pass.depthAttachment.loadAction = MTLLoadActionClear;
    _pass.depthAttachment.storeAction = MTLStoreActionDontCare;
    _pass.stencilAttachment.texture = ds;
    _pass.stencilAttachment.loadAction = MTLLoadActionClear;
    _pass.stencilAttachment.storeAction = MTLStoreActionDontCare;
    NSString *source =
        @"#include <metal_stdlib>\n"
         "using namespace metal;\n"
         "vertex float4 project(uint i [[vertex_id]],device const float3 *v [[buffer(0)]],\n"
         "                      constant float4x4 &view [[buffer(1)]],constant float2 &scale [[buffer(2)]]) {\n"
         "    float3 p = (view*float4(v[i],1)).xyz;\n"
         "    return float4(p.xy*scale,-p.z-0.1,-p.z);\n"
         "}\n"
         "fragment float mark() { return 1.0; }\n";
    NSError *error;
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:&error];
    ReviewRequire(library!=nil,error.localizedDescription);
    MTLRenderPipelineDescriptor *pipeline = [MTLRenderPipelineDescriptor new];
    pipeline.vertexFunction = [library newFunctionWithName:@"project"];
    pipeline.depthAttachmentPixelFormat = pipeline.stencilAttachmentPixelFormat = ds.pixelFormat;
    pipeline.colorAttachments[0].pixelFormat = _texture.pixelFormat;
    pipeline.colorAttachments[0].writeMask = MTLColorWriteMaskNone;
    _silent = [device newRenderPipelineStateWithDescriptor:pipeline error:&error];
    ReviewRequire(_silent!=nil,error.localizedDescription);
    pipeline.colorAttachments[0].writeMask = MTLColorWriteMaskRed;
    pipeline.fragmentFunction = [library newFunctionWithName:@"mark"];
    _visible = [device newRenderPipelineStateWithDescriptor:pipeline error:&error];
    ReviewRequire(_visible!=nil,error.localizedDescription);
    MTLDepthStencilDescriptor *state = [MTLDepthStencilDescriptor new];
    state.depthCompareFunction = MTLCompareFunctionLess;
    state.depthWriteEnabled = YES;
    _depth = [device newDepthStencilStateWithDescriptor:state];
    state.depthWriteEnabled = NO;
    MTLStencilDescriptor *parity = [MTLStencilDescriptor new];
    parity.writeMask = 1;
    parity.depthFailureOperation = MTLStencilOperationInvert;
    state.frontFaceStencil = state.backFaceStencil = parity;
    _count = [device newDepthStencilStateWithDescriptor:state];
    state.depthCompareFunction = MTLCompareFunctionAlways;
    MTLStencilDescriptor *test = [MTLStencilDescriptor new];
    test.readMask = 1;
    test.stencilCompareFunction = MTLCompareFunctionEqual;
    state.frontFaceStencil = state.backFaceStencil = test;
    _resolve = [device newDepthStencilStateWithDescriptor:state];
    NSMutableData *points = [NSMutableData data];
    const uint8_t *vertices = front.vertices.bytes;
    for (LCMeshGroup *group in front.groups) {
        const uint32_t *indices = group.indices.bytes;
        for (NSUInteger i=0;i<group.indices.length/sizeof(*indices);++i) {
            simd_float3 p = {0};
            memcpy(&p,vertices+indices[i]*LCMeshStride,3*sizeof(float));
            [points appendBytes:&p length:sizeof(p)];
        }
    }
    _wallCount = points.length/sizeof(simd_float3);
    _cutterCount = tools.length/sizeof(simd_float3);
    _wall = [device newBufferWithBytes:points.bytes length:points.length options:0];
    _cutters = [device newBufferWithBytes:tools.bytes length:tools.length options:0];
    ReviewRequire(_wall && _cutters && _depth && _count && _resolve,@"Cannot allocate stencil resources");
    return self;
}

- (NSUInteger)triangles { return (2*_wallCount+_cutterCount)/3; }

- (void)encode:(id<MTLCommandBuffer>)command view:(simd_float4x4)view {
    id<MTLRenderCommandEncoder> encoder = [command renderCommandEncoderWithDescriptor:_pass];
    simd_float2 scale = (simd_float2){(float)Height/Width,1}/tanf(FOV*M_PI/360);
    [encoder setVertexBytes:&view length:sizeof(view) atIndex:1];
    [encoder setVertexBytes:&scale length:sizeof(scale) atIndex:2];
    [encoder setCullMode:MTLCullModeNone];
    [encoder setRenderPipelineState:_silent];
    [encoder setDepthStencilState:_depth];
    [encoder setVertexBuffer:_wall offset:0 atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:_wallCount];
    // Crossings behind the sampled wall toggle one stencil bit.
    [encoder setDepthStencilState:_count];
    [encoder setVertexBuffer:_cutters offset:0 atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:_cutterCount];
    [encoder setRenderPipelineState:_visible];
    [encoder setDepthStencilState:_resolve];
    [encoder setStencilReferenceValue:1];
    [encoder setVertexBuffer:_wall offset:0 atIndex:0];
    [encoder drawPrimitives:MTLPrimitiveTypeTriangle vertexStart:0 vertexCount:_wallCount];
    [encoder endEncoding];
}

- (SCNMaterial *)material:(SCNMaterial *)original {
    SCNMaterial *material = [original copy];
    [material setValue:[SCNMaterialProperty materialPropertyWithContents:_texture] forKey:@"apertures"];
    NSMutableDictionary *modifiers = [material.shaderModifiers mutableCopy];
    NSString *surface = [modifiers[SCNShaderModifierEntryPointSurface] stringByReplacingOccurrencesOfString:@"#pragma arguments"
                    withString:@"#pragma arguments\ntexture2d<float> apertures;"];
    modifiers[SCNShaderModifierEntryPointSurface] = [surface stringByAppendingString:
        @"\nfloat4 clip = scn_frame.projectionTransform * float4(_surface.position,1.0);\n"
         "float2 screen = clip.xy/clip.w * float2(0.5,-0.5) + 0.5;\n"
         "if (apertures.read(uint2(screen * float2(apertures.get_width(),apertures.get_height()))).r>0.5) discard_fragment();\n"];
    material.shaderModifiers = modifiers;
    return material;
}
@end

static void StencilQuad(NSMutableData *tools,LCElevation e,simd_float3 a,simd_float3 b,simd_float3 c,simd_float3 d) {
    simd_float3 origin = LCOrigin(e);
    const simd_float3 points[] = {origin+LCWorld(e,a),origin+LCWorld(e,b),origin+LCWorld(e,c),
                                  origin+LCWorld(e,a),origin+LCWorld(e,c),origin+LCWorld(e,d)};
    [tools appendBytes:points length:sizeof(points)];
}

static void StencilOpening(NSMutableData *tools,LCElevation e,LCWindowBay bay) {
    simd_float3 lip = {0,0,.02f};
    LCFacadeCut volume = {bay.rect,bay.depth+lip.z+.001f,NO};
    LCFacadeCutReveals(volume,^(LCFacadeReveal surface) {
        simd_float3 a = surface.origin-lip,b = a+surface.across;
        StencilQuad(tools,e,a,b,b+surface.up,a+surface.up);
    });
    LCFacadeRect r = bay.rect;
    float depth[] = {-lip.z,volume.depth-lip.z};
    for (int i=0;i<2;++i) {
        float z = depth[i];
        StencilQuad(tools,e,LC3(r.l,r.b,z),LC3(r.r,r.b,z),LC3(r.r,r.t,z),LC3(r.l,r.t,z));
    }
}

static NSUInteger ChangedPixels(NSData *a,NSData *b) {
    const uint8_t *x = a.bytes, *y = b.bytes;
    NSUInteger changed = 0;
    for (NSUInteger i=0;i<a.length;i+=4) {
        if (abs(x[i]-y[i])>8 || abs(x[i+1]-y[i+1])>8 || abs(x[i+2]-y[i+2])>8) ++changed;
    }
    return changed;
}

static void RunStencil(NSURL *root,NSURL *output) {
    NSData *layoutData = [NSData dataWithContentsOfURL:[root URLByAppendingPathComponent:@"layout.json"]];
    NSDictionary *layout = layoutData ? [NSJSONSerialization JSONObjectWithData:layoutData options:0 error:NULL] : nil;
    NSString *cityName = layout[@"city"];
    ReviewRequire(cityName.length>0,@"Cannot read city name from survey layout");
    HWorld *world = ReviewWorld(root);
    LCCityMap *city = (LCCityMap *)world.city;
    NSArray *palette = ReviewPalette(city);
    ReviewRequire(HCityChart(city)!=NULL,@"Cannot load survey images");
    simd_float2 start = world.player.position;
    LCRegionalBuilding *plan;
    LCBuildingWall *wall;
    float nearest = INFINITY;
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) {
        NSError *error;
        NSArray<LCRegionalBuilding *> *plans = [city.architecture plansForKey:key error:&error];
        ReviewRequire(plans!=nil,error.localizedDescription);
        for (LCRegionalBuilding *candidate in plans) {
            for (LCBuildingWall *front in candidate.walls) {
                if (!front.mainFront || !front.runs.count) continue;
                float distance = simd_distance(front.start,start);
                if (distance<nearest) {
                    nearest = distance;
                    plan = candidate;
                    wall = front;
                }
            }
        }
    }
    ReviewRequire(wall!=nil,@"Found no surveyed front");
    SCNScene *scene = [SCNScene scene];
    SCNNode *camera = [SCNNode node], *sun = [SCNNode node], *fill = [SCNNode node];
    LCElevation frame = {.wall=wall};
    simd_float3 origin = LCOrigin(frame);
    camera.camera = [SCNCamera camera];
    camera.camera.projectionDirection = SCNCameraProjectionDirectionVertical;
    camera.camera.fieldOfView = FOV;
    camera.camera.zNear = .1;
    camera.camera.zFar = 300;
    camera.simdPosition = origin+LCWorld(frame,LC3(wall.width/2+5,3.8f,-13.8f));
    [camera simdLookAt:origin+LCWorld(frame,LC3(wall.width/2,5.6f,0))];
    sun.light = [SCNLight light];
    sun.light.type = SCNLightTypeDirectional;
    sun.light.intensity = 1120;
    sun.simdPosition = origin+LCWorld(frame,LC3(20,24,-14));
    [sun simdLookAt:origin+LCWorld(frame,LC3(4,3,0))];
    fill.light = [SCNLight light];
    fill.light.type = SCNLightTypeAmbient;
    fill.light.intensity = 530;
    for (SCNNode *node in @[camera,sun,fill]) [scene.rootNode addChildNode:node];

    LCMeshBatch *permanent = [LCMeshBatch new];
    LCRoof(permanent,plan);
    for (LCBuildingWall *side in plan.walls) {
        if (simd_equal(side.start,wall.start)) continue;
        LCWallContacts *contacts = [LCWallContacts new];
        LCFinishWall(ReviewElevation(plan,side,LCBuildingDetailClose,permanent,permanent,contacts));
    }
    LCElevation base = ReviewElevation(plan,wall,LCBuildingDetailClose,permanent,permanent,nil);
    NSInteger first = [wall firstFloor:plan];
    float bottom = [plan floorBase:first];
    if (wall.front) {
        LCGroundFront(base);
        if (wall.front.hasCore) LCRoofAccess(base,wall.front.core);
    }
    else LCFacadePanel(base,0,wall.width,wall.base,bottom,0);
    for (LCBuildingRun *run in wall.runs) {
        if (!run.count) LCFacadePanel(base,run.left,run.right,bottom,plan.top,0);
    }
    if (permanent.mesh) [scene.rootNode addChildNode:LCSceneMeshNode(permanent.mesh,palette)];
    for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) {
        simd_float2 p = city.architecture.low+(simd_float2){key%city.grid.columns,key/city.grid.columns}*100+50;
        if (simd_distance(p,start)>=110) continue;
        NSError *error;
        LCMesh *ground = [city terrainMesh:key detail:NO error:&error];
        ReviewRequire(!error,error.localizedDescription);
        if (ground) [scene.rootNode addChildNode:LCSceneMeshNode(ground,palette)];
    }
    for (NSUInteger i=0;i<city.garages.count;++i) {
        LCGarage *bay = city.garages[i];
        if (simd_distance(bay.center,start)>=15) continue;
        HGarageGate *gate = [HGarageGate new];
        gate.center = bay.center;
        gate.inward = bay.inward;
        gate.floor = plan.street;
        gate.lintel = bay.lintel;
        gate.width = bay.width;
        gate.depth = bay.depth;
        if ([bay.exit isEqual:@NO]) [gate updateCars:@[] pedestrian:HBox(bay.center) dt:2];
        LCCityGarage *garage = [[LCCityGarage alloc] initWithBay:bay gate:gate parkingLetter:LCParkingLetter(palette[LCMeshLetters])];
        [garage updateEye:camera.simdPosition];
        [scene.rootNode addChildNode:garage.root];
    }

    LCMeshBatch *solid = [LCMeshBatch new], *mesh = [LCMeshBatch new], *glass = [LCMeshBatch new];
    LCMeshBatch *flat = [LCMeshBatch new], *printGlass = [LCMeshBatch new];
    LCElevation near = ReviewElevation(plan,wall,LCBuildingDetailClose,mesh,glass,nil);
    LCElevation distant = ReviewElevation(plan,wall,LCBuildingDetailFlat,flat,printGlass,nil);
    LCElevation plain = ReviewElevation(plan,wall,LCBuildingDetailClose,solid,glass,nil);
    NSMutableData *tools = [NSMutableData data];
    for (LCBuildingRun *run in wall.runs) {
        if (!run.count) continue;
        for (NSInteger floor=first;floor<plan.floors;++floor) {
            NSRange range = [wall exposure:plan floor:floor];
            if (!range.length || range.location!=floor) continue;
            NSArray *tiles = LCPhotoElevationTiles(plan,run,range);
            for (LCPhotoTile *tile in tiles) {
                LCPlateSurface(plain,LCPhotoElevationPlate(tile,LCBuildingDetailSkyline),tile.area,glass);
                LCPlate *part = LCPhotoElevationPlate(tile,LCBuildingDetailClose);
                LCPlateSurface(near,part,tile.area,glass);
                LCPlateSurface(distant,part,tile.area,printGlass);
                const LCPlateOpening *openings = part.openings.bytes;
                for (NSUInteger i=0;i<part.openings.length/sizeof(*openings);++i) StencilOpening(tools,near,openings[i].bay);
            }
        }
    }
    LCMesh *uncut = solid.mesh, *clipped = mesh.mesh, *far = flat.mesh, *details = glass.mesh, *prints = printGlass.mesh;
    ReviewRequire(uncut && clipped && far && details && prints && tools.length,@"No comparable stencil facades");
    id<MTLDevice> device = MTLCreateSystemDefaultDevice();
    id<MTLCommandQueue> queue = [device newCommandQueue];
    ReviewRequire(queue!=nil,@"Cannot open Metal command queue");
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene = scene;
    renderer.playing = YES;
    renderer.pointOfView = camera;
    id<MTLTexture> colour = ReviewTarget(device,MTLPixelFormatBGRA8Unorm_sRGB,
                                        MTLTextureUsageRenderTarget|MTLTextureUsageShaderRead,MTLStorageModeShared);
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = colour;
    pass.colorAttachments[0].clearColor = MTLClearColorMake(.4,.61,.81,1);
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    ReviewMask *stencil = [[ReviewMask alloc] initWithDevice:device front:uncut tools:tools];
    NSMutableArray *masked = [palette mutableCopy];
    for (LCMeshGroup *group in uncut.groups) {
        if (LCMeshIsElevation(group.slot)) masked[group.slot] = [stencil material:palette[group.slot]];
    }
    printf("%s %ld [%g,%g] %lu boxes\n",cityName.UTF8String,plan.seed,wall.start.x,wall.start.y,
           tools.length/(36*sizeof(simd_float3)));
    NSMutableDictionary<NSString *,NSData *> *frames = [NSMutableDictionary dictionary];
    NSMutableDictionary<NSString *,NSMutableArray<NSNumber *> *> *timings = [NSMutableDictionary dictionary];
    NSArray *order = @[@"mesh",@"stencil",@"flat",@"stencil",@"flat",@"mesh",@"flat",@"mesh",@"stencil",@"solid"];
    for (NSString *mode in order) {
        BOOL isMesh = [mode isEqualToString:@"mesh"], isFlat = [mode isEqualToString:@"flat"];
        BOOL isStencil = [mode isEqualToString:@"stencil"], isSolid = [mode isEqualToString:@"solid"];
        LCMesh *surface = isMesh ? clipped : isFlat ? far : uncut;
        SCNNode *wallNode = LCSceneMeshNode(surface,isStencil ? masked : palette);
        SCNNode *windowNode = LCSceneMeshNode(isFlat ? prints : details,palette);
        [scene.rootNode addChildNode:wallNode];
        [scene.rootNode addChildNode:windowNode];
        [SCNTransaction flush];
        if (!timings[mode]) timings[mode] = [NSMutableArray array];
        for (int i=0;i<(isSolid ? 2 : 25);++i) {
            id<MTLCommandBuffer> command = [queue commandBuffer];
            if (isStencil) [stencil encode:command view:simd_inverse(camera.simdWorldTransform)];
            [renderer renderAtTime:NSProcessInfo.processInfo.systemUptime viewport:CGRectMake(0,0,Width,Height)
                     commandBuffer:command passDescriptor:pass];
            [command commit];
            [command waitUntilCompleted];
            ReviewRequire(command.error==nil,command.error.localizedDescription);
            if (i>=5) [timings[mode] addObject:@((command.GPUEndTime-command.GPUStartTime)*1000)];
        }
        if (!frames[mode]) {
            printf("%s %ld facade triangles + %lu mask triangles\n",mode.UTF8String,
                   ReviewTriangles(wallNode.geometry)+ReviewTriangles(windowNode.geometry),isStencil ? stencil.triangles : 0);
            NSMutableData *pixels = [NSMutableData dataWithLength:Width*Height*4];
            [colour getBytes:pixels.mutableBytes bytesPerRow:Width*4 fromRegion:MTLRegionMake2D(0,0,Width,Height) mipmapLevel:0];
            frames[mode] = pixels;
            CGColorSpaceRef rgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
            CGDataProviderRef data = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
            CGImageRef image = CGImageCreate(Width,Height,8,32,Width*4,rgb,kCGBitmapByteOrder32Little|kCGImageAlphaNoneSkipFirst,
                                             data,NULL,NO,kCGRenderingIntentDefault);
            NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:image];
            CGImageRelease(image);
            CGDataProviderRelease(data);
            CGColorSpaceRelease(rgb);
            NSString *file = [NSString stringWithFormat:@"%@-%@.png",cityName,mode];
            ReviewSavePNG(bitmap,[output URLByAppendingPathComponent:file]);
        }
        [wallNode removeFromParentNode];
        [windowNode removeFromParentNode];
    }
    for (NSString *mode in @[@"mesh",@"stencil",@"flat"]) {
        NSArray<NSNumber *> *samples = [timings[mode] sortedArrayUsingSelector:@selector(compare:)];
        printf("%s GPU ms p50 %g p95 %g\n",mode.UTF8String,samples[samples.count/2].doubleValue,samples[95*samples.count/100].doubleValue);
    }
    NSUInteger delta = ChangedPixels(frames[@"mesh"],frames[@"stencil"]);
    NSUInteger blocked = ChangedPixels(frames[@"mesh"],frames[@"solid"]);
    printf("Changed pixels, stencil %lu uncut %lu\n",delta,blocked);
    ReviewRequire(blocked>1000 && delta<blocked/20,@"Stencil image mismatch");
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        @try {
            ReviewRequire(argc==3,@"Expected a map directory and an output directory");
            RunStencil([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES],[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES]);
        } @catch (NSException *exception) {
            fprintf(stderr,"%s\n",exception.reason.UTF8String);
            return 1;
        }
    }
    return 0;
}
