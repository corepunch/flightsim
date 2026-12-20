#import "Harbor.h"

@implementation HCarObstacle
@end

// Test both axes of each car's oriented footprint.
static BOOL HIntersects(simd_float2 delta, simd_float2 axis, simd_float2 own, simd_float2 other,
                        float cosine, float sine, float margin) {
    float along = own.y + other.y * cosine + other.x * sine;
    float across = own.x + other.x * cosine + other.y * sine;
    return fabsf(simd_dot(delta, axis)) < along + margin &&
           fabsf(simd_dot(delta, (simd_float2){-axis.y, axis.x})) < across + margin;
}

@implementation HCar (Physics)
- (BOOL)overlaps:(HCar *)other margin:(float)margin {
    simd_float2 delta = other.position - self.position;
    simd_float2 own = self.model.halfSize, theirs = other.model.halfSize;
    float reach = simd_length(own) + simd_length(theirs) + margin;
    if (simd_length_squared(delta) >= reach * reach) return NO;
    simd_float2 a = HForward(self.yaw), b = HForward(other.yaw);
    float cosine = fabsf(simd_dot(a, b)), sine = fabsf(simd_dot((simd_float2){-a.y, a.x}, b));
    return HIntersects(delta, a, own, theirs, cosine, sine, margin) &&
           HIntersects(delta, b, theirs, own, cosine, sine, margin);
}

- (HCarControls)drive:(HarborInput)input dt:(float)dt {
    float speed = self.speed;
    float lock = 0.60f / (1 + speed * speed * 0.0035f);
    float target = HClamp(input.move.x, -1, 1) * lock;
    self.steering += HClamp(target - self.steering, -3.6f * dt, 3.6f * dt);
    float gas = HClamp(input.gas, 0, 1), pedal = HClamp(input.brake, 0, 1);
    float brake = speed > 0.35f ? pedal : (speed < -0.35f ? gas : 0);
    // Ease off power as the wheels approach full lock.
    float corner = HClamp((fabsf(self.steering) / lock - 0.4f) / 0.6f, 0, 1);
    float drive = brake > 0 ? 0 : gas * 12.5f * HClamp((22 - 9 * corner - speed) / 4, 0, 1)
                                 - pedal * 6 * HClamp((7 + speed) / 2, 0, 1);
    return HControls(self.steering, drive, gas + pedal > 0 ? brake * 15 : fminf(2.9f, fabsf(speed) / dt));
}

- (HCarObstacle *)obstacle {
    HCarObstacle *obstacle = [HCarObstacle new];
    obstacle.identifier = self.identifier;
    obstacle.position = self.position;
    obstacle.halfSize = self.model.halfSize;
    return obstacle;
}

- (NSNumber *)signalLimitIn:(id<HCity>)city time:(float)time {
    HPatrol *path = self.patrol;
    if (!path.flow) return nil;
    NSInteger segment = path.next - 1;
    simd_float2 a = HVec(path.route[segment]), delta = HVec(path.route[path.next]) - a;
    float offset = simd_dot(self.position - a, delta) / simd_length(delta) + self.model.halfSize.y;
    return [city signalLimitForFlow:path.flow.integerValue segment:segment frontOffset:offset speed:self.speed time:time];
}

+ (NSDictionary<NSString *, NSNumber *> *)approachLimits:(NSArray<HCar *> *)cars signals:(NSDictionary<NSString *, NSNumber *> *)signals {
    NSMutableArray<NSString *> *identifiers = [NSMutableArray array];
    NSMutableArray<NSArray<NSValue *> *> *lanes = [NSMutableArray array];
    for (HCar *car in cars) {
        if (!car.patrol.flow) continue;
        HPatrol *path = [car.patrol copy];
        NSNumber *signal = signals[car.identifier];
        float reach = signal ? fminf(22, signal.floatValue) : 22;
        NSMutableArray<NSValue *> *points = [NSMutableArray arrayWithObject:HBox(car.position)];
        for (int i = 0; i < (int)(reach / 2); ++i) {
            [points addObject:HBox([path lookAheadFrom:car.position metres:(i + 1) * 2])];
        }
        [identifiers addObject:car.identifier];
        [lanes addObject:points];
    }
    NSMutableDictionary<NSString *, NSNumber *> *limits = [signals mutableCopy];
    for (NSUInteger i = 0; i < lanes.count; ++i) {
        NSArray<NSValue *> *a = lanes[i];
        NSString *aID = identifiers[i];
        for (NSUInteger l = i + 1; l < lanes.count; ++l) {
            NSArray<NSValue *> *b = lanes[l];
            NSString *bID = identifiers[l];
            if (simd_distance_squared(HVec(a[0]), HVec(b[0])) >= 44 * 44) continue;
            NSComparisonResult order = [aID compare:bID options:NSLiteralSearch];
            float best = INFINITY;
            NSUInteger rank = NSUIntegerMax, first = 0, second = 0;
            for (NSUInteger j = 0; j < a.count; ++j) {
                for (NSUInteger k = 0; k < b.count; ++k) {
                    float separation = simd_distance_squared(HVec(a[j]), HVec(b[k]));
                    if (separation >= 2.35f * 2.35f) continue;
                    float score = j + k + separation * 0.4f;
                    NSUInteger tie = order == NSOrderedAscending ? j : k;
                    if (score < best || (score == best && tie < rank)) {
                        best = score;
                        rank = tie;
                        first = j;
                        second = k;
                    }
                }
            }
            if (!isfinite(best)) continue;
            NSString *identifier = first > second || (first == second && order == NSOrderedDescending) ? aID : bID;
            NSNumber *limit = limits[identifier];
            limits[identifier] = @(fminf(limit ? limit.floatValue : INFINITY, fmaxf(0, MAX(first, second) * 2.0f - 5)));
        }
    }
    return limits;
}

- (HCarControls)trafficControls:(float)dt player:(simd_float2)player cars:(NSArray<HCarObstacle *> *)cars
                      playerCar:(NSString *)playerCar walkers:(NSArray<NSValue *> *)walkers approach:(NSNumber *)approach {
    HPatrol *path = self.patrol;
    NSParameterAssert(path);
    simd_float2 nose = HForward(self.yaw), right = {-nose.y, nose.x};
    simd_float2 position = self.position, rear = position - nose * self.model.rearOffset;
    simd_float2 aim = [path lookAheadFrom:rear metres:3] - rear;
    float curvature = 2 * simd_dot(aim, right) / fmaxf(0.01f, simd_length_squared(aim));
    float limit = self.bus ? 0.76f : 0.54f;
    float lock = HClamp(atanf(self.model.wheelbase * curvature), -limit, limit);
    self.steering += HClamp(lock - self.steering, -1.5f * dt, 1.5f * dt);

    const float brake = 2.25f;
    float steeringLimit = sqrtf(3.25f * self.model.wheelbase / fmaxf(0.001f, fabsf(tanf(self.steering))));
    __block float goal = fmaxf(self.speed - brake * dt, fminf(steeringLimit, [path safeSpeedFrom:rear brake:brake]));
    if (self.bus) goal = fminf(goal, [self.bus speedLimitFor:path rear:rear nose:nose speed:self.speed dt:dt]);
    __block float clearance = approach ? approach.floatValue : INFINITY;
    if (approach) goal = fminf(goal, sqrtf(2 * brake * approach.floatValue));
    void (^yieldTo)(simd_float2, float, float, float) = ^(simd_float2 point, float width, float gap, float contact) {
        simd_float2 offset = point - position;
        if (simd_dot(offset, nose) <= 0 || fabsf(simd_dot(offset, right)) >= width) return;
        float separation = simd_length(offset);
        goal = fminf(goal, sqrtf(2 * brake * fmaxf(0, separation - gap)));
        if (isfinite(contact)) clearance = fminf(clearance, fmaxf(0, separation - contact));
    };
    float front = fmaxf(2.4f, self.model.halfSize.y);
    // The driven car's contact impulse handles late cut-ins.
    if (!playerCar) yieldTo(player, 2, front + 1.6f, front + 0.3f);
    for (NSValue *walker in walkers) {
        yieldTo(HVec(walker), self.model.halfSize.x + 0.65f, front + 1.4f, front + 0.4f);
    }
    for (HCarObstacle *other in cars) {
        if ([other.identifier isEqualToString:self.identifier]) continue;
        float contact = self.model.halfSize.y + other.halfSize.y;
        yieldTo(other.position, self.model.halfSize.x + other.halfSize.x + (path.flow ? 0.2f : 0.7f),
                contact + 0.9f, [other.identifier isEqualToString:playerCar] ? INFINITY : contact);
    }
    float effort = HClamp((goal - self.speed) / dt, -7.5f, 2.6f);
    return (HCarControls){self.steering, fmaxf(0, effort), fmaxf(0, -effort), clearance};
}
@end
