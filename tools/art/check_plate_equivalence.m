#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
#import "../../plugins/buildings/src/LCBuilding.h"
#import "../../sources/render/TextureImages.h"
static NSString *Digest(NSData *d){
    unsigned char hash[CC_SHA256_DIGEST_LENGTH];CC_SHA256(d.bytes,(CC_LONG)d.length,hash);
    char out[65];for(int i=0;i<32;i++)snprintf(out+i*2,3,"%02x",hash[i]);return @(out);
}
static NSData *Pixels(CGImageRef im,NSUInteger w,NSUInteger h){
    if(!im || CGImageGetWidth(im)!=w || CGImageGetHeight(im)!=h)return nil;
    NSMutableData *px=[NSMutableData dataWithLength:w*h*4];CGColorSpaceRef s=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(px.mutableBytes,w,h,8,w*4,s,(CGBitmapInfo)kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);CGColorSpaceRelease(s);
    if(!ctx)return nil;CGContextSetBlendMode(ctx,kCGBlendModeCopy);CGContextSetInterpolationQuality(ctx,kCGInterpolationNone);
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),im);CGContextRelease(ctx);
    const uint8_t *p=px.bytes;for(size_t i=3;i<px.length;i+=4)if(p[i]!=255)return nil;
    return px;
}
int main(int argc,char **argv){@autoreleasepool{
    if(argc!=4)return 2;
    NSString *root=@(argv[2]);NSDictionary *doc=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:@(argv[1])] options:0 error:NULL];
    NSMutableDictionary *approved=[NSMutableDictionary dictionary],*rejected=[NSMutableDictionary dictionary];
    for(NSDictionary *entry in doc[@"facades"])@autoreleasepool{
        if(entry[@"family"] || entry[@"columns"] || !entry[@"role"])continue;
        NSString *leaf=entry[@"file"]?:[entry[@"name"] stringByAppendingPathExtension:@"jpg"];
        if(![leaf isEqual:leaf.lastPathComponent])return 3;
        LCPhotoRecord *record=[[LCPhotoRecord alloc] initWithEntry:entry directory:root];
        NSUInteger w=[entry[@"size"][0] unsignedIntegerValue],h=[entry[@"size"][1] unsignedIntegerValue];
        if(!w||!h||w>512||h>512){rejected[leaf]=@"outside declared raster budget";continue;}
        NSURL *url=[NSURL fileURLWithPath:record.path];
        CGImageRef raw=RenderCopyOpaqueJPEG(url);
        NSData *original=Pixels(raw,w,h);if(raw)CGImageRelease(raw);
        if(!original){rejected[leaf]=@"source is not the declared upright opaque JPEG/raster";continue;}
        // This is the actual production path, including any black backdrop fill.
        SCNMaterial *material=[LCTexture materialForRecord:record];id old=material.diffuse.contents;
        if(RenderTextureRasterRepresentation(old)!=RenderTextureRasterCGImage ||
           ![original isEqual:Pixels((__bridge CGImageRef)old,w,h)]){
            rejected[leaf]=@"legacy processed pixels differ";continue;
        }
        approved[leaf]=@{@"width":@(w),@"height":@(h),@"source":Digest([NSData dataWithContentsOfURL:url]),@"rgba":Digest(original)};
    }
    NSDictionary *receipt=@{@"schema":@1,@"approved":approved,@"rejected":rejected};
    NSData *out=[NSJSONSerialization dataWithJSONObject:receipt options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
    printf("PLATE-EQUIVALENCE %lu exact RGBA legacy-vs-original plates, %lu rejected\n",(unsigned long)approved.count,(unsigned long)rejected.count);
    return [out writeToFile:@(argv[3]) atomically:YES]?0:1;
}}
