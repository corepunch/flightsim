#pragma once

#import "../../../../plugins/tracks/Tracks.h"

NS_ASSUME_NONNULL_BEGIN

// MARK: - TrackLibrary
// Stock, career and generated circuit definitions.
@interface TrackLibrary : NSObject
@property(class, nonatomic, readonly, copy) NSArray<TrackDefinition *> *all, *career;
+ (TrackDefinition *)generatedSeed:(uint64_t)seed;
@end

NS_ASSUME_NONNULL_END
