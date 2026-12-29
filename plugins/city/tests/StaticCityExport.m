#import "Review.h"
#import "static/StaticCity.h"
#import "../../mesh/MeshPickableAttributes.h"
#import "../../sky/render/SkyRender.h"
#include <math.h>
#include <string.h>
#include <unistd.h>

static FILE *output;
static NSMutableArray *images;
static NSMapTable *textureIDs;
static NSUInteger meshCount, unsupportedSources, unsupportedElements, missingMaterials, textureErrors;
static NSMutableDictionary<NSString *, NSNumber *> *unsupportedTextureTypes;
static NSMutableSet<NSString *> *unresolvedMaterialNames;
static NSUInteger maxTextureWidth, maxTextureHeight;
static uint64_t textureBytes;

static BOOL Write(const void *bytes, size_t count) {
    if (!count) return YES;
    if (fwrite(bytes, 1, count, output) == count) return YES;
    perror("city.bin write");
    return NO;
}

static BOOL ReadVector(SCNGeometry *geometry, SCNGeometrySource *source,
                       NSUInteger index, float *result, NSUInteger count) {
    NSUInteger length = 0;
    const uint8_t *bytes = MeshAttributeBytes(geometry, source, &length);
    if (!bytes || index >= source.vectorCount || source.componentsPerVector < count ||
        source.bytesPerComponent == 0) return NO;
    NSUInteger end = source.dataOffset + index * source.dataStride +
                     count * source.bytesPerComponent;
    if (end > length) return NO;
    bytes += source.dataOffset + index * source.dataStride;
    for (NSUInteger i = 0; i < count; ++i) {
        if (source.floatComponents && source.bytesPerComponent == sizeof(float)) {
            memcpy(&result[i], bytes + i * sizeof(float), sizeof(float));
        } else if (source.floatComponents && source.bytesPerComponent == sizeof(__fp16)) {
            __fp16 value;
            memcpy(&value, bytes + i * sizeof(__fp16), sizeof(value));
            result[i] = value;
        } else if (!source.floatComponents && source.bytesPerComponent == 1) {
            if ([source.semantic isEqualToString:SCNGeometrySourceSemanticNormal])
                result[i] = ((const int8_t *)bytes)[i] / 127.f;
            else result[i] = bytes[i] / 255.f;
        } else {
            return NO;
        }
    }
    return YES;
}

static simd_float3 WorldPoint(simd_float4x4 transform, simd_float3 point) {
    simd_float4 result = simd_mul(transform, (simd_float4){point.x, point.y, point.z, 1});
    return (simd_float3){result.x, result.y, result.z};
}

static simd_float3 WorldNormal(simd_float4x4 transform, simd_float3 normal) {
    simd_float3x3 basis = {transform.columns[0].xyz, transform.columns[1].xyz,
                           transform.columns[2].xyz};
    simd_float3 value = simd_mul(simd_transpose(simd_inverse(basis)), normal);
    float length = simd_length(value);
    return isfinite(length) && length > 1e-8f ? value / length : (simd_float3){0, 1, 0};
}

// MARK: - Shared texture table
static id ImageFromContents(id contents) {
    if ([contents isKindOfClass:NSURL.class])
        return CFBridgingRelease(LCCityImageAtURL(contents,0));
    if ([contents isKindOfClass:NSData.class])
        contents = [[NSImage alloc] initWithData:contents];
    if ([contents isKindOfClass:NSImage.class])
        return (__bridge id)[contents CGImageForProposedRect:NULL context:nil hints:nil];
    if (contents && CFGetTypeID((__bridge CFTypeRef)contents) == CGImageGetTypeID()) return contents;
    return nil;
}

static uint32_t TextureID(SCNMaterialProperty *property, SCNMaterial *material) {
    id contents = property.contents;
    if (!contents || [contents isKindOfClass:NSColor.class]) return 0;
    id existing = [textureIDs objectForKey:contents];
    if (existing) return [existing unsignedIntValue];
    if ([contents conformsToProtocol:@protocol(MTLTexture)]) {
        id<MTLTexture> texture = contents;
        uint32_t codec = texture.pixelFormat == MTLPixelFormatBC1_RGBA_sRGB ? 1 :
                         texture.pixelFormat == MTLPixelFormatBC7_RGBAUnorm_sRGB ? 7 : UINT32_MAX;
        if (codec != UINT32_MAX && texture.width && texture.height &&
            texture.mipmapLevelCount == 1 + (NSUInteger)floor(log2(MAX(texture.width,texture.height)))) {
            NSDictionary *record = @{ @"texture": texture, @"width": @(texture.width),
                                      @"height": @(texture.height), @"codec": @(codec) };
            [images addObject:record];
            NSNumber *identifier = @(images.count);
            [textureIDs setObject:identifier forKey:contents];
            maxTextureWidth = MAX(maxTextureWidth, texture.width);
            maxTextureHeight = MAX(maxTextureHeight, texture.height);
            NSUInteger blockBytes = codec == 1 ? 8 : 16;
            NSUInteger w = texture.width, h = texture.height;
            for (NSUInteger level = 0; level < texture.mipmapLevelCount; ++level) {
                textureBytes += ((w + 3) / 4) * ((h + 3) / 4) * blockBytes;
                w = MAX(1, w / 2); h = MAX(1, h / 2);
            }
            return identifier.unsignedIntValue;
        }
    }
    id bitmap = ImageFromContents(contents);
    CGImageRef image = (__bridge CGImageRef)bitmap;
    if (!image) {
        textureErrors++;
        NSString *type = NSStringFromClass([contents class]);
        unsupportedTextureTypes[type] = @([unsupportedTextureTypes[type] unsignedIntegerValue] + 1);
        if (unresolvedMaterialNames.count < 24)
            [unresolvedMaterialNames addObject:[NSString stringWithFormat:@"%@:%@", type, material.name ?: @"(unnamed)"]];
        return 0;
    }
    size_t width = CGImageGetWidth(image), height = CGImageGetHeight(image);
    if (!width || !height || width > 16384 || height > 16384) { textureErrors++; return 0; }
    [images addObject:@{ @"image": bitmap, @"width": @(width), @"height": @(height), @"codec": @0 }];
    NSNumber *identifier = @(images.count);
    [textureIDs setObject:identifier forKey:contents];
    maxTextureWidth = MAX(maxTextureWidth, width);
    maxTextureHeight = MAX(maxTextureHeight, height);
    textureBytes += width * height * 4;
    return identifier.unsignedIntValue;
}

// MARK: - Street attributes and diffuse material binding
// WalkGeometry uses green/blue for verge distances and alpha for the
// along-street course. Bake the paver UV before quantizing the light.
static BOOL WalkUV(SCNGeometry *geometry, SCNGeometrySource *colors, SCVertex *vertices, uint32_t count) {
    SCNGeometrySource *uvs=[geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    for (NSUInteger i=0;i<MIN(geometry.materials.count,geometry.geometryElementCount);i++) {
        if (![geometry.materials[i].name isEqual:@"StreetBlock:sidewalk"]) continue;
        SCNGeometryElement *e=[geometry geometryElementAtIndex:i];
        NSData *data=e.data;
        if ((e.bytesPerIndex!=2 && e.bytesPerIndex!=4) || data.length<(size_t)e.primitiveCount*3*e.bytesPerIndex)
            return NO;
        for (NSInteger j=0;j<e.primitiveCount*3;j++) {
            uint32_t k=e.bytesPerIndex==2 ? ((const uint16_t *)data.bytes)[j] : ((const uint32_t *)data.bytes)[j];
            float c[4],uv[2];
            if (k>=count || !ReadVector(geometry,colors,k,c,4) || !ReadVector(geometry,uvs,k,uv,2)) return NO;
            vertices[k].uv[0]=c[3]/9.6f;
            vertices[k].uv[1]=uv[0];
        }
    }
    return YES;
}

static SCNMaterialProperty *Diffuse(SCNMaterial *material, SCGroup *group) {
    if ([material.name isEqual:@"StreetBlock:sidewalk"]) {
        group->flags |= SCMonochromeLight;
        return [material valueForKey:@"pavers"];
    }
    if ([material.name isEqual:@"StreetBlock:lawn"] || [material.name isEqual:@"Coast:land-cover"]) {
        group->flags |= SCLand;
        return [material valueForKey:@"grassMap"];
    }
    if ([material.name isEqual:@"StreetBlock:asphalt"]) group->flags |= SCMonochromeLight;
    return material.diffuse;
}

static BOOL ExportGeometry(SCNNode *node) {
    SCNGeometry *geometry = node.geometry;
    if (!geometry || node.hidden) return YES;
    SCNGeometrySource *positions = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    SCNGeometrySource *normals = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    SCNGeometrySource *uvs = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    SCNGeometrySource *colors = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject;
    if (!positions || !positions.floatComponents || positions.bytesPerComponent != 4 ||
        positions.componentsPerVector < 3) { unsupportedSources++; return YES; }

    uint32_t vertexCount = (uint32_t)positions.vectorCount;
    NSMutableData *vertexBytes = [NSMutableData dataWithLength:(NSUInteger)vertexCount * sizeof(SCVertex)];
    SCVertex *vertices = vertexBytes.mutableBytes;
    simd_float4x4 transform = node.simdWorldTransform;
    for (NSUInteger i = 0; i < vertexCount; ++i) {
        float p[3], n[3] = {0, 1, 0}, uv[2] = {0, 0};
        if (!ReadVector(geometry, positions, i, p, 3) ||
            (normals && !ReadVector(geometry, normals, i, n, 3)) ||
            (uvs && !ReadVector(geometry, uvs, i, uv, 2))) { unsupportedSources++; return YES; }
        simd_float3 position = WorldPoint(transform, (simd_float3){p[0], p[1], p[2]});
        simd_float3 normal = WorldNormal(transform, (simd_float3){n[0], n[1], n[2]});
        SCVertex *vertex = &vertices[i];
        vertex->position[0] = position.x; vertex->position[1] = position.y; vertex->position[2] = position.z;
        for (int j=0;j<3;j++) vertex->normal[j]=(int8_t)lrintf(127.f*normal[j]);
        vertex->uv[0] = uv[0]; vertex->uv[1] = uv[1]; memset(vertex->color, 255, sizeof(vertex->color));
        if (colors) {
            float c[4] = {1, 1, 1, 1};
            NSUInteger components = MIN((NSUInteger)4, colors.componentsPerVector);
            if (!ReadVector(geometry, colors, i, c, components)) { unsupportedSources++; return YES; }
            else for (NSUInteger k = 0; k < components; ++k)
                vertex->color[k] = (uint8_t)lrintf(fminf(1, fmaxf(0, c[k])) * 255);
        }
    }

    if (!WalkUV(geometry,colors,vertices,vertexCount)) return NO;
    SCMesh mesh = {.vertexCount = vertexCount};
    long meshOffset = ftell(output);
    if (meshOffset < 0 || !Write(&mesh, sizeof(mesh)) || !Write(vertexBytes.bytes, vertexBytes.length)) return NO;

    uint32_t groupCount = 0;
    NSUInteger materialIndex = 0;
    for (SCNGeometryElement *element in geometry.geometryElements) {
        if (element.primitiveType != SCNGeometryPrimitiveTypeTriangles) {
            unsupportedElements++; materialIndex++; continue;
        }
        uint32_t width = (uint32_t)element.bytesPerIndex;
        uint64_t indexCount64 = (uint64_t)element.primitiveCount * 3;
        if ((width != 2 && width != 4) || indexCount64 > UINT32_MAX ||
            indexCount64 * width > element.data.length) {
            unsupportedElements++; materialIndex++; continue;
        }
        SCGroup group = {0};
        group.indexCount = (uint32_t)indexCount64; group.indexWidth = width;
        SCNMaterial *material = materialIndex < geometry.materials.count ? geometry.materials[materialIndex] : nil;
        materialIndex++;
        if (material) {
            NSColor *color = material.diffuse.contents;
            if (![color isKindOfClass:NSColor.class]) color = NSColor.whiteColor;
            color = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: NSColor.whiteColor;
            CGFloat r, g, b, a;
            [color getRed:&r green:&g blue:&b alpha:&a];
            group.tint[0] = r; group.tint[1] = g; group.tint[2] = b;
            group.tint[3] = a * material.diffuse.intensity;
            SCNMatrix4 t = material.diffuse.contentsTransform;
            group.uv[0] = t.m11; group.uv[1] = t.m21; group.uv[2] = t.m41;
            group.uv[3] = t.m12; group.uv[4] = t.m22; group.uv[5] = t.m42;
            if (material.doubleSided) group.flags |= SCDoubleSided;
            SCNMaterialProperty *property=Diffuse(material,&group);
            if (!property) return NO;
            group.texture = TextureID(property, material);
            NSColor *multiply=material.multiply.contents;
            if ([multiply isKindOfClass:NSColor.class]) {
                multiply=[multiply colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
                group.tint[0]*=multiply.redComponent;
                group.tint[1]*=multiply.greenComponent;
                group.tint[2]*=multiply.blueComponent;
            }
        } else {
            missingMaterials++;
            group.tint[0] = group.tint[1] = group.tint[2] = group.tint[3] = 1;
            group.uv[0] = group.uv[4] = 1;
        }
        if (!Write(&group, sizeof(group)) || !Write(element.data.bytes, (size_t)indexCount64 * width)) return NO;
        uint32_t padding = 0;
        size_t padBytes = (4 - ((size_t)indexCount64 * width) % 4) % 4;
        if (padBytes && !Write(&padding, padBytes)) return NO;
        groupCount++;
    }
    long end = ftell(output);
    if (end < 0 || fseek(output, meshOffset, SEEK_SET) != 0) return NO;
    mesh.groupCount = groupCount;
    if (!Write(&mesh, sizeof(mesh)) || fseek(output, end, SEEK_SET) != 0) return NO;
    meshCount++;
    return YES;
}

static BOOL Visit(SCNNode *node) {
    if (node.hidden) return YES;
    @autoreleasepool { if (!ExportGeometry(node)) return NO; }
    for (SCNNode *child in node.childNodes) if (!Visit(child)) return NO;
    return YES;
}

// The same eight directions and single mirrored tile as HorizonTileSky.
// A separate material keeps the background out of the sun map.
static BOOL WriteSky(simd_float3 eye) {
    NSURL *tile=nil;
    HorizonSkyColors colors;
    if (!HorizonTileAssetRead(LCBuildingTextureFile(@"horizon.json"),&tile,&colors,NULL)) return NO;
    SCMesh mesh={8,1};
    SCVertex v[8]={0};
    for (int i=0;i<8;i++) for (int j=0;j<3;j++)
        v[i].position[j]=eye[j]+((i>>j)&1 ? 1.f : -1.f);
    static const uint16_t faces[]={0,1,3,0,3,2,4,5,7,4,7,6,0,2,6,0,6,4,
                                   1,3,7,1,7,5,0,1,5,0,5,4,2,3,7,2,7,6};
    SCGroup sky={.indexCount=36,.indexWidth=2,.flags=SCSky|SCDoubleSided,
        .tint={colors.clear.x,colors.clear.y,colors.clear.z,1}};
    sky.texture=TextureID([SCNMaterialProperty materialPropertyWithContents:tile],nil);
    meshCount++;
    return sky.texture && Write(&mesh,sizeof(mesh)) && Write(v,sizeof(v)) &&
           Write(&sky,sizeof(sky)) && Write(faces,sizeof(faces));
}

static BOOL WriteImages(void) {
    CGColorSpaceRef colorSpace = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    if (!colorSpace) { textureErrors += images.count; return NO; }
    BOOL ok = YES;
    for (NSDictionary *record in images) @autoreleasepool {
        uint32_t width = [record[@"width"] unsignedIntValue];
        uint32_t height = [record[@"height"] unsignedIntValue];
        uint32_t codec = [record[@"codec"] unsignedIntValue];
        SCImage header = {width, height, codec};
        if (codec == 1 || codec == 7) {
            id<MTLTexture> texture = record[@"texture"];
            if (texture.storageMode == MTLStorageModePrivate) { textureErrors++; ok = NO; continue; }
            if (!Write(&header, sizeof(header))) { ok = NO; continue; }
            NSUInteger blockBytes = codec == 1 ? 8 : 16, w = width, h = height;
            for (NSUInteger level = 0; level < texture.mipmapLevelCount; ++level) {
                NSUInteger rowBytes = ((w + 3) / 4) * blockBytes;
                NSUInteger rows = (h + 3) / 4;
                NSMutableData *blocks = [NSMutableData dataWithLength:rowBytes * rows];
                [texture getBytes:blocks.mutableBytes bytesPerRow:rowBytes
                      fromRegion:MTLRegionMake2D(0, 0, w, h) mipmapLevel:level];
                if (!Write(blocks.bytes, blocks.length)) { ok = NO; break; }
                w = MAX(1, w / 2); h = MAX(1, h / 2);
            }
            continue;
        }
        CGImageRef image = (__bridge CGImageRef)record[@"image"];
        NSMutableData *rgba = [NSMutableData dataWithLength:(NSUInteger)width * height * 4];
        CGContextRef context = CGBitmapContextCreate(rgba.mutableBytes, width, height, 8, width * 4,
            colorSpace, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        if (!context) { textureErrors++; ok = NO; continue; }
        CGContextDrawImage(context, CGRectMake(0, 0, width, height), image);
        CGContextRelease(context);
        if (!Write(&header, sizeof(header)) || !Write(rgba.bytes, rgba.length)) ok = NO;
    }
    CGColorSpaceRelease(colorSpace);
    return ok;
}

int main(int argc, const char **argv) { @autoreleasepool {
    if (argc != 3) { fprintf(stderr, "usage: StaticCityExport map-directory output-directory\n"); return 2; }
    NSURL *map = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    NSURL *destination = [NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];
    NSError *error=nil;
    HSurvey *survey=[[HSurvey alloc] initWithDirectory:map error:&error];
    LCCityMap *city=(LCCityMap *)survey.city;
    if (!city) { fprintf(stderr,"Cannot open Smena: %s\n",error.localizedDescription.UTF8String); return 1; }
    id cover = CFBridgingRelease(LCCityImageAtURL([map URLByAppendingPathComponent:@"landcover.png"], 0));
    if (!cover) { fprintf(stderr, "cannot load landcover.png\n"); return 1; }
    images = [NSMutableArray array];
    textureIDs = [NSMapTable strongToStrongObjectsMapTable];
    unsupportedTextureTypes = [NSMutableDictionary dictionary];
    unresolvedMaterialNames = [NSMutableSet set];
    NSURL *url = [destination URLByAppendingPathComponent:@"city.bin"];
    output = fopen(url.fileSystemRepresentation, "wb+");
    if (!output) { perror("city.bin"); return 1; }
    SCHeader header = {SCMagic, 0, 0};
    BOOL ok = Write(&header, sizeof(header));

    LCCityScenery *scenery = [[LCCityScenery alloc] initWithCity:city landCover:cover garages:city.garages];
    SCNScene *scene = SCNScene.scene;
    [scene.rootNode addChildNode:scenery.node];
    SCNNode *camera = SCNNode.node;
    camera.camera = SCNCamera.camera;
    camera.simdPosition = (simd_float3){-120, 2, 65};
    [camera simdLookAt:(simd_float3){-120, 5, 0}];
    [scene.rootNode addChildNode:camera];
    [scenery updateForCamera:camera viewport:CGSizeMake(SCWidth, SCHeight) time:12.0];
    for (int i = 0; i < 1200 && !scenery.buildingsReady; ++i) {
        [scenery updateForCamera:camera viewport:CGSizeMake(SCWidth, SCHeight) time:12.0];
        [SCNTransaction flush];
        usleep(2500);
    }
    if (!scenery.buildingsReady) {
        fprintf(stderr, "Buildings did not become ready\n");
        ok=NO;
    }
    [SCNTransaction flush];
    if (ok) ok = WriteSky(camera.simdPosition) && Visit(scenery.node);
    NSUInteger loadedCells = 0;
    for (SCNNode *child in scenery.node.childNodes) if ([child.name isEqualToString:@"CityMap:terrain"]) loadedCells++;
    ok = ok && loadedCells && meshCount>1 && !missingMaterials && !unsupportedSources &&
         !unsupportedElements && !textureErrors && scenery.viewDistance==525;
    if (ok) ok = WriteImages();
    header.meshCount = (uint32_t)meshCount;
    header.textureCount = (uint32_t)images.count;
    if (fseek(output, 0, SEEK_SET) != 0 || !Write(&header, sizeof(header))) ok = NO;
    if (fclose(output) != 0) ok = NO;
    fprintf(stderr, "cells=%lu meshes=%lu textures=%lu max-texture=%lux%lu texture-bytes=%llu unsupported-sources=%lu unsupported-elements=%lu missing-materials=%lu texture-errors=%lu texture-types=%s unresolved=%s result=%s\n",
        (unsigned long)loadedCells, (unsigned long)meshCount, (unsigned long)images.count,
        (unsigned long)maxTextureWidth, (unsigned long)maxTextureHeight, (unsigned long long)textureBytes,
        (unsigned long)unsupportedSources, (unsigned long)unsupportedElements,
        (unsigned long)missingMaterials, (unsigned long)textureErrors,
        unsupportedTextureTypes.description.UTF8String, unresolvedMaterialNames.description.UTF8String,
        ok ? "ok" : "write-error");
    if (!ok) unlink(url.fileSystemRepresentation);
    return ok ? 0 : 1;
}}
