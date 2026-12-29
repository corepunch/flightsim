#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import <ImageIO/ImageIO.h>
#import <SceneKit/SceneKit.h>
// The cloth shader samples only alpha. Keep the original URL as a
// fallback if the image or a filterable Metal texture is unavailable.
static id HClothMaskTexture(NSURL *url) {
    id<MTLDevice> device=MTLCreateSystemDefaultDevice();
    if (!device) return url;
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    if (!source) return url;
    CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,NULL);
    CFRelease(source);
    if (!image) return url;
    size_t width=CGImageGetWidth(image),height=CGImageGetHeight(image);
    if (width!=256 || height!=256) { CGImageRelease(image); return url; }
    NSMutableData *alpha=[NSMutableData dataWithLength:width*height];
    CGContextRef context=CGBitmapContextCreate(alpha.mutableBytes,width,height,8,width,NULL,kCGImageAlphaOnly);
    if (!context) { CGImageRelease(image); return url; }
    CGContextDrawImage(context,CGRectMake(0,0,width,height),image);
    CGContextRelease(context);
    CGImageRelease(image);
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatA8Unorm
        width:width height:height mipmapped:YES];
    desc.usage=MTLTextureUsageShaderRead;
    id<MTLTexture> texture=[device newTextureWithDescriptor:desc];
    if (!texture) return url;
    [texture replaceRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:0 withBytes:alpha.bytes bytesPerRow:width];
    uint8_t *pixels=alpha.mutableBytes;
    for(NSUInteger level=1;level<texture.mipmapLevelCount;++level) {
        size_t pitch=width;
        width/=2; height/=2;
        for(size_t y=0;y<height;y++)for(size_t x=0;x<width;x++){
            const uint8_t *s=pixels+2*y*pitch+2*x;
            int sum=s[0]+s[1]+s[pitch]+s[pitch+1];
            pixels[y*width+x]=(sum+1+((sum>>2)&1))/4;
        }
        [texture replaceRegion:MTLRegionMake2D(0,0,width,height) mipmapLevel:level withBytes:pixels bytesPerRow:width];
    }
    return texture;
}

int main(int argc,char **argv) {
    @autoreleasepool {
        id<MTLDevice> dev=MTLCreateSystemDefaultDevice();
        id<MTLCommandQueue> q=[dev newCommandQueue];
        SCNRenderer *r=[SCNRenderer rendererWithDevice:dev options:nil];
        SCNScene *scene=SCNScene.scene;
        SCNNode *cam=SCNNode.node;
        cam.camera=SCNCamera.camera;
        cam.camera.usesOrthographicProjection=YES;cam.camera.orthographicScale=1;
        cam.position=SCNVector3Make(0,0,3);
        [scene.rootNode addChildNode:cam];
        r.pointOfView=cam;r.scene=scene;
        SCNPlane *plane=[SCNPlane planeWithWidth:2 height:2];
        [scene.rootNode addChildNode:[SCNNode nodeWithGeometry:plane]];
        const int W=1024;
        MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
            width:W height:W mipmapped:NO];
        desc.usage=MTLTextureUsageRenderTarget;desc.storageMode=MTLStorageModeShared;
        id<MTLTexture> out=[dev newTextureWithDescriptor:desc];
        MTLRenderPassDescriptor *pass=MTLRenderPassDescriptor.renderPassDescriptor;
        pass.colorAttachments[0].texture=out;
        pass.colorAttachments[0].loadAction=MTLLoadActionClear;
        pass.colorAttachments[0].storeAction=MTLStoreActionStore;
        NSMutableData *pixels=[NSMutableData dataWithLength:4*W*W];
        for (int i=1;i<argc;i++) @autoreleasepool {
            NSURL *url=[NSURL fileURLWithPath:@(argv[i])];
            id<MTLTexture> tex=HClothMaskTexture(url);
            if(![tex conformsToProtocol:@protocol(MTLTexture)]){puts("MASK_FALLBACK");return 2;}
            SCNMaterial *m=SCNMaterial.material;
            m.lightingModelName=SCNLightingModelConstant;
            m.diffuse.contents=NSColor.whiteColor;
            m.shaderModifiers=@{SCNShaderModifierEntryPointSurface:
                @"#pragma arguments\ntexture2d<float> originalMask;\ntexture2d<float> packedMask;\n#pragma body\n"
                @"float2 p=_surface.diffuseTexcoord*4.0;float2 uv=fract(p);\n"
                @"constexpr sampler pointMask(filter::nearest,mip_filter::nearest,address::clamp_to_edge);\n"
                @"float l=min(8.0,floor(p.x)+4.0*floor(p.y));\n"
                @"float a=originalMask.sample(pointMask,uv,level(l)).a;\n"
                @"float b=packedMask.sample(pointMask,uv,level(l)).a;\n"
                @"float c=packedMask.sample(pointMask,float2(uv.x,1.0-uv.y),level(l)).a;\n"
                @"_surface.diffuse.rgb=float3(a,b,c);\n"};
            for (NSString *key in @[@"originalMask",@"packedMask"]) {
                SCNMaterialProperty *p=[SCNMaterialProperty materialPropertyWithContents:[key hasPrefix:@"original"]?url:tex];
                p.mipFilter=p.minificationFilter=p.magnificationFilter=SCNFilterModeLinear;
                p.wrapS=p.wrapT=SCNWrapModeClamp;
                [m setValue:p forKey:key];
            }
            plane.firstMaterial=m;
            [SCNTransaction flush];
            for(int j=0;j<2;j++){
                id<MTLCommandBuffer> cb=q.commandBuffer;
                [r renderAtTime:0 viewport:CGRectMake(0,0,W,W) commandBuffer:cb passDescriptor:pass];
                [cb commit];[cb waitUntilCompleted];
                if(cb.status!=MTLCommandBufferStatusCompleted)return 3;
            }
            [out getBytes:pixels.mutableBytes bytesPerRow:4*W fromRegion:MTLRegionMake2D(0,0,W,W) mipmapLevel:0];
            const unsigned char *p=pixels.bytes;int n=0,f=0,hi=0,hif=0,lit=0;
            for(int j=0;j<W*W;j++,p+=4){
                int d=abs(p[2]-p[1]),flip=abs(p[2]-p[0]);
                n+=d>0;f+=flip>0;hi=MAX(hi,d);hif=MAX(hif,flip);lit+=p[2]>100;
            }
            printf("MASK %d %d %d %d %d %d %lu\n",i,n,hi,f,hif,lit,(unsigned long)tex.allocatedSize);
            fflush(stdout);
        }
    }
    return argc>1?0:4;
}
