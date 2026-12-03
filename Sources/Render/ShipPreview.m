#import <TargetConditionals.h>
#if !TARGET_OS_IOS
#import "Render.h"
#import "Shared.h"
#import "Common.h"
#import <Cocoa/Cocoa.h>
#import <SceneKit/SceneKit.h>

// A window with one ship in the studio scene, for checking a definition's
// attachment points against its mesh: the exhaust runs through idle, full
// throttle and boost, the guns fire in turn and the camera circles.
//
//   KestrelFrontier --preview-ship <ship> [game]
//   Add +set r_previewMap <local.scn> for a one-plane flyover of an external map.
//   M shows the points (green guns, orange nozzles, white cockpit eye),
//   Space holds the camera, Q quits.

#define PREVIEW_BOLTS 32
static const double kThrottleCycle = 12;      // seconds through idle, climb, full, boost, idle
static const float kBoltSlowdown = 0.12f;     // a fraction of the gun's speed, so a shot can be followed

typedef struct {
    double born, life;
    simd_float3 origin, velocity;
    BOOL live;
} PreviewBolt;

static RefCamera LookAt(simd_float3 eye, simd_float3 target) {
    simd_float3 back = simd_normalize(eye - target);
    simd_float3 right = simd_normalize(simd_cross(simd_make_float3(0, 1, 0), back));
    simd_float3 up = simd_cross(back, right);
    return (RefCamera){ .origin = eye, .orientation = simd_quaternion(simd_matrix(right, up, back)), .focus = target };
}

static SCNNode *PointMarker(simd_float3 at, NSColor *color, CGFloat radius) {
    SCNSphere *sphere = [SCNSphere sphereWithRadius:radius];
    sphere.firstMaterial.lightingModelName = SCNLightingModelConstant;
    sphere.firstMaterial.diffuse.contents = color;
    sphere.firstMaterial.readsFromDepthBuffer = NO;
    SCNNode *n = [SCNNode nodeWithGeometry:sphere];
    n.simdPosition = at;
    n.renderingOrder = 200;
    return n;
}

@interface PreviewView : SCNView
@property (nonatomic, copy) void (^onKey)(unichar key);
@end

@implementation PreviewView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    if (_onKey && event.characters.length) _onKey([event.characters characterAtIndex:0]);
}
@end

@interface ShipPreview () <NSApplicationDelegate, SCNSceneRendererDelegate>
@end

@implementation ShipPreview {
    NSString *_ship;
    const ShipDef *_def;
    NSWindow *_window;
    PreviewView *_view;
    SceneKitRefresh *_refresh;
    SCNScene *_referenceMap;
    SCNNode *_referenceCamera;
    RefModel _model;
    SCNNode *_markers;
    double _start, _last, _lastShot, _angle;
    int _gun;
    PreviewBolt _bolts[PREVIEW_BOLTS];
    BOOL _holding;
    double _flyoverTime;
}

+ (int)runWithShip:(NSString *)ship game:(NSString *)game {
    if (game.length) FSSetGame(game);
    const ShipDef *def = ShipDefNamed(ship);
    if (!def) {
        fprintf(stderr, "No ship '%s' in %s; ships: %s\n", ship.UTF8String, FSGame().UTF8String,
                [ShipDefNames() componentsJoinedByString:@", "].UTF8String);
        return 2;
    }
    ShipPreview *preview = [ShipPreview new];
    preview->_ship = [ship copy];
    preview->_def = def;
    NSString *map = [Cvar get:@"r_previewMap" defaultValue:@"" flags:0
                         help:@"External SceneKit map for the single-aircraft preview"].string;
    if (map.length) {
        NSURL *url = [NSURL fileURLWithPath:[map stringByExpandingTildeInPath]];
        NSError *error = nil;
        preview->_referenceMap = [SCNScene sceneWithURL:url options:nil error:&error];
        if (!preview->_referenceMap) {
            fprintf(stderr, "Cannot open preview map: %s\n", error.localizedDescription.UTF8String ?: url.fileSystemRepresentation);
            return 2;
        }
    }
    NSApplication *app = NSApplication.sharedApplication;
    app.activationPolicy = NSApplicationActivationPolicyRegular;
    app.delegate = preview;
    [app run];
    return 0;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
    _referenceCamera = [_referenceMap.rootNode childNodeWithName:@"ReferenceCamera" recursively:NO];
    NSRect frame = NSMakeRect(0, 0, _referenceCamera.camera ? 960 : 1280, 720);
    _window = [[NSWindow alloc] initWithContentRect:frame
                                          styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable
                                            backing:NSBackingStoreBuffered defer:NO];
    _window.title = [NSString stringWithFormat:@"%@ (%s, %@)  M points, Space hold, Q quit",
                     L10nExpand(@(_def->displayName)), _def->mesh, FSGame()];
    [_window center];
    _view = [[PreviewView alloc] initWithFrame:frame options:@{ SCNPreferredRenderingAPIKey : @(SCNRenderingAPIMetal) }];
    _view.antialiasingMode = SCNAntialiasingModeNone;
    _view.backgroundColor = NSColor.blackColor;
    _window.contentView = _view;

    _refresh = [[SceneKitRefresh alloc] initWithRenderer:_view size:frame.size];
    [_refresh buildStudio];
    _view.scene = _refresh.scene;
    _view.pointOfView = _refresh.cameraNode;
    _model = [_refresh registerModel:[@"ship:" stringByAppendingString:_ship]];
    [_refresh upload:nil];
    [_refresh endRegistration];
    if (_referenceMap) {
        _window.title = [NSString stringWithFormat:@"%@  •  Space hold, Q quit", L10nExpand(@(_def->displayName))];
        id background = _referenceMap.background.contents;
        if ([background isKindOfClass:NSData.class]) background = [[NSImage alloc] initWithData:background];
        _view.scene.background.contents = background ?:
            [NSColor colorWithRed:0.66 green:0.75 blue:0.83 alpha:1];
        _view.scene.fogColor = _referenceMap.fogColor;
        _view.scene.fogStartDistance = _referenceMap.fogStartDistance;
        _view.scene.fogEndDistance = _referenceMap.fogEndDistance;
        _view.scene.fogDensityExponent = _referenceMap.fogDensityExponent;
        if (_referenceCamera.camera) {
            _refresh.cameraNode.camera.fieldOfView = _referenceCamera.camera.fieldOfView;
            _refresh.cameraNode.camera.zFar = _referenceCamera.camera.zFar;
        }
        _view.technique = nil;
        [_view.scene.rootNode addChildNode:[_referenceMap.rootNode clone]];
    } else {
        [self buildMarkers];
    }

    __weak ShipPreview *weak = self;
    _view.onKey = ^(unichar key) {
        ShipPreview *self = weak;
        if (!self) return;
        if (key == 'm' || key == 'M') self->_markers.hidden = !self->_markers.hidden;
        else if (key == ' ') self->_holding = !self->_holding;
        else if (key == 'q' || key == 'Q' || key == 27) [NSApp terminate:nil];
    };
    _view.delegate = self;
    _view.playing = YES;
    _view.loops = YES;
    _view.rendersContinuously = YES;
    _angle = 0.6;
    [_window makeFirstResponder:_view];
    [_window makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

// The definition's points in ship space, over the hull.
- (void)buildMarkers {
    _markers = [SCNNode node];
    _markers.hidden = YES;
    for (int i = 0; i < _def->gunCount; i++)
        [_markers addChildNode:PointMarker(_def->guns[i], NSColor.greenColor, 0.14)];
    for (int i = 0; i < _def->nozzleCount; i++)
        [_markers addChildNode:PointMarker(simd_make_float3(_def->nozzles[i]), NSColor.orangeColor, 0.14)];
    [_markers addChildNode:PointMarker(_def->cockpitEye, NSColor.whiteColor, 0.12)];
    [_refresh.scene.rootNode addChildNode:_markers];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app { return YES; }

- (void)drawReferenceFlyover:(float)dt {
    if (!_holding) _flyoverTime += dt;
    simd_float3 position, forward;
    RefCamera camera;
    if (_referenceCamera.camera) {
        simd_float3 aim = simd_act(_referenceCamera.simdOrientation, simd_make_float3(0, 0, -1));
        forward = simd_normalize(aim * simd_make_float3(1, 0, 1));
        simd_float3 eye = _referenceCamera.simdPosition + forward * (float)fmod(_flyoverTime * 10, 160);
        position = eye + aim * 29 - simd_make_float3(0, 2, 0);
        camera = LookAt(eye, eye + aim);
    } else {
        float angle = (float)fmod(_flyoverTime * 0.045, 2 * M_PI);
        position = simd_make_float3(sinf(angle) * 950.0f, 115.0f, cosf(angle) * 950.0f);
        forward = simd_make_float3(cosf(angle), 0.0f, -sinf(angle));
        simd_float3 eye = position - forward * 29.0f + simd_make_float3(0, 9.0f, 0);
        camera = LookAt(eye, position + forward * 28.0f - simd_make_float3(0, 7.0f, 0));
    }
    RefEntity ship = { .key = 1, .kind = EntityFighter, .model = _model, .origin = position,
                       .orientation = LookAt(position, position + forward).orientation, .throttle = 0.67f, .hull = 1 };
    [_refresh addEntity:&ship];
    [_refresh setCamera:camera];
    if (_view.technique) _view.technique = nil;
    [_refresh endFrame];
}

- (void)renderer:(id<SCNSceneRenderer>)renderer updateAtTime:(NSTimeInterval)time {
    if (!_start) _start = _last = time;
    double t = time - _start;
    float dt = (float)MIN(0.1, time - _last);
    _last = time;
    [_refresh beginFrame:time];
    if (_referenceMap) { [self drawReferenceFlyover:dt]; return; }

    // Idle, a climb to full throttle, a burst of boost, back to idle.
    double u = fmod(t, kThrottleCycle) / kThrottleCycle;
    float throttle = u < 0.15 ? 0 : u < 0.55 ? (float)((u - 0.15) / 0.4) : u < 0.85 ? 1 : 0.1f;
    RefEntity ship = { .key = 1, .kind = EntityFighter, .model = _model, .orientation = simd_quaternion(0.0f, simd_make_float3(0, 1, 0)),
                       .throttle = throttle, .boost = u >= 0.7 && u < 0.85, .hull = 1 };
    [_refresh addEntity:&ship];

    // Each gun in turn, at the definition's cadence, the shot slowed so the eye can follow it.
    if (_def->gunCount && t - _lastShot >= MAX(0.1f, _def->gun.interval)) {
        _lastShot = t;
        simd_float3 gun = _def->guns[_gun++ % _def->gunCount];
        for (int i = 0; i < PREVIEW_BOLTS; i++) {
            if (_bolts[i].live) continue;
            _bolts[i] = (PreviewBolt){ .born = t, .life = _def->gun.life, .origin = gun,
                                       .velocity = simd_make_float3(0, 0, -_def->gun.speed * kBoltSlowdown), .live = YES };
            [_refresh showBolt:i at:gun velocity:_bolts[i].velocity friendly:YES ion:NO];
            [_refresh muzzleFlashOn:1 local:gun friendly:YES];
            break;
        }
    }
    for (int i = 0; i < PREVIEW_BOLTS; i++) {
        if (!_bolts[i].live) continue;
        double age = t - _bolts[i].born;
        if (age > _bolts[i].life) { _bolts[i].live = NO; [_refresh hideBolt:i]; continue; }
        [_refresh moveBolt:i to:_bolts[i].origin + _bolts[i].velocity * (float)age];
    }

    if (!_holding) _angle += dt * 0.25;
    float radius = MAX(10, _def->radius * 4.5f);
    simd_float3 eye = simd_make_float3(sinf((float)_angle) * radius, radius * 0.3f, cosf((float)_angle) * radius);
    [_refresh setCamera:LookAt(eye, simd_make_float3(0, 0, -_def->radius * 0.3f))];
    [_refresh endFrame];
}

@end
#endif
