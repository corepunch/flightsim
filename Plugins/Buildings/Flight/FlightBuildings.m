#import "FlightBuildings.h"
#import "../src/LCPlatform.h"
#import "Shared.h"

static void SetTerrainTexture(SCNMaterialProperty *slot, NSURL *image, SCNWrapMode wrap) {
    slot.contents = image;
    slot.wrapS = slot.wrapT = wrap;
    slot.mipFilter = SCNFilterModeLinear;
    slot.maxAnisotropy = 8;
}

enum { BuildingPaletteCount = 16 };

static float BuildingNumber(NSArray *values, NSUInteger index) {
    id value = index < values.count ? values[index] : nil;
    return [value isKindOfClass:NSNumber.class] ? [value floatValue] : NAN;
}

static BOOL BuildingPoint(id value, simd_float2 *point) {
    if (![value isKindOfClass:NSArray.class] || [value count] != 2) return NO;
    *point = simd_make_float2(BuildingNumber(value, 0), BuildingNumber(value, 1));
    return isfinite(point->x) && isfinite(point->y);
}

static BOOL BuildingIndex(NSArray *values, NSUInteger slot, NSUInteger count, uint32_t *index) {
    float value = BuildingNumber(values, slot);
    if (!(value >= 0 && value < count && value == floorf(value))) return NO;
    *index = (uint32_t)value;
    return YES;
}

static LCFootprint ReadFootprint(id json, NSUInteger paletteCount) {
    NSArray *points = JSONArray(json, @"points");
    NSArray *walls = JSONArray(json, @"walls");
    NSArray *roof = JSONArray(json, @"roofTriangles");
    int outlineCount = JSONInt(json, @"outlineCount", 0);
    int front = JSONInt(json, @"front", -1);
    int tint = JSONInt(json, @"tint", -1);
    float height = JSONFloat(json, @"height", 0);
    if (points.count < 3 || roof.count < 3 || roof.count % 3 || outlineCount < 3 ||
        (NSUInteger)outlineCount > walls.count || front < -1 || front >= outlineCount ||
        tint < 0 || (NSUInteger)tint >= paletteCount || !(height > 0) || !isfinite(height))
        return (LCFootprint){0};

    NSMutableData *positions = [NSMutableData dataWithLength:points.count * sizeof(simd_float2)];
    simd_float2 *position = positions.mutableBytes;
    for (id value in points) {
        if (!BuildingPoint(value, position++)) return (LCFootprint){0};
    }
    NSMutableData *edges = [NSMutableData dataWithLength:walls.count * sizeof(LCWall)];
    LCWall *wall = edges.mutableBytes;
    for (id edge in walls) {
        if (![edge isKindOfClass:NSArray.class] || ([edge count] != 2 && [edge count] != 3) ||
            !BuildingIndex(edge, 0, points.count, &wall->start) ||
            !BuildingIndex(edge, 1, points.count, &wall->end) || wall->start == wall->end)
            return (LCFootprint){0};
        wall->ridge = wall->end;
        if ([edge count] == 3 && !BuildingIndex(edge, 2, points.count, &wall->ridge))
            return (LCFootprint){0};
        wall++;
    }
    NSMutableData *triangles = [NSMutableData dataWithLength:roof.count * sizeof(uint32_t)];
    uint32_t *corner = triangles.mutableBytes;
    for (NSUInteger i = 0; i < roof.count; i++) {
        if (!BuildingIndex(roof, i, points.count, corner + i)) return (LCFootprint){0};
    }

    LCFootprint plan = {
        .points = positions, .walls = edges, .roofTriangles = triangles, .outlineCount = outlineCount,
        .front = front, .tint = tint, .height = height,
    };
    NSDictionary *gable = JSONObject(json, @"gable");
    if (gable) {
        plan.rise = JSONFloat(gable, @"rise", 0);
        plan.halfSpan = JSONFloat(gable, @"halfSpan", 0);
        if (!isfinite(plan.rise) || !isfinite(plan.halfSpan) || !(plan.rise > 0 && plan.halfSpan > 0) ||
            !BuildingPoint(JSONArray(gable, @"center"), &plan.ridgeCenter) ||
            !BuildingPoint(JSONArray(gable, @"normal"), &plan.ridgeNormal))
            return (LCFootprint){0};
    }
    return plan;
}

static SCNMaterial *BuildingMaterial(void) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelPhysicallyBased;
    material.roughness.contents = @1;
    material.metalness.contents = @0;
    return material;
}

static SCNNode *SurveyBuildings(NSURL *plans, NSURL *groundImage, NSURL *buildingTextures, float width, LCGround ground) {
    NSData *data = [NSData dataWithContentsOfURL:plans];
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL] : nil;
    NSArray *palette = JSONArray(json, @"palette"), *buildings = JSONArray(json, @"buildings");
    if (JSONInt(json, @"version", 0) != 1 || !palette.count || palette.count > BuildingPaletteCount || !buildings.count) {
        NSLog(@"Terrain: invalid building plans at %@", plans.path);
        return nil;
    }
    NSMutableArray<LCColor *> *colors = [NSMutableArray arrayWithCapacity:palette.count];
    for (id color in palette) {
        if (![color isKindOfClass:NSArray.class] || [color count] != 3) return nil;
        float r = BuildingNumber(color, 0), g = BuildingNumber(color, 1), b = BuildingNumber(color, 2);
        if (!(r >= 0 && r <= 255 && g >= 0 && g <= 255 && b >= 0 && b <= 255)) return nil;
        [colors addObject:[LCColor colorWithRed:r / 255 green:g / 255 blue:b / 255 alpha:1]];
    }

    LCSurface roofs = {0}, walls[BuildingPaletteCount][LCFinishCount] = {0};
    NSUInteger skipped = 0;
    for (id record in buildings) @autoreleasepool {
        LCFootprint plan = ReadFootprint(record, colors.count);
        if (plan.points) LCBuildFootprint(plan, width, ground, &roofs, walls[plan.tint]);
        else skipped++;
    }
    if (skipped) NSLog(@"Terrain: skipped %lu invalid building plans at %@", (unsigned long)skipped, plans.path);

    SCNNode *node = [SCNNode node];
    node.name = @"Terrain buildings";
    if (roofs.indices.length) {
        SCNMaterial *roof = BuildingMaterial();
        SetTerrainTexture(roof.diffuse, groundImage, SCNWrapModeClamp);
        SetTerrainTexture(roof.multiply, [buildingTextures URLByAppendingPathComponent:@"Roof.png"], SCNWrapModeRepeat);
        roof.multiply.mappingChannel = 1;
        [node addChildNode:LCSurfaceNode(roofs.vertices, roofs.indices, roof, YES)];
    }
    NSArray *facades = @[@"Front.png", @"Side.png", @"Entrance.png"];
    for (NSUInteger style = 0; style < LCFinishCount; style++) {
        NSURL *texture = [buildingTextures URLByAppendingPathComponent:facades[style]];
        SCNWrapMode wrap = style == LCEntrance ? SCNWrapModeClamp : SCNWrapModeRepeat;
        for (NSUInteger tint = 0; tint < colors.count; tint++) {
            LCSurface mesh = walls[tint][style];
            if (!mesh.indices.length) continue;
            SCNMaterial *wall = BuildingMaterial();
            wall.multiply.contents = colors[tint];
            SetTerrainTexture(wall.diffuse, texture, wrap);
            SetTerrainTexture(wall.emission, texture, wrap);
            wall.emission.intensity = 0.08;
            [node addChildNode:LCSurfaceNode(mesh.vertices, mesh.indices, wall, NO)];
        }
    }
    return node;
}


SCNNode *FlightBuildings(NSURL *plans, NSURL *groundImage, NSURL *textures, float width, LCGround ground) {
    if (!plans) return nil;
    if ([plans.pathExtension isEqualToString:@"json"]) {
        return SurveyBuildings(plans, groundImage, textures, width, ground);
    }
    NSURL *directory = plans.URLByDeletingLastPathComponent;
    NSError *error = nil;
    SCNScene *scene = [SCNScene sceneWithURL:plans options:nil error:&error];
    if (scene) {
        SCNNode *buildings = [scene.rootNode clone];
        buildings.name = @"Terrain buildings";
        [buildings enumerateHierarchyUsingBlock:^(SCNNode *child, BOOL *stop) {
            for (SCNMaterial *material in child.geometry.materials) {
                material.lightingModelName = SCNLightingModelPhysicallyBased;
                material.roughness.contents = @1;
                material.metalness.contents = @0;
                if ([material.name isEqualToString:@"terrain_roof"]) {
                    SetTerrainTexture(material.diffuse, groundImage, SCNWrapModeClamp);
                } else if ([material.name hasPrefix:@"wall_"]) {
                    NSURL *facade = [directory URLByAppendingPathComponent:[material.name stringByAppendingPathExtension:@"png"]];
                    if (![facade checkResourceIsReachableAndReturnError:NULL]) continue;
                    SCNWrapMode wrap = [material.name hasSuffix:@"_entry"] ? SCNWrapModeClamp : SCNWrapModeRepeat;
                    SetTerrainTexture(material.diffuse, facade, wrap);
                    SetTerrainTexture(material.emission, facade, wrap);
                    material.emission.intensity = 0.08;
                }
            }
        }];
        return buildings;
    } else {
        NSLog(@"Terrain: could not load buildings at %@: %@", plans.path, error);
    }
    return nil;
}
