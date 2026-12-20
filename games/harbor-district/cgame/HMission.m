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
    id prompt = step[@"showPrompt"];
    if (prompt && !HBoolean(prompt) && ![prompt isEqual:@"always"]) return NO;
    for (NSString *key in @[@"stop", @"requireVehicle"])
        if (step[key] && !HBoolean(step[key])) return NO;
    for (NSString *key in @[@"requirePassenger", @"boardOnComplete", @"dropOnComplete"])
        if (step[key] && ![actors containsObject:step[key]]) return NO;
    NSString *kind = step[@"kind"], *target = step[@"target"];
    simd_float2 zone;
    if ((target && !HString(target)) || (step[@"zone"] && !HPoint(step[@"zone"], &zone)) ||
        (step[@"radius"] && (!HNumber(step[@"radius"]) || [step[@"radius"] floatValue] <= 0))) return NO;
    if ([kind isEqual:@"drive"]) return !target || [cars containsObject:target];
    if ([kind isEqual:@"arrive"]) return step[@"zone"] != nil;
    return ([@[@"talk",@"board",@"photo"] containsObject:kind] && target && [actors containsObject:target]);
}

NSArray *HDecodeMissions(NSData *data, NSSet *actors, NSSet *cars, BOOL allowEmpty, NSError **error) {
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:error];
    if (![rows isKindOfClass:NSArray.class] || (!allowEmpty && !rows.count)) {
        HInvalid(error, @"Expected a mission list"); return nil;
    }
    NSSet *missionKeys = [NSSet setWithArray:@[@"id", @"title", @"steps", @"timeLimit"]];
    NSSet *stepKeys = [NSSet setWithArray:@[@"kind", @"objective", @"showPrompt", @"target", @"zone", @"radius",
        @"requireVehicle", @"requirePassenger", @"stop", @"boardOnComplete", @"dropOnComplete"]];
    NSMutableSet *ids = [NSMutableSet set];
    for (NSDictionary *row in rows) {
        if (![row isKindOfClass:NSDictionary.class] || !HString(row[@"id"]) ||
            [ids containsObject:row[@"id"]] || !HString(row[@"title"]) ||
            ![[NSSet setWithArray:row.allKeys] isSubsetOfSet:missionKeys] ||
            ![row[@"steps"] isKindOfClass:NSArray.class] || ![row[@"steps"] count]) {
            HInvalid(error, @"Invalid or duplicate mission"); return nil;
        }
        [ids addObject:row[@"id"]];
        id limit = row[@"timeLimit"];
        if (limit && (!HNumber(limit) || [limit floatValue] <= 0 || [row[@"steps"] count] < 2)) {
            HInvalid(error, [NSString stringWithFormat:@"Invalid timeLimit in mission %@", row[@"id"]]); return nil;
        }
        NSInteger index = 0;
        for (NSMutableDictionary *step in row[@"steps"]) {
            index++;
            // Optional quest fields may be absent or explicitly null.
            if ([step isKindOfClass:NSDictionary.class]) {
                NSMutableSet *unknown = [NSMutableSet setWithArray:step.allKeys];
                [unknown minusSet:stepKeys];
                if (unknown.count) {
                    NSArray *keys = [unknown.allObjects sortedArrayUsingSelector:@selector(compare:)];
                    HInvalid(error, [NSString stringWithFormat:@"%@, step %ld: unknown field(s) %@", row[@"id"],
                                     (long)index, [keys componentsJoinedByString:@", "]]); return nil;
                }
                [step removeObjectsForKeys:[step allKeysForObject:NSNull.null]];
            }
            if (!ValidStep(step,actors,cars)) {
                HInvalid(error, [NSString stringWithFormat:@"Invalid step in mission %@ at %ld", row[@"id"], (long)index]); return nil;
            }
            // A timed route can rewind to its start without undoing any passenger transfers.
            if (limit && (![step[@"kind"] isEqual:@"arrive"] || step[@"boardOnComplete"] ||
                          step[@"dropOnComplete"] || step[@"requirePassenger"])) {
                HInvalid(error, @"Timed routes require arrival steps without passengers"); return nil;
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
    id show = step[@"showPrompt"];
    if (self.mission[@"timeLimit"] || [show isEqual:@"always"]) {
        NSString *clock = @"";
        if (_state.deadline) {
            float left = ceilf(fmaxf(0, _state.deadline - time));
            clock = [NSString stringWithFormat:@"  ·  %02.0f:%02.0f", floorf(left/60), fmodf(left,60)];
        }
        return [NSString stringWithFormat:@"%@%@\n%@", self.mission[@"title"], clock, step[@"objective"]];
    }
    return [show boolValue] && HarborMissionPromptVisible(_state,time) ? step[@"objective"] : nil;
}
- (BOOL)retryIfExpiredAt:(float)time {
    if (!_state.deadline || time < _state.deadline) return NO;
    _state = (HarborMissionState){ .missionIndex = _state.missionIndex, .stepBeganAt = time };
    return YES;
}
- (BOOL)record:(NSString *)kind actor:(NSString *)actor position:(simd_float2)p driving:(BOOL)driving
         speed:(float)speed actors:(NSSet *)actors time:(float)time {
    NSDictionary *step = self.step;
    if (!step || ![step[@"kind"] isEqual:kind] || (_state.deadline && time >= _state.deadline)) return NO;
    HarborArrival arrival = { .radius = step[@"radius"] ? [step[@"radius"] floatValue] : 5,
        .requiresVehicle = step[@"requireVehicle"] != nil, .vehicle = [step[@"requireVehicle"] boolValue],
        .stop = [step[@"stop"] boolValue] };
    arrival.hasZone = HPoint(step[@"zone"], &arrival.zone);
    if (!HarborMissionRecord(&_state, [self.mission[@"steps"] count], time, step[@"kind"], step[@"target"],
                             arrival, step[@"requirePassenger"], kind, actor, p, driving, speed, actors)) return NO;
    if (!_state.stepIndex) _state.deadline = 0;
    else if (_state.stepIndex == 1 && self.mission[@"timeLimit"])
        _state.deadline = time + [self.mission[@"timeLimit"] floatValue];
    return YES;
}
@end
