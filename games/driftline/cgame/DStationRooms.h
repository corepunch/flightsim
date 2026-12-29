#pragma once
#import <Foundation/Foundation.h>
#import <simd/simd.h>

// Simulation-owned room sensor. An entered name is the existing localisation
// key; nil marks departure from all authored rooms. Adjacent boxes may name
// the same room. The callback never executes a terminal interaction.
@interface DStationRooms : NSObject
- (instancetype)initWithZones:(NSArray *)zones entered:(void (^)(NSString *name))entered;
- (NSString *)nameAtSole:(simd_float3)position; // Read-only, including teleport/review queries.
- (void)sampleSole:(simd_float3)position;
@property(nonatomic,readonly) NSString *current;
@end
