#import "PropReview.h"

// Measure linear radiance on the *same* receiver, on either side of an AO
// boundary and in/out of a real directional shadow. No generated pictures.
typedef NS_ENUM(int, Payload) { Gray, Walk, Pane, Paint, WhitePaint, RoofTile, RoofZinc, Road, Gate };
static SCNGeometry *Receiver(SCNMaterial *material,Payload kind,float constant) {
    LCMeshBatch *batch=[LCMeshBatch new];
    for (int i=0;i<2;++i) {
        float x=i-1, ao=constant>0 ? constant : (i ? .25f : 1);
        simd_float4 color = (simd_float4){ao,ao,ao,1};
        if(kind==Walk) color=(simd_float4){ao,3,2,1.3f};
        if(kind==Pane) color=(simd_float4){ao,3,4,1};
        if(kind==Paint) color=(simd_float4){.64f,.22f,.13f,ao};
        if(kind==WhitePaint) color=(simd_float4){1,1,1,ao};
        if(kind==Road) color=(simd_float4){ao,2,ao,.75f};
        if(kind==RoofTile) color=(simd_float4){.37f,.11f,.058f,0};
        if(kind==RoofZinc) color=(simd_float4){.21f,.26f,.32f,0};
        const simd_float2 corners[]={{x,-1},{x+1,-1},{x+1,1},{x,1}};
        for (int j=0;j<4;++j)
            [batch vertex:(simd_float3){corners[j].x,corners[j].y,0} normal:(simd_float3){0,0,1}
                         uv:(simd_float2){.42f,.37f} color:color];
        [batch quad:0];
    }
    return LCSceneMeshNode(batch.mesh,@[material]).geometry;
}

typedef struct { float open, contact, shadowOpen, shadowContact; } Readback;

static Readback Render(SCNRenderer *renderer,SCNLight *sun,SCNLight *ambient,BOOL direct,BOOL sky) {
    // Keep an actual directional light in the graph even for sky-only. With
    // no direct-light node at all SceneKit substitutes unlit preview shading.
    sun.intensity=direct ? 540 : .001;
    ambient.intensity=sky ? 340 : 0;
    [SCNTransaction flush];
    id<MTLDevice> device=renderer.device;
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA16Float
                                    width:160 height:160 mipmapped:NO];
    desc.usage=MTLTextureUsageRenderTarget; desc.storageMode=MTLStorageModeShared;
    id<MTLTexture> tex=[device newTextureWithDescriptor:desc];
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=tex; pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    id<MTLCommandQueue> queue=[device newCommandQueue];
    id<MTLCommandBuffer> command=[queue commandBuffer];
    [renderer renderAtTime:0 viewport:CGRectMake(0,0,160,160) commandBuffer:command passDescriptor:pass];
    [command commit]; [command waitUntilCompleted];
    ReviewRequire(command.status==MTLCommandBufferStatusCompleted,command.error.localizedDescription ?: @"Metal render failed");
    float (^sample)(NSUInteger,NSUInteger)=^float(NSUInteger x,NSUInteger y) {
        __fp16 pixel[4]={0};
        [tex getBytes:pixel bytesPerRow:sizeof(pixel) fromRegion:MTLRegionMake2D(x,y,1,1) mipmapLevel:0];
        return (float)pixel[0];
    };
    return (Readback){sample(40,120),sample(120,120),sample(40,48),sample(120,48)};
}

static SCNNode *Light(SCNScene *scene,SCNLightType type) {
    SCNNode *n=[SCNNode node]; n.light=[SCNLight light]; n.light.type=type;
    [scene.rootNode addChildNode:n];
    return n;
}
// Production materials have distinct vertex layouts. Re-render *the same*
// texel and world coordinate, changing only visibility; weather and paint
// must remain identical in sunlight, including after other shader extensions.
static void CheckFinish(NSString *name, SCNMaterial *material, Payload layout, SCNNode *receiver,
                        SCNRenderer *r,SCNLight *sun,SCNLight *sky) {
    if(layout==Gate) LCUseVertexVisibility(material,NO);
    float linear[2][2];
    for(int k=0;k<2;k++) {
        receiver.geometry=Receiver(material,layout,k ? .25f : 1);
        if(layout==Gate) {
            LCRollingShutter *shutter=[[LCRollingShutter alloc] initWithNode:receiver height:2];
            [shutter setOpen:.1f];
        }
        linear[k][0]=Render(r,sun,sky,YES,NO).open;
        linear[k][1]=Render(r,sun,sky,NO,YES).open;
    }
    printf("%s: sun %.4f/%.4f, sky %.4f/%.4f\n",name.UTF8String,linear[0][0],linear[1][0],linear[0][1],linear[1][1]); fflush(stdout);
    ReviewRequire(linear[0][0]>.0001f && fabsf(linear[0][0]-linear[1][0])<.001f,
                  [name stringByAppendingString:@": direct light changed"]);
    ReviewRequire(linear[0][1]>.0001f && fabsf(linear[1][1]/linear[0][1]-.25f)<.025f,
                  [name stringByAppendingString:@": ambient did not track vertex visibility"]);
}
int main(void) {
    @autoreleasepool {
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        ReviewRequire(device!=nil,@"Metal device required; no software-renderer substitute");
        SCNScene *scene=[SCNScene scene];
        scene.background.contents=NSColor.blackColor;
        SCNNode *camera=[SCNNode node]; camera.camera=[SCNCamera camera];
        camera.camera.usesOrthographicProjection=YES; camera.camera.orthographicScale=1;
        camera.camera.zNear=.01; camera.camera.zFar=15; camera.position=SCNVector3Make(0,0,4);
        [scene.rootNode addChildNode:camera];
        SCNNode *sun=Light(scene,SCNLightTypeDirectional), *ambient=Light(scene,SCNLightTypeAmbient);
        sun.eulerAngles=SCNVector3Make(-M_PI_4,0,0);
        sun.light.castsShadow=YES; sun.light.shadowColor=NSColor.blackColor;
        sun.light.shadowMapSize=CGSizeMake(512,512); sun.light.shadowRadius=0;
        sun.light.maximumShadowDistance=12; sun.light.automaticallyAdjustsShadowProjection=YES;
        SCNMaterial *material=LCCityMaterial(0x9a9a9a,NO);
        LCUseVertexVisibility(material,NO);
        material.doubleSided=YES;
        SCNNode *receiver=[SCNNode nodeWithGeometry:Receiver(material,Gray,0)];
        [scene.rootNode addChildNode:receiver];
        SCNBox *box=[SCNBox boxWithWidth:2.4 height:.60 length:.08 chamferRadius:0];
        SCNNode *caster=[SCNNode nodeWithGeometry:box];
        caster.position=SCNVector3Make(0,1.42,1);
        [scene.rootNode addChildNode:caster];
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene=scene; renderer.pointOfView=camera; renderer.autoenablesDefaultLighting=NO;
        Readback d=Render(renderer,sun.light,ambient.light,YES,NO);
        Readback a=Render(renderer,sun.light,ambient.light,NO,YES);
        Readback m=Render(renderer,sun.light,ambient.light,YES,YES);
        printf("linear radiance, open/contact | in cast shadow open/contact:\nsun %.4f %.4f | %.4f %.4f\nsky %.4f %.4f | %.4f %.4f\nboth %.4f %.4f | %.4f %.4f\n",
            d.open,d.contact,d.shadowOpen,d.shadowContact,a.open,a.contact,a.shadowOpen,a.shadowContact,
            m.open,m.contact,m.shadowOpen,m.shadowContact);
        fflush(stdout);
        ReviewRequire(d.open>.03 && fabsf(d.open-d.contact)<.004,@"Vertex AO changed direct light or material albedo");
        ReviewRequire(d.shadowOpen<d.open*.12 && d.shadowContact<d.open*.12,@"Test receiver was not inside a cast shadow");
        ReviewRequire(a.open>.03 && fabsf(a.contact/a.open-.25f)<.035,@"Quarter-visibility sky was not one quarter as bright");
        ReviewRequire(fabsf(m.open-(a.open+d.open))<.012 && fabsf(m.contact-(a.contact+d.contact))<.012,
                      @"Mixed-light response is not additive");
        ReviewRequire(fabsf(m.shadowOpen-a.shadowOpen)<.012 && fabsf(m.shadowContact-a.shadowContact)<.012 &&
                      m.shadowContact<m.shadowOpen*.33f,@"Occluded sky did not survive inside the sun shadow");
        LCCityMap *city=(LCCityMap *)ReviewWorld(nil).city;
        NSMutableArray *ground=[ReviewPalette(city) mutableCopy];
        LCVehicleOcclusion *mobile=[LCVehicleOcclusion new];
        [mobile bind:ground slots:@[@(LCMeshSidewalk)]];
        [mobile update:NSData.data];
        NSArray *walls=LCBuildingLightPalette(ground,city);
        CheckFinish(@"road marking + lane fields",ground[LCMeshYellowPaint],Road,receiver,renderer,sun.light,ambient.light);
        CheckFinish(@"rolling garage curtain",LCCityMaterial(0x929491,NO),Gate,receiver,renderer,sun.light,ambient.light);
        CheckFinish(@"pavement + car receiver",ground[LCMeshSidewalk],Walk,receiver,renderer,sun.light,ambient.light);
        CheckFinish(@"photo wall + foliage",walls[LCMeshFittedFacadeStart],Gray,receiver,renderer,sun.light,ambient.light);
        CheckFinish(@"window aperture",walls[LCMeshStreetWindow],Pane,receiver,renderer,sun.light,ambient.light);
        CheckFinish(@"painted fascia",walls[LCMeshMarqueeStart],Paint,receiver,renderer,sun.light,ambient.light);
        SCNMaterial *hydrant=[[LCReviewProps(city) model:@"hydrant"].firstMaterial copy];
        hydrant.diffuse.contentsTransform=SCNMatrix4Mult(SCNMatrix4MakeScale(MeshPropUVTicks,MeshPropUVTicks,1),hydrant.diffuse.contentsTransform);
        CheckFinish(@"Scener prop",hydrant,Gray,receiver,renderer,sun.light,ambient.light);
        float paint[2][2];
        for(int k=0;k<2;k++) {
            receiver.geometry=Receiver(walls[LCMeshMarqueeStart],k?Paint:WhitePaint,1);
            paint[k][0]=Render(renderer,sun.light,ambient.light,YES,NO).open;
            paint[k][1]=Render(renderer,sun.light,ambient.light,NO,YES).open;
        }
        for(int l=0;l<2;l++)
            ReviewRequire(fabsf(paint[1][l]/paint[0][l]-.64f)<.012f,@"Fascia paint was dropped or applied twice");
        receiver.geometry=Receiver(walls[4],RoofTile,1);
        float tile=Render(renderer,sun.light,ambient.light,YES,NO).open;
        receiver.geometry=Receiver(walls[4],RoofZinc,1);
        float zinc=Render(renderer,sun.light,ambient.light,YES,NO).open;
        ReviewRequire(zinc>.002f && fabsf(tile/zinc-.37f/.21f)<.035f,@"Roof finish mistaken for AO");
        receiver.geometry=Receiver(ground[LCMeshSidewalk],Walk,1);
        float clearSun=Render(renderer,sun.light,ambient.light,YES,NO).open;
        float clearSky=Render(renderer,sun.light,ambient.light,NO,YES).open;
        LCShadePan pan={.pose=matrix_identity_float4x4,.center={0,0,0},.extent={2,2}};
        [mobile update:[NSData dataWithBytes:&pan length:sizeof(pan)]];
        float underSun=Render(renderer,sun.light,ambient.light,YES,NO).open;
        float underSky=Render(renderer,sun.light,ambient.light,NO,YES).open;
        ReviewRequire(fabsf(underSun-clearSun)<.001f && underSky<.15f*clearSky,
                      @"Moving vehicle contact did not isolate sky from direct sun");
        puts("PASS: additive sky, direct sun and cast shadows; production pavement, wall, window, paint, field packing and moving underbody.");
    }
}
