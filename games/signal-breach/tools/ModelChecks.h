#import "../cgame/BreachActors.h"
#import "Skeletal.h"

// MARK: - USDZ validation

void Require(BOOL condition, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);
SCNScene *LoadScene(NSURL *url, NSDictionary *options);
NSArray<SCNNode *> *Hierarchy(SCNNode *root);
void CheckArmor(SCNNode *root, NSUInteger boneCount, NSString *actor);
