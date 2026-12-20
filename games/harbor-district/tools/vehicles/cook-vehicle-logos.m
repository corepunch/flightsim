// Pack each sign into a padded 256 by 128 cell. Crop before alpha filtering.
#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <ImageIO/ImageIO.h>

static void Place(CGContextRef atlas, NSURL *url, int start, int count, const int rows[], const int split[]) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    CGImageRef sheet = source ? CGImageSourceCreateImageAtIndex(source, 0, NULL) : NULL;
    NSCAssert(sheet, @"Cannot load %@", url.path);
    CFRelease(source);
    for (int r = 0; r < count; ++r) {
        for (int col = 0; col < 2; ++col) {
            int left = col ? split[r] : 0;
            int right = col ? (int)CGImageGetWidth(sheet) : split[r];
            CGRect rect = CGRectMake(left, rows[r], right-left, rows[r+1]-rows[r]);
            CGImageRef cell = CGImageCreateWithImageInRect(sheet, rect);
            NSCAssert(cell, @"Bad logo crop in %@", url.path);
            CGFloat w = CGImageGetWidth(cell), h = CGImageGetHeight(cell);
            CGFloat scale = MIN(248/w, 124/h);
            w *= scale;
            h *= scale;
            CGContextDrawImage(atlas, CGRectMake(128+256*col-w/2, 960-128*(start+r)-h/2, w, h), cell);
            CGImageRelease(cell);
        }
    }
    CGImageRelease(sheet);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc > 2) {
            fputs("Usage: cook-vehicle-logos [output.png]\n", stderr);
            return 2;
        }
        NSURL *game = [NSURL fileURLWithPath:@"games/harbor-district" isDirectory:YES];
        NSURL *logos = [game URLByAppendingPathComponent:@"tools/vehicles/vehicle-source/logos"];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef atlas = CGBitmapContextCreate(NULL, 512, 1024, 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGColorSpaceRelease(space);
        NSCAssert(atlas, @"Cannot create logo atlas");
        CGContextSetInterpolationQuality(atlas, kCGInterpolationHigh);
        Place(atlas, [logos URLByAppendingPathComponent:@"Fleet.png"], 0, 3,
              (int[]){0,352,708,1024}, (int[]){768,765,755});
        Place(atlas, [logos URLByAppendingPathComponent:@"Services.png"], 3, 5,
              (int[]){10,327,604,866,1155,1402}, (int[]){558,561,554,557,550});
        NSURL *output = argc == 2 ? [NSURL fileURLWithPath:@(argv[1])] :
            [game URLByAppendingPathComponent:@"data/vehicles/shared/Logos.png"];
        CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)output, CFSTR("public.png"), 1, NULL);
        NSCAssert(dest, @"Cannot open %@", output.path);
        CGImageRef image = CGBitmapContextCreateImage(atlas);
        CGImageDestinationAddImage(dest, image, NULL);
        BOOL saved = CGImageDestinationFinalize(dest);
        CGImageRelease(image);
        CFRelease(dest);
        CGContextRelease(atlas);
        if (!saved) return 1;
    }
    return 0;
}
