#pragma once

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import <TargetConditionals.h>
#if TARGET_OS_IOS || TARGET_OS_TV
#import <UIKit/UIGeometry.h>
#endif

#if TARGET_OS_IOS || TARGET_OS_TV
@class GCController;

// MARK: - Controller Discovery

NSArray *InputObserveControllers(NSOperationQueue *queue, void (^changed)(GCController *disconnected));
GCController *InputFindController(GCController *disconnected, GCController *virtualController,
                                  GCController *preferred, BOOL (^supports)(GCController *));
#endif

#if TARGET_OS_IOS
// MARK: - Virtual Controller

// Main-thread lifecycle for the system's touch pad. The owner chooses when to
// show it and reevaluates that policy after a connection reply or retry timer.
@interface InputVirtualController : NSObject
- (instancetype)initWithElements:(NSArray<NSString *> *)elements retryDelayLimit:(NSTimeInterval)retryDelayLimit
                        logLabel:(NSString *)logLabel changed:(void (^)(void))changed;
@property (nonatomic, readonly) GCController *controller;
@property (nonatomic, readonly, getter=isConnecting) BOOL connecting;
@property (nonatomic, readonly, getter=isConnected) BOOL connected;
@property (nonatomic, readonly, getter=isWaitingToRetry) BOOL waitingToRetry;
- (void)updateWanted:(BOOL)wanted;
- (void)controllerDisconnected:(GCController *)disconnected;
@end
#endif

// MARK: - InputAction

typedef NS_OPTIONS(NSUInteger, InputAction) {
    InputActionSwapAxes     = 1 << 1,
    InputActionInvertThrottle = 1 << 2,
    InputActionInvertMouse  = 1 << 3,
    InputActionRestart      = 1 << 4,
    InputActionToggleHelp   = 1 << 5,
    InputActionUp           = 1 << 6,   // menus
    InputActionDown         = 1 << 7,
    InputActionLeft         = 1 << 8,
    InputActionRight        = 1 << 9,
    InputActionConfirm      = 1 << 10,  // Return / Enter / stick button 1
    InputActionBack         = 1 << 11,  // Esc (mouse free) / M / Backspace
    InputActionTarget       = 1 << 12,  // T / stick button 6: next target
    InputActionSecondary    = 1 << 13,  // G / stick button 5: launch the secondary weapon
    InputActionMultiplayer  = 1 << 14,  // N: the LAN game browser
    InputActionPreviousControl = 1 << 15,
    InputActionNextControl  = 1 << 16,
    InputActionSpace        = 1 << 17,  // Keyboard press, independent of held fire and mouse clicks
    InputActionCycleWeapon  = 1 << 18,  // V
};

typedef NS_OPTIONS(NSUInteger, InputButtonEdges) {
    InputButtonEdgeA = 1 << 0,
    InputButtonEdgeB = 1 << 1,
    InputButtonEdgeX = 1 << 2,
    InputButtonEdgeY = 1 << 3,
    InputButtonEdgeRightShoulder = 1 << 4,
};

// Latch a short tap until poll consumes it. Repeated value callbacks while
// held must not enqueue another press, including across an inactive interval.
static inline void InputRecordButton(InputButtonEdges button, BOOL down, BOOL active,
                                     InputButtonEdges *held, InputButtonEdges *pending) {
    if (down) {
        if (active && !(*held & button)) *pending |= button;
        *held |= button;
    } else {
        *held &= ~button;
    }
}

// MARK: - ScreenInput

// Pointer input for front-end screens. The platform views (GameView,
// GameViewIOS) turn mouse and touch into these events and push them onto one
// queue, PointerQueue; the host drains it at the top of each frame and hands
// the events to the screen on show, on the frame's thread. Screens never see
// platform events and keep no queues or locks of their own.
//
// Positions are fractions of the view, origin bottom-left (the SpriteKit
// scene's space); (-1, -1) means the pointer left the view.
typedef NS_ENUM(int, PointerEventKind) {
    PointerEventHover,      // the pointer moved (mouse only)
    PointerEventDown,       // a press or touch began
    PointerEventClick,      // released where it went down, without dragging
    PointerEventScroll,     // wheel or a touch drag: `delta` points, + scrolls content up
    PointerEventDrag,       // position while the primary pointer is held
    PointerEventUp,
    PointerEventCancel,
    PointerEventScrollHorizontal, // + scrolls content left
    PointerEventMagnify,          // delta is the log of the incremental pinch scale
    PointerEventRotate,           // delta is incremental clockwise radians
};

typedef struct {
    PointerEventKind kind;
    CGPoint at;
    CGFloat delta;
} PointerEvent;

// What a screen implements to receive pointer events; every method is optional.
@protocol ScreenInput <NSObject>
@optional
#if TARGET_OS_IOS || TARGET_OS_TV
- (void)setContentInsets:(UIEdgeInsets)insets;
- (BOOL)keepsDisplayAwake;
#endif
- (void)pointerHover:(CGPoint)at;
- (void)pointerDown:(CGPoint)at;
- (void)pointerClick:(CGPoint)at;
- (void)pointerScroll:(CGFloat)delta at:(CGPoint)at;
- (void)pointerScrollHorizontally:(CGFloat)delta at:(CGPoint)at;
- (void)pointerMagnify:(CGFloat)delta at:(CGPoint)at;
- (void)pointerRotate:(CGFloat)delta at:(CGPoint)at;
// The default Mac policy clicks on mouse-down; drag-sensitive screens opt into release.
- (BOOL)pointerDefersClickUntilRelease;
- (void)pointerDrag:(CGPoint)at;
- (void)pointerUp:(CGPoint)at;
- (void)pointerCancel;
@end

// Delivers one event to a screen, if it takes that kind.
static inline void ScreenInputDeliver(id screen, PointerEvent e) {
    if (![screen conformsToProtocol:@protocol(ScreenInput)]) return;
    id<ScreenInput> s = screen;
    switch (e.kind) {
        case PointerEventHover: if ([s respondsToSelector:@selector(pointerHover:)]) [s pointerHover:e.at]; break;
        case PointerEventDown: if ([s respondsToSelector:@selector(pointerDown:)]) [s pointerDown:e.at]; break;
        case PointerEventClick: if ([s respondsToSelector:@selector(pointerClick:)]) [s pointerClick:e.at]; break;
        case PointerEventScroll: if ([s respondsToSelector:@selector(pointerScroll:at:)]) [s pointerScroll:e.delta at:e.at]; break;
        case PointerEventDrag: if ([s respondsToSelector:@selector(pointerDrag:)]) [s pointerDrag:e.at]; break;
        case PointerEventUp: if ([s respondsToSelector:@selector(pointerUp:)]) [s pointerUp:e.at]; break;
        case PointerEventScrollHorizontal:
            if ([s respondsToSelector:@selector(pointerScrollHorizontally:at:)]) [s pointerScrollHorizontally:e.delta at:e.at];
            break;
        case PointerEventMagnify:
            if ([s respondsToSelector:@selector(pointerMagnify:at:)]) [s pointerMagnify:e.delta at:e.at];
            break;
        case PointerEventRotate:
            if ([s respondsToSelector:@selector(pointerRotate:at:)]) [s pointerRotate:e.delta at:e.at];
            break;
        case PointerEventCancel: if ([s respondsToSelector:@selector(pointerCancel)]) [s pointerCancel]; break;
    }
}

// Many writers (the main thread's event handlers), one reader (the frame).
@interface PointerQueue : NSObject
- (void)push:(PointerEvent)event;
// Removes and returns everything queued, oldest first.
- (NSData *)drain;
@end

// MARK: - Input

// A snapshot of the bindings actually used by the input backend. Screens share
// these descriptions instead of inferring a controller layout from the platform.
typedef NS_ENUM(NSInteger, InputScheme) {
    InputSchemeKeyboard, InputSchemeJoystick, InputSchemeTouch, InputSchemeGamepad, InputSchemeDirectionalPad,
};
typedef NS_ENUM(NSInteger, InputHintAction) {
    InputHintSteer, InputHintSpeed, InputHintFire, InputHintSecondary, InputHintTarget,
    InputHintRoll, InputHintBoost, InputHintPause,
};

@interface InputBinding : NSObject
@property (nonatomic, readonly) InputHintAction action;
@property (nonatomic, readonly, copy) NSArray<NSString *> *symbols;
@property (nonatomic, readonly, copy) NSString *text;
@end

typedef struct {
    __unsafe_unretained NSString *leftStick, *rightStick, *a, *b, *y, *x, *directionPad;
    __unsafe_unretained NSString *leftTrigger, *rightTrigger, *leftShoulder, *rightShoulder, *menu;
} InputPadSymbols;

@interface InputGuide : NSObject
@property (nonatomic, readonly) InputScheme scheme;
@property (nonatomic, readonly, copy) NSString *name;
@property (nonatomic, readonly, copy) NSArray<InputBinding *> *bindings;
@property (nonatomic, readonly, copy) NSString *confirmSymbol, *confirmText;
@end
InputGuide *InputGuideMake(InputScheme scheme, NSString *name, InputPadSymbols symbols);

#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#endif

typedef struct {
    // Hardware-space twin sticks, before flight-specific remapping.
    float leftX, leftY, rightX, rightY; // +X right, +Y up
    float leftTrigger, rightTrigger;    // independent analog triggers, 0..1
    BOOL controllerAvailable, triggersAvailable;
    InputButtonEdges buttonEdges;       // one-shot A/B/X/Y press edges
    float pitch;     // +1 nose up
    float yaw;       // +1 nose right
    float roll;      // +1 right wing down
    float throttle;  // 0..1
    BOOL boost;
    BOOL fire;
    int hat;         // -1 centred, 0..7 clockwise from up
    float mouseLookX, mouseLookY; // one-shot relative deltas; +Y up
} ControlState;

// Engine-wide flight preferences, shared by every game and input device.
// Explicit rudder/roll controls remain available in either steering mode.
@interface FlightControls : NSObject
+ (instancetype)shared;
@property (nonatomic) BOOL expert;
@property (nonatomic) BOOL invertPitch;
@property (nonatomic) float horizontalSensitivity; // 0.25..2
@property (nonatomic) float verticalSensitivity;   // 0.25..2
// The chase camera looks into turns and shares the ship's lean; off, it stays
// fixed behind the ship.
@property (nonatomic) BOOL dynamicCamera;
- (ControlState)applyTo:(ControlState)state;
- (void)reset;
@end

#if TARGET_OS_IOS
typedef NS_ENUM(NSInteger, InputTouchLayout) {
    InputTouchLayoutFlight, InputTouchLayoutTwinStick, InputTouchLayoutNone,
};
#endif

// Desktop HID/keyboard/mouse, or on iOS a GameController pad: a physical one
// when connected, otherwise the system's on-screen virtual controller while
// flying. Events are received on the main thread and consumed on the render
// thread.
@interface Input : NSObject

#if TARGET_OS_IOS
// Select the virtual pad before enabling play controls.
- (void)configureTouchLayout:(InputTouchLayout)layout;
#endif
#if TARGET_OS_IOS || TARGET_OS_TV
// Flight changes the physical pad's bindings. On iOS it can show a virtual pad.
- (void)setFlightInputActive:(BOOL)active;
- (void)setApplicationActive:(BOOL)active;
#if TARGET_OS_TV
@property (nonatomic) BOOL prefersDirectionalPad;
#endif
#else
- (void)keyDown:(NSEvent *)event;
- (void)keyUp:(NSEvent *)event;
- (void)flagsChanged:(NSEvent *)event;
- (void)mouseMovedByX:(CGFloat)dx y:(CGFloat)dy;
- (void)setMouseFire:(BOOL)down;
- (void)queueMouseAction:(InputAction)action;
- (void)adjustMouseThrottleBy:(float)delta;
- (void)recenterMouse;
- (void)releaseAllKeys;
#endif

- (ControlState)poll:(float)dt;
// Menu actions (keys, buttons) since the last call, as a set.
- (InputAction)consumeActions;

#if TARGET_OS_IOS || TARGET_OS_TV
@property (nonatomic, readonly) BOOL mouseCaptured;
#else
@property (nonatomic) BOOL mouseCaptured;
@property (atomic) BOOL relativeMouseLook; // local mode consumes deltas, not the flight virtual stick
@property (atomic, readonly, copy) NSString *axisDescription;
@property (atomic, readonly) BOOL throttleFromJoystick;
#endif
// Pointer events for front-end screens: the platform view pushes, the
// frame drains (see ScreenInput above).
@property (nonatomic, readonly) PointerQueue *pointer;
@property (atomic, readonly) CGPoint mouseStick;          // -1..1, for the HUD
@property (atomic, readonly, copy) NSString *joystickName; // nil if none
@property (atomic, readonly, strong) InputGuide *controlGuide;

@end
