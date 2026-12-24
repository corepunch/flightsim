#import "Net.h"
#import <QuartzCore/QuartzCore.h>

@interface UDPLink (BrowserRetry)
- (void)startQueue:(dispatch_queue_t)queue
        retryDelay:(double)retryDelay
           receive:(void (^)(NSData *))receive
            failed:(void (^)(NSString *))failed;
@end

@implementation LANServerInfo
- (instancetype)initWithName:(NSString *)name
                    endpoint:(nw_endpoint_t)endpoint
                     players:(NSInteger)players
                  maxPlayers:(NSInteger)maxPlayers
                       phase:(NSString *)phase
                  trackIndex:(NSInteger)trackIndex
                    settings:(MatchSettings)settings
             protocolVersion:(uint16_t)protocolVersion {
    if ((self = [super init])) {
        _name = [name copy];
        _endpoint = endpoint;
        _players = players;
        _maxPlayers = maxPlayers;
        _phase = [phase copy];
        _trackIndex = trackIndex;
        _settings = settings;
        _protocolVersion = protocolVersion;
    }
    return self;
}
- (BOOL)isCompatible {
    return _protocolVersion == NetProtocolVersion;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[LANServerInfo allocWithZone:zone] initWithName:_name
                                                   endpoint:_endpoint
                                                    players:_players
                                                 maxPlayers:_maxPlayers
                                                      phase:_phase
                                                 trackIndex:_trackIndex
                                                   settings:_settings
                                            protocolVersion:_protocolVersion];
}
@end

static NSString *EndpointKey(nw_endpoint_t endpoint) {
    if (nw_endpoint_get_type(endpoint) == nw_endpoint_type_bonjour_service)
        return [NSString stringWithFormat:@"s:%s:%s:%s", nw_endpoint_get_bonjour_service_name(endpoint),
                                          nw_endpoint_get_bonjour_service_type(endpoint),
                                          nw_endpoint_get_bonjour_service_domain(endpoint)];
    const char *host = nw_endpoint_get_hostname(endpoint);
    return [NSString stringWithFormat:@"h:%s:%u", host ?: "", nw_endpoint_get_port(endpoint)];
}
@interface BrowserProbe : NSObject
@property(nonatomic, strong) nw_endpoint_t endpoint;
@property(nonatomic, strong) UDPLink *link;
@property(nonatomic, strong) LANServerInfo *info;
@property(nonatomic) double seen;
@end
@implementation BrowserProbe
@end

@implementation RaceLANBrowser {
    dispatch_queue_t _queue;
    NSLock *_lock;
    NSArray<LANServerInfo *> *_published;
    NSString *_lastError;
    nw_browser_t _browser;
    dispatch_source_t _timer;
    NSMutableDictionary<NSString *, BrowserProbe *> *_probes;
}
- (instancetype)init {
    if ((self = [super init])) {
        _queue = dispatch_queue_create("arcline.browser", DISPATCH_QUEUE_SERIAL);
        _lock = [NSLock new];
        _published = @[];
        _probes = [NSMutableDictionary dictionary];
    }
    return self;
}
- (void)dealloc {
    if (_timer) dispatch_source_cancel(_timer);
    if (_browser) nw_browser_cancel(_browser);
}
- (NSArray<LANServerInfo *> *)servers {
    [_lock lock];
    NSArray *s = [[NSArray alloc] initWithArray:_published copyItems:YES];
    [_lock unlock];
    return s;
}
- (NSString *)error {
    [_lock lock];
    NSString *s = _lastError;
    [_lock unlock];
    return s;
}
- (void)start {
    dispatch_async(_queue, ^{ [self beginBrowsing]; });
}
- (void)stop {
    dispatch_async(_queue, ^{
        if (self->_browser) nw_browser_cancel(self->_browser);
        self->_browser = nil;
        if (self->_timer) dispatch_source_cancel(self->_timer);
        self->_timer = nil;
        for (BrowserProbe *p in self->_probes.allValues) nw_connection_cancel(p.link.connection);
        [self->_probes removeAllObjects];
        [self publish];
    });
}
- (void)queryHost:(NSString *)host port:(uint16_t)port {
    nw_endpoint_t endpoint =
        nw_endpoint_create_host(host.UTF8String, [[NSString stringWithFormat:@"%u", port] UTF8String]);
    dispatch_async(_queue, ^{
        [self probe:endpoint];
        [self startPolling];
    });
}
- (void)beginBrowsing {
    if (_browser) return;
    nw_browse_descriptor_t descriptor =
        nw_browse_descriptor_create_bonjour_service(NetProtocolServiceType.UTF8String, NULL);
    nw_parameters_t params =
        nw_parameters_create_secure_udp(NW_PARAMETERS_DISABLE_PROTOCOL, NW_PARAMETERS_DEFAULT_CONFIGURATION);
    _browser = nw_browser_create(descriptor, params);
    nw_browser_set_queue(_browser, _queue);
    __weak RaceLANBrowser *weak = self;
    nw_browser_set_state_changed_handler(_browser, ^(nw_browser_state_t state, nw_error_t error) {
        RaceLANBrowser *strong = weak;
        if (!strong) return;
        if (state == nw_browser_state_failed || state == nw_browser_state_waiting) {
            NSError *e = CFBridgingRelease(nw_error_copy_cf_error(error));
            [strong setError:e.description];
        } else if (state == nw_browser_state_ready)
            [strong setError:nil];
    });
    nw_browser_set_browse_results_changed_handler(
        _browser, ^(nw_browse_result_t oldResult, nw_browse_result_t newResult, bool complete) {
            RaceLANBrowser *strong = weak;
            if (!strong) return;
            if (oldResult && !newResult) {
                nw_endpoint_t e = nw_browse_result_copy_endpoint(oldResult);
                NSString *key = EndpointKey(e);
                BrowserProbe *p = strong->_probes[key];
                nw_connection_cancel(p.link.connection);
                [strong->_probes removeObjectForKey:key];
                [strong publish];
            }
            if (newResult) [strong probe:nw_browse_result_copy_endpoint(newResult)];
        });
    nw_browser_start(_browser);
    [self startPolling];
}
- (void)startPolling {
    if (_timer) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, 1500 * NSEC_PER_MSEC),
                              1500 * NSEC_PER_MSEC, 0);
    __weak RaceLANBrowser *weak = self;
    dispatch_source_set_event_handler(_timer, ^{ [weak poll]; });
    dispatch_resume(_timer);
}
- (void)probe:(nw_endpoint_t)endpoint {
    NSString *key = EndpointKey(endpoint);
    BrowserProbe *p = _probes[key];
    if (!p) {
        p = [BrowserProbe new];
        p.endpoint = endpoint;
        nw_parameters_t params = nw_parameters_create_secure_udp(NW_PARAMETERS_DISABLE_PROTOCOL,
                                                                 NW_PARAMETERS_DEFAULT_CONFIGURATION);
        p.link = [[UDPLink alloc] initWithConnection:nw_connection_create(endpoint, params)];
        _probes[key] = p;
        __weak RaceLANBrowser *weak = self;
        [p.link startQueue:_queue
                retryDelay:0.5
                   receive:^(NSData *packet) {
                       RaceLANBrowser *strong = weak;
                       if (strong) [strong received:packet key:key];
                   }
                    failed:nil];
    }
    RaceMsgWriter *w = [RaceMsgWriter new];
    [w u8:OutOfBandMsgInfoRequest];
    [w u16:NetProtocolVersion];
    [p.link send:[RaceNetChannel outOfBand:w.data]];
}
- (void)received:(NSData *)packet key:(NSString *)key {
    BrowserProbe *p = _probes[key];
    NSData *body = [RaceNetChannel outOfBandBody:packet];
    if (!p || !body) return;
    RaceMsgReader *r = [[RaceMsgReader alloc] initWithData:body];
    if ([r u8] != OutOfBandMsgInfoResponse) return;
    uint16_t version = [r u16];
    NSString *name = [r string];
    uint8_t players = [r u8], max = [r u8], kind = [r u8];
    MatchSettings settings = MatchSettingsFromReader(r);
    if (r.overflow) return;
    NSArray *phases = @[ @"Lobby", @"Racing", @"Racing", @"Results", @"Racing" ];
    p.info = [[LANServerInfo alloc] initWithName:name
                                        endpoint:p.endpoint
                                         players:players
                                      maxPlayers:max
                                           phase:phases[MIN(kind, 4)]
                                      trackIndex:settings.trackIndex
                                        settings:settings
                                 protocolVersion:version];
    p.seen = CACurrentMediaTime();
    [self publish];
}
- (void)poll {
    double now = CACurrentMediaTime();
    BOOL changed = NO;
    for (BrowserProbe *p in _probes.allValues) {
        if (p.info && now - p.seen >= 6) {
            p.info = nil;
            changed = YES;
        }
        [self probe:p.endpoint];
    }
    if (changed) [self publish];
}
- (void)publish {
    NSMutableArray *list = [NSMutableArray array];
    for (BrowserProbe *p in _probes.allValues)
        if (p.info) [list addObject:p.info];
    [list sortUsingComparator:^NSComparisonResult(LANServerInfo *a, LANServerInfo *b) {
        return [a.name localizedCaseInsensitiveCompare:b.name];
    }];
    [_lock lock];
    BOOL changed = _published.count != list.count;
    if (!changed)
        for (NSUInteger i = 0; i < list.count; i++) {
            LANServerInfo *a = _published[i], *b = list[i];
            if (![a.name isEqual:b.name] || ![EndpointKey(a.endpoint) isEqual:EndpointKey(b.endpoint)] ||
                a.players != b.players || a.maxPlayers != b.maxPlayers || ![a.phase isEqual:b.phase] ||
                a.trackIndex != b.trackIndex || a.settings.trackIndex != b.settings.trackIndex ||
                a.settings.trackSeed != b.settings.trackSeed || a.settings.laps != b.settings.laps ||
                a.protocolVersion != b.protocolVersion) {
                changed = YES;
                break;
            }
        }
    _published = [[NSArray alloc] initWithArray:list copyItems:YES];
    [_lock unlock];
    if (changed)
        dispatch_async(dispatch_get_main_queue(), ^{
            if (self.onChange) self.onChange();
        });
}
- (void)setError:(NSString *)error {
    [_lock lock];
    _lastError = [error copy];
    [_lock unlock];
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.onChange) self.onChange();
    });
}
@end
