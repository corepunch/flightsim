#import <TargetConditionals.h>
#if TARGET_OS_IOS || TARGET_OS_TV
#import "Input.h"
#import "Common.h"
#import <GameController/GameController.h>
#import <os/lock.h>

static float Deadzone(float value) {
    return copysignf(fmaxf(fabsf(value) - 0.06f, 0) / 0.94f, value);
}

static InputButtonEdges ButtonEdge(GCControllerElement *element, GCControllerElement *a,
                                   GCControllerElement *b, GCControllerElement *x, GCControllerElement *y) {
    if (element == a) return InputButtonEdgeA;
    if (element == b) return InputButtonEdgeB;
    if (element == x) return InputButtonEdgeX;
    if (element == y) return InputButtonEdgeY;
    return 0;
}

#if TARGET_OS_TV
static BOOL ControllerSupported(GCController *controller) {
    if (controller.extendedGamepad) return YES;
    GCPhysicalInputProfile *profile = controller.physicalInputProfile;
    NSDictionary<NSString *, GCControllerButtonInput *> *buttons = profile.buttons;
    return profile.dpads[GCInputDirectionPad] && buttons[GCInputButtonA] && buttons[GCInputButtonB] &&
        buttons[GCInputButtonX] && buttons[GCInputButtonY] && buttons[GCInputLeftShoulder] && buttons[GCInputRightShoulder];
}
#endif

#if TARGET_OS_IOS
// The on-screen pad shown while flying without a physical controller. The
// left stick steers. The right stick works the throttle up and down and
// rolls left and right; held fully forward at full throttle it boosts. X
// fires the guns, A launches the secondary weapon and Y picks the next
// target. B, the corner the thumb reaches least, pauses: the system has no
// menu button, and a pause should not be hit by accident.
static GCVirtualController *MakeVirtualController(InputTouchLayout layout) {
    GCVirtualControllerConfiguration *config = [GCVirtualControllerConfiguration new];
    NSMutableSet *elements = [NSMutableSet setWithArray:@[
        GCInputLeftThumbstick, GCInputRightThumbstick,
        GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY,
    ]];
    config.elements = elements;
    return [GCVirtualController virtualControllerWithConfiguration:config];
}

// How far forward the on-screen throttle stick must be held to boost.
static const float BoostPush = 0.9f;

typedef NS_ENUM(NSInteger, VirtualPadState) { VirtualPadOff, VirtualPadConnecting, VirtualPadOn };
#endif

@interface Input ()
@property (atomic, readwrite, strong) InputGuide *controlGuide;
@end

@implementation Input {
    os_unfair_lock _lock;
    // Controller changes, callbacks and the virtual pad live on the main
    // queue. Only the sampled values and pending actions cross over to the
    // render thread.
    GCController *_controller;          // a physical controller, if one is connected
#if TARGET_OS_IOS
    GCVirtualController *_virtual;
    InputTouchLayout _touchLayout;
    VirtualPadState _virtualState;
    Cvar *_touchOnly;
#else
    InputAction _heldDirections;
    BOOL _listensToDirectional, _directionalPauseChord;
    Cvar *_directionalPreference;
#endif
    GCController *_padSource;           // whichever of the two drives _pad
    NSString *_controllerName;
    ControlState _pad;
    float _throttle, _throttleRate;
    BOOL _boostPush;                    // the on-screen throttle stick is held fully forward
    BOOL _fireTapped, _flying, _active;
    InputAction _controllerActions;
    InputButtonEdges _heldButtons;
}

- (instancetype)init {
    if ((self = [super init])) {
        _pointer = [PointerQueue new];
        [FlightControls shared];
        _lock = OS_UNFAIR_LOCK_INIT;
        _throttle = fminf(fmaxf([Cvar get:@"in_throttle" defaultValue:@"0" flags:0 help:@"Throttle at launch (0..1)"].value, 0), 1);
#if TARGET_OS_IOS
        _touchOnly = [Cvar get:@"in_touchOnly" defaultValue:@"0" flags:0 help:@"Ignore game controllers (touch layout checks)"];
#else
        _directionalPreference = [Cvar get:@"in_directionalPad" defaultValue:@"0" flags:CVAR_ARCHIVE
                                      help:@"Use D-pad flight controls on an extended Apple TV controller"];
#endif
        NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
        [nc addObserver:self selector:@selector(controllersChanged:) name:GCControllerDidConnectNotification object:nil];
        [nc addObserver:self selector:@selector(controllersChanged:) name:GCControllerDidDisconnectNotification object:nil];
        [self controllersChanged:nil];
    }
    return self;
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    _padSource.extendedGamepad.valueChangedHandler = nil;
#if TARGET_OS_IOS
    [_virtual disconnect];
#else
    [self bindTVController:_padSource directional:_listensToDirectional install:NO];
#endif
}

// MARK: - Controllers

- (void)controllersChanged:(NSNotification *)note {
#if TARGET_OS_IOS
    // The virtual pad announces itself like any controller; its connection
    // finishes by calling back here, once it can be told apart.
    if (_virtualState == VirtualPadConnecting) return;
    // Simulator may present a host controller even during a touch-only check.
    NSArray<GCController *> *controllers = _touchOnly.boolValue ? @[] : GCController.controllers;
    GCController *virtualPad = _virtual.controller;
#else
    NSArray<GCController *> *controllers = GCController.controllers;
    GCController *virtualPad = nil;
#endif
    GCController *next = nil;
    GCController *removed = [note.name isEqualToString:GCControllerDidDisconnectNotification] ? note.object : nil;
    for (GCController *controller in controllers) {
        if (controller == removed || controller == virtualPad) continue;
#if TARGET_OS_TV
        if (!ControllerSupported(controller)) continue;
#else
        if (!controller.extendedGamepad) continue;
#endif
        if (controller == _controller) { next = controller; break; }
        if (!next) next = controller;
    }
    if (_controller != next) {
        _controller = next;
        os_unfair_lock_lock(&_lock);
        _controllerName = next ? (next.vendorName ?: L10n(@"input.controller")) : nil;
        os_unfair_lock_unlock(&_lock);
    }
    [self updateController];
}

// Listens to the active controller, including the virtual pad on iOS.
- (void)updateController {
    GCExtendedGamepad *pad = _controller.extendedGamepad;
#if TARGET_OS_TV
    BOOL directional = _controller && (!pad || self.prefersDirectionalPad);
    if (directional) {
        GCPhysicalInputProfile *profile = _controller.physicalInputProfile;
        NSDictionary<NSString *, GCControllerButtonInput *> *buttons = profile.buttons;
        GCControllerButtonInput *menu = buttons[GCInputButtonMenu] ?: buttons[GCInputButtonOptions];
        self.controlGuide = InputGuideMake(InputSchemeDirectionalPad, _controller.vendorName, (InputPadSymbols){
            .a = buttons[GCInputButtonA].sfSymbolsName, .b = buttons[GCInputButtonB].sfSymbolsName,
            .x = buttons[GCInputButtonX].sfSymbolsName, .y = buttons[GCInputButtonY].sfSymbolsName,
            .leftShoulder = buttons[GCInputLeftShoulder].sfSymbolsName,
            .rightShoulder = buttons[GCInputRightShoulder].sfSymbolsName,
            .directionPad = profile.dpads[GCInputDirectionPad].sfSymbolsName,
            .menu = menu ? (menu.sfSymbolsName ?: @"line.3.horizontal.circle") : nil,
        });
        [self listenTo:_controller directional:YES];
        return;
    }
#endif
    InputScheme scheme = TARGET_OS_TV || pad ? InputSchemeGamepad : InputSchemeTouch;
    self.controlGuide = InputGuideMake(scheme, _controller.vendorName, (InputPadSymbols){
        .leftStick = pad.leftThumbstick.sfSymbolsName, .rightStick = pad.rightThumbstick.sfSymbolsName,
        .a = pad.buttonA.sfSymbolsName, .b = pad.buttonB.sfSymbolsName, .y = pad.buttonY.sfSymbolsName,
        .leftTrigger = pad.leftTrigger.sfSymbolsName, .rightTrigger = pad.rightTrigger.sfSymbolsName,
        .leftShoulder = pad.leftShoulder.sfSymbolsName, .rightShoulder = pad.rightShoulder.sfSymbolsName,
        .menu = pad.buttonMenu.sfSymbolsName,
    });
#if TARGET_OS_IOS
    os_unfair_lock_lock(&_lock);
    BOOL wanted = _active && _flying && !_controller;
    os_unfair_lock_unlock(&_lock);

    if (wanted && _virtualState == VirtualPadOff) {
        if (!_virtual) _virtual = MakeVirtualController(_touchLayout);
        _virtualState = VirtualPadConnecting;
        __weak Input *weak = self;
        [_virtual connectWithReplyHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{ [weak virtualControllerConnected:error]; });
        }];
    } else if (!wanted && _virtualState == VirtualPadOn) {
        _virtualState = VirtualPadOff;
        [_virtual disconnect];
    }
    [self listenTo:_controller ?: (_virtualState == VirtualPadOn ? _virtual.controller : nil) directional:NO];
#else
    [self listenTo:_controller directional:NO];
#endif
}

#if TARGET_OS_IOS
- (void)virtualControllerConnected:(NSError *)error {
    if (_virtualState != VirtualPadConnecting) return;
    if (error) NSLog(@"Input: virtual controller failed to connect: %@", error);
    _virtualState = error ? VirtualPadOff : VirtualPadOn;
    // Pick up a physical controller that arrived meanwhile, or let go of the
    // pad if flight ended while it was connecting.
    [self controllersChanged:nil];
}
#endif

- (void)listenTo:(GCController *)source directional:(BOOL)directional {
#if TARGET_OS_TV
    if (_padSource == source && _listensToDirectional == directional) return;
    [self bindTVController:_padSource directional:_listensToDirectional install:NO];
    _listensToDirectional = directional;
#else
    if (_padSource == source) return;
#endif
    _padSource.extendedGamepad.valueChangedHandler = nil;
    _padSource = source;
    os_unfair_lock_lock(&_lock);
    _pad = (ControlState){ .hat = -1 };
    _heldButtons = 0;
    _throttleRate = 0;
    _boostPush = _fireTapped = NO;
    _controllerActions = 0;
#if TARGET_OS_TV
    _heldDirections = 0;
    _directionalPauseChord = NO;
#endif
    os_unfair_lock_unlock(&_lock);

    source.handlerQueue = dispatch_get_main_queue();
#if TARGET_OS_TV
    [self bindTVController:source directional:directional install:YES];
    if (directional) [self updateDirectionalPad:source.physicalInputProfile changed:nil];
    else [self updatePad:source.extendedGamepad changed:nil];
#else
    __weak Input *weak = self;
    source.extendedGamepad.valueChangedHandler = ^(GCExtendedGamepad *pad, GCControllerElement *element) {
        [weak updatePad:pad changed:element];
    };
    [self updatePad:source.extendedGamepad changed:nil];
#endif
}

#if TARGET_OS_TV
- (void)bindTVController:(GCController *)controller directional:(BOOL)directional install:(BOOL)install {
    GCPhysicalInputProfile *profile = directional ? controller.physicalInputProfile : controller.extendedGamepad;
    __weak Input *weakSelf = self;
    __weak GCPhysicalInputProfile *weakProfile = profile;
    void (^changed)(GCControllerElement *) = ^(GCControllerElement *element) {
        GCPhysicalInputProfile *liveProfile = weakProfile;
        if (directional) [weakSelf updateDirectionalPad:liveProfile changed:element];
        else [weakSelf updatePad:(GCExtendedGamepad *)liveProfile changed:element];
    };
    GCControllerDirectionPadValueChangedHandler moved = ^(GCControllerDirectionPad *pad, float x, float y) {
        changed(pad);
    };
    profile.dpads[GCInputDirectionPad].valueChangedHandler = install ? moved : nil;
    if (!directional) {
        controller.extendedGamepad.leftThumbstick.valueChangedHandler = install ? moved : nil;
        controller.extendedGamepad.rightThumbstick.valueChangedHandler = install ? moved : nil;
    }
    GCControllerButtonValueChangedHandler pressed = ^(GCControllerButtonInput *button, float value, BOOL down) {
        changed(button);
    };
    for (NSString *name in @[GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY, GCInputButtonMenu,
                            GCInputButtonOptions, GCInputLeftShoulder, GCInputRightShoulder, GCInputLeftTrigger, GCInputRightTrigger]) {
        profile.buttons[name].pressedChangedHandler = install ? pressed : nil;
    }
}

- (void)queueMenuDirections:(GCControllerDirectionPad *)dpad stickX:(float)x stickY:(float)y {
    InputAction directions = 0;
    float padX = dpad.xAxis.value, padY = dpad.yAxis.value;
    if (padY > 0.55f || y > 0.55f) directions |= InputActionUp;
    if (padY < -0.55f || y < -0.55f) directions |= InputActionDown;
    if (padX < -0.55f || x < -0.55f) directions |= InputActionLeft;
    if (padX > 0.55f || x > 0.55f) directions |= InputActionRight;
    if (_active && !_flying) _controllerActions |= directions & ~_heldDirections;
    _heldDirections = directions;
}

- (void)updateDirectionalPad:(GCPhysicalInputProfile *)profile changed:(GCControllerElement *)element {
    if (!_listensToDirectional || profile != _padSource.physicalInputProfile) return;
    NSDictionary<NSString *, GCControllerButtonInput *> *buttons = profile.buttons;
    GCControllerDirectionPad *dpad = profile.dpads[GCInputDirectionPad];
    GCControllerButtonInput *a = buttons[GCInputButtonA], *b = buttons[GCInputButtonB];
    GCControllerButtonInput *x = buttons[GCInputButtonX], *y = buttons[GCInputButtonY];
    GCControllerButtonInput *l = buttons[GCInputLeftShoulder], *r = buttons[GCInputRightShoulder];
    GCControllerButtonInput *menu = buttons[GCInputButtonMenu], *options = buttons[GCInputButtonOptions];
    BOOL roll = l.isPressed && r.isPressed;
    os_unfair_lock_lock(&_lock);
    if ([element isKindOfClass:GCControllerButtonInput.class]) {
        InputRecordButton(ButtonEdge(element, a, b, x, y), ((GCControllerButtonInput *)element).isPressed,
                         _active, &_heldButtons, &_pad.buttonEdges);
    }
    _pad.controllerAvailable = YES;
    _pad.leftX = Deadzone(dpad.xAxis.value);
    _pad.leftY = Deadzone(dpad.yAxis.value);
    _pad.yaw = roll ? 0 : _pad.leftX;
    _pad.pitch = -_pad.leftY;
    _pad.roll = roll ? _pad.leftX : 0;
    _throttleRate = (float)r.isPressed - (float)l.isPressed;
    if (x.isPressed && !_pad.fire && _active && _flying) _fireTapped = YES;
    _pad.fire = x.isPressed;
    if (element == b) {
        _directionalPauseChord = b.isPressed && roll && !menu && !options && _active && _flying;
        if (_directionalPauseChord) _controllerActions |= InputActionBack;
    }
    _pad.boost = b.isPressed && !_directionalPauseChord;
    if (_active && [element isKindOfClass:GCControllerButtonInput.class] &&
        ((GCControllerButtonInput *)element).isPressed) {
        if (element == menu || element == options) _controllerActions |= InputActionBack;
        else if (element == a) _controllerActions |= _flying ? InputActionSecondary : InputActionConfirm;
        else if (element == y && _flying) _controllerActions |= InputActionTarget;
        else if (!_flying && element == b) _controllerActions |= InputActionBack;
        else if (!_flying && element == x) _controllerActions |= InputActionToggleHelp;
        else if (!_flying && element == l) _controllerActions |= InputActionPreviousControl;
        else if (!_flying && element == r) _controllerActions |= InputActionNextControl;
    }
    [self queueMenuDirections:dpad stickX:0 stickY:0];
    os_unfair_lock_unlock(&_lock);
}

- (BOOL)prefersDirectionalPad { return _directionalPreference.boolValue; }

- (void)setPrefersDirectionalPad:(BOOL)directional {
    if (self.prefersDirectionalPad == directional) return;
    [_directionalPreference setInteger:directional];
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateController]; });
}
#endif

- (void)updatePad:(GCExtendedGamepad *)pad changed:(GCControllerElement *)element {
    if (!pad || pad != _padSource.extendedGamepad) return;
#if TARGET_OS_TV
    if (_listensToDirectional) return;
#endif
    // A physical stick pushed forward dives; the on-screen stick follows the
    // finger, so dragging up climbs.
    BOOL onScreen = _padSource != _controller;
    float pitchSign = onScreen ? 1 : -1;
    os_unfair_lock_lock(&_lock);
    if ([element isKindOfClass:GCControllerButtonInput.class]) {
        InputRecordButton(ButtonEdge(element, pad.buttonA, pad.buttonB, pad.buttonX, pad.buttonY),
                         ((GCControllerButtonInput *)element).isPressed, _active,
                         &_heldButtons, &_pad.buttonEdges);
    }
    _pad.leftX = Deadzone(pad.leftThumbstick.xAxis.value);
    _pad.leftY = Deadzone(pad.leftThumbstick.yAxis.value);
    _pad.rightX = Deadzone(pad.rightThumbstick.xAxis.value);
    _pad.rightY = Deadzone(pad.rightThumbstick.yAxis.value);
    _pad.controllerAvailable = YES;
    _pad.triggersAvailable = !onScreen;
    _pad.leftTrigger = pad.leftTrigger.value;
    _pad.rightTrigger = pad.rightTrigger.value;
    _pad.yaw = _pad.leftX;
    _pad.pitch = Deadzone(pitchSign * pad.leftThumbstick.yAxis.value);
    _pad.roll = Deadzone(pad.rightThumbstick.xAxis.value);
    BOOL fire = pad.rightTrigger.isPressed;
#if TARGET_OS_IOS
    if (onScreen) fire = _touchLayout == InputTouchLayoutFlight && pad.buttonX.isPressed;
#endif
    // A tap shorter than a frame still fires once.
    if (fire && !_pad.fire) _fireTapped = YES;
    _pad.fire = fire;
#if TARGET_OS_IOS
    if (onScreen) {
        float push = pad.rightThumbstick.yAxis.value;
        _throttleRate = Deadzone(push);
        _boostPush = push >= BoostPush;
        _pad.boost = NO;
    } else
#endif
    {
        _throttleRate = (float)pad.rightShoulder.isPressed - (float)pad.leftShoulder.isPressed;
        _boostPush = NO;
        _pad.boost = pad.leftTrigger.isPressed;
    }
    if (onScreen && _active && _flying && [element isKindOfClass:GCControllerButtonInput.class] &&
        ((GCControllerButtonInput *)element).isPressed) {
        if (element == pad.buttonA) _controllerActions |= InputActionSecondary;
        else if (element == pad.buttonY) _controllerActions |= InputActionTarget;
        else if (element == pad.buttonB) _controllerActions |= InputActionBack;
    } else if (!onScreen && _active && [element isKindOfClass:GCControllerButtonInput.class] &&
               ((GCControllerButtonInput *)element).isPressed) {
        if (element == pad.buttonA) _controllerActions |= InputActionConfirm;
        else if (element == pad.buttonB) _controllerActions |= _flying ? InputActionSecondary : InputActionBack;
        else if (element == pad.buttonY && _flying) _controllerActions |= InputActionTarget;
        else if (element == pad.buttonX) _controllerActions |= InputActionToggleHelp;
        else if (!_flying && element == pad.leftShoulder) _controllerActions |= InputActionPreviousControl;
        else if (!_flying && element == pad.rightShoulder) _controllerActions |= InputActionNextControl;
        // Menu (Start) and Options (Select, View, Share) both pause, as each is
        // the pause button on some pad.
        else if (element == pad.buttonMenu || element == pad.buttonOptions) _controllerActions |= InputActionBack;
    }
#if TARGET_OS_TV
    if (element == pad.dpad || element == pad.leftThumbstick || !element)
        [self queueMenuDirections:pad.dpad stickX:_pad.leftX stickY:_pad.leftY];
#else
    if (_active && !_flying && element == pad.dpad) {
        if (pad.dpad.up.isPressed) _controllerActions |= InputActionUp;
        if (pad.dpad.down.isPressed) _controllerActions |= InputActionDown;
        if (pad.dpad.left.isPressed) _controllerActions |= InputActionLeft;
        if (pad.dpad.right.isPressed) _controllerActions |= InputActionRight;
    }
#endif
    os_unfair_lock_unlock(&_lock);
}

- (NSString *)joystickName {
    os_unfair_lock_lock(&_lock);
    NSString *name = _controllerName;
    os_unfair_lock_unlock(&_lock);
    return name;
}

// MARK: - State

#if TARGET_OS_IOS
- (void)configureTouchLayout:(InputTouchLayout)layout {
    _touchLayout = layout;
}
#endif

- (void)setFlightInputActive:(BOOL)active {
    os_unfair_lock_lock(&_lock);
    BOOL changed = _flying != active;
    if (changed) {
        _flying = active;
        _controllerActions = 0;
        if (!active) { _pad.buttonEdges = 0; _heldButtons = 0; }
    }
    os_unfair_lock_unlock(&_lock);
#if TARGET_OS_IOS
    if (changed) dispatch_async(dispatch_get_main_queue(), ^{ [self updateController]; });
#endif
}

- (void)setApplicationActive:(BOOL)active {
    os_unfair_lock_lock(&_lock);
    _active = active;
    if (!active) {
        _controllerActions = 0;
        _pad.buttonEdges = 0;
        _heldButtons = 0;
    }
    os_unfair_lock_unlock(&_lock);
#if TARGET_OS_IOS
    dispatch_async(dispatch_get_main_queue(), ^{ [self updateController]; });
#endif
}

- (InputAction)consumeActions {
    os_unfair_lock_lock(&_lock);
    InputAction actions = _controllerActions & ~(InputActionTarget | InputActionSecondary);
    // A target and a launch pressed in the same frame need separate commands.
    InputAction next = (_controllerActions & InputActionTarget) ? InputActionTarget : (_controllerActions & InputActionSecondary);
    actions |= next;
    _controllerActions &= (InputActionTarget | InputActionSecondary) & ~next;
    os_unfair_lock_unlock(&_lock);
    return actions;
}

- (ControlState)poll:(float)dt {
    ControlState state = { .hat = -1 };
    os_unfair_lock_lock(&_lock);
    if (_active && _flying) {
        state = _pad;
        _pad.buttonEdges = 0;
        state.fire = _pad.fire || _fireTapped;
        _fireTapped = NO;
        _throttle = fminf(fmaxf(_throttle + _throttleRate * 0.75f * dt, 0), 1);
        // Pushing on past full throttle boosts.
        if (_boostPush && _throttle >= 1) state.boost = YES;
    } else _pad.buttonEdges = 0;
    state = [[FlightControls shared] applyTo:state];
    state.throttle = _throttle;
    os_unfair_lock_unlock(&_lock);
    return state;
}

- (BOOL)mouseCaptured { return NO; }
- (CGPoint)mouseStick { return CGPointZero; }
@end
#endif
