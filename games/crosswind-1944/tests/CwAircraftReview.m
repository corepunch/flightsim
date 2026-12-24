#import "Render.h"
#import "Shared.h"
#import "Common.h"
#import <Cocoa/Cocoa.h>

typedef struct {
    simd_float3 min;
    simd_float3 max;
} Bounds;

static float ReadComponent(SCNGeometrySource *source, NSUInteger index, NSUInteger axis) {
    if (!source.floatComponents || index >= (NSUInteger)source.vectorCount ||
        axis >= (NSUInteger)source.componentsPerVector) return NAN;
    NSUInteger width = source.bytesPerComponent;
    NSUInteger offset = source.dataOffset + index * source.dataStride + axis * width;
    NSData *data = source.data;
    if (offset + width > data.length) return NAN;
    const uint8_t *bytes = (const uint8_t *)data.bytes + offset;
    if (width == sizeof(float)) {
        float value;
        memcpy(&value, bytes, width);
        return value;
    }
    if (width == sizeof(double)) {
        double value;
        memcpy(&value, bytes, width);
        return (float)value;
    }
    return NAN;
}

static simd_float3 Vector(SCNGeometrySource *s, NSUInteger i) {
    return simd_make_float3(ReadComponent(s, i, 0), ReadComponent(s, i, 1), ReadComponent(s, i, 2));
}

static NSUInteger Index(SCNGeometryElement *element, NSUInteger i) {
    NSUInteger width = element.bytesPerIndex, offset = width * i;
    NSData *data = element.data;
    if (width < 1 || width > sizeof(uint32_t) || offset + width > data.length) return NSNotFound;
    uint32_t index = 0;
    memcpy(&index, (const uint8_t *)data.bytes + offset, width);
    return index;
}

static BOOL CheckMesh(ShipView *ship) {
    SCNGeometry *mesh = ship.model.geometry;
    SCNGeometrySource *vertices = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    SCNGeometrySource *normals = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
    SCNGeometrySource *uv = [mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
    NSUInteger count = vertices.vectorCount;
    NSMutableData *normalBuffer = [NSMutableData dataWithLength:count * sizeof(simd_float3)];
    simd_float3 *direction = normalBuffer.mutableBytes;
    NSMutableData *useBuffer = [NSMutableData dataWithLength:count * sizeof(NSUInteger)];
    NSUInteger *uses = useBuffer.mutableBytes;
    BOOL checkUV = ship.definition->texture[0] != 0;
    BOOL missingUV = checkUV && !uv;
    NSUInteger badNormals = 0, badUV = 0, varied = 0, triangles = 0, shared = 0, unsupported = 0;
    for (NSUInteger i = 0; i < count; i++) {
        simd_float3 n = Vector(normals, i);
        float length = simd_length(n);
        if (!isfinite(length) || fabsf(length - 1) > .005f) badNormals++;
        direction[i] = length > 0 ? n / length : (simd_float3){NAN, NAN, NAN};
        if (checkUV) {
            float u = ReadComponent(uv, i, 0), v = ReadComponent(uv, i, 1);
            if (!isfinite(u) || !isfinite(v) || u < -.0001f || u > 1.0001f || v < -.0001f || v > 1.0001f)
                badUV++;
        }
    }
    for (SCNGeometryElement *element in mesh.geometryElements) {
        BOOL strip = element.primitiveType == SCNGeometryPrimitiveTypeTriangleStrip;
        if (!strip && element.primitiveType != SCNGeometryPrimitiveTypeTriangles) {
            unsupported++;
            continue;
        }
        for (NSUInteger i = 0; i < (NSUInteger)element.primitiveCount; i++) {
            NSUInteger start = strip ? i : 3 * i;
            NSUInteger a = Index(element, start), b = Index(element, start + 1), c = Index(element, start + 2);
            if (a >= count || b >= count || c >= count) {
                unsupported++;
                continue;
            }
            if (a == b || b == c || a == c) continue;
            triangles++;
            uses[a]++;
            uses[b]++;
            uses[c]++;
            if (simd_dot(direction[a], direction[b]) < .9999f ||
                simd_dot(direction[b], direction[c]) < .9999f ||
                simd_dot(direction[c], direction[a]) < .9999f) varied++;
        }
    }
    for (NSUInteger i = 0; i < count; i++)
        if (uses[i] > 1) shared++;
    printf("%s varying=%lu/%lu shared=%lu/%lu badNormals=%lu badUV=%lu/%lu missingUV=%d unsupported=%lu\n",
           ship.definition->name, varied, triangles, shared, count, badNormals, badUV,
           checkUV ? count : 0, missingUV, unsupported);
    return varied && shared && !badNormals && !badUV && !missingUV && !unsupported;
}

static Bounds ProjectShip(ShipView *ship, simd_float3x3 worldToCamera) {
    __block Bounds bounds = {{INFINITY, INFINITY, INFINITY}, {-INFINITY, -INFINITY, -INFINITY}};
    void (^includeGeometry)(SCNNode *, BOOL *) = ^(SCNNode *node, BOOL *stop) {
        SCNGeometrySource *vertices = [node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        for (NSUInteger i = 0; i < (NSUInteger)vertices.vectorCount; i++) {
            simd_float3 local = Vector(vertices, i);
            simd_float3 p = simd_mul(worldToCamera, [node simdConvertPosition:local toNode:nil]);
            bounds.min = simd_min(bounds.min, p);
            bounds.max = simd_max(bounds.max, p);
        }
    };
    includeGeometry(ship.model, NULL);
    // ShipView inserts propellers immediately after the hull.
    NSArray<SCNNode *> *children = ship.node.childNodes;
    for (int i = 0; i < ship.definition->propellerCount; i++)
        [children[i + 1] enumerateHierarchyUsingBlock:includeGeometry];
    return bounds;
}

static BOOL Capture(SCNRenderer *renderer, SceneKitRefresh *studio, ShipView *ship,
                    simd_float3 direction, CGSize size, NSString *path) {
    simd_float3 back = simd_normalize(direction);
    simd_float3 right = simd_normalize(simd_cross(simd_make_float3(0, 1, 0), back));
    simd_float3 up = simd_cross(back, right);
    simd_float3x3 cameraToWorld = simd_matrix(right, up, back);
    Bounds bounds = ProjectShip(ship, simd_transpose(cameraToWorld));
    if (!isfinite(bounds.min.x) || !isfinite(bounds.max.x)) return NO;

    simd_float3 center = (bounds.min + bounds.max) * .5f;
    simd_float3 span = bounds.max - bounds.min;
    double halfHeight = fmax(span.y, span.x * size.height / size.width) / (2 * .82);
    simd_float3 target = simd_mul(cameraToWorld, center);
    SCNNode *camera = studio.cameraNode;
    [studio setCamera:(RefCamera){
        .origin = target + back * (25 + span.z),
        .orientation = simd_quaternion(cameraToWorld),
        .focus = target,
    }];
    camera.camera.usesOrthographicProjection = YES;
    camera.camera.orthographicScale = halfHeight;
    camera.camera.projectionDirection = SCNCameraProjectionDirectionVertical;
    [camera simdLookAt:target];
    renderer.technique = nil;
    [SCNTransaction flush];

    NSImage *image = [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
    CGImageRef pixels = [image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!pixels) return NO;
    NSBitmapImageRep *bitmap = [[NSBitmapImageRep alloc] initWithCGImage:pixels];
    NSData *png = [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    return [png writeToFile:path atomically:YES];
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc < 3) {
            fprintf(stderr, "Usage: Review <absolute-output-dir | --check> <ship-id> [ship-id ...]\n");
            return 2;
        }
        NSString *directory = @(argv[1]);
        BOOL checkOnly = [directory isEqualToString:@"--check"];
        if (!checkOnly && !directory.isAbsolutePath) {
            fprintf(stderr, "Output directory must be absolute\n");
            return 2;
        }
        [Cmd setArguments:NSProcessInfo.processInfo.arguments];
        EngineRegisterPackages(EngineRegistry.shared);
        FSSetGame(@"Crosswind1944");

        CGSize size = CGSizeMake(1400, 940);
        SCNRenderer *renderer = nil;
        SceneKitRefresh *studio = nil;
        if (!checkOnly) {
            NSError *error = nil;
            if (![NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES
                                                           attributes:nil error:&error]) {
                fprintf(stderr, "%s\n", error.localizedDescription.UTF8String);
                return 1;
            }
            id<MTLDevice> device = MTLCreateSystemDefaultDevice();
            if (!device) {
                fprintf(stderr, "Metal device unavailable\n");
                return 1;
            }
            renderer = [SCNRenderer rendererWithDevice:device options:nil];
            studio = [[SceneKitRefresh alloc] initWithRenderer:renderer size:size];
            [studio buildStudio];
            renderer.scene = studio.scene;
            renderer.scene.background.contents = [NSColor colorWithSRGBRed:24.0/255 green:36.0/255 blue:51.0/255 alpha:1];
            renderer.pointOfView = studio.cameraNode;
            studio.cameraNode.camera.wantsHDR = NO;
        }

        NSArray<NSString *> *angles = @[@"front", @"rear", @"top", @"side"];
        const simd_float3 directions[] = {{.82, .76, -.86}, {-.82, .58, .86}, {0, 1, .055}, {1, .12, 0}};
        int status = 0;
        for (int argument = 2; argument < argc; argument++) {
            @autoreleasepool {
                NSString *identifier = @(argv[argument]);
                const ShipDef *definition = ShipDefNamed(identifier);
                if (!definition) {
                    fprintf(stderr, "Unknown ship %s\n", identifier.UTF8String);
                    status = 1;
                    continue;
                }
                ShipView *ship = [ShipView shipWithDefinition:definition smoke:NO];
                if (!ship.model.geometry || [ship.model.geometry isKindOfClass:SCNBox.class]) {
                    fprintf(stderr, "Missing ship mesh for %s\n", identifier.UTF8String);
                    status = 1;
                    continue;
                }
                if (checkOnly) {
                    if (!CheckMesh(ship)) status = 1;
                    continue;
                }
                [ship updateThrottle:0 boost:NO hull:1 alive:YES dt:0];
                [ship.exhaust setEnabled:NO];
                [renderer.scene.rootNode addChildNode:ship.node];
                for (NSUInteger i = 0; i < angles.count; i++) {
                    NSString *file = [NSString stringWithFormat:@"%@-%@.png", identifier, angles[i]];
                    NSString *path = [directory stringByAppendingPathComponent:file];
                    if (!Capture(renderer, studio, ship, directions[i], size, path)) {
                        fprintf(stderr, "Could not capture %s\n", path.fileSystemRepresentation);
                        status = 1;
                    }
                }
                [ship.node removeFromParentNode];
            }
        }
        return status;
    }
}
