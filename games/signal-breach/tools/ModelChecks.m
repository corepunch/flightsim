#import "ModelChecks.h"

void Require(BOOL condition, NSString *format, ...) {
    if (condition) return;
    va_list args;
    va_start(args, format);
    NSString *message = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    fprintf(stderr, "%s\n", message.UTF8String);
    exit(EXIT_FAILURE);
}

SCNScene *LoadScene(NSURL *url, NSDictionary *options) {
    NSError *error = nil;
    SCNScene *scene = [SCNScene sceneWithURL:url options:options error:&error];
    Require(scene != nil, @"Cannot load %@: %@", url.path, error.localizedDescription);
    return scene;
}

static void AppendNodes(SCNNode *node, NSMutableArray<SCNNode *> *nodes) {
    [nodes addObject:node];
    for (SCNNode *child in node.childNodes) AppendNodes(child, nodes);
}

NSArray<SCNNode *> *Hierarchy(SCNNode *root) {
    NSMutableArray *nodes = [NSMutableArray array];
    AppendNodes(root, nodes);
    return nodes;
}

void CheckArmor(SCNNode *root, NSUInteger boneCount, NSString *actor) {
    SCNNode *armor = [root childNodeWithName:@"Armor" recursively:YES];
    SCNSkinner *skin = armor.skinner;
    Require(skin != nil, @"Missing skinned armor: %@", actor);
    Require(skin.bones.count == boneCount, @"Unexpected skeleton: %@", actor);
    // A cloned skinner must refer to bones in the clone itself.
    NSHashTable *nodes = [NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality];
    for (SCNNode *node in Hierarchy(root)) [nodes addObject:node];
    for (SCNNode *bone in skin.bones) {
        Require([nodes containsObject:bone], @"Unexpected skeleton: %@ (%@)", actor, bone.name);
    }
    Require(armor.geometry.firstMaterial.diffuse.contents != nil, @"Missing atlas: %@", actor);
}
