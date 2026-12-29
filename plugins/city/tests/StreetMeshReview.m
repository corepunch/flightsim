#import "../render/CityRender.h"
#import "../../buildings/src/LCBuilding.h"

// Draw through the Metal vertex descriptor. CPU geometry-source data cannot
// verify the packed normal, half precision attributes or material assignment.
static void CheckStreetMesh(SCNRenderer *renderer, uint32_t count) {
    LCMeshBatch *batch = [LCMeshBatch new];
    simd_float3 points[] = {{-.9f,-.7f,0},{-.1f,-.7f,0},{-.5f,.7f,0},
                            {.1f,-.7f,0},{.9f,-.7f,0},{.5f,.7f,0}};
    for (uint32_t i=0; i<count; i++) {
        simd_float3 p = i<3 ? points[i] : i>=count-3 ? points[i-(count-6)] : (simd_float3){0};
        [batch vertex:p normal:(simd_float3){-.6f,0,.8f} uv:(simd_float2){2211.125f,2}
                color:(simd_float4){.5f,6,3.125f,.25f}];
    }
    [batch triangle:0 a:0 b:1 c:2];
    [batch triangle:1 a:count-3 b:count-2 c:count-1];
    SCNMaterial *left = [SCNMaterial material];
    left.lightingModelName = SCNLightingModelConstant;
    left.diffuse.contents = [NSColor colorWithSRGBRed:1 green:0 blue:0 alpha:1];
    left.shaderModifiers = @{SCNShaderModifierEntryPointGeometry:
        @"#pragma body\n"
         "if (distance(_geometry.normal, float3(-.6,0,.8)) > .003 || "
         "    distance(_geometry.texcoords[0], float2(2211.125,2)) > .001 || "
         "    distance(_geometry.color, float4(.5,6,3.125,.25)) > .001) _geometry.position.x += 8.0;\n"
         "_geometry.color = float4(1.0);"};
    SCNMaterial *right = [left copy];
    right.diffuse.contents = [NSColor colorWithSRGBRed:0 green:1 blue:0 alpha:1];
    SCNNode *cell = LCStreetMeshNode(batch.mesh,@[left,right],renderer.device);
    SCNGeometry *mesh = cell.geometry;
    NSCAssert(mesh.geometryElementCount==2,@"One element per material");
    for (NSUInteger i=0; i<2; ++i) {
        SCNGeometryElement *element = [mesh geometryElementAtIndex:i];
        NSCAssert(element.primitiveCount==1,@"Wrong material triangle count");
        NSCAssert(element.bytesPerIndex==(count==65536 ? 2 : 4),@"Wrong index width");
    }
    for (SCNGeometrySource *stream in mesh.geometrySources)
        NSCAssert(stream.dataStride==32 && stream.vectorCount==count,@"Wrong vertex layout");
    SCNVector3 low, high;
    NSCAssert([mesh getBoundingBoxMin:&low max:&high] && low.x==-.9f && high.x==.9f,@"Missing culling bounds");

    [renderer.scene.rootNode addChildNode:cell];
    NSImage *frame = [renderer snapshotAtTime:0 withSize:CGSizeMake(64,64) antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *pixels = [NSBitmapImageRep imageRepWithData:frame.TIFFRepresentation];
    NSInteger x = pixels.pixelsWide/4, y = pixels.pixelsHigh/2;
    NSColor *a = [[pixels colorAtX:x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSColor *b = [[pixels colorAtX:3*x y:y] colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
    NSCAssert(a.redComponent-a.greenComponent>.7 && b.greenComponent-b.redComponent>.7,
              @"Street materials at %u vertices: %@ / %@",count,a,b);
    [cell removeFromParentNode];
}

int main(void) {
    @autoreleasepool {
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        renderer.scene = [SCNScene scene];
        SCNNode *camera = [SCNNode node];
        camera.camera = [SCNCamera camera];
        camera.camera.usesOrthographicProjection = YES;
        camera.camera.orthographicScale = 1;
        camera.position = SCNVector3Make(0,0,2);
        [renderer.scene.rootNode addChildNode:camera];
        renderer.pointOfView = camera;
        for (uint32_t count=65536; count<=65537; count++) @autoreleasepool {
            CheckStreetMesh(renderer,count);
        }
        puts("PASS: packed street attributes, bounds and material ranges at both index widths.");
    }
}
