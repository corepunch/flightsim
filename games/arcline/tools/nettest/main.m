#import "Net.h"
#import <Foundation/Foundation.h>
#import <Network/Network.h>
#import <simd/simd.h>

static int failures;
static void check(BOOL ok, NSString *what) {
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
    if (!ok) failures++;
}
static BOOL waitFor(double timeout, BOOL (^condition)(void)) {
    NSDate *end = [NSDate dateWithTimeIntervalSinceNow:timeout];
    while (end.timeIntervalSinceNow > 0) {
        if (condition()) return YES;
        [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    }
    return condition();
}
static void pauseFor(double seconds) {
    waitFor(seconds, ^BOOL { return NO; });
}
static NetCarState truth(uint8_t carID, double t) {
    float r = 40;
    float w = 0.5;
    float a = w * (float)t + carID;
    NetCarState s = NetCarStateMake();
    s.position = (simd_float3){carID * 100 + r * cosf(a), 0, r * sinf(a)};
    s.velocity = (simd_float3){-r * w * sinf(a), 0, r * w * cosf(a)};
    s.orientation = simd_quaternion(-a, (simd_float3){0, 1, 0});
    s.progress = (float)t * 20;
    s.steer = 0.3;
    return s;
}
static BOOL all(NSArray<RaceClient *> *clients, BOOL (^test)(RaceClient *)) {
    for (RaceClient *client in clients) {
        if (!test(client)) return NO;
    }
    return YES;
}
static BOOL phases(NSArray<RaceClient *> *clients, NetPhaseKind kind, BOOL reported) {
    return all(clients, ^BOOL(RaceClient *c) { return (reported ? c.reportedPhase : c.phase).kind == kind; });
}
static BOOL hasNoPoses(NSArray<RaceClient *> *clients) {
    return all(clients, ^BOOL(RaceClient *c) { return c.remoteStates.count == 0; });
}
static BOOL resultsEqual(NSArray<NetResult *> *a, NSArray<NetResult *> *b) {
    if (a.count != b.count) return NO;
    for (NSUInteger i = 0; i < a.count; i++) {
        if (a[i].carID != b[i].carID || (a[i].time != b[i].time && ![a[i].time isEqual:b[i].time])) return NO;
    }
    return YES;
}
@interface RaceDatagramCapture : NSObject <DatagramLink>
@property (nonatomic, readonly) NSMutableArray<NSData *> *packets;
@end

@implementation RaceDatagramCapture
- (instancetype)init {
    if ((self = [super init])) _packets = [NSMutableArray array];
    return self;
}
- (void)send:(NSData *)packet { [_packets addObject:packet]; }
- (void)close {}
@end

static void checkChannelReliability(void) {
    RaceDatagramCapture *wire = [RaceDatagramCapture new];
    RaceNetChannel *host[2], *client[2];
    for (NSUInteger i = 0; i < 2; i++) {
        host[i] = [[RaceNetChannel alloc] initWithLink:wire];
        client[i] = [[RaceNetChannel alloc] initWithLink:wire];
    }
    NSData *empty = [NSData data];
    NSData *reliable = [NSMutableData dataWithLength:400];
    NSData *update = [@"pose" dataUsingEncoding:NSUTF8StringEncoding];
    [host[0] queueReliable:reliable];
    NSUInteger first = wire.packets.count;
    [host[0] transmit:empty];
    check(wire.packets.count - first == 1, @"one datagram lost on the first link");

    // The other client receives and acknowledges its own reliable block while the first link is losing packets.
    [host[1] queueReliable:update];
    [host[1] transmit:empty];
    check([[client[1] process:wire.packets.lastObject] isEqualToData:update], @"second client receives its own block");
    check([client[1] process:wire.packets.lastObject] == nil, @"second client discards a duplicate");
    [client[1] transmit:empty];
    [host[1] process:wire.packets.lastObject];
    check(!host[1].hasPendingReliable && host[0].hasPendingReliable, @"acknowledgments stay on their own link");

    for (NSUInteger i = 0; i < 2; i++) {
        [host[0] transmit:update];
        check([[client[0] process:wire.packets.lastObject] isEqualToData:update], @"later updates arrive without reliable data");
        [client[0] transmit:empty];
        [host[0] process:wire.packets.lastObject];
    }
    NSUInteger retryStart = wire.packets.count;
    [host[0] transmit:empty];
    NSArray<NSData *> *retry = [wire.packets subarrayWithRange:NSMakeRange(retryStart, wire.packets.count - retryStart)];
    NSData *decoded = nil;
    for (NSData *packet in retry) {
        check(decoded == nil, @"reliable payload completes only once");
        decoded = [client[0] process:packet];
    }
    check([decoded isEqualToData:reliable], @"first client receives the retried reliable data");
    for (NSData *packet in retry) {
        check([client[0] process:packet] == nil, @"first client drops the repeated datagram");
    }
    [client[0] transmit:empty];
    [host[0] process:wire.packets.lastObject];
    check(!host[0].hasPendingReliable, @"the retry is acknowledged");

    host[0] = [[RaceNetChannel alloc] initWithLink:wire];
    client[0] = [[RaceNetChannel alloc] initWithLink:wire];
    [host[0] queueReliable:update];
    [host[0] transmit:empty];
    check([[client[0] process:wire.packets.lastObject] isEqualToData:update], @"fresh channels deliver after reconnect");
    check(client[0].incomingSequence == 1 && client[1].incomingSequence == 1, @"reconnect starts at one without touching the other link");
    [client[0] transmit:empty];
    [host[0] process:wire.packets.lastObject];
    check(!host[0].hasPendingReliable, @"reconnected link acknowledges its first block");
    [host[1] transmit:update];
    check([[client[1] process:wire.packets.lastObject] isEqualToData:update] && client[1].incomingSequence == 2,
         @"second client continues on its original sequence");
}

int main(void) {
    @autoreleasepool {
        setvbuf(stdout, NULL, _IONBF, 0);
        checkChannelReliability();
        NetCarState before = NetCarStateMake();
        before.position = (simd_float3){70, -2, 0};
        NetCarState after = before;
        after.position = (simd_float3){10, 0.6, 0};
        SnapshotBuffer *buffer = [SnapshotBuffer new];
        [buffer insert:before at:1];
        [buffer insert:after at:1.04];
        NetCarState sampled;
        check([buffer sampleAt:1.02 result:&sampled] && simd_equal(sampled.position, after.position),
              @"large respawn jump resets interpolation");

        buffer = [SnapshotBuffer new];
        RemoteCarSample fresh, stale, resumed;
        check(![buffer remoteSampleAt:10 result:&fresh],
              @"no remote pose or collider before the first sample");
        NetCarState pose = NetCarStateMake();
        pose.velocity = (simd_float3){20, 0, 0};
        [buffer insert:pose at:10];
        BOOL hasFresh = [buffer remoteSampleAt:10.25 result:&fresh];
        BOOL hasStale = [buffer remoteSampleAt:10.5 result:&stale];
        check(hasFresh && fresh.allowsCollision, @"ordinary extrapolation keeps the remote collider");
        check(hasStale && hasFresh && !stale.allowsCollision &&
                  simd_equal(stale.state.position, fresh.state.position),
              @"stale pose remains visible but does not collide");
        pose.position = (simd_float3){11, 0, 0};
        [buffer insert:pose at:10.55];
        check([buffer remoteSampleAt:10.55 result:&resumed] && resumed.allowsCollision &&
                  simd_equal(resumed.state.position, pose.position),
              @"fresh data resumes the collider at the new pose");

        NSDate *t0 = [NSDate date];
        MatchSettings settings = {.trackIndex = 2, .trackSeed = 42, .laps = 3};
        NSError *error = nil;
        RaceClient *host = [RaceClient hostName:@"Host"
                                           room:nil
                                        loadout:[NSData dataWithBytes:(uint8_t[]){1, 2, 3} length:3]
                                       settings:settings
                                          error:&error];
        if (!host) {
            fprintf(stderr, "host failed: %s\n", error.description.UTF8String);
            return 1;
        }
        RaceServer *server = host.server;
        printf("server on UDP %u\n", server.port);
        check(server.port != 0, @"server bound a UDP port");
        check(waitFor(2, ^BOOL { return host.localID != nil; }), @"host client accepted over loopback");
        __block NSString *deadReason = nil;
        RaceClient *dead = [RaceClient joinHost:@"127.0.0.1" port:9 name:@"Nobody" loadout:[NSData data]];
        dead.onDisconnect = ^(NSString *reason) { deadReason = reason; };
        uint8_t bytes[400];
        for (NSUInteger i = 0; i < sizeof(bytes); i++) bytes[i] = (uint8_t)i;
        NSData *bigLoadout = [NSData dataWithBytes:bytes length:sizeof(bytes)];
        RaceClient *g1 = [RaceClient joinHost:@"127.0.0.1"
                                         port:server.port
                                         name:@"Guest One"
                                      loadout:bigLoadout];
        RaceClient *g2 = [RaceClient joinHost:@"127.0.0.1"
                                         port:server.port
                                         name:@"Guest Two"
                                      loadout:[NSData dataWithBytes:(uint8_t[]){9} length:1]];
        __block NSString *g2Reason = nil;
        g2.onDisconnect = ^(NSString *reason) { g2Reason = reason; };
        __block int hostChanges = 0;
        host.onChange = ^{
            hostChanges++;
            NSCAssert(NSThread.isMainThread, @"change callback not on main thread");
        };
        NSArray<RaceClient *> *clients = @[ host, g1, g2 ];
        check(waitFor(3, ^BOOL { return all(clients, ^BOOL(RaceClient *c) { return c.cars.count == 3; }); }),
              @"roster of 3 synced to all clients");
        check(all(clients,
                  ^BOOL(RaceClient *c) {
                      MatchSettings s = c.settings;
                      return s.trackIndex == settings.trackIndex && s.trackSeed == settings.trackSeed &&
                             s.laps == settings.laps;
                  }),
              @"settings synced");
        NetCar *guest = nil;
        for (NetCar *car in g2.cars)
            if ([car.name isEqualToString:@"Guest One"]) guest = car;
        check([guest.loadout isEqualToData:bigLoadout], @"400-byte loadout delivered to other guests");
        NSMutableSet *ids = [NSMutableSet set];
        for (RaceClient *c in clients)
            if (c.localID) [ids addObject:c.localID];
        check(ids.count == 3, @"distinct client ids");
        check(all(clients, ^BOOL(RaceClient *c) { return c.myCarIDs.count == 1; }),
              @"each client owns one car");
        RaceMsgWriter *encoded = [RaceMsgWriter new];
        MatchSettingsWrite(settings, encoded);
        check(encoded.count == 11, @"lobby settings carry only track, seed and laps");

        dispatch_queue_t q = dispatch_queue_create("rawjoin", DISPATCH_QUEUE_SERIAL);
        __block NSString *reason = nil;
        nw_endpoint_t endpoint =
            nw_endpoint_create_host("127.0.0.1", [[NSString stringWithFormat:@"%u", server.port] UTF8String]);
        UDPLink *link = [[UDPLink alloc]
            initWithConnection:nw_connection_create(endpoint, nw_parameters_create_secure_udp(
                                                                  NW_PARAMETERS_DISABLE_PROTOCOL,
                                                                  NW_PARAMETERS_DEFAULT_CONFIGURATION))];
        RaceNetChannel *channel = [[RaceNetChannel alloc] initWithLink:link];
        [link startQueue:q
                 receive:^(NSData *data) {
                     NSData *payload = [channel process:data];
                     if (!payload) return;
                     RaceMsgReader *reader = [[RaceMsgReader alloc] initWithData:payload];
                     RaceMsgReader *body;
                     uint8_t type;
                     while ([reader message:&type body:&body])
                         if (type == ServerMsgDisconnect) reason = [body string];
                 }
                  failed:nil];
        dispatch_sync(q, ^{
            [channel queueReliable:[RaceMsgWriter message:ClientMsgJoin
                                                 body:^(RaceMsgWriter *w) {
                                                     [w u16:2];
                                                     [w string:@"Old"];
                                                     [w blob:[NSData data]];
                                                 }]];
            [channel transmit:[NSData data]];
        });
        waitFor(2, ^BOOL {
            __block BOOL found;
            dispatch_sync(q, ^{ found = reason != nil; });
            return found;
        });
        __block NSString *got;
        dispatch_sync(q, ^{ got = reason; });
        check([got containsString:@"newer version"],
              [NSString stringWithFormat:@"version mismatch rejected: %@", got ?: @"nil"]);
        [link close];
        check(host.cars.count == 3, @"rejected joiner never entered the roster");
        [host addBotName:@"Robo" loadout:[NSData dataWithBytes:(uint8_t[]){7, 7} length:2]];
        check(waitFor(2, ^BOOL { return all(clients, ^BOOL(RaceClient *c) { return c.cars.count == 4; }); }),
              @"bot added and synced");
        NetCar *own = nil;
        for (NetCar *car in host.cars)
            if (!car.isBot && car.ownerID == host.localID.unsignedCharValue) own = car;
        check(host.myCarIDs.count == 2 && host.myCarIDs.firstObject.unsignedCharValue == own.id,
              @"host owns its car first, then the bot");
        [host startRace];
        pauseFor(0.4);
        check(host.phase.kind == NetPhaseKindLobby, @"start refused while guests aren't ready");
        [g1 setReady:YES];
        [g2 setReady:YES];
        check(waitFor(2, ^BOOL { return host.canStart; }), @"all guests ready");
        server.finishGrace = 1.5;
        [host startRace];
        check(waitFor(2, ^BOOL { return phases(clients, NetPhaseKindLoading, NO); }), @"all clients loading");
        uint64_t firstGrid = host.raceSeed;
        check(firstGrid && g1.raceSeed == firstGrid && g2.raceSeed == firstGrid, @"shared grid seed");
        [host reportLoaded];
        [g1 reportLoaded];
        pauseFor(0.5);
        check(phases(clients, NetPhaseKindLoading, NO), @"countdown waits for the last racer to load");
        [g2 reportLoaded];
        check(waitFor(2, ^BOOL { return phases(clients, NetPhaseKindCountdown, NO); }),
              @"all clients in countdown");
        check(host.raceSeed == firstGrid && g1.raceSeed == firstGrid && g2.raceSeed == firstGrid,
              @"countdown preserves the loading seed");
        NSMutableSet *starts = [NSMutableSet set];
        for (RaceClient *c in clients) [starts addObject:@(c.phase.time)];
        check(starts.count == 1 && fabs(host.phase.time - server.time - 4) < 0.1,
              @"identical countdown start ≈ now + 4 s");
        pauseFor(0.6);
        for (NSUInteger i = 0; i < clients.count; i++) {
            RaceClient *c = clients[i];
            double skew = c.serverTime - server.time;
            printf("     client %lu clock skew %.3f ms, ping %.3f ms\n", (unsigned long)i, skew * 1000,
                   c.ping * 1000);
            check(fabs(skew) < 0.005,
                  [NSString stringWithFormat:@"client %lu server clock within 5 ms", (unsigned long)i]);
        }
        dispatch_queue_t streaming = dispatch_queue_create("stream", DISPATCH_QUEUE_SERIAL);
        dispatch_group_t streamGroup = dispatch_group_create();
        NSLock *streamLock = [NSLock new];
        __block BOOL keepStreaming = YES;
        dispatch_group_async(streamGroup, streaming, ^{
            while (YES) {
                [streamLock lock];
                BOOL keep = keepStreaming;
                [streamLock unlock];
                if (!keep) break;
                @autoreleasepool {
                    for (RaceClient *c in clients) {
                        double t = c.serverTime;
                        NSMutableDictionary *states = [NSMutableDictionary dictionary];
                        for (NSNumber *carID in c.myCarIDs)
                            states[carID] = NetCarStateBox(truth(carID.unsignedCharValue, t));
                        [c sendStates:states];
                    }
                }
                [NSThread sleepForTimeInterval:1.0 / 60];
            }
        });
        float maxErr = 0;
        float maxAngle = 0;
        int samples = 0;
        BOOL sawAll = YES;
        NSDate *streamEnd = [NSDate dateWithTimeIntervalSinceNow:2.2];
        pauseFor(0.4);
        while (streamEnd.timeIntervalSinceNow > 0) {
            for (RaceClient *c in clients) {
                double rt = c.serverTime - c.interpolationDelay;
                NSDictionary<NSNumber *, NSValue *> *remote = [c remoteStatesAt:rt];
                if (remote.count != 4 - c.myCarIDs.count) sawAll = NO;
                for (NSNumber *carID in remote) {
                    NetCarState s = NetCarStateUnbox(remote[carID]);
                    NetCarState want = truth(carID.unsignedCharValue, rt);
                    maxErr = fmaxf(maxErr, simd_distance(s.position, want.position));
                    simd_quatf delta = simd_mul(s.orientation, simd_inverse(want.orientation));
                    maxAngle = fmaxf(maxAngle, fmodf(fabsf(simd_angle(delta)), 2 * (float)M_PI));
                    samples++;
                }
            }
            pauseFor(0.02);
        }
        [streamLock lock];
        keepStreaming = NO;
        [streamLock unlock];
        dispatch_group_wait(streamGroup, DISPATCH_TIME_FOREVER);
        printf("     %d samples, max position error %.4f m, max angle error %.5f rad\n", samples, maxErr,
               fminf(maxAngle, 2 * (float)M_PI - maxAngle));
        check(sawAll, @"every client sees every other car");
        check(samples > 100 && maxErr < 0.1,
              @"interpolated positions track the true trajectory (< 10 cm at 20 m/s)");
        check(fminf(maxAngle, 2 * (float)M_PI - maxAngle) < 0.01,
              @"interpolated orientation tracks the truth");
        NSDictionary *ext = [host remoteStatesAt:host.serverTime + 5];
        NSNumber *g1Car = g1.myCarIDs[0];
        NSValue *extValue = ext[g1Car];
        check(extValue && simd_distance(NetCarStateUnbox(extValue).position,
                                        truth(g1Car.unsignedCharValue, host.serverTime).position) < 40,
              @"extrapolation holds after 0.25 s");
        NSValue *sampleValue = [host remoteSamplesAt:@(host.serverTime + 5)][g1Car];
        check(sampleValue && !RemoteCarSampleUnbox(sampleValue).allowsCollision,
              @"live client keeps the visual pose but exposes the stale collider state");
        check(waitFor(4, ^BOOL { return phases(clients, NetPhaseKindRacing, YES); }),
              @"server confirmed racing at GO");
        NSNumber *botID = host.myCarIDs[1];
        [g1 reportFinishCarID:botID.unsignedCharValue time:1];
        [g1 reportFinishCarID:g1Car.unsignedCharValue time:62];
        [g1 reportFinishCarID:g1Car.unsignedCharValue time:1];
        pauseFor(0.1);
        [g2 reportFinishCarID:g2.myCarIDs[0].unsignedCharValue time:61];
        pauseFor(0.1);
        [host reportFinishCarID:host.myCarIDs[0].unsignedCharValue time:60.5];
        check(
            waitFor(
                1, ^BOOL { return all(clients, ^BOOL(RaceClient *c) { return c.finishTimes.count == 3; }); }),
            @"per-car finish notifications");
        check(phases(clients, NetPhaseKindRacing, NO), @"still racing during the grace period");
        check(waitFor(3,
                      ^BOOL {
                          return all(clients, ^BOOL(RaceClient *c) {
                              return c.phase.kind == NetPhaseKindResults && c.results.count == 4;
                          });
                      }),
              @"results after the DNF grace");
        NSArray<NetResult *> *results = g2.results;
        NSArray *expectedIDs = @[ host.myCarIDs[0], g2.myCarIDs[0], g1Car, botID ];
        NSArray *expectedTimes = @[ @60.5, @61, @62, [NSNull null] ];
        BOOL ordered = results.count == expectedIDs.count;
        if (ordered) {
            for (NSUInteger i = 0; i < results.count; i++) {
                id time = results[i].time ?: [NSNull null];
                if (results[i].carID != [expectedIDs[i] unsignedCharValue] ||
                    ![time isEqual:expectedTimes[i]])
                    ordered = NO;
            }
        }
        check(ordered, @"ordered by measured time, bot DNF");
        check(all(clients, ^BOOL(RaceClient *c) { return resultsEqual(c.results, results); }),
              @"everyone has the same results");
        [host returnToLobby];
        check(waitFor(2,
                      ^BOOL {
                          if (!phases(clients, NetPhaseKindLobby, NO)) return NO;
                          for (NetCar *car in host.cars)
                              if (!car.isBot && car.ready) return NO;
                          return YES;
                      }),
              @"back to lobby, ready flags reset");
        check(hasNoPoses(clients), @"returning to lobby drops the previous grid's poses");
        [g1 sendStates:@{g1Car : NetCarStateBox(truth(g1Car.unsignedCharValue, g1.serverTime))}];
        pauseFor(0.2);
        check(hasNoPoses(clients), @"late state sends cannot restore poses in the lobby");
        [g2 setReady:YES];
        [g1 setReady:YES];
        waitFor(2, ^BOOL { return host.canStart; });
        [host startRace];
        check(waitFor(2, ^BOOL { return phases(clients, NetPhaseKindLoading, NO); }),
              @"second race is loading on every client");
        check(host.raceSeed != firstGrid && g1.raceSeed == host.raceSeed && g2.raceSeed == host.raceSeed,
              @"new race has a fresh shared seed");
        check(hasNoPoses(clients), @"new grids have no remote poses before the first send");
        NetCarState gridPose = truth(g1Car.unsignedCharValue, g1.serverTime);
        [g1 sendStates:@{g1Car : NetCarStateBox(gridPose)}];
        check(waitFor(2, ^BOOL { return host.remoteStates[g1Car] != nil; }),
              @"first pose arrives while the second grid is loading");
        for (RaceClient *c in clients) [c reportLoaded];
        check(waitFor(2, ^BOOL { return phases(clients, NetPhaseKindCountdown, NO); }),
              @"second countdown reached");
        check(host.remoteStates[g1Car] != nil,
              @"valid grid pose survives the loading-to-countdown transition");
        RaceClient *late = [RaceClient joinHost:@"127.0.0.1"
                                           port:server.port
                                           name:@"Late"
                                        loadout:[NSData data]];
        check(waitFor(2, ^BOOL { return late.cars.count == 5; }), @"late joiner gets the roster");
        NetCar *lateCar = nil;
        NSUInteger racers = 0;
        for (NetCar *car in late.cars) {
            if (car.id == late.myCarIDs.firstObject.unsignedCharValue) lateCar = car;
            if (car.inRace) racers++;
        }
        check(lateCar && !lateCar.inRace && racers == 4, @"late joiner is held out of the running race");
        if (late.phase.kind != NetPhaseKindCountdown && late.phase.kind != NetPhaseKindRacing)
            check(NO, @"late joiner sees the race phase");
        [late leave];
        check(waitFor(2, ^BOOL { return host.cars.count == 4; }), @"late joiner left");
        [g1 leave];
        check(waitFor(2, ^BOOL { return host.cars.count == 3 && g2.cars.count == 3; }),
              @"guest leaving drops its car from every roster");
        check(host.remoteStates[g1Car] == nil && g2.remoteStates[g1Car] == nil,
              @"departed guest no longer has a sampled pose");
        RaceLANBrowser *browser = [RaceLANBrowser new];
        [browser start];
        [browser queryHost:@"127.0.0.1" port:server.port];
        check(waitFor(3,
                      ^BOOL {
                          for (LANServerInfo *info in browser.servers)
                              if ([info.name isEqualToString:@"Host"] && info.players == 3 &&
                                  info.trackIndex == 2 && [info.phase isEqualToString:@"Racing"])
                                  return YES;
                          return NO;
                      }),
              @"server info query answered");
        BOOL bonjour = waitFor(3, ^BOOL {
            for (LANServerInfo *info in browser.servers)
                if (nw_endpoint_get_type(info.endpoint) == nw_endpoint_type_bonjour_service) return YES;
            return NO;
        });
        printf("     Bonjour advertised: %s, browsed: %s (not asserted)\n",
               server.isAdvertised ? "true" : "false", bonjour ? "true" : "false");
        [browser stop];
        RaceClient *rejoined = [RaceClient joinHost:@"127.0.0.1"
                                               port:server.port
                                               name:@"Guest One"
                                            loadout:bigLoadout];
        check(waitFor(2, ^BOOL {
            return rejoined.localID && host.cars.count == 4 && g2.cars.count == 4 && rejoined.cars.count == 4;
        }), @"returning guest reconnects and sees the synchronized roster");
        [rejoined leave];
        [host leave];
        BOOL disconnected = waitFor(3, ^BOOL { return g2Reason != nil; });
        check(disconnected,
              [NSString stringWithFormat:@"guest disconnected when the host leaves: %@", g2Reason ?: @"nil"]);
        BOOL timedOut = waitFor(MAX(0, 9.5 + t0.timeIntervalSinceNow), ^BOOL { return deadReason != nil; });
        check(timedOut, [NSString stringWithFormat:@"unreachable host times out: %@", deadReason ?: @"nil"]);
        if (failures == 0)
            printf("ALL PASSED (%.1f s)\n", -t0.timeIntervalSinceNow);
        else
            printf("%d FAILED\n", failures);
        return failures == 0 ? 0 : 1;
    }
}
