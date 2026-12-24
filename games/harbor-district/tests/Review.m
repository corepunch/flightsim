#import "Checks.h"

HRenderer *HTestRendererWithScene(HWorld *world, WorldScene **outScene) {
    SCNScene *scene = [SCNScene scene];
    SCNNode *camera = [SCNNode node];
    [scene.rootNode addChildNode:camera];
    WorldScene *worldScene = [[WorldScene alloc] initWithParent:scene.rootNode];
    HRenderer *renderer = [[HRenderer alloc] initWithWorld:world scene:scene camera:camera
                                                   parent:scene.rootNode worldScene:worldScene];
    HCheck(renderer);
    if (outScene) *outScene = worldScene;
    return renderer;
}
