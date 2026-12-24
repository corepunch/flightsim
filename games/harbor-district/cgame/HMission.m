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


BOOL HQuestSurfaceDecode(NSDictionary *definition,HQuestSurface *surface) {
    NSString *layer=definition[@"layer"];
    if(!layer||[layer isEqual:@"ground"]){
        if(definition[@"elevation"]||definition[@"heightTolerance"])return NO;
        *surface=(HQuestSurface){.layer=HQuestGround};return YES;
    }
    if(![layer isEqual:@"deck"]||!HNumber(definition[@"elevation"]))return NO;
    float elevation=[definition[@"elevation"] floatValue];
    id tolerance=definition[@"heightTolerance"];
    if(!(elevation>=0&&elevation<2000)|| (tolerance&&!HNumber(tolerance)))return NO;
    float range=tolerance?[tolerance floatValue]:1.25f;
    if(!(range>=.25f&&range<=2.25f))return NO;
    *surface=(HQuestSurface){HQuestDeck,elevation,range};return YES;
}
static BOOL HasSurfaceFields(NSDictionary *definition){
    return definition[@"layer"]!=nil||definition[@"elevation"]!=nil||definition[@"heightTolerance"]!=nil;
}
static BOOL DeckArrivalSupported(NSDictionary *step){
    // Staged on-foot actor surfaces are not yet layered. Carrying someone
    // through a deck checkpoint is fine, but boarding/dropping there would
    // put an unlayered pedestrian on the lower terrain.
    return !step[@"boardOnComplete"]&&!step[@"dropOnComplete"]&&!step[@"wrongZone"];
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
    HQuestSurface surface;
    BOOL spatial=step[@"zone"]&&([kind isEqual:@"arrive"]||[kind isEqual:@"exchange"]);
    if(!HQuestSurfaceDecode(step,&surface)||(HasSurfaceFields(step)&&!spatial)||
       (surface.layer==HQuestDeck&&(![kind isEqual:@"arrive"]||!DeckArrivalSupported(step))))return NO;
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
    // Explicit physical curb handoffs are opt-in. Older quest packs
    // retain their documented drive boarding / local drop behaviour.
    BOOL arrive=[kind isEqual:@"arrive"];
    if (step[@"pickupAt"]) {
        simd_float2 destination,passenger;
        if(!arrive || !step[@"requireCar"] || ![step[@"requireVehicle"] boolValue] || ![step[@"stop"] boolValue] ||
           !step[@"boardOnComplete"] || step[@"dropOnComplete"] || step[@"requirePassenger"] || step[@"options"] ||
           surface.layer!=HQuestGround || !HPoint(step[@"zone"],&destination) || !HPoint(step[@"pickupAt"],&passenger) ||
           simd_distance(destination,passenger)>5.5f || simd_distance(destination,passenger)<1.5f) return NO;
    }
    if (step[@"dropAt"]) {
        // An optional authored ground exit point belongs to a stopped
        // passenger delivery in the specified vehicle. Legacy drops retain
        // their ordinary local offset rule.
        simd_float2 destination,exit;
        if(!arrive || !step[@"requireCar"] || ![step[@"requireVehicle"] boolValue] || ![step[@"stop"] boolValue] ||
           !step[@"dropOnComplete"] || ![step[@"requirePassenger"] isEqual:step[@"dropOnComplete"]] ||
           step[@"boardOnComplete"] || step[@"options"] || surface.layer!=HQuestGround ||
           !HPoint(step[@"zone"],&destination) || !HPoint(step[@"dropAt"],&exit) ||
           simd_distance(destination,exit)>5.5f || simd_distance(destination,exit)<1.5f) return NO;
    }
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
            if (![option isKindOfClass:NSDictionary.class] || !HString(option[@"text"])) return NO;
            NSMutableSet *allowed=[NSMutableSet setWithArray:talk?@[@"target",@"text"]:
                @[@"zone",@"text",@"layer",@"elevation",@"heightTolerance"]];
            if(step[@"minimum"])[allowed addObject:@"name"];
            HQuestSurface optionSurface;
            if(![[NSSet setWithArray:option.allKeys] isSubsetOfSet:allowed]||!HQuestSurfaceDecode(option,&optionSurface)||
               (optionSurface.layer==HQuestDeck&&!DeckArrivalSupported(step)))return NO;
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
        @"requireVehicle", @"requirePassenger", @"stop", @"boardOnComplete", @"dropOnComplete", @"pickupAt", @"dropAt",
        @"requireCar", @"search", @"place", @"wrongZone", @"options", @"minimum", @"bonus", @"ending", @"moved", @"rejoin",
        @"layer",@"elevation",@"heightTolerance"]];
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
    NSDictionary *_completedDelivery;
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
    log->_completedDelivery = _completedDelivery;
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
// Only completed mission boundaries are representable. Store authored option
// indexes, not arbitrary quest text, places, or partially completed state.
static NSDictionary *OptionReference(NSArray *definitions, NSUInteger cursor, NSDictionary *wanted) {
    if (!wanted) return nil;
    for (NSUInteger m=0;m<cursor;++m) {
        NSArray *steps=definitions[m][@"steps"];
        for (NSUInteger s=0;s<steps.count;++s) {
            NSArray *options=steps[s][@"options"];
            if (![steps[s][@"kind"] isEqual:@"arrive"] || steps[s][@"minimum"]) continue;
            NSUInteger o=[options indexOfObjectIdenticalTo:wanted];
            if (options && o!=NSNotFound) return @{@"mission":definitions[m][@"id"],@"step":@(s),@"option":@(o)};
        }
    }
    return nil;
}
static NSDictionary *LastAuthoredChoice(NSArray *definitions, NSUInteger cursor, BOOL delivery) {
    for (NSUInteger m=cursor;m>0;--m) {
        NSArray *steps=definitions[m-1][@"steps"];
        for (NSUInteger s=steps.count;s>0;--s) {
            NSDictionary *row=steps[s-1];
            if (![row[@"kind"] isEqual:@"arrive"] || !row[@"options"] || (row[@"minimum"]!=nil)!=delivery) continue;
            return @{@"mission":definitions[m-1][@"id"],@"step":@(s-1),@"definition":row};
        }
    }
    return nil;
}
- (NSDictionary *)completedBoundary {
    if (_state.stepIndex || _state.deadline || _loadedCar || _visits.count || _state.missionIndex<1 ||
        (NSUInteger)_state.missionIndex>_definitions.count) return nil;
    NSMutableDictionary *row=[@{@"completed":@(_state.missionIndex),@"after":_definitions[_state.missionIndex-1][@"id"]} mutableCopy];
    if (LastAuthoredChoice(_definitions,_state.missionIndex,YES) && !_completedDelivery) return nil;
    if (_press) {
        NSDictionary *choice=OptionReference(_definitions,_state.missionIndex,_press);
        if (!choice) return nil;
        row[@"press"]=choice;
    }
    if (_completedDelivery) row[@"delivery"]=_completedDelivery;
    return row.copy;
}
- (HMissionLog *)restoredBoundary:(NSDictionary *)row time:(float)time error:(NSError **)error {
    NSUInteger completed=0, stepIndex=0, choice=0;
    if (!isfinite(time) || time<0 || !HCheckpointKeys(row,@[@"completed",@"after"],@[@"press",@"delivery"]) ||
        !HCheckpointInteger(row[@"completed"],_definitions.count,&completed) || !completed ||
        ![_definitions[completed-1][@"id"] isEqual:row[@"after"]]) {
        HInvalid(error,@"Checkpoint is not a valid completed mission boundary");return nil;
    }
    HMissionLog *restored=[[HMissionLog alloc]initWithDefinitions:_definitions];
    NSDictionary *press=LastAuthoredChoice(_definitions,completed,NO), *saved=row[@"press"];
    if (press || saved) {
        NSDictionary *definition=press[@"definition"];
        NSArray *options=definition[@"options"];
        if (!press || !HCheckpointKeys(saved,@[@"mission",@"step",@"option"],@[]) ||
            ![press[@"mission"] isEqual:saved[@"mission"]] ||
            !HCheckpointInteger(saved[@"step"],NSUIntegerMax,&stepIndex) ||
            stepIndex!=[press[@"step"] unsignedIntegerValue] ||
            !options.count || !HCheckpointInteger(saved[@"option"],options.count-1,&choice)) {
            HInvalid(error,@"Checkpoint press choice does not match the completed campaign");return nil;
        }
        restored->_press=options[choice];
    }
    NSDictionary *delivery=LastAuthoredChoice(_definitions,completed,YES);
    saved=row[@"delivery"];
    if (delivery || saved) {
        if (!delivery || !HCheckpointKeys(saved,@[@"mission",@"step",@"visits",@"press"],@[])) {
            HInvalid(error,@"Checkpoint delivery record is invalid");return nil;
        }
        NSDictionary *definition=delivery[@"definition"];
        NSArray *options=definition[@"options"], *visits=saved[@"visits"];
        // The delivery record carries its own press identity in case a later
        // campaign changes press again. It must reference the immediately
        // preceding completed mission's authored choice.
        NSUInteger deliveryIndex=[[_definitions valueForKey:@"id"] indexOfObject:delivery[@"mission"]];
        NSDictionary *deliveryPress=LastAuthoredChoice(_definitions,deliveryIndex==NSNotFound?0:deliveryIndex,NO);
        NSDictionary *deliveryChoice=saved[@"press"], *pressDefinition=deliveryPress[@"definition"];
        NSArray *pressOptions=pressDefinition[@"options"];
        if (![delivery[@"mission"] isEqual:saved[@"mission"]] ||
            !HCheckpointInteger(saved[@"step"],NSUIntegerMax,&stepIndex) || stepIndex!=[delivery[@"step"] unsignedIntegerValue] ||
            ![visits isKindOfClass:NSArray.class] || visits.count<[definition[@"minimum"] unsignedIntegerValue] || visits.count>options.count ||
            !deliveryPress || !HCheckpointKeys(deliveryChoice,@[@"mission",@"step",@"option"],@[]) ||
            ![deliveryPress[@"mission"] isEqual:deliveryChoice[@"mission"]] ||
            !HCheckpointInteger(deliveryChoice[@"step"],NSUIntegerMax,&stepIndex) ||
            stepIndex!=[deliveryPress[@"step"] unsignedIntegerValue] ||
            !pressOptions.count || !HCheckpointInteger(deliveryChoice[@"option"],pressOptions.count-1,&choice)) {
            HInvalid(error,@"Checkpoint delivery record is invalid");return nil;
        }
        NSMutableIndexSet *seen=[NSMutableIndexSet indexSet];
        NSMutableArray *lines=[NSMutableArray arrayWithObject:pressOptions[choice][@"text"]];
        for (id visit in visits) {
            if (!HCheckpointInteger(visit,options.count-1,&choice) || [seen containsIndex:choice]) {
                HInvalid(error,@"Invalid or duplicate completed delivery");return nil;
            }
            [seen addIndex:choice];[lines addObject:options[choice][@"text"]];
        }
        restored->_fullDelivery=seen.count==options.count;
        if (restored->_fullDelivery) [lines addObject:definition[@"ending"]];
        restored->_ending=[lines componentsJoinedByString:@"\n"];
        restored->_completedDelivery=[saved copy];
    }
    restored->_state=(HarborMissionState){.missionIndex=completed,.stepBeganAt=time};
    return restored;
}

- (void)finishAt:(float)time {
    if (!self.canFinish) return;
    NSMutableArray *indexes=[NSMutableArray array];
    NSArray *options=self.step[@"options"];
    for (NSDictionary *visit in _visits) [indexes addObject:@([options indexOfObjectIdenticalTo:visit])];
    NSDictionary *press=OptionReference(_definitions,_state.missionIndex,_press);
    // Runtime authored validation guarantees a preceding press. The
    // checkpoint codec still refuses an inconsistent log rather than
    // emitting a malformed durable record.
    if (press) _completedDelivery=@{@"mission":self.mission[@"id"],@"step":@(_state.stepIndex),@"visits":indexes.copy,@"press":press};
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
         speed:(float)speed actors:(NSSet *)actors time:(float)time permitsZone:(HQuestContact)permitsZone {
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
        // The simulation owns physical surface contact. Evaluate only after
        // the cheap planar/event checks and before committing any alternative,
        // load, visit, timer or mission state. No contact means no arrival.
        if([kind isEqual:@"arrive"]&&(!permitsZone||!permitsZone(option)))continue;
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
