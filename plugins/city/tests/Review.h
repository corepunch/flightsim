#pragma once
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "../../../games/harbor-district/cgame/Harbor.h"
#import "../../../sources/world/World.h"
#import "../src/City.h"
#import "../../city-authoring/render/CityRender.h"

static inline HWorld *ReviewWorld(NSURL *directory) {
    NSError *error = nil;
    HWorld *world = [[HWorld alloc] initWithDirectory:directory content:nil error:&error];
    NSCAssert(world, @"Cannot load survey: %@",error);
    return world;
}

static inline HRenderer *ReviewRendererWithCharacters(HWorld *world, WorldScene **sceneOut,
                                                       id<HCharacterVisualSource> characters) {
    SCNScene *scene = [SCNScene scene];
    SCNNode *camera = [SCNNode node];
    [scene.rootNode addChildNode:camera];
    WorldScene *worldScene = [[WorldScene alloc] initWithParent:scene.rootNode device:MTLCreateSystemDefaultDevice()];
    if (sceneOut) *sceneOut = worldScene;
    if (characters)
        return [[HRenderer alloc] initWithWorld:world scene:scene camera:camera parent:scene.rootNode
                                    worldScene:worldScene characters:characters];
    return [[HRenderer alloc] initWithWorld:world scene:scene camera:camera parent:scene.rootNode worldScene:worldScene];
}

static inline HRenderer *ReviewRenderer(HWorld *world, WorldScene **sceneOut) {
    return ReviewRendererWithCharacters(world,sceneOut,nil);
}

static inline NSArray<SCNNode *> *ReviewNodes(SCNNode *root, NSString *name) {
    return [root childNodesPassingTest:^BOOL(SCNNode *node, BOOL *stop) {
        return [node.name isEqualToString:name];
    }];
}

static inline NSInteger ReviewTriangles(SCNGeometry *geometry) {
    NSInteger count = 0;
    for (SCNGeometryElement *element in geometry.geometryElements) count += element.primitiveCount;
    return count;
}

static inline BOOL ReviewPlacement(LCCityMap *city, SCNNode *node, BOOL tree) {
    simd_float3 p = node.simdPosition;
    simd_int2 cell = [city cell:(simd_float2){p.x,p.z}];
    for (LCFixture *fixture in [city fixturesForKey:LCSurveyGridKey(city.grid,cell.x,cell.y)]) {
        if (!simd_equal(fixture.position,p)) continue;
        if (tree ? (fixture.kind == LCFixtureTree || fixture.kind == LCFixturePalm)
                 : fabsf(HShortAngle(fixture.yaw-node.simdEulerAngles.y)) < .001f) return YES;
    }
    return NO;
}

#import "../../buildings/scene-kit/LCScene.h"

static inline void ReviewRequire(BOOL condition,NSString *message) {
    if (!condition) [NSException raise:@"CityReview" format:@"%@",message];
}

static inline NSArray<SCNMaterial *> *ReviewPalette(LCCityMap *city) {
    id image = CFBridgingRelease(LCCityImageAtURL([city.directory URLByAppendingPathComponent:@"landcover.png"],0));
    ReviewRequire(image!=nil,@"Cannot open land cover");
    return LCCityPalette(city,image);
}

static inline LCElevation ReviewElevation(LCRegionalBuilding *plan,LCBuildingWall *wall,LCBuildingDetail level,
                                          LCMeshBatch *shell,LCMeshBatch *windows,LCWallContacts *contacts) {
    return (LCElevation){.plan=plan,.wall=wall,.shell=shell,.upper=windows,.street=windows,.balconies=shell,
                        .contacts=contacts,.detail=level};
}

static inline void ReviewSavePNG(NSBitmapImageRep *image,NSURL *url) {
    NSError *error;
    NSData *png = [image representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    BOOL saved = [png writeToURL:url options:0 error:&error];
    ReviewRequire(saved,[NSString stringWithFormat:@"Cannot save %@: %@",url.path,error]);
}
