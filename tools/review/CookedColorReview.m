#import <AppKit/AppKit.h>
#import <SceneKit/SceneKit.h>
#import <MetalKit/MetalKit.h>
#import <ImageIO/ImageIO.h>
#import "../../sources/render/TextureImages.h"
#import "../../sources/render/ColorKTX.h"
#ifdef REVIEW_PLATES
#import "../../plugins/buildings/src/LCBuilding.h"
#endif

static void Check(BOOL ok,NSString *reason) {
    if(!ok){fprintf(stderr,"FAIL: %s\n",reason.UTF8String);exit(1);}
}
static NSURL *File(const char *p){return [NSURL fileURLWithPath:[NSString stringWithUTF8String:p]];}
static void CheckBlocks(id<MTLTexture> tex,NSURL *file,id<MTLCommandQueue> queue){
    NSData *ktx=[NSData dataWithContentsOfURL:file];RenderColorKTX meta;
    Check(RenderReadColorKTX(ktx.bytes,ktx.length,&meta),@"invalid KTX in witness");
    const uint8_t *p=ktx.bytes;size_t off=64+RCKU32(p+60);
    for(NSUInteger m=0;m<tex.mipmapLevelCount;m++){
        NSUInteger w=MAX(1,tex.width>>m),h=MAX(1,tex.height>>m);
        NSUInteger row=((w+3)/4)*16,rows=(h+3)/4,stride=(row+255)&~255UL;
        NSUInteger size=RCKU32(p+off);off+=4;Check(size==row*rows,@"mip layout");
        id<MTLBuffer> buf=[tex.device newBufferWithLength:stride*rows options:MTLResourceStorageModeShared];
        id<MTLCommandBuffer> cb=[queue commandBuffer];
        id<MTLBlitCommandEncoder> blit=[cb blitCommandEncoder];
        [blit copyFromTexture:tex sourceSlice:0 sourceLevel:m sourceOrigin:MTLOriginMake(0,0,0)
                   sourceSize:MTLSizeMake(w,h,1) toBuffer:buf destinationOffset:0
          destinationBytesPerRow:stride destinationBytesPerImage:stride*rows];
        [blit endEncoding];[cb commit];[cb waitUntilCompleted];
        Check(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"block read failed");
        for(NSUInteger y=0;y<rows;y++) Check(!memcmp((const uint8_t*)buf.contents+y*stride,p+off+y*row,row),@"GPU mip bytes changed");
        off+=size;
    }
}
int main(int argc,char **argv){@autoreleasepool {
    Check(argc==5||argc==6,@"source JPEG, cooked mount, output directory, control|direct");
    BOOL direct=!strcmp(argv[4],"direct");
    NSURL *src=File(argv[1]),*cooked=File(argv[2]),*out=File(argv[3]);
    id<MTLDevice> dev=MTLCreateSystemDefaultDevice();
    Check(dev!=nil,@"no native Metal GPU: do not claim a result");
    SCNRenderer *r=[SCNRenderer rendererWithDevice:dev options:nil];
    SCNScene *scene=SCNScene.scene;r.scene=scene;r.autoenablesDefaultLighting=NO;
    SCNNode *cam=SCNNode.node;cam.camera=SCNCamera.camera;cam.camera.usesOrthographicProjection=YES;
    cam.camera.orthographicScale=1;cam.camera.zNear=.01;cam.camera.zFar=10;cam.position=SCNVector3Make(0,0,3);
    [scene.rootNode addChildNode:cam];r.pointOfView=cam;
    SCNNode *ambient=SCNNode.node;ambient.light=SCNLight.light;ambient.light.type=SCNLightTypeAmbient;
    [scene.rootNode addChildNode:ambient];
    id<MTLCommandQueue> queue=[dev newCommandQueue];
    RenderCookedColorLibrary *lib=[[RenderCookedColorLibrary alloc] initWithDevice:r.device sourceRoot:src.URLByDeletingLastPathComponent cookedRoot:cooked];
    SCNMaterial *mat=nil;RenderColorRole role=RenderColorSurface;CGSize extent=CGSizeZero;
#ifdef REVIEW_PLATES
    LCPhotoRecord *record=nil;
    if(argc==6){
        NSDictionary *catalog=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[5])] options:0 error:NULL];
        for(NSDictionary *entry in catalog[@"facades"])if([entry[@"name"] isEqual:src.lastPathComponent.stringByDeletingPathExtension]){
            record=[[LCPhotoRecord alloc] initWithEntry:entry directory:src.URLByDeletingLastPathComponent.path];
            extent=CGSizeMake([entry[@"size"][0] doubleValue],[entry[@"size"][1] doubleValue]);break;
        }
        Check(record!=nil,@"missing calibrated plate row");role=RenderColorCalibratedPlate;
    }
#endif
    id image=nil; NSUInteger allocated=0;
    if(direct) {
        id<MTLTexture> tex=[lib textureForURL:src role:role extent:extent];Check(tex!=nil,@"expected native ASTC asset, no silent fallback");
        NSURL *f=[cooked URLByAppendingPathComponent:[src.lastPathComponent stringByAppendingPathExtension:role==RenderColorSurface?@"ktx":@"plate.ktx"]];
        if(role==RenderColorCalibratedPlate){
            Check(![lib textureForURL:src role:role extent:CGSizeMake(extent.width+1,extent.height)],@"wrong plate dimensions served after cache hit");
            Check(![lib textureForOpaqueSRGB:src],@"calibrated plate served to generic source");
        }
        Check([lib textureForURL:src role:role extent:extent]==tex,@"binding lost texture identity");
        NSURL *temp=[out URLByAppendingPathComponent:@"stale-test" isDirectory:YES];
        [[NSFileManager defaultManager] createDirectoryAtURL:temp withIntermediateDirectories:YES attributes:nil error:NULL];
        NSURL *bad=[temp URLByAppendingPathComponent:src.lastPathComponent];
        Check([NSData.data writeToURL:bad atomically:YES],@"fixture creation");
        RenderCookedColorLibrary *stale=[[RenderCookedColorLibrary alloc] initWithDevice:r.device sourceRoot:temp cookedRoot:cooked];
        Check([stale textureForURL:bad role:role extent:extent]==nil,@"stale sidecar served wrong source");
        Check([lib textureForURL:bad role:role extent:extent]==nil,@"cross-mount same-name collision");
        Check([@"different encoded bytes" writeToURL:bad atomically:YES encoding:NSUTF8StringEncoding error:NULL],@"fixture replacement");
        Check([stale textureForURL:bad role:role extent:extent]==nil,@"mismatched nonempty source admitted");

        CheckBlocks(tex,f,queue); allocated=tex.allocatedSize;Check(allocated>0,@"no allocated device size");image=tex;
        printf("Metal %s, tex %lux%lu, %lu native mips, %lu allocated bytes, format %lu\n",
           dev.name.UTF8String,(unsigned long)tex.width,(unsigned long)tex.height,(unsigned long)tex.mipmapLevelCount,
           (unsigned long)allocated,(unsigned long)tex.pixelFormat);
    } else {
#ifdef REVIEW_PLATES
        if(record){mat=[LCTexture materialForRecord:record];image=mat.diffuse.contents;}
        else
#endif
        image=CFBridgingRelease(RenderCopyOpaqueJPEG(src));Check(image!=nil,@"legacy control source missing");
    }
#ifdef REVIEW_PLATES
    if(record && direct){
        mat=[LCTexture materialForRecord:record registerColor:^BOOL(SCNMaterial *candidate){candidate.diffuse.contents=image;return YES;}];
    }
    if(!mat){
#endif
    mat=SCNMaterial.material;mat.lightingModelName=SCNLightingModelLambert;
    mat.locksAmbientWithDiffuse=YES;mat.diffuse.contents=image;mat.diffuse.wrapS=mat.diffuse.wrapT=SCNWrapModeRepeat;
    mat.diffuse.minificationFilter=mat.diffuse.magnificationFilter=mat.diffuse.mipFilter=SCNFilterModeLinear;
    mat.diffuse.maxAnisotropy=8;mat.multiply.contents=[NSColor colorWithRed:.94 green:.92 blue:.87 alpha:1];
#ifdef REVIEW_PLATES
    }
#endif
    SCNPlane *plane=[SCNPlane planeWithWidth:2 height:2];plane.firstMaterial=mat;
    [scene.rootNode addChildNode:[SCNNode nodeWithGeometry:plane]];
    const NSUInteger N=256,sz=N*N*4;
    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:N height:N mipmapped:NO];
    d.usage=MTLTextureUsageRenderTarget;d.storageMode=MTLStorageModeShared;id<MTLTexture> target=[dev newTextureWithDescriptor:d];
    for(int i=0;i<4;i++) {@autoreleasepool {
        float zoom=(i&1)?6.f:1.f;
        mat.diffuse.contentsTransform=SCNMatrix4MakeScale(zoom,zoom,1);
        ambient.light.intensity=i<2?1000:350;[SCNTransaction flush];
        MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
        pass.colorAttachments[0].texture=target;pass.colorAttachments[0].loadAction=MTLLoadActionClear;
        pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        id<MTLCommandBuffer> cb=[queue commandBuffer];
        [r renderAtTime:0 viewport:CGRectMake(0,0,N,N) commandBuffer:cb passDescriptor:pass];
        [cb commit];[cb waitUntilCompleted];Check(cb.status==MTLCommandBufferStatusCompleted,cb.error.localizedDescription?:@"native draw failed");
        NSMutableData *px=[NSMutableData dataWithLength:sz];
        [target getBytes:px.mutableBytes bytesPerRow:N*4 fromRegion:MTLRegionMake2D(0,0,N,N) mipmapLevel:0];
        NSURL *path=[out URLByAppendingPathComponent:[NSString stringWithFormat:@"%@-%s-%d.rgba",src.lastPathComponent,argv[4],i]];
        Check([px writeToURL:path atomically:YES],@"write witness");
    }}
    printf("Device currentAllocatedSize after draw: %llu (separate process, NOT whole game)\n",(unsigned long long)dev.currentAllocatedSize);
    return 0;
}}

