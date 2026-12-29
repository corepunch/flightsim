#import "HCharacterAnimation.h"

SkeletalMotionRequest HCharacterRequest(HCharacterAction action) {
    return (SkeletalMotionRequest){
        HCharacterActionSemantic(action),
        (SkeletalMotionClock)action.clock,
        action.anchor,
        action.anchor==HCharacterAnchorGround,
        action.kind==HCharacterActionIdle,
        action.progress, action.speed
    };
}
