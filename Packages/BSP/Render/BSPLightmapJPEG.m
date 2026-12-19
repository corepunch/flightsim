#import "BSPGeometry.h"
#import <ImageIO/ImageIO.h>

// The disk pages use independent 8x8 blocks for each chart. Decode RGB back
// into the original offsets, then let the runtime atlas pack its own pages.
enum { JPEGPageWidth=1024, MaxLightingBytes=16*1024*1024 };
typedef struct { uint32_t height,charts,jpegBytes; } JPEGPageHeader;
typedef struct { uint32_t offset; uint16_t x,y,width,height; } JPEGChart;

static NSData *DecodePage(const uint8_t *jpeg, NSUInteger length, NSUInteger height) {
    NSData *input=[NSData dataWithBytesNoCopy:(void *)jpeg length:length freeWhenDone:NO];
    CGImageSourceRef source=CGImageSourceCreateWithData((__bridge CFDataRef)input,NULL);
    if (!source) return nil;
    CFStringRef type=CGImageSourceGetType(source);
    NSDictionary *properties=type && CFEqual(type,CFSTR("public.jpeg")) ?
        CFBridgingRelease(CGImageSourceCopyPropertiesAtIndex(source,0,NULL)) : nil;
    CGImageRef image=NULL;
    if ([properties[(__bridge id)kCGImagePropertyPixelWidth] unsignedIntegerValue]==JPEGPageWidth &&
        [properties[(__bridge id)kCGImagePropertyPixelHeight] unsignedIntegerValue]==height)
        image=CGImageSourceCreateImageAtIndex(source,0,NULL);
    CFRelease(source);
    if (!image) return nil;

    NSMutableData *rgba=[NSMutableData dataWithLength:JPEGPageWidth*height*4];
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context=CGBitmapContextCreate(rgba.mutableBytes,JPEGPageWidth,height,8,JPEGPageWidth*4,space,
                                                (CGBitmapInfo)kCGImageAlphaNoneSkipLast | kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    if (context) {
        CGContextDrawImage(context,CGRectMake(0,0,JPEGPageWidth,height),image);
        CGContextRelease(context);
    }
    CGImageRelease(image);
    return context ? rgba : nil;
}

NSData *BSPDecodeLightmapJPEG(NSData *file, Lump lump) {
    const uint8_t *bytes=(const uint8_t *)file.bytes+lump.offset;
    enum { HeaderSize=12 };
    if (lump.length<HeaderSize) return nil;
    uint32_t header[3];
    memcpy(header,bytes,sizeof header);
    uint32_t expanded=header[1],pages=header[2];
    if (header[0]!=1 || !expanded || expanded%3 || expanded>MaxLightingBytes || !pages) return nil;
    NSMutableData *rgb=[NSMutableData dataWithLength:expanded];
    uint8_t *dest=rgb.mutableBytes;
    int64_t at=HeaderSize;
    NSUInteger decodedBytes=0;
    for (uint32_t i=0;i<pages;i++) @autoreleasepool {
        JPEGPageHeader page;
        if (!BSPRange(at,sizeof page,lump.length)) return nil;
        memcpy(&page,bytes+at,sizeof page);
        at+=sizeof page;
        int64_t tableBytes=(int64_t)page.charts*sizeof(JPEGChart);
        if (!BSPRange(at,tableBytes+page.jpegBytes,lump.length) || !page.charts ||
            !page.height || page.height>JPEGPageWidth) return nil;
        __attribute__((objc_precise_lifetime)) NSData *rgba=DecodePage(bytes+at+tableBytes,page.jpegBytes,page.height);
        if (!rgba) return nil;
        const uint8_t *src=rgba.bytes;
        for (uint32_t c=0;c<page.charts;c++) {
            JPEGChart chart;
            memcpy(&chart,bytes+at+c*sizeof chart,sizeof chart);
            NSUInteger chartBytes=(NSUInteger)chart.width*chart.height*3;
            if (!chartBytes || !BSPRange(chart.x,chart.width,JPEGPageWidth) ||
                !BSPRange(chart.y,chart.height,page.height) || !BSPRange(chart.offset,chartBytes,expanded) ||
                chartBytes>expanded-decodedBytes) return nil;
            for (int y=0;y<chart.height;y++) {
                const uint8_t *row=src+4*((chart.y+y)*JPEGPageWidth+chart.x);
                uint8_t *write=dest+chart.offset+3*y*chart.width;
                for (int x=0;x<chart.width;x++) memcpy(write+3*x,row+4*x,3);
            }
            decodedBytes+=chartBytes;
        }
        at+=tableBytes+page.jpegBytes;
    }
    return at==lump.length && decodedBytes==expanded ? rgb : nil;
}
