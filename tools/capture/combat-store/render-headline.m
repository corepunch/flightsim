#import <AppKit/AppKit.h>
#import <CoreText/CoreText.h>
#import <ImageIO/ImageIO.h>

// Core Text shapes contextual glyphs and bidirectional text before we measure the ink.
static CGImageRef CreateHeadline(NSFont *font, NSString *text) {
    NSAttributedString *title = [[NSAttributedString alloc] initWithString:text attributes:@{
        NSFontAttributeName: font, NSForegroundColorAttributeName: NSColor.whiteColor
    }];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)title);
    CGRect bounds = CGRectIntegral(CTLineGetBoundsWithOptions(line, kCTLineBoundsUseGlyphPathBounds));
    if (CGRectIsEmpty(bounds) || CGRectIsInfinite(bounds)) {
        CFRelease(line);
        return NULL;
    }
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGContextRef context = CGBitmapContextCreate(NULL, (size_t)bounds.size.width + 4, (size_t)bounds.size.height + 4,
                                                 8, 0, space, (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    CGImageRef image = NULL;
    if (context) {
        CGContextSetTextPosition(context, 2 - bounds.origin.x, 2 - bounds.origin.y);
        CTLineDraw(line, context);
        image = CGBitmapContextCreateImage(context);
        CGContextRelease(context);
    }
    CFRelease(line);
    return image;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        char *end = NULL;
        double size = argc == 4 ? strtod(argv[2], &end) : 0;
        if (!end || *end || !isfinite(size) || size <= 0) {
            fprintf(stderr, "Usage: render-headline FONT SIZE TEXT\n");
            return 2;
        }
        NSString *name = [NSString stringWithUTF8String:argv[1]];
        NSString *text = [NSString stringWithUTF8String:argv[3]];
        if (!name || !text) return 2;
        NSFont *font = [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size weight:NSFontWeightHeavy];
        CGImageRef image = CreateHeadline(font, text);
        if (!image) {
            fprintf(stderr, "Could not measure the headline\n");
            return 1;
        }
        NSMutableData *png = [NSMutableData data];
        CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png, CFSTR("public.png"), 1, NULL);
        BOOL ok = NO;
        if (dest) {
            CGImageDestinationAddImage(dest, image, NULL);
            ok = CGImageDestinationFinalize(dest);
            CFRelease(dest);
        }
        CGImageRelease(image);
        if (!ok) {
            fprintf(stderr, "Could not encode the headline image\n");
            return 1;
        }
        return fwrite(png.bytes, 1, png.length, stdout) == png.length && fflush(stdout) == 0 ? 0 : 1;
    }
}
