#import "../Racing.h"

const uint16_t NetProtocolVersion = 3, NetProtocolPort = 27911;
NSString *const NetProtocolServiceType = @"_arcline._udp";
const double NetProtocolTickRate = 30, NetProtocolTimeout = 8, NetProtocolCountdown = 4, NetProtocolLoadTimeout = 30,
             NetProtocolFinishGrace = 30;
const NSInteger NetProtocolMaxCars = 8, NetProtocolMaxLoadout = 400, NetProtocolMaxName = 24;

NetCarState NetCarStateMake(void) {
    return (NetCarState){.orientation = simd_quaternion(0.0f, 0.0f, 0.0f, 1.0f)};
}
static int16_t fixed(float x, float scale) {
    float v = roundf(x * scale);
    return isfinite(v) ? (int16_t)fmaxf(-32767, fminf(32767, v)) : 0;
}
void NetCarStateWrite(NetCarState s, MsgWriter *w) {
    [w vec3:s.position];
    simd_float4 q = simd_normalize(s.orientation.vector);
    if (q.w < 0)
        q = -q;
    for (int i = 0; i < 4; i++)
        [w i16:fixed(q[i], 32767)];
    for (int i = 0; i < 3; i++)
        [w i16:fixed(s.velocity[i], 50)];
    [w f32:s.progress];
    int16_t steer = fixed(s.steer, 127);
    [w i8:(int8_t)MAX(-128, MIN(127, steer))];
    [w u8:s.boosting ? 1 : 0];
}
NetCarState NetCarStateFromReader(MsgReader *r) {
    NetCarState s = NetCarStateMake();
    s.position = [r vec3];
    simd_float4 q = {0};
    for (int i = 0; i < 4; i++)
        q[i] = [r i16] / 32767.0f;
    s.orientation =
        simd_length(q) > 0.5f ? simd_quaternion(simd_normalize(q)) : simd_quaternion(0.0f, 0.0f, 0.0f, 1.0f);
    for (int i = 0; i < 3; i++)
        s.velocity[i] = [r i16] / 50.0f;
    s.progress = [r f32];
    s.steer = [r i8] / 127.0f;
    s.boosting = ([r u8] & 1) != 0;
    return s;
}
MatchSettings MatchSettingsMake(void) {
    return (MatchSettings){.laps = 3};
}
MatchSettings MatchSettingsFromReader(MsgReader *r) {
    MatchSettings s;
    s.trackIndex = [r u16];
    s.trackSeed = [r u64];
    s.laps = [r u8];
    return s;
}
void MatchSettingsWrite(MatchSettings s, MsgWriter *w) {
    [w u16:(uint16_t)MAX(0, MIN(UINT16_MAX, s.trackIndex))];
    [w u64:s.trackSeed];
    [w u8:(uint8_t)MAX(0, MIN(UINT8_MAX, s.laps))];
}
NetPhase NetPhaseMake(NetPhaseKind kind, double time) {
    return (NetPhase){kind, time};
}
NSString *NetPhaseDescription(NetPhase p) {
    switch (p.kind) {
    case NetPhaseKindLobby:
        return @"Lobby";
    case NetPhaseKindResults:
        return @"Results";
    default:
        return @"Racing";
    }
}
NetPhase NetPhaseFromReader(MsgReader *r) {
    uint8_t k = [r u8];
    double t = [r f64];
    switch (k) {
    case 1:
        return NetPhaseMake(NetPhaseKindCountdown, t);
    case 2:
        return NetPhaseMake(NetPhaseKindRacing, t);
    case 3:
        return NetPhaseMake(NetPhaseKindResults, 0);
    case 4:
        return NetPhaseMake(NetPhaseKindLoading, t);
    default:
        return NetPhaseMake(NetPhaseKindLobby, 0);
    }
}
void NetPhaseWrite(NetPhase p, MsgWriter *w) {
    switch (p.kind) {
    case NetPhaseKindLobby:
        [w u8:0];
        [w f64:0];
        break;
    case NetPhaseKindCountdown:
        [w u8:1];
        [w f64:p.time];
        break;
    case NetPhaseKindRacing:
        [w u8:2];
        [w f64:p.time];
        break;
    case NetPhaseKindResults:
        [w u8:3];
        [w f64:0];
        break;
    case NetPhaseKindLoading:
        [w u8:4];
        [w f64:p.time];
        break;
    }
}
@implementation NetCar
- (instancetype)initWithID:(uint8_t)carID
                   ownerID:(uint8_t)ownerID
                      name:(NSString *)name
                   loadout:(NSData *)loadout
                     isBot:(BOOL)isBot
                     ready:(BOOL)ready
                    inRace:(BOOL)inRace {
    if ((self = [super init])) {
        _id = carID;
        _ownerID = ownerID;
        _name = [name copy];
        _loadout = [loadout copy];
        _isBot = isBot;
        _ready = ready;
        _inRace = inRace;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NetCar allocWithZone:zone] initWithID:_id
                                           ownerID:_ownerID
                                              name:_name
                                           loadout:_loadout
                                             isBot:_isBot
                                             ready:_ready
                                            inRace:_inRace];
}
@end
@implementation NetResult
- (instancetype)initWithCarID:(uint8_t)carID time:(NSNumber *)time {
    if ((self = [super init])) {
        _carID = carID;
        _time = [time copy];
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[NetResult allocWithZone:zone] initWithCarID:_carID time:_time];
}
@end

// Objective-C encodes SIMD vectors as unknown fields, so box the full native bytes.
typedef struct {
    uint8_t bytes[sizeof(NetCarState)];
} NetCarStateStorage;
typedef struct {
    uint8_t bytes[sizeof(RemoteCarSample)];
} RemoteCarSampleStorage;
NSValue *NetCarStateBox(NetCarState state) {
    return [NSValue valueWithBytes:&state objCType:@encode(NetCarStateStorage)];
}
NetCarState NetCarStateUnbox(NSValue *value) {
    NetCarState state = {0};
    [value getValue:&state size:sizeof(state)];
    return state;
}
NSValue *RemoteCarSampleBox(RemoteCarSample sample) {
    return [NSValue valueWithBytes:&sample objCType:@encode(RemoteCarSampleStorage)];
}
RemoteCarSample RemoteCarSampleUnbox(NSValue *value) {
    RemoteCarSample sample = {0};
    [value getValue:&sample size:sizeof(sample)];
    return sample;
}
