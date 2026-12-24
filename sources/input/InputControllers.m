#import "Input.h"

#if TARGET_OS_IOS || TARGET_OS_TV
#import <GameController/GameController.h>

NSArray *InputObserveControllers(NSOperationQueue *queue, void (^changed)(GCController *disconnected)) {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    id connect = [center addObserverForName:GCControllerDidConnectNotification object:nil queue:queue
                                usingBlock:^(NSNotification *note) {
        changed(nil);
    }];
    id disconnect = [center addObserverForName:GCControllerDidDisconnectNotification object:nil queue:queue
                                   usingBlock:^(NSNotification *note) {
        changed([note.object isKindOfClass:GCController.class] ? note.object : nil);
    }];
    return @[connect, disconnect];
}

GCController *InputFindController(GCController *disconnected, GCController *virtualController,
                                  GCController *preferred, BOOL (^supports)(GCController *)) {
    GCController *first = nil;
    for (GCController *controller in GCController.controllers) {
        if (controller == disconnected || controller == virtualController || !supports(controller)) continue;
        if (controller == preferred) return controller;
        if (!preferred) return controller;
        if (!first) first = controller;
    }
    return first;
}
#endif

#if TARGET_OS_IOS
typedef NS_ENUM(NSInteger, InputVirtualState) {
    InputVirtualOff, InputVirtualConnecting, InputVirtualConnected, InputVirtualWaitingToRetry,
};

@implementation InputVirtualController {
    NSArray<NSString *> *_elements;
    NSString *_logLabel;
    void (^_changed)(void);
    GCVirtualController *_virtual;
    InputVirtualState _state;
    NSTimer *_retryTimer;
    NSTimeInterval _retryDelay, _retryDelayLimit;
}

- (instancetype)initWithElements:(NSArray<NSString *> *)elements retryDelayLimit:(NSTimeInterval)retryDelayLimit
                        logLabel:(NSString *)logLabel changed:(void (^)(void))changed {
    if ((self = [super init])) {
        _elements = [elements copy];
        _retryDelay = 1;
        _retryDelayLimit = retryDelayLimit;
        _logLabel = [logLabel copy];
        _changed = [changed copy];
    }
    return self;
}

- (void)dealloc {
    [_retryTimer invalidate];
    if (self.connected) [_virtual disconnect];
}

- (GCController *)controller { return _virtual.controller; }
- (BOOL)isConnecting { return _state == InputVirtualConnecting; }
- (BOOL)isConnected { return _state == InputVirtualConnected; }
- (BOOL)isWaitingToRetry { return _state == InputVirtualWaitingToRetry; }

- (void)controllerDisconnected:(GCController *)disconnected {
    GCController *controller = self.controller;
    if (self.connected && disconnected && (!controller || controller == disconnected))
        _state = InputVirtualOff;
}

- (void)updateWanted:(BOOL)wanted {
    // The connection reply identifies the pad. Finish the request before
    // disconnecting it or starting another one.
    if (self.connecting) return;
    if (!wanted) {
        [_retryTimer invalidate];
        _retryTimer = nil;
        _retryDelay = 1;
        BOOL wasConnected = self.connected;
        _state = InputVirtualOff;
        if (wasConnected) [_virtual disconnect];
        return;
    }
    if (_state != InputVirtualOff) return;
    if (!_virtual) {
        GCVirtualControllerConfiguration *config = [GCVirtualControllerConfiguration new];
        config.elements = [NSSet setWithArray:_elements];
        _virtual = [GCVirtualController virtualControllerWithConfiguration:config];
    }
    _state = InputVirtualConnecting;
    __weak typeof(self) weakSelf = self;
    GCVirtualController *controller = _virtual;
    [controller connectWithReplyHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (self) [self connectionFinished:error];
            else if (!error) [controller disconnect];
        });
    }];
}

- (void)connectionFinished:(NSError *)error {
    _state = error ? InputVirtualOff : InputVirtualConnected;
    if (error) {
        NSLog(@"%@: virtual controller failed to connect: %@", _logLabel, error);
        if (_retryDelayLimit > 0) {
            _state = InputVirtualWaitingToRetry;
            __weak typeof(self) weakSelf = self;
            _retryTimer = [NSTimer scheduledTimerWithTimeInterval:_retryDelay repeats:NO block:^(NSTimer *timer) {
                typeof(self) self = weakSelf;
                if (!self) return;
                self->_retryTimer = nil;
                self->_state = InputVirtualOff;
                self->_changed();
            }];
            _retryDelay = MIN(_retryDelayLimit, _retryDelay * 2);
        }
    } else {
        _retryDelay = 1;
    }
    _changed();
}
@end
#endif
