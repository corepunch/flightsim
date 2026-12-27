#import "CityRender.h"
#import "../../../sources/render/ReviewModels.h"
#import <ImageIO/ImageIO.h>
#import <sys/stat.h>

float HCityConfigureView(NSDictionary *presentation) {
    static float metres;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        id configured=presentation[@"cityViewMetres"];
        float fallback=[configured isKindOfClass:NSNumber.class] ? [configured floatValue] : 525;
        float requested=[NSProcessInfo.processInfo.environment[@"CITY_VIEW_METRES"] floatValue];
        if(!isfinite(requested) || requested<96)requested=fallback;
        metres=isfinite(requested) && requested>=96 ? fminf(525,requested) : 525;
    });
    return metres;
}

float LCCityViewDistance(void) { return HCityConfigureView(nil); }

LCPaint *LCCityPaint(uint32_t rgb, CGFloat alpha) {
    return [LCPaint colorWithRed:((rgb >> 16) & 255)/255.0 green:((rgb >> 8) & 255)/255.0
                           blue:(rgb & 255)/255.0 alpha:alpha];
}

SCNMaterial *LCCityMaterial(uint32_t rgb, BOOL flat) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = flat ? SCNLightingModelConstant : SCNLightingModelLambert;
    material.diffuse.contents = LCCityPaint(rgb,1);
    material.specular.contents = LCCityPaint(0,1);
    return material;
}

static CGImageRef DecodeCityImage(NSURL *url, NSUInteger tilePixels) {
    CGImageRef image = NULL;
    @autoreleasepool {
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
        if (!source) return NULL;
        BOOL needsThumbnail=tilePixels>0;
        if (needsThumbnail) {
            NSDictionary *properties=(__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source,0,NULL);
            NSUInteger width=[properties[(__bridge NSString *)kCGImagePropertyPixelWidth] unsignedIntegerValue];
            NSUInteger height=[properties[(__bridge NSString *)kCGImagePropertyPixelHeight] unsignedIntegerValue];
            // A max-pixel thumbnail cannot improve an image already inside
            // the requested extent. Keep its original pixels and orientation.
            NSUInteger orientation=[properties[(__bridge NSString *)kCGImagePropertyOrientation] unsignedIntegerValue];
            needsThumbnail=!width || !height || orientation>1 || MAX(width,height)>tilePixels;
        }
        if (needsThumbnail) {
            NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                                      (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@(tilePixels)};
            image = CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
        } else {
            image = CGImageSourceCreateImageAtIndex(source,0,NULL);
        }
        CFRelease(source);
    }
    return image;
}

CGImageRef LCCityImageAtURL(NSURL *url, NSUInteger tilePixels) {
    // Match precisely one immutable decoded asset and requested variant.
    // The consumer owns the raster; this index does not keep abandoned
    // scene textures alive. Include file identity and both timestamps so
    // local art replacements cannot accidentally serve a stale image.
    struct stat identity;
    if (!url.fileURL || stat(url.fileSystemRepresentation,&identity)!=0)
        return DecodeCityImage(url,tilePixels);
    NSArray *key=@[@(identity.st_dev),@(identity.st_ino),@(identity.st_size),
                   @(identity.st_mtimespec.tv_sec),@(identity.st_mtimespec.tv_nsec),
                   @(identity.st_ctimespec.tv_sec),@(identity.st_ctimespec.tv_nsec),
                   @(tilePixels)];
    static NSMapTable<NSArray *,id> *images;
    static NSObject *imageLock;
    static NSUInteger insertions;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        imageLock=[NSObject new];
        images=[NSMapTable strongToWeakObjectsMapTable];
    });
    @synchronized(imageLock) {
        id found=[images objectForKey:key];
        if (found) return CGImageRetain((__bridge CGImageRef)found);
        CGImageRef image=DecodeCityImage(url,tilePixels);
        if (!image) return NULL;
        // A weak map can retain dead *keys* until rehashing. Compact on
        // bounded registration intervals, never holding dead asset data.
        if (++insertions==64) {
            NSMapTable *live=[NSMapTable strongToWeakObjectsMapTable];
            for (NSArray *registered in images) {
                id value=[images objectForKey:registered];
                if (value) [live setObject:value forKey:registered];
            }
            images=live;
            insertions=0;
        }
        [images setObject:(__bridge id)image forKey:key];
        return image;
    }
}

static id MaterialImage(NSArray<NSURL *> *roots, NSString *path, NSUInteger tilePixels) {
    // This convenience path binds ordinary material images; direct CGImage
    // callers keep their dimensions for land-cover sampling and image crops.
    if (HReviewSkip(HReviewTextures)) return HReviewWhitePixel();
    for (NSURL *root in roots) {
        CGImageRef image = LCCityImageAtURL([root URLByAppendingPathComponent:path],tilePixels);
        if (image) return CFBridgingRelease(image);
    }
    [NSException raise:NSInternalInconsistencyException format:@"Missing required texture: %@",path];
    return nil;
}

id LCCityImage(NSArray<NSURL *> *roots, NSString *path, NSUInteger tilePixels) {
    if(!tilePixels && LCCompactView(LCCityViewDistance()))tilePixels=256;
    return MaterialImage(roots,path,tilePixels);
}

// LCSurfaceTile derives physical repeat distances from source dimensions.
id LCCityTileSource(NSArray<NSURL *> *roots, NSString *path) {
    return MaterialImage(roots,path,0);
}

void LCSurfaceTile(SCNMaterial *material, simd_float2 metresPerUV) {
    SCNMaterialProperty *map = material.diffuse;
    CGImageRef image = (__bridge CGImageRef)map.contents;
    if (!image || !CGImageGetWidth(image) || !CGImageGetHeight(image)) return;
    map.wrapS = map.wrapT = SCNWrapModeRepeat;
    map.contentsTransform = SCNMatrix4MakeScale(metresPerUV.x*128/CGImageGetWidth(image),
                                                metresPerUV.y*128/CGImageGetHeight(image),1);
}

SCNGeometrySource *LCVertexAO(NSData *visibility) {
    NSUInteger count = visibility.length;
    NSMutableData *colors = [NSMutableData dataWithLength:count*sizeof(simd_float4)];
    simd_float4 *out = colors.mutableBytes;
    const uint8_t *in = visibility.bytes;
    for (NSUInteger i=0;i<count;++i) {
        float v = in[i]/255.f;
        out[i] = (simd_float4){v,v,v,1};
    }
    return [SCNGeometrySource geometrySourceWithData:colors semantic:SCNGeometrySourceSemanticColor
                                        vectorCount:count floatComponents:YES componentsPerVector:4
                                  bytesPerComponent:4 dataOffset:0 dataStride:sizeof(simd_float4)];
}

// A recipe may request another slot (glass → wall, marquee → shop).
// Pass the owner into the block to avoid a self-retain cycle.
@implementation LCMaterialSlots {
    NSUInteger _count;
    NSPointerArray *_live;
    LCMaterialRecipe _resolve;
}
- (instancetype)initWithCount:(NSUInteger)count resolve:(LCMaterialRecipe)resolve {
    if ((self=[super init])) {
        _count=count;
        _live=[NSPointerArray weakObjectsPointerArray];
        _live.count=count;
        _resolve=[resolve copy];
    }
    return self;
}
- (NSUInteger)count { return _count; }
- (SCNMaterial *)objectAtIndex:(NSUInteger)index {
    if (index>=_count) [NSException raise:NSRangeException format:@"City material %lu out of range",(unsigned long)index];
    SCNMaterial *material=(__bridge id)[_live pointerAtIndex:index];
    if (!material) @autoreleasepool {
        NSUInteger source=_canonicalSlot ? _canonicalSlot(index) : index;
        material=source==index ? _resolve(self,index) : self[source];
        NSCAssert(material,@"Missing city material at %lu",(unsigned long)index);
        [_live replacePointerAtIndex:index withPointer:(__bridge void *)material];
        if (source==index && _didResolve) _didResolve(material);
    }
    return material;
}
@end
