#import "SkeletalCharacterMotion.h"
#import "HAction.h"

NS_ASSUME_NONNULL_BEGIN
// Harbor owns action meaning and physical anchors. The shared skeletal
// runtime receives only this explicit semantic request and actual speed.
SkeletalMotionRequest HCharacterRequest(HCharacterAction action);
NS_ASSUME_NONNULL_END
