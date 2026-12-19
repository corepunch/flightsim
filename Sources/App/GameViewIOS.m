#import <TargetConditionals.h>
#if TARGET_OS_IOS || TARGET_OS_TV
#import "App.h"
#import "Refresh.h"
#import "UI.h"

#if TARGET_OS_IOS
@interface GameView () <UIGestureRecognizerDelegate>
@end
#endif

@implementation GameView {
    SKView *_overlayView;
#if TARGET_OS_IOS
    // The one touch a front-end screen is following: a tap becomes a click,
    // a drag becomes scrolling.
    UITouch *_screenTouch;
    CGPoint _touchStart, _touchLast;
    BOOL _touchDragged;
    UIPinchGestureRecognizer *_screenPinch;
    UIRotationGestureRecognizer *_screenTwist;
    CGFloat _pinchScale, _twistAngle;
    BOOL _pinching, _twisting;
#endif
}

- (SKView *)overlayView {
    if (!_overlayView) {
        _overlayView = [[SKView alloc] initWithFrame:self.bounds];
        _overlayView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        _overlayView.allowsTransparency = YES;
        _overlayView.backgroundColor = UIColor.clearColor;
        // The overlay drives flight updates in its delegate. Synchronizing it
        // with Core Animation makes those updates uneven during flight.
        _overlayView.asynchronous = YES;
        _overlayView.userInteractionEnabled = NO; // GameView routes taps through Input.
        _overlayView.preferredFramesPerSecond = 60;
        _overlayView.paused = YES;
    }
    return _overlayView;
}

- (void)layoutSubviews {
    [super layoutSubviews];
#if TARGET_OS_TV
    [self sizeOverlayScene:self.overlayScene];
    [self updateOverlayInsets];
#endif
    Cvar *ratio = [Cvar get:@"r_pixelRatio" defaultValue:@"2" flags:CVAR_ARCHIVE
                      help:@"3D pixels per view point; 0 uses native resolution (HUD stays native)"];
    Cvar *hudRatio = [Cvar get:@"r_hudPixelRatio" defaultValue:@"2" flags:CVAR_ARCHIVE
                         help:@"HUD and menu pixels per view point, capped at the display's native scale; 0 uses native"];
    CGFloat native = self.window.screen.scale ?: UIScreen.mainScreen.scale;
    CGFloat scale = ratio.value > 0 ? MIN(native, MAX(1, ratio.value)) : native;
    if (self.contentScaleFactor != scale) self.contentScaleFactor = scale;
    // The overlay is a second full-screen drawable chain; its scale is the
    // trade between crisp text and the memory of three more frame buffers.
    CGFloat hudScale = hudRatio.value > 0 ? MIN(native, MAX(1, hudRatio.value)) : native;
    if (_overlayView && _overlayView.contentScaleFactor != hudScale) _overlayView.contentScaleFactor = hudScale;
    // SpriteKit sizes its drawable from the screen, not the view's scale; set it outright.
    CALayer *layer = _overlayView.layer;
    if ([layer isKindOfClass:CAMetalLayer.class]) {
        CGSize wanted = CGSizeMake(round(self.bounds.size.width * hudScale), round(self.bounds.size.height * hudScale));
        if (!CGSizeEqualToSize(((CAMetalLayer *)layer).drawableSize, wanted)) {
            layer.contentsScale = hudScale;
            ((CAMetalLayer *)layer).drawableSize = wanted;
        }
    }
}

- (void)setInput:(Input *)input {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    _input = input;

#if TARGET_OS_IOS
    NSNotificationCenter *nc = NSNotificationCenter.defaultCenter;
    [nc addObserver:self selector:@selector(resignActive:) name:UIApplicationWillResignActiveNotification object:nil];
    [nc addObserver:self selector:@selector(becomeActive:) name:UIApplicationDidBecomeActiveNotification object:nil];
    [input setApplicationActive:UIApplication.sharedApplication.applicationState == UIApplicationStateActive];
#endif
    [self updateFlightControls];
}

@synthesize input = _input;

- (void)dealloc { [NSNotificationCenter.defaultCenter removeObserver:self]; }

- (void)updateFlightControls {
    BOOL flying = [self.overlayScene isKindOfClass:HUD.class];
    [_input setFlightInputActive:flying];
}

#if TARGET_OS_IOS
- (void)resignActive:(NSNotification *)note {
    if (_screenTouch || _pinching || _twisting) [_input.pointer push:(PointerEvent){ .kind = PointerEventCancel }];
    _screenTouch = nil; _pinching = _twisting = NO;
    [_input setApplicationActive:NO];
}

- (void)becomeActive:(NSNotification *)note {
    [_input setApplicationActive:YES];
}
#endif

- (void)setOverlayScene:(SKScene *)scene {
#if TARGET_OS_IOS
    _screenTouch = nil; _pinching = _twisting = NO;
    [self configureScreenGestures:scene];
#else
    [self sizeOverlayScene:scene];
#endif
    // SceneKit's overlay renderer walks SpriteKit nodes on its render queue,
    // outside the main-thread cycle that also owns touch and focus updates.
    [self.overlayView presentScene:scene];
    [self updateFlightControls];
    [self updateOverlayInsets];
    BOOL keepAwake=[scene isKindOfClass:HUD.class] || [scene isKindOfClass:LANGame.class] || [scene isKindOfClass:ServerBrowser.class];
    // Hosting and discovery need foreground frames even while nobody taps.
    dispatch_async(dispatch_get_main_queue(), ^{ UIApplication.sharedApplication.idleTimerDisabled=keepAwake; });
}

- (SKScene *)overlayScene { return _overlayView.scene; }

#if TARGET_OS_TV
- (void)sizeOverlayScene:(SKScene *)scene {
    CGSize size = TVInterfaceSize(self.bounds.size);
    if (CGSizeEqualToSize(size, CGSizeZero)) return;
    scene.scaleMode = SKSceneScaleModeAspectFit;
    if (scene && !CGSizeEqualToSize(scene.size, size)) scene.size = size;
}
#endif

- (UIImage *)snapshotWithOverlay {
    UIImage *world = [super snapshot];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:self.bounds];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [world drawInRect:self.bounds];
        [self.overlayView drawViewHierarchyInRect:self.bounds afterScreenUpdates:YES];
    }];
}

- (void)updateOverlayInsets { [self applySafeAreaTo:self.overlayScene]; }

- (void)applySafeAreaTo:(SKScene *)scene {
    UIEdgeInsets safe = self.safeAreaInsets;
#if TARGET_OS_TV
    safe = TVInterfaceInsets(safe, self.bounds.size);
#endif
    if ([scene isKindOfClass:PauseMenu.class]) ((PauseMenu *)scene).contentInsets = safe;
    if ([scene isKindOfClass:Loading.class]) ((Loading *)scene).contentInsets = safe;
    if ([scene isKindOfClass:MainMenu.class]) ((MainMenu *)scene).contentInsets = safe;
    if ([scene isKindOfClass:HUD.class]) ((HUD *)scene).contentInsets = safe;
    if ([scene isKindOfClass:HangarScene.class]) ((HangarScene *)scene).contentInsets = safe;
    if ([scene isKindOfClass:Briefing.class]) ((Briefing *)scene).contentInsets = safe;
    if ([scene isKindOfClass:ServerBrowser.class]) ((ServerBrowser *)scene).contentInsets = safe;
    if ([scene isKindOfClass:LANGame.class]) ((LANGame *)scene).contentInsets = safe;
}

- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self updateOverlayInsets];
}

#if TARGET_OS_IOS
- (CGPoint)fractionForPoint:(CGPoint)point {
    CGRect bounds = self.bounds;
    return CGPointMake((point.x - CGRectGetMinX(bounds)) / CGRectGetWidth(bounds),
                       1 - (point.y - CGRectGetMinY(bounds)) / CGRectGetHeight(bounds));
}

- (BOOL)screenShown { return [self.overlayScene conformsToProtocol:@protocol(ScreenInput)]; }

- (void)push:(PointerEventKind)kind at:(CGPoint)point delta:(CGFloat)delta {
    [_input.pointer push:(PointerEvent){ kind, [self fractionForPoint:point], delta }];
}

- (void)configureScreenGestures:(SKScene *)scene {
    BOOL screen=[scene conformsToProtocol:@protocol(ScreenInput)];
    BOOL pinch=screen && [scene respondsToSelector:@selector(pointerMagnify:at:)];
    BOOL twist=screen && [scene respondsToSelector:@selector(pointerRotate:at:)];
    if (!_screenPinch && pinch) {
        _screenPinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(screenPinch:)];
        _screenPinch.cancelsTouchesInView = YES;
        _screenPinch.delegate = self;
        [self addGestureRecognizer:_screenPinch];
    }
    if (!_screenTwist && twist) {
        _screenTwist = [[UIRotationGestureRecognizer alloc] initWithTarget:self action:@selector(screenTwist:)];
        _screenTwist.cancelsTouchesInView = YES;
        _screenTwist.delegate = self;
        [self addGestureRecognizer:_screenTwist];
    }
    _screenPinch.enabled=pinch; _screenTwist.enabled=twist;
    self.multipleTouchEnabled=pinch || twist;
}
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return (gesture==_screenPinch && other==_screenTwist) ||
           (gesture==_screenTwist && other==_screenPinch);
}
- (void)cancelScreenTouch {
    if (!_screenTouch) return;
    [_input.pointer push:(PointerEvent){.kind=PointerEventCancel}];
    _screenTouch=nil;
}
- (void)screenPinch:(UIPinchGestureRecognizer *)pinch {
    switch (pinch.state) {
        case UIGestureRecognizerStateBegan:
            [self cancelScreenTouch];
            _pinching=YES; _pinchScale=1;
            break;
        case UIGestureRecognizerStateChanged:
            if (!_pinching) return;
            break;
        default: _pinching=NO; return;
    }
    if (!isfinite(pinch.scale) || pinch.scale<=0) return;
    const CGFloat delta=log(pinch.scale/_pinchScale);
    _pinchScale=pinch.scale;
    [self push:PointerEventMagnify at:[pinch locationInView:self] delta:delta];
}

- (void)screenTwist:(UIRotationGestureRecognizer *)twist {
    switch (twist.state) {
        case UIGestureRecognizerStateBegan:
            [self cancelScreenTouch];
            _twisting=YES; _twistAngle=0;
            break;
        case UIGestureRecognizerStateChanged:
            if (!_twisting) return;
            break;
        default: _twisting=NO; return;
    }
    if (!isfinite(twist.rotation)) return;
    const CGFloat delta=twist.rotation-_twistAngle;
    _twistAngle=twist.rotation;
    [self push:PointerEventRotate at:[twist locationInView:self] delta:delta];
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (![self screenShown]) {
        [super touchesBegan:touches withEvent:event];
        return;
    }
    if (_pinching || _twisting) return;
    if (self.multipleTouchEnabled && (touches.count>1 || (_screenTouch && ![touches containsObject:_screenTouch]) ||
        [event touchesForView:self].count>1)) {
        // Reserve two-finger sequences for the camera before either recognizer
        // crosses its threshold; a short twist must not release a pending move.
        [self cancelScreenTouch];
        return;
    }
    if (_screenTouch) return;
    _screenTouch = touches.anyObject;
    _touchStart = _touchLast = [_screenTouch locationInView:self];
    _touchDragged = NO;
    [self push:PointerEventDown at:_touchStart delta:0];
}

- (void)touchesMoved:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_screenTouch) {
        [super touchesMoved:touches withEvent:event];
        return;
    }
    if (![touches containsObject:_screenTouch]) return;
    CGPoint point = [_screenTouch locationInView:self];
    if (!_touchDragged && PointDistance(point, _touchStart) < 8) return;
    _touchDragged = YES;
    [self push:PointerEventDrag at:point delta:0];
    if (CGRectContainsPoint(self.bounds, _touchStart)) [self push:PointerEventScroll at:_touchStart delta:_touchLast.y - point.y];
    _touchLast = point;
}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (!_screenTouch || ![touches containsObject:_screenTouch]) {
        if (!_screenTouch) [super touchesEnded:touches withEvent:event];
        return;
    }
    UITouch *touch = _screenTouch;
    _screenTouch = nil;
    CGPoint point = [touch locationInView:self];
    [self push:PointerEventUp at:point delta:0];
    if (_touchDragged || (self.multipleTouchEnabled && PointDistance(point,_touchStart)>=8) ||
        ![self screenShown] || !CGRectContainsPoint(self.bounds, point)) return;
    [self push:PointerEventClick at:point delta:0];
}

- (void)touchesCancelled:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    if (_screenTouch && [touches containsObject:_screenTouch]) [_input.pointer push:(PointerEvent){ .kind = PointerEventCancel }];
    if (_screenTouch && [touches containsObject:_screenTouch]) _screenTouch = nil;
    [super touchesCancelled:touches withEvent:event];
}
#endif
@end
#endif
