#import "Checks.h"
#import <Metal/Metal.h>

static SCNNode *Part(SCNNode *root, NSString *name, float angle) {
    for (SCNNode *node in root.childNodes) {
        if ((!name || [node.geometry.name isEqual:name]) && (angle == 0 || simd_angle(node.simdOrientation) > angle)) return node;
    }
    return nil;
}

static SCNGeometry *Body(SCNNode *root) { return Part(root, @"Vehicle:body", 0).geometry; }
static SCNGeometry *Glass(SCNNode *root) { return Part(root, @"Vehicle:window", 0).geometry; }
static SCNGeometry *Wheel(SCNNode *root) { return root.childNodes[0].geometry; }
static SCNGeometry *Far(SCNGeometry *geometry) { return geometry.levelsOfDetail.firstObject.geometry; }

static CGImageRef Map(SCNMaterialProperty *property) {
    CGImageRef image = (__bridge CGImageRef)property.contents;
    HCheck(image);
    return image;
}

static BOOL Sized(CGImageRef image, size_t width, size_t height) {
    return CGImageGetWidth(image) == width && CGImageGetHeight(image) == height;
}

static CGImageRef Detail(SCNNode *root) {
    SCNMaterialProperty *property = [Body(root).firstMaterial valueForKey:@"panelDetail"];
    HCheck(property.mipFilter == SCNFilterModeLinear);
    return Map(property);
}

static NSData *Pixels(CGImageRef image) {
    return CFBridgingRelease(CGDataProviderCopyData(CGImageGetDataProvider(image)));
}

static BOOL Paint(SCNGeometry *body, uint32_t rgb) {
    CGColorRef actual = (__bridge CGColorRef)body.firstMaterial.diffuse.contents;
    CGColorRef expected = HVehicleCreatePaintColor(rgb);
    BOOL matches = actual && CGColorGetNumberOfComponents(actual) == CGColorGetNumberOfComponents(expected) &&
        memcmp(CGColorGetComponents(actual), CGColorGetComponents(expected),
               CGColorGetNumberOfComponents(expected) * sizeof(CGFloat)) == 0;
    CGColorRelease(expected);
    return matches;
}

static NSData *Positions(SCNGeometry *geometry) {
    SCNGeometrySource *source = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex][0];
    NSMutableData *data = [NSMutableData dataWithLength:source.vectorCount * sizeof(simd_float3)];
    simd_float3 *positions = data.mutableBytes;
    const uint8_t *bytes = source.data.bytes;
    for (NSInteger i = 0; i < source.vectorCount; i++) {
        for (int c = 0; c < 3; c++) {
            const void *value = bytes + source.dataOffset + i * source.dataStride + c * source.bytesPerComponent;
            if (source.bytesPerComponent == 8) {
                double d;
                memcpy(&d, value, sizeof(d));
                positions[i][c] = d;
            } else {
                float f;
                memcpy(&f, value, sizeof(f));
                positions[i][c] = f;
            }
        }
    }
    return data;
}

static void Damage(HVehicleArt *art, HVehicleMounted *mounted, HCarModel *model, uint32_t damage) {
    [art setDamage:damage model:model on:mounted departing:nil];
}

static NSArray<NSData *> *Sides(SCNNode *root) {
    CGImageRef map = Detail(root);
    NSUInteger stride = CGImageGetBytesPerRow(map);
    NSData *bytes = Pixels(map);
    return @[[bytes subdataWithRange:NSMakeRange(0, 96 * stride)],
             [bytes subdataWithRange:NSMakeRange(256 * stride, 96 * stride)]];
}

static NSValue *TreadPoint(simd_float3 position) {
    return [NSValue valueWithPoint:NSMakePoint(position.y, position.z)];
}

static void CheckSilhouette(HVehicleMounted *mounted, float radius) {
    SCNGeometry *near = Wheel(mounted.wheels[0]);
    for (SCNGeometry *geometry in @[near, Far(near)]) {
        SCNGeometrySource *stream = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
        HCheck(stream.vectorCount > 0 && stream.data.length == (NSUInteger)(stream.dataStride * stream.vectorCount));
        for (SCNGeometrySource *source in geometry.geometrySources) {
            HCheck(source.data == stream.data && source.vectorCount == stream.vectorCount && source.dataStride == stream.dataStride);
            HCheck(source.dataOffset + source.componentsPerVector * source.bytesPerComponent <= source.dataStride);
        }
        NSData *data = Positions(geometry);
        const simd_float3 *vertices = data.bytes;
        NSMutableSet<NSValue *> *tread = [NSMutableSet set];
        float bottom = INFINITY;
        for (NSUInteger i = 0; i < data.length / sizeof(*vertices); i++) {
            simd_float3 v = vertices[i];
            if (fabsf(simd_length(v.yz) - radius) < 0.00001) {
                [tread addObject:TreadPoint(v)];
                bottom = fminf(bottom, v.y);
            }
        }
        NSInteger count = 0;
        float sum = 0;
        for (NSValue *point in tread) if (fabs(point.pointValue.x - bottom) < 0.00001) {
            count++;
            sum += point.pointValue.y;
        }
        HCheck(count == 2 && fabsf(sum) < 0.00001);
        HCheck(radius + bottom <= (geometry == near ? 0.00551 : 0.01701));
        HCheck(geometry.geometryElements.count == 1);
        HCheck(geometry.geometryElements[0].primitiveCount == tread.count * (geometry == near ? 10 : 4));
    }
}

static void CheckBudget(HVehicleArt *art, HVehicleMounted *car, SCNNode *root, NSDictionary *model) {
    NSMutableArray<SCNGeometry *> *originals = [NSMutableArray array];
    for (SCNNode *wheel in car.wheels) [originals addObject:Wheel(wheel)];
    for (int far = 0; far <= 1; far++) {
        car.near.hidden = far;
        car.far.hidden = !far;
        for (NSUInteger i = 0; i < car.wheels.count; i++) {
            car.wheels[i].childNodes[0].geometry = far ? Far(originals[i]) : originals[i];
        }
        HVehicleBudget cost = HMeasureVehicle(root, far ? art.farTrim : art.nearTrim);
        printf("Closed %ld %s %ld %ld\n", (long)car.finish.livery, far ? "true" : "false",
               (long)(cost.body + cost.wheels), (long)cost.sections);
        HCheck(cost.wheels == (far ? 160 : 720));
        // The exporter records the shell before adding trim and the cabin.
        // Check the whole closed car as well, including its optional beacon.
        NSInteger shell = 0, closed = 0;
        for (NSDictionary *part in model[far ? @"farParts" : @"parts"]) {
            if ([part[@"material"] isEqual:@"engine"]) continue;
            NSInteger indices = [part[@"indices"] count], skin = [part[@"shellIndexCount"] integerValue];
            HCheck(skin >= 0 && skin <= indices && skin % 3 == 0 && indices % 3 == 0);
            shell += skin / 3;
            closed += indices / 3;
        }
        HCheck(shell > 0 && shell <= (far ? 800 : 1500));
        HCheck(cost.body == closed + (car.finish.livery == 4 ? 30 : 0));
        HCheck(cost.trim == (far ? 0 : 32) + (car.finish.livery == 4 ? 30 : 0));
        HCheck(cost.sections <= HSectionLimit);
    }
    car.near.hidden = NO;
    car.far.hidden = YES;
    for (NSUInteger i = 0; i < car.wheels.count; i++) car.wheels[i].childNodes[0].geometry = originals[i];
}

static HVehicleMounted *Mount(HVehicleArt *art, SCNNode *root, uint32_t paint, NSInteger disc, NSInteger livery, NSInteger wear) {
    return [art mountOn:root paint:paint disc:disc livery:livery wear:wear];
}

static NSArray<NSString *> *Names(NSURL *directory) {
    NSError *error;
    NSArray *names = [NSFileManager.defaultManager contentsOfDirectoryAtPath:directory.path error:&error];
    NSCAssert(names, @"%@", error);
    return names;
}

static HVehicleArt *Load(HVehicleArtLibrary *library, NSURL *directory, HCarModel *model) {
    NSError *error;
    HVehicleArt *art = [library loadDirectory:directory profile:model error:&error];
    NSCAssert(art, @"%@", error);
    return art;
}

static void CheckFiles(uint32_t damage, NSArray<NSString *> *paths) {
    NSArray *files = @[@"harbor-panel-sedan.json", @"harbor-panel-sedan-shade.png", @"harbor-panel-sedan-detail.png",
                       @"harbor-panel-sedan.jpg", @"harbor-car-reflection.jpg"];
    NSArray *shared = @[@"impact.png", @"window-trim.png", @"engine-bay.jpg", @"underbody.jpg", @"upholstery.jpg", @"Logos-0.png", @"Logos-1.png"];
    NSArray *rail = @[@"loop-coach.json", @"loop-coach.png"];
    NSURL *source = [NSURL fileURLWithPath:@"games/harbor-district/data/vehicles"];
    for (NSString *path in [@[source.path] arrayByAddingObjectsFromArray:paths]) {
        NSURL *directory = [NSURL fileURLWithPath:path];
        NSArray *names = Names(directory);
        NSCAssert(([[NSSet setWithArray:names] isEqual:[NSSet setWithArray:[files arrayByAddingObjectsFromArray:@[@"shared", @"lineup", @"rail"]]]]),
                  @"Unexpected vehicle resources in %@: %@", path, names);
        HCheck([[NSSet setWithArray:Names([directory URLByAppendingPathComponent:@"rail"])] isEqual:[NSSet setWithArray:rail]]);
        NSError *error;
        NSArray<HCarModel *> *profiles = [HCarModel lineupIn:directory error:&error];
        HCheck(profiles.count == 11);
        NSArray<HCarModel *> *buses = [HCarModel busesIn:directory error:&error];
        NSCAssert(buses, @"%@", error);
        NSMutableArray *lineup = [NSMutableArray arrayWithArray:@[@"fleet.json", @"buses.json"]];
        for (NSUInteger i = 0; i + 1 < profiles.count; i++) {
            for (NSString *suffix in @[@".json", @"-shade.png", @"-detail.png"]) {
                [lineup addObject:[profiles[i].identifier stringByAppendingString:suffix]];
            }
        }
        for (HCarModel *model in buses) [lineup addObject:[model.identifier stringByAppendingString:@".json"]];
        HCheck([[NSSet setWithArray:Names([directory URLByAppendingPathComponent:@"lineup"])] isEqual:[NSSet setWithArray:lineup]]);
        HCheck([[NSSet setWithArray:Names([directory URLByAppendingPathComponent:@"shared"])]
            isEqual:[NSSet setWithArray:[shared arrayByAddingObject:@"wheels"]]]);
        NSMutableArray *discs = [NSMutableArray array];
        for (int i = 0; i < 10; i++) [discs addObject:[NSString stringWithFormat:@"%d.png", i]];
        HCheck([[NSSet setWithArray:Names([directory URLByAppendingPathComponent:@"shared/wheels"])] isEqual:[NSSet setWithArray:discs]]);
        NSDictionary *folders = @{@"":files, @"lineup":lineup, @"shared":shared, @"shared/wheels":discs, @"rail":rail};
        for (NSString *folder in folders) for (NSString *file in folders[folder]) {
            NSString *name = [folder stringByAppendingPathComponent:file];
            NSData *built = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:name]];
            NSData *original = [NSData dataWithContentsOfURL:[source URLByAppendingPathComponent:name]];
            NSCAssert([built isEqual:original], @"Stale vehicle resource: %@", name);
        }
        HVehicleArtLibrary *library = [HVehicleArtLibrary new];
        for (HCarModel *model in buses) {
            HVehicleArt *art = Load(library, directory, model);
            HVehicleMounted *mounted = Mount(art, SCNNode.node, 0x407786, 0, -1, 0);
            CheckSilhouette(mounted, art.radius);
            [art setOpening:1 forPanel:HVehiclePanelFrontRight on:mounted];
            for (SCNNode *group in @[mounted.near, mounted.far]) {
                HCheck((Part(group, @"Vehicle:amber", 0) != nil) == (group == mounted.near));
                HCheck(Part(group, @"Vehicle:fascia", 0) && Part(group, @"Vehicle:tail", 0));
                HCheck(Part(group, nil, 1));
            }
            Damage(art, mounted, model, damage);
            HCheck(Detail(mounted.near) == Detail(mounted.far));
            HCheck(Sized(Map(Part(mounted.near, @"Vehicle:fascia", 0).geometry.firstMaterial.diffuse), 248, 40));
        }
        for (HCarModel *model in profiles) {
            HVehicleArt *art = Load(library, directory, model);
            HVehicleMounted *mounted = Mount(art, SCNNode.node, 0x407786, 0, 1, 3);
            CheckSilhouette(mounted, art.radius);
            [art setOpening:1 forPanel:HVehiclePanelFrontLeft on:mounted];
            for (SCNNode *group in @[mounted.near, mounted.far]) {
                SCNMaterial *material = Body(group).firstMaterial;
                NSString *shader = material.shaderModifiers[SCNShaderModifierEntryPointSurface];
                for (NSString *key in @[@"panelShade", @"panelDetail"]) {
                    HCheck(Sized(Map([material valueForKey:key]), 256, 256) && [shader containsString:[key stringByAppendingString:@".sample"]]);
                }
                HCheck([shader containsString:@"ink.a*printOpacity"] && [shader containsString:@"corrosion = edge*"]);
                HCheck(Part(group, nil, 0.1));
            }
        }
    }
}

static SCNMaterialProperty *SolidMap(uint8_t gray, uint8_t alpha) {
    uint8_t pixel[]={gray,gray,gray,alpha};
    NSBitmapImageRep *image=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:2 pixelsHigh:2 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO
        colorSpaceName:NSCalibratedRGBColorSpace bytesPerRow:8 bitsPerPixel:32];
    for (int i=0;i<4;i++) memcpy(image.bitmapData+i*4,pixel,4);
    return [SCNMaterialProperty materialPropertyWithContents:(__bridge id)image.CGImage];
}

// Render the production painted-body material (including its reflection and
// panel shader), with independently controllable AO inputs and just one light.
static float PaintResponse(SCNMaterial *production,BOOL ambient,float vertexAO,uint8_t panelShade) {
    SCNMaterial *material=[production copy];
    [material setValue:SolidMap(panelShade,255) forKey:@"panelShade"];
    [material setValue:SolidMap(0,0) forKey:@"panelDetail"];
    material.reflective.contents=NSColor.blackColor; // no environment contribution to the isolated test
    SCNScene *scene=[SCNScene scene]; scene.background.contents=NSColor.blackColor;
    SCNVector3 vertices[]={SCNVector3Make(-.45,.75,0),SCNVector3Make(.45,.75,0),
                          SCNVector3Make(.45,1.65,0),SCNVector3Make(-.45,1.65,0)};
    SCNVector3 normals[]={SCNVector3Make(0,0,1),SCNVector3Make(0,0,1),
                         SCNVector3Make(0,0,1),SCNVector3Make(0,0,1)};
    CGPoint uv[]={CGPointMake(0,0),CGPointMake(1,0),CGPointMake(1,1),CGPointMake(0,1)};
    simd_float4 color[4]; for (int i=0;i<4;i++) color[i]=(simd_float4){vertexAO,vertexAO,vertexAO,1};
    SCNGeometrySource *visibility=[SCNGeometrySource geometrySourceWithData:[NSData dataWithBytes:color length:sizeof(color)]
        semantic:SCNGeometrySourceSemanticColor vectorCount:4 floatComponents:YES componentsPerVector:4
        bytesPerComponent:4 dataOffset:0 dataStride:sizeof(*color)];
    uint16_t indices[]={0,1,2,0,2,3};
    SCNGeometry *g=[SCNGeometry geometryWithSources:@[[SCNGeometrySource geometrySourceWithVertices:vertices count:4],
        [SCNGeometrySource geometrySourceWithNormals:normals count:4],
        [SCNGeometrySource geometrySourceWithTextureCoordinates:uv count:4],visibility]
        elements:@[[SCNGeometryElement geometryElementWithData:[NSData dataWithBytes:indices length:sizeof(indices)]
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2 bytesPerIndex:2]]];
    g.firstMaterial=material;
    [scene.rootNode addChildNode:[SCNNode nodeWithGeometry:g]];
    SCNNode *light=[SCNNode node]; light.light=[SCNLight light];
    light.light.type=ambient?SCNLightTypeAmbient:SCNLightTypeDirectional; light.light.intensity=850;
    [scene.rootNode addChildNode:light];
    SCNNode *camera=[SCNNode node]; camera.camera=[SCNCamera camera];
    camera.camera.usesOrthographicProjection=YES; camera.camera.orthographicScale=1.1;
    camera.position=SCNVector3Make(0,1.2,2);
    [scene.rootNode addChildNode:camera];
    id<MTLDevice> device=MTLCreateSystemDefaultDevice(); HCheck(device);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:device options:nil]; r.scene=scene; r.pointOfView=camera;
    r.autoenablesDefaultLighting=NO;
    NSImage *shot=[r snapshotAtTime:0 withSize:CGSizeMake(64,64) antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *pixels=[NSBitmapImageRep imageRepWithData:shot.TIFFRepresentation];
    NSColor *c=[[pixels colorAtX:32 y:32] colorUsingColorSpace:NSColorSpace.deviceRGBColorSpace];
    return (c.redComponent+c.greenComponent+c.blueComponent)/3.f;
}

static void CheckVehicleAmbient(SCNMaterial *material) {
    float sun=PaintResponse(material,NO,1,210), sunVertex=PaintResponse(material,NO,.88f,210);
    float sunPanel=PaintResponse(material,NO,1,80);
    float shade=PaintResponse(material,YES,1,210), shadeVertex=PaintResponse(material,YES,.88f,210);
    float shadePanel=PaintResponse(material,YES,1,80);
    printf("Paint isolation, sun %.4f / %.4f / %.4f; ambient %.4f / %.4f / %.4f\n",
           sun,sunVertex,sunPanel,shade,shadeVertex,shadePanel);
    HCheck(sun>.08f && sun<.98f && shade>.08f);
    HCheck(fabsf(sun-sunVertex)<=2.f/255.f && fabsf(sun-sunPanel)<=2.f/255.f);
    HCheck(shadeVertex<shade-.005f && shadePanel<shade-.05f);
    puts("PASS: vehicle vertex visibility and panel AO affect ambient only; direct paint/specular unchanged.");
}

static void CheckTrafficGround(HCarModel *profile) {
    HCar *car = [[HCar alloc] initWithID:@"ramp" position:(simd_float2){0,0} yaw:0 style:0 model:profile];
    __block int samples = 0;
    float (^road)(simd_float2) = ^float(simd_float2 point) { samples++; return 4; };
    HCarGround flat = HFitCarGround(car, .2f, 0, road);
    HCheck(samples == 1 && flat.pose.columns[3].y == 4 && simd_length_squared(flat.travel) == 0);

    car.patrol = [HPatrol new];
    car.patrol.route = @[HBox((simd_float2){0,10}), HBox((simd_float2){0,-10})];
    car.patrol.next = 1;
    float heights[] = {2,4};
    car.patrol.heights = [NSData dataWithBytes:heights length:sizeof(heights)];
    car.travelHeight = @3;
    samples = 0;
    HCarGround far = HFitCarGround(car, .2f, 0, road);
    HCheck(samples == 0 && far.pose.columns[3].y == 3 && far.pose.columns[2].y < -.09f);
    HCarGround middle = HFitCarGround(car, .2f, .5f, road);
    HCarGround near = HFitCarGround(car, .2f, 1, road);
    HCheck(samples == 24 && fabsf(middle.pose.columns[3].y - 3.5f) < .001f);
    HCheck(far.pose.columns[2].y < middle.pose.columns[2].y && middle.pose.columns[2].y < near.pose.columns[2].y);
    HCheck(near.pose.columns[3].y == 4);
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        HVehicleArtLibrary *fleet = [HVehicleArtLibrary new];
        HCarModel *profile = HCarModel.sedan;
        CheckTrafficGround(profile);
        HVehicleArt *art = [fleet required:profile];
        HCheck(fabs(art.floorPan.center.y - 0.262) < 0.001);
        HCheck(fabs(art.floorPan.extent.x - 0.934) < 0.001 && fabs(art.floorPan.extent.y - 2.309) < 0.001);
        HVehicleMounted *teal = Mount(art, SCNNode.node, 0x407786, 0, -1, 0);
        CheckVehicleAmbient(Body(teal.near).firstMaterial);
        HVehicleMounted *blue = Mount(art, SCNNode.node, 0x344D86, 0, -1, 0);
        HVehicleMounted *red = Mount(art, SCNNode.node, 0x8B303A, 0, -1, 0);
        HCheck(Paint(Body(teal.near), 0x407786) && Paint(Body(blue.near), 0x344D86) && Paint(Body(red.far), 0x8B303A));
        HCheck([Body(red.near) geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count == 1);
        HCheck([[Body(teal.near) geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject.data
            isEqual:[Body(red.near) geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].firstObject.data]);
        for (SCNNode *lod in @[red.near, red.far, blue.near, blue.far]) {
            SCNMaterial *paint = Body(lod).firstMaterial;
            NSArray *faces = paint.reflective.contents;
            HCheck(faces.count == 6);
            for (id face in faces) HCheck(Sized((__bridge CGImageRef)face, 64, 64));
            HCheck(paint.reflective.intensity > 0 && paint.shaderModifiers[SCNShaderModifierEntryPointFragment]);
        }
        [art repaint:blue to:0x6C7541];
        HCheck(Paint(Body(blue.near), 0x6C7541) && Paint(Body(blue.far), 0x6C7541) && Paint(Body(red.near), 0x8B303A));
        NSUInteger closedNear = blue.near.childNodes.count, closedFar = blue.far.childNodes.count;
        for (HVehiclePanel panel = HVehiclePanelHood; panel <= HVehiclePanelRearRight; panel++) {
            [art setOpening:0.75 forPanel:panel on:blue];
            HCheck(Part(blue.near, nil, 0.1) && Part(blue.far, nil, 0.1));
            [art setOpening:0 forPanel:panel on:blue];
            HCheck(blue.near.childNodes.count == closedNear && blue.far.childNodes.count == closedFar);
        }
        NSArray *parts = @[@"Vehicle:rubber", @"Vehicle:engine", @"Vehicle:underbody", @"Vehicle:interior"];
        const size_t widths[] = {32, 256, 128, 128}, heights[] = {4, 256, 256, 128};
        for (SCNNode *root in @[blue.near, blue.far]) for (int i = 0; i < 4; i++) {
            SCNGeometry *section = Part(root, parts[i], 0).geometry;
            HCheck([section geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count);
            HCheck(Sized(Map(section.firstMaterial.diffuse), widths[i], heights[i]));
            HCheck(Part(red.near, section.name, 0).geometry.firstMaterial == section.firstMaterial);
        }

        // A parked twin retains the shared mesh. A remount reproduces both wreck LODs.
        CGImageRef factory = Detail(teal.near);
        HVehicleMounted *wreck = Mount(art, SCNNode.node, 0x407786, 0, -1, 0);
        HVehicleMounted *restored = Mount(art, SCNNode.node, 0x407786, 0, -1, 0);
        simd_float2 front = {0, -2.4}, backward = {0, 1};
        uint32_t damage = HDamageStrike(0, front, backward, 8, profile);
        Damage(art, wreck, profile, damage);
        NSArray *originals = @[teal.near, teal.far], *wrecks = @[wreck.near, wreck.far], *copies = @[restored.near, restored.far];
        for (int i = 0; i < 2; i++) {
            SCNNode *root = wrecks[i], *original = originals[i];
            HCheck(Part(root, nil, 0.1));
            HCheck(![Positions(Body(root)) isEqual:Positions(Body(original))]);
            HCheck([Glass(root) geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count == 1);
            CGImageRef map = Detail(root), pane = Map(Glass(root).firstMaterial.diffuse);
            HCheck(map == Detail(wreck.near) && Sized(map, 256, 512));
            HCheck(pane == Map(Glass(wreck.near).firstMaterial.diffuse));
            NSData *pixels = Pixels(pane);
            NSUInteger half = pixels.length / 2;
            HCheck(![[pixels subdataWithRange:NSMakeRange(0, half)]
                isEqual:[pixels subdataWithRange:NSMakeRange(pixels.length - half, half)]]);
            NSArray<SCNGeometry *> *hit = @[Body(root), Glass(root)], *clean = @[Body(original), Glass(original)];
            for (int j = 0; j < 2; j++) {
                NSString *a = hit[j].firstMaterial.shaderModifiers[SCNShaderModifierEntryPointFragment];
                NSString *b = clean[j].firstMaterial.shaderModifiers[SCNShaderModifierEntryPointFragment];
                HCheck(a == b || [a isEqual:b]);
            }
            HCheck(Detail(original) == factory && CGImageGetHeight(factory) == 256);
        }
        damage = HDamageStrike(damage, front, backward, 6, profile);
        [art setDamage:damage model:profile on:wreck departing:^(HVehiclePanel panel, SCNNode *piece) {
            NSCAssert(NO, @"Hood detached on a minor follow-up");
        }];
        damage = HDamageStrike(damage, front, backward, 12, profile);
        damage = HDamageStrike(damage, (simd_float2){-1, -0.4}, (simd_float2){1, 0}, 12, profile);
        NSMutableArray *lost = [NSMutableArray array];
        for (int i = 0; i < 2; i++) [art setDamage:damage model:profile on:wreck departing:^(HVehiclePanel panel, SCNNode *piece) {
            HCheck(HMeasureVehicle(piece, 0).body > 0);
            [lost addObject:@(panel)];
        }];
        HCheck(lost.count == 2 && [[NSSet setWithArray:lost] isEqual:[NSSet setWithArray:@[@(HVehiclePanelHood), @(HVehiclePanelFrontLeft)]]]);
        Damage(art, restored, profile, damage);
        CGImageRef damaged = Detail(wreck.near);
        [art repaint:wreck to:0x344D86];
        HCheck(Detail(wreck.near) == damaged);
        HCheck([Pixels(damaged) isEqual:Pixels(Detail(restored.near))]);
        [art setOpening:1 forPanel:HVehiclePanelFrontLeft on:wreck];
        [art setOpening:1 forPanel:HVehiclePanelRearRight on:wreck];
        [art setOpening:0 forPanel:HVehiclePanelRearRight on:wreck];
        for (int i = 0; i < 2; i++) {
            SCNNode *root = wrecks[i], *copy = copies[i], *original = originals[i];
            root.hidden = copy.hidden = original.hidden = NO;
            HCheck([Positions(Body(root)) isEqual:Positions(Body(copy))]);
            NSString *a = Body(root).firstMaterial.shaderModifiers[SCNShaderModifierEntryPointFragment];
            NSString *b = Body(copy).firstMaterial.shaderModifiers[SCNShaderModifierEntryPointFragment];
            HCheck(a == b || [a isEqual:b]);
            HVehicleBudget cost = HMeasureVehicle(root, 0);
            HCheck(cost.body == HMeasureVehicle(copy, 0).body && cost.body < HMeasureVehicle(original, 0).body && !cost.moving);
            BOOL visibleEngine = NO;
            for (SCNNode *node in root.childNodes) {
                if (!node.hidden && [node.geometry.name isEqual:@"Vehicle:engine"]) {
                    visibleEngine = YES;
                    break;
                }
            }
            HCheck(visibleEngine);
        }
        teal.far.hidden = YES;
        Damage(art, restored, profile, 0);
        HCheck([Positions(Body(restored.near)) isEqual:Positions(Body(teal.near))]);
        HCheck(Glass(restored.near).firstMaterial == Glass(teal.near).firstMaterial && Detail(restored.near) == factory);
        // Both doors share paint UVs. Only the struck half should change.
        Damage(art, restored, profile, 5 << HDamageFrontLeftDoor);
        NSArray *left = Sides(restored.near);
        Damage(art, restored, profile, 5 << HDamageFrontRightDoor);
        NSArray *right = Sides(restored.near);
        HCheck(![left[0] isEqual:left[1]] && ![right[0] isEqual:right[1]] && [left[1] isEqual:right[0]]);
        HCheck(Glass(restored.near).firstMaterial == Glass(teal.near).firstMaterial);
        Damage(art, restored, profile, HDamageStrikeRoof(0, 10));
        for (int i = 0; i < 2; i++) {
            SCNVector3 minimum, maximum, originalMinimum, originalMaximum;
            HCheck([Body(copies[i]) getBoundingBoxMin:&minimum max:&maximum]);
            HCheck([Body(originals[i]) getBoundingBoxMin:&originalMinimum max:&originalMaximum]);
            HCheck(maximum.y < originalMaximum.y - 0.1 && minimum.y == originalMinimum.y);
        }

        NSMutableArray<SCNGeometry *> *styles = [NSMutableArray array];
        NSMutableSet<SCNMaterial *> *metals = [NSMutableSet set];
        for (int disc = 0; disc < 10; disc++) {
            HVehicleMounted *mounted = Mount(art, SCNNode.node, 0x407786, disc, -1, 0);
            SCNGeometry *geo = Wheel(mounted.wheels[0]), *far = Far(geo);
            for (SCNNode *wheel in mounted.wheels) HCheck(Wheel(wheel) == geo);
            HCheck(Sized(Map(geo.materials.lastObject.diffuse), 128, 128));
            HCheck(far.materials.lastObject == geo.materials.lastObject);
            HCheck(geo.geometryElements.count == 1 && far.geometryElements.count == 1);
            HCheck(geo.geometryElements[0].primitiveCount == 180 && far.geometryElements[0].primitiveCount == 40);
            NSString *surface = geo.firstMaterial.shaderModifiers[SCNShaderModifierEntryPointSurface];
            HCheck(surface && ![surface containsString:@"wheelAtlas"]);
            [styles addObject:geo];
            [metals addObject:geo.materials.lastObject];
        }
        HCheck(metals.count == 10);
        // The outer rubber slopes inward toward the smaller recessed disc.
        NSData *data = Positions(styles[0]);
        const simd_float3 *vertices = data.bytes;
        NSUInteger count = data.length / sizeof(*vertices);
        float hub = NAN, outer = -INFINITY, faceRadius = NAN, bead = INFINITY;
        NSMutableSet *face = [NSMutableSet set];
        for (NSUInteger i = 0; i < count; i++) {
            simd_float3 v = vertices[i];
            if (isnan(hub) && v.x > 0 && v.y == 0 && v.z == 0) hub = v.x;
            outer = fmaxf(outer, v.x);
        }
        for (NSUInteger i = 0; i < count; i++) {
            simd_float3 v = vertices[i];
            float radius = simd_length(v.yz);
            if (v.x == hub && (v.y != 0 || v.z != 0)) {
                if (isnan(faceRadius)) faceRadius = radius;
                [face addObject:TreadPoint(v)];
            }
            if (v.x == outer) bead = fminf(bead, radius);
        }
        HCheck(outer - hub > 0.02 && face.count == 18);
        float slope = (bead - faceRadius) / (outer - hub);
        HCheck(slope >= 0.7 && slope <= 1.5);
        SCNNode *testRoot = SCNNode.node;
        HVehicleMounted *sedan = Mount(art, testRoot, 0x407786, 0, -1, 0);
        NSString *file = [@"games/harbor-district/data/vehicles" stringByAppendingPathComponent:profile.identifier];
        NSData *asset = [NSData dataWithContentsOfFile:[file stringByAppendingPathExtension:@"json"]];
        NSDictionary *model = [NSJSONSerialization JSONObjectWithData:asset options:0 error:NULL];
        CheckBudget(art, sedan, testRoot, model);
        HVehicleBudget cost = HMeasureVehicle(testRoot, 0);
        [art setOpening:0.7 forPanel:HVehiclePanelFrontLeft on:sedan];
        HVehicleBudget open = HMeasureVehicle(testRoot, 0);
        HCheck(open.body + open.wheels == cost.body + cost.wheels && open.sections <= cost.sections + 6);
        HCheck(open.moving >= 1 && open.moving <= 137);
        [art setOpening:0.8 forPanel:HVehiclePanelHood on:sedan];
        open = HMeasureVehicle(testRoot, 0);
        HCheck(open.body + open.wheels == cost.body + cost.wheels + 18);
        [art setOpening:0 forPanel:HVehiclePanelFrontLeft on:sedan];
        HCheck(Part(sedan.near, nil, 0.1));
        [art setOpening:0 forPanel:HVehiclePanelHood on:sedan];
        HCheck(HMeasureVehicle(testRoot, 0).sections == cost.sections);
        int markedCount = 0, rustyCount = 0, wears = 0;
        BOOL rustyMarked = NO, cleanMarked = NO;
        for (int i = 0; i < 8; i++) {
            HCar *car = [[HCar alloc] initWithID:[NSString stringWithFormat:@"parked-%d", i]
                position:(simd_float2){0, 0} yaw:0 style:i + 2 model:profile];
            HVehicleFinish finish = HVehicleFinishForCar(car);
            markedCount += finish.livery >= 0;
            rustyCount += finish.wear == 3;
            rustyMarked |= finish.wear == 3 && finish.livery >= 0;
            cleanMarked |= finish.wear == 0 && finish.livery >= 0;
            wears |= 1 << finish.wear;
        }
        HCheck(markedCount == 3 && rustyCount == 2 && rustyMarked && cleanMarked && wears == 15);
        NSMutableSet *paints = [NSMutableSet set];
        for (int livery = 0; livery < 16; livery++) {
            uint32_t color = HVehicleLiveryPaint(livery);
            [paints addObject:@(color)];
            SCNNode *root = SCNNode.node;
            HVehicleMounted *marked = Mount(art, root, 0, 0, livery, 3);
            SCNNode *beacon = [root childNodeWithName:@"Vehicle:beacon" recursively:NO];
            BOOL police = livery == 4, clean = police || livery == 5 || livery == 12 || livery == 3;
            HCheck((beacon != nil) == police && marked.finish.wear == (clean ? 0 : 3));
            [art repaint:marked to:0xFFFFFF];
            for (SCNNode *group in @[marked.near, marked.far]) {
                SCNGeometry *geometry = Body(group);
                HCheck(Paint(geometry, color) && geometry.materials.count == (police ? 2 : 1));
                SCNMaterial *panel = geometry.materials.lastObject;
                NSString *shader = panel.shaderModifiers[SCNShaderModifierEntryPointSurface];
                HCheck(shader && [shader containsString:@"roadGrain"] == !clean);
                HCheck(Sized(Map([panel valueForKey:@"companySign"]), 256, 128));
            }
            if (police) {
                CheckBudget(art, marked, root, model);
                // Patrol lights sit on the authored roof even when a new
                // occupant fit changes the height of this car.
                float crown=-INFINITY;
                for (NSDictionary *part in model[@"parts"]) {
                    if (![part[@"material"] isEqual:@"body"]) continue;
                    NSArray *xyz=part[@"positions"];
                    for (NSUInteger j=0;j+2<xyz.count;j+=3)
                        if ([xyz[j] floatValue]==0) crown=fmaxf(crown,[xyz[j+1] floatValue]);
                }
                HCheck(isfinite(crown) && beacon.simdPosition.x==0 && fabsf(beacon.simdPosition.y-crown)<.00001f);
                for (HVehiclePanel panel = HVehiclePanelHood; panel <= HVehiclePanelRearRight; panel++) {
                    [art setOpening:0.7 forPanel:panel on:marked];
                    for (SCNNode *group in @[marked.near, marked.far]) {
                        HCheck(Paint(Part(group, @"Vehicle:body", 0.1).geometry, panel == HVehiclePanelHood ? color : 0xF5F6F5));
                    }
                    [art setOpening:0 forPanel:panel on:marked];
                }
            }
        }
        HCheck(paints.count == 16);
        const uint32_t trimColors[] = {0x070709, 0x303134, 0x545557, 0x737475};
        for (int wear = 0; wear < 4; wear++) {
            HVehicleMounted *mounted = Mount(art, SCNNode.node, 0x407786, 0, -1, wear);
            [art repaint:mounted to:0xAF5432];
            for (SCNNode *group in @[mounted.near, mounted.far]) {
                HCheck(Paint(Part(group, @"Vehicle:molding", 0).geometry, trimColors[wear]));
                SCNGeometry *mesh = Body(group);
                HCheck([mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count == 1);
                NSString *shader = mesh.firstMaterial.shaderModifiers[SCNShaderModifierEntryPointSurface];
                HCheck(shader && [shader containsString:@"roadGrain"] == (wear != 0));
            }
        }
        NSMutableArray *paths = [NSMutableArray array];
        for (int i = 1; i < argc; i++) [paths addObject:@(argv[i])];
        CheckFiles(damage, paths);

        // Raised left, raised right and a single wheel crossing a curb.
        HCar *parked = [[HCar alloc] initWithID:@"curb" position:(simd_float2){34, -37} yaw:1.22 style:0 model:profile];
        simd_float2 nose = HForward(parked.yaw);
        for (int side = -1; side <= 1; side += 2) for (int diagonal = 0; diagonal <= 1; diagonal++) {
            float (^height)(simd_float2) = ^float(simd_float2 point) {
                simd_float2 delta = point - parked.position;
                BOOL raised = side * simd_dot(delta, (simd_float2){-nose.y, nose.x}) > 0.4 && (!diagonal || simd_dot(delta, nose) > 0);
                return raised ? 1.13 : 1;
            };
            HCarGround road = HFitCarGround(parked, art.wheelWidth, 1, height);
            HCheck(road.pose.columns[0].y * side > 0.035);
            for (int i = 0; i < 4; i++) {
                simd_float3 wheel = [profile center:i];
                simd_float4 contact = simd_mul(road.pose, (simd_float4){wheel.x, road.travel[i], wheel.z, 1});
                HCheck(fabsf(contact.y - height(contact.xz)) < 0.001);
            }
        }

        HWorld *world = HTestWorld();
        WorldScene *worldScene;
        HRenderer *renderer = HTestRendererWithScene(world, &worldScene);
        world.photoMode = YES;
        [renderer updateWorld:world dt:0 viewport:CGSizeZero];
        BOOL flow = NO, parkedZero = NO;
        for (HCar *car in world.cars) {
            flow |= car.flow != nil;
            parkedZero |= [car.identifier isEqual:@"parked-0"];
        }
        HCheck(flow && parkedZero);
        // Through traffic outside the camera radius has no mounted model.
        worldScene.renderer = nil;
        for (HCar *car in world.cars) @autoreleasepool {
            world.player.position = car.position + (simd_float2){0, 5};
            [renderer updateWorld:world dt:0 viewport:CGSizeZero];
            NSArray<SCNNode *> *nearNodes = [renderer.scene.rootNode childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
                return [node.name isEqual:@"Vehicle:near"];
            }];
            SCNNode *root = nil;
            for (SCNNode *near in nearNodes) {
                if (simd_all(near.parentNode.simdPosition.xz == car.position)) {
                    root = near.parentNode;
                    break;
                }
            }
            HCheck(root);
            HCarGround road = HFitCarGround(car, [fleet required:car.model].wheelWidth, 1, ^float(simd_float2 point) {
                return [world.city surface:point from:car.travelHeight];
            });
            HCheck(simd_distance(root.simdTransform.columns[3], road.pose.columns[3]) < 0.001);
            HCheck(simd_distance(root.simdTransform.columns[0], road.pose.columns[0]) < 0.001);
            SCNNode *near = [root childNodeWithName:@"Vehicle:near" recursively:NO];
            SCNNode *far = [root childNodeWithName:@"Vehicle:far" recursively:NO];
            HCheck(near && far);
            NSArray<SCNNode *> *wheels = [root childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
                return [node.geometry.name isEqual:@"Vehicle:wheel"];
            }];
            HCheck(wheels.count == teal.wheels.count);
            for (int i = 0; i < wheels.count; i++) {
                simd_float3 hub = [car.model center:i] + (simd_float3){0, road.travel[i], 0};
                HCheck(simd_distance(wheels[i].parentNode.simdPosition, hub) < 0.001);
                HCheck(wheels[i].geometry.levelsOfDetail.count == 1 && wheels[i].geometry == wheels[0].geometry);
            }
            HCheck(![root childNodeWithName:@"Vehicle:contact:road" recursively:NO]);
            HVehicleFinish finish = HVehicleFinishForCar(car);
            HCheck([Pixels(Map(wheels[0].geometry.materials.lastObject.diffuse))
                isEqual:Pixels(Map(styles[finish.disc].materials.lastObject.diffuse))]);
            NSArray<SCNNode *> *lods = @[near, far];
            for (int i = 0; i < 2; i++) {
                SCNNode *lod = lods[i];
                world.player.position = car.position + (simd_float2){0, i == 0 ? 5 : 50};
                [renderer updateWorld:world dt:0 viewport:CGSizeZero];
                HCheck(!lod.hidden && near.hidden != far.hidden);
                SCNGeometry *mesh = Body(lod);
                HCheck(mesh && Paint(mesh, finish.paint));
                HCheck([mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].count == 1);
                HCheck([mesh geometrySourcesForSemantic:SCNGeometrySourceSemanticColor].count);
                HCheck(Part(lod, @"Vehicle:interior", 0));
                HCheck(Glass(lod) && Glass(lod).firstMaterial.transparency < 1);
            }
            printf("PASS: %s style %ld near/far, paint, AO, glass, wheel pivots and no blob shadow.\n",
                   car.identifier.UTF8String, (long)car.style);
        }
        puts("PASS: Solid paint, fixed liveries and wear verified on both LODs with unchanged baked AO.");
    }
}
