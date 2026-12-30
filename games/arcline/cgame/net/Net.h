#import <Foundation/Foundation.h>
#import <Network/Network.h>
#import <simd/simd.h>

NS_ASSUME_NONNULL_BEGIN

@class RaceMsgWriter, RaceMsgReader, RaceServer, LANServerInfo;

// MARK: - NetCarState
// One car's client-authoritative pose.
typedef struct {
    simd_float3 position;
    simd_quatf orientation;
    simd_float3 velocity;
    float progress;
    float steer;
    BOOL boosting;
} NetCarState;
NetCarState NetCarStateMake(void);
NetCarState NetCarStateFromReader(RaceMsgReader *reader);
void NetCarStateWrite(NetCarState state, RaceMsgWriter *writer);
NSValue *NetCarStateBox(NetCarState state);
NetCarState NetCarStateUnbox(NSValue *value);

// MARK: - MatchSettings
// The circuit and lap count shared by every racer.
typedef struct {
    NSInteger trackIndex;
    uint64_t trackSeed;
    NSInteger laps;
} MatchSettings;
MatchSettings MatchSettingsMake(void);
MatchSettings MatchSettingsFromReader(RaceMsgReader *reader);
void MatchSettingsWrite(MatchSettings settings, RaceMsgWriter *writer);

// MARK: - NetCar
// A car in the network roster, including its opaque loadout.
@interface NetCar : NSObject<NSCopying>
@property(nonatomic, readonly) uint8_t id;
@property(nonatomic) uint8_t ownerID;
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSData *loadout;
@property(nonatomic) BOOL isBot;
@property(nonatomic) BOOL ready;
@property(nonatomic) BOOL inRace;
- (instancetype)initWithID:(uint8_t)carID
                   ownerID:(uint8_t)ownerID
                      name:(NSString *)name
                   loadout:(NSData *)loadout
                     isBot:(BOOL)isBot
                     ready:(BOOL)ready
                    inRace:(BOOL)inRace;
@end

// MARK: - NetResult
// A car's measured race time, or nil if it did not finish.
@interface NetResult : NSObject<NSCopying>
@property(nonatomic) uint8_t carID;
@property(nonatomic, copy, nullable) NSNumber *time;
- (instancetype)initWithCarID:(uint8_t)carID time:(nullable NSNumber *)time;
@end

// MARK: - NetPhase
// The race phase and, for timed phases, its server-clock deadline or start.
typedef NS_ENUM(NSInteger, NetPhaseKind) {
    NetPhaseKindLobby,
    NetPhaseKindLoading,
    NetPhaseKindCountdown,
    NetPhaseKindRacing,
    NetPhaseKindResults
};
typedef struct {
    NetPhaseKind kind;
    double time;
} NetPhase;
NetPhase NetPhaseMake(NetPhaseKind kind, double time);
NSString *NetPhaseDescription(NetPhase phase);
NetPhase NetPhaseFromReader(RaceMsgReader *reader);
void NetPhaseWrite(NetPhase phase, RaceMsgWriter *writer);

// MARK: - NetProtocol
// Version, limits and timing constants for the LAN protocol.
extern const uint16_t NetProtocolVersion, NetProtocolPort;
extern NSString *const NetProtocolServiceType;
extern const double NetProtocolTickRate, NetProtocolTimeout, NetProtocolCountdown;
extern const double NetProtocolLoadTimeout, NetProtocolFinishGrace;
extern const NSInteger NetProtocolMaxCars, NetProtocolMaxLoadout, NetProtocolMaxName;

// MARK: - ClientMsg
// Client-to-server message types.
typedef NS_ENUM(uint8_t, ClientMsg) {
    ClientMsgJoin = 1,
    ClientMsgReady,
    ClientMsgSettings,
    ClientMsgAddBot,
    ClientMsgRemoveBot,
    ClientMsgStart,
    ClientMsgFinish,
    ClientMsgLeave,
    ClientMsgReturnToLobby,
    ClientMsgStates,
    ClientMsgPing,
    ClientMsgLoadout,
    ClientMsgKick,
    ClientMsgLoaded
};

// MARK: - ServerMsg
// Server-to-client message types.
typedef NS_ENUM(uint8_t, ServerMsg) {
    ServerMsgAccept = 1,
    ServerMsgDisconnect,
    ServerMsgRoster,
    ServerMsgLoadout,
    ServerMsgSettings,
    ServerMsgPhase,
    ServerMsgFinish,
    ServerMsgResults,
    ServerMsgSnapshot,
    ServerMsgPong
};

// MARK: - OutOfBandMsg
// Connectionless message types after the out-of-band marker.
typedef NS_ENUM(uint8_t, OutOfBandMsg) { OutOfBandMsgInfoRequest = 1, OutOfBandMsgInfoResponse };

// MARK: - RaceMsgWriter
// Writes little-endian framed messages, length-prefixed strings and blobs.
@interface RaceMsgWriter : NSObject
@property(nonatomic, readonly, copy) NSData *data;
@property(nonatomic, readonly) NSUInteger count;
- (void)u8:(uint8_t)value;
- (void)u16:(uint16_t)value;
- (void)u32:(uint32_t)value;
- (void)u64:(uint64_t)value;
- (void)i8:(int8_t)value;
- (void)i16:(int16_t)value;
- (void)i32:(int32_t)value;
- (void)f32:(float)value;
- (void)f64:(double)value;
- (void)vec3:(simd_float3)value;
- (void)bool:(BOOL)value;
- (void)string:(NSString *)value;
- (void)string:(NSString *)value maxBytes:(NSUInteger)maxBytes;
- (void)blob:(NSData *)value;
- (void)bytes:(NSData *)value;
- (void)message:(uint8_t)type;
- (void)message:(uint8_t)type body:(void (^)(RaceMsgWriter *writer))body;
+ (NSData *)message:(uint8_t)type;
+ (NSData *)message:(uint8_t)type body:(void (^)(RaceMsgWriter *writer))body;
@end

// MARK: - RaceMsgReader
// Reads framed messages and records overflow rather than trapping on truncated packets.
@interface RaceMsgReader : NSObject<NSCopying>
@property(nonatomic, readonly) BOOL overflow;
@property(nonatomic, readonly) NSUInteger remaining;
- (instancetype)initWithData:(NSData *)data;
- (uint8_t)u8;
- (uint16_t)u16;
- (uint32_t)u32;
- (uint64_t)u64;
- (int8_t)i8;
- (int16_t)i16;
- (int32_t)i32;
- (float)f32;
- (double)f64;
- (simd_float3)vec3;
- (BOOL)bool;
- (NSString *)string;
- (NSData *)blob;
- (NSData *)bytes:(NSInteger)count;
- (NSData *)rest;
- (BOOL)message:(uint8_t *)type body:(RaceMsgReader *_Nullable *_Nonnull)body;
@end

// MARK: - RemoteCarSample
// A remote pose and whether it is still safe to collide with it.
typedef struct {
    NetCarState state;
    BOOL allowsCollision;
} RemoteCarSample;
NSValue *RemoteCarSampleBox(RemoteCarSample sample);
RemoteCarSample RemoteCarSampleUnbox(NSValue *value);

// MARK: - SnapshotBuffer
// Buffers remote poses on the server clock for smooth interpolation.
@interface SnapshotBuffer : NSObject
@property(nonatomic, readonly, nullable) NSNumber *newestTime;
- (void)insert:(NetCarState)state at:(double)time;
- (BOOL)remoteSampleAt:(double)time result:(RemoteCarSample *)result;
- (BOOL)sampleAt:(double)time result:(NetCarState *)result;
@end
extern const double SnapshotBufferMaxExtrapolation;

// MARK: - ClockSync
// Estimates the server clock from recent ping/pong pairs.
@interface ClockSync : NSObject
@property(nonatomic, readonly) double offset;
@property(nonatomic, readonly) double rtt;
@property(nonatomic, readonly) BOOL synced;
- (void)seedServerTime:(double)serverTime localTime:(double)localTime;
- (void)addSent:(double)sent serverTime:(double)serverTime received:(double)received;
@end

// MARK: - DatagramLink
// One unreliable, unordered datagram path to a single peer.
@protocol DatagramLink<NSObject>
- (void)send:(NSData *)packet;
- (void)close;
@end

// MARK: - LoopbackLink
// Two in-memory ends deliver packets to each other's queue.
@interface LoopbackLink : NSObject<DatagramLink>
+ (void)pair:(dispatch_queue_t)aQueue
      bQueue:(dispatch_queue_t)bQueue
           a:(LoopbackLink *_Nonnull *_Nonnull)a
           b:(LoopbackLink *_Nonnull *_Nonnull)b;
- (void)onReceive:(void (^)(NSData *packet))handler;
@end

// MARK: - UDPLink
// A Network.framework UDP flow for one peer.
@interface UDPLink : NSObject<DatagramLink>
@property(nonatomic, readonly) nw_connection_t connection;
- (instancetype)initWithConnection:(nw_connection_t)connection;
- (void)startQueue:(dispatch_queue_t)queue
           receive:(void (^)(NSData *packet))receive
            failed:(nullable void (^)(NSString *reason))failed;
@end

// MARK: - RaceNetChannel
// Sequences packets and retransmits reliable messages on an unreliable link.
@interface RaceNetChannel : NSObject
@property(nonatomic, readonly) id<DatagramLink> link;
@property(nonatomic, readonly) uint32_t outgoingSequence, incomingSequence, incomingAcknowledged;
@property(nonatomic, readonly) NSInteger droppedPackets, bytesSent;
@property(nonatomic, readonly) double lastReceived, idle;
@property(nonatomic, readonly) BOOL hasPendingReliable;
- (instancetype)initWithLink:(id<DatagramLink>)link;
- (void)queueReliable:(NSData *)message;
- (void)transmit:(NSData *)unreliable;
- (nullable NSData *)process:(NSData *)packet;
+ (NSData *)outOfBand:(NSData *)body;
+ (nullable NSData *)outOfBandBody:(NSData *)packet;
@end
extern const NSInteger NetChannelMaxDatagram, NetChannelMaxReliable;

// MARK: - LANServerInfo
// A discovered LAN server and its advertised settings.
@interface LANServerInfo : NSObject<NSCopying>
@property(nonatomic, copy) NSString *name;
@property(nonatomic, strong) nw_endpoint_t endpoint;
@property(nonatomic) NSInteger players, maxPlayers;
@property(nonatomic, copy) NSString *phase;
@property(nonatomic) NSInteger trackIndex;
@property(nonatomic) MatchSettings settings;
@property(nonatomic) uint16_t protocolVersion;
@property(nonatomic, readonly) BOOL isCompatible;
- (instancetype)initWithName:(NSString *)name
                    endpoint:(nw_endpoint_t)endpoint
                     players:(NSInteger)players
                  maxPlayers:(NSInteger)maxPlayers
                       phase:(NSString *)phase
                  trackIndex:(NSInteger)trackIndex
                    settings:(MatchSettings)settings
             protocolVersion:(uint16_t)protocolVersion;
@end

// MARK: - RaceLANBrowser
// Discovers advertised races and queries manually entered hosts.
@interface RaceLANBrowser : NSObject
@property(nonatomic, copy, nullable) void (^onChange)(void);
@property(nonatomic, readonly, copy) NSArray<LANServerInfo *> *servers;
@property(nonatomic, readonly, copy, nullable) NSString *error;
- (void)start;
- (void)stop;
- (void)queryHost:(NSString *)host port:(uint16_t)port;
@end

// MARK: - NetError
// The reason a host could not open a listening socket.
extern NSErrorDomain const NetErrorDomain;
typedef NS_ERROR_ENUM(NetErrorDomain, NetError){NetErrorListenFailed = 1};
NSError *NetErrorMakeListenFailed(NSString *reason);

// MARK: - RaceServer
// Owns the host-authoritative roster, settings, race clock and results.
@interface RaceServer : NSObject
@property(nonatomic, readonly, copy) NSString *name;
@property(nonatomic, readonly) uint16_t port;
@property(nonatomic, readonly) BOOL isAdvertised;
@property(nonatomic) double finishGrace;
@property(nonatomic, readonly) double time;
@property(nonatomic, readonly, copy) NSArray<NetCar *> *roster;
@property(nonatomic, readonly) NetPhase currentPhase;
- (instancetype)initWithName:(NSString *)name settings:(MatchSettings)settings;
- (BOOL)start:(NSError *_Nullable *_Nullable)error;
- (void)stop;
- (void)stopReason:(NSString *)reason;
- (id<DatagramLink>)connectLoopbackOn:(dispatch_queue_t)queue receive:(void (^)(NSData *packet))receive;
@end

// MARK: - RaceClient
// Mirrors a LAN race and buffers remote poses for rendering.
@interface RaceClient : NSObject
@property(nonatomic, readonly) BOOL isHost;
@property(nonatomic, copy, nullable) void (^onChange)(void);
@property(nonatomic, copy, nullable) void (^onDisconnect)(NSString *reason);
@property(nonatomic, readonly, nullable) RaceServer *server;
@property(nonatomic, readonly, nullable) NSNumber *localID;
@property(nonatomic, readonly, copy) NSString *serverName;
@property(nonatomic, readonly) MatchSettings settings;
@property(nonatomic, readonly, copy) NSArray<NetResult *> *results;
@property(nonatomic, readonly, copy) NSDictionary<NSNumber *, NSNumber *> *finishTimes;
@property(nonatomic, readonly) BOOL isConnected;
@property(nonatomic, readonly, copy) NSArray<NetCar *> *cars;
@property(nonatomic, readonly, copy) NSArray<NSNumber *> *myCarIDs;
@property(nonatomic, readonly) NetPhase phase, reportedPhase;
// Shared per-grid randomness for visual effects, independent of local load time.
@property(nonatomic, readonly) uint64_t raceSeed;
@property(nonatomic, readonly) double serverTime, ping;
@property(nonatomic) double interpolationDelay;
@property(nonatomic, readonly) BOOL canStart;
+ (nullable instancetype)hostName:(NSString *)name
                             room:(nullable NSString *)room
                          loadout:(NSData *)loadout
                         settings:(MatchSettings)settings
                            error:(NSError *_Nullable *_Nullable)error;
+ (instancetype)join:(LANServerInfo *)server name:(NSString *)name loadout:(NSData *)loadout;
+ (instancetype)joinEndpoint:(nw_endpoint_t)endpoint name:(NSString *)name loadout:(NSData *)loadout;
+ (instancetype)joinHost:(NSString *)host port:(uint16_t)port name:(NSString *)name loadout:(NSData *)loadout;
- (void)setReady:(BOOL)ready;
- (void)updateLoadout:(NSData *)loadout;
- (void)updateSettings:(MatchSettings)settings;
- (void)addBotName:(NSString *)name loadout:(NSData *)loadout;
- (void)removeBot:(uint8_t)carID;
- (void)kickCarID:(uint8_t)carID;
- (void)startRace;
- (void)returnToLobby;
- (void)reportLoaded;
- (void)reportFinishCarID:(uint8_t)carID time:(float)time;
// State dictionaries use NetCarStateBox and RemoteCarSampleBox; SIMD types lack Objective-C encodings.
- (void)sendStates:(NSDictionary<NSNumber *, NSValue *> *)states;
- (NSDictionary<NSNumber *, NSValue *> *)remoteStates;
- (NSDictionary<NSNumber *, NSValue *> *)remoteStatesAt:(double)renderTime;
- (NSDictionary<NSNumber *, NSValue *> *)remoteSamplesAt:(nullable NSNumber *)renderTime;
- (void)leave;
@end

NS_ASSUME_NONNULL_END
