#import "Viewer.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@implementation SAViewer {
    SCNNode *_camera;
    NSMutableDictionary<NSNumber *, SCNNode *> *_shown;
    NSMutableIndexSet *_keys;
    NSPoint _clickStart;
    BOOL _clickPending;
    SAInspector *_inspector;
    NSUInteger _inspectedIndex;
    float _yaw, _pitch;
    simd_float3 _location;
    NSTimeInterval _lastTime, _lastStream;
    NSTimer *_timer;
}

- (instancetype)initWithWorld:(SAWorld *)world {
    if (!(self = [super initWithFrame:NSMakeRect(0, 0, 1280, 800) options:nil])) return nil;
    _world = world;
    _shown = [NSMutableDictionary dictionary];
    _keys = [NSMutableIndexSet indexSet];
    _location = world.spawn;
    _pitch = -0.15f;
    self.scene = [SCNScene scene];
    self.scene.background.contents = [NSColor colorWithCalibratedRed:0.63 green:0.76 blue:0.88 alpha:1];
    _camera = [SCNNode node];
    _camera.camera = [SCNCamera camera];
    _camera.camera.zNear = 0.2;
    _camera.camera.zFar = 1800;
    _camera.camera.fieldOfView = 65;
    [self.scene.rootNode addChildNode:_camera];
    self.pointOfView = _camera;
    SCNNode *light = [SCNNode node];
    light.light = [SCNLight light];
    light.light.type = SCNLightTypeAmbient;
    light.light.color = [NSColor colorWithWhite:0.8 alpha:1];
    [self.scene.rootNode addChildNode:light];
    self.antialiasingMode = SCNAntialiasingModeMultisampling4X;
    self.playing = YES;
    self.rendersContinuously = YES;
    [self updateCamera];
    [self stream];
    return self;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    [_timer invalidate];
    _timer = nil;
    if (!self.window) return;
    _lastTime = NSProcessInfo.processInfo.systemUptime;
    __weak SAViewer *viewer = self;
    _timer = [NSTimer scheduledTimerWithTimeInterval:1.0 / 60 repeats:YES block:^(NSTimer *timer __unused) {
        [viewer tick];
    }];
}

// MARK: - Controls

- (BOOL)acceptsFirstResponder { return YES; }

- (BOOL)resignFirstResponder {
    [_keys removeAllIndexes];
    return [super resignFirstResponder];
}

- (void)keyDown:(NSEvent *)event {
    switch (event.keyCode) {
        case 53: [self dismissInspector]; break;
        case 48:
            if (!event.isARepeat) {
                _world.wireframe = !_world.wireframe;
                // The inspector gives highlighted parts their own material copies.
                if (_inspector) {
                    for (SCNNode *part in _shown[@(_inspectedIndex)].childNodes)
                        part.geometry.firstMaterial.fillMode = _world.wireframe ? SCNFillModeLines : SCNFillModeFill;
                }
            }
            break;
        default: [_keys addIndex:event.keyCode]; break;
    }
}

- (void)keyUp:(NSEvent *)event { [_keys removeIndex:event.keyCode]; }

- (void)flagsChanged:(NSEvent *)event {
    if (event.modifierFlags & NSEventModifierFlagShift) [_keys addIndex:56];
    else [_keys removeIndex:56];
}

- (void)mouseDown:(NSEvent *)event {
    [self.window makeFirstResponder:self];
    _clickStart = event.locationInWindow;
    _clickPending = YES;
}

- (void)mouseUp:(NSEvent *)event {
    if (!_clickPending) return;
    _clickPending = NO;
    [self inspectAtPoint:[self convertPoint:event.locationInWindow fromView:nil]];
}

- (void)mouseDragged:(NSEvent *)event {
    if (_clickPending) {
        NSPoint p = event.locationInWindow;
        if (hypot(p.x - _clickStart.x, p.y - _clickStart.y) < 3) return;
        _clickPending = NO;
    }
    _yaw += event.deltaX * 0.004f;
    _pitch = fmaxf(-1.5f, fminf(1.5f, _pitch - event.deltaY * 0.004f));
    [self updateCamera];
}

- (void)rightMouseDragged:(NSEvent *)event { [self mouseDragged:event]; }

// MARK: - Inspection

- (void)dismissInspector {
    [_inspector clearHighlight];
    [_inspector removeFromSuperview];
    _inspector = nil;
}

- (void)inspectAtPoint:(NSPoint)point {
    [self dismissInspector];
    SCNHitTestResult *hit = [self hitTest:point options:@{
        SCNHitTestBackFaceCullingKey: @NO, SCNHitTestOptionSearchMode: @(SCNHitTestSearchModeClosest)
    }].firstObject;
    SCNNode *root = hit.node.parentNode;
    if (!root) return;
    NSNumber *key = [_shown allKeysForObject:root].firstObject;
    if (!key) return;
    _inspectedIndex = key.unsignedIntegerValue;
    _inspector = [[SAInspector alloc] initWithPlacement:_world.placements[_inspectedIndex] root:root hit:hit];
    [self addSubview:_inspector];
    _inspector.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [_inspector.topAnchor constraintEqualToAnchor:self.topAnchor constant:12],
        [_inspector.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-12],
        [_inspector.widthAnchor constraintEqualToConstant:380],
        point.x > NSMidX(self.bounds) ? [_inspector.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12]
                                     : [_inspector.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-12]
    ]];
}

// MARK: - Flight and streaming

- (simd_float3)forward {
    return (simd_float3){sinf(_yaw) * cosf(_pitch), cosf(_yaw) * cosf(_pitch), sinf(_pitch)};
}

- (void)updateCamera {
    _camera.simdPosition = _location;
    [_camera simdLookAt:_location + self.forward up:(simd_float3){0, 0, 1} localFront:(simd_float3){0, 0, -1}];
}

- (void)tick {
    NSTimeInterval now = NSProcessInfo.processInfo.systemUptime;
    float dt = fmin(now - _lastTime, 0.1);
    _lastTime = now;
    simd_float3 right = {cosf(_yaw), -sinf(_yaw), 0};
    simd_float3 movement = {0, 0, 0};
    if ([_keys containsIndex:13]) movement += self.forward;
    if ([_keys containsIndex:1]) movement -= self.forward;
    if ([_keys containsIndex:2]) movement += right;
    if ([_keys containsIndex:0]) movement -= right;
    if ([_keys containsIndex:14] || [_keys containsIndex:49]) movement.z += 1;
    if ([_keys containsIndex:12]) movement.z -= 1;
    if (simd_length_squared(movement) > 0) {
        _location += simd_normalize(movement) * dt * ([_keys containsIndex:56] ? 160.f : 35.f);
        [self updateCamera];
    }
    if (now - _lastStream > 0.5) {
        [self stream];
        _lastStream = now;
    }
}

- (void)stream {
    NSArray<SAPlacement *> *items = _world.placements;
    NSMutableIndexSet *wanted = [NSMutableIndexSet indexSet];
    NSUInteger index = 0;
    for (SAPlacement *item in items) {
        simd_float3 delta = item.position - _location;
        if (delta.x * delta.x + delta.y * delta.y < 350 * 350 && fabsf(delta.z) < 400) [wanted addIndex:index];
        index++;
    }
    if (_inspector && ![wanted containsIndex:_inspectedIndex]) [self dismissInspector];
    for (NSNumber *key in _shown.allKeys) {
        if ([wanted containsIndex:key.unsignedIntegerValue]) continue;
        [_shown[key] removeFromParentNode];
        [_shown removeObjectForKey:key];
    }
    for (NSUInteger i = wanted.firstIndex; i != NSNotFound; i = [wanted indexGreaterThanIndex:i]) {
        if (_shown[@(i)]) continue;
        SAPlacement *item = items[i];
        SCNNode *node = [[_world modelForPlacement:item] clone];
        if (!node) continue;
        node.simdPosition = item.position;
        node.simdOrientation = item.rotation;
        node.simdScale = item.scale;
        [self.scene.rootNode addChildNode:node];
        _shown[@(i)] = node;
    }
    [_world trimModelsToIndexes:wanted];
    self.window.subtitle = [NSString stringWithFormat:@"%.0f, %.0f, %.0f  •  %lu objects",
                            _location.x, _location.y, _location.z, (unsigned long)_shown.count];
}

// MARK: - Screenshots

- (NSData *)capture {
    NSBitmapImageRep *bitmap = [NSBitmapImageRep imageRepWithData:self.snapshot.TIFFRepresentation];
    if (!bitmap) return nil;
    // SceneKit's snapshot omits AppKit subviews. Composite the inspector at its on-screen position.
    if (_inspector) {
        NSBitmapImageRep *overlay = [_inspector bitmapImageRepForCachingDisplayInRect:_inspector.bounds];
        NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:bitmap];
        if (overlay && context) {
            [_inspector cacheDisplayInRect:_inspector.bounds toBitmapImageRep:overlay];
            [NSGraphicsContext saveGraphicsState];
            NSGraphicsContext.currentContext = context;
            CGContextScaleCTM(context.CGContext, bitmap.pixelsWide / NSWidth(self.bounds), bitmap.pixelsHigh / NSHeight(self.bounds));
            [overlay drawInRect:_inspector.frame];
            [NSGraphicsContext restoreGraphicsState];
        }
    }
    return [bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
}

- (void)screenshot {
    NSSavePanel *panel = NSSavePanel.savePanel;
    panel.nameFieldStringValue = [_world.city stringByAppendingPathExtension:@"png"];
    panel.allowedContentTypes = @[UTTypePNG];
    if ([panel runModal] != NSModalResponseOK || !panel.URL) return;
    NSData *png = [self capture];
    NSError *error = nil;
    if (png && ![png writeToURL:panel.URL options:0 error:&error]) [[NSAlert alertWithError:error] runModal];
}
@end
