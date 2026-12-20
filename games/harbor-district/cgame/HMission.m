#import "Harbor.h"

BOOL HarborMissionRecord(HarborMissionState *state, NSInteger stepCount, float time,
                         NSString *kind, NSString *target, HarborArrival arrival,
                         NSString *passenger, NSString *event, NSString *actor,
                         simd_float2 position, BOOL driving, float speed, NSSet<NSString *> *actors) {
    if (![kind isEqualToString:event]) return NO;
    if ([kind isEqualToString:@"arrive"]) {
        if (!arrival.hasZone || (arrival.requiresVehicle && arrival.vehicle != driving) ||
            !(simd_distance(position, arrival.zone) <= arrival.radius) ||
            (arrival.stop && !(fabsf(speed) < 2)) ||
            (passenger && ![actors containsObject:passenger])) return NO;
    } else if ([kind isEqualToString:@"photo"]) {
        if (!target || ![actors containsObject:target]) return NO;
    } else if (target || ![kind isEqualToString:@"drive"]) {
        if (![actor isEqualToString:target]) return NO;
    }
    state->stepBeganAt = time;
    if (++state->stepIndex == stepCount) {
        state->stepIndex = 0;
        state->missionIndex++;
    }
    return YES;
}

BOOL HarborMissionPromptVisible(HarborMissionState state, float time) {
    return time - state.stepBeganAt < 4;
}


static BOOL ValidStep(NSDictionary *step, NSSet *actors, NSSet *cars) {
    if (![step isKindOfClass:NSDictionary.class] || !HString(step[@"objective"])) return NO;
    for (NSString *key in @[@"showPrompt", @"stop", @"requireVehicle"])
        if (step[key] && !HBoolean(step[key])) return NO;
    for (NSString *key in @[@"requirePassenger", @"boardOnComplete", @"dropOnComplete"])
        if (step[key] && ![actors containsObject:step[key]]) return NO;
    NSString *kind = step[@"kind"], *target = step[@"target"];
    simd_float2 zone;
    if ((target && !HString(target)) || (step[@"zone"] && !HPoint(step[@"zone"], &zone)) ||
        (step[@"radius"] && !HNumber(step[@"radius"]))) return NO;
    if ([kind isEqual:@"drive"]) return !target || [cars containsObject:target];
    if ([kind isEqual:@"arrive"]) return step[@"zone"] && (!step[@"radius"] || [step[@"radius"] floatValue] > 0);
    return ([@[@"talk",@"board",@"photo"] containsObject:kind] && target && [actors containsObject:target]);
}

NSArray *HDecodeMissions(NSData *data, NSSet *actors, NSSet *cars, BOOL allowEmpty, NSError **error) {
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:error];
    if (![rows isKindOfClass:NSArray.class] || (!allowEmpty && !rows.count)) {
        HInvalid(error, @"Expected a mission list"); return nil;
    }
    NSMutableSet *ids = [NSMutableSet set];
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class] || !HString(row[@"id"]) ||
            [ids containsObject:row[@"id"]] || !HString(row[@"title"]) ||
            ![row[@"steps"] isKindOfClass:NSArray.class] || ![row[@"steps"] count]) {
            HInvalid(error, @"Invalid or duplicate mission"); return nil;
        }
        [ids addObject:row[@"id"]];
        for (NSMutableDictionary *step in row[@"steps"]) {
            // Optional quest fields may be absent or explicitly null.
            if ([step isKindOfClass:NSDictionary.class])
                [step removeObjectsForKeys:[step allKeysForObject:NSNull.null]];
            if (!ValidStep(step,actors,cars)) {
                HInvalid(error, [NSString stringWithFormat:@"Invalid step in mission %@", row[@"id"]]); return nil;
            }
        }
    }
    return rows;
}

@implementation HMissionLog {
    HarborMissionState _state;
}
- (instancetype)initWithDefinitions:(NSArray *)definitions {
    if ((self = [super init])) _definitions = [definitions copy];
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    HMissionLog *log = [[HMissionLog alloc] initWithDefinitions:_definitions];
    log->_state = _state;
    return log;
}
- (NSInteger)missionIndex { return _state.missionIndex; }
- (NSInteger)stepIndex { return _state.stepIndex; }
- (NSDictionary *)mission { return self.missionIndex < _definitions.count ? _definitions[self.missionIndex] : nil; }
- (NSDictionary *)step { return self.mission[@"steps"][self.stepIndex]; }
- (NSString *)promptAt:(float)time {
    NSDictionary *step = self.step;
    return [step[@"showPrompt"] boolValue] && HarborMissionPromptVisible(_state,time) ? step[@"objective"] : nil;
}
- (BOOL)record:(NSString *)kind actor:(NSString *)actor position:(simd_float2)p driving:(BOOL)driving
         speed:(float)speed actors:(NSSet *)actors time:(float)time {
    NSDictionary *step = self.step;
    if (!step || ![step[@"kind"] isEqual:kind]) return NO;
    HarborArrival arrival = { .radius = step[@"radius"] ? [step[@"radius"] floatValue] : 5,
        .requiresVehicle = step[@"requireVehicle"] != nil, .vehicle = [step[@"requireVehicle"] boolValue],
        .stop = [step[@"stop"] boolValue] };
    arrival.hasZone = HPoint(step[@"zone"], &arrival.zone);
    return HarborMissionRecord(&_state, [self.mission[@"steps"] count], time, step[@"kind"], step[@"target"],
                                arrival, step[@"requirePassenger"], kind, actor, p, driving, speed, actors);
}
@end
