// Manual body review using the same materials, articulation and tires as traffic.
#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

static NSString *const TrafficID = @"harbor-panel-sedan";
static NSString *const TrafficPaint = @"488D9B";

typedef struct { __unsafe_unretained NSString *name; simd_float3 eye; } ReviewView;

static SCNGeometry *CopyGeometry(SCNGeometry *source) {
    SCNGeometry *copy = [SCNGeometry geometryWithSources:source.geometrySources elements:source.geometryElements];
    copy.name = source.name;
    copy.materials = source.materials;
    return copy;
}

// Give each triangle its own corner coordinates so the far edges remain hidden.
static SCNGeometry *Wireframe(SCNGeometry *source, SCNMaterial *material) {
    SCNGeometrySource *vertices = [source geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex][0];
    NSMutableData *positions = [NSMutableData data], *uv = [NSMutableData data], *indices = [NSMutableData data];
    const CGPoint corners[] = {{0, 0}, {1, 0}, {0, 1}};
    NSUInteger count = 0;
    for (SCNGeometryElement *element in source.geometryElements) {
        HCheck(element.primitiveType == SCNGeometryPrimitiveTypeTriangles && element.bytesPerIndex == 2);
        for (NSInteger i = 0; i < element.primitiveCount * 3; i++) {
            uint16_t index;
            memcpy(&index, (const uint8_t *)element.data.bytes + i * sizeof(index), sizeof(index));
            NSUInteger start = vertices.dataOffset + vertices.dataStride * index;
            [positions appendBytes:(const uint8_t *)vertices.data.bytes + start length:vertices.bytesPerComponent * 3];
            [uv appendBytes:&corners[i % 3] length:sizeof(CGPoint)];
            HCheck(count <= UINT16_MAX);
            uint16_t triangleIndex = (uint16_t)count++;
            [indices appendBytes:&triangleIndex length:sizeof(triangleIndex)];
        }
    }
    SCNGeometrySource *points = [SCNGeometrySource geometrySourceWithData:positions semantic:SCNGeometrySourceSemanticVertex
        vectorCount:count floatComponents:YES componentsPerVector:3 bytesPerComponent:vertices.bytesPerComponent
        dataOffset:0 dataStride:vertices.bytesPerComponent * 3];
    SCNGeometrySource *coordinates = [SCNGeometrySource geometrySourceWithTextureCoordinates:uv.bytes count:count];
    SCNGeometryElement *triangles = [SCNGeometryElement geometryElementWithData:indices
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:count / 3 bytesPerIndex:2];
    SCNGeometry *geometry = [SCNGeometry geometryWithSources:@[points, coordinates] elements:@[triangles]];
    material.lightingModelName = SCNLightingModelConstant;
    material.shaderModifiers = @{SCNShaderModifierEntryPointFragment:
        @"#pragma body\n"
         "float2 uv = _surface.diffuseTexcoord;\n"
         "float3 bary = float3(uv,1.0-uv.x-uv.y);\n"
         "float3 pixels = bary/max(fwidth(bary),float3(0.00001));\n"
         "float fill = smoothstep(0.0,0.88,min(pixels.x,min(pixels.y,pixels.z)));\n"
         "_output.color = float4(mix(float3(0.40,0.78,0.91),float3(0.014,0.046,0.068),fill),1.0);"};
    geometry.firstMaterial = material;
    return geometry;
}

static void Inspect(SCNNode *root, NSString *mode) {
    [root enumerateChildNodesUsingBlock:^(SCNNode *node, BOOL *stop) {
        SCNGeometry *geometry = node.geometry;
        if (!geometry) return;
        SCNMaterial *material = SCNMaterial.material;
        material.doubleSided = YES;
        if ([mode isEqual:@"wire"]) {
            node.geometry = Wireframe(geometry, material);
            return;
        }
        if ([mode isEqual:@"clay"]) material.diffuse.contents = [NSColor colorWithWhite:0.68 alpha:1];
        else material.shaderModifiers = @{SCNShaderModifierEntryPointFragment:
            @"#pragma body\n_output.color = float4(normalize(_surface.normal)*0.5+0.5,1.0);"};
        SCNGeometry *copy = CopyGeometry(geometry);
        copy.materials = @[material];
        node.geometry = copy;
    }];
}

static SCNNode *Light(SCNScene *scene, SCNLightType type, uint32_t rgb, CGFloat intensity) {
    SCNNode *node = SCNNode.node;
    node.light = SCNLight.light;
    node.light.type = type;
    node.light.color = CFBridgingRelease(HVehicleCreatePaintColor(rgb));
    node.light.intensity = intensity;
    [scene.rootNode addChildNode:node];
    return node;
}

static void Shuffle(NSMutableArray *values) {
    for (NSUInteger i = values.count; i > 1; i--) {
        [values exchangeObjectAtIndex:i - 1 withObjectAtIndex:arc4random_uniform((uint32_t)i)];
    }
}

static NSDictionary *Budget(SCNNode *root, NSInteger trim) {
    HVehicleBudget cost = HMeasureVehicle(root, trim);
    return @{@"body":@(cost.body), @"trim":@(cost.trim), @"wheels":@(cost.wheels),
             @"sections":@(cost.sections), @"moving":@(cost.moving)};
}

static NSInteger Total(NSDictionary *cost) {
    return [cost[@"body"] integerValue] + [cost[@"wheels"] integerValue];
}

static void Snapshot(SCNRenderer *renderer, NSURL *output, NSString *filename, simd_float3 eye, simd_float3 target) {
    @autoreleasepool {
        SCNNode *camera = renderer.pointOfView;
        camera.simdPosition = eye;
        [camera simdLookAt:target up:(simd_float3){0, 1, 0} localFront:(simd_float3){0, 0, -1}];
        NSImage *shot = [renderer snapshotAtTime:0 withSize:CGSizeMake(1100, 620) antialiasingMode:SCNAntialiasingModeMultisampling4X];
        NSBitmapImageRep *image = [NSBitmapImageRep imageRepWithData:shot.TIFFRepresentation];
        NSData *png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
        NSCAssert(png, @"No Metal snapshot for %@", filename);
        HCheck([png writeToURL:[output URLByAppendingPathComponent:filename] atomically:NO]);
    }
}

static NSData *WriteJSON(id value, NSURL *output, NSString *filename) {
    NSError *error;
    NSData *data = [NSJSONSerialization dataWithJSONObject:value options:NSJSONWritingFragmentsAllowed error:&error];
    NSCAssert(data, @"%@", error);
    HCheck([data writeToURL:[output URLByAppendingPathComponent:filename] atomically:NO]);
    return data;
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSArray *modes = @[@"--fleet", @"--wear", @"--catalog", @"--shuffle", @"--buses"];
        uint32_t damage = 0;
        BOOL damaged = NO;
        if (argc == 5 && strcmp(argv[3], "--damage") == 0) {
            char *end;
            errno = 0;
            unsigned long long parsed = strtoull(argv[4], &end, 10);
            const char *digits = argv[4][0] == '+' ? argv[4] + 1 : argv[4];
            damaged = !errno && end != digits && *end == '\0' && strspn(digits, "0123456789") == strlen(digits) && parsed <= UINT32_MAX;
            damage = (uint32_t)parsed;
        }
        if (!(damaged || argc == 3 || (argc == 4 && [modes containsObject:@(argv[3])]))) {
            fputs("Usage: review Models Views [--fleet | --wear | --catalog | --shuffle | --buses | --damage UInt32]\n", stderr);
            return 1;
        }
        NSString *mode = argc >= 4 ? @(argv[3]) : @"";
        BOOL comparison = [mode isEqual:@"--wear"], fleet = [mode isEqual:@"--fleet"], buses = [mode isEqual:@"--buses"];
        BOOL matched = argc == 3;
        NSURL *models = [NSURL fileURLWithPath:@(argv[1])], *output = [NSURL fileURLWithPath:@(argv[2])];
        NSError *error;
        HCheck([NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:&error]);
        NSURL *base = [NSURL fileURLWithPath:@"games/harbor-district"];
        NSURL *materials = [base URLByAppendingPathComponent:@"data/vehicles"];
        NSData *data = [NSData dataWithContentsOfURL:[base URLByAppendingPathComponent:@"tools/vehicles/vehicle-source/Lineup.json"]];
        HCheck(data);
        NSArray<NSDictionary *> *catalog = [NSJSONSerialization JSONObjectWithData:data options:0 error:&error];
        NSCAssert(catalog, @"%@", error);
        NSDictionary *traffic = @{@"id":TrafficID, @"name":@"Traffic sedan", @"type":@"In game", @"paint":TrafficPaint,
                                  @"profile":@{@"doors":@4, @"body":@"sedan"}};
        NSArray *examples = @[@"muelle", @"muelle", @"pico", @"bahia", @"regent", @"regent", @"muelle", @"estero",
                              @"coral", @"muelle", @"sierra", @"muelle", @"bahia", @"marlin", @"cayo", @"estero"];
        NSMutableDictionary *byID = [NSMutableDictionary dictionary];
        for (NSDictionary *example in catalog) if (!byID[example[@"id"]]) byID[example[@"id"]] = example;
        NSMutableArray<NSDictionary *> *cars = [NSMutableArray array];
        if (damaged) [cars addObject:traffic];
        else if (buses) {
            NSArray<HCarModel *> *profiles = [HCarModel busesIn:models.URLByDeletingLastPathComponent error:&error];
            NSCAssert(profiles, @"%@", error);
            for (HCarModel *model in profiles) {
                NSString *paint = [model.identifier isEqual:@"bus1"] ? @"008C94" : @"D54D2C";
                [cars addObject:@{@"id":model.identifier, @"name":model.identifier, @"type":@"Bus", @"paint":paint,
                                  @"profile":@{@"doors":@1, @"body":@"bus"}}];
            }
        } else if (comparison || fleet) {
            for (NSString *identifier in comparison ? @[@"muelle", @"muelle", @"muelle", @"muelle"] : examples) {
                NSDictionary *example = byID[identifier];
                NSCAssert(example, @"Missing model %@", identifier);
                [cars addObject:example];
            }
        } else {
            [cars addObject:traffic];
            [cars addObjectsFromArray:catalog];
        }

        SCNScene *scene = SCNScene.scene;
        SCNRenderer *renderer = [SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        renderer.scene = scene;
        SCNNode *camera = SCNNode.node;
        camera.camera = SCNCamera.camera;
        camera.camera.projectionDirection = SCNCameraProjectionDirectionVertical;
        camera.camera.fieldOfView = buses ? 21 : 12.5;
        [scene.rootNode addChildNode:camera];
        renderer.pointOfView = camera;
        SCNFloor *floor = SCNFloor.floor;
        floor.reflectivity = 0;
        floor.firstMaterial = SCNMaterial.material;
        id background = CFBridgingRelease(HVehicleCreatePaintColor(0xDFE4E9));
        floor.firstMaterial.diffuse.contents = background;
        floor.firstMaterial.specular.contents = NSColor.blackColor;
        SCNNode *floorNode = [SCNNode nodeWithGeometry:floor];
        [scene.rootNode addChildNode:floorNode];
        scene.background.contents = background;
        Light(scene, SCNLightTypeAmbient, 0xE5F0FF, 490);
        SCNNode *sun = Light(scene, SCNLightTypeDirectional, 0xFFF2E5, 850);
        sun.light.castsShadow = YES;
        sun.light.shadowMapSize = CGSizeMake(2048, 2048);
        sun.light.shadowRadius = 8;
        sun.light.shadowSampleCount = 16;
        sun.light.orthographicScale = 4;
        sun.light.shadowColor = [NSColor colorWithWhite:0 alpha:0.87];
        sun.simdPosition = (simd_float3){-4, 9, -3};
        [sun simdLookAt:(simd_float3){0, 0, 0}];
        const ReviewView views[] = {
            {@"side", {-15.7, 3.05, 0}}, {@"front", {-12.4, 4.3, -9.6}}, {@"rear", {-12.4, 4.3, 9.6}},
            {@"open", {buses ? 12.6 : -12.6, 5, -8.2}}, {@"hood", {-9, 12, -14}}, {@"opposite", {15.7, 3.05, 0}},
            {@"underbody", {-1, -23, -0.5}}, {@"street", {-32, 6, -18}}, {@"windshield", {0, 3, -12}}, {@"backlight", {0, 3, 12}}
        };
        NSArray *liveries = @[@"transport", @"plumbing", @"pizza", @"shuttle", @"police", @"taxi", @"electric", @"courier",
                              @"florist", @"laundry", @"tow", @"ice", @"hotel", @"radio", @"repair", @"news"];
        NSArray *wears = @[@"clean", @"dusty", @"worn", @"rusty"];
        const NSInteger exampleWear[] = {2, 3, 1, 0, 0, 0, 2, 1, 0, 1, 3, 1, 0, 2, 3, 1};
        NSMutableArray *paints = [NSMutableArray array], *discs = [NSMutableArray array], *finishes = [NSMutableArray array];
        for (NSInteger i = 0; i < cars.count; i++) {
            [paints addObject:cars[i][@"paint"]];
            [discs addObject:@(MAX(0, i - (fleet ? 0 : 1)) % 10)];
        }
        if ([mode isEqual:@"--shuffle"]) {
            Shuffle(paints);
            Shuffle(discs);
        }
        HCheck(!fleet || cars.count == liveries.count);
        for (NSInteger i = 0; i < cars.count; i++) {
            NSDictionary *car = cars[i];
            NSInteger livery = comparison ? 1 : fleet ? i : -1;
            NSInteger wear = comparison ? i : fleet ? exampleWear[i] : 0;
            NSString *identifier = comparison ? wears[wear] : livery >= 0 ? liveries[livery] : car[@"id"];
            NSString *color = livery >= 0 ? [NSString stringWithFormat:@"%06X", HVehicleLiveryPaint(livery)] : matched ? TrafficPaint : paints[i];
            NSMutableDictionary *finish = [@{@"id":identifier, @"model":car[@"id"],
                @"name":fleet || comparison ? identifier.capitalizedString : car[@"name"],
                @"type":fleet || comparison ? car[@"name"] : car[@"type"],
                @"paint":color, @"disc":comparison || buses ? @6 : matched || livery == 4 ? @0 : discs[i],
                @"wear":@(wear)} mutableCopy];
            if (livery >= 0) finish[@"logo"] = @(livery);
            [finishes addObject:finish];
        }

        NSMutableArray *reviews = [NSMutableArray array];
        for (NSUInteger i = 0; i < cars.count; i++) @autoreleasepool {
            NSDictionary *car = cars[i], *finish = finishes[i], *profile = car[@"profile"];
            NSInteger doors = profile[@"doors"] && profile[@"doors"] != NSNull.null ? [profile[@"doors"] integerValue] : 4;
            BOOL van = [profile[@"body"] isEqual:@"van"];
            NSString *identifier = car[@"id"], *finishID = finish[@"id"];
            NSURL *folder = [identifier isEqual:TrafficID] ? materials : models;
            NSURL *model = [folder URLByAppendingPathComponent:[identifier stringByAppendingString:@".json"]];
            NSError *artError;
            HVehicleArt *art = [[HVehicleArt alloc] initWithModelURL:model materials:materials error:&artError];
            NSCAssert(art, @"%@", artError);
            SCNNode *root = SCNNode.node;
            uint32_t paint = (uint32_t)strtoul([finish[@"paint"] UTF8String], NULL, 16);
            NSInteger logo = finish[@"logo"] ? [finish[@"logo"] integerValue] : -1;
            HVehicleMounted *mounted = [art mountOn:root paint:paint disc:[finish[@"disc"] integerValue] livery:logo wear:[finish[@"wear"] integerValue]];
            [scene.rootNode addChildNode:root];
            for (HVehiclePanel panel = HVehiclePanelHood; panel <= HVehiclePanelRearRight; panel++) {
                BOOL exists = buses ? panel == HVehiclePanelFrontRight : panel == HVehiclePanelHood ? !van :
                    doors == 4 || (panel != HVehiclePanelRearLeft && panel != HVehiclePanelRearRight);
                [art setOpening:0.7 forPanel:panel on:mounted];
                for (SCNNode *group in @[mounted.near, mounted.far]) {
                    BOOL opens = NO;
                    for (SCNNode *child in group.childNodes) opens |= simd_angle(child.simdOrientation) > 0.1;
                    HCheck(opens == exists);
                }
                [art setOpening:0 forPanel:panel on:mounted];
            }
            NSMutableArray<SCNGeometry *> *near = [NSMutableArray array], *far = [NSMutableArray array];
            for (SCNNode *wheel in mounted.wheels) {
                SCNGeometry *geometry = wheel.childNodes[0].geometry;
                [near addObject:geometry];
                [far addObject:geometry.levelsOfDetail.firstObject.geometry];
            }
            NSMutableDictionary *costs = [NSMutableDictionary dictionary];
            void (^snapshot)(NSString *, simd_float3, simd_float3) = ^(NSString *name, simd_float3 eye, simd_float3 target) {
                Snapshot(renderer, output, [NSString stringWithFormat:@"%@-%@.png", finishID, name], eye, target);
            };
            simd_float3 target = {0, 0.93, 0};
            if (damaged) [art setDamage:damage model:HCarModel.sedan on:mounted departing:nil];
            for (int distant = 0; distant <= 1; distant++) {
                NSInteger trim = distant ? art.farTrim : art.nearTrim;
                NSString *suffix = distant ? @"-far" : @"-near";
                mounted.near.hidden = distant;
                mounted.far.hidden = !distant;
                NSArray<SCNGeometry *> *geometries = distant ? far : near;
                for (NSUInteger wheel = 0; wheel < mounted.wheels.count; wheel++) {
                    mounted.wheels[wheel].childNodes[0].geometry = CopyGeometry(geometries[wheel]);
                }
                if (damaged) {
                    simd_float3 eye = (simd_float3){-8.2, 5.75, -12.7} * (distant ? 2.2f : 1);
                    for (NSString *side in @[@"front", @"rear"]) {
                        NSString *name = [side stringByAppendingString:suffix];
                        snapshot(name, [side isEqual:@"front"] ? eye : eye * (simd_float3){1, 1, -1}, target);
                        printf("%s %ld\n", name.UTF8String, (long)Total(Budget(root, trim)));
                    }
                    continue;
                }
                for (NSUInteger view = 0; view < sizeof(views) / sizeof(*views); view++) {
                    NSString *name = views[view].name;
                    if ([name isEqual:@"hood"] && (buses || van)) continue;
                    floorNode.hidden = [name isEqual:@"underbody"];
                    [art setOpening:[name isEqual:@"open"] ? 0.9 : 0 forPanel:buses ? HVehiclePanelFrontRight : HVehiclePanelFrontLeft on:mounted];
                    [art setOpening:[name isEqual:@"hood"] ? 0.85 : 0 forPanel:HVehiclePanelHood on:mounted];
                    NSString *key = [name stringByAppendingString:suffix];
                    costs[key] = Budget(root, trim);
                    snapshot(key, views[view].eye, target);
                }
                if (matched) {
                    simd_float3 hub = mounted.wheels[0].simdPosition;
                    NSString *wheel = [@"wheel" stringByAppendingString:suffix], *roof = [@"roof" stringByAppendingString:suffix];
                    costs[wheel] = Budget(root, trim);
                    snapshot(wheel, hub + (simd_float3){-3.65, 0.67, -2.36}, hub);
                    costs[roof] = Budget(root, trim);
                    snapshot(roof, (simd_float3){0, 22, 10}, target);
                    for (NSString *inspection in @[@"clay", @"wire", @"normals"]) {
                        NSString *key = [inspection stringByAppendingString:suffix];
                        costs[key] = Budget(root, trim);
                        SCNNode *clone = root.clone;
                        Inspect(clone, inspection);
                        root.hidden = YES;
                        [scene.rootNode addChildNode:clone];
                        snapshot(key, views[1].eye, target);
                        BOOL normals = [inspection isEqual:@"normals"], clay = [inspection isEqual:@"clay"];
                        NSString *extra = [(normals ? @"rearNormals" : clay ? @"overhead" : @"profile") stringByAppendingString:suffix];
                        costs[extra] = costs[key];
                        snapshot(extra, normals ? views[2].eye : clay ? (simd_float3){0, 22, 10} : views[0].eye, target);
                        [clone removeFromParentNode];
                        root.hidden = NO;
                    }
                }
            }
            [root removeFromParentNode];
            if (damaged) continue;
            [reviews addObject:@{@"finish":finish, @"wheelbase":@(art.wheelbase), @"radius":@(art.radius),
                                 @"doors":@(doors), @"costs":costs}];
            printf("%s %ld %ld\n", finishID.UTF8String, (long)Total(costs[@"side-near"]), (long)Total(costs[@"side-far"]));
        }
        if (damaged) return 0;
        WriteJSON(finishes, output, @"finishes.json");
        NSData *report = WriteJSON(reviews, output, @"review.json");
        NSMutableArray *sets = [NSMutableArray array];
        for (NSString *folder in @[@"Before", @"Buses", @"Catalog", @"Fleet", @"Wear"]) {
            NSURL *url = [output URLByAppendingPathComponent:[folder stringByAppendingPathComponent:@"review.json"]];
            if ([NSFileManager.defaultManager fileExistsAtPath:url.path]) {
                NSString *collection = [NSString stringWithContentsOfURL:url encoding:NSUTF8StringEncoding error:&error];
                NSCAssert(collection, @"%@", error);
                [sets addObject:[NSString stringWithFormat:@"%@:%@", folder, collection]];
            }
        }
        NSString *page = [NSString stringWithContentsOfURL:[base URLByAppendingPathComponent:@"tests/VehicleReview.html"]
                                                 encoding:NSUTF8StringEncoding error:&error];
        NSCAssert(page, @"%@", error);
        page = [page stringByReplacingOccurrencesOfString:@"__REVIEWS__" withString:[[NSString alloc] initWithData:report encoding:NSUTF8StringEncoding]];
        page = [page stringByReplacingOccurrencesOfString:@"__COLLECTIONS__" withString:
                [NSString stringWithFormat:@"{%@}", [sets componentsJoinedByString:@","]]];
        page = [page stringByReplacingOccurrencesOfString:@"__LIMITS__" withString:
                [NSString stringWithFormat:@"[%d,%d,%d]", HNearTarget, HFarTarget, HSectionLimit]];
        HCheck([page writeToURL:[output URLByAppendingPathComponent:@"index.html"] atomically:YES encoding:NSUTF8StringEncoding error:&error]);
    }
}
