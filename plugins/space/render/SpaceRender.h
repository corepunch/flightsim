#pragma once
#import "Render.h"

// MARK: - CapitalView

// What a capital ship, station, prop or rock looks like: a clone of the
// asset's parts dressed in its style's hull materials. Destroyed subsystems
// are hidden by part index (EntityState.deadParts).
@interface CapitalView : NSObject <FlightCapitalRenderer>

+ (instancetype)viewWithModel:(NSString *)model;       // "cap:<asset>:<style>"
- (instancetype)initWithAsset:(NSString *)asset style:(NSString *)style;
+ (SCNNode *)prototypeForAsset:(NSString *)asset style:(NSString *)style;

@property (nonatomic, readonly) SCNNode *node;
@property (nonatomic, readonly) SCNNode *body;
@property (nonatomic, readonly) ModelInfo *info;
@property (nonatomic, readonly) NSArray<SCNNode *> *parts;
@property (nonatomic) uint64_t deadParts;

- (NSUInteger)countParts:(SubsystemKind)kind alive:(BOOL)aliveOnly;

@end
