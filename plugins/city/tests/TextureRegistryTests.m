#import "../../city-authoring/render/CityRender.h"
#import <ImageIO/ImageIO.h>

static void WriteImage(NSURL *url,uint8_t red) {
    uint8_t bytes[32*16*4];
    for (size_t i=0;i<sizeof(bytes);i+=4) {
        bytes[i]=red;bytes[i+1]=60;bytes[i+2]=120;bytes[i+3]=255;
    }
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(bytes,32,16,8,32*4,space,
        kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big);
    CGColorSpaceRelease(space);
    NSCAssert(ctx,@"Fixture bitmap");
    CGImageRef image=CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    NSMutableData *png=[NSMutableData data];
    CGImageDestinationRef dest=CGImageDestinationCreateWithData((__bridge CFMutableDataRef)png,CFSTR("public.png"),1,NULL);
    NSCAssert(dest,@"Fixture PNG destination");
    CGImageDestinationAddImage(dest,image,NULL);
    NSCAssert(CGImageDestinationFinalize(dest),@"Fixture encoding");
    CFRelease(dest);CGImageRelease(image);
    NSCAssert([png writeToURL:url atomically:YES],@"Fixture file");
}

static void CheckMaterialDemand(void) {
    __block NSUInteger created=0,registered=0;
    LCMaterialSlots *palette=[[LCMaterialSlots alloc] initWithCount:400 resolve:^SCNMaterial *(NSArray *slots,NSUInteger slot) {
        created++;
        return LCCityMaterial(0xffffff,NO);
    }];
    palette.canonicalSlot=^NSUInteger(NSUInteger slot){return slot==8 ? 7 : slot;};
    palette.didResolve=^(SCNMaterial *material) { registered++; };
    NSCAssert(palette.count==400 && !created,@"Sizing the catalog must not resolve slots");
    __weak SCNMaterial *retired;
    @autoreleasepool {
        SCNMaterial *wall=palette[8];
        retired=wall;
        NSCAssert(wall==palette[7] && wall==palette[8] && created==1 && registered==1,@"Aliases share one live finish");
        NSCAssert(palette[12]!=wall && created==2,@"Unrelated slots stay independent");
    }
    [SCNTransaction flush];
    NSCAssert(!retired,@"A palette must not own retired draws");
    NSCAssert(palette[7] && created==3,@"An evicted finish can be requested again");
}

int main(void) {
    @autoreleasepool {
        CheckMaterialDemand();
        NSURL *temp=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                     URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSCAssert([NSFileManager.defaultManager createDirectoryAtURL:temp withIntermediateDirectories:YES attributes:nil error:NULL],@"Fixture folder");
        NSURL *path=[temp URLByAppendingPathComponent:@"photo.png"],*other=[temp URLByAppendingPathComponent:@"other.png"];
        WriteImage(path,12);WriteImage(other,240);
        @autoreleasepool {
            CGImageRef a=LCCityImageAtURL(path,0),b=LCCityImageAtURL(path,0),small=LCCityImageAtURL(path,8),
                repeatedSmall=LCCityImageAtURL(path,8),different=LCCityImageAtURL(other,0);
            NSCAssert(a && b && small && different,@"Read source and variants");
            NSCAssert(a==b && small==repeatedSmall && a!=small && a!=different,@"One registration per source identity/variant");
            NSCAssert(CGImageGetWidth(a)==32 && CGImageGetWidth(small)==8 && CGImageGetHeight(small)==4,@"Preserve requested decode dimensions");
            for (NSUInteger cap=32;cap<=64;cap+=32) {
                CGImageRef direct=LCCityImageAtURL(path,cap);
                NSCAssert(direct && CGImageGetWidth(direct)==32 && CGImageGetHeight(direct)==16,@"Do not expand a fitting source");
                CFDataRef original=CGDataProviderCopyData(CGImageGetDataProvider(a));
                CFDataRef actual=CGDataProviderCopyData(CGImageGetDataProvider(direct));
                NSCAssert(CFEqual(original,actual),@"Unexpected change to native source pixels");
                CFRelease(original);CFRelease(actual);CGImageRelease(direct);
            }
            SCNMaterial *first=[SCNMaterial material],*second=[SCNMaterial material];
            first.diffuse.contents=(__bridge id)a;second.diffuse.contents=(__bridge id)b;
            first.diffuse.wrapT=SCNWrapModeRepeat;second.diffuse.wrapT=SCNWrapModeClamp;
            first.diffuse.intensity=.7;
            NSCAssert(first.diffuse.contents==second.diffuse.contents && first.diffuse.wrapT!=second.diffuse.wrapT &&
                first.diffuse.intensity!=second.diffuse.intensity,@"Raster shared; sampler and material state independent");
            // Atomic artist replacement creates a new generation even at the
            // same path, while the existing material continues to own old art.
            WriteImage(path,240);
            CGImageRef newImage=LCCityImageAtURL(path,0);
            NSCAssert(newImage && newImage!=a && first.diffuse.contents==(__bridge id)a,@"No stale image or cross-material mutation");
            CFDataRef fresh=CGDataProviderCopyData(CGImageGetDataProvider(newImage)),
                old=CGDataProviderCopyData(CGImageGetDataProvider(a)),
                expected=CGDataProviderCopyData(CGImageGetDataProvider(different));
            NSCAssert(CFEqual(fresh,expected) && !CFEqual(fresh,old),@"Actual replaced raster pixels differ");
            CFRelease(fresh);CFRelease(old);CFRelease(expected);
            CGImageRelease(a);CGImageRelease(b);CGImageRelease(small);CGImageRelease(repeatedSmall);
            CGImageRelease(different);CGImageRelease(newImage);
        }
        // SceneKit may still have its own render-cache ownership of prior
        // material contents. A never-attached fresh variant isolates the
        // registry's ownership from those framework caches.
        __weak id expired;
        @autoreleasepool {
            CGImageRef unused=LCCityImageAtURL(other,7);
            NSCAssert(unused,@"Fresh unused variant");
            expired=(__bridge id)unused;
            CGImageRelease(unused);
        }
        NSCAssert(expired==nil,@"Registry must not own an abandoned raster");
        // Exercise compaction past its bounded trigger with active and
        // retired entries. The retained payload must remain registered.
        CGImageRef pinned=LCCityImageAtURL(other,0);
        for (NSUInteger size=64;size<136;++size) @autoreleasepool {
            CGImageRef disposable=LCCityImageAtURL(other,size);
            NSCAssert(disposable,@"Decode distinct registered variant");
            CGImageRelease(disposable);
        }
        CGImageRef same=LCCityImageAtURL(other,0);
        NSCAssert(pinned==same,@"Compaction preserves live registrations");
        CGImageRelease(pinned);CGImageRelease(same);
        // Missing files still return nil; a fresh valid generation can register.
        NSCAssert(LCCityImageAtURL([temp URLByAppendingPathComponent:@"missing.png"],0)==NULL,@"No invented asset");
        NSCAssert([NSFileManager.defaultManager removeItemAtURL:temp error:NULL],@"Remove only generated fixtures");
        puts("PASS: city texture source and decode-variant identity, independent materials, artist replacement, and weak residency");
    }
}
