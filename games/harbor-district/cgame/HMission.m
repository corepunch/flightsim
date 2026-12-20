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
    for (NSString *key in @[@"moved", @"rejoin"])
        if (step[key] && !HString(step[key])) return NO;
    for (NSString *key in @[@"search", @"place", @"wrongZone"])
        if (step[key] && !HPoint(step[key], &zone)) return NO;
    if (step[@"requireCar"] && (![kind isEqual:@"arrive"] || ![cars containsObject:step[@"requireCar"]])) return NO;
    if (step[@"search"] && (!target || ![kind isEqual:@"drive"])) return NO;
    if (step[@"requireCar"] && step[@"requireVehicle"] && ![step[@"requireVehicle"] boolValue]) return NO;
    if (step[@"place"] && (!target || ![kind isEqual:@"talk"])) return NO;
    if (step[@"wrongZone"] && (!step[@"zone"] || !step[@"requireCar"])) return NO;
    NSArray *options = step[@"options"];
    BOOL talk = [kind isEqual:@"talk"];
    if (step[@"minimum"]) {
        id n = step[@"minimum"];
        if (![kind isEqual:@"arrive"] || ![options isKindOfClass:NSArray.class] || !HNumber(n) ||
            [n integerValue] < 1 || [n integerValue] >= options.count || [n doubleValue] != [n integerValue] ||
            !HString(step[@"bonus"]) || !HString(step[@"ending"])) return NO;
    }
    if (options) {
        if (![options isKindOfClass:NSArray.class] || options.count < 2 || options.count > 3 ||
            (!talk && ![kind isEqual:@"arrive"]) || target || step[@"zone"]) return NO;
        NSMutableSet *keys = [NSMutableSet set];
        for (NSDictionary *option in options) {
            if (![option isKindOfClass:NSDictionary.class] || !HString(option[@"text"]) ||
                option.count != (step[@"minimum"] ? 3 : 2)) return NO;
            id key = option[talk ? @"target" : @"zone"];
            if (!key || (talk ? ![actors containsObject:key] : !HPoint(key,&zone))) return NO;
            if (step[@"minimum"] && !HString(option[@"name"])) return NO;
            [keys addObject:key];
        }
        return keys.count == options.count;
    }
    if ([kind isEqual:@"load"]) return !target && !step[@"zone"] && step[@"radius"];
    if ([kind isEqual:@"drive"]) return !target || [cars containsObject:target];
    if ([kind isEqual:@"arrive"] || [kind isEqual:@"exchange"]) return step[@"zone"] != nil;
    return ([@[@"talk",@"board",@"photo"] containsObject:kind] && target && [actors containsObject:target]);
}

NSArray *HDecodeMissions(NSData *data, NSSet *actors, NSSet *cars, BOOL allowEmpty, NSError **error) {
    NSArray *rows = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:error];
    if (![rows isKindOfClass:NSArray.class] || (!allowEmpty && !rows.count)) {
        HInvalid(error, @"Expected a mission list"); return nil;
    }
    NSSet *missionKeys = [NSSet setWithArray:@[@"id", @"title", @"steps", @"timeLimit"]];
    NSSet *stepKeys = [NSSet setWithArray:@[@"kind", @"objective", @"showPrompt", @"target", @"zone", @"radius",
        @"requireVehicle", @"requirePassenger", @"stop", @"boardOnComplete", @"dropOnComplete",
        @"requireCar", @"search", @"place", @"wrongZone", @"options", @"minimum", @"bonus", @"ending", @"moved", @"rejoin"]];
    NSMutableSet *ids = [NSMutableSet set];
    BOOL pressChosen = NO;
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
        NSArray *steps = row[@"steps"];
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
            BOOL load = [step[@"kind"] isEqual:@"load"];
            if (load && (index != 1 || !limit || !pressChosen || steps.count != 2)) {
                HInvalid(error, @"Load must start a timed delivery after a press choice"); return nil;
            }
            BOOL delivery = index == 2 && [steps[0][@"kind"] isEqual:@"load"];
            if (delivery != (step[@"minimum"] != nil) || (delivery && step[@"requireCar"])) {
                HInvalid(error, @"Load requires delivery stops with a minimum"); return nil;
            }
            if (limit && ((!load && ![step[@"kind"] isEqual:@"arrive"]) || step[@"boardOnComplete"] ||
                          step[@"dropOnComplete"] || step[@"requirePassenger"])) {
                HInvalid(error, @"Timed routes require arrival steps without passengers"); return nil;
            }
        }
        NSDictionary *last = steps.lastObject;
        pressChosen = [last[@"kind"] isEqual:@"arrive"] && last[@"options"] && !last[@"minimum"];
    }
    return rows;
}

@implementation HMissionLog {
    HarborMissionState _state;
    NSArray<NSDictionary *> *_visits;
    NSString *_ending;
}
- (instancetype)initWithDefinitions:(NSArray *)definitions {
    if ((self = [super init])) _definitions = [definitions copy];
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    HMissionLog *log = [[HMissionLog alloc] initWithDefinitions:_definitions];
    log->_state = _state;
    log->_visits = _visits;
    log->_press = _press;
    log->_loadedCar = _loadedCar;
    log->_ending = _ending;
    log->_fullDelivery = _fullDelivery;
    return log;
}
- (NSInteger)missionIndex { return _state.missionIndex; }
- (NSInteger)stepIndex { return _state.stepIndex; }
- (NSDictionary *)mission { return self.missionIndex < _definitions.count ? _definitions[self.missionIndex] : nil; }
- (NSDictionary *)step { return self.mission[@"steps"][self.stepIndex]; }
- (NSArray *)pending {
    NSArray *options = self.step[@"options"];
    if (!_visits.count) return options ?: @[];
    NSMutableArray *remaining = [options mutableCopy];
    [remaining removeObjectsInArray:_visits];
    return remaining;
}
- (BOOL)canFinish {
    return self.step[@"minimum"] && _visits.count >= [self.step[@"minimum"] unsignedIntegerValue];
}
- (NSString *)promptAt:(float)time {
    NSDictionary *step = self.step;
    if (!step && _ending && time - _state.stepBeganAt < 15) return _ending;
    id show = step[@"showPrompt"];
    if (self.mission[@"timeLimit"] || [show isEqual:@"always"] || step[@"options"] ||
        step[@"requireCar"] || step[@"search"] || [step[@"kind"] isEqual:@"exchange"]) {
        NSMutableString *text = [self.mission[@"title"] mutableCopy];
        if (_state.deadline) {
            float left = ceilf(fmaxf(0, _state.deadline - time));
            [text appendFormat:@"  ·  %02.0f:%02.0f", floorf(left/60), fmodf(left,60)];
        }
        if ([step[@"kind"] isEqual:@"load"]) [text appendFormat:@"\n%@", _press[@"text"]];
        if (step[@"minimum"]) [text appendFormat:@"  ·  %lu/%lu", (unsigned long)_visits.count, (unsigned long)[step[@"options"] count]];
        [text appendFormat:@"\n%@", self.canFinish ? step[@"bonus"] : step[@"objective"]];
        if (_visits.count) [text appendFormat:@"\n%@", _visits.lastObject[@"text"]];
        if (step[@"minimum"]) [text appendFormat:@"\n%@", [[self.pending valueForKey:@"name"] componentsJoinedByString:@" · "]];
        return text;
    }
    return [show boolValue] && HarborMissionPromptVisible(_state,time) ? step[@"objective"] : nil;
}
- (void)finishAt:(float)time {
    if (!self.canFinish) return;
    NSMutableArray *lines = [NSMutableArray arrayWithObject:_press[@"text"]];
    [lines addObjectsFromArray:[_visits valueForKey:@"text"]];
    _fullDelivery = !self.pending.count;
    if (_fullDelivery) [lines addObject:self.step[@"ending"]];
    _ending = [lines componentsJoinedByString:@"\n"];
    _state = (HarborMissionState){ .missionIndex = _state.missionIndex+1, .stepBeganAt = time };
    _visits = nil;
    _loadedCar = nil;
}
- (BOOL)retryIfExpiredAt:(float)time {
    if (!_state.deadline || time < _state.deadline) return NO;
    if (self.canFinish) [self finishAt:time];
    else [self restartAt:time];
    return YES;
}
- (void)restartAt:(float)time {
    _state = (HarborMissionState){ .missionIndex = _state.missionIndex, .stepBeganAt = time };
    _visits = nil;
    _loadedCar = nil;
}
- (BOOL)record:(NSString *)kind actor:(NSString *)actor position:(simd_float2)p driving:(BOOL)driving
         speed:(float)speed actors:(NSSet *)actors time:(float)time {
    NSDictionary *step = self.step;
    if (![step[@"kind"] isEqual:kind] || (_state.deadline && time >= _state.deadline)) return NO;
    NSString *car = step[@"requireCar"] ?: _loadedCar;
    if (car && (!driving || ![car isEqual:actor])) return NO;
    BOOL load = [kind isEqual:@"load"];
    if (load && (!_press || !actor || !driving || fabsf(speed) >= 2)) return NO;
    BOOL exchange = [kind isEqual:@"exchange"];
    if (exchange && ![actors containsObject:@"pike"]) return NO;
    HarborArrival arrival = { .radius = step[@"radius"] ? [step[@"radius"] floatValue] : 5,
        .requiresVehicle = step[@"requireVehicle"] != nil, .vehicle = [step[@"requireVehicle"] boolValue],
        .stop = [step[@"stop"] boolValue] };
    if (exchange) kind = @"photo";
    if (load) kind = @"arrive";
    NSArray *options = step[@"options"] ? self.pending : @[load ? _press : step];
    for (NSDictionary *option in options) {
        arrival.hasZone = HPoint(option[@"zone"], &arrival.zone);
        NSString *target = exchange ? @"ward" : option[@"target"];
        HarborMissionState next = _state;
        if (!HarborMissionRecord(&next, [self.mission[@"steps"] count], time, kind, target, arrival,
                                 step[@"requirePassenger"], kind, actor, p, driving, speed, actors)) continue;
        if (step[@"options"]) {
            if (step[@"minimum"] || [kind isEqual:@"talk"]) {
                _visits = [(_visits ?: @[]) arrayByAddingObject:option];
                if (options.count > 1) return YES;
                if (step[@"minimum"]) { [self finishAt:time]; return YES; }
            } else _press = option;
        }
        if (load) _loadedCar = actor;
        _visits = nil;
        _state = next;
        if (!_state.stepIndex) _state.deadline = 0;
        else if (_state.stepIndex == 1 && self.mission[@"timeLimit"])
            _state.deadline = time + [self.mission[@"timeLimit"] floatValue];
        return YES;
    }
    return NO;
}
@end
