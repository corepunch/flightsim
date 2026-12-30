#import <TargetConditionals.h>
#if TARGET_OS_IOS || TARGET_OS_TV
#import "App.h"
#import "Refresh.h"
#import "Render.h"
#import "UI.h"
#import "World.h"
#import <MetalKit/MetalKit.h>
#import <mach/mach.h>
#import <malloc/malloc.h>

#if TARGET_OS_IOS
@interface MobileGameControls () <UIGestureRecognizerDelegate>
@end
#endif

static CGFloat MobileWorldScale(UIView *view) {
    Cvar *ratio=[Cvar get:@"r_pixelRatio" defaultValue:@"2" flags:CVAR_ARCHIVE
                     help:@"3D pixels per view point; 0 uses native resolution (HUD stays native)"];
    CGFloat native=view.window.screen.scale ?: UIScreen.mainScreen.scale;
    return ratio.value>0 ? MIN(native,MAX(1,ratio.value)) : native;
}

@implementation MobileGameControls {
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
    Cvar *hudRatio = [Cvar get:@"r_hudPixelRatio" defaultValue:@"2" flags:CVAR_ARCHIVE
                         help:@"HUD and menu pixels per view point, capped at the display's native scale; 0 uses native"];
    CGFloat native = self.window.screen.scale ?: UIScreen.mainScreen.scale;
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
    BOOL keepAwake = [scene isKindOfClass:HUD.class] ||
        ([scene respondsToSelector:@selector(keepsDisplayAwake)] && [(id<ScreenInput>)scene keepsDisplayAwake]);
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

- (void)updateOverlayInsets { [self applySafeAreaTo:self.overlayScene]; }

- (void)applySafeAreaTo:(SKScene *)scene {
    UIEdgeInsets safe = self.safeAreaInsets;
#if TARGET_OS_TV
    safe = TVInterfaceInsets(safe, self.bounds.size);
#endif
    if ([scene isKindOfClass:HUD.class]) ((HUD *)scene).contentInsets = safe;
    else if ([scene respondsToSelector:@selector(setContentInsets:)]) [(id<ScreenInput>)scene setContentInsets:safe];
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
// A legacy SCNView leaves non-overlay gestures with SceneKit.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
#if TARGET_OS_IOS
    if ([self.superview isKindOfClass:SCNView.class] && ![self screenShown]) return nil;
#endif
    return [super hitTest:point withEvent:event];
}
@end

@implementation GameView {
    MobileGameControls *_controls;
}

- (MobileGameControls *)controls {
    if (!_controls) {
        _controls=[[MobileGameControls alloc] initWithFrame:self.bounds];
        _controls.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
#if TARGET_OS_TV
        _controls.userInteractionEnabled=NO;
#endif
        [self addSubview:_controls];
    }
    return _controls;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat scale=MobileWorldScale(self);
    if (self.contentScaleFactor!=scale) self.contentScaleFactor=scale;
}

- (Input *)input { return self.controls.input; }
- (void)setInput:(Input *)input { self.controls.input=input; }
- (SKView *)overlayView { return self.controls.overlayView; }
- (SKScene *)overlayScene { return self.controls.overlayScene; }
- (void)setOverlayScene:(SKScene *)scene { self.controls.overlayScene=scene; }
- (void)applySafeAreaTo:(SKScene *)scene { [self.controls applySafeAreaTo:scene]; }

- (UIImage *)snapshotWithOverlay {
    UIImage *world = [super snapshot];
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithBounds:self.bounds];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [world drawInRect:self.bounds];
        [self.overlayView drawViewHierarchyInRect:self.bounds afterScreenUpdates:YES];
    }];
}

@end

// A bounded, opt-in measurement of the actual display queue. The simulator
// may not expose GPU timestamps. Never infer GPU time from callback cadence.
@interface MobileFrameSample : NSObject
- (void)record:(id<MTLCommandBuffer>)commands start:(double)start;
@end

@implementation MobileFrameSample {
    unsigned _submitted, _completed, _timed, _warmup, _frames;
    double _first, _last, _cpu, _gpu;
}
- (instancetype)init {
    if ((self=[super init])) {
        NSUserDefaults *options=NSUserDefaults.standardUserDefaults;
        NSInteger warmup=[options integerForKey:@"profileWorldWarmup"];
        NSInteger frames=[options integerForKey:@"profileWorldFrames"];
        _warmup=warmup>0 ? (unsigned)MIN(warmup,3600) : 30;
        _frames=frames>1 ? (unsigned)MIN(frames,3600) : 120;
    }
    return self;
}
- (void)record:(id<MTLCommandBuffer>)commands start:(double)start {
    if (_submitted>=_warmup+_frames || ++_submitted<=_warmup) return;
    if (_submitted==_warmup+1) _first=start;
    _last=start;
    _cpu+=CACurrentMediaTime()-start;
    [commands addCompletedHandler:^(id<MTLCommandBuffer> cb) {
        @synchronized (self) {
            double elapsed=cb.GPUEndTime-cb.GPUStartTime;
            if (cb.status==MTLCommandBufferStatusCompleted && elapsed>0) {
                self->_gpu+=elapsed;
                self->_timed++;
            }
            if (++self->_completed==self->_frames) {
                NSLog(@"World sample: %u frames, %.2f ms interval, %.2f ms update+encode, %.2f ms GPU (%u timed)",
                      self->_frames,1000*(self->_last-self->_first)/(self->_frames-1),1000*self->_cpu/self->_frames,
                      self->_timed ? 1000*self->_gpu/self->_timed : NAN,self->_timed);
                task_vm_info_data_t vm={0};
                mach_msg_type_number_t count=TASK_VM_INFO_COUNT;
                malloc_statistics_t heap={0};
                malloc_zone_statistics(NULL,&heap);
                NSUInteger allocated=cb.device.currentAllocatedSize;
                if (task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&count)==KERN_SUCCESS)
                    NSLog(@"World sample: footprint %.1f MiB, live heap %.1f MiB, Metal allocations %@",
                          vm.phys_footprint/1048576.,heap.size_in_use/1048576.,
                          allocated ? [NSString stringWithFormat:@"%.1f MiB",allocated/1048576.] : @"unavailable");
            }
        }
    }];
}
@end

@interface MobileGameSurface () <MTKViewDelegate>
@end

@implementation MobileGameSurface {
    MTKView *_metalView;
    SCNRenderer *_worldRenderer;
    id<MTLCommandQueue> _commandQueue;
    NSTimeInterval _timestamp;
    MobileFrameSample *_sample;
}

- (instancetype)initWithFrame:(CGRect)frame device:(id<MTLDevice>)device {
    if (!(self=[super initWithFrame:frame]) || !device) return nil;
    _metalView=[[MTKView alloc] initWithFrame:self.bounds device:device];
    _metalView.autoresizingMask=UIViewAutoresizingFlexibleWidth|UIViewAutoresizingFlexibleHeight;
    _metalView.userInteractionEnabled=NO;
    _metalView.colorPixelFormat=MTLPixelFormatBGRA8Unorm_sRGB;
    _metalView.depthStencilPixelFormat=MTLPixelFormatDepth32Float;
    _metalView.depthStencilStorageMode=[device supportsFamily:MTLGPUFamilyApple1] ? MTLStorageModeMemoryless : MTLStorageModePrivate;
    _metalView.clearDepth=0;
    _metalView.sampleCount=1;
    _metalView.paused=YES;
    _metalView.delegate=self;
    [self addSubview:_metalView];
    return self;
}

- (id<MTLDevice>)device { return _metalView.device; }
- (id<MTLCommandQueue>)commandQueue {
    if (!_commandQueue) _commandQueue=_worldRenderer.commandQueue ?: [self.device newCommandQueue];
    return _commandQueue;
}

// Native full-frame games never need to allocate a SceneKit renderer.
- (SCNRenderer *)worldRenderer {
    if (!_worldRenderer) {
        _worldRenderer=[SCNRenderer rendererWithDevice:self.device options:nil];
        _worldRenderer.usesReverseZ=YES;
        _worldRenderer.playing=YES;
    }
    return _worldRenderer;
}

- (void)setWorldScene:(WorldScene *)worldScene {
    _worldScene=worldScene;
    _sample=worldScene && [NSUserDefaults.standardUserDefaults boolForKey:@"profileWorld"] ? [MobileFrameSample new] : nil;
    if (worldScene.supportsWorldPass && _worldRenderer.delegate) {
        _metalView.framebufferOnly=NO;
        _metalView.depthStencilStorageMode=MTLStorageModePrivate;
        _metalView.depthStencilAttachmentTextureUsage=MTLTextureUsageRenderTarget | MTLTextureUsageShaderRead;
    }
}

- (void)setPlaying:(BOOL)playing {
    _playing=playing;
    if (_worldRenderer.delegate) _worldRenderer.playing=playing;
    _metalView.paused=!playing || !self.window;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    self.playing=self.window && self.isPlaying;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat scale=MobileWorldScale(self);
    _metalView.contentScaleFactor=scale;
    CGSize pixels=CGSizeMake(round(self.bounds.size.width*scale),round(self.bounds.size.height*scale));
    if (pixels.width>0 && pixels.height>0 && !CGSizeEqualToSize(_metalView.drawableSize,pixels))
        _metalView.drawableSize=pixels;
}

- (void)drawWorldAtTime:(NSTimeInterval)time {
    _timestamp=time;
    [_metalView draw];
}

- (void)mtkView:(MTKView *)view drawableSizeWillChange:(CGSize)size {}

- (void)drawInMTKView:(MTKView *)view { @autoreleasepool {
    SceneKitRefresh *refresh=_refresh;
    BOOL sceneDriven=_worldRenderer.delegate!=nil;
    if (!self.window || !self.bounds.size.width || !self.bounds.size.height) return;
    if (sceneDriven ? (!_playing || !_worldRenderer.scene) : !refresh) return;
    NSTimeInterval start=(sceneDriven || _sample) ? CACurrentMediaTime() : 0;
    NSTimeInterval time=sceneDriven ? start : _timestamp;
    if (sceneDriven) [_worldRenderer updateAtTime:time];
    MTLRenderPassDescriptor *pass=view.currentRenderPassDescriptor;
    id<CAMetalDrawable> drawable=view.currentDrawable;
    if (!pass || !drawable || pass.colorAttachments[0].texture!=drawable.texture) return;
    id<MTLCommandBuffer> commands=[self.commandQueue commandBuffer];
    if (!commands) return;
    CGRect pixels=CGRectMake(0,0,drawable.texture.width,drawable.texture.height);
    WorldScene *worldScene=_worldScene;
    if (!sceneDriven) {
        if (_advance) _advance(time,self.bounds.size,pixels.size);
        worldScene=refresh.worldScene;
        if (worldScene.rendersCompleteFrame) {
            _worldRenderer=nil;
        } else {
            [worldScene prepareSceneGraph];
            if (!self.worldRenderer) return;
            if (_worldRenderer.scene!=refresh.scene) _worldRenderer.scene=refresh.scene;
            if (_worldRenderer.pointOfView!=refresh.cameraNode) _worldRenderer.pointOfView=refresh.cameraNode;
        }
    }
    pass.colorAttachments[0].storeAction=MTLStoreActionStore;
    pass.depthAttachment.storeAction=MTLStoreActionDontCare;
    if (worldScene)
        [worldScene renderAtTime:time renderer:_worldRenderer bounds:pixels commands:commands pass:pass sceneUpdated:sceneDriven];
    else if (sceneDriven)
        [_worldRenderer renderWithViewport:pixels commandBuffer:commands passDescriptor:pass];
    else
        [_worldRenderer renderAtTime:time viewport:pixels commandBuffer:commands passDescriptor:pass];
    if (_sample) [_sample record:commands start:start];
    [commands presentDrawable:drawable];
    [commands commit];
}}
@end
#endif
