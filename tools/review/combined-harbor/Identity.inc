// QA only; called after the final measured frame and the last process/device census.
// The blit and two decoded source references never enter the reported working set.
#import <ImageIO/ImageIO.h>
#import <CommonCrypto/CommonDigest.h>
static NSString *HQDigest(NSData *d) {
    unsigned char h[CC_SHA256_DIGEST_LENGTH]; CC_SHA256(d.bytes,(CC_LONG)d.length,h);
    NSMutableString *s=[NSMutableString new];for(unsigned i=0;i<sizeof(h);i++)[s appendFormat:@"%02x",h[i]];return s;
}
static NSData *HQReference(NSString *file) {
    NSURL *url=[NSURL fileURLWithPath:[@"games/harbor-district/data/maps/smena" stringByAppendingPathComponent:file]];
    CGImageSourceRef src=CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    ReviewRequire(src!=NULL,@"reference PNG/JPEG missing");CGImageRef img=CGImageSourceCreateImageAtIndex(src,0,NULL);CFRelease(src);
    const NSUInteger n=1024,step=4*n;ReviewRequire(img&&CGImageGetWidth(img)==n&&CGImageGetHeight(img)==n,@"source dimensions");
    NSMutableData *data=[NSMutableData dataWithLength:n*step];CGColorSpaceRef cs=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(data.mutableBytes,n,n,8,step,cs,kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    ReviewRequire(ctx!=NULL,@"normalized pixel context");CGContextSetBlendMode(ctx,kCGBlendModeCopy);CGContextDrawImage(ctx,CGRectMake(0,0,n,n),img);CGContextRelease(ctx);CGColorSpaceRelease(cs);CGImageRelease(img);return data;
}
static void HQIdentification(id<MTLDevice> d,NSString *folder) {
    @autoreleasepool {
        if(!HObserved)return;
        NSArray *names=@[@"landcover.png",@"radar.jpg"];
        NSArray<NSData *> *refs=@[HQReference(names[0]),HQReference(names[1])];
        NSMutableArray<id<MTLTexture>> *targets=[NSMutableArray new];
        @synchronized(HObserved) {
            for(id ob in HObserved.keyEnumerator.allObjects) {
                NSData *tag=[HObserved objectForKey:ob];if(tag.length!=sizeof(HCreateSite)||((HCreateSite*)tag.bytes)->kind!=1)continue;
                id<MTLTexture> t=ob;if(t.textureType!=MTLTextureType2D||t.width!=1024||t.height!=1024||t.parentTexture||t.buffer||t.heap||t.framebufferOnly||(t.usage&MTLTextureUsageRenderTarget))continue;
                if(t.pixelFormat==MTLPixelFormatRGBA8Unorm_sRGB||t.pixelFormat==MTLPixelFormatRGBA8Unorm||t.pixelFormat==MTLPixelFormatBGRA8Unorm||t.pixelFormat==MTLPixelFormatBGRA8Unorm_sRGB)[targets addObject:t];
            }
        }
        id<MTLCommandQueue> queue=d.newCommandQueue;
        const NSUInteger n=1024,step=n*4;
        id<MTLBuffer> staging=[d newBufferWithLength:n*step options:MTLResourceStorageModeShared];
        ReviewRequire(staging!=nil&&queue!=nil,@"create post-census readback");
        NSMutableArray *out=[NSMutableArray new];
        for(id<MTLTexture> t in targets)@autoreleasepool {
            id<MTLCommandBuffer> cb=queue.commandBuffer;id<MTLBlitCommandEncoder> blit=cb.blitCommandEncoder;
            [blit copyFromTexture:t sourceSlice:0 sourceLevel:0 sourceOrigin:MTLOriginMake(0,0,0) sourceSize:MTLSizeMake(n,n,1) toBuffer:staging destinationOffset:0 destinationBytesPerRow:step destinationBytesPerImage:n*step];
            [blit endEncoding];[cb commit];[cb waitUntilCompleted];ReviewRequire(cb.status==MTLCommandBufferStatusCompleted,@"live resource was not readable");
            uint8_t *p=staging.contents;BOOL bg=t.pixelFormat==MTLPixelFormatBGRA8Unorm||t.pixelFormat==MTLPixelFormatBGRA8Unorm_sRGB;
            if(bg)for(NSUInteger i=0;i<n*n;i++){uint8_t a=p[4*i];p[4*i]=p[4*i+2];p[4*i+2]=a;}
            NSData *pixels=[NSData dataWithBytesNoCopy:p length:n*step freeWhenDone:NO];
            NSMutableArray *matches=[NSMutableArray new];
            for(NSUInteger k=0;k<refs.count;k++){
                const uint8_t *src=refs[k].bytes;
                for(NSUInteger flip=0;flip<2;flip++){
                    uint64_t unequal=0,sum=0;int maximum=0;
                    for(NSUInteger y=0;y<n;y++) for(NSUInteger x=0;x<step;x++){
                        int q=abs((int)p[y*step+x]-(int)src[(flip?n-1-y:y)*step+x]);
                        unequal+=q!=0;sum+=q;maximum=MAX(q,maximum);
                    }
                    [matches addObject:@{@"source":names[k],@"flippedY":@(flip),@"differentChannels":@(unequal),@"absoluteErrorSum":@(sum),@"maxError":@(maximum),@"referenceSHA256":HQDigest(refs[k])}];
                }
            }
            [out addObject:@{@"width":@(t.width),@"format":@(t.pixelFormat),@"mips":@(t.mipmapLevelCount),@"allocatedBytes":@(t.allocatedSize),@"sha256":HQDigest(pixels),@"matches":matches}];
        }
        NSData *doc=[NSJSONSerialization dataWithJSONObject:out options:NSJSONWritingPrettyPrinted error:NULL];
        ReviewRequire([doc writeToFile:[folder stringByAppendingPathComponent:@"last-1024-identity.json"] atomically:YES],@"save honest post-census matches");
    }
}
