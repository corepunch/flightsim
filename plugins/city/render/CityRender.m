#import "CityRender.h"
#import <ImageIO/ImageIO.h>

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

CGImageRef LCCityImageAtURL(NSURL *url, NSUInteger tilePixels) {
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url,NULL);
    if (!source) return NULL;
    CGImageRef image;
    if (tilePixels) {
        NSDictionary *options = @{(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
                                  (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@(tilePixels)};
        image = CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
    } else {
        image = CGImageSourceCreateImageAtIndex(source,0,NULL);
    }
    CFRelease(source);
    return image;
}

id LCCityImage(NSArray<NSURL *> *roots, NSString *path, NSUInteger tilePixels) {
    for (NSURL *root in roots) {
        CGImageRef image = LCCityImageAtURL([root URLByAppendingPathComponent:path],tilePixels);
        if (image) return CFBridgingRelease(image);
    }
    [NSException raise:NSInternalInconsistencyException format:@"Missing required texture: %@",path];
    return nil;
}

void LCSurfaceTile(SCNMaterial *material, simd_float2 metresPerUV) {
    SCNMaterialProperty *map = material.diffuse;
    CGImageRef image = (__bridge CGImageRef)map.contents;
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
