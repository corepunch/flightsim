#import "../Racing.h"

static float Steering(GCExtendedGamepad *pad) {
    float axis = pad.leftThumbstick.xAxis.value;
    float magnitude = fminf(1, fmaxf(0, (fabsf(axis) - 0.08f) / 0.92f));
    return (axis < 0 ? -1 : 1) * powf(magnitude, 1.75f);
}

typedef NS_ENUM(NSInteger, TouchState) { TouchOff, TouchConnecting, TouchConnected, TouchWaitingToRetry };

@implementation RaceControls {
    GCVirtualController *_touchController;
    NSArray *_observers;
    GCExtendedGamepad *_hardware;
    TouchState _touchState;
    NSTimer *_retryTimer;
    NSTimeInterval _retryDelay;
    BOOL _active;
}
- (instancetype)init {
    if ((self = [super init])) {
        GCVirtualControllerConfiguration *config = [GCVirtualControllerConfiguration new];
        config.elements =
            [NSSet setWithArray:@[ GCInputLeftThumbstick, GCInputButtonA, GCInputButtonB, GCInputButtonX ]];
        _touchController = [[GCVirtualController alloc] initWithConfiguration:config];
        _retryDelay = 1;
        __weak typeof(self) weakSelf = self;
        NSMutableArray *observers = [NSMutableArray array];
        for (NSNotificationName name in
             @[ GCControllerDidConnectNotification, GCControllerDidDisconnectNotification ]) {
            [observers
                addObject:[NSNotificationCenter.defaultCenter
                              addObserverForName:name
                                          object:nil
                                           queue:NSOperationQueue.mainQueue
                                      usingBlock:^(NSNotification *note) {
                                          GCController *disconnected =
                                              [note.name
                                                  isEqualToString:GCControllerDidDisconnectNotification] &&
                                                      [note.object isKindOfClass:GCController.class]
                                                  ? note.object
                                                  : nil;
                                          [weakSelf updateControllers:disconnected];
                                      }]];
        }
        _observers = observers;
        [self updateControllers:nil];
    }
    return self;
}
- (void)dealloc {
    [_retryTimer invalidate];
    for (id observer in _observers) [NSNotificationCenter.defaultCenter removeObserver:observer];
    if (_touchState == TouchConnected) [_touchController disconnect];
}
- (void)setActive:(BOOL)active {
    if (active == _active) return;
    _active = active;
    [self updateControllers:nil];
}
- (void)updateControllers:(GCController *)disconnected {
    if (_touchState == TouchConnecting) return;
    GCController *virtual = _touchController.controller;
    _hardware = nil;
    for (GCController *controller in GCController.controllers) {
        if (controller != virtual && controller != disconnected && controller.extendedGamepad) {
            _hardware = controller.extendedGamepad;
            break;
        }
    }
    if (!_active) {
        [_retryTimer invalidate];
        _retryTimer = nil;
        _retryDelay = 1;
        BOOL wasConnected = _touchState == TouchConnected;
        _touchState = TouchOff;
        if (wasConnected) [_touchController disconnect];
        return;
    }
    if (_touchState == TouchConnected && disconnected && (!virtual || virtual == disconnected))
        _touchState = TouchOff;
    if (_touchState != TouchOff) return;
    _touchState = TouchConnecting;
    __weak typeof(self) weakSelf = self;
    GCVirtualController *touchController = _touchController;
    [_touchController connectWithReplyHandler:^(NSError *error) {
        dispatch_async(dispatch_get_main_queue(), ^{
            typeof(self) self = weakSelf;
            if (!self) {
                if (!error) [touchController disconnect];
                return;
            }
            if (error) {
                NSLog(@"Racing: virtual controller failed to connect: %@", error);
                self->_touchState = TouchWaitingToRetry;
                self->_retryTimer = [NSTimer scheduledTimerWithTimeInterval:self->_retryDelay
                                                                    repeats:NO
                                                                      block:^(NSTimer *timer) {
                                                                          typeof(self) self = weakSelf;
                                                                          if (!self) return;
                                                                          self->_retryTimer = nil;
                                                                          self->_touchState = TouchOff;
                                                                          [self updateControllers:nil];
                                                                      }];
                self->_retryDelay = fmin(8, self->_retryDelay * 2);
            } else {
                self->_touchState = TouchConnected;
                self->_retryDelay = 1;
            }
            [self updateControllers:nil];
        });
    }];
}
- (NSString *)instruction {
    if (_hardware) return @"LEFT STICK STEER   ·   RT GAS   ·   LT BRAKE / REVERSE   ·   A HANDBRAKE";
    if (_touchState == TouchWaitingToRetry) return @"RECONNECTING TOUCH CONTROLS…";
    return @"LEFT STICK STEER   ·   A GAS   ·   B BRAKE / REVERSE   ·   X HANDBRAKE";
}
- (BOOL)menuPressed {
    return _hardware.buttonMenu.isPressed;
}
- (CarInput)input {
    GCKeyboardInput *keyboard = GCKeyboard.coalescedKeyboard.keyboardInput;
    float left = [keyboard buttonForKeyCode:GCKeyCodeLeftArrow].value;
    float right = [keyboard buttonForKeyCode:GCKeyCodeRightArrow].value;
    float brake = [keyboard buttonForKeyCode:GCKeyCodeDownArrow].value;
    float throttle = [keyboard buttonForKeyCode:GCKeyCodeUpArrow].value;
    BOOL handbrake = [keyboard buttonForKeyCode:GCKeyCodeSpacebar].isPressed;
    if (left > 0 || right > 0 || brake > 0 || throttle > 0 || handbrake)
        return CarInputMake(right - left, brake, throttle, handbrake);
    GCExtendedGamepad *pad = _touchController.controller.extendedGamepad;
    if (pad) {
        float steer = Steering(pad);
        if (steer != 0 || pad.buttonA.isPressed || pad.buttonB.isPressed || pad.buttonX.isPressed)
            return CarInputMake(steer, pad.buttonB.value, pad.buttonA.value, pad.buttonX.isPressed);
    }
    if (_hardware)
        return CarInputMake(Steering(_hardware), _hardware.leftTrigger.value, _hardware.rightTrigger.value,
                            _hardware.buttonA.isPressed);
    return CarInputMake(0, 0, 0, NO);
}
@end
