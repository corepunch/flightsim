#import "AppDelegate.h"
#import "LCStudioPanel.h"
#import "LCStreetRow.h"
#import "LCBuilding.h"
#import "LCBuildingSpec.h"
#import "LCMeshBuilder.h"
#import "LCTextureCatalog.h"
#import "LCPalette.h"
#import "LCMath.h"
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <math.h>

static NSString *const kNewSeedItem = @"newSeed";
static NSString *const kFrameItem = @"frame";
static NSString *const kPresentationItem = @"presentation";
static NSString *const kExportItem = @"export";

// Neighbors keep the surveyed storey. The subject's storey is the inspector's,
// so dragging it does not rebuild the rest of the row.
static const float kNeighborStorey = 3.45f;
static const float kNeighborWidths[] = {11.f, 13.f, 15.f, 18.f, 21.f, 24.f, 28.f};
static const int kNeighborFloors[] = {4, 5, 6, 7, 8, 9, 12};

static uint32_t LCStudioMix(uint32_t seed, int salt) {
    uint32_t x = seed ^ ((uint32_t)salt * 0x9E3779B9u);
    x ^= x >> 16;
    x *= 0x7feb352du;
    x ^= x >> 15;
    x *= 0x846ca68bu;
    x ^= x >> 16;
    return x == 0 ? 1u : x;
}

static int LCGroundTiles(float span) {
    int n = (int)lroundf(span / 4.f);
    return n < 4 ? 4 : n;
}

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

@interface LCHeldLot : NSObject
@property (nonatomic, strong, nullable) SCNNode *node;
@property (nonatomic, assign) float width;
@property (nonatomic, assign) float height;
@property (nonatomic, copy, nullable) NSString *caption;
@end

@implementation LCHeldLot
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

@interface AppDelegate () <NSToolbarDelegate, NSMenuItemValidation, LCStudioPanelDelegate>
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
@property (nonatomic, strong) LCStudioPanel *panel;
@property (nonatomic, strong) NSSegmentedControl *presentationControl;
@property (nonatomic, strong) NSTimer *studioTimer;
@property (nonatomic, assign) BOOL frameStudio;
@property (nonatomic, strong) NSMutableDictionary<NSString *, LCHeldLot *> *lots;
@property (nonatomic, strong) NSArray<SCNNode *> *lights;
@property (nonatomic, assign) float studioSpan;
@property (nonatomic, assign) float studioTall;
@property (nonatomic, assign) float studioDepth;
@property (nonatomic, assign) float studioSubjectHeight;
@end

@implementation AppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    (void)notification;
    if (self.pluginDemo) {
        [self installPluginMenu];
    } else {
        [self installStudioMenu];
    }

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
    self.cameraNode.camera.zFar = 4000;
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
    self.window.title = self.pluginDemo ? @"Liberty Row" : @"Buildings";
    self.window.delegate = self;
    self.window.tabbingMode = NSWindowTabbingModeDisallowed;

    self.view = [[LCView alloc] initWithFrame:frame];
    self.view.owner = self;
    self.view.scene = self.scene;
    self.view.pointOfView = self.cameraNode;
    self.view.allowsCameraControl = YES;
    self.view.antialiasingMode = SCNAntialiasingModeMultisampling4X;
    self.view.backgroundColor = [LCPalette horizon];
    SCNCameraController *orbit = self.view.defaultCameraController;
    orbit.interactionMode = SCNInteractionModeOrbitTurntable;
    orbit.inertiaEnabled = YES;
    orbit.automaticTarget = NO;
    orbit.minimumVerticalAngle = -12;
    orbit.maximumVerticalAngle = 78;
    orbit.pointOfView = self.cameraNode;

    if (self.catalog.count == 0) {
        NSAlert *alert = [[NSAlert alloc] init];
        alert.messageText = @"No facade textures";
        alert.informativeText = @"Expected the bundled facades/manifest.json, or pass --textures.";
        [alert runModal];
    }

    if (self.pluginDemo) {
        self.window.minSize = NSMakeSize(960, 600);
        self.window.backgroundColor = [LCPalette horizon];
        self.view.translatesAutoresizingMaskIntoConstraints = NO;
        self.window.contentView = self.view;
        [self installHUD];
        [self generatePlugin];
    } else {
        self.window.contentMinSize = NSMakeSize(1100, 700);
        self.window.toolbarStyle = NSWindowToolbarStyleUnified;
        self.window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleLine;
        [self installStudio];
        self.frameStudio = YES;
        [self rebuildStudio];
    }
    [self.window center];
    [self.window makeKeyAndOrderFront:nil];
    [self.window makeFirstResponder:self.view];
    [NSApp activate];

    if (self.snapshotPath.length || self.modelPath.length) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (self.snapshotPath.length) {
                [self captureSnapshot];
            }
            if (self.modelPath.length) {
                [self exportModelToPath:self.modelPath tellUser:NO];
            }
            if (self.exitAfterSnapshot) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                    [NSApp terminate:nil];
                });
            }
        });
    }
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    (void)sender;
    return YES;
}

- (void)windowDidBecomeKey:(NSNotification *)notification {
    (void)notification;
    NSResponder *current = self.window.firstResponder;
    if (current == nil || current == self.window || current == self.window.contentView) {
        [self.window makeFirstResponder:self.view];
    }
}

- (void)installPluginMenu {
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    [bar addItem:appItem];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Buildings"];
    [appMenu addItemWithTitle:@"About Buildings" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    NSMenuItem *quit = [[NSMenuItem alloc] initWithTitle:@"Quit Buildings" action:@selector(terminate:) keyEquivalent:@"q"];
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

- (void)installStudioMenu {
    NSMenu *bar = [[NSMenu alloc] init];
    NSMenuItem *appItem = [[NSMenuItem alloc] init];
    [bar addItem:appItem];
    NSMenu *appMenu = [[NSMenu alloc] initWithTitle:@"Buildings"];
    [appMenu addItemWithTitle:@"About Buildings" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    [appMenu addItem:[NSMenuItem separatorItem]];
    [appMenu addItemWithTitle:@"Quit Buildings" action:@selector(terminate:) keyEquivalent:@"q"];
    appItem.submenu = appMenu;

    NSMenuItem *buildingItem = [[NSMenuItem alloc] init];
    [bar addItem:buildingItem];
    NSMenu *building = [[NSMenu alloc] initWithTitle:@"Building"];
    NSMenuItem *seed = [[NSMenuItem alloc] initWithTitle:@"New Seed" action:@selector(newSeed:) keyEquivalent:@"n"];
    seed.keyEquivalentModifierMask = NSEventModifierFlagCommand;
    seed.target = self;
    [building addItem:seed];
    NSMenuItem *frame = [[NSMenuItem alloc] initWithTitle:@"Frame" action:@selector(frameBuilding:) keyEquivalent:@""];
    frame.target = self;
    [building addItem:frame];
    [building addItem:[NSMenuItem separatorItem]];
    NSMenuItem *isolated = [[NSMenuItem alloc] initWithTitle:@"Isolated" action:@selector(showIsolated:) keyEquivalent:@""];
    isolated.target = self;
    [building addItem:isolated];
    NSMenuItem *row = [[NSMenuItem alloc] initWithTitle:@"Row" action:@selector(showRow:) keyEquivalent:@""];
    row.target = self;
    [building addItem:row];
    buildingItem.submenu = building;

    NSMenuItem *exportItem = [[NSMenuItem alloc] init];
    [bar addItem:exportItem];
    NSMenu *export = [[NSMenu alloc] initWithTitle:@"Export"];
    NSMenuItem *image = [[NSMenuItem alloc] initWithTitle:@"Export Image…" action:@selector(exportImage:) keyEquivalent:@"E"];
    image.keyEquivalentModifierMask = NSEventModifierFlagShift | NSEventModifierFlagCommand;
    image.target = self;
    [export addItem:image];
    NSMenuItem *model = [[NSMenuItem alloc] initWithTitle:@"Export Model…" action:@selector(exportModel:) keyEquivalent:@"e"];
    model.target = self;
    [export addItem:model];
    exportItem.submenu = export;
    [NSApp setMainMenu:bar];
}

- (BOOL)validateMenuItem:(NSMenuItem *)item {
    if (item.action == @selector(showIsolated:)) {
        item.state = self.panel.presentsRow ? NSControlStateValueOff : NSControlStateValueOn;
    } else if (item.action == @selector(showRow:)) {
        item.state = self.panel.presentsRow ? NSControlStateValueOn : NSControlStateValueOff;
    }
    return YES;
}

- (void)installHUD {
    NSView *bar = [[NSView alloc] initWithFrame:NSZeroRect];
    bar.translatesAutoresizingMaskIntoConstraints = NO;
    bar.wantsLayer = YES;
    bar.layer.backgroundColor = [[NSColor colorWithCalibratedWhite:0.02 alpha:0.58] CGColor];
    bar.layer.cornerRadius = 8;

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

- (void)installStudio {
    self.lots = [NSMutableDictionary dictionary];
    self.scene.fogStartDistance = 360;
    self.scene.fogEndDistance = 1100;

    float width = self.districtWidth > 2 ? self.districtWidth : (self.districtDemo ? 39.f : 18.f);
    int floors = self.districtFloors > 1 ? self.districtFloors : (self.districtDemo ? 9 : 6);
    float storey = 3.45f;
    if (self.districtHeight > 1 && floors > 0) {
        storey = self.districtHeight / (float)floors;
    }
    NSString *style = self.districtStyle.length ? self.districtStyle : @"modern";
    NSString *use = self.districtUse.length ? self.districtUse : @"hotel";
    uint32_t seed = self.launchSeed == 0 ? 1 : self.launchSeed;

    self.panel = [[LCStudioPanel alloc] initWithFrame:NSMakeRect(0, 0, 292, 700)];
    self.panel.delegate = self;
    self.panel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.panel applyStyle:style
                       use:use
                returnWall:self.districtSide
                     width:width
                    floors:floors
                    storey:storey
                      seed:seed
               presentsRow:self.rowDemo
                  rowCount:5
                       gap:1.f];

    self.view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view setContentCompressionResistancePriority:NSLayoutPriorityDefaultLow
                                         forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSView *content = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 1440, 900)];
    [content addSubview:self.view];
    [content addSubview:self.panel];
    [NSLayoutConstraint activateConstraints:@[
        [self.view.leadingAnchor constraintEqualToAnchor:content.leadingAnchor],
        [self.view.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.view.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [self.panel.leadingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [self.panel.trailingAnchor constraintEqualToAnchor:content.trailingAnchor],
        [self.panel.topAnchor constraintEqualToAnchor:content.topAnchor],
        [self.panel.bottomAnchor constraintEqualToAnchor:content.bottomAnchor],
        [self.panel.widthAnchor constraintEqualToConstant:292],
    ]];
    self.window.contentView = content;

    self.presentationControl = [NSSegmentedControl segmentedControlWithLabels:@[@"Isolated", @"Row"]
                                                                  trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                        target:self
                                                                        action:@selector(presentationChanged:)];
    self.presentationControl.segmentStyle = NSSegmentStyleRounded;
    self.presentationControl.controlSize = NSControlSizeRegular;
    self.presentationControl.selectedSegment = self.rowDemo ? 1 : 0;
    self.presentationControl.translatesAutoresizingMaskIntoConstraints = NO;
    self.presentationControl.frame = NSMakeRect(0, 0, 210, 28);
    [self.presentationControl.widthAnchor constraintEqualToConstant:210].active = YES;

    NSToolbar *toolbar = [[NSToolbar alloc] initWithIdentifier:@"BuildingsStudio"];
    toolbar.delegate = self;
    toolbar.displayMode = NSToolbarDisplayModeIconAndLabel;
    toolbar.sizeMode = NSToolbarSizeModeRegular;
    toolbar.allowsUserCustomization = NO;
    toolbar.autosavesConfiguration = NO;
    toolbar.centeredItemIdentifier = kPresentationItem;
    self.window.toolbar = toolbar;
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarAllowedItemIdentifiers:(NSToolbar *)toolbar {
    (void)toolbar;
    return @[kNewSeedItem, kFrameItem, kPresentationItem, kExportItem];
}

- (NSArray<NSToolbarItemIdentifier> *)toolbarDefaultItemIdentifiers:(NSToolbar *)toolbar {
    return [self toolbarAllowedItemIdentifiers:toolbar];
}

- (NSImage *)symbol:(NSString *)name fallback:(NSImageName)fallback description:(NSString *)description {
    NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:description];
    if (!image) {
        image = [NSImage imageNamed:fallback];
        image.accessibilityDescription = description;
    }
    return image;
}

- (nullable NSToolbarItem *)toolbar:(NSToolbar *)toolbar
              itemForItemIdentifier:(NSToolbarItemIdentifier)identifier
          willBeInsertedIntoToolbar:(BOOL)flag {
    (void)toolbar;
    (void)flag;
    if ([identifier isEqual:kPresentationItem]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
        item.view = self.presentationControl;
        item.label = @"Layout";
        item.paletteLabel = @"Layout";
        return item;
    }
    if ([identifier isEqual:kNewSeedItem]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
        item.label = @"New Seed";
        item.paletteLabel = @"New Seed";
        item.toolTip = @"Roll a new seed (Return)";
        item.image = [self symbol:@"die.face.5" fallback:NSImageNameRefreshTemplate description:@"New Seed"];
        item.target = self;
        item.action = @selector(newSeed:);
        return item;
    }
    if ([identifier isEqual:kFrameItem]) {
        NSToolbarItem *item = [[NSToolbarItem alloc] initWithItemIdentifier:identifier];
        item.label = @"Frame";
        item.paletteLabel = @"Frame";
        item.toolTip = @"Frame the building";
        item.image = [self symbol:@"viewfinder" fallback:NSImageNameQuickLookTemplate description:@"Frame"];
        item.target = self;
        item.action = @selector(frameBuilding:);
        return item;
    }
    if ([identifier isEqual:kExportItem]) {
        NSMenuToolbarItem *item = [[NSMenuToolbarItem alloc] initWithItemIdentifier:identifier];
        item.label = @"Export";
        item.paletteLabel = @"Export";
        item.toolTip = @"Export an image or a model";
        item.image = [self symbol:@"square.and.arrow.up" fallback:NSImageNameShareTemplate description:@"Export"];
        item.showsIndicator = YES;
        NSMenu *menu = [[NSMenu alloc] init];
        NSMenuItem *image = [[NSMenuItem alloc] initWithTitle:@"Export Image…" action:@selector(exportImage:) keyEquivalent:@""];
        image.target = self;
        NSMenuItem *model = [[NSMenuItem alloc] initWithTitle:@"Export Model…" action:@selector(exportModel:) keyEquivalent:@""];
        model.target = self;
        [menu addItem:image];
        [menu addItem:model];
        item.menu = menu;
        return item;
    }
    return nil;
}

- (void)addLights {
    SCNNode *ambient = [SCNNode node];
    ambient.name = @"ambient";
    ambient.light = [SCNLight light];
    ambient.light.type = SCNLightTypeAmbient;
    ambient.light.color = [NSColor colorWithCalibratedRed:0.64 green:0.68 blue:0.72 alpha:1];
    ambient.light.intensity = 560;
    [self.scene.rootNode addChildNode:ambient];

    SCNNode *sun = [SCNNode node];
    sun.name = @"sun";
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
    fill.name = @"fill";
    fill.light = [SCNLight light];
    fill.light.type = SCNLightTypeDirectional;
    fill.light.color = [NSColor colorWithCalibratedRed:0.70 green:0.76 blue:0.84 alpha:1];
    fill.light.intensity = 260;
    fill.light.castsShadow = NO;
    fill.position = lc_v(24, 14, 22);
    [fill lookAt:lc_v(0, 6, -2)];
    [self.scene.rootNode addChildNode:fill];
    self.lights = @[ambient, sun, fill];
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
    if (self.pluginDemo) {
        NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
        if (now - self.lastRegen < 0.2) {
            return;
        }
        self.lastRegen = now;
        [self generateWithSeed:arc4random()];
        return;
    }
    [self newSeed:sender];
}

- (IBAction)newSeed:(id)sender {
    (void)sender;
    NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
    if (now - self.lastRegen < 0.2) {
        return;
    }
    self.lastRegen = now;
    uint32_t seed = arc4random();
    if (seed == 0) {
        seed = 1;
    }
    [self.panel setSeedValue:seed];
    [self noteStudioEditFraming:YES];
}

- (IBAction)frameBuilding:(id)sender {
    (void)sender;
    if (self.studioTimer.isValid) {
        [self.studioTimer invalidate];
        self.frameStudio = YES;
        [self rebuildStudio];
        return;
    }
    [self placeStudioCamera];
}

- (IBAction)presentationChanged:(id)sender {
    (void)sender;
    BOOL row = self.presentationControl.selectedSegment == 1;
    if (row == self.panel.presentsRow) {
        return;
    }
    [self.panel setPresentsRow:row];
    [self noteStudioEditFraming:YES];
}

- (IBAction)showIsolated:(id)sender {
    self.presentationControl.selectedSegment = 0;
    [self presentationChanged:sender];
}

- (IBAction)showRow:(id)sender {
    self.presentationControl.selectedSegment = 1;
    [self presentationChanged:sender];
}

- (void)studioPanel:(LCStudioPanel *)panel changedWithFraming:(BOOL)frame {
    (void)panel;
    [self noteStudioEditFraming:frame];
}

- (void)noteStudioEditFraming:(BOOL)frame {
    if (frame) {
        [self.studioTimer invalidate];
        self.frameStudio = YES;
        [self rebuildStudio];
        return;
    }
    // Coalesce slider events to one rebuild about every 50 ms. Leaving the
    // timer alone lets a continuous drag update instead of waiting for mouse-up.
    if (self.studioTimer.isValid) {
        return;
    }
    self.frameStudio = NO;
    __weak AppDelegate *weakSelf = self;
    NSTimer *timer = [NSTimer timerWithTimeInterval:0.05 repeats:NO block:^(NSTimer *fired) {
        (void)fired;
        [weakSelf rebuildStudio];
    }];
    [[NSRunLoop mainRunLoop] addTimer:timer forMode:NSRunLoopCommonModes];
    self.studioTimer = timer;
}

- (void)flushStudio {
    if (self.studioTimer.isValid) {
        [self.studioTimer invalidate];
        [self rebuildStudio];
    }
}

- (LCHeldLot *)lotForKey:(NSString *)key
                   width:(float)width
                  floors:(int)floors
                  height:(float)height
                   style:(NSString *)style
                     use:(NSString *)use
                    seed:(uint32_t)seed
                    side:(BOOL)side {
    LCHeldLot *held = self.lots[key];
    if (held) {
        return held;
    }
    NSString *caption = nil;
    SCNNode *node = [LCBuildingGenerator nodeForDistrictWidth:width
                                                      floors:floors
                                                      height:height
                                                       style:style
                                                         use:use
                                                        seed:seed
                                                        side:side
                                                     caption:&caption];
    if (!node) {
        return nil;
    }
    node.name = side ? @"return" : @"front";
    held = [[LCHeldLot alloc] init];
    held.node = node;
    held.width = width;
    held.height = height;
    held.caption = caption;
    self.lots[key] = held;
    return held;
}

- (void)rebuildStudio {
    BOOL frame = self.frameStudio;
    self.frameStudio = NO;
    if (!self.panel) {
        return;
    }
    NSString *style = self.panel.styleName;
    NSString *use = self.panel.useName;
    BOOL side = self.panel.returnWall;
    float width = self.panel.widthMeters;
    int floors = self.panel.floorCount;
    float storey = self.panel.storeyHeight;
    uint32_t seed = self.panel.seedValue;
    BOOL row = self.panel.presentsRow;
    int count = row ? self.panel.rowCount : 1;
    float gap = row ? self.panel.gapMeters : 0;
    int half = count / 2;

    SCNNode *block = [SCNNode node];
    block.name = @"block";
    NSMutableSet<NSString *> *keep = [NSMutableSet set];
    float total = 0;
    float tallest = floors * storey;
    NSMutableArray<LCHeldLot *> *ordered = [NSMutableArray array];
    NSString *subjectCaption = nil;
    BOOL failed = NO;

    for (int slot = -half; slot <= half; slot++) {
        BOOL subject = slot == 0;
        float lotWidth = width;
        int lotFloors = floors;
        float lotStorey = storey;
        NSString *lotStyle = style;
        NSString *lotUse = use;
        uint32_t lotSeed = seed;
        BOOL lotSide = side;
        NSString *key = nil;
        if (subject) {
            int widthTenths = (int)lroundf(width * 10.f);
            int storeyHundredths = (int)lroundf(storey * 100.f);
            key = [NSString stringWithFormat:@"s|%@|%@|%d|%d|%d|%d|%u",
                   style, use, side ? 1 : 0, widthTenths, floors, storeyHundredths, seed];
        } else {
            // The mix depends only on the subject seed and the slot, so the
            // neighbors stay put while the center building is edited.
            uint32_t draw = LCStudioMix(seed, slot);
            NSArray<NSString *> *styles = [LCStudioPanel styleNames];
            NSArray<NSString *> *uses = [LCStudioPanel useNames];
            lotStyle = styles[draw % styles.count];
            lotUse = uses[(draw >> 8) % uses.count];
            lotWidth = kNeighborWidths[draw % 7];
            lotFloors = kNeighborFloors[(draw >> 4) % 7];
            lotStorey = kNeighborStorey;
            lotSeed = LCStudioMix(seed, slot + 1000);
            lotSide = NO;
            key = [NSString stringWithFormat:@"n|%d|%u", slot, seed];
        }
        float lotHeight = lotFloors * lotStorey;
        LCHeldLot *lot = [self lotForKey:key
                                   width:lotWidth
                                  floors:lotFloors
                                  height:lotHeight
                                   style:lotStyle
                                     use:lotUse
                                    seed:lotSeed
                                    side:lotSide];
        if (lot) {
            [keep addObject:key];
            if (lot.height > tallest) {
                tallest = lot.height;
            }
        } else {
            lot = [[LCHeldLot alloc] init];
            lot.width = lotWidth;
            lot.height = lotHeight;
            if (subject) {
                failed = YES;
            }
        }
        [ordered addObject:lot];
        if (subject) {
            subjectCaption = lot.caption;
            self.studioSubjectHeight = lotHeight;
        }
        total += lotWidth;
    }
    if (count > 1) {
        total += gap * (float)(count - 1);
    }
    float cursor = -total / 2.f;
    for (NSUInteger i = 0; i < ordered.count; i++) {
        LCHeldLot *lot = ordered[i];
        if (lot.node) {
            lot.node.position = lc_v(cursor, 0, 0);
            [block addChildNode:lot.node];
        }
        cursor += lot.width;
        if (i + 1 < ordered.count) {
            cursor += gap;
        }
    }
    for (NSString *stale in self.lots.allKeys) {
        if (![keep containsObject:stale]) {
            [self.lots removeObjectForKey:stale];
        }
    }
    SCNNode *previous = [self.scene.rootNode childNodeWithName:@"block" recursively:NO];
    [self.scene.rootNode addChildNode:block];
    [previous removeFromParentNode];

    SCNVector3 lo = SCNVector3Zero, hi = SCNVector3Zero;
    BOOL boxed = [block getBoundingBoxMin:&lo max:&hi];
    self.studioDepth = boxed ? MAX(4.f, hi.z - lo.z) : 12.f;
    LCMeshBuilder *mesh = [[LCMeshBuilder alloc] init];
    NSInteger walk = [mesh addMaterial:self.palette.sidewalk];
    NSInteger earth = [mesh addMaterial:self.palette.earth];
    float pad = row ? 8.f : 6.f;
    float apron = row ? 16.f : 12.f;
    float x0 = boxed ? lo.x - pad : -total / 2.f - pad;
    float x1 = boxed ? hi.x + pad : total / 2.f + pad;
    float z0 = boxed ? lo.z - apron : -apron;
    float z1 = boxed ? hi.z + pad : self.studioDepth + pad;
    // The lot sits a little under the walls so the roof and the sides have
    // ground when the camera comes around. The walk is the street apron.
    [mesh addFace:LCFaceTop
            minX:x0 maxX:x1 minY:-0.04f maxY:-0.04f minZ:z0 maxZ:z1
          tilesU:LCGroundTiles(x1 - x0) tilesV:LCGroundTiles(z1 - z0)
        material:earth invertU:NO mirrorOdd:NO];
    float walkFar = boxed ? MIN(lo.z + 0.15f, 0.15f) : 0.15f;
    [mesh addFace:LCFaceTop
            minX:x0 maxX:x1 minY:0 maxY:0 minZ:z0 maxZ:walkFar
          tilesU:LCGroundTiles(x1 - x0) tilesV:LCGroundTiles(walkFar - z0)
        material:walk invertU:NO mirrorOdd:NO];
    SCNNode *ground = [SCNNode nodeWithGeometry:[mesh geometry]];
    ground.name = @"ground";
    SCNNode *oldGround = [self.scene.rootNode childNodeWithName:@"ground" recursively:NO];
    [self.scene.rootNode addChildNode:ground];
    [oldGround removeFromParentNode];

    self.studioSpan = total;
    self.studioTall = tallest;
    if (failed) {
        subjectCaption = @"This building could not be generated.";
    } else if (subjectCaption.length == 0) {
        subjectCaption = @"No plates";
    }
    [self.panel setPlateCaption:subjectCaption failed:failed];
    self.window.subtitle = [NSString stringWithFormat:@"%@ · %@ · %.0f m · %d floors",
                            row ? @"Row" : @"Isolated",
                            [LCStudioPanel displayNameForKey:style],
                            width,
                            floors];
    NSLog(@"district %@ %@ %.1fm %d floors seed %u %@%@",
          side ? @"return" : @"front", style, width, floors, seed, subjectCaption,
          row ? [NSString stringWithFormat:@"  row %d", count] : @"");
    if (frame) {
        [self placeStudioCamera];
    }
}

- (void)placeStudioCamera {
    if (self.studioSpan < 1.f || self.studioSubjectHeight < 1.f) {
        return;
    }
    BOOL row = self.panel.presentsRow;
    SCNVector3 look;
    if (row) {
        float dist = MAX(self.studioSpan * 1.2f, self.studioTall * 1.7f);
        look = lc_v(0, self.studioTall * 0.38f, 0);
        // The eye stays above the aim, and a step off the center line shows
        // the end wall. A camera level with the aim and on the center line
        // looks exactly opposite its default forward, so lookAt leaves it
        // facing away from the row.
        self.cameraNode.position = lc_v(-self.studioSpan * 0.06f, self.studioTall * 0.72f, -dist);
    } else {
        // Sit above the roof and off the front corner so the default frame
        // shows the face, one side and the deck. A closer eye crops the roof.
        float reach = MAX(MAX(self.studioSpan, self.studioDepth), self.studioSubjectHeight);
        float dist = reach * 1.65f;
        look = lc_v(0, self.studioSubjectHeight * 0.42f, self.studioDepth * 0.35f);
        self.cameraNode.position = lc_v(-self.studioSpan * 0.85f,
                                        self.studioSubjectHeight * 1.25f,
                                        -dist);
    }
    [self.cameraNode lookAt:look];
    self.view.defaultCameraController.pointOfView = self.cameraNode;
    self.view.defaultCameraController.target = look;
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
    float dist = building.crown / (2 * tanf(22 * M_PI / 180.f)) + building.width * 0.4f;
    self.cameraNode.position = lc_v(sinf(yaw) * dist, 4.6f, cosf(yaw) * dist);
    [self.cameraNode lookAt:lc_v(0, building.crown * 0.49f, -2)];
    self.window.title = @"Buildings — Plugin";
    self.hintLabel.stringValue = @"plugin spec    shutter 0.42";
    self.summaryLabel.stringValue = building.debugLine.length ? building.debugLine : building.blurb;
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

- (NSImage *)renderSnapshotOfSize:(NSSize)size {
    SCNRenderer *renderer = [SCNRenderer rendererWithDevice:nil options:nil];
    renderer.scene = self.scene;
    renderer.pointOfView = self.cameraNode;
    (void)[renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeNone];
    return [renderer snapshotAtTime:0 withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
}

- (void)captureSnapshot {
    NSImage *image = [self renderSnapshotOfSize:NSMakeSize(1440, 900)];
    if ([self savePNG:image to:self.snapshotPath]) {
        NSLog(@"snapshot %@", self.snapshotPath);
    } else {
        NSLog(@"snapshot failed");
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

- (NSNumber *)decimal:(float)value places:(int)places {
    int scale = 1;
    for (int i = 0; i < places; i++) {
        scale *= 10;
    }
    int units = (int)lroundf(value * (float)scale);
    int whole = units / scale;
    int frac = abs(units % scale);
    NSString *text = [NSString stringWithFormat:@"%d.%0*d", whole, places, frac];
    return [NSDecimalNumber decimalNumberWithString:text];
}

- (NSDictionary *)exportNote {
    return @{
        @"seed": @(self.panel.seedValue),
        @"style": self.panel.styleName ?: @"",
        @"use": self.panel.useName ?: @"",
        @"width": [self decimal:self.panel.widthMeters places:1],
        @"floors": @(self.panel.floorCount),
        @"storey": [self decimal:self.panel.storeyHeight places:2],
        @"wall": self.panel.returnWall ? @"return" : @"front",
        @"presentation": self.panel.presentsRow ? @"row" : @"isolated",
        @"rowCount": @(self.panel.rowCount),
        @"gap": [self decimal:self.panel.gapMeters places:2],
    };
}

- (BOOL)writeNoteBeside:(NSURL *)url {
    NSURL *note = [[url URLByDeletingPathExtension] URLByAppendingPathExtension:@"json"];
    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:[self exportNote]
                                                   options:NSJSONWritingPrettyPrinted | NSJSONWritingSortedKeys
                                                     error:&error];
    if (!data || ![data writeToURL:note options:NSDataWritingAtomic error:&error]) {
        NSLog(@"note failed %@", error);
        return NO;
    }
    NSLog(@"note %@", note.path);
    return YES;
}

- (SCNScene *)sceneForExport {
    SCNNode *block = [self.scene.rootNode childNodeWithName:@"block" recursively:NO];
    if (block.childNodes.count == 0) {
        return nil;
    }
    SCNScene *scene = [SCNScene scene];
    [scene.rootNode addChildNode:[block clone]];
    SCNNode *ground = [self.scene.rootNode childNodeWithName:@"ground" recursively:NO];
    if (ground) {
        [scene.rootNode addChildNode:[ground clone]];
    }
    for (SCNNode *light in self.lights) {
        [scene.rootNode addChildNode:[light clone]];
    }
    return scene;
}

- (BOOL)exportModelToPath:(NSString *)path tellUser:(BOOL)tellUser {
    if (![path.pathExtension.lowercaseString isEqualToString:@"usdz"]) {
        path = [path stringByAppendingPathExtension:@"usdz"];
    }
    SCNScene *scene = [self sceneForExport];
    if (!scene) {
        if (tellUser) {
            [self presentFailure:@"This wall could not be generated." detail:nil];
        }
        NSLog(@"model failed");
        return NO;
    }
    NSURL *url = [NSURL fileURLWithPath:path];
    __block NSString *exportError = nil;
    BOOL ok = [scene writeToURL:url options:nil delegate:nil progressHandler:^(float progress, NSError *error, BOOL *stop) {
        (void)progress;
        (void)stop;
        if (error.localizedDescription.length) {
            exportError = error.localizedDescription;
        }
    }];
    if (!ok) {
        NSLog(@"model failed %@", exportError);
        if (tellUser) {
            [self presentFailure:@"The model could not be written." detail:exportError];
        }
        return NO;
    }
    NSLog(@"model %@", path);
    BOOL noted = [self writeNoteBeside:url];
    if (!noted && tellUser) {
        [self presentFailure:@"The model was written. The settings note was not." detail:nil];
    }
    return YES;
}

- (NSString *)exportBaseName {
    NSString *kind = self.panel.presentsRow ? @"row" : @"building";
    return [NSString stringWithFormat:@"%@-%@-%.0fm-%d-%u",
            kind, self.panel.styleName, self.panel.widthMeters, self.panel.floorCount, self.panel.seedValue];
}

- (NSSize)exportImageSize {
    NSSize points = self.view.bounds.size;
    CGFloat scale = self.window.backingScaleFactor;
    if (scale < 1) {
        scale = 2;
    }
    if (points.width < 2 || points.height < 2) {
        return NSMakeSize(1440, 900);
    }
    return NSMakeSize(points.width * scale, points.height * scale);
}

- (void)presentFailure:(NSString *)message detail:(NSString *)detail {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = message;
    if (detail.length) {
        alert.informativeText = detail;
    }
    [alert beginSheetModalForWindow:self.window completionHandler:nil];
}

- (IBAction)exportImage:(id)sender {
    (void)sender;
    [self flushStudio];
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[UTTypePNG];
    panel.canCreateDirectories = YES;
    panel.nameFieldStringValue = [[self exportBaseName] stringByAppendingPathExtension:@"png"];
    panel.prompt = @"Export";
    panel.title = @"Export Image";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK) {
            return;
        }
        [self flushStudio];
        NSImage *image = [self renderSnapshotOfSize:[self exportImageSize]];
        if (![self savePNG:image to:panel.URL.path]) {
            [self presentFailure:@"The image could not be written." detail:panel.URL.path];
            return;
        }
        NSLog(@"snapshot %@", panel.URL.path);
        if (![self writeNoteBeside:panel.URL]) {
            [self presentFailure:@"The image was written. The settings note was not." detail:nil];
        }
    }];
}

- (IBAction)exportModel:(id)sender {
    (void)sender;
    [self flushStudio];
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.allowedContentTypes = @[UTTypeUSDZ];
    panel.canCreateDirectories = YES;
    panel.nameFieldStringValue = [[self exportBaseName] stringByAppendingPathExtension:@"usdz"];
    panel.prompt = @"Export";
    panel.title = @"Export Model";
    [panel beginSheetModalForWindow:self.window completionHandler:^(NSModalResponse result) {
        if (result != NSModalResponseOK) {
            return;
        }
        [self flushStudio];
        [self exportModelToPath:panel.URL.path tellUser:YES];
    }];
}

@end
