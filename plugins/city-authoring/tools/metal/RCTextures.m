#import "CityCook.h"
#import <ImageIO/ImageIO.h>
#include <math.h>

simd_float4 RCColor(id value,simd_float4 fallback) {
    if (![value isKindOfClass:NSColor.class]) return fallback;
    static NSColorSpace *linear;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
        linear=[[NSColorSpace alloc] initWithCGColorSpace:space];
        CGColorSpaceRelease(space);
    });
    NSColor *c=[value colorUsingColorSpace:linear];
    return (simd_float4){c.redComponent,c.greenComponent,c.blueComponent,c.alphaComponent};
}

@interface RCTextures ()
@property(nonatomic,strong) id<MTLDevice> device;
@property(nonatomic,strong) id<MTLCommandQueue> queue;
@property(nonatomic,strong) NSMapTable *cache;
@end

@implementation RCTextures
- (instancetype)initWithDevice:(id<MTLDevice>)device queue:(id<MTLCommandQueue>)queue {
    if ((self=[super init])) {
        _device=device;
        _queue=queue;
        _cache=[NSMapTable weakToWeakObjectsMapTable];
    }
    return self;
}

static CGImageRef RCCreateImage(id object) {
    if (CFGetTypeID((__bridge CFTypeRef)object)==CGImageGetTypeID()) return CGImageRetain((__bridge CGImageRef)object);
    if ([object isKindOfClass:NSImage.class]) { CGImageRef image=[object CGImageForProposedRect:NULL context:nil hints:nil]; return image ? CGImageRetain(image) : NULL; }
    if ([object isKindOfClass:NSURL.class]) {
        CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)object,NULL);
        if (!source) return NULL;
        CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,NULL);
        CFRelease(source);
        return image;
    }
    if ([object isKindOfClass:NSData.class]) {
        CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)object,NULL);
        if (!source) return NULL;
        CGImageRef image=CGImageSourceCreateImageAtIndex(source,0,NULL);
        CFRelease(source);
        return image;
    }
    return NULL;
}

// A Core Graphics bitmap premultiplies the encoded components. Metal needs
// the premultiplied linear radiance encoded as sRGB for filtering and blending.
static void LinearPremultiply(uint8_t *pixels,size_t count) {
    for (size_t i=0;i<count;++i,pixels+=4) {
        if (!pixels[3] || pixels[3]==255) continue;
        float a=pixels[3]/255.f;
        for (int c=0;c<3;c++) {
            float s=(float)pixels[c]/pixels[3];
            float l=a*(s<=.04045f ? s/12.92f : powf((s+.055f)/1.055f,2.4f));
            pixels[c]=(uint8_t)lrintf(255*(l<=.0031308f ? 12.92f*l : 1.055f*powf(l,1/2.4f)-.055f));
        }
    }
}

- (id<MTLTexture>)texture:(id)contents {
    if (!contents || !_device) return nil;
    if ([contents conformsToProtocol:@protocol(MTLTexture)]) return contents;
    @synchronized(self) {
        id<MTLTexture> cached=[_cache objectForKey:contents];
        if (cached) return cached;
    }
    id<MTLTexture> result=nil;
    if ([contents isKindOfClass:NSArray.class] && [contents count]==6) {
        NSMutableArray *faces=[NSMutableArray arrayWithCapacity:6];
        size_t side=0; BOOL valid=YES;
        for (id face in contents) {
            CGImageRef image=RCCreateImage(face);
            if (!image) { valid=NO; break; }
            size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image);
            if (!w || w!=h || (side && side!=w)) valid=NO;
            side=w;
            [faces addObject:(__bridge id)image];
        }
        if (valid && faces.count==6) {
            MTLTextureDescriptor *d=[MTLTextureDescriptor textureCubeDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB size:side mipmapped:YES];
            d.usage=MTLTextureUsageShaderRead;
            result=[_device newTextureWithDescriptor:d];
            for (NSUInteger i=0; result && i<6; ++i) {
                CGImageRef image=(__bridge CGImageRef)faces[i];
                size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image),stride=w*4;
                uint8_t *pixels=calloc(h,stride);
                CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                CGContextRef c=CGBitmapContextCreate(pixels,w,h,8,stride,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
                CGColorSpaceRelease(cs);
                if (!c) { free(pixels); result=nil; break; }
                CGContextSetBlendMode(c,kCGBlendModeCopy);
                CGContextDrawImage(c,CGRectMake(0,0,w,h),image); CGContextRelease(c);
                [result replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 slice:i withBytes:pixels bytesPerRow:w*4 bytesPerImage:w*h*4];
                free(pixels);
            }
            if(result && result.mipmapLevelCount>1) [self generateMips:result];
        }
        for(id face in faces) CGImageRelease((__bridge CGImageRef)face);
    } else if ([contents isKindOfClass:NSColor.class]) {
        NSColor *color=[(NSColor *)contents colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if(color) {
            CGFloat rgba[4]; [color getRed:&rgba[0] green:&rgba[1] blue:&rgba[2] alpha:&rgba[3]];
            uint8_t px[4]; for(int i=0;i<4;i++) px[i]=(uint8_t)lrint(fmin(1,fmax(0,rgba[i]))*255);
            MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:1 height:1 mipmapped:NO]; d.usage=MTLTextureUsageShaderRead;
            result=[_device newTextureWithDescriptor:d]; [result replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:px bytesPerRow:4];
        }
    } else {
        CGImageRef image=RCCreateImage(contents);
        if(image) {
            size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image),stride=w*4;
            if(w && h) {
                uint8_t *pixels=calloc(h,stride);
                CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                CGContextRef c=CGBitmapContextCreate(pixels,w,h,8,stride,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big); CGColorSpaceRelease(cs);
                if(c) {
                    CGContextSetBlendMode(c,kCGBlendModeCopy); CGContextDrawImage(c,CGRectMake(0,0,w,h),image); CGContextRelease(c);
                    LinearPremultiply(pixels,w*h);
                    MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm_sRGB width:w height:h mipmapped:YES]; d.usage=MTLTextureUsageShaderRead;
                    result=[_device newTextureWithDescriptor:d];
                    if(result) [result replaceRegion:MTLRegionMake2D(0,0,w,h) mipmapLevel:0 withBytes:pixels bytesPerRow:stride];
                    if(result && result.mipmapLevelCount>1) [self generateMips:result];
                }
                free(pixels);
            }
            CGImageRelease(image);
        }
    }
    if(result) @synchronized(self) { [_cache setObject:result forKey:contents]; }
    return result;
}

- (void)generateMips:(id<MTLTexture>)texture {
    id<MTLCommandBuffer> command=[_queue commandBuffer];
    id<MTLBlitCommandEncoder> blit=[command blitCommandEncoder];
    [blit generateMipmapsForTexture:texture]; [blit endEncoding]; [command commit];
}
@end
