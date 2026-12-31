#import "Harbor.h"


HGait HGaitForSpeed(HGait gait, float speed) {
    float metres = fabsf(speed);
    if (metres < (gait == HGaitIdle ? 0.24f : 0.13f)) return HGaitIdle;
    return metres > (gait == HGaitRun ? 2.1f : 2.4f) ? HGaitRun : HGaitWalk;
}

float HPlayerWalkIntent(simd_float2 move,float maximumSpeed,float dt,float *yaw,float *speed) {
    float magnitude=simd_length(move),desired=0,remaining=0;
    if (magnitude>.01f) {
        // Continuous, faster player turn; never accelerate away from intent.
        float turn=HShortAngle(HBearing(move)-*yaw),step=HClamp(turn,-10*dt,10*dt);
        *yaw=HShortAngle(*yaw+step);
        remaining=turn-step;
        desired=fminf(1,magnitude)*maximumSpeed*fmaxf(0,simd_dot(HForward(*yaw),move/magnitude));
    }
    float previous=*speed;
    *speed=desired>previous?fminf(desired,previous+32*dt):fmaxf(desired,previous-44*dt);
    // Smooth stop; reversal must not carry forward momentum backwards.
    if (magnitude>.01f&&simd_dot(HForward(*yaw),move)<0)*speed=0;
    return remaining;
}

@implementation HPerson
@synthesize speed = _speed;

- (instancetype)initWithID:(NSString *)identifier position:(simd_float2)position yaw:(float)yaw appearance:(NSString *)appearance {
    if ((self = [super init])) {
        self.identifier = identifier;
        self.position = position;
        self.yaw = yaw;
        self.appearance = appearance;
    }
    return self;
}

- (void)setSpeed:(float)speed {
    _speed = speed;
    self.gait = self.activity == HActivityOnFoot ? HGaitForSpeed(self.gait, speed) : HGaitIdle;
}

- (void)enter:(HActivity)activity vehicle:(NSString *)vehicle at:(simd_float2)point {
    self.activity = activity;
    self.vehicleIdentifier = vehicle;
    self.position = point;
    self.speed = 0;
    self.reaction = HReactionNone;
    self.restingYaw = nil;
    self.jumpElapsed = nil;
    _jumpRunning = NO;
    self.swingAge = nil;
    self.bumpedByPlayerInContact = NO;
    self.benchProgress=nil;self.benchFloor=nil;self.benchFixture=nil;self.benchInterrupted=NO;
}

- (float)jumpDuration {
    HCharacterRoster *roster = HCharacterRoster.shared;
    return (float)(_jumpRunning ? roster.runningJump : roster.standingJump);
}

- (void)advanceJump:(BOOL)pressed dt:(float)dt {
    if (self.activity != HActivityOnFoot || (!pressed && !self.jumpElapsed)) return;
    if (!self.jumpElapsed) _jumpRunning = self.gait == HGaitRun;
    float elapsed = self.jumpElapsed.floatValue + dt;
    self.jumpElapsed = elapsed >= self.jumpDuration ? nil : @(elapsed);
    if (!self.jumpElapsed) _jumpRunning = NO;
}

- (float)jumpProgress {
    return self.jumpElapsed.floatValue / self.jumpDuration;
}

- (void)startPatrol:(HPatrol *)path {
    self.patrol = path;
    self.yaw = HBearing(HVec(path.route[path.next]) - self.position);
}

- (void)turnToward:(float)target dt:(float)dt {
    float limit = 5 * dt;
    self.yaw = HShortAngle(self.yaw + HClamp(HShortAngle(target - self.yaw), -limit, limit));
}

- (void)react:(HReaction)reaction {
    // Stand using the recorded stand-up motion before ordinary reaction/turn.
    if(self.benchProgress){self.benchInterrupted=YES;return;}
    if (self.activity != HActivityOnFoot || (reaction != HReactionTalking && self.reaction != HReactionNone)) return;
    if (!self.patrol && !self.restingYaw) self.restingYaw = @(self.yaw);
    self.reaction = reaction;
    self.reactionElapsed = 0;
    self.reactionDuration = reaction == HReactionBumped ? 0.8f : 1.15f;
    self.speed = 0;
}

- (BOOL)advanceReaction:(float)dt facing:(simd_float2)point {
    if (self.reaction == HReactionNone || self.activity != HActivityOnFoot) {
        self.reaction = HReactionNone;
        return NO;
    }
    self.reactionElapsed = fminf(self.reactionDuration, self.reactionElapsed + dt);
    if (self.reactionElapsed >= self.reactionDuration) {
        self.reaction = HReactionNone;
        return NO;
    }
    if (simd_distance(self.position, point) > 0.001f) [self turnToward:HBearing(point - self.position) dt:dt];
    self.speed = 0;
    return YES;
}

- (void)followObjective:(float)dt time:(float)time {
    if (self.activity != HActivityOnFoot || self.reaction != HReactionNone || dt <= 0) return;
    if (self.agenda) { [self.agenda follow:self dt:dt time:time]; return; }
    HPatrol *path = self.patrol;
    if (!path) {
        if (self.restingYaw) {
            float yaw = self.restingYaw.floatValue;
            [self turnToward:yaw dt:dt];
            if (fabsf(HShortAngle(yaw - self.yaw)) < 0.001f) self.restingYaw = nil;
        }
        return;
    }
    if (simd_distance(self.position, HVec(path.route[path.next])) < path.speed * 0.25f) [path advance];
    simd_float2 delta = HVec(path.route[path.next]) - self.position;
    float remaining = simd_length(delta);
    if (remaining <= 0) {
        self.speed = 0;
        return;
    }
    [self turnToward:HBearing(delta) dt:dt];
    if (path.crossing && path.waiting) {
        if (![path.crossing allowsWalkingAt:time]) {
            self.speed = 0;
            return;
        }
        path.waiting = NO;
    }
    simd_float2 direction = HForward(self.yaw);
    self.speed = fminf(remaining / dt, path.speed) * fmaxf(0, simd_dot(direction, delta / remaining));
    self.position += direction * self.speed * dt;
}

- (void)update:(float)dt near:(HPerson *)player time:(float)time {
    [self update:dt near:player time:time traffic:nil];
}

- (void)update:(float)dt near:(HPerson *)player time:(float)time traffic:(HWalkTrafficCheck)traffic {
    if (self.activity != HActivityOnFoot) return;
    self.benchObserver=player;
    if (![self advanceReaction:dt facing:player.position]) {
        if (self.agenda && traffic) [self.agenda follow:self dt:dt time:time traffic:traffic];
        else [self followObjective:dt time:time];
    }
    BOOL contact = player.activity == HActivityOnFoot && simd_distance(self.position, player.position) < 1.05f;
    // Contact can begin during the player's acceleration from walk to run.
    // Latch the qualifying bump, not the mere proximity, and keep it
    // consumed until the two actors actually separate.
    if (!contact) self.bumpedByPlayerInContact=NO;
    else if (!self.bumpedByPlayerInContact && player.gait == HGaitRun) {
        [self react:HReactionBumped];
        self.bumpedByPlayerInContact=YES;
    }
}

- (BOOL)visibleFrom:(simd_float3)eye height:(float (NS_NOESCAPE ^)(void))height position:(simd_float3 *)position {
    const float rangeSquared = 64 * 64;
    if ((self.activity != HActivityOnFoot && !self.transitPilot) || simd_distance_squared(eye.xz, self.position) >= rangeSquared) return NO;
    simd_float3 point = {self.position.x, height(), self.position.y};
    if (simd_distance_squared(eye, point) >= rangeSquared) return NO;
    *position = point;
    return YES;
}
@end
