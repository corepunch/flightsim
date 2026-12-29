#import "../render/BSPWorld.h"
#import "../render/BSPFormat.h"
#import <ImageIO/ImageIO.h>
#import <assert.h>

typedef struct { char magic[4]; int32_t version; Lump lumps[17]; } Q3Header;
typedef struct { char name[64]; int32_t flags,contents; } Q3Shader;
typedef struct { float bounds[6]; int32_t first,count,brush,brushCount; } Q3Model;
typedef struct { float position[3],uv[2],light[2],normal[3]; uint8_t color[4]; } Q3Vertex;
typedef struct {
    int32_t shader,effect,type,firstVertex,vertexCount,firstIndex,indexCount,lightmap;
    int32_t lightStart[2],lightSize[2]; float origin[3],vectors[2][3],normal[3]; int32_t patch[2];
} Q3Face;
enum { Side=64 };

static void AppendLump(NSMutableData *file,Lump *lump,const void *bytes,NSUInteger length) {
    file.length=(file.length+3)&~(NSUInteger)3;
    lump->offset=(int32_t)file.length;lump->length=(int32_t)length;
    if(length)[file appendBytes:bytes length:length];
}
static NSData *SurfaceFixture(void) {
    Q3Header header={.magic={'I','B','S','P'},.version=46};
    NSMutableData *file=[NSMutableData dataWithLength:sizeof header];
    Q3Shader shader={0};strlcpy(shader.name,"textures/white",sizeof shader.name);
    Q3Model model={.first=0,.count=1};
    Q3Vertex vertices[4]={
        {.position={-2,0,-2},.uv={0,0},.light={.5f,.5f},.normal={0,-1,0},.color={255,255,255,255}},
        {.position={ 2,0,-2},.uv={1,0},.light={.5f,.5f},.normal={0,-1,0},.color={255,255,255,255}},
        {.position={ 2,0, 2},.uv={1,1},.light={.5f,.5f},.normal={0,-1,0},.color={255,255,255,255}},
        {.position={-2,0, 2},.uv={0,1},.light={.5f,.5f},.normal={0,-1,0},.color={255,255,255,255}},
    };
    int32_t indices[]={0,1,2,0,2,3};
    Q3Face face={.shader=0,.effect=-1,.type=1,.firstVertex=0,.vertexCount=4,.firstIndex=0,.indexCount=6,.lightmap=0};
    uint8_t lightmap[128*128*3];memset(lightmap,255,sizeof lightmap);
    AppendLump(file,&header.lumps[1],&shader,sizeof shader);
    AppendLump(file,&header.lumps[7],&model,sizeof model);
    AppendLump(file,&header.lumps[10],vertices,sizeof vertices);
    AppendLump(file,&header.lumps[11],indices,sizeof indices);
    AppendLump(file,&header.lumps[13],&face,sizeof face);
    AppendLump(file,&header.lumps[14],lightmap,sizeof lightmap);
    for(int i=0;i<17;i++)if(!header.lumps[i].offset)header.lumps[i].offset=(int32_t)file.length;
    [file replaceBytesInRange:NSMakeRange(0,sizeof header) withBytes:&header];
    return file;
}
static NSURL *WhiteTexture(void) {
    uint8_t rgba[16];memset(rgba,255,sizeof rgba);
    CGDataProviderRef data=CGDataProviderCreateWithData(NULL,rgba,sizeof rgba,NULL);
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGImageRef image=CGImageCreate(2,2,8,32,8,space,kCGImageAlphaLast|kCGBitmapByteOrder32Big,data,NULL,false,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);CGDataProviderRelease(data);assert(image);
    NSString *path=[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"bsp-metal-%@.png",NSUUID.UUID.UUIDString]];
    NSURL *url=[NSURL fileURLWithPath:path];CGImageDestinationRef dest=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("public.png"),1,NULL);
    assert(dest);CGImageDestinationAddImage(dest,image,NULL);assert(CGImageDestinationFinalize(dest));
    CFRelease(dest);CGImageRelease(image);return url;
}
static SCNNode *PaintedPlane(NSColor *color,float z) {
    SCNMaterial *material=[SCNMaterial material];material.lightingModelName=SCNLightingModelConstant;
    material.diffuse.contents=color;material.emission.contents=color;material.doubleSided=YES;
    SCNNode *node=[SCNNode nodeWithGeometry:[SCNPlane planeWithWidth:1.2 height:1.2]];
    node.geometry.firstMaterial=material;node.position=SCNVector3Make(0,0,z);return node;
}
static NSData *Render(SCNRenderer *renderer,id<MTLCommandQueue> queue) {
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm width:Side height:Side mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;
    id<MTLTexture> color=[queue.device newTextureWithDescriptor:d];
    d.pixelFormat=MTLPixelFormatDepth32Float;d.storageMode=MTLStorageModePrivate;
    id<MTLTexture> depth=[queue.device newTextureWithDescriptor:d];assert(color&&depth);
    MTLRenderPassDescriptor *pass=[MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture=color;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;pass.colorAttachments[0].clearColor=MTLClearColorMake(0,0,0,1);
    pass.depthAttachment.texture=depth;pass.depthAttachment.loadAction=MTLLoadActionClear;pass.depthAttachment.storeAction=MTLStoreActionStore;pass.depthAttachment.clearDepth=1;
    id<MTLCommandBuffer> commands=[queue commandBuffer];
    [renderer renderAtTime:0 viewport:CGRectMake(0,0,Side,Side) commandBuffer:commands passDescriptor:pass];
    [commands commit];[commands waitUntilCompleted];assert(commands.status==MTLCommandBufferStatusCompleted);
    NSMutableData *pixels=[NSMutableData dataWithLength:Side*Side*4];
    [color getBytes:pixels.mutableBytes bytesPerRow:Side*4 fromRegion:MTLRegionMake2D(0,0,Side,Side) mipmapLevel:0];return pixels;
}
static const uint8_t *Center(NSData *pixels) { return (const uint8_t *)pixels.bytes+(Side/2*Side+Side/2)*4; }
static int Difference(const uint8_t *a,const uint8_t *b) {
    int result=0;for(int i=0;i<3;i++)result=MAX(result,abs((int)a[i]-(int)b[i]));return result;
}

int main(void) { @autoreleasepool {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();assert(device);
    NSURL *libraryURL=[NSBundle.mainBundle URLForResource:@"BSP" withExtension:@"metallib" subdirectory:@"shaders"];
    assert(libraryURL && [NSFileManager.defaultManager fileExistsAtPath:libraryURL.path]);
    NSURL *texture=WhiteTexture();
    NSError *error=nil;
    BSPMetalWorld *bsp=[[BSPMetalWorld alloc] initWithFile:SurfaceFixture() scale:1 patchGrid:nil device:device
        surfaces:^WorldSurfaceRecipe *(NSString *name) {
            assert([name isEqual:@"textures/white"]);
            WorldSurfaceRecipe *recipe=[WorldSurfaceRecipe new];recipe.diffuse=texture;recipe.repeatU=recipe.repeatV=YES;return recipe;
        } error:&error];
    [NSFileManager.defaultManager removeItemAtURL:texture error:NULL];
    assert(bsp && !error);
    SCNScene *scene=[SCNScene scene];
    SCNNode *camera=[SCNNode node];camera.camera=[SCNCamera camera];camera.camera.fieldOfView=55;
    camera.position=SCNVector3Make(0,0,5);[scene.rootNode addChildNode:camera];
    WorldScene *world=[[WorldScene alloc] initWithParent:scene.rootNode device:device];world.renderer=bsp;
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=camera;
    id<MTLCommandQueue> queue=[device newCommandQueue];assert(queue);
    // A technique can suppress scene-level callbacks. Check the same surfaces
    // through both the ordinary actor pass and a technique-owned depth target.
    for (int technique=0;technique<2;technique++) @autoreleasepool {
        if (technique) camera.camera.technique=[SCNTechnique techniqueWithDictionary:@{
            @"sequence":@[@"scene"],
            @"targets":@{@"depthStencil":@{@"type":@"depth",@"format":@"depth32Float_stencil8"}},
            @"passes":@{@"scene":@{@"draw":@"DRAW_SCENE",
                @"outputs":@{@"color":@"COLOR",@"depth":@"depthStencil"}}},
        }];
        assert(!technique || camera.camera.technique);
        [SCNTransaction flush];renderer.sceneTime+=1;
        NSUInteger before=[bsp.metalGeometryStats[@"encodedFrames"] unsignedIntegerValue];
        NSData *alone=Render(renderer,queue);const uint8_t *base=Center(alone);
        assert(base[0]>150 && base[1]>150 && base[2]>150);
        SCNNode *behind=PaintedPlane(NSColor.redColor,-1);[scene.rootNode addChildNode:behind];
        [SCNTransaction flush];renderer.sceneTime+=1;
        NSData *behindFrame=Render(renderer,queue);assert(Difference(base,Center(behindFrame))<=3);
        world.renderer=nil;[SCNTransaction flush];renderer.sceneTime+=1;
        NSData *referenceBack=Render(renderer,queue);
        assert(Center(referenceBack)[2]>180 && Center(referenceBack)[1]<80);
        world.renderer=bsp;
        [behind removeFromParentNode];
        SCNNode *inFront=PaintedPlane(NSColor.greenColor,1);[scene.rootNode addChildNode:inFront];
        [SCNTransaction flush];renderer.sceneTime+=1;
        NSData *frontFrame=Render(renderer,queue);const uint8_t *front=Center(frontFrame);
        world.renderer=nil;[SCNTransaction flush];renderer.sceneTime+=1;
        NSData *referenceFront=Render(renderer,queue);const uint8_t *reference=Center(referenceFront);
        [inFront removeFromParentNode];
        world.renderer=bsp;
        assert(front[1]>180 && front[2]<80 && Difference(base,front)>100);
        assert(Difference(front,reference)<=3);
        NSDictionary *stats=[bsp metalGeometryStats];
        assert([stats[@"triangles"] unsignedIntegerValue]==2 && [stats[@"lastDraws"] unsignedIntegerValue]==1);
        assert([stats[@"encodedFrames"] unsignedIntegerValue]==before+3);
    }
    puts("PASS BSP Metal depth against SceneKit occluders with and without a camera technique.");
    return 0;
} }
