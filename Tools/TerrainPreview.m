// Renders terrain to PNGs without starting the game, from the same cameras:
// the shipped heightmap landscape through SceneKit (current), the raymarched reference of
// Packages/Terrain/Shaders/TerrainCommon.metal (procedural) and the game's geometry clipmap
// built by Packages/Terrain/Render/Terrain.m (engine).
//
//   make build/tools/TerrainPreview
//   build/tools/TerrainPreview [current|procedural|engine|all|bench|compare] [outdir] [width] [height]
//   build/tools/TerrainPreview engine <outdir> <width> <height> <satellite.png>
//   build/tools/TerrainPreview reference [outdir] [width] [height] <exported-terrain.glb> [scenery-directory] [look.json]
//
// bench prints GPU milliseconds per frame of the engine clipmap at the given size instead
// of writing a gallery. Compare captures and times both procedural terrain modes.

#import <Cocoa/Cocoa.h>
#import <Metal/Metal.h>
#import <SceneKit/SceneKit.h>
#import <simd/simd.h>
#import "Render.h"
#import "../Packages/Terrain/Render/TerrainRender.h"
#import "SkyPanorama.h"

typedef struct {
    const char *name;
    simd_float3 eye, target;
    float fovDegrees;
} View;

static const View kViews[] = {
    { "start",   { 0, 400, 600 },      { 0, 250, -1500 },    70 },
    { "high",    { -3000, 1200, 4000 }, { 0, 0, -2000 },      70 },
    { "river",   { 1070, 110, 3200 },  { 1260, 15, 0 },      65 },
    { "sunward", { 2000, 600, 2000 },  { -2000, 200, -3000 }, 70 },
    { "treetops", { 0, 140, 300 },     { 200, 0, -600 },      60 },
};
static const simd_float3 kSun = { -0.4f, 0.7f, -0.5f };

typedef struct {
    simd_float4 camPos, camTarget, sunDir;
    simd_uint4 size;
} Params;

static BOOL WritePNG(CGImageRef image, NSString *path) {
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithCGImage:image];
    NSData *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:path atomically:YES];
}

// Baseline haze for comparing procedural terrain modes.
static LevelEnvironment PatrolEnvironment(void) {
    return (LevelEnvironment){ .terrain = true, .fogColor = { 0.67f, 0.76f, 0.81f }, .fogStart = 3500, .fogEnd = 12000 };
}

static SCNNode *MakeCamera(void) {
    SCNCamera *cam = [SCNCamera camera];
    cam.zNear = 0.3;
    cam.zFar = 40000;
    cam.wantsHDR = NO;
    SCNNode *eye = [SCNNode node];
    eye.camera = cam;
    return eye;
}

static void SnapshotViews(SCNRenderer *renderer, SCNNode *eye, NSString *outDir, NSString *prefix, CGSize size,
                          void (^beforeView)(View view)) {
    for (size_t i = 0; i < sizeof kViews / sizeof *kViews; i++) {
        View v = kViews[i];
        CFTimeInterval t0 = CACurrentMediaTime();
        eye.camera.fieldOfView = v.fovDegrees;
        eye.simdPosition = v.eye;
        [eye simdLookAt:v.target];
        if (beforeView) beforeView(v);
        NSImage *image = [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
        CGImageRef cg = [image CGImageForProposedRect:NULL context:nil hints:nil];
        NSString *path = [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-%s.png", prefix, v.name]];
        printf("%s %s (%.1fs)\n", WritePNG(cg, path) ? "wrote" : "FAILED", path.UTF8String, CACurrentMediaTime() - t0);
    }
}

// MARK: - Extracted terrain

// Reads the self-contained ground GLB from the extraction. Its single primitive uses
// tightly packed Float32 attributes and UInt32 triangle indices.
static NSData *GLBView(NSData *file, NSUInteger start, NSUInteger length, NSArray *views, NSInteger index) {
    if (index < 0 || (NSUInteger)index >= views.count || ![views[index] isKindOfClass:NSDictionary.class]) return nil;
    NSDictionary *view = views[index];
    NSUInteger offset = [view[@"byteOffset"] unsignedIntegerValue], count = [view[@"byteLength"] unsignedIntegerValue];
    if (!count || offset > length || count > length - offset) return nil;
    return [file subdataWithRange:NSMakeRange(start + offset, count)];
}

static SCNGeometry *LoadReferenceGround(NSString *path, NSData *replacements) {
    NSData *file = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (file.length < 28) return nil;
    uint32_t header[5];
    [file getBytes:header length:sizeof(header)];
    if (header[0] != 0x46546C67 || header[1] != 2 || header[2] != file.length || header[4] != 0x4E4F534A) return nil;
    NSUInteger jsonLength = header[3];
    if (jsonLength > file.length - 28) return nil;
    NSUInteger binStart = 28 + jsonLength;
    uint32_t bin[2];
    [file getBytes:bin range:NSMakeRange(binStart - sizeof(bin), sizeof(bin))];
    if (bin[1] != 0x004E4942 || bin[0] != file.length - binStart) return nil;
    NSData *json = [file subdataWithRange:NSMakeRange(20, jsonLength)];
    id manifest = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    if (![manifest isKindOfClass:NSDictionary.class]) return nil;
    NSArray *views = manifest[@"bufferViews"];
    if (![views isKindOfClass:NSArray.class] || (views.count != 5 && views.count != 7)) return nil;
    NSData *positions = GLBView(file, binStart, bin[0], views, 0);
    NSData *normals = GLBView(file, binStart, bin[0], views, 1);
    NSData *uv = GLBView(file, binStart, bin[0], views, 2);
    NSData *indices = GLBView(file, binStart, bin[0], views, 3);
    NSData *textureData = GLBView(file, binStart, bin[0], views, 4);
    NSUInteger vertices = positions.length / (3 * sizeof(float));
    if (!vertices || positions.length != vertices * 3 * sizeof(float) || normals.length != positions.length ||
        uv.length != vertices * 2 * sizeof(float) || !indices.length || indices.length % (3 * sizeof(uint32_t))) return nil;
    const uint32_t *index = indices.bytes;
    for (NSUInteger i = 0; i < indices.length / sizeof(uint32_t); i++) if (index[i] >= vertices) return nil;
    if (replacements.length == 256 * 256) {
        const uint8_t *cells = replacements.bytes;
        const float *points = positions.bytes;
        NSMutableData *filtered = [NSMutableData dataWithCapacity:indices.length];
        for (NSUInteger i = 0; i < indices.length / sizeof(uint32_t); i += 3) {
            NSUInteger a = 3 * index[i], b = 3 * index[i + 1], c = 3 * index[i + 2];
            float x = (points[a] + points[b] + points[c]) / 3;
            float z = (points[a + 2] + points[b + 2] + points[c + 2]) / 3;
            if (x >= -2560 && x < 2560 && z >= -2560 && z < 2560 &&
                cells[(int)((z + 2560) / 20) * 256 + (int)((x + 2560) / 20)]) continue;
            [filtered appendBytes:&index[i] length:3 * sizeof(uint32_t)];
        }
        indices = filtered;
    }
    NSImage *texture = textureData ? [[NSImage alloc] initWithData:textureData] : nil;
    if (!texture.valid) return nil;
    NSString *semantics[] = { SCNGeometrySourceSemanticVertex, SCNGeometrySourceSemanticNormal, SCNGeometrySourceSemanticTexcoord };
    NSArray *data = @[positions, normals, uv];
    NSMutableArray *sources = [NSMutableArray arrayWithCapacity:3];
    for (NSUInteger i = 0; i < data.count; i++) {
        NSUInteger components = i == 2 ? 2 : 3;
        [sources addObject:[SCNGeometrySource geometrySourceWithData:data[i] semantic:semantics[i] vectorCount:vertices
                                                    floatComponents:YES componentsPerVector:components bytesPerComponent:sizeof(float)
                                                         dataOffset:0 dataStride:components * sizeof(float)]];
    }
    if (views.count == 7) {
        NSData *mapUV = GLBView(file, binStart, bin[0], views, 5);
        NSData *tint = GLBView(file, binStart, bin[0], views, 6);
        if (mapUV.length != vertices * 2 * sizeof(float) || tint.length != vertices * 4 * sizeof(float)) return nil;
        [sources addObject:[SCNGeometrySource geometrySourceWithData:mapUV
            semantic:SCNGeometrySourceSemanticTexcoord vectorCount:vertices floatComponents:YES
            componentsPerVector:2 bytesPerComponent:sizeof(float) dataOffset:0 dataStride:2 * sizeof(float)]];
        [sources addObject:[SCNGeometrySource geometrySourceWithData:tint
            semantic:SCNGeometrySourceSemanticColor vectorCount:vertices floatComponents:YES
            componentsPerVector:4 bytesPerComponent:sizeof(float) dataOffset:0 dataStride:4 * sizeof(float)]];
    }
    SCNGeometryElement *triangles = [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                                 primitiveCount:indices.length / (3 * sizeof(uint32_t)) bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *ground = [SCNGeometry geometryWithSources:sources elements:@[triangles]];
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = texture;
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.diffuse.maxAnisotropy = 8;
    ground.materials = @[material];
    return ground;
}

static SCNNode *LoadReferenceScenery(NSString *directory) {
    NSString *verticesPath = [directory stringByAppendingPathComponent:@"scenery.vertices"];
    NSData *vertices = [NSData dataWithContentsOfFile:verticesPath];
    NSUInteger stride = 5 * sizeof(float), count = vertices.length / stride;
    NSImage *atlas = [[NSImage alloc] initWithContentsOfFile:[directory stringByAppendingPathComponent:@"scenery.png"]];
    if (!count || count > UINT32_MAX || count % 3 || vertices.length != count * stride || !atlas.valid) return nil;
    SCNGeometrySource *positions = [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticVertex
                                                                vectorCount:count floatComponents:YES componentsPerVector:3
                                                          bytesPerComponent:sizeof(float) dataOffset:0 dataStride:stride];
    SCNGeometrySource *uv = [SCNGeometrySource geometrySourceWithData:vertices semantic:SCNGeometrySourceSemanticTexcoord
                                                         vectorCount:count floatComponents:YES componentsPerVector:2
                                                   bytesPerComponent:sizeof(float) dataOffset:3 * sizeof(float) dataStride:stride];
    NSMutableData *indices = [NSMutableData dataWithLength:count * sizeof(uint32_t)];
    uint32_t *index = indices.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) index[i] = (uint32_t)i;
    SCNGeometryElement *triangles = [SCNGeometryElement geometryElementWithData:indices primitiveType:SCNGeometryPrimitiveTypeTriangles
                                                                 primitiveCount:count / 3 bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:@[positions, uv] elements:@[triangles]];
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.doubleSided = YES;
    material.diffuse.contents = atlas;
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.shaderModifiers = @{ SCNShaderModifierEntryPointSurface:
        @"#pragma opaque\n#pragma body\nif (_surface.diffuse.a < 0.5) discard_fragment();\n_surface.diffuse.a = 1.0;" };
    geometry.materials = @[material];
    return [SCNNode nodeWithGeometry:geometry];
}

static SCNNode *MakeReferencePinePatch(NSData *vertices, SCNMaterial *material, NSUInteger stride, float farDistance) {
    NSUInteger count = vertices.length / stride;
    SCNGeometrySource *positions = [SCNGeometrySource geometrySourceWithData:vertices
        semantic:SCNGeometrySourceSemanticVertex vectorCount:count floatComponents:YES
        componentsPerVector:3 bytesPerComponent:sizeof(float) dataOffset:0 dataStride:stride];
    SCNGeometrySource *colors = [SCNGeometrySource geometrySourceWithData:vertices
        semantic:SCNGeometrySourceSemanticColor vectorCount:count floatComponents:YES
        componentsPerVector:4 bytesPerComponent:sizeof(float) dataOffset:3 * sizeof(float) dataStride:stride];
    NSArray *sources = @[positions, colors];
    if (stride == 9 * sizeof(float)) {
        SCNGeometrySource *uv = [SCNGeometrySource geometrySourceWithData:vertices
            semantic:SCNGeometrySourceSemanticTexcoord vectorCount:count floatComponents:YES
            componentsPerVector:2 bytesPerComponent:sizeof(float) dataOffset:7 * sizeof(float) dataStride:stride];
        sources = @[positions, colors, uv];
    }
    NSMutableData *indices = [NSMutableData dataWithLength:count * sizeof(uint32_t)];
    uint32_t *index = indices.mutableBytes;
    for (NSUInteger i = 0; i < count; i++) index[i] = (uint32_t)i;
    SCNGeometryElement *triangles = [SCNGeometryElement geometryElementWithData:indices
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:count / 3 bytesPerIndex:sizeof(uint32_t)];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:sources elements:@[triangles]];
    geometry.materials = @[material];
    if (farDistance > 0) {
        geometry.levelsOfDetail = @[[SCNLevelOfDetail levelOfDetailWithGeometry:nil worldSpaceDistance:farDistance]];
    }
    SCNNode *patch = [SCNNode nodeWithGeometry:geometry];
    patch.castsShadow = NO;
    return patch;
}

static SCNNode *LoadReferencePines(NSString *path, NSString *atlasPath, float farDistance) {
    NSData *vertices = [NSData dataWithContentsOfFile:path];
    NSImage *atlas = atlasPath.length ? [[NSImage alloc] initWithContentsOfFile:atlasPath] : nil;
    if (atlasPath.length && !atlas.valid) return nil;
    NSUInteger stride = (atlas ? 9 : 7) * sizeof(float), count = vertices.length / stride;
    if (!count || count > UINT32_MAX || count % 3 || vertices.length != count * stride) return nil;
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.doubleSided = YES;
    if (atlas) {
        material.diffuse.contents = atlas;
        material.diffuse.mipFilter = SCNFilterModeLinear;
        material.shaderModifiers = @{ SCNShaderModifierEntryPointSurface:
            @"#pragma opaque\n#pragma body\n"
             "if (_surface.diffuse.a < 0.35) discard_fragment();\n"
             "_surface.diffuse.rgb *= 4.0;\n"
             "_surface.diffuse.a = 1.0;" };
    }
    if (farDistance <= 0) {
        SCNNode *pines = MakeReferencePinePatch(vertices, material, stride, 0);
        pines.name = @"ReferencePines";
        return pines;
    }

    // SceneKit can frustum-cull each patch and use its center for the distance LOD.
    SCNNode *pines = [SCNNode node];
    pines.name = @"ReferencePines";
    const float patchSize = 64;
    NSMutableDictionary<NSValue *, NSMutableData *> *patches = [NSMutableDictionary dictionary];
    const float *vertex = vertices.bytes;
    NSUInteger triangleFloats = 3 * stride / sizeof(float);
    for (NSUInteger i = 0; i < count; i += 3, vertex += triangleFloats) {
        float localTriangle[27];
        memcpy(localTriangle, vertex, triangleFloats * sizeof(float));
        const float *tip = vertex + 2 * stride / sizeof(float);
        if (!isfinite(tip[0]) || !isfinite(tip[2])) return nil;
        NSPoint center = NSMakePoint((floorf(tip[0] / patchSize) + 0.5f) * patchSize,
                                     (floorf(tip[2] / patchSize) + 0.5f) * patchSize);
        NSValue *key = [NSValue valueWithPoint:center];
        NSMutableData *patch = patches[key];
        if (!patch) patches[key] = patch = [NSMutableData data];
        for (NSUInteger offset = 0; offset < triangleFloats; offset += stride / sizeof(float)) {
            localTriangle[offset] -= center.x;
            localTriangle[offset + 2] -= center.y;
        }
        [patch appendBytes:localTriangle length:triangleFloats * sizeof(float)];
    }
    for (NSValue *key in patches) {
        NSPoint center = key.pointValue;
        SCNNode *patch = MakeReferencePinePatch(patches[key], material, stride, farDistance);
        patch.simdPosition = simd_make_float3(center.x, 0, center.y);
        [pines addChildNode:patch];
    }
    return pines;
}

static BOOL ApplyReferenceWater(SCNMaterial *material, NSString *directory, NSString *waterName,
                                NSUInteger mappingChannel, BOOL indexedShoreline) {
    if (!waterName.length) return YES;
    NSImage *water = [[NSImage alloc] initWithContentsOfFile:[directory stringByAppendingPathComponent:waterName]];
    if (!water.valid) return NO;
    material.emission.contents = water;
    material.emission.mappingChannel = mappingChannel;
    material.emission.mipFilter = SCNFilterModeLinear;
    material.emission.maxAnisotropy = material.diffuse.maxAnisotropy;
    // The GS uses (src - dst) * (As / 128) + dst with As=128 on land
    // and As=64 over water. Its color channels are blended in byte space.
    NSString *indexedBlend =
        @"#pragma opaque\n"
         "float3 srgb(float3 rgb) {\n"
         "    return select(12.92 * rgb, 1.055 * pow(rgb, float3(1.0 / 2.4)) - 0.055, rgb > 0.0031308);\n"
         "}\n"
         "float3 linearRGB(float3 rgb) {\n"
         "    return select(rgb / 12.92, pow((rgb + 0.055) / 1.055, float3(2.4)), rgb > 0.04045);\n"
         "}\n"
         "#pragma body\n"
         "float wet = _surface.emission.r;\n"
         "float bank = _surface.emission.g;\n"
         "float3 land = mix(srgb(saturate(_surface.diffuse.rgb)), float3(41, 34, 20) / 255.0, bank);\n"
         "float3 terrain = mix(land, float3(44, 38, 21) / 255.0, wet);\n"
         "float3 underlay = float3(133, 126, 109) / 255.0;\n"
         "float alpha = 1.0 - 0.5 * wet;\n"
         "_surface.diffuse.rgb = linearRGB((terrain - underlay) * alpha + underlay);\n"
         "_surface.emission = float4(0.0);\n";
    NSString *flatBlend =
        @"#pragma opaque\n#pragma body\n"
         "float wet = _surface.emission.r;\n"
         "float2 uv = _surface.emissionTexcoord;\n"
         "float ripple = 0.007 * sin(dot(uv, float2(241.0, 155.0)) + 1.7 * sin(uv.y * 96.0));\n"
         "float3 water = float3(0.103, 0.092, 0.060) + ripple;\n"
         "_surface.diffuse.rgb = mix(_surface.diffuse.rgb, water, wet);\n"
         "_surface.emission = float4(0.0);\n";
    material.shaderModifiers = @{ SCNShaderModifierEntryPointSurface: indexedShoreline ? indexedBlend : flatBlend };
    return YES;
}

static SCNNode *ApplyReferenceLook(SCNScene *scene, SCNNode *map, SCNNode *terrain, NSString *path) {
    NSData *data = [NSData dataWithContentsOfFile:path];
    id look = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (![look isKindOfClass:NSDictionary.class]) return nil;
    simd_float3 color = JSONVec3(look, @"fogColor", simd_make_float3(-1));
    float start = JSONFloat(look, @"fogStart", -1);
    float end = JSONFloat(look, @"fogEnd", -1);
    float fov = JSONFloat(look, @"verticalFov", -1);
    float farPlane = JSONFloat(look, @"farPlane", 40000);
    float terrainHeightScale = JSONFloat(look, @"terrainHeightScale", terrain.simdScale.y);
    float terrainAnisotropy = JSONFloat(look, @"terrainAnisotropy", 1);
    simd_float3 eye = JSONVec3(look, @"eye", simd_make_float3(NAN));
    simd_float3 target = JSONVec3(look, @"target", simd_make_float3(NAN));
    NSString *directory = [path stringByDeletingLastPathComponent];
    NSString *skyName = JSONString(look, @"skybox");
    NSImage *sky = skyName.length ? [[NSImage alloc] initWithContentsOfFile:
        [directory stringByAppendingPathComponent:skyName]] : nil;
    if (simd_reduce_min(color) < 0 || simd_reduce_max(color) > 1 || start < 0 ||
        end <= start || fov <= 0 || fov >= 180 || farPlane <= end || !isfinite(terrainHeightScale) ||
        terrainHeightScale <= 0 || !isfinite(terrainAnisotropy) || terrainAnisotropy < 1 ||
        !isfinite(simd_length(eye - target)) ||
        simd_distance(eye, target) < 0.001f || !sky.valid) return nil;
    terrain.simdScale = simd_make_float3(1, terrainHeightScale, 1);
    SCNMaterial *terrainMaterial = terrain.geometry.firstMaterial;
    terrainMaterial.diffuse.maxAnisotropy = terrainAnisotropy;
    NSUInteger mapUVChannel = [terrain.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count - 1;
    if (!ApplyReferenceWater(terrainMaterial, directory, JSONString(look, @"waterMask"), mapUVChannel,
                             JSONBool(look, @"indexedShoreline", false))) return nil;
    NSString *pineName = JSONString(look, @"pineVertices");
    if (pineName.length) {
        NSString *atlas = JSONString(look, @"pineAtlas");
        float pineFarDistance = JSONFloat(look, @"pineFarDistance", 0);
        if (!isfinite(pineFarDistance) || pineFarDistance < 0) return nil;
        SCNNode *pines = LoadReferencePines([directory stringByAppendingPathComponent:pineName],
                                          atlas.length ? [directory stringByAppendingPathComponent:atlas] : nil,
                                          pineFarDistance);
        if (!pines) return nil;
        [map addChildNode:pines];
    }
    scene.fogColor = [NSColor colorWithSRGBRed:color.x green:color.y blue:color.z alpha:1];
    scene.fogStartDistance = start;
    scene.fogEndDistance = end;
    scene.background.contents = sky;
    SCNNode *camera = MakeCamera();
    camera.name = @"ReferenceCamera";
    camera.camera.fieldOfView = fov;
    camera.camera.zFar = farPlane;
    camera.simdPosition = eye;
    [camera simdLookAt:target up:simd_make_float3(0, 1, 0) localFront:simd_make_float3(0, 0, -1)];
    [scene.rootNode addChildNode:camera];
    if (JSONBool(look, @"mirrorZ", false)) map.simdScale = simd_make_float3(1, 1, -1);
    return camera;
}

static BOOL RenderReferenceMap(id<MTLDevice> device, NSString *path, NSString *scenery, NSString *look,
                               NSString *outDir, CGSize size) {
    NSData *replacements = scenery.length ? [NSData dataWithContentsOfFile:[scenery stringByAppendingPathComponent:@"replacement-cells.bin"]] : nil;
    SCNGeometry *ground = LoadReferenceGround(path, replacements);
    if (!ground) { fprintf(stderr, "Cannot load extracted terrain GLB: %s\n", path.fileSystemRepresentation); return NO; }
    SCNScene *groundScene = [SCNScene scene];
    groundScene.background.contents = [NSColor colorWithRed:0.66 green:0.75 blue:0.83 alpha:1];
    SCNNode *map = [SCNNode node];
    [groundScene.rootNode addChildNode:map];
    SCNNode *terrainNode = [SCNNode nodeWithGeometry:ground];
    // The exported GLB stores height bytes as Y. The scenery boundaries match
    // 80 source units per height byte and 2048 source units per 20 preview metres.
    terrainNode.simdScale = simd_make_float3(1, 80.0f * 20.0f / 2048.0f, 1);
    [map addChildNode:terrainNode];
    if (scenery.length) {
        SCNNode *node = LoadReferenceScenery(scenery);
        if (!node) { fprintf(stderr, "Cannot load scenery: %s\n", scenery.fileSystemRepresentation); return NO; }
        [map addChildNode:node];
    }
    SCNNode *referenceCamera = look.length ? ApplyReferenceLook(groundScene, map, terrainNode, look) : nil;
    if (look.length && !referenceCamera) {
        fprintf(stderr, "Cannot load reference atmosphere: %s\n", look.fileSystemRepresentation);
        return NO;
    }
    NSURL *scn = [NSURL fileURLWithPath:[outDir stringByAppendingPathComponent:@"ac04-ground.scn"]];
    if (![groundScene writeToURL:scn options:nil delegate:nil progressHandler:nil]) {
        fprintf(stderr, "Cannot save extracted terrain preview: %s\n", scn.fileSystemRepresentation);
        return NO;
    }
    NSURL *aircraftURL = [NSURL fileURLWithPath:@"build/ModelCache/Crosswind1944/Models/P38Lightning.scn"];
    SCNScene *aircraft = [SCNScene sceneWithURL:aircraftURL options:nil error:nil];
    if (!aircraft) { fprintf(stderr, "Build Crosswind 1944 to bake the P-38J.\n"); return NO; }
    SCNNode *plane = [aircraft.rootNode clone];
    [groundScene.rootNode addChildNode:plane];
    SCNNode *eye = MakeCamera();
    [groundScene.rootNode addChildNode:eye];
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    renderer.autoenablesDefaultLighting = YES;
    renderer.scene = groundScene;
    if (referenceCamera) {
        plane.hidden = YES;
        renderer.pointOfView = referenceCamera;
        NSImage *frame = [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeNone];
        CGImageRef image = [frame CGImageForProposedRect:NULL context:nil hints:nil];
        NSString *output = [outDir stringByAppendingPathComponent:@"ac04-matched.png"];
        if (!image || !WritePNG(image, output)) return NO;
        plane.hidden = NO;
    }
    renderer.pointOfView = eye;
    simd_float3 referenceEye = referenceCamera ? referenceCamera.simdPosition : simd_make_float3(0);
    simd_float3 referenceAim = referenceCamera
        ? simd_act(referenceCamera.simdOrientation, simd_make_float3(0, 0, -1)) : simd_make_float3(0, 0, -1);
    View shots[] = {
        { "low", { 0, 100, 550 }, { 100, 68, 0 }, 56 },
        { "overview", { 0, 2750, 2150 }, { 0, 0, 0 }, 70 },
        { "scenery", { 830, 155, 480 }, { 889, 42, 350 }, 55 },
        { "structures", { -1020, 43, -142 }, { -936, 3, -190 }, 53 },
        { "flyover", referenceEye, referenceEye + referenceAim, referenceCamera.camera.fieldOfView },
    };
    NSUInteger shotCount = sizeof(shots) / sizeof(*shots) - (referenceCamera == nil);
    for (NSUInteger i = 0; i < shotCount; i++) {
        View shot = shots[i];
        if (referenceCamera && i == shotCount - 1) eye.camera.zFar = referenceCamera.camera.zFar;
        eye.camera.fieldOfView = shot.fovDegrees;
        eye.simdPosition = shot.eye;
        [eye simdLookAt:shot.target up:simd_make_float3(0, 1, 0) localFront:simd_make_float3(0, 0, -1)];
        simd_float3 direction = simd_normalize(shot.target - shot.eye);
        plane.simdPosition = shot.eye + direction * 34 + simd_make_float3(0, -3, 0);
        // The baked aircraft points along its local +Z, while the SceneKit camera looks down -Z.
        plane.simdEulerAngles = simd_make_float3(0, atan2f(direction.x, direction.z), 0);
        [SCNTransaction flush];
        NSImage *image = [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
        CGImageRef cg = [image CGImageForProposedRect:NULL context:nil hints:nil];
        NSString *output = [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"ac04-%s.png", shot.name]];
        if (!cg || !WritePNG(cg, output)) return NO;
        printf("wrote %s\n", output.fileSystemRepresentation);
    }
    return YES;
}

// MARK: - Shipped landscape

static void RenderCurrent(id<MTLDevice> device, NSString *outDir, CGSize size) {
    NSURL *map = [NSURL fileURLWithPath:@"Games/Crosswind1944/Terrain/Dordogne/map.json"];
    const float fogEnd = 5300;
    NSURL *buildingTextures = [NSURL fileURLWithPath:@"Plugins/Buildings/Textures/Flight" isDirectory:YES];
    SCNNode *ground = TerrainMapNode(map, buildingTextures, YES, fogEnd, simd_normalize(kSun), device);
    if (!ground) return;
    SCNScene *scene = [SCNScene scene];
    [scene.rootNode addChildNode:ground];
    scene.fogStartDistance = 1300;
    scene.fogEndDistance = fogEnd;
    scene.fogColor = [NSColor colorWithRed:69.0/255 green:75.0/255 blue:94.0/255 alpha:1];
    NSURL *skyURL = [NSURL fileURLWithPath:@"Games/Crosswind1944/Textures/Skies/Dordogne.jpg"];
    CGImageRef panorama = SkyPanoramaCreateFromURL((__bridge CFURLRef)skyURL);
    NSImage *sky = panorama ? PlatformImageFromCGImage(panorama) : nil;
    if (panorama) CGImageRelease(panorama);
    scene.background.contents = sky;
    scene.lightingEnvironment.contents = sky;
    scene.lightingEnvironment.intensity = 0.8;

    SCNNode *sun = [SCNNode node];
    sun.light = [SCNLight light];
    sun.light.type = SCNLightTypeDirectional;
    sun.light.color = [NSColor colorWithRed:1.0 green:0.94 blue:0.86 alpha:1];
    sun.light.intensity = 2600 * 0.24;
    sun.simdPosition = simd_normalize(kSun) * 250.0f;
    [sun simdLookAt:simd_make_float3(0, 0, 0)];
    [scene.rootNode addChildNode:sun];

    SCNNode *eye = MakeCamera();
    [scene.rootNode addChildNode:eye];

    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene = scene;
    renderer.pointOfView = eye;
    SnapshotViews(renderer, eye, outDir, @"current", size, nil);
}

// MARK: - Game clipmap

static void RenderEngine(id<MTLDevice> device, NSString *outDir, CGSize size, BOOL fixedTerrain, NSURL *satellite) {
    id<MTLLibrary> library = [ProceduralTerrain libraryWithDevice:device shaderDirectory:[NSURL fileURLWithPath:@"Packages/Terrain/Shaders"]];
    if (!library) return;
    ProceduralTerrain *terrain = [[ProceduralTerrain alloc] initWithLibrary:library cells:128 treeCells:96
                                                               mapTexels:1024 hdr:NO fixedTerrain:fixedTerrain];
    terrain.environment = PatrolEnvironment();
    [terrain setSatelliteImage:satellite width:5120];
    terrain.sunDirection = kSun;
    SCNScene *scene = [SCNScene scene];
    [scene.rootNode addChildNode:terrain.node];
    [scene.rootNode addChildNode:terrain.skyNode];
    SCNNode *eye = MakeCamera();
    [scene.rootNode addChildNode:eye];
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
    renderer.scene = scene;
    renderer.pointOfView = eye;
    renderer.technique = [PostProcess techniqueWithDevice:device shaderDirectory:[NSURL fileURLWithPath:@"Resources/Shaders"]
                                                 settings:(PostSettings){ .bloom = 0.3f, .bloomKnee = 0.8f, .vignette = 0.3f, .grade = 1.0f }];
    SnapshotViews(renderer, eye, outDir, fixedTerrain ? @"fixed" : @"engine", size, ^(View v) {
        [terrain updateForCamera:eye viewport:size time:0];
        [SCNTransaction flush];     // no run loop here to commit the rings' visibility
        [terrain bakeWithQueue:renderer.commandQueue];
        id<MTLCommandBuffer> fence = [renderer.commandQueue commandBuffer];
        [fence commit];
        [fence waitUntilCompleted];
    });
    printf("%s\n", terrain.stats.UTF8String);
}

// MARK: - Procedural prototype

static void RenderProcedural(id<MTLDevice> device, NSString *outDir, CGSize size) {
    NSError *error = nil;
    NSString *common = [NSString stringWithContentsOfFile:@"Packages/Terrain/Shaders/TerrainCommon.metal" encoding:NSUTF8StringEncoding error:&error];
    NSString *preview = common ? [NSString stringWithContentsOfFile:@"Tools/TerrainPreview.metal" encoding:NSUTF8StringEncoding error:&error] : nil;
    if (!preview) { fprintf(stderr, "%s\n", error.description.UTF8String); return; }
    NSString *source = [NSString stringWithFormat:@"%@\n%@", common, preview];
    id<MTLLibrary> library = [device newLibraryWithSource:source options:nil error:&error];
    if (!library) { fprintf(stderr, "%s\n", error.description.UTF8String); return; }
    id<MTLComputePipelineState> pipeline =
        [device newComputePipelineStateWithFunction:[library newFunctionWithName:@"renderTerrain"] error:&error];
    if (!pipeline) { fprintf(stderr, "%s\n", error.description.UTF8String); return; }
    id<MTLCommandQueue> queue = [device newCommandQueue];

    NSUInteger width = (NSUInteger)size.width, height = (NSUInteger)size.height;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRGBA8Unorm
                                                                                 width:width height:height mipmapped:NO];
    td.usage = MTLTextureUsageShaderWrite;
    td.storageMode = MTLStorageModeShared;
    id<MTLTexture> target = [device newTextureWithDescriptor:td];

    for (size_t i = 0; i < sizeof kViews / sizeof *kViews; i++) {
        View v = kViews[i];
        CFTimeInterval t0 = CACurrentMediaTime();
        // Bands keep each command buffer well under the GPU watchdog.
        const NSUInteger band = 16;
        for (NSUInteger row = 0; row < height; row += band) {
            Params p = {
                .camPos = simd_make_float4(v.eye, v.fovDegrees * (float)M_PI / 180.0f),
                .camTarget = simd_make_float4(v.target, 0),
                .sunDir = simd_make_float4(simd_normalize(kSun), 0),
                .size = simd_make_uint4((uint32_t)width, (uint32_t)height, (uint32_t)row, 2),
            };
            id<MTLCommandBuffer> cb = [queue commandBuffer];
            id<MTLComputeCommandEncoder> enc = [cb computeCommandEncoder];
            [enc setComputePipelineState:pipeline];
            [enc setTexture:target atIndex:0];
            [enc setBytes:&p length:sizeof p atIndex:0];
            [enc dispatchThreads:MTLSizeMake(width, MIN(band, height - row), 1)
           threadsPerThreadgroup:MTLSizeMake(8, 8, 1)];
            [enc endEncoding];
            [cb commit];
            [cb waitUntilCompleted];
            if (cb.error) { fprintf(stderr, "%s\n", cb.error.description.UTF8String); return; }
        }
        NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
        [target getBytes:pixels.mutableBytes bytesPerRow:width * 4 fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
        CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
        CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, space,
                                         (CGBitmapInfo)kCGImageAlphaNoneSkipLast, provider, NULL, NO, kCGRenderingIntentDefault);
        NSString *path = [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"procedural-%s.png", v.name]];
        BOOL ok = WritePNG(image, path);
        printf("%s %s (%.1fs)\n", ok ? "wrote" : "FAILED", path.UTF8String, CACurrentMediaTime() - t0);
        CGImageRelease(image);
        CGDataProviderRelease(provider);
        CGColorSpaceRelease(space);
    }
}

// MARK: - Timing

// GPU time per frame of the game clipmap at a drawable size, for each part in turn, so a
// change can be judged by numbers: the whole thing, then without trees, with a 16-cell
// grid (almost no vertex work, the same pixels), the terrain and the trees without the
// sky, and the sky dome alone. Trees alone are drawn over the 16-cell ground, so their
// own pixels are not also counted as the ground's.
static int CompareTime(const void *left, const void *right) {
    double a = *(const double *)left, b = *(const double *)right;
    return (a > b) - (a < b);
}

static void BenchEngine(id<MTLDevice> device, NSString *outDir, CGSize size, BOOL compare) {
    id<MTLLibrary> library = [ProceduralTerrain libraryWithDevice:device shaderDirectory:[NSURL fileURLWithPath:@"Packages/Terrain/Shaders"]];
    if (!library) return;
    MTLTextureDescriptor *td = [MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatBGRA8Unorm
                                                                                 width:(NSUInteger)size.width height:(NSUInteger)size.height mipmapped:NO];
    td.usage = MTLTextureUsageRenderTarget;
    td.storageMode = MTLStorageModeManaged;
    id<MTLTexture> colour = [device newTextureWithDescriptor:td];
    td.pixelFormat = MTLPixelFormatDepth32Float;
    td.storageMode = MTLStorageModePrivate;
    id<MTLTexture> depth = [device newTextureWithDescriptor:td];
    MTLRenderPassDescriptor *pass = [MTLRenderPassDescriptor renderPassDescriptor];
    pass.colorAttachments[0].texture = colour;
    pass.colorAttachments[0].loadAction = MTLLoadActionClear;
    pass.colorAttachments[0].storeAction = MTLStoreActionStore;
    pass.depthAttachment.texture = depth;
    pass.depthAttachment.loadAction = MTLLoadActionClear;
    pass.depthAttachment.clearDepth = 1;
    id<MTLCommandQueue> queue = [device newCommandQueue];
    struct { const char *name; NSUInteger cells, trees; BOOL hideTerrain, hideSky; } cases[] = {
        { "procedural ground and trees", 128, 96, NO, NO },
        { "fixed ground and tree cards", 128, 96, NO, NO },
        { "no trees", 128, 0, NO, NO },
        { "16 cells, no trees", 16, 0, NO, NO },
        { "terrain only, no sky", 128, 0, NO, YES },
        { "trees only (96 slots)", 16, 96, NO, YES },
        { "sky dome only", 16, 0, YES, NO },
    };
    printf("median ms per frame (ground and sky bakes, encoding and GPU) at %dx%d\n", (int)size.width, (int)size.height);
    for (size_t c = 0; c < (compare ? 2 : sizeof cases / sizeof *cases); c++) {
        if (!compare && c == 1) continue;
        ProceduralTerrain *terrain = [[ProceduralTerrain alloc] initWithLibrary:library cells:cases[c].cells treeCells:cases[c].trees
                                                                   mapTexels:1024 hdr:NO fixedTerrain:c == 1];
        terrain.environment = PatrolEnvironment();
        terrain.sunDirection = kSun;
        terrain.node.hidden = cases[c].hideTerrain;
        terrain.skyNode.hidden = cases[c].hideSky;
        SCNScene *scene = [SCNScene scene];
        [scene.rootNode addChildNode:terrain.node];
        [scene.rootNode addChildNode:terrain.skyNode];
        SCNNode *eye = MakeCamera();
        [scene.rootNode addChildNode:eye];
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene = scene;
        renderer.pointOfView = eye;
        printf("  %-34s", cases[c].name);
        for (size_t i = 0; i < sizeof kViews / sizeof *kViews; i++) {
            View v = kViews[i];
            eye.camera.fieldOfView = v.fovDegrees;
            eye.simdPosition = v.eye;
            [eye simdLookAt:v.target];
            enum { warmup = 3, samples = 7 };
            double elapsed[samples];
            for (int frame = 0; frame < warmup + samples; frame++) {
                // A step sideways each frame, so the maps scroll as they would in flight.
                eye.simdPosition = v.eye + simd_make_float3(frame * 2.0f, 0, 0);
                [terrain updateForCamera:eye viewport:size time:0];
                [SCNTransaction flush];     // no run loop here to commit the rings' visibility
                // The bakes run in command buffers of their own, so the frame is timed from
                // the first of them to the end of the scene's; the GPU idles before it.
                CFTimeInterval t0 = CACurrentMediaTime();
                [terrain bakeWithQueue:queue];
                id<MTLCommandBuffer> cb = [queue commandBuffer];
                [renderer renderAtTime:frame * 0.016 viewport:CGRectMake(0, 0, size.width, size.height) commandBuffer:cb passDescriptor:pass];
                if (!compare && frame == warmup + samples - 1) {
                    id<MTLBlitCommandEncoder> blit = [cb blitCommandEncoder];
                    [blit synchronizeResource:colour];
                    [blit endEncoding];
                }
                [cb commit];
                [cb waitUntilCompleted];
                if (cb.error) { fprintf(stderr, "%s\n", cb.error.description.UTF8String); return; }
                if (frame >= warmup) elapsed[frame - warmup] = (CACurrentMediaTime() - t0) * 1000.0;
            }
            qsort(elapsed, samples, sizeof *elapsed, CompareTime);
            printf(" %s %6.1f", v.name, elapsed[samples / 2]);
            fflush(stdout);
            if (i == 0 && !compare) {
                NSUInteger width = colour.width, height = colour.height;
                NSMutableData *pixels = [NSMutableData dataWithLength:width * height * 4];
                [colour getBytes:pixels.mutableBytes bytesPerRow:width * 4 fromRegion:MTLRegionMake2D(0, 0, width, height) mipmapLevel:0];
                CGColorSpaceRef space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
                CGDataProviderRef provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
                CGImageRef image = CGImageCreate(width, height, 8, 32, width * 4, space,
                                                 kCGBitmapByteOrder32Little | kCGImageAlphaNoneSkipFirst, provider, NULL, NO, kCGRenderingIntentDefault);
                size_t index = c > 1 ? c - 1 : c;
                WritePNG(image, [outDir stringByAppendingPathComponent:[NSString stringWithFormat:@"bench-%zu.png", index]]);
                CGImageRelease(image); CGDataProviderRelease(provider); CGColorSpaceRelease(space);
            }
        }
        printf("\n");
    }
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *mode = argc > 1 ? @(argv[1]) : @"all";
        NSString *outDir = argc > 2 ? @(argv[2]) : @"build/TerrainPreview";
        CGSize size = CGSizeMake(argc > 3 ? atoi(argv[3]) : 1600, argc > 4 ? atoi(argv[4]) : 900);
        [NSFileManager.defaultManager createDirectoryAtPath:outDir withIntermediateDirectories:YES attributes:nil error:nil];
        id<MTLDevice> device = MTLCreateSystemDefaultDevice();
        if ([mode isEqualToString:@"reference"]) {
            if (argc < 6 || argc > 8 || !device) {
                fprintf(stderr, "Usage with a Metal device: TerrainPreview reference <outdir> <width> <height> <terrain.glb> [scenery-directory] [look.json]\n");
                return 1;
            }
            return RenderReferenceMap(device, @(argv[5]), argc >= 7 ? @(argv[6]) : nil,
                                      argc == 8 ? @(argv[7]) : nil, outDir, size) ? 0 : 1;
        }
        BOOL all = [mode isEqualToString:@"all"] || [mode isEqualToString:@"both"];
        BOOL compare = [mode isEqualToString:@"compare"];
        if (all || [mode isEqualToString:@"current"]) RenderCurrent(device, outDir, size);
        if (all || [mode isEqualToString:@"procedural"]) RenderProcedural(device, outDir, size);
        NSURL *satellite = argc > 5 && [mode isEqualToString:@"engine"] ? [NSURL fileURLWithPath:@(argv[5])] : nil;
        if (all || compare || [mode isEqualToString:@"engine"]) RenderEngine(device, outDir, size, NO, satellite);
        if (compare) RenderEngine(device, outDir, size, YES, nil);
        if (compare || [mode isEqualToString:@"bench"]) BenchEngine(device, outDir, size, compare);
    }
    return 0;
}
