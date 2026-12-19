#import "AppDelegate.h"
#import "LCStreetRow.h"
#import "LCBuilding.h"
#import "LCBuildingSpec.h"
#import "LCMeshBuilder.h"
#import "LCTextureCatalog.h"
#import "LCPalette.h"
#import "LCMath.h"
#import <ImageIO/ImageIO.h>

@interface LCBuildingGenerator : NSObject
+ (nullable SCNNode *)nodeForDistrictWidth:(float)width
                                    floors:(NSInteger)floors
                                    height:(float)height
                                     style:(NSString *)style
                                       use:(NSString *)use
                                      seed:(uint32_t)seed
                                      side:(BOOL)side
                                   caption:(NSString * _Nullable __autoreleasing * _Nullable)caption;
@end

@class AppDelegate;

@interface LCView : SCNView
@property (nonatomic, weak) AppDelegate *owner;
@end

@implementation LCView
- (BOOL)acceptsFirstResponder { return YES; }
- (void)keyDown:(NSEvent *)event {
    unsigned short code = event.keyCode;
    if (code == 36 || code == 76) {
        [self.owner regenerate:nil];
    } else if (code == 53) {
        [NSApp terminate:nil];
    } else {
        [super keyDown:event];
    }
}
@end

@interface AppDelegate ()
@property (nonatomic, strong) NSWindow *window;
@property (nonatomic, strong) LCView *view;
@property (nonatomic, strong) SCNScene *scene;
@property (nonatomic, strong) SCNNode *cameraNode;
@property (nonatomic, strong) LCTextureCatalog *catalog;
@property (nonatomic, strong) LCPalette *palette;
@property (nonatomic, strong) LCStreetRow *row;
@property (nonatomic, strong) NSTextField *hintLabel;
@property (nonatomic, strong) NSTextField *summaryLabel;
@property (nonatomic, assign) NSTimeInterval lastRegen;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    [self installMenu];

    NSString *dir = [self resolveTextures];
    self.catalog = [LCTextureCatalog catalogFromDirectory:dir ?: @""];
    self.palette = [[LCPalette alloc] init];
    [self.palette loadSurfacesFromDirectory:dir];
    NSLog(@"%@", [self.catalog summary]);
    if (dir) {
        NSLog(@"textures %@", dir);
    }

    self.scene = [SCNScene scene];
    self.scene.background.contents = [self.palette skyImage];
    self.scene.fogStartDistance = 55;
    self.scene.fogEndDistance = 160;
    self.scene.fogColor = [LCPalette fogColor];
    [self addLights];

    self.cameraNode = [SCNNode node];
    self.cameraNode.name = @"camera";
    self.cameraNode.camera = [SCNCamera camera];
    self.cameraNode.camera.fieldOfView = 44;
    self.cameraNode.camera.zNear = 0.15;
    self.cameraNode.camera.zFar = 600;
    self.cameraNode.camera.wantsHDR = NO;
    self.cameraNode.camera.wantsExposureAdaptation = NO;
    self.cameraNode.camera.bloomIntensity = 0;
    [self.scene.rootNode addChildNode:self.cameraNode];

    NSRect frame = NSMakeRect(0, 0, 1440, 900);
    self.window = [[NSWindow alloc] initWithContentRect:frame
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable
                                                backing:NSBackingStoreBuffered
                                                  defer:NO];
    self.window.title = @"Liberty Row";
    self.window.minSize = NSMakeSize(960, 600);
    self.window.delegate = self;
    self.window.backgroundColor = [LCPalette horizon];

    self.view = [[LCView alloc] initWithFrame:frame];
    self.view.owner = self;
    self.view.scene = self.scene;
    self.view.pointOfView = self.cameraNode;
    self.view.allowsCameraControl = YES;
    self.view.antialiasingMode = SCNAntialiasingModeMultisampling4X;
    self.view.backgroundColor = [LCPalette horizon];
    self.view.translatesAutoresizingMaskIntoConstraints = NO;
    SCNCameraController *orbit = self.view.defaultCameraController;
    orbit.interactionMode = SCNInteractionModeOrbitTurntable;
    orbit.inertiaEnabled = YES;
    orbit.automaticTarget = NO;
    orbit.minimumVerticalAngle = -12;
    orbit.maximumVerticalAngle = 78;
    self.window.contentView = self.view;
    [self installHUD];

    if (self.catalog.count == 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"No facade textures";
        alert.informativeText = @"Expected the bundled facades/manifest.json, or pass --textures.";
        [alert runModal];
    }

    if (self.districtDemo) {
        [self generateDistrictWithSeed:self.launchSeed];
    } else if (self.pluginDemo) {
        [self generatePlugin];
    } else {
        [self generateWithSeed:self.launchSeed];
    }
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.view];
    [NSApp activate];

    if (self.snapshotPath.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [self captureSnapshot];
        });
    }
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    (void)notification;
    [self.window makeFirstResponder:self.view];
}

- (void)installMenu {
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    [bar addItem:appItem];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Liberty Row"];
    [appMenu addItemWithTitle:@"About Liberty Row" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit Liberty Row" action:@selector(terminate:) keyEquivalent:@"q"];
    [appMenu addItem:quit];
    appItem.submenu = appMenu;

    NSMenuItem *rowItem = [[NSMenuItem alloc] init];
    [bar addItem:rowItem];
    NSMenu *rowMenu = [[NSMenu alloc] initWithTitle:@"Row"];
    NSMenuItem *newer = [[NSMenuItem alloc] initWithTitle:@"New Row" action:@selector(regenerate:) keyEquivalent:@"\r"];
    newer.target = self;
    [rowMenu addItem:newer];
    rowItem.submenu = rowMenu;
    [NSApp setMainMenu:bar];
}

- (void)installHUD {
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.wantsLayer = YES;
    bar.layer.backgroundColor = [[NSColor colorWithCalibratedWhite:0.02 alpha:0.58] CGColor];
    bar.layer.cornerRadius = 8;
    // Clicks fall through to the scene view.
    bar.alphaValue = 1;

    self.hintLabel = [NSTextField labelWithString:@"ENTER  new row"];
    self.hintLabel.font = [NSFont monospacedSystemFontOfSize:13 weight:NSFontWeightSemibold];
    self.hintLabel.textColor = [NSColor colorWithCalibratedWhite:0.96 alpha:1];
    self.hintLabel.translatesAutoresizingMaskIntoConstraints = NO;

    self.summaryLabel = [NSTextField labelWithString:@""];
    self.summaryLabel.font = [NSFont monospacedSystemFontOfSize:12 weight:NSFontWeightRegular];
    self.summaryLabel.textColor = [NSColor colorWithCalibratedWhite:0.78 alpha:1];
    self.summaryLabel.translatesAutoresizingMaskIntoConstraints = NO;

    [bar addSubview:self.hintLabel];
    [bar addSubview:self.summaryLabel];
    [self.view addSubview:bar];
    [NSLayoutConstraint activateConstraints:@[
        [bar.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:14],
        [bar.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor constant:-14],
        [self.hintLabel.leadingAnchor constraintEqualToAnchor:bar.leadingAnchor constant:12],
        [self.hintLabel.trailingAnchor constraintEqualToAnchor:bar.trailingAnchor constant:-12],
        [self.hintLabel.topAnchor constraintEqualToAnchor:bar.topAnchor constant:8],
        [self.summaryLabel.leadingAnchor constraintEqualToAnchor:self.hintLabel.leadingAnchor],
        [self.summaryLabel.trailingAnchor constraintEqualToAnchor:self.hintLabel.trailingAnchor],
        [self.summaryLabel.topAnchor constraintEqualToAnchor:self.hintLabel.bottomAnchor constant:3],
        [self.summaryLabel.bottomAnchor constraintEqualToAnchor:bar.bottomAnchor constant:-8],
    ]];
}

- (void)addLights {
    SCNNode *ambient = [SCNNode node];
    ambient.light = [SCNLight light];
    ambient.light.type = SCNLightTypeAmbient;
    ambient.light.color = [NSColor colorWithCalibratedRed:0.64 green:0.68 blue:0.72 alpha:1];
    ambient.light.intensity = 560;
    [self.scene.rootNode addChildNode:ambient];

    SCNNode *sun = [SCNNode node];
    sun.light = [SCNLight light];
    sun.light.type = SCNLightTypeDirectional;
    sun.light.color = [NSColor colorWithCalibratedRed:1.0 green:0.97 blue:0.90 alpha:1];
    sun.light.intensity = 860;
    sun.light.castsShadow = YES;
    sun.light.shadowMode = SCNShadowModeDeferred;
    sun.light.shadowSampleCount = 8;
    sun.light.shadowRadius = 3.5;
    sun.light.shadowBias = 1.6;
    sun.light.shadowColor = [NSColor colorWithCalibratedWhite:0 alpha:0.38];
    sun.light.shadowMapSize = CGSizeMake(2048, 2048);
    sun.light.automaticallyAdjustsShadowProjection = YES;
    sun.position = lc_v(-18, 40, 28);
    [sun lookAt:lc_v(0, 8, -4)];
    [self.scene.rootNode addChildNode:sun];

    SCNNode *fill = [SCNNode node];
    fill.light = [SCNLight light];
    fill.light.type = SCNLightTypeDirectional;
    fill.light.color = [NSColor colorWithCalibratedRed:0.70 green:0.76 blue:0.84 alpha:1];
    fill.light.intensity = 260;
    fill.light.castsShadow = NO;
    fill.position = lc_v(24, 14, 22);
    [fill lookAt:lc_v(0, 6, -2)];
    [self.scene.rootNode addChildNode:fill];
}

- (NSString *)resolveTextures {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSMutableArray<NSString *> *candidates = [NSMutableArray array];
    if (self.texturesPath.length) {
        [candidates addObject:self.texturesPath];
    }
    NSString *resources = [NSBundle mainBundle].resourcePath;
    if (resources) {
        [candidates addObject:[resources stringByAppendingPathComponent:@"facades"]];
    }
    for (NSString *path in candidates) {
        BOOL directory = NO;
        if (path.length && [fm fileExistsAtPath:path isDirectory:&directory] && directory) {
            return path;
        }
    }
    return nil;
}

- (IBAction)regenerate:(id)sender {
    (void)sender;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.lastRegen < 0.2) {
        return;
    }
    self.lastRegen = now;
    if (self.districtDemo) {
        [self generateDistrictWithSeed:arc4random()];
    } else {
        [self generateWithSeed:arc4random()];
    }
}

- (void)generatePlugin {
    [[self.scene.rootNode childNodeWithName:@"plugin" recursively:NO] removeFromParentNode];
    LCBuildingSpec *spec = [LCBuildingSpec spec];
    spec.facade = @"facade_windows";
    spec.shop = @"shop_river";
    spec.side = @"wall_stone";
    spec.floors = 5;
    spec.width = 14.f;
    spec.depth = 11.f;
    spec.seed = 7;
    spec.hasGarage = YES;
    spec.garageX = 4.2f;
    spec.marquees = nil;
    spec.doors = nil;
    LCBuilding *building = [LCBuilding buildingWithSpec:spec
                                               catalog:self.catalog
                                               palette:self.palette];
    [building setGarageOpen:0.42f];

    SCNNode *root = [SCNNode node];
    root.name = @"plugin";
    [root addChildNode:building.node];

    LCMeshBuilder *mesh = [[LCMeshBuilder alloc] init];
    NSInteger walk = [mesh addMaterial:self.palette.sidewalk];
    NSInteger earth = [mesh addMaterial:self.palette.earth];
    NSInteger curb = [mesh addMaterial:self.palette.curb];
    [mesh addFace:LCFaceTop minX:-80 maxX:80 minY:-0.16f maxY:-0.16f minZ:-40 maxZ:80
           tilesU:40 tilesV:30 material:earth invertU:NO mirrorOdd:NO];
    [mesh addFace:LCFaceTop minX:-18 maxX:18 minY:0 maxY:0 minZ:-16 maxZ:4.7f
           tilesU:18 tilesV:10 material:walk invertU:NO mirrorOdd:NO];
    [mesh addBoxMin:lc_v(-18, -0.16f, 4.55f) max:lc_v(18, -0.06f, 5.2f) material:curb];
    [root addChildNode:[SCNNode nodeWithGeometry:[mesh geometry]]];
    [self.scene.rootNode addChildNode:root];

    float yaw = 0.52f;
    // Fit the near corner and parapet even on a tall spec.
    float dist = building.crown / (2 * tanf(22 * M_PI / 180.f)) + building.width * 0.4f;
    self.cameraNode.position = lc_v(sinf(yaw) * dist, 4.6f, cosf(yaw) * dist);
    [self.cameraNode lookAt:lc_v(0, building.crown * 0.49f, -2)];
    self.window.title = @"Liberty Row — plugin";
    self.hintLabel.stringValue = @"plugin spec    shutter 0.42";
    self.summaryLabel.stringValue = building.debugLine.length ? building.debugLine : building.blurb;
}

- (void)generateDistrictWithSeed:(uint32_t)seed {
    if (seed == 0) {
        seed = 1;
    }
    [[self.scene.rootNode childNodeWithName:@"district" recursively:NO] removeFromParentNode];
    [[self.scene.rootNode childNodeWithName:@"ground" recursively:NO] removeFromParentNode];
    float width = self.districtWidth > 2 ? self.districtWidth : 39;
    int floors = self.districtFloors > 1 ? self.districtFloors : 9;
    float height = self.districtHeight > 1 ? self.districtHeight : floors * 3.45f;
    NSString *style = self.districtStyle.length ? self.districtStyle : @"modern";
    NSString *use = self.districtUse.length ? self.districtUse : @"hotel";
    NSString *caption = nil;
    SCNNode *building = [LCBuildingGenerator nodeForDistrictWidth:width
                                                          floors:floors
                                                          height:height
                                                           style:style
                                                             use:use
                                                            seed:seed
                                                            side:self.districtSide
                                                         caption:&caption];
    if (!building) {
        self.hintLabel.stringValue = @"district plan failed";
        self.summaryLabel.stringValue = @"";
        return;
    }
    [self.scene.rootNode addChildNode:building];

    LCMeshBuilder *mesh = [[LCMeshBuilder alloc] init];
    NSInteger walk = [mesh addMaterial:self.palette.sidewalk];
    [mesh addFace:LCFaceTop minX:-6 maxX:width + 6 minY:0 maxY:0 minZ:-28 maxZ:-0.15f
           tilesU:MAX(4, width / 4) tilesV:6 material:walk invertU:NO mirrorOdd:NO];
    SCNNode *ground = [SCNNode nodeWithGeometry:[mesh geometry]];
    ground.name = @"ground";
    [self.scene.rootNode addChildNode:ground];

    self.scene.fogStartDistance = 180;
    self.scene.fogEndDistance = 420;
    float dist = MAX(width, height) * 0.72f;
    SCNVector3 look = lc_v(width * 0.5f, height * 0.62f, 0);
    self.cameraNode.position = lc_v(width * 0.42f, 1.7f + height * 0.22f, -dist);
    [self.cameraNode lookAt:look];
    self.view.defaultCameraController.pointOfView = self.cameraNode;
    self.view.defaultCameraController.target = look;
    NSString *face = self.districtSide ? @"return" : @"front";
    self.window.title = [NSString stringWithFormat:@"Liberty Row — %@ %.0fm %d", face, width, floors];
    self.hintLabel.stringValue = [NSString stringWithFormat:@"ENTER  new seed      %@ %@      seed %u", style, use, seed];
    self.summaryLabel.stringValue = caption ?: @"";
    NSLog(@"district %@ %@ %.1fm %d floors seed %u %@", face, style, width, floors, seed, caption ?: @"");
}

- (void)generateWithSeed:(uint32_t)seed {
    if (seed == 0) {
        seed = arc4random();
    }
    if (seed == 0) {
        seed = 1;
    }
    [self.row.root removeFromParentNode];
    self.row = [LCStreetRow rowWithSeed:seed catalog:self.catalog palette:self.palette];
    [self.scene.rootNode addChildNode:self.row.root];
    CGFloat aspect = 1.6;
    if (self.view.bounds.size.height > 1) {
        aspect = self.view.bounds.size.width / self.view.bounds.size.height;
    }
    [self.row placeCamera:self.cameraNode aspect:aspect];
    self.view.defaultCameraController.pointOfView = self.cameraNode;
    self.view.defaultCameraController.target = self.row.lookTarget;
    self.hintLabel.stringValue = [NSString stringWithFormat:@"ENTER  new row      drag orbit      scroll zoom      seed %u",
                                                            self.row.seed];
    self.summaryLabel.stringValue = self.row.summary;
    self.window.title = [NSString stringWithFormat:@"Liberty Row — %u", self.row.seed];
}

- (void)captureSnapshot {
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:nil options:nil];
    renderer.scene = self.scene;
    renderer.pointOfView = self.cameraNode;
    NSSize size = NSMakeSize(1440, 900);
    (void)[renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSImage *image = [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
    if ([self savePNG:image to:self.snapshotPath]) {
        NSLog(@"snapshot %@", self.snapshotPath);
    } else {
        NSLog(@"snapshot failed");
    }
    if (self.exitAfterSnapshot) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            [NSApp terminate:nil];
        });
    }
}

- (BOOL)savePNG:(NSImage *)image to:(NSString *)path {
    if (!image || path.length == 0) {
        return NO;
    }
    CGImageRef cg = [image CGImageForProposedRect:NULL context:nil hints:nil];
    if (!cg) {
        return NO;
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    CGImageDestinationRef dest = CGImageDestinationCreateWithURL((__bridge CFURLRef)url, CFSTR("public.png"), 1, NULL);
    if (!dest) {
        return NO;
    }
    CGImageDestinationAddImage(dest, cg, nil);
    BOOL ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    return ok;
}

@end
