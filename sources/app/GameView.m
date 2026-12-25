#import <TargetConditionals.h>
#if TARGET_OS_OSX
#import "App.h"
#import "Common.h"
#import "Refresh.h"
// Carbon's legacy EventType name overlaps the game protocol's event enum.
#define EventType CarbonEventType
#import <Carbon/Carbon.h>
#undef EventType

@implementation DesktopControlsView {
    NSPoint _deferredClickStart;
    BOOL _deferredClick, _deferredDrag;
}

- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent *)event { return YES; }

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [[NSNotificationCenter defaultCenter] removeObserver:self name:NSWindowDidResignKeyNotification object:nil];
    if(!self.window)return;
    self.window.acceptsMouseMovedEvents = YES;
    [self.window makeFirstResponder:self];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(windowLostFocus:)
                                                 name:NSWindowDidResignKeyNotification object:self.window];
}

- (void)windowLostFocus:(NSNotification *)n {
    _deferredClick = _deferredDrag = NO;
    if ([self screenShown]) [self.input.pointer push:(PointerEvent){ .kind = PointerEventCancel }];
    [self releaseMouse];
    [self.input releaseAllKeys];
}

- (void)captureMouse {
    if (self.input.mouseCaptured) return;
    [self.input recenterMouse];
    self.input.mouseCaptured = YES;
    [NSCursor hide];
    CGAssociateMouseAndMouseCursorPosition(false);
}

- (void)releaseMouse {
    if (!self.input.mouseCaptured) return;
    self.input.mouseCaptured = NO;
    [self.input setMouseFire:NO];
    [self.input recenterMouse];
    CGAssociateMouseAndMouseCursorPosition(true);
    [NSCursor unhide];
}

- (void)keyDown:(NSEvent *)event {
    if (event.keyCode == kVK_Escape && self.input.mouseCaptured) { [self releaseMouse]; return; }
    if (event.modifierFlags & NSEventModifierFlagCommand) { [super keyDown:event]; return; }
    [self.input keyDown:event];
}

- (void)keyUp:(NSEvent *)event { [self.input keyUp:event]; }
- (void)flagsChanged:(NSEvent *)event { [self.input flagsChanged:event]; }

- (void)setOverlaySKScene:(SKScene *)scene {
    _deferredClick = _deferredDrag = NO;
    if (![scene isKindOfClass:HUD.class] && (!self.input.relativeMouseLook || !scene)) [self releaseMouse];
    _overlaySKScene=scene;
    // A new screen learns where the pointer already rests.
    NSPoint p = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    [self reportHoverAt:NSPointInRect(p, self.bounds) ? p : NSMakePoint(-1, -1)];
}

- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    for (NSTrackingArea *area in self.trackingAreas) [self removeTrackingArea:area];
    [self addTrackingArea:[[NSTrackingArea alloc] initWithRect:NSZeroRect
        options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
          owner:self userInfo:nil]];
}

// The pointer in view fractions, origin bottom-left; (-1, -1) outside.
- (CGPoint)fractionAt:(NSPoint)p {
    CGRect bounds = self.bounds;
    if (bounds.size.width <= 0 || bounds.size.height <= 0 || p.x < 0 || p.y < 0) return CGPointMake(-1, -1);
    CGFloat x = (p.x - CGRectGetMinX(bounds)) / bounds.size.width;
    CGFloat y = (p.y - CGRectGetMinY(bounds)) / bounds.size.height;
    return CGPointMake(x, self.isFlipped ? 1 - y : y);
}

// A front-end screen is up (not the flight HUD): pointer input goes to it.
- (BOOL)screenShown { return [self.overlaySKScene conformsToProtocol:@protocol(ScreenInput)]; }

- (void)push:(PointerEventKind)kind at:(NSPoint)p delta:(CGFloat)delta {
    [self.input.pointer push:(PointerEvent){ kind, [self fractionAt:p], delta }];
}

// Front-end screens light buttons under the pointer. view is in view points;
// (-1, -1) means the pointer has left.
- (void)reportHoverAt:(NSPoint)p {
    if ([self screenShown]) [self push:PointerEventHover at:p delta:0];
}

- (void)reportHover:(NSEvent *)event {
    if (self.input.mouseCaptured) return;
    [self reportHoverAt:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)mouseExited:(NSEvent *)event { [self reportHoverAt:NSMakePoint(-1, -1)]; }

- (void)scrollWheel:(NSEvent *)event {
    if ([self.overlaySKScene isKindOfClass:HUD.class] && self.input.mouseCaptured) {
        // Physical wheel forward increases thrust regardless of macOS's
        // natural scrolling setting. Ignore inertial trackpad scrolling.
        if (event.momentumPhase != NSEventPhaseNone) return;
        CGFloat delta = event.scrollingDeltaY * (event.isDirectionInvertedFromDevice ? -1 : 1);
        [self.input adjustMouseThrottleBy:delta * (event.hasPreciseScrollingDeltas ? 0.0025f : 0.05f)];
        return;
    }
    if (![self screenShown]) { [super scrollWheel:event]; return; }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (!CGRectContainsPoint(self.bounds, point)) return;
    BOOL horizontal = [self.overlaySKScene respondsToSelector:@selector(pointerScrollHorizontally:at:)] &&
        fabs(event.scrollingDeltaX) > fabs(event.scrollingDeltaY);
    CGFloat delta = horizontal ? event.scrollingDeltaX : event.scrollingDeltaY;
    [self push:horizontal ? PointerEventScrollHorizontal : PointerEventScroll at:point
            delta:-delta * (event.hasPreciseScrollingDeltas ? 1 : 12)];
}

- (void)magnifyWithEvent:(NSEvent *)event {
    if (![self screenShown] || ![self.overlaySKScene respondsToSelector:@selector(pointerMagnify:at:)]) {
        [super magnifyWithEvent:event];
        return;
    }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (CGRectContainsPoint(self.bounds,point) && isfinite(event.magnification) && event.magnification>-1) {
        if (_deferredClick) _deferredDrag=YES;
        [self push:PointerEventMagnify at:point delta:log1p(event.magnification)];
    }
}

- (void)rotateWithEvent:(NSEvent *)event {
    if (![self screenShown] || ![self.overlaySKScene respondsToSelector:@selector(pointerRotate:at:)]) {
        [super rotateWithEvent:event];
        return;
    }
    NSPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    if (CGRectContainsPoint(self.bounds,point) && isfinite(event.rotation)) {
        if (_deferredClick) _deferredDrag=YES;
        // AppKit reports counterclockwise degrees; the queue uses clockwise radians.
        [self push:PointerEventRotate at:point delta:-event.rotation*M_PI/180];
    }
}

// Most screens click straight away. Drag-sensitive screens defer until mouse-up.
- (void)mouseDown:(NSEvent *)event {
    if (self.input.relativeMouseLook && self.overlaySKScene) {
        if (!self.input.mouseCaptured) { [self captureMouse]; return; }
        [self.input setMouseFire:YES];
        return;
    }
    if ([self screenShown]) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        id<ScreenInput> screen = (id<ScreenInput>)self.overlaySKScene;
        _deferredClick = [screen respondsToSelector:@selector(pointerDefersClickUntilRelease)] &&
                         [screen pointerDefersClickUntilRelease];
        _deferredDrag = NO; _deferredClickStart = p;
        [self push:PointerEventDown at:p delta:0];
        if (!_deferredClick) [self push:PointerEventClick at:p delta:0];
        return;
    }
    if (![self.overlaySKScene isKindOfClass:HUD.class]) return;
    if (!self.input.mouseCaptured) { [self captureMouse]; return; }
    [self.input setMouseFire:YES];
}
- (void)mouseUp:(NSEvent *)event {
    [self.input setMouseFire:NO];
    if ([self screenShown]) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        [self push:PointerEventUp at:p delta:0];
        if (_deferredClick && !_deferredDrag && PointDistance(p, _deferredClickStart)<8 &&
            CGRectContainsPoint(self.bounds,p)) [self push:PointerEventClick at:p delta:0];
    }
    _deferredClick = _deferredDrag = NO;
}
- (void)rightMouseDown:(NSEvent *)event {
    if ([self.overlaySKScene isKindOfClass:HUD.class]) [self.input queueMouseAction:InputActionSecondary];
}
- (void)otherMouseDown:(NSEvent *)event {
    if (event.buttonNumber == 2 && [self.overlaySKScene isKindOfClass:HUD.class]) [self.input queueMouseAction:InputActionTarget];
}

- (void)mouseMoved:(NSEvent *)event {
    [self reportHover:event];
    [self.input mouseMovedByX:event.deltaX y:event.deltaY];
}
- (void)mouseDragged:(NSEvent *)event {
    if ([self screenShown]) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        if (_deferredClick && !_deferredDrag)
            _deferredDrag = PointDistance(p, _deferredClickStart)>=8;
        if (!_deferredClick || _deferredDrag) [self push:PointerEventDrag at:p delta:0];
    }
    [self reportHover:event];
    [self.input mouseMovedByX:event.deltaX y:event.deltaY];
}
- (void)rightMouseDragged:(NSEvent *)event { [self.input mouseMovedByX:event.deltaX y:event.deltaY]; }
- (void)otherMouseDragged:(NSEvent *)event { [self.input mouseMovedByX:event.deltaX y:event.deltaY]; }

@end


@implementation GameView {
    DesktopControlsView *_controls;
}
- (instancetype)initWithFrame:(NSRect)frame options:(NSDictionary *)options {
    if((self=[super initWithFrame:frame options:options])){
        _controls=[[DesktopControlsView alloc] initWithFrame:self.bounds];
        _controls.autoresizingMask=NSViewWidthSizable|NSViewHeightSizable;
        [self addSubview:_controls];
    }
    return self;
}
- (void)setInput:(Input*)input { _controls.input=input; }
- (Input*)input { return _controls.input; }
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)e { return YES; }
- (void)keyDown:(NSEvent*)e {
    if(e.modifierFlags & NSEventModifierFlagCommand) [super keyDown:e]; else [_controls keyDown:e];
}
- (void)keyUp:(NSEvent*)e { [_controls keyUp:e]; }
- (void)flagsChanged:(NSEvent*)e { [_controls flagsChanged:e]; }
- (void)releaseMouse { [_controls releaseMouse]; }
- (void)setOverlaySKScene:(SKScene*)scene { [super setOverlaySKScene:scene]; _controls.overlaySKScene=scene; }
@end

#endif
