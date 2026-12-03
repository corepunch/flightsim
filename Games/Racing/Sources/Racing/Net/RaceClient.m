#import "../Racing.h"

@implementation RaceClient {
    BOOL _isHost, _closed, _disconnected, _outgoingDirty, _notifyPending;
    NSString *_name, *_serverName;
    RaceServer *_server;
    dispatch_queue_t _queue;
    NSLock *_lock;
    NetChannel *_channel;
    dispatch_source_t _timer;
    double _lastPing;
    NSUInteger _pings;
    NSNumber *_localID, *_ownCarID;
    MatchSettings _settings;
    NetPhase _reportedPhase;
    NSMutableArray<NetCar *> *_roster;
    NSMutableDictionary<NSNumber *, NSData *> *_loadouts;
    NSMutableArray<NetResult *> *_results;
    NSMutableDictionary<NSNumber *, NSNumber *> *_finishTimes;
    ClockSync *_clock;
    NSMutableDictionary<NSNumber *, SnapshotBuffer *> *_buffers;
    NSDictionary<NSNumber *, NSValue *> *_outgoing;
    double _outgoingStamp, _interpolationDelay;
}
- (instancetype)initWithHost:(BOOL)host name:(NSString *)name settings:(MatchSettings)settings {
    if ((self = [super init])) {
        _isHost = host;
        _name = [name copy];
        _settings = settings;
        _serverName = @"";
        _queue = dispatch_queue_create("arcline.client", DISPATCH_QUEUE_SERIAL);
        _lock = [NSLock new];
        _roster = [NSMutableArray array];
        _loadouts = [NSMutableDictionary dictionary];
        _results = [NSMutableArray array];
        _finishTimes = [NSMutableDictionary dictionary];
        _clock = [ClockSync new];
        _buffers = [NSMutableDictionary dictionary];
        _outgoing = @{};
        _interpolationDelay = 0.1;
        _lastPing = -INFINITY;
    }
    return self;
}
- (void)dealloc {
    if (_timer)
        dispatch_source_cancel(_timer);
}
+ (instancetype)hostName:(NSString *)name
                    room:(NSString *)room
                 loadout:(NSData *)loadout
                settings:(MatchSettings)settings
                   error:(NSError **)error {
    RaceServer *server = [[RaceServer alloc] initWithName:room ?: name settings:settings];
    if (![server start:error])
        return nil;
    RaceClient *client = [[self alloc] initWithHost:YES name:name settings:settings];
    client->_server = server;
    __weak RaceClient *weak = client;
    id<DatagramLink> link = [server connectLoopbackOn:client->_queue
                                              receive:^(NSData *packet) {
                                                [weak received:packet];
                                              }];
    [client begin:link loadout:loadout];
    return client;
}
+ (instancetype)join:(LANServerInfo *)server name:(NSString *)name loadout:(NSData *)loadout {
    return [self joinEndpoint:server.endpoint name:name loadout:loadout];
}
+ (instancetype)joinEndpoint:(nw_endpoint_t)endpoint name:(NSString *)name loadout:(NSData *)loadout {
    RaceClient *client = [[self alloc] initWithHost:NO name:name settings:MatchSettingsMake()];
    nw_parameters_t p =
        nw_parameters_create_secure_udp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    UDPLink *link = [[UDPLink alloc] initWithConnection:nw_connection_create(endpoint, p)];
    __weak RaceClient *weak = client;
    [link startQueue:client->_queue
        receive:^(NSData *data) {
          [weak received:data];
        }
        failed:^(NSString *error) {
          RaceClient *strong = weak;
          if (strong)
              dispatch_async(strong->_queue, ^{
                [strong disconnect:[@"Network error: " stringByAppendingString:error]];
              });
        }];
    [client begin:link loadout:loadout];
    return client;
}
+ (instancetype)joinHost:(NSString *)host port:(uint16_t)port name:(NSString *)name loadout:(NSData *)loadout {
    nw_endpoint_t endpoint =
        nw_endpoint_create_host(host.UTF8String, [[NSString stringWithFormat:@"%u", port] UTF8String]);
    return [self joinEndpoint:endpoint name:name loadout:loadout];
}
- (void)begin:(id<DatagramLink>)link loadout:(NSData *)loadout {
    dispatch_async(_queue, ^{
      self->_channel = [[NetChannel alloc] initWithLink:link];
      [self->_channel
          queueReliable:[MsgWriter message:ClientMsgJoin
                                      body:^(MsgWriter *w) {
                                        [w u16:NetProtocolVersion];
                                        [w string:self->_name maxBytes:63];
                                        [w blob:[loadout subdataWithRange:NSMakeRange(0, MIN(loadout.length,
                                                                                             NetProtocolMaxLoadout))]];
                                      }]];
      self->_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_queue);
      dispatch_source_set_timer(self->_timer, DISPATCH_TIME_NOW, (uint64_t)(NSEC_PER_SEC / NetProtocolTickRate),
                                2 * NSEC_PER_MSEC);
      __weak RaceClient *weak = self;
      dispatch_source_set_event_handler(self->_timer, ^{
        [weak tick];
      });
      dispatch_resume(self->_timer);
    });
}
- (BOOL)isHost {
    return _isHost;
}
- (RaceServer *)server {
    [_lock lock];
    RaceServer *s = _server;
    [_lock unlock];
    return s;
}
- (NSNumber *)localID {
    [_lock lock];
    NSNumber *v = _localID;
    [_lock unlock];
    return v;
}
- (NSString *)serverName {
    [_lock lock];
    NSString *v = _serverName;
    [_lock unlock];
    return v;
}
- (MatchSettings)settings {
    [_lock lock];
    MatchSettings v = _settings;
    [_lock unlock];
    return v;
}
- (NSArray *)results {
    [_lock lock];
    NSArray *v = [[NSArray alloc] initWithArray:_results copyItems:YES];
    [_lock unlock];
    return v;
}
- (NSDictionary *)finishTimes {
    [_lock lock];
    NSDictionary *v = [_finishTimes copy];
    [_lock unlock];
    return v;
}
- (BOOL)isConnected {
    [_lock lock];
    BOOL v = _localID && !_disconnected;
    [_lock unlock];
    return v;
}
- (NSArray *)cars {
    [_lock lock];
    NSArray *v = [[NSArray alloc] initWithArray:_roster copyItems:YES];
    [_lock unlock];
    return v;
}
- (NSArray *)myCarsLocked {
    if (!_localID)
        return @[];
    NSMutableArray *v = [NSMutableArray array];
    if (_ownCarID)
        [v addObject:_ownCarID];
    for (NetCar *car in _roster)
        if (car.ownerID == _localID.unsignedCharValue && car.id != _ownCarID.unsignedCharValue)
            [v addObject:@(car.id)];
    return v;
}
- (NSArray *)myCarIDs {
    [_lock lock];
    NSArray *v = [self myCarsLocked];
    [_lock unlock];
    return v;
}
- (NetPhase)reportedPhase {
    [_lock lock];
    NetPhase v = _reportedPhase;
    [_lock unlock];
    return v;
}
- (NetPhase)phase {
    [_lock lock];
    NetPhase v = _reportedPhase;
    if (v.kind == NetPhaseKindCountdown && CACurrentMediaTime() + _clock.offset >= v.time)
        v.kind = NetPhaseKindRacing;
    [_lock unlock];
    return v;
}
- (double)serverTime {
    [_lock lock];
    double v = CACurrentMediaTime() + _clock.offset;
    [_lock unlock];
    return v;
}
- (double)ping {
    [_lock lock];
    double v = _clock.rtt;
    [_lock unlock];
    return v;
}
- (double)interpolationDelay {
    [_lock lock];
    double v = _interpolationDelay;
    [_lock unlock];
    return v;
}
- (void)setInterpolationDelay:(double)value {
    [_lock lock];
    _interpolationDelay = value;
    [_lock unlock];
}
- (BOOL)canStart {
    [_lock lock];
    BOOL v = _isHost && _reportedPhase.kind == NetPhaseKindLobby;
    for (NetCar *c in _roster)
        if (!c.isBot && !c.ready && (!_localID || c.ownerID != _localID.unsignedCharValue))
            v = NO;
    [_lock unlock];
    return v;
}
- (void)reliable:(ClientMsg)type body:(void (^)(MsgWriter *))body {
    NSData *message = [MsgWriter message:type body:body];
    dispatch_async(_queue, ^{
      if (!self->_closed)
          [self->_channel queueReliable:message];
    });
}
- (void)setReady:(BOOL)ready {
    [self reliable:ClientMsgReady
              body:^(MsgWriter *w) {
                [w bool:ready];
              }];
}
- (void)updateLoadout:(NSData *)loadout {
    [self reliable:ClientMsgLoadout
              body:^(MsgWriter *w) {
                [w blob:[loadout subdataWithRange:NSMakeRange(0, MIN(loadout.length, NetProtocolMaxLoadout))]];
              }];
}
- (void)updateSettings:(MatchSettings)s {
    if (_isHost)
        [self reliable:ClientMsgSettings
                  body:^(MsgWriter *w) {
                    MatchSettingsWrite(s, w);
                  }];
}
- (void)addBotName:(NSString *)name loadout:(NSData *)loadout {
    if (_isHost)
        [self reliable:ClientMsgAddBot
                  body:^(MsgWriter *w) {
                    [w string:name maxBytes:63];
                    [w blob:[loadout subdataWithRange:NSMakeRange(0, MIN(loadout.length, NetProtocolMaxLoadout))]];
                  }];
}
- (void)removeBot:(uint8_t)carID {
    if (_isHost)
        [self reliable:ClientMsgRemoveBot
                  body:^(MsgWriter *w) {
                    [w u8:carID];
                  }];
}
- (void)kickCarID:(uint8_t)carID {
    if (_isHost)
        [self reliable:ClientMsgKick
                  body:^(MsgWriter *w) {
                    [w u8:carID];
                  }];
}
- (void)startRace {
    if (_isHost)
        [self reliable:ClientMsgStart
                  body:^(MsgWriter *w){
                  }];
}
- (void)returnToLobby {
    if (_isHost)
        [self reliable:ClientMsgReturnToLobby
                  body:^(MsgWriter *w){
                  }];
}
- (void)reportLoaded {
    [self reliable:ClientMsgLoaded
              body:^(MsgWriter *w){
              }];
}
- (void)reportFinishCarID:(uint8_t)carID time:(float)time {
    [self reliable:ClientMsgFinish
              body:^(MsgWriter *w) {
                [w u8:carID];
                [w f32:time];
              }];
}
- (void)sendStates:(NSDictionary<NSNumber *, NSValue *> *)states {
    [_lock lock];
    NSArray *mine = [self myCarsLocked];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSNumber *key in states)
        if ([mine containsObject:key])
            out[key] = states[key];
    _outgoing = out;
    _outgoingStamp = CACurrentMediaTime() + _clock.offset;
    _outgoingDirty = YES;
    [_lock unlock];
}
- (NSDictionary *)remoteSamplesAt:(NSNumber *)renderTime {
    [_lock lock];
    double t = renderTime ? renderTime.doubleValue : CACurrentMediaTime() + _clock.offset - _interpolationDelay;
    NSArray *mine = [self myCarsLocked];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSNumber *key in _buffers) {
        RemoteCarSample s;
        if (![mine containsObject:key] && [_buffers[key] remoteSampleAt:t result:&s])
            out[key] = RemoteCarSampleBox(s);
    }
    [_lock unlock];
    return out;
}
- (NSDictionary *)remoteStatesAt:(double)t {
    NSDictionary *samples = [self remoteSamplesAt:@(t)];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSNumber *key in samples) {
        RemoteCarSample s = RemoteCarSampleUnbox(samples[key]);
        out[key] = NetCarStateBox(s.state);
    }
    return out;
}
- (NSDictionary *)remoteStates {
    NSDictionary *samples = [self remoteSamplesAt:nil];
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    for (NSNumber *key in samples) {
        RemoteCarSample s = RemoteCarSampleUnbox(samples[key]);
        out[key] = NetCarStateBox(s.state);
    }
    return out;
}
- (void)leave {
    dispatch_async(_queue, ^{
      if (self->_closed)
          return;
      NSData *bye = [MsgWriter message:ClientMsgLeave];
      for (int i = 0; i < 3; i++)
          [self->_channel transmit:bye];
      [self close];
      [self->_server stopReason:@"The host left the race"];
      [self->_lock lock];
      self->_server = nil;
      [self->_lock unlock];
    });
}
- (void)tick {
    if (_closed || !_channel)
        return;
    if (_channel.idle > NetProtocolTimeout) {
        [self disconnect:self.localID ? @"Lost connection to the host" : @"Couldn't reach the host"];
        return;
    }
    double now = CACurrentMediaTime();
    MsgWriter *w = [MsgWriter new];
    if (now - _lastPing >= (_pings < 10 ? 0.05 : 0.2)) {
        _lastPing = now;
        _pings++;
        [w message:ClientMsgPing
              body:^(MsgWriter *b) {
                [b f64:now];
              }];
    }
    [_lock lock];
    if (_outgoingDirty && _localID && _outgoing.count) {
        _outgoingDirty = NO;
        NSDictionary *states = _outgoing;
        double stamp = _outgoingStamp;
        [w message:ClientMsgStates
              body:^(MsgWriter *b) {
                [b f64:stamp];
                [b u8:(uint8_t)MIN(states.count, NetProtocolMaxCars)];
                NSUInteger n = 0;
                for (NSNumber *key in states) {
                    if (n++ >= NetProtocolMaxCars)
                        break;
                    NetCarState state = NetCarStateUnbox(states[key]);
                    [b u8:key.unsignedCharValue];
                    NetCarStateWrite(state, b);
                }
              }];
    }
    [_lock unlock];
    [_channel transmit:w.data];
}
- (void)received:(NSData *)packet {
    if (_closed || !_channel)
        return;
    NSData *payload = [_channel process:packet];
    if (!payload)
        return;
    double arrived = CACurrentMediaTime();
    MsgReader *r = [[MsgReader alloc] initWithData:payload], *body;
    uint8_t type;
    BOOL changed = NO;
    while (!_closed && [r message:&type body:&body])
        if ([self handle:type body:body arrived:arrived])
            changed = YES;
    if (changed && !_closed)
        [self notifyChange];
}
- (BOOL)handle:(uint8_t)type body:(MsgReader *)r arrived:(double)arrived {
    if (type == ServerMsgPong) {
        double sent = [r f64], time = [r f64];
        if (!r.overflow) {
            [_lock lock];
            [_clock addSent:sent serverTime:time received:arrived];
            [_lock unlock];
        }
        return NO;
    }
    if (type == ServerMsgSnapshot) {
        double time = [r f64];
        uint8_t count = [r u8];
        NSMutableArray *states = [NSMutableArray array];
        for (NSUInteger i = 0; i < count; i++) {
            uint8_t car = [r u8];
            float age = [r f32];
            NetCarState state = NetCarStateFromReader(r);
            [states addObject:@[ @(car), @(time - age), NetCarStateBox(state) ]];
        }
        if (r.overflow)
            return NO;
        [_lock lock];
        if (_reportedPhase.kind != NetPhaseKindLobby)
            for (NSArray *entry in states) {
                NSNumber *key = entry[0];
                BOOL found = NO;
                for (NetCar *car in _roster)
                    if (car.id == key.unsignedCharValue && car.inRace) {
                        found = YES;
                        break;
                    }
                if (found) {
                    if (!_buffers[key])
                        _buffers[key] = [SnapshotBuffer new];
                    NetCarState s = NetCarStateUnbox(entry[2]);
                    [_buffers[key] insert:s at:[entry[1] doubleValue]];
                }
            }
        [_lock unlock];
        return NO;
    }
    if (type == ServerMsgAccept) {
        uint8_t client = [r u8], car = [r u8];
        double time = [r f64];
        NSString *name = [r string];
        if (r.overflow)
            return NO;
        [_lock lock];
        _localID = @(client);
        _ownCarID = @(car);
        _serverName = name;
        [_clock seedServerTime:time localTime:arrived];
        [_lock unlock];
        return YES;
    }
    if (type == ServerMsgDisconnect) {
        NSString *reason = [r string];
        [self disconnect:reason.length ? reason : @"Disconnected by the host"];
        return NO;
    }
    if (type == ServerMsgRoster) {
        uint8_t count = [r u8];
        NSMutableArray *entries = [NSMutableArray array];
        for (NSUInteger i = 0; i < count; i++) {
            uint8_t cid = [r u8], owner = [r u8], flags = [r u8];
            NSString *name = [r string];
            [entries addObject:@[ @(cid), @(owner), @(flags), name ]];
        }
        if (r.overflow)
            return NO;
        [_lock lock];
        [_roster removeAllObjects];
        NSMutableSet *ids = [NSMutableSet set];
        for (NSArray *e in entries) {
            NSNumber *cid = e[0];
            uint8_t flags = [e[2] unsignedCharValue];
            [ids addObject:cid];
            [_roster addObject:[[NetCar alloc] initWithID:cid.unsignedCharValue
                                                  ownerID:[e[1] unsignedCharValue]
                                                     name:e[3]
                                                  loadout:_loadouts[cid] ?: [NSData data]
                                                    isBot:(flags & 1) != 0
                                                    ready:(flags & 2) != 0
                                                   inRace:(flags & 4) != 0]];
        }
        for (NSNumber *key in _buffers.allKeys)
            if (![ids containsObject:key])
                [_buffers removeObjectForKey:key];
        for (NSNumber *key in _loadouts.allKeys)
            if (![ids containsObject:key])
                [_loadouts removeObjectForKey:key];
        [_lock unlock];
        return YES;
    }
    if (type == ServerMsgLoadout) {
        NSNumber *key = @([r u8]);
        NSData *data = [r blob];
        if (r.overflow)
            return NO;
        [_lock lock];
        _loadouts[key] = data;
        for (NetCar *car in _roster)
            if (car.id == key.unsignedCharValue) {
                car.loadout = data;
                break;
            }
        [_lock unlock];
        return YES;
    }
    if (type == ServerMsgSettings) {
        MatchSettings s = MatchSettingsFromReader(r);
        if (r.overflow || r.remaining)
            return NO;
        [_lock lock];
        _settings = s;
        [_lock unlock];
        return YES;
    }
    if (type == ServerMsgPhase) {
        NetPhase p = NetPhaseFromReader(r);
        if (r.overflow)
            return NO;
        [_lock lock];
        if (p.kind == NetPhaseKindLobby || p.kind == NetPhaseKindLoading) {
            [_buffers removeAllObjects];
            _outgoing = @{};
            _outgoingDirty = NO;
            [_finishTimes removeAllObjects];
            [_results removeAllObjects];
        }
        _reportedPhase = p;
        [_lock unlock];
        return YES;
    }
    if (type == ServerMsgFinish) {
        NSNumber *key = @([r u8]);
        float time = [r f32];
        if (r.overflow)
            return NO;
        [_lock lock];
        _finishTimes[key] = @(time);
        [_lock unlock];
        return YES;
    }
    if (type == ServerMsgResults) {
        uint8_t count = [r u8];
        if (r.overflow || count > NetProtocolMaxCars || r.remaining != count * 5)
            return NO;
        NSMutableArray *values = [NSMutableArray array];
        NSMutableSet *ids = [NSMutableSet set];
        for (NSUInteger i = 0; i < count; i++) {
            uint8_t cid = [r u8];
            float time = [r f32];
            if ([ids containsObject:@(cid)] || (!isnan(time) && (!isfinite(time) || time <= 0)))
                return NO;
            [ids addObject:@(cid)];
            [values addObject:[[NetResult alloc] initWithCarID:cid time:isnan(time) ? nil : @(time)]];
        }
        if (r.overflow)
            return NO;
        [_lock lock];
        _results = values;
        [_lock unlock];
        return YES;
    }
    return NO;
}
- (void)notifyChange {
    [_lock lock];
    BOOL first = !_notifyPending;
    _notifyPending = YES;
    [_lock unlock];
    if (first)
        dispatch_async(dispatch_get_main_queue(), ^{
          [self->_lock lock];
          self->_notifyPending = NO;
          [self->_lock unlock];
          if (self.onChange)
              self.onChange();
        });
}
- (void)close {
    _closed = YES;
    if (_timer)
        dispatch_source_cancel(_timer);
    _timer = nil;
    [_channel.link close];
    [_lock lock];
    _disconnected = YES;
    [_lock unlock];
}
- (void)disconnect:(NSString *)reason {
    if (_closed)
        return;
    [self close];
    [_server stopReason:@"The host left the race"];
    [_lock lock];
    _server = nil;
    [_lock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{
      if (self.onDisconnect)
          self.onDisconnect(reason);
    });
}
@end
