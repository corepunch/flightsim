#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>
#import <Foundation/Foundation.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 4) {
            fprintf(stderr, "Usage: render-headline FONT SIZE TEXT\n");
            return 2;
        }
        char *end = NULL;
        double size = strtod(argv[2], &end);
        if (end == argv[2] || *end != '\0' || size <= 0) {
            fprintf(stderr, "Invalid font size\n");
            return 2;
        }
        NSString *name = [NSString stringWithUTF8String:argv[1]];
        NSString *text = [NSString stringWithUTF8String:argv[3]];
        NSFont *font = [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size weight:NSFontWeightHeavy];
        NSAttributedString *attributed = [[NSAttributedString alloc] initWithString:text attributes:@{
            (__bridge NSAttributedStringKey)kCTFontAttributeName: font,
            (__bridge NSAttributedStringKey)kCTForegroundColorAttributeName: (__bridge id)NSColor.whiteColor.CGColor
        }];
        CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)attributed);
        CGRect bounds = CGRectIntegral(CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds));
        size_t width = (size_t)CGRectGetWidth(bounds) + 4, height = (size_t)CGRectGetHeight(bounds) + 4;
        if (!width || !height) { CFRelease(line); fprintf(stderr, "Could not measure the headline\n"); return 1; }
        CGContextRef context = CGBitmapContextCreate(NULL, width, height, 8, 0, CGColorSpaceCreateDeviceRGB(), (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        if (!context) { CFRelease(line); fprintf(stderr, "Could not create the headline image\n"); return 1; }
        CGContextSetTextPosition(context, 2 - CGRectGetMinX(bounds), 2 - CGRectGetMinY(bounds));
        CTLineDraw(line, context);
        CGImageRef image = CGBitmapContextCreateImage(context);
        CFMutableDataRef data = CFDataCreateMutable(kCFAllocatorDefault, 0);
        CGImageDestinationRef dest = CGImageDestinationCreateWithData(data, CFSTR("public.png"), 1, NULL);
        BOOL ok = image && dest;
        if (ok) { CGImageDestinationAddImage(dest, image, NULL); ok = CGImageDestinationFinalize(dest); }
        if (ok) fwrite(CFDataGetBytePtr(data), 1, CFDataGetLength(data), stdout);
        if (dest) CFRelease(dest); if (data) CFRelease(data); if (image) CGImageRelease(image);
        CGContextRelease(context); CFRelease(line);
        return ok ? 0 : 1;
    }
}
