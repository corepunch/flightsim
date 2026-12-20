// Pack regular grids or a list of masters with measured row boundaries.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>

static BOOL DrawSheet(CGContextRef atlas, NSURL *url, NSArray<NSString *> *edges, int column, int rows) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    if (!source) return NO;
    CGImageRef image = CGImageSourceCreateImageAtIndex(source,0,NULL);
    CFRelease(source);
    if (!image) return NO;
    BOOL wide = rows == 8, badge = column == 6;
    int across = wide ? 1 : (badge ? 4 : 2), bands = rows/across;
    NSInteger w = CGImageGetWidth(image)/across, h = CGImageGetHeight(image);
    BOOL valid = w > 4 && (!edges.count || (edges.count == bands+1 &&
        edges.firstObject.integerValue == 0 && edges.lastObject.integerValue == h));
    for (int row=0; valid && row<rows; row++) {
        int band = row/across;
        NSInteger y0 = edges.count ? edges[band].integerValue : band*h/bands;
        NSInteger y1 = edges.count ? edges[band+1].integerValue : (band+1)*h/bands;
        if (y1-y0 <= 4 || y0 < 0 || y1 > h) { valid = NO; break; }
        CGRect rect = CGRectMake((row%across)*w,y0,w,y1-y0);
        CGImageRef cell = CGImageCreateWithImageInRect(image,CGRectInset(rect,2,2));
        if (!cell) { valid = NO; break; }
        CGRect frame = CGRectMake(column*320,(rows-row-1)*64,wide ? 512 : (badge ? 64 : 320),64);
        CGRect inner = CGRectInset(frame,4,4);
        CGContextDrawImage(atlas,inner,cell);
        // Extrude the outermost texels into a four-pixel gutter before mipmapping.
        for (int edge=0; edge<2; edge++) {
            size_t cw = CGImageGetWidth(cell), ch = CGImageGetHeight(cell);
            CGImageRef side = CGImageCreateWithImageInRect(cell,CGRectMake(edge*(cw-1),0,1,ch));
            CGImageRef end = CGImageCreateWithImageInRect(cell,CGRectMake(0,edge*(ch-1),cw,1));
            CGContextDrawImage(atlas,CGRectMake(edge ? CGRectGetMaxX(inner) : frame.origin.x,
                inner.origin.y,4,inner.size.height),side);
            CGContextDrawImage(atlas,CGRectMake(frame.origin.x,edge ? frame.origin.y : CGRectGetMaxY(inner),
                frame.size.width,4),end);
            CGImageRelease(side);
            CGImageRelease(end);
        }
        CGImageRelease(cell);
    }
    CGImageRelease(image);
    return valid;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 3) { fprintf(stderr,"Usage: pack-shop-signs sheet... output.jpg\n"); return 2; }
        NSMutableArray<NSURL *> *files = [NSMutableArray array];
        NSMutableArray<NSArray *> *edges = [NSMutableArray array];
        NSURL *list = [NSURL fileURLWithPath:@(argv[1])];
        if (argc == 3 && [list.pathExtension isEqualToString:@"txt"]) {
            NSString *text = [NSString stringWithContentsOfURL:list encoding:NSUTF8StringEncoding error:NULL];
            [text enumerateLinesUsingBlock:^(NSString *line, BOOL *stop) {
                NSMutableArray *fields = [[line componentsSeparatedByString:@" "] mutableCopy];
                [fields removeObject:@""];
                if (!fields.count) return;
                [files addObject:[list.URLByDeletingLastPathComponent URLByAppendingPathComponent:fields.firstObject]];
                [fields removeObjectAtIndex:0];
                [edges addObject:fields];
            }];
        } else for (int i=1; i<argc-1; i++) {
            [files addObject:[NSURL fileURLWithPath:@(argv[i])]];
            [edges addObject:@[]];
        }
        if (files.count != 1 && files.count != 6 && files.count != 7) return 1;
        int rows = files.count == 1 ? 8 : 16;
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef atlas = CGBitmapContextCreate(NULL,rows == 8 ? 512 : 2048,rows*64,8,0,space,(CGBitmapInfo)kCGImageAlphaNoneSkipLast);
        CGColorSpaceRelease(space);
        if (!atlas) return 1;
        CGContextSetInterpolationQuality(atlas,kCGInterpolationHigh);
        for (int i=0; i<files.count; i++) if (!DrawSheet(atlas,files[i],edges[i],i,rows)) {
            fprintf(stderr,"Invalid sheet: %s\n",files[i].path.fileSystemRepresentation);
            CGContextRelease(atlas);
            return 1;
        }
        NSURL *url = [NSURL fileURLWithPath:@(argv[argc-1])];
        CGImageDestinationRef output = CGImageDestinationCreateWithURL((__bridge CFURLRef)url,CFSTR("public.jpeg"),1,NULL);
        CGImageRef image = CGBitmapContextCreateImage(atlas);
        CGContextRelease(atlas);
        if (!output || !image) return 1;
        NSDictionary *options = @{(__bridge NSString *)kCGImageDestinationLossyCompressionQuality:@0.94};
        CGImageDestinationAddImage(output,image,(__bridge CFDictionaryRef)options);
        BOOL ok = CGImageDestinationFinalize(output);
        CGImageRelease(image);
        CFRelease(output);
        return ok ? 0 : 1;
    }
}
