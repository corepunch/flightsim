#pragma once
#import "Harbor.h"
#import "World.h"
@class HCharacterVisualLibrary;
NS_ASSUME_NONNULL_BEGIN

// A wholly separate local BSP loaded only at its compiled public address.
// The outdoor simulation remains authoritative and paused; neither this
// object nor its renderer owns/advances a second HWorld.
@interface HInteriorPortal : NSObject
@property(nonatomic,readonly) simd_float2 door, inward, stance;
@property(nonatomic,copy,readonly) NSString *identifier, *name;
+ (NSArray<HInteriorPortal *> *)portalsFromLayout:(NSDictionary *)layout;
- (BOOL)allowsEntry:(HWorld *)world;
@end

@interface HInterior : NSObject
@property(nonatomic,readonly) id<WorldMetalSurfaceRenderer> renderer;
@property(nonatomic,readonly) SCNNode *actors;
@property(nonatomic,readonly) simd_float3 position;
@property(nonatomic,readonly) float yaw;
@property(nonatomic,readonly) BOOL nearExit;
@property(nonatomic,readonly) NSDictionary *animationReceipt;
- (nullable instancetype)initWithPortal:(HInteriorPortal *)portal player:(HPerson *)player
                             characters:(HCharacterVisualLibrary *)characters device:(id<MTLDevice>)device error:(NSError **)error;
// Test/inspection uses the same fixed-tick controller as the live session.
- (BOOL)tick:(HarborInput)input dt:(float)dt; // YES: interact at the actual exit
- (void)publishToCamera:(nullable SCNNode *)camera dt:(float)dt;
@end
NS_ASSUME_NONNULL_END
