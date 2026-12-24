// Bake grass banks and a worn centre from three tileable CC0 photos.
// A full-height crop leaves only the short ends to join.
#import <AppKit/AppKit.h>
#import <simd/simd.h>

typedef simd_double3 RGB;

static NSBitmapImageRep *Photo(NSString *directory, NSString *name) {
    NSData *data = [NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:name]];
    NSBitmapImageRep *photo = data ? [NSBitmapImageRep imageRepWithData:data] : nil;
    return photo.pixelsWide == 256 && photo.pixelsHigh == 256 ? photo : nil;
}

static RGB Sample(NSBitmapImageRep *photo, int x, int y) {
    NSColor *c = [[photo colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return (RGB){pow(c.redComponent,2.2),pow(c.greenComponent,2.2),pow(c.blueComponent,2.2)};
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) { fprintf(stderr, "Usage: cook-trail source-directory output-directory\n"); return 2; }
        NSBitmapImageRep *soil = Photo(@(argv[1]),@"dirt.jpg"), *stones = Photo(@(argv[1]),@"grit.jpg");
        NSBitmapImageRep *lawn = Photo(@(argv[2]),@"grass.jpg");
        if (!soil || !stones || !lawn) return 1;
        NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:64 pixelsHigh:256 bitsPerSample:8 samplesPerPixel:3 hasAlpha:NO isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:64*3 bitsPerPixel:24];
        if (!image.bitmapData) return 1;
        for (int y=0; y<256; y++) @autoreleasepool {
            for (int x=0; x<64; x++) {
                RGB blades = Sample(lawn,96+x,y), grain = Sample(soil,32+x,y), grit = Sample(stones,144+x,y);
                int inset = MIN(x,63-x);
                double wear = fmin(1,inset/24.0);
                RGB surface = grain*(RGB){1.34,1.58,2.1}*wear + grit*(RGB){0.5,0.74,1.15}*(1-0.64*wear);
                // Keep whole tufts and stones. Wrap the neighbourhood at the repeat seam.
                if (inset < 10) {
                    double patch = 0;
                    for (int j=-2; j<=2; j++) for (int i=-1; i<=1; i++) {
                        RGB leaf = Sample(lawn,96+x+i,(y+j+256)%256);
                        patch += leaf.y-leaf.z;
                    }
                    double clump = (patch/15-0.14)*42, tuft = (blades.y-blades.z-0.14)*16;
                    double stone = (grit.y-0.16)*12;
                    if (!inset || inset+0.5 < 5+clump+tuft-stone) surface = blades*(RGB){0.39,0.59,0.31};
                }
                uint8_t *pixel = image.bitmapData+y*image.bytesPerRow+x*3;
                for (int i=0; i<3; i++) pixel[i] = fmin(255,round(pow(surface[i],1/2.2)*255));
            }
        }
        NSData *png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [png writeToFile:[@(argv[2]) stringByAppendingPathComponent:@"trail.png"] atomically:YES] ? 0 : 1;
    }
}
