#import <Foundation/Foundation.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN
@class HPerson,HCarPose,HCarModel;

// A value-only playback request. The renderer owns the chosen character and
// its anchor; both ordinary and exceptional actions use that same instance.
// Time/date, physical input and simulation are never changed by the decoder.
typedef NS_ENUM(NSInteger,HCharacterActionKind) {
    HCharacterActionInvalid, HCharacterActionIdle, HCharacterActionWalk,
    HCharacterActionRun, HCharacterActionJump, HCharacterActionJumpRunning, HCharacterActionPunch,
    HCharacterActionBench, HCharacterActionEnter, HCharacterActionExit,
    HCharacterActionSeatDriver, HCharacterActionSeatPassenger
};
typedef NS_ENUM(NSInteger,HCharacterActionClock) {
    HCharacterClockTime,       // authored looping time (idle)
    HCharacterClockDistance,   // shared locomotion driven by actual metres/s
    HCharacterClockNormalized,// simulation owns [0,1] action progress
    HCharacterClockHold        // hold exact authored seat endpoint
};
typedef NS_ENUM(NSInteger,HCharacterActionAnchor) {
    HCharacterAnchorGround, HCharacterAnchorDoorLeft,
    HCharacterAnchorDoorRight, HCharacterAnchorSeat
};
typedef struct {
    HCharacterActionKind kind;
    HCharacterActionClock clock;
    HCharacterActionAnchor anchor;
    float progress; // Only normalized/hold clocks use this, in source-forward time.
    float speed;    // Metres/s for distance clock, independent of appearance.
    NSUInteger profileIndex; // Index into the existing physical vehicle profiles.
    simd_float2 position; // Resolved ground-plane position, including blocked movement.
    float yaw, turn; // Facing, and the signed turn the controls still want.
} HCharacterAction;

HCharacterAction HCharacterActionForActor(HPerson * _Nullable actor);
HCharacterAction HCharacterActionForVehiclePose(HCarPose *pose,HCarModel *model);
HCharacterAction HCharacterActionForSeat(NSString * _Nullable profile,BOOL passenger);
// Legacy callers with an explicit old take name can still request *one*
// typed action. Reject unknown names, rather than silently selecting idle.
HCharacterAction HCharacterActionForTake(NSString *take,float progress);
NSString * _Nullable HCharacterActionSemantic(HCharacterAction action);
NS_ASSUME_NONNULL_END
