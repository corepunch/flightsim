#import "Common.h"
#import "../../../sources/app/FinalHUD.h"
#import <AppKit/AppKit.h>
#import <assert.h>

@interface HUDWitness : NSObject <FXPolygonHUD>
@end

@implementation HUDWitness {
    id<MTLBuffer> _triangle;
}
- (CGSize)size {return CGSizeMake(128,96);}
- (void)drawOn:(FXHUDCanvas *)canvas {
    if(!_triangle){
        const simd_float2 points[]={{0,0},{32,0},{0,32}};
        _triangle=[canvas uploadPoints:[NSData dataWithBytes:points length:sizeof(points)]];
        assert(_triangle);
    }
    [canvas fill:CGRectMake(0,0,128,96) color:0x000000ff];
    [canvas clip:CGRectMake(8,8,16,16)];
    [canvas mesh:_triangle first:0 count:3 transform:CGAffineTransformMakeTranslation(8,8) color:0xff0000ff];
    [canvas resetClip];
    [canvas fill:CGRectMake(0,72,16,24) color:0x00ff00ff];
    [canvas text:@"L" at:CGPointMake(52,80) size:32 color:0xffffffff];
}
@end

int main(int argc,char **argv) {
    @autoreleasepool {
        assert(argc==2);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();
        id<MTLLibrary> library=[device newLibraryWithURL:[NSURL fileURLWithPath:@(argv[1])] error:NULL];
        FXTriangleHUD *hud=[[FXTriangleHUD alloc] initWithDevice:device library:library];
        id<MTLCommandQueue> queue=[device newCommandQueue];
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm_sRGB
            width:128 height:96 mipmapped:NO];
        d.usage=MTLTextureUsageRenderTarget; d.storageMode=MTLStorageModePrivate;
        id<MTLTexture> output=[device newTextureWithDescriptor:d];
        id<MTLBuffer> readback=[device newBufferWithLength:128*96*4 options:MTLResourceStorageModeShared];
        HUDWitness *screen=[HUDWitness new];
        assert(hud && queue && output && readback);
        for(int frame=0;frame<2;frame++){
            id<MTLCommandBuffer> cb=[queue commandBuffer];
            BOOL ok=[hud encodeHUD:screen buffer:cb output:output];
            assert(ok && hud.batchCount==3 && hud.vertexCount==21);
            id<MTLBlitCommandEncoder> blit=[cb blitCommandEncoder];
            [blit copyFromTexture:output sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0)
                sourceSize:MTLSizeMake(128,96,1) toBuffer:readback destinationOffset:0
                destinationBytesPerRow:512 destinationBytesPerImage:512*96];
            [blit endEncoding];[cb commit];[cb waitUntilCompleted];
            assert(cb.status==MTLCommandBufferStatusCompleted);
            const uint32_t *pixels=readback.contents;
            assert(pixels[4*128+4]==0xff00ff00 && pixels[(95-12)*128+12]==0xffff0000);
            assert(pixels[(95-12)*128+28]==0xff000000 && pixels[(95-28)*128+12]==0xff000000);
            // The horizontal foot of L belongs below its vertical stem.
            int first=-1,last=-1,ink[96]={0};
            for(int y=0;y<96;y++)for(int x=46;x<84;x++)if((pixels[y*128+x]&255)>128){
                if(first<0)first=y;
                last=y;ink[y]++;
            }
            assert(first>=14 && last-first>16 && last<54);
            assert(ink[last]+ink[last-1]+ink[last-2]>ink[first]+ink[first+1]+ink[first+2]);
            printf("PASS Metal polygon HUD frame %d vertices=%lu batches=%lu glyph rows=%d..%d red clip and green panel verified\n",
                   frame,hud.vertexCount,hud.batchCount,first,last);
        }
    }
}
