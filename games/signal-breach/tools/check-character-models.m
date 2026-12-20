#import "ModelChecks.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSString *path = argc > 1 ? @(argv[1]) : @"models";
        NSURL *directory = [NSURL fileURLWithPath:path isDirectory:YES];
        const struct { NSString *name; NSUInteger bones; } actors[] = {
            {@"Skitter", 5}, {@"Sentry", 5}, {@"Titan", 13}, {@"Roller", 1}
        };
        for (size_t i = 0; i < sizeof(actors) / sizeof(actors[0]); i++) {
            NSString *actor = actors[i].name;
            NSURL *url = [[directory URLByAppendingPathComponent:actor] URLByAppendingPathExtension:@"usdz"];
            SCNNode *root = LoadScene(url, nil).rootNode;
            CheckArmor(root, actors[i].bones, actor);
            SCNNode *armor = [root childNodeWithName:@"Armor" recursively:YES];
            SCNNode *extra = SkeletalCopyMesh(armor);
            Require(extra.geometry != armor.geometry && [extra.skinner.bones isEqualToArray:armor.skinner.bones],
                    @"A second material pass needs independent geometry and the same live joints");
            extra.name = @"SecondMesh";
            [root addChildNode:extra];
            SCNNode *clone = SkeletalCloneRig(root);
            CheckArmor(clone, actors[i].bones, [actor stringByAppendingString:@" clone"]);
            SCNSkinner *primary = [clone childNodeWithName:@"Armor" recursively:YES].skinner;
            SCNSkinner *secondary = [clone childNodeWithName:extra.name recursively:YES].skinner;
            Require([primary.bones isEqualToArray:secondary.bones], @"Meshes must share cloned joints in bind order");
            printf("%s: %lu bones and diffuse atlas\n", actor.UTF8String, (unsigned long)actors[i].bones);
        }
    }
    return 0;
}
