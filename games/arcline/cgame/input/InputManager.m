#import "../Racing.h"
#import "../../../../sources/input/Input.h"

#include "GamepadSteering.h"

@implementation RaceControls {
    NSArray *_observers;
    GCExtendedGamepad *_hardware;
    BOOL _active;
#if !TARGET_OS_TV
    InputVirtualController *_touchController;
#endif
}
- (instancetype)init {
    if ((self = [super init])) {
        __weak typeof(self) weakSelf = self;
#if !TARGET_OS_TV
        _touchController = [[InputVirtualController alloc] initWithElements:@[
            GCInputLeftThumbstick, GCInputButtonA, GCInputButtonB, GCInputButtonX,
        ] retryDelayLimit:8 logLabel:@"Racing" changed:^{
            [weakSelf updateControllers:nil];
        }];
#endif
        _observers = InputObserveControllers(NSOperationQueue.mainQueue, ^(GCController *disconnected) {
            [weakSelf updateControllers:disconnected];
        });
        [self updateControllers:nil];
    }
    return self;
}
- (void)dealloc {
    for (id observer in _observers) [NSNotificationCenter.defaultCenter removeObserver:observer];
}
- (void)setActive:(BOOL)active {
    if (active == _active) return;
    _active = active;
    [self updateControllers:nil];
}
- (void)updateControllers:(GCController *)disconnected {
    GCController *touch = nil;
#if !TARGET_OS_TV
    if (_touchController.connecting) return;
    touch = _touchController.controller;
#endif
    GCController *hardware = InputFindController(disconnected, touch, nil, ^BOOL(GCController *controller) {
        return controller.extendedGamepad != nil;
    });
    _hardware = hardware.extendedGamepad;
#if !TARGET_OS_TV
    if (_active) [_touchController controllerDisconnected:disconnected];
    [_touchController updateWanted:_active];
#endif
}
- (BOOL)hasGamepad {
    return _hardware != nil;
}
- (NSString *)instruction {
    if (_hardware) return @"LEFT STICK STEER   ·   RT GAS   ·   LT BRAKE / REVERSE   ·   A HANDBRAKE";
#if TARGET_OS_TV
    return @"CONNECT A GAME CONTROLLER TO RACE";
#else
    if (_touchController.waitingToRetry) return @"RECONNECTING TOUCH CONTROLS…";
    return @"LEFT STICK STEER   ·   A GAS   ·   B BRAKE / REVERSE   ·   X HANDBRAKE";
#endif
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
#if !TARGET_OS_TV
    GCExtendedGamepad *pad = _touchController.controller.extendedGamepad;
    if (pad) {
        float steer = RaceSteeringAxis(pad.leftThumbstick.xAxis.value, 1.75f);
        if (steer != 0 || pad.buttonA.isPressed || pad.buttonB.isPressed || pad.buttonX.isPressed)
            return CarInputMake(steer, pad.buttonB.value, pad.buttonA.value, pad.buttonX.isPressed);
    }
#endif
    if (_hardware)
        return CarInputMake(RaceGamepadSteering(_hardware.leftThumbstick.xAxis.value),
                            _hardware.leftTrigger.value, _hardware.rightTrigger.value,
                            _hardware.buttonA.isPressed);
    return CarInputMake(0, 0, 0, NO);
}
@end
