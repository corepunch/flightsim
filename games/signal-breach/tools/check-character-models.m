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
            CheckArmor(BreachCloneRig(root), actors[i].bones, [actor stringByAppendingString:@" clone"]);
            printf("%s: %lu bones and diffuse atlas\n", actor.UTF8String, (unsigned long)actors[i].bones);
        }
    }
    return 0;
}
