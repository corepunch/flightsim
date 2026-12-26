#import "LCBuilding.h"
#import "../scene-kit/LCScene.h"
#import "../../mesh/Mesh.h"
#include <assert.h>
#include <stdlib.h>
#import <ImageIO/ImageIO.h>

static NSUInteger MasonryDetachedCount;

// Some standalone preview geometry still uses its legacy uint32 builder;
// the shared City/Buildings SceneKit adapter uses lossless uint16 whenever
// its complete source fits. Inspect exact triangle addresses with the same
// neutral reader for either path. CompactMeshReview separately asserts the
// precise chosen width for every native City group and the uint32 boundary.
static uint32_t TriangleIndex(SCNGeometryElement *element, NSUInteger index, NSUInteger vertexCount) {
    assert(element.primitiveType==SCNGeometryPrimitiveTypeTriangles);
    assert(element.bytesPerIndex==2 || element.bytesPerIndex==4);
    assert(element.bytesPerIndex!=2 || vertexCount<=(NSUInteger)UINT16_MAX+1);
    assert(element.data.length==(NSUInteger)element.primitiveCount*3*(NSUInteger)element.bytesPerIndex);
    uint32_t value=UINT32_MAX;
    assert(MeshReadIndex(element,index,&value) && value<vertexCount);
    return value;
}

/// Inspect the actual triangles, including any printed door remaining in the photo.
static BOOL Covers(SCNGeometry *mesh, SCNMaterial *material, float x, float y) {
    SCNGeometrySource *positions = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    for (NSInteger i=0; i<mesh.geometryElementCount; i++) {
        if (material && mesh.materials[i] != material) continue;
        SCNGeometryElement *face = [mesh geometryElementAtIndex:i];
        assert(face.primitiveType == SCNGeometryPrimitiveTypeTriangles);
        for (NSInteger j=0; j<face.primitiveCount; ++j) {
            float l = INFINITY, r = -INFINITY, b = INFINITY, t = -INFINITY;
            for (int k=0; k<3; k++) {
                const float *p = positions.data.bytes + positions.dataOffset + positions.dataStride * TriangleIndex(face,3*j+k,positions.vectorCount);
                l = fminf(l,p[0]); r = fmaxf(r,p[0]);
                b = fminf(b,p[1]); t = fmaxf(t,p[1]);
            }
            // All tested panels are rectangular in the XY projection.
            if (l<x && x<r && b<y && y<t) return YES;
        }
    }
    return NO;
}

// Photos consumed by scene materials are pixel rasters, not point-sized UI
// images whose backing representation can scale with the display.
static CGImageRef RequirePhotoRaster(SCNMaterial *material) {
    id contents=material.diffuse.contents;
    assert(contents && ![contents isKindOfClass:NSImage.class] &&
           CFGetTypeID((__bridge CFTypeRef)contents)==CGImageGetTypeID());
    CGImageRef image=(__bridge CGImageRef)contents;
    assert(CGImageGetWidth(image)>0 && CGImageGetHeight(image)>0);
    assert(material.diffuse.mipFilter==SCNFilterModeLinear);
    assert(material.diffuse.minificationFilter==SCNFilterModeLinear);
    assert(material.diffuse.magnificationFilter==SCNFilterModeLinear);
    assert([material.lightingModelName isEqual:SCNLightingModelLambert] && material.locksAmbientWithDiffuse);
    assert([material.multiply.contents isEqual:[LCColor colorWithRed:.94 green:.92 blue:.87 alpha:1]]);
    return image;
}

// Compare actual full-resolution color-managed pixels, not CGImage padding
// layout: native opaque JPEG and its oriented thumbnail may put the unused
// byte at opposite ends of each pixel without changing any rendered color.
static NSData *PhotoPixels(CGImageRef image) {
    size_t w=CGImageGetWidth(image),h=CGImageGetHeight(image),stride=w*4;
    assert(w && h && w<=1024 && h<=1024);
    NSMutableData *bytes=[NSMutableData dataWithLength:h*stride];
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx=CGBitmapContextCreate(bytes.mutableBytes,w,h,8,stride,space,
                                         (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);assert(ctx);
    CGContextSetInterpolationQuality(ctx,kCGInterpolationNone);
    CGContextTranslateCTM(ctx,0,h);CGContextScaleCTM(ctx,1,-1);
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);CGContextRelease(ctx);
    return bytes;
}
static void CheckMasonryPixels(NSString *path,NSString *name,CGRect box) {
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],NULL);
    assert(source);
    CGImageRef full=CGImageSourceCreateImageAtIndex(source,0,NULL);CFRelease(source);assert(full);
    CGImageRef reference=CGImageCreateWithImageInRect(full,box);assert(reference);
    const char *key="CITY_DETACHED_MASONRY";
    const char *previous=getenv(key);
    NSString *saved=previous ? [NSString stringWithUTF8String:previous] : nil;
    unsetenv(key);
    SCNMaterial *legacy=LCMasonrySwatch(path,name,box);
    setenv(key,"1",1);
    SCNMaterial *material=LCMasonrySwatch(path,name,box);
    if(saved)setenv(key,saved.UTF8String,1);
    else unsetenv(key);
    CGImageRef actual=RequirePhotoRaster(material);
    NSData *expected=PhotoPixels(reference);
    for(SCNMaterial *candidate in @[legacy,material]) {
        CGImageRef image=RequirePhotoRaster(candidate);
        assert(CGImageGetWidth(image)==CGImageGetWidth(reference) && CGImageGetHeight(image)==CGImageGetHeight(reference));
        assert([PhotoPixels(image) isEqualToData:expected]);
    }
    CGColorSpaceRef colorSpace=CGImageGetColorSpace(reference);
    CFStringRef spaceName=colorSpace?CGColorSpaceCopyName(colorSpace):NULL;
    CGImageAlphaInfo alpha=CGImageGetAlphaInfo(reference);
    BOOL opaque=alpha==kCGImageAlphaNone || alpha==kCGImageAlphaNoneSkipFirst || alpha==kCGImageAlphaNoneSkipLast;
    BOOL eligible=spaceName && CFEqual(spaceName,kCGColorSpaceSRGB) && CGImageGetBitsPerComponent(reference)==8 &&
        (CGImageGetBitsPerPixel(reference)==24 || CGImageGetBitsPerPixel(reference)==32) && opaque &&
        CGRectEqualToRect(box,CGRectIntegral(box));
    if(spaceName)CFRelease(spaceName);
    if(eligible){assert(CGImageGetBytesPerRow(actual)==CGImageGetWidth(actual)*4);MasonryDetachedCount++;}
    CGImageRelease(reference);CGImageRelease(full);
}
static LCColor *PhotoAverageReference(CGImageRef image) {
    unsigned char px[16*16*4]={0};
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(px,16,16,8,16*4,space,
                                         (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);assert(ctx);
    CGContextDrawImage(ctx,CGRectMake(0,0,16,16),image);CGContextRelease(ctx);
    unsigned long r=0,g=0,b=0;
    for(int i=0;i<16*16;++i){r+=px[i*4];g+=px[i*4+1];b+=px[i*4+2];}
    float d=16*16*255.f;
    return [LCColor colorWithRed:r/d green:g/d blue:b/d alpha:1];
}
static void CheckMaterialOnlyRaster(LCPhotoRecord *record, LCTexture *legacy, CGImageRef authored) {
    SCNMaterial *old=legacy.material,*material=[LCTexture materialForRecord:record];
    CGImageRef image=RequirePhotoRaster(old),direct=RequirePhotoRaster(material);
    assert(CGImageGetWidth(direct)==CGImageGetWidth(image) && CGImageGetHeight(direct)==CGImageGetHeight(image));
    NSData *pixels=PhotoPixels(image);
    assert([pixels isEqualToData:PhotoPixels(direct)]);
    assert(material.diffuse.wrapS==old.diffuse.wrapS && material.diffuse.wrapT==old.diffuse.wrapT);
    assert(SCNMatrix4EqualToMatrix4(material.diffuse.contentsTransform,old.diffuse.contentsTransform));
    assert(material.doubleSided==old.doubleSided);
    // The full-resolution direct JPEG may downsample differently in Quartz.
    // The legacy color getter must still use its historical thumbnail, except
    // when the same established black-corner backdrop repair changed pixels.
    CGImageRef averageSource=[pixels isEqualToData:PhotoPixels(authored)]?authored:image;
    LCColor *average=legacy.averageColor;
    assert([average isEqual:PhotoAverageReference(averageSource)]);
    old.diffuse.contents=[LCColor magentaColor];
    assert([legacy.averageColor isEqual:average]);
}
static LCPhotoRecord *PhotoFixture(NSString *directory,NSString *name,size_t w,size_t h,
                                  NSInteger orientation,BOOL transparent,NSInteger lightCorner,BOOL jpeg) {
    NSMutableData *bytes=[NSMutableData dataWithLength:w*h*4];uint8_t *p=bytes.mutableBytes;
    for(size_t y=0;y<h;++y)for(size_t x=0;x<w;++x){
        BOOL edge=(x<3||x>=w-3)&&(y<3||y>=h-3);size_t i=(y*w+x)*4;
        NSInteger corner=(x>=w-3?1:0)+(y>=h-3?2:0);
        if(!edge){p[i]=156;p[i+1]=132;p[i+2]=98;p[i+3]=255;}
        else if(corner==lightCorner){p[i]=19;p[i+1]=19;p[i+2]=19;p[i+3]=255;}
        else p[i+3]=transparent?0:255;
    }
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGDataProviderRef provider=CGDataProviderCreateWithCFData((__bridge CFDataRef)bytes);
    CGImageRef image=CGImageCreate(w,h,8,32,w*4,space,
        (CGBitmapInfo)(kCGImageAlphaPremultipliedLast|kCGBitmapByteOrder32Big),provider,NULL,NO,kCGRenderingIntentDefault);
    assert(image);CGDataProviderRelease(provider);CGColorSpaceRelease(space);
    NSString *file=[name stringByAppendingPathExtension:jpeg?@"jpg":@"png"];
    NSURL *url=[NSURL fileURLWithPath:[directory stringByAppendingPathComponent:file]];
    CGImageDestinationRef dest=CGImageDestinationCreateWithURL((__bridge CFURLRef)url,
        jpeg?CFSTR("public.jpeg"):CFSTR("public.png"),1,NULL);assert(dest);
    NSDictionary *options=@{(__bridge NSString*)kCGImagePropertyOrientation:@(orientation),
                            (__bridge NSString*)kCGImageDestinationLossyCompressionQuality:@1.0};
    CGImageDestinationAddImage(dest,image,(__bridge CFDictionaryRef)options);
    assert(CGImageDestinationFinalize(dest));CFRelease(dest);CGImageRelease(image);
    return [[LCPhotoRecord alloc] initWithEntry:@{@"file":file,@"role":@"upper",@"rows":@1} directory:directory];
}
static CGImageRef PhotoReferenceThumbnail(LCPhotoRecord *record) {
    CGImageSourceRef source=CGImageSourceCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:record.path],NULL);
    assert(source);
    NSDictionary *options=@{(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize:@1024,
      (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways:@YES,
      (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform:@YES};
    CGImageRef authored=CGImageSourceCreateThumbnailAtIndex(source,0,(__bridge CFDictionaryRef)options);
    CFRelease(source);assert(authored);return authored;
}
// Only an unmodified wall may supply the raw pixel coordinates of a pier.
// Make the private fixture unavailable after the wall is loaded to catch
// a second ImageIO open, then compare against the ordinary standalone crop.
static void CheckLiveMasonrySource(NSString *directory) {
    for (LCPhotoSource *source in LCPhotoElevationCatalog()) @autoreleasepool {
        if (source.landmarkOnly) continue;
        LCPhotoRecord *record=source.record;
        BOOL original=NO;
        [LCTexture materialForRecord:record usesOriginal:&original];
        if (!original) continue;
        NSString *file=record.path.lastPathComponent;
        NSString *copy=[directory stringByAppendingPathComponent:file];
        NSFileManager *files=NSFileManager.defaultManager;
        assert([files copyItemAtPath:record.path toPath:copy error:NULL]);
        NSDictionary *entry=@{@"file":file,@"role":@"upper",@"floorStrips":record.floorStrips};
        LCPhotoRecord *fixture=[[LCPhotoRecord alloc] initWithEntry:entry directory:directory];
        LCPhotoSource *local=[LCPhotoSource new];
        [local setValue:fixture forKey:@"record"];
        SCNMaterial *wall=[local makeElevationMaterial];
        assert([files removeItemAtPath:copy error:NULL]);
        SCNMaterial *actual=local.masonryMaterial,*expected=source.masonryMaterial;
        assert([PhotoPixels(RequirePhotoRaster(actual)) isEqualToData:PhotoPixels(RequirePhotoRaster(expected))]);
        assert(wall.diffuse.contents && actual==local.masonryMaterial);
        return;
    }
    assert(0 && "Expected a directly usable elevation raster");
}

static void CheckMaterialOnlyFallbackFixtures(void) {
    NSString *directory=[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
    assert([NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSMutableArray *records=[NSMutableArray arrayWithArray:@[
        PhotoFixture(directory,@"dark-corners",48,32,1,NO,-1,NO),
        PhotoFixture(directory,@"clear-black-corners",48,32,1,YES,-1,NO),
        PhotoFixture(directory,@"rotated-jpeg",64,24,6,NO,-1,YES),
        PhotoFixture(directory,@"oversized",1100,24,1,NO,3,NO),
        PhotoFixture(directory,@"tiny",4,4,1,NO,-1,NO),
        PhotoFixture(directory,@"upright-jpeg",40,60,1,NO,0,YES)]];
    for(NSInteger corner=0;corner<4;++corner)
        [records addObject:PhotoFixture(directory,[NSString stringWithFormat:@"light-corner-%ld",(long)corner],48,32,1,NO,corner,NO)];
    for(LCPhotoRecord *record in records) @autoreleasepool {
        CGImageRef authored=PhotoReferenceThumbnail(record);
        if([record.name isEqual:@"rotated-jpeg"])assert(CGImageGetWidth(authored)==24 && CGImageGetHeight(authored)==64);
        if([record.name isEqual:@"oversized"])assert(CGImageGetWidth(authored)==1024);
        LCTexture *legacy=[[LCTexture alloc] initWithRecord:record];
        CheckMaterialOnlyRaster(record,legacy,authored);CGImageRelease(authored);
        BOOL original=YES;
        [LCTexture materialForRecord:record usesOriginal:&original];
        if (![record.name isEqual:@"upright-jpeg"]) assert(!original);
    }
    LCPhotoRecord *missing=[[LCPhotoRecord alloc] initWithEntry:@{@"file":@"missing.jpg",@"role":@"upper"} directory:directory];
    LCTexture *legacy=[[LCTexture alloc] initWithRecord:missing];
    SCNMaterial *fallback=[LCTexture materialForRecord:missing];
    assert([fallback.diffuse.contents isEqual:legacy.material.diffuse.contents]);
    assert([fallback.lightingModelName isEqual:legacy.material.lightingModelName]);
    CheckLiveMasonrySource(directory);
    assert([NSFileManager.defaultManager removeItemAtPath:directory error:NULL]);
}

static void CheckTextureRasters(NSString *directory) {
    for (LCPhotoRecord *record in [LCPhotoRecord recordsInDirectory:directory]) {
        @autoreleasepool {
            LCTexture *texture=[[LCTexture alloc] initWithRecord:record];
            // Compare against the actual oriented source thumbnail dimensions;
            // the existing backdrop repair may change pixels, never dimensions.
            CGImageRef authored=PhotoReferenceThumbnail(record);
            CGImageRef image=RequirePhotoRaster(texture.material);
            assert(CGImageGetWidth(image)==CGImageGetWidth(authored) && CGImageGetHeight(image)==CGImageGetHeight(authored));
            BOOL repeat=record.role==LCTextureRoleWall || record.role==LCTextureRoleIndustrialSide;
            assert(texture.material.diffuse.wrapS==(repeat?SCNWrapModeRepeat:SCNWrapModeClamp));
            assert(texture.material.diffuse.wrapT==(repeat?SCNWrapModeRepeat:SCNWrapModeClamp));
            assert(SCNMatrix4EqualToMatrix4(texture.material.diffuse.contentsTransform,SCNMatrix4Identity));
            CheckMaterialOnlyRaster(record,texture,authored);CGImageRelease(authored);
        }
    }
    CheckMaterialOnlyFallbackFixtures();
    // Ground-course crops retain their authored pixel rectangle and metric
    // UV transform; the optional district library can be absent in a viewer.
    NSArray<SCNMaterial *> *ground=LCGroundSectionMaterials();
    NSData *district=[NSData dataWithContentsOfURL:LCBuildingTextureFile(@"district-art.json")];
    NSDictionary *art=district?[NSJSONSerialization JSONObjectWithData:district options:0 error:NULL]:@{};
    NSUInteger groundCount=0;
    for (NSDictionary *section in art[@"groundSectionsMetres"]) {
        NSDictionary *swatches=section[@"masonryPx"];
        for (NSString *name in swatches) {
            NSArray *r=swatches[name];NSDictionary *fit=LCFittedFacades()[LCFacadeNamed(name)];
            NSString *materialName=[fit[@"name"] stringByAppendingString:@".masonry"];
            SCNMaterial *material=nil;
            for (SCNMaterial *candidate in ground) if ([candidate.name isEqual:materialName]) { material=candidate;break; }
            assert(material);CGImageRef image=RequirePhotoRaster(material);
            size_t w=[r[2] integerValue]-[r[0] integerValue],h=[r[3] integerValue]-[r[1] integerValue];
            assert(CGImageGetWidth(image)==w && CGImageGetHeight(image)==h);
            CheckMasonryPixels(LCBuildingTextureFile([fit[@"name"] stringByAppendingString:@".jpg"]).path,
                fit[@"name"],CGRectMake([r[0] doubleValue],[r[1] doubleValue],w,h));
            float pixelsPerMetre=[fit[@"size"][1] floatValue]/(4.f*[fit[@"rows"] floatValue]);
            assert(SCNMatrix4EqualToMatrix4(material.diffuse.contentsTransform,SCNMatrix4MakeScale(pixelsPerMetre/(CGFloat)w,pixelsPerMetre/(CGFloat)h,1)));
            assert(material.diffuse.wrapS==SCNWrapModeRepeat && material.diffuse.wrapT==SCNWrapModeRepeat);
            groundCount++;
        }
    }
    assert(groundCount==ground.count);
    for (LCPhotoSource *source in LCPhotoElevationCatalog()) {
        NSArray *r=source.record.floorStrips.firstObject[@"masonryPx"];
        NSArray *raster=source.record.floorStrips.firstObject[@"masonryRasterPx"] ?: r;
        // The catalog caches swatches weakly. Hold the owner while using its borrowed image.
        SCNMaterial *swatch=source.masonryMaterial;
        CGImageRef image=RequirePhotoRaster(swatch);
        assert(CGImageGetWidth(image)==(size_t)([raster[2] integerValue]-[raster[0] integerValue]));
        assert(CGImageGetHeight(image)==(size_t)([raster[3] integerValue]-[raster[1] integerValue]));
        CGRect box=CGRectMake([raster[0] doubleValue],[raster[1] doubleValue],
            [raster[2] doubleValue]-[raster[0] doubleValue],[raster[3] doubleValue]-[raster[1] doubleValue]);
        CheckMasonryPixels(source.record.path,source.record.name,box);
        assert(swatch.diffuse.wrapS==SCNWrapModeRepeat && swatch.diffuse.wrapT==SCNWrapModeRepeat);
        assert(SCNMatrix4EqualToMatrix4(swatch.diffuse.contentsTransform,SCNMatrix4Identity));
    }
    // At least one real sRGB/opaque catalog crop must have the tight row
    // stride, so this pixel-equivalence check cannot pass via legacy fallback
    // for every input.
    assert(MasonryDetachedCount>0);
}

static void CheckDistrict(LCTextureCatalog *catalog, LCPalette *palette, NSSet *streetPhotos,
                          float width, int floors, NSString *style, NSString *use, uint32_t seed, BOOL side) {
    float height = floors * 3.45f;
    NSString *caption = nil;
    SCNNode *root = LCSceneDistrict(width,floors,height,style,use,seed,side,catalog,palette,&caption);
    assert(root && caption.length);
    SCNNode *building = root.childNodes.firstObject;
    SCNGeometry *shell = [building childNodeWithName:@"shell" recursively:NO].geometry;
    SCNGeometry *features = [building childNodeWithName:@"features" recursively:NO].geometry;
    assert(shell && features && [building childNodeWithName:@"trim" recursively:NO].geometry);
    SCNGeometrySource *pos = [shell geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    SCNGeometrySource *colors = [shell geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    NSUInteger roof = [shell.materials indexOfObjectIdenticalTo:palette.tar];
    assert(roof != NSNotFound && colors.componentsPerVector == 4);
    assert([palette.tar.diffuse.contents isKindOfClass:NSImage.class]);
    SCNGeometryElement *deck = [shell geometryElementAtIndex:roof];
    assert(deck.primitiveCount == 2);
    for (int i=0; i<6; i++) {
        const float *v = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(deck,i,pos.vectorCount);
        const float *c = colors.data.bytes + colors.dataOffset + colors.dataStride*TriangleIndex(deck,i,colors.vectorCount);
        assert(fabsf(v[1]-height)<0.001f && c[3]==1);
    }
    BOOL raised = NO;
    for (SCNNode *node in building.childNodes) if (node.position.y>height) raised = YES;
    assert(raised);
    // Both returns and the rear use the same blind finish from grade to roof.
    float low[] = {INFINITY,INFINITY,INFINITY}, high[] = {-INFINITY,-INFINITY,-INFINITY};
    SCNMaterial *masonry = nil;
    for (NSInteger i=0; i<shell.geometryElementCount; i++) {
        SCNGeometryElement *element = [shell geometryElementAtIndex:i];
        for (NSInteger j=0; j<element.primitiveCount; j++) {
            const float *a = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,3*j,pos.vectorCount);
            const float *b = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,3*j+1,pos.vectorCount);
            const float *c = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,3*j+2,pos.vectorCount);
            if (a[1]==b[1] && a[1]==c[1]) continue;
            int face = -1;
            if (fabsf(a[0]-b[0])<.001f && fabsf(a[0]-c[0])<.001f &&
                fabsf(fabsf(a[0])-width/2)<.001f) face = a[0]<0 ? 0 : 1;
            if (fabsf(a[2]-b[2])<.001f && fabsf(a[2]-c[2])<.001f && a[2]<-1) face = 2;
            if (face<0) continue;
            if (!masonry) masonry = shell.materials[i];
            assert(shell.materials[i] == masonry && ![streetPhotos containsObject:masonry]);
            low[face] = fminf(low[face],fminf(a[1],fminf(b[1],c[1])));
            high[face] = fmaxf(high[face],fmaxf(a[1],fmaxf(b[1],c[1])));
        }
    }
    for (int face=0; face<3; face++) assert(low[face]==0 && fabsf(high[face]-height)<.001f);
    // The survey uses the same complete street photographs and raised marquees as the game.
    SCNGeometrySource *uv = [shell geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    NSUInteger bays = 0;
    float projection = 0;
    for (NSInteger i=0; i<shell.geometryElementCount; i++) {
        SCNMaterial *material = shell.materials[i];
        if (![streetPhotos containsObject:material]) continue;
        RequirePhotoRaster(material);
        SCNGeometryElement *element = [shell geometryElementAtIndex:i];
        for (NSInteger j=0; j<3*element.primitiveCount; j++) {
            const float *v = pos.data.bytes + pos.dataOffset + pos.dataStride*TriangleIndex(element,j,pos.vectorCount);
            const float *tex = uv.data.bytes + uv.dataOffset + uv.dataStride*TriangleIndex(element,j,uv.vectorCount);
            projection = fmaxf(projection,v[2]);
            assert(v[1]>=0 && v[1]<height/floors+1.26f && v[2]>0);
            for (int axis=0; axis<2; axis++)
                assert(fminf(fabsf(tex[axis]),fabsf(tex[axis]-1))<.0001f);
        }
        bays += element.primitiveCount/2;
    }
    assert(bays >= (width<20 ? 3 : 4) && projection>0 && projection<1);
    SCNGeometrySource *boardPositions = [features geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    NSUInteger signs = 0;
    for (NSInteger i=0; i<features.geometryElementCount; i++) {
        SCNMaterial *material = features.materials[i];
        if (![streetPhotos containsObject:material]) continue;
        assert([shell.materials containsObject:material]);
        SCNGeometryElement *boards = [features geometryElementAtIndex:i];
        signs += boards.primitiveCount/2;
        for (NSInteger j=0; j<3*boards.primitiveCount; j++) {
            const float *point = boardPositions.data.bytes + boardPositions.dataOffset + boardPositions.dataStride*TriangleIndex(boards,j,boardPositions.vectorCount);
            assert(point[2]>projection);
        }
    }
    assert(signs && ![[features.materials valueForKey:@"name"] containsObject:@"shop-signs.jpg"]);
    assert(![[features.materials valueForKey:@"name"] containsObject:@"hotel-fascias.jpg"]);
    SCNVector3 facing = [building convertVector:SCNVector3Make(0,0,1) toNode:root];
    assert(side ? facing.z>0.99f : facing.z< -0.99f);
}

int main(int argc, const char **argv) {
    @autoreleasepool {
        assert(argc == 2);
        LCSetBuildingTextureDirectory([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        CheckTextureRasters(@(argv[1]));
        LCTextureCatalog *catalog = [LCTextureCatalog catalogFromDirectory:@(argv[1])];
        assert([catalog.summary containsString:@"service 1"]);
        for (NSDictionary *bay in LCArchitectureCatalog()[@"bays"]) assert([catalog textureNamed:bay[@"name"]]);
        LCPalette *palette = [LCPalette new];
        [palette loadSurfacesFromDirectory:@(argv[1])];
        for (NSString *shop in @[@"soap", @"radio"]) {
            LCBuildingSpec *spec = [LCBuildingSpec spec];
            spec.shop = shop;
            SCNMaterial *photo = [catalog textureNamed:shop].material;
            assert(photo);
            LCBuilding *original = [LCBuilding buildingWithSpec:spec catalog:catalog palette:palette];
            SCNGeometry *wall = [original.node childNodeWithName:@"shell" recursively:YES].geometry;
            SCNGeometry *bays = [original.node childNodeWithName:@"features" recursively:YES].geometry;
            // Complete shop bays keep the street photo on the wall.
            for (float x=-4; x<=4; x+=4) {
                assert(Covers(wall,photo,x,1) && !Covers(bays,photo,x,1));
            }
            spec.doors = @[[LCDoorSpec doorAtX:-4]];
            spec.hasGarage = YES;
            spec.garageX = 3;
            for (int floors=1; floors<=5; floors+=4) {
                spec.floors = floors;
                LCBuilding *block = [LCBuilding buildingWithSpec:spec catalog:catalog palette:palette];
                assert(fabsf(block.height-floors*spec.floorHeight)<0.001f);
                SCNNode *root = block.node;
                SCNGeometry *shell = [root childNodeWithName:@"shell" recursively:YES].geometry;
                SCNGeometry *features = [root childNodeWithName:@"features" recursively:YES].geometry;
                assert(Covers(shell,photo,-2,1));
                assert(!Covers(shell,photo,0,1));
                assert(Covers(features,photo,-4,1) && !Covers(features,photo,0,1));
                assert(!Covers(shell,photo,3,1) && !Covers(features,photo,3,1));
                SCNNode *gate = [root childNodeWithName:@"garage-shutter" recursively:YES];
                assert(gate && !gate.hidden);
                [block setGarageOpen:1];
                assert(gate.hidden);
                [block setGarageOpen:0.5f];
                assert(!gate.hidden && fabsf([[gate.geometry valueForKey:@"gateLift"] floatValue]-1.35f)<0.001f);
            }
            spec.hasGarage = NO;
        }
        NSMutableSet *streetPhotos = [NSMutableSet set];
        for (NSDictionary *bay in LCArchitectureCatalog()[@"bays"]) {
            [streetPhotos addObject:[catalog textureNamed:bay[@"name"]].material];
        }
        CheckDistrict(catalog,palette,streetPhotos,18,6,@"modern",@"hotel",1,NO);
        CheckDistrict(catalog,palette,streetPhotos,39,9,@"tenement",@"retail",31415,YES);
        puts("PASS: one and five storeys, moved photo doors, clear bays, rolling shutters, opaque roofs and mapped storefront marquees.");
    }
}
