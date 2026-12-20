// Cut folded blades from Mark Buckawicki's Palm fronds photograph.
// The centre vein runs from bottom to top in the finished texture.
#import <AppKit/AppKit.h>
#import <simd/simd.h>

typedef simd_double3 RGB;
static RGB Sample(NSBitmapImageRep *photo, int fold, double u, double v) {
    // Each pair follows a ridge from the fold to the edge of the photograph.
    static const simd_double2 folds[][2] = {
        {{534,321},{461,710}}, {{563,313},{519,710}}, {{593,311},{578,710}},
        {{623,316},{634,710}}, {{653,327},{692,710}}, {{683,345},{750,710}}
    };
    simd_double2 a = folds[fold][0], b = folds[fold][1], p = a+(b-a)*v;
    NSInteger x = p.x+(u-0.42)*(28+26*v);
    NSColor *c = [[photo colorAtX:x y:(NSInteger)p.y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    return (RGB){c.redComponent,c.greenComponent,c.blueComponent};
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 3) { fprintf(stderr, "Usage: cook-palm photo.jpg output.png\n"); return 2; }
        NSBitmapImageRep *photo = [NSBitmapImageRep imageRepWithData:[NSData dataWithContentsOfFile:@(argv[1])]];
        if (photo.pixelsWide != 960 || photo.pixelsHigh != 720) return 1;
        enum { width = 128, height = 256 };
        NSBitmapImageRep *image = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
            pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
            colorSpaceName:NSDeviceRGBColorSpace bitmapFormat:NSBitmapFormatAlphaNonpremultiplied
            bytesPerRow:width*4 bitsPerPixel:32];
        if (!image.bitmapData) return 1;
        for (int y=0; y<height; y++) @autoreleasepool {
            for (int x=0; x<width; x++) {
                int side = x >= width/2, hits = 0;
                RGB rgb = {0};
                // Supersample cut edges to retain narrow gaps at gameplay scale.
                for (int j=-1; j<=1; j++) for (int k=-1; k<=1; k++) {
                    double d = fabs(x+0.5-64)+j/3.0, h = y+0.5+k/3.0;
                    if (d < 0.6+h/125+4*pow(h/256,6) && h > 5) {
                        rgb += Sample(photo,3,0.41,h/256);
                        hits++;
                        continue;
                    }
                    for (int i=0; i<27; i++) {
                        double t = i/26.0, root = 22+t*216+side*2;
                        double reach = (8+49*pow(sin(M_PI*t),0.72))*(0.95+0.07*sin(i*17+side));
                        double v = d/reach;
                        if (v >= 1) continue;
                        double center = root-(14+36*t)*v-7*v*(1-v);
                        double breadth = (9.5+sin(i*5))*(1-pow(v,2.7));
                        double u = (h-center)/breadth+0.5;
                        if (u >= 0 && u < 1) {
                            rgb += Sample(photo,(i+side*3)%6,u,v);
                            hits++;
                            break;
                        }
                    }
                }
                RGB color = hits ? rgb/(double)hits*(RGB){1.32,1.42,0.82} : (RGB){0.27,0.36,0.17};
                uint8_t *pixel = image.bitmapData+y*image.bytesPerRow+x*4;
                for (int c=0; c<3; c++) pixel[c] = fmin(255,color[c]*255);
                pixel[3] = hits*255/9;
            }
        }
        NSData *png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        return [png writeToFile:@(argv[2]) atomically:YES] ? 0 : 1;
    }
}
