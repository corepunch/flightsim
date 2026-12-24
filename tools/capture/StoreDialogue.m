#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>

static CGImageRef ReadImage(NSURL *url) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, NULL);
    if (!source) return NULL;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source, 0, NULL);
    CFRelease(source);
    return image;
}

static void DrawText(NSString *text, CGRect rect, CGFloat size, NSColor *color, NSString *name) {
    NSFont *font = [NSFont fontWithName:name size:size] ?: [NSFont systemFontOfSize:size];
    [text drawWithRect:rect options:NSStringDrawingUsesLineFragmentOrigin | NSStringDrawingUsesFontLeading
            attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}];
}

static BOOL Compose(NSDictionary *frame, NSURL *source, NSURL *output) {
    CGImageRef base = ReadImage([source URLByAppendingPathComponent:frame[@"source"]]);
    CGImageRef portrait = ReadImage([NSURL fileURLWithPath:[NSString stringWithFormat:@"games/kestrel-frontier/briefing/%@.webp", frame[@"portrait"]]]);
    if (!base || !portrait) {
        if (base) CGImageRelease(base);
        if (portrait) CGImageRelease(portrait);
        return NO;
    }
    size_t pixelWidth = CGImageGetWidth(base), pixelHeight = CGImageGetHeight(base);
    CGFloat width = pixelWidth, height = pixelHeight;
    BOOL pad = width / height < 1.5;
    CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef canvas = CGBitmapContextCreate(NULL, pixelWidth, pixelHeight, 8, 0, space, (CGBitmapInfo)kCGImageAlphaNoneSkipLast);
    CGColorSpaceRelease(space);
    if (!canvas) { CGImageRelease(base); CGImageRelease(portrait); return NO; }
    CGContextSetInterpolationQuality(canvas, kCGInterpolationHigh);
    CGContextDrawImage(canvas, CGRectMake(0, 0, width, height), base);
    CGFloat side = height * (pad ? 0.71 : 0.82);
    CGContextDrawImage(canvas, CGRectMake(width - side * 0.88, -height * 0.055, side, side), portrait);
    CGImageRelease(base); CGImageRelease(portrait);
    CGRect area = CGRectMake(width * (pad ? 0.55 : 0.65), height * 0.051,
                             width * (pad ? 0.414 : 0.314), height * 0.191);
    CGContextSaveGState(canvas);
    CGPathRef clip = CGPathCreateWithRoundedRect(area, height * 0.011, height * 0.011, NULL);
    CGContextAddPath(canvas, clip); CGPathRelease(clip);
    CGContextClip(canvas);
    CGContextSetRGBFillColor(canvas, 0.023, 0.035, 0.056, 0.89);
    CGContextFillRect(canvas, area);
    NSColor *accent = [NSColor colorWithSRGBRed:0.55 green:0.9 blue:0.85 alpha:1];
    CGContextSetFillColorWithColor(canvas, accent.CGColor);
    CGContextFillRect(canvas, CGRectMake(CGRectGetMinX(area), CGRectGetMinY(area), height * 0.004, area.size.height));
    CGContextRestoreGState(canvas);
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:canvas flipped:NO];
    CGRect inset = CGRectInset(area, height * 0.025, height * 0.014);
    DrawText(frame[@"speaker"], CGRectMake(CGRectGetMinX(inset), CGRectGetMaxY(inset) - height * 0.037, inset.size.width, height * 0.037), height * 0.027, accent, @"AvenirNext-DemiBold");
    DrawText(frame[@"line"], CGRectMake(CGRectGetMinX(inset), CGRectGetMinY(inset), inset.size.width, height * 0.125), height * (pad ? 0.041 : 0.052), NSColor.whiteColor, @"AvenirNext-Medium");
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef result = CGBitmapContextCreateImage(canvas);
    CGContextRelease(canvas);
    if (!result) return NO;
    CGImageDestinationRef jpg = CGImageDestinationCreateWithURL((__bridge CFURLRef)[output URLByAppendingPathComponent:frame[@"file"]], CFSTR("public.jpeg"), 1, NULL);
    if (!jpg) { CGImageRelease(result); return NO; }
    CGImageDestinationAddImage(jpg, result, (__bridge CFDictionaryRef)@{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality: @0.94});
    BOOL ok = CGImageDestinationFinalize(jpg);
    CFRelease(jpg); CGImageRelease(result);
    return ok;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) { fprintf(stderr, "Usage: StoreDialogue <raw screenshot directory> <output directory>\n"); return 2; }
        NSURL *source = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        NSURL *output = [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
        NSError *error = nil;
        if (![NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:&error]) {
            fprintf(stderr, "StoreDialogue: %s\n", error.localizedDescription.UTF8String); return 1;
        }
        NSArray *frames = @[
            @{@"source": @"02-kite.jpg", @"portrait": @"MiraCaptain", @"speaker": @"CAPTAIN ELARA SEN", @"line": @"“Someone just tried\nto cancel our escort…”", @"file": @"03-captain-sen.jpg"},
            @{@"source": @"varn-strike.jpg", @"portrait": @"Varn", @"speaker": @"COMMANDER VARN", @"line": @"“Find the corvette\nand destroy it.”", @"file": @"04-commander-varn.jpg"},
        ];
        for (NSDictionary *frame in frames) if (!Compose(frame, source, output)) {
            fprintf(stderr, "StoreDialogue: Cannot read or write image for %s\n", [frame[@"file"] UTF8String]); return 1;
        }
        return 0;
    }
}
