#import "Net.h"
#import <QuartzCore/QuartzCore.h>
NSErrorDomain const NetErrorDomain = @"Arcline.NetError";
NSError *NetErrorMakeListenFailed(NSString *reason) {
    return [NSError errorWithDomain:NetErrorDomain
                               code:NetErrorListenFailed
                           userInfo:@{
                               NSLocalizedDescriptionKey :
                                   [@"Couldn't open the race to the network: " stringByAppendingString:reason]
                           }];
}
@interface ServerCar : NSObject
@property(nonatomic, strong) NetCar *info;
@property(nonatomic) NetCarState state;
@property(nonatomic) BOOL hasState;
@property(nonatomic) double stateTime;
@end
@implementation ServerCar
@end
@interface ServerPeer : NSObject
@property(nonatomic, strong) RaceNetChannel *channel;
@property(nonatomic) BOOL isHost;
@property(nonatomic, strong) NSNumber *clientID;
@end
@implementation ServerPeer
@end
@interface ServerLink : NSObject
@property(nonatomic, strong) id<DatagramLink> link;
@property(nonatomic) double lastSeen;
@end
@implementation ServerLink
@end
static NSValue *LinkKey(id link) {
    return [NSValue valueWithNonretainedObject:link];
}
static const void *ServerQueueKey = &ServerQueueKey;
@implementation RaceServer {
    NSString *_name;
    uint16_t _port;
    BOOL _isAdvertised, _stopped;
    dispatch_queue_t _queue;
    double _epoch, _grace;
    dispatch_source_t _timer;
    nw_listener_t _listener;
    MatchSettings _settings;
    NetPhase _phase;
    NSMutableArray<ServerCar *> *_cars;
    NSMutableDictionary<NSValue *, ServerPeer *> *_peers;
    NSMutableDictionary<NSValue *, ServerLink *> *_links;
    NSValue *_hostLink;
    NSMutableDictionary<NSNumber *, NSNumber *> *_finishes;
    NSMutableSet<NSNumber *> *_loaded;
    NSNumber *_firstHumanFinish;
    NSArray<NetResult *> *_results;
    uint8_t _nextClientID, _nextCarID;
}
- (instancetype)initWithName:(NSString *)name settings:(MatchSettings)settings {
    if ((self = [super init])) {
        _name = [name copy];
        _settings = settings;
        _queue = dispatch_queue_create("arcline.server", DISPATCH_QUEUE_SERIAL);
        dispatch_queue_set_specific(_queue, ServerQueueKey, (__bridge void *)self, NULL);
        _epoch = CACurrentMediaTime();
        _grace = NetProtocolFinishGrace;
        _cars = [NSMutableArray array];
        _peers = [NSMutableDictionary dictionary];
        _links = [NSMutableDictionary dictionary];
        _finishes = [NSMutableDictionary dictionary];
        _loaded = [NSMutableSet set];
        _results = @[];
        _nextClientID = 1;
    }
    return self;
}
- (void)dealloc {
    if (_timer) dispatch_source_cancel(_timer);
    if (_listener) nw_listener_cancel(_listener);
}
- (void)onQueue:(void (^)(void))work {
    if (dispatch_get_specific(ServerQueueKey) == (__bridge void *)self)
        work();
    else
        dispatch_sync(_queue, work);
}
- (NSString *)name {
    return _name;
}
- (uint16_t)port {
    __block uint16_t v;
    [self onQueue:^{ v = self->_port; }];
    return v;
}
- (BOOL)isAdvertised {
    __block BOOL v;
    [self onQueue:^{ v = self->_isAdvertised; }];
    return v;
}
- (double)finishGrace {
    __block double v;
    [self onQueue:^{ v = self->_grace; }];
    return v;
}
- (void)setFinishGrace:(double)v {
    [self onQueue:^{ self->_grace = v; }];
}
- (double)time {
    return CACurrentMediaTime() - _epoch;
}
- (NSArray *)roster {
    __block NSArray *v;
    [self onQueue:^{
        NSMutableArray *a = [NSMutableArray array];
        for (ServerCar *c in self->_cars) [a addObject:[c.info copy]];
        v = a;
    }];
    return v;
}
- (NetPhase)currentPhase {
    __block NetPhase p;
    [self onQueue:^{ p = self->_phase; }];
    return p;
}
- (BOOL)start:(NSError **)error {
    NSString *lastError = @"unknown error";
    for (int attempt = 0; attempt < 3; attempt++) {
        nw_parameters_t p = nw_parameters_create_secure_udp(NW_PARAMETERS_DISABLE_PROTOCOL,
                                                            NW_PARAMETERS_DEFAULT_CONFIGURATION);
        nw_listener_t listener =
            attempt == 0 ? nw_listener_create_with_port("27911", p) : nw_listener_create(p);
        if (!listener) continue;
        if (attempt < 2) {
            nw_advertise_descriptor_t d = nw_advertise_descriptor_create_bonjour_service(
                _name.UTF8String, NetProtocolServiceType.UTF8String, NULL);
            nw_listener_set_advertise_descriptor(listener, d);
            __weak RaceServer *weak = self;
            nw_listener_set_advertised_endpoint_changed_handler(listener,
                                                                ^(nw_endpoint_t endpoint, bool added) {
                                                                    RaceServer *strong = weak;
                                                                    if (strong && added)
                                                                        strong->_isAdvertised = YES;
                                                                });
        }
        __weak RaceServer *weak = self;
        nw_listener_set_new_connection_handler(listener,
                                               ^(nw_connection_t connection) { [weak accept:connection]; });
        nw_listener_set_queue(listener, _queue);
        dispatch_semaphore_t settled = dispatch_semaphore_create(0);
        __block NSString *failure = nil;
        nw_listener_set_state_changed_handler(listener, ^(nw_listener_state_t state, nw_error_t e) {
            if (state == nw_listener_state_failed) {
                NSError *err = CFBridgingRelease(nw_error_copy_cf_error(e));
                failure = err.description ?: @"unknown error";
                dispatch_semaphore_signal(settled);
            } else if (state == nw_listener_state_ready || state == nw_listener_state_waiting)
                dispatch_semaphore_signal(settled);
        });
        nw_listener_start(listener);
        dispatch_semaphore_wait(settled, dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC));
        __block NSString *settledFailure;
        [self onQueue:^{
            settledFailure = failure;
            nw_listener_set_state_changed_handler(listener, ^(nw_listener_state_t state, nw_error_t e) {
                if (state == nw_listener_state_failed) {
                    NSError *err = CFBridgingRelease(nw_error_copy_cf_error(e));
                    NSLog(@"RaceServer: listener failed: %@", err);
                }
            });
        }];
        if (settledFailure) {
            lastError = settledFailure;
            nw_listener_cancel(listener);
            continue;
        }
        [self onQueue:^{
            self->_listener = listener;
            self->_port = nw_listener_get_port(listener);
            if (!self->_port && attempt == 0) self->_port = NetProtocolPort;
            self->_timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, self->_queue);
            dispatch_source_set_timer(self->_timer, DISPATCH_TIME_NOW,
                                      (uint64_t)(NSEC_PER_SEC / NetProtocolTickRate), 2 * NSEC_PER_MSEC);
            __weak RaceServer *w = self;
            dispatch_source_set_event_handler(self->_timer, ^{ [w tick]; });
            dispatch_resume(self->_timer);
        }];
        return YES;
    }
    if (error) *error = NetErrorMakeListenFailed(lastError);
    return NO;
}
- (void)stop {
    [self stopReason:@"The host closed the race"];
}
- (void)stopReason:(NSString *)reason {
    [self onQueue:^{ [self shutdown:reason]; }];
}
- (id<DatagramLink>)connectLoopbackOn:(dispatch_queue_t)queue receive:(void (^)(NSData *))receive {
    LoopbackLink *client, *server;
    [LoopbackLink pair:queue bQueue:_queue a:&client b:&server];
    [client onReceive:receive];
    __weak RaceServer *weak = self;
    __weak LoopbackLink *weakLink = server;
    [server onReceive:^(NSData *packet) {
        RaceServer *s = weak;
        LoopbackLink *l = weakLink;
        if (s && l) [s received:packet from:l];
    }];
    [self onQueue:^{
        NSValue *key = LinkKey(server);
        ServerLink *entry = [ServerLink new];
        entry.link = server;
        entry.lastSeen = self.time;
        self->_links[key] = entry;
        if (!self->_hostLink) self->_hostLink = key;
    }];
    return client;
}
- (void)accept:(nw_connection_t)connection {
    if (_stopped) {
        nw_connection_cancel(connection);
        return;
    }
    UDPLink *link = [[UDPLink alloc] initWithConnection:connection];
    ServerLink *entry = [ServerLink new];
    entry.link = link;
    entry.lastSeen = self.time;
    _links[LinkKey(link)] = entry;
    __weak RaceServer *weak = self;
    __weak UDPLink *weakLink = link;
    [link startQueue:_queue
             receive:^(NSData *data) {
                 RaceServer *s = weak;
                 UDPLink *l = weakLink;
                 if (s && l) [s received:data from:l];
             }
              failed:nil];
}
- (void)shutdown:(NSString *)reason {
    if (_stopped) return;
    _stopped = YES;
    for (ServerPeer *p in _peers.allValues) [self sendDisconnect:p reason:reason];
    for (ServerLink *l in _links.allValues) [l.link close];
    [_peers removeAllObjects];
    [_links removeAllObjects];
    if (_timer) dispatch_source_cancel(_timer);
    if (_listener) nw_listener_cancel(_listener);
}
- (void)tick {
    if (_stopped) return;
    double now = self.time;
    for (NSValue *key in _links.allKeys) {
        ServerLink *l = _links[key];
        if (!_peers[key] && ![key isEqual:_hostLink] && now - l.lastSeen > 5) {
            [l.link close];
            [_links removeObjectForKey:key];
        }
    }
    for (ServerPeer *peer in _peers.allValues)
        if (peer.channel.idle > NetProtocolTimeout) {
            [self drop:peer reason:nil];
            if (_stopped) return;
        }
    if (_phase.kind == NetPhaseKindLoading && ([self everyoneLoaded] || now >= _phase.time)) {
        _phase = NetPhaseMake(NetPhaseKindCountdown, now + NetProtocolCountdown);
        [self broadcast:[self phaseMessage]];
    }
    if (_phase.kind == NetPhaseKindCountdown && now >= _phase.time) {
        _phase.kind = NetPhaseKindRacing;
        [self broadcast:[self phaseMessage]];
    }
    if (_phase.kind == NetPhaseKindRacing) [self checkRaceOver:now];
    for (ServerPeer *p in _peers.allValues)
        [p.channel
            transmit:p.clientID ? [self snapshot:p.clientID.unsignedCharValue now:now] : [NSData data]];
}
- (NSData *)snapshot:(uint8_t)clientID now:(double)now {
    NSMutableArray *list = [NSMutableArray array];
    for (ServerCar *car in _cars)
        if (car.info.inRace && car.hasState && car.info.ownerID != clientID) [list addObject:car];
    return [RaceMsgWriter message:ServerMsgSnapshot
                         body:^(RaceMsgWriter *w) {
                             [w f64:now];
                             [w u8:(uint8_t)list.count];
                             for (ServerCar *car in list) {
                                 [w u8:car.info.id];
                                 [w f32:(float)fmax(0, now - car.stateTime)];
                                 NetCarStateWrite(car.state, w);
                             }
                         }];
}
- (void)received:(NSData *)packet from:(id<DatagramLink>)link {
    NSValue *key = LinkKey(link);
    ServerLink *entry = _links[key];
    if (_stopped || !entry) return;
    entry.lastSeen = self.time;
    NSData *body = [RaceNetChannel outOfBandBody:packet];
    if (body) {
        [self outOfBand:body link:link];
        return;
    }
    ServerPeer *peer = _peers[key];
    if (!peer) {
        peer = [ServerPeer new];
        peer.channel = [[RaceNetChannel alloc] initWithLink:link];
        peer.isHost = [key isEqual:_hostLink];
        _peers[key] = peer;
    }
    NSData *payload = [peer.channel process:packet];
    if (!payload) return;
    RaceMsgReader *r = [[RaceMsgReader alloc] initWithData:payload], *b;
    uint8_t type;
    while ([r message:&type body:&b]) {
        if (!_peers[key] || _stopped) return;
        [self handle:type body:b peer:peer];
    }
}
- (void)outOfBand:(NSData *)body link:(id<DatagramLink>)link {
    RaceMsgReader *r = [[RaceMsgReader alloc] initWithData:body];
    if ([r u8] != OutOfBandMsgInfoRequest) return;
    RaceMsgWriter *w = [RaceMsgWriter new], *p = [RaceMsgWriter new];
    [w u8:OutOfBandMsgInfoResponse];
    [w u16:NetProtocolVersion];
    [w string:_name maxBytes:63];
    [w u8:(uint8_t)_cars.count];
    [w u8:NetProtocolMaxCars];
    NetPhaseWrite(_phase, p);
    [w u8:((const uint8_t *)p.data.bytes)[0]];
    MatchSettingsWrite(_settings, w);
    [link send:[RaceNetChannel outOfBand:w.data]];
}
- (ServerCar *)car:(uint8_t)carID {
    for (ServerCar *c in _cars)
        if (c.info.id == carID) return c;
    return nil;
}
- (void)handle:(uint8_t)type body:(RaceMsgReader *)r peer:(ServerPeer *)peer {
    double now = self.time;
    if (type == ClientMsgPing) {
        double sent = [r f64];
        [peer.channel transmit:[RaceMsgWriter message:ServerMsgPong
                                             body:^(RaceMsgWriter *w) {
                                                 [w f64:sent];
                                                 [w f64:self.time];
                                             }]];
        return;
    }
    if (type == ClientMsgLeave) {
        [self drop:peer reason:nil];
        return;
    }
    if (type == ClientMsgJoin) {
        [self join:peer reader:r];
        return;
    }
    if (!peer.clientID) return;
    uint8_t client = peer.clientID.unsignedCharValue;
    switch (type) {
    case ClientMsgStates: {
        if (_phase.kind == NetPhaseKindLobby) return;
        double stamp = fmin([r f64], now);
        uint8_t count = [r u8];
        for (int i = 0; i < count; i++) {
            uint8_t cid = [r u8];
            NetCarState state = NetCarStateFromReader(r);
            ServerCar *c = [self car:cid];
            if (!r.overflow && c && c.info.ownerID == client && c.info.inRace && stamp > c.stateTime) {
                c.state = state;
                c.stateTime = stamp;
                c.hasState = YES;
            }
        }
        break;
    }
    case ClientMsgReady: {
        BOOL ready = [r bool];
        if (_phase.kind != NetPhaseKindLobby) return;
        for (ServerCar *c in _cars)
            if (c.info.ownerID == client && !c.info.isBot) {
                c.info.ready = ready;
                [self broadcast:[self rosterMessage]];
                break;
            }
        break;
    }
    case ClientMsgLoadout: {
        NSData *data = [r blob];
        data = [data subdataWithRange:NSMakeRange(0, MIN(data.length, NetProtocolMaxLoadout))];
        for (ServerCar *c in _cars)
            if (c.info.ownerID == client && !c.info.isBot) {
                c.info.loadout = data;
                [self broadcast:[self loadoutMessage:c.info]];
                break;
            }
        break;
    }
    case ClientMsgLoaded:
        if (_phase.kind == NetPhaseKindLoading) [_loaded addObject:@(client)];
        break;
    case ClientMsgFinish: {
        uint8_t cid = [r u8];
        float time = [r f32];
        ServerCar *c = [self car:cid];
        if (r.overflow || !isfinite(time) || time <= 0 || _phase.kind != NetPhaseKindRacing || !c ||
            c.info.ownerID != client || !c.info.inRace || _finishes[@(cid)])
            return;
        _finishes[@(cid)] = @(time);
        if (!c.info.isBot && !_firstHumanFinish) _firstHumanFinish = @(now);
        [self broadcast:[RaceMsgWriter message:ServerMsgFinish
                                      body:^(RaceMsgWriter *w) {
                                          [w u8:cid];
                                          [w f32:time];
                                      }]];
        [self checkRaceOver:now];
        break;
    }
    default:
        if (peer.isHost) [self hostCommand:type reader:r host:client now:now];
        break;
    }
}
- (void)hostCommand:(uint8_t)type reader:(RaceMsgReader *)r host:(uint8_t)host now:(double)now {
    switch (type) {
    case ClientMsgSettings: {
        MatchSettings s = MatchSettingsFromReader(r);
        if (r.overflow || r.remaining || _phase.kind != NetPhaseKindLobby ||
            (s.trackIndex == _settings.trackIndex && s.trackSeed == _settings.trackSeed &&
             s.laps == _settings.laps))
            return;
        _settings = s;
        [self broadcast:[self settingsMessage]];
        break;
    }
    case ClientMsgAddBot: {
        NSString *name = [r string];
        NSData *loadout = [r blob];
        if (r.overflow || _phase.kind != NetPhaseKindLobby || _cars.count >= NetProtocolMaxCars) return;
        NetCar *car = [self addCar:host name:name loadout:loadout bot:YES];
        [self broadcast:[self loadoutMessage:car]];
        [self broadcast:[self rosterMessage]];
        break;
    }
    case ClientMsgRemoveBot: {
        ServerCar *car = [self car:[r u8]];
        if (_phase.kind != NetPhaseKindLobby || !car || !car.info.isBot) return;
        [_cars removeObject:car];
        [self broadcast:[self rosterMessage]];
        break;
    }
    case ClientMsgKick: {
        ServerCar *car = [self car:[r u8]];
        if (!car || car.info.ownerID == host) return;
        for (ServerPeer *p in _peers.allValues)
            if (p.clientID && p.clientID.unsignedCharValue == car.info.ownerID) {
                [self drop:p reason:@"The host removed you from the race"];
                break;
            }
        break;
    }
    case ClientMsgStart: {
        if (_phase.kind != NetPhaseKindLobby) return;
        for (ServerCar *c in _cars)
            if (!c.info.isBot && !c.info.ready && c.info.ownerID != host) return;
        for (ServerCar *c in _cars) {
            c.info.inRace = YES;
            c.hasState = NO;
            c.stateTime = -INFINITY;
        }
        [_finishes removeAllObjects];
        _results = @[];
        _firstHumanFinish = nil;
        [_loaded removeAllObjects];
        _phase = NetPhaseMake(NetPhaseKindLoading, now + NetProtocolLoadTimeout);
        [self broadcast:[self rosterMessage]];
        [self broadcast:[self phaseMessage]];
        break;
    }
    case ClientMsgReturnToLobby: {
        if (_phase.kind != NetPhaseKindResults) return;
        for (ServerCar *c in _cars) {
            c.info.inRace = NO;
            if (!c.info.isBot) c.info.ready = NO;
        }
        [_finishes removeAllObjects];
        _phase = NetPhaseMake(NetPhaseKindLobby, 0);
        [self broadcast:[self rosterMessage]];
        [self broadcast:[self phaseMessage]];
        break;
    }
    default:
        break;
    }
}
- (void)join:(ServerPeer *)peer reader:(RaceMsgReader *)r {
    uint16_t version = [r u16];
    NSString *name = [r string];
    NSData *loadout = [r blob];
    if (r.overflow || peer.clientID) return;
    if (version != NetProtocolVersion) {
        NSString *age = version < NetProtocolVersion ? @"a newer" : @"an older";
        [self drop:peer
            reason:[NSString stringWithFormat:
                                 @"Can't join: the host has %@ version of the game (protocol %u, yours %u)",
                                 age, NetProtocolVersion, version]];
        return;
    }
    if (_cars.count >= NetProtocolMaxCars) {
        [self drop:peer reason:@"This race is full"];
        return;
    }
    uint8_t cid = _nextClientID;
    BOOL used;
    do {
        used = cid == 0;
        for (ServerPeer *p in _peers.allValues)
            if (p.clientID && p.clientID.unsignedCharValue == cid) used = YES;
        if (used) cid++;
    } while (used);
    _nextClientID = cid + 1;
    peer.clientID = @(cid);
    NetCar *car = [self addCar:cid name:name loadout:loadout bot:NO];
    [peer.channel queueReliable:[RaceMsgWriter message:ServerMsgAccept
                                              body:^(RaceMsgWriter *w) {
                                                  [w u8:cid];
                                                  [w u8:car.id];
                                                  [w f64:self.time];
                                                  [w string:self->_name maxBytes:63];
                                              }]];
    [peer.channel queueReliable:[self settingsMessage]];
    for (ServerCar *other in _cars)
        if (other.info.id != car.id) [peer.channel queueReliable:[self loadoutMessage:other.info]];
    [self broadcast:[self loadoutMessage:car]];
    [self broadcast:[self rosterMessage]];
    [peer.channel queueReliable:[self phaseMessage]];
    for (NSNumber *key in _finishes) {
        float time = _finishes[key].floatValue;
        [peer.channel queueReliable:[RaceMsgWriter message:ServerMsgFinish
                                                  body:^(RaceMsgWriter *w) {
                                                      [w u8:key.unsignedCharValue];
                                                      [w f32:time];
                                                  }]];
    }
    if (_phase.kind == NetPhaseKindResults) [peer.channel queueReliable:[self resultsMessage]];
}
- (NetCar *)addCar:(uint8_t)owner name:(NSString *)name loadout:(NSData *)loadout bot:(BOOL)bot {
    uint8_t cid = _nextCarID;
    while ([self car:cid]) cid++;
    _nextCarID = cid + 1;
    NSString *trimmed =
        [name stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
    if (!trimmed.length)
        trimmed = [NSString stringWithFormat:@"Driver %u", (unsigned)cid + 1];
    else {
        __block NSUInteger end = 0, count = 0;
        [trimmed enumerateSubstringsInRange:NSMakeRange(0, trimmed.length)
                                    options:NSStringEnumerationByComposedCharacterSequences
                                 usingBlock:^(NSString *part, NSRange range, NSRange enclosing, BOOL *stop) {
                                     if (count++ >= NetProtocolMaxName)
                                         *stop = YES;
                                     else
                                         end = NSMaxRange(range);
                                 }];
        trimmed = [trimmed substringToIndex:end];
    }
    NSData *data = [loadout subdataWithRange:NSMakeRange(0, MIN(loadout.length, NetProtocolMaxLoadout))];
    NetCar *car = [[NetCar alloc] initWithID:cid
                                     ownerID:owner
                                        name:trimmed
                                     loadout:data
                                       isBot:bot
                                       ready:bot
                                      inRace:NO];
    ServerCar *entry = [ServerCar new];
    entry.info = car;
    entry.stateTime = -INFINITY;
    [_cars addObject:entry];
    return car;
}
- (void)sendDisconnect:(ServerPeer *)peer reason:(NSString *)reason {
    NSData *msg = [RaceMsgWriter message:ServerMsgDisconnect body:^(RaceMsgWriter *w) { [w string:reason]; }];
    for (int i = 0; i < 3; i++) [peer.channel transmit:msg];
}
- (void)drop:(ServerPeer *)peer reason:(NSString *)reason {
    if (reason) [self sendDisconnect:peer reason:reason];
    NSValue *key = LinkKey(peer.channel.link);
    [_peers removeObjectForKey:key];
    [_links removeObjectForKey:key];
    [peer.channel.link close];
    if (peer.isHost) {
        [self shutdown:@"The host left the race"];
        return;
    }
    if (!peer.clientID) return;
    uint8_t cid = peer.clientID.unsignedCharValue;
    for (ServerCar *car in [_cars copy])
        if (car.info.ownerID == cid) {
            [_finishes removeObjectForKey:@(car.info.id)];
            [_cars removeObject:car];
        }
    [self broadcast:[self rosterMessage]];
    if (_phase.kind == NetPhaseKindRacing) [self checkRaceOver:self.time];
}
- (void)checkRaceOver:(double)now {
    NSMutableArray *finished = [NSMutableArray array], *unfinished = [NSMutableArray array];
    for (ServerCar *car in _cars)
        if (car.info.inRace) {
            if (_finishes[@(car.info.id)])
                [finished addObject:car];
            else
                [unfinished addObject:car];
        }
    if (unfinished.count && !(_firstHumanFinish && now - _firstHumanFinish.doubleValue >= _grace)) return;
    [finished sortUsingComparator:^NSComparisonResult(ServerCar *a, ServerCar *b) {
        float x = self->_finishes[@(a.info.id)].floatValue, y = self->_finishes[@(b.info.id)].floatValue;
        if (x < y) return NSOrderedAscending;
        if (x > y) return NSOrderedDescending;
        return a.info.id < b.info.id ? NSOrderedAscending
                                     : (a.info.id > b.info.id ? NSOrderedDescending : NSOrderedSame);
    }];
    [unfinished sortUsingComparator:^NSComparisonResult(ServerCar *a, ServerCar *b) {
        float x = a.hasState ? a.state.progress : -INFINITY, y = b.hasState ? b.state.progress : -INFINITY;
        return x > y ? NSOrderedAscending : (x < y ? NSOrderedDescending : NSOrderedSame);
    }];
    NSMutableArray *results = [NSMutableArray array];
    for (ServerCar *c in finished)
        [results addObject:[[NetResult alloc] initWithCarID:c.info.id time:_finishes[@(c.info.id)]]];
    for (ServerCar *c in unfinished) [results addObject:[[NetResult alloc] initWithCarID:c.info.id time:nil]];
    _results = results;
    _phase = NetPhaseMake(NetPhaseKindResults, 0);
    [self broadcast:[self resultsMessage]];
    [self broadcast:[self phaseMessage]];
}
- (BOOL)everyoneLoaded {
    NSMutableSet *owners = [NSMutableSet set], *connected = [NSMutableSet set];
    for (ServerCar *c in _cars)
        if (c.info.inRace) [owners addObject:@(c.info.ownerID)];
    for (ServerPeer *p in _peers.allValues)
        if (p.clientID) [connected addObject:p.clientID];
    [owners intersectSet:connected];
    return [owners isSubsetOfSet:_loaded];
}
- (void)broadcast:(NSData *)message {
    for (ServerPeer *p in _peers.allValues)
        if (p.clientID) [p.channel queueReliable:message];
}
- (NSData *)rosterMessage {
    return [RaceMsgWriter message:ServerMsgRoster
                         body:^(RaceMsgWriter *w) {
                             [w u8:(uint8_t)self->_cars.count];
                             for (ServerCar *c in self->_cars) {
                                 NetCar *car = c.info;
                                 [w u8:car.id];
                                 [w u8:car.ownerID];
                                 [w u8:(car.isBot ? 1 : 0) | (car.ready ? 2 : 0) | (car.inRace ? 4 : 0)];
                                 [w string:car.name maxBytes:63];
                             }
                         }];
}
- (NSData *)loadoutMessage:(NetCar *)car {
    return [RaceMsgWriter message:ServerMsgLoadout
                         body:^(RaceMsgWriter *w) {
                             [w u8:car.id];
                             [w blob:car.loadout];
                         }];
}
- (NSData *)settingsMessage {
    return [RaceMsgWriter message:ServerMsgSettings
                         body:^(RaceMsgWriter *w) { MatchSettingsWrite(self->_settings, w); }];
}
- (NSData *)phaseMessage {
    return [RaceMsgWriter message:ServerMsgPhase body:^(RaceMsgWriter *w) { NetPhaseWrite(self->_phase, w); }];
}
- (NSData *)resultsMessage {
    return [RaceMsgWriter message:ServerMsgResults
                         body:^(RaceMsgWriter *w) {
                             [w u8:(uint8_t)self->_results.count];
                             for (NetResult *r in self->_results) {
                                 [w u8:r.carID];
                                 [w f32:r.time ? r.time.floatValue : NAN];
                             }
                         }];
}
@end
