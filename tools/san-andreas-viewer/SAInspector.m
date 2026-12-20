#import "Viewer.h"

typedef NS_ENUM(NSInteger, SAUVMode) {
    SAUVModeTexture,
    SAUVModeLayout,
    SAUVModeFace,
};

@interface SAUVFace : NSObject
@property CGPoint a;
@property CGPoint b;
@property CGPoint c;
- (CGRect)bounds;
@end

@implementation SAUVFace

- (CGRect)bounds {
    CGFloat x = MIN(self.a.x, MIN(self.b.x, self.c.x));
    CGFloat y = MIN(self.a.y, MIN(self.b.y, self.c.y));
    return CGRectMake(x, y, MAX(self.a.x, MAX(self.b.x, self.c.x)) - x,
                      MAX(self.a.y, MAX(self.b.y, self.c.y)) - y);
}

@end

@interface SATextureUsage : NSObject
@property (copy) NSString *name;
@property (strong) NSImage *image;
@property (strong) NSMutableArray<SCNNode *> *parts;
@property NSInteger triangles;
@property (strong) NSMutableArray<SAUVFace *> *faces;
@property (strong) SAUVFace *picked;
@end

@implementation SATextureUsage
@end

// The model supplies packed float pairs and UInt32 triangle indices.
static BOOL SAReadUV(NSData *indices, SCNGeometrySource *source, NSUInteger offset, CGPoint *point) {
    if (offset >= indices.length / sizeof(uint32_t)) return NO;
    uint32_t index;
    memcpy(&index, (const uint8_t *)indices.bytes + offset * sizeof(index), sizeof(index));
    float uv[2];
    NSData *data = source.data;
    if (index >= source.vectorCount || index >= data.length / sizeof(uv)) return NO;
    memcpy(uv, (const uint8_t *)data.bytes + index * sizeof(uv), sizeof(uv));
    if (!isfinite(uv[0]) || !isfinite(uv[1])) return NO;
    *point = CGPointMake(uv[0], uv[1]);
    return YES;
}

// Use the rendered buffers so triangle indices match SceneKit's faceIndex.
static NSArray<SATextureUsage *> *SACollectUsage(SCNNode *root, SCNHitTestResult *hit) {
    NSMutableDictionary<NSString *, SATextureUsage *> *groups = [NSMutableDictionary dictionary];
    for (SCNNode *part in root.childNodes) {
        SCNGeometry *geometry = part.geometry;
        SCNGeometryElement *element = geometry.geometryElements.firstObject;
        SCNMaterial *material = geometry.firstMaterial;
        if (!element || !material) continue;
        NSString *name = material.name ?: @"";
        SATextureUsage *usage = groups[name];
        if (!usage) {
            usage = [SATextureUsage new];
            usage.name = name;
            id contents = material.diffuse.contents;
            if ([contents isKindOfClass:NSImage.class]) usage.image = contents;
            usage.parts = [NSMutableArray array];
            usage.faces = [NSMutableArray array];
            groups[name] = usage;
        }
        [usage.parts addObject:part];
        usage.triangles += element.primitiveCount;
        SCNGeometrySource *source = [geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticTexcoord].firstObject;
        if (!source) continue;
        NSData *indices = element.data;
        for (NSInteger face = 0; face < element.primitiveCount; face++) {
            NSUInteger offset = 3 * face;
            CGPoint a, b, c;
            if (!SAReadUV(indices, source, offset, &a) ||
                !SAReadUV(indices, source, offset + 1, &b) ||
                !SAReadUV(indices, source, offset + 2, &c)) continue;
            SAUVFace *triangle = [SAUVFace new];
            triangle.a = a;
            triangle.b = b;
            triangle.c = c;
            [usage.faces addObject:triangle];
            if (part == hit.node && hit.faceIndex == face) usage.picked = triangle;
        }
    }
    return [groups.allValues sortedArrayUsingComparator:^NSComparisonResult(SATextureUsage *a, SATextureUsage *b) {
        if (a.triangles == b.triangles) return [a.name compare:b.name];
        return a.triangles > b.triangles ? NSOrderedAscending : NSOrderedDescending;
    }];
}

@interface SAUVCanvas : NSView
- (NSString *)displayUsage:(SATextureUsage *)usage mode:(SAUVMode)mode;
@end

@implementation SAUVCanvas {
    CGImageRef _image;
    NSArray<SAUVFace *> *_faces;
    SAUVFace *_picked;
    SAUVMode _mode;
    CGRect _extent;
    CGFloat _zoom;
    CGPoint _pan;
}

- (instancetype)initWithFrame:(NSRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        _extent = CGRectNull;
        _zoom = 1;
    }
    return self;
}

- (void)dealloc {
    if (_image) CGImageRelease(_image);
}

- (void)reset {
    _zoom = 1;
    _pan = CGPointZero;
    self.needsDisplay = YES;
}

- (NSString *)displayUsage:(SATextureUsage *)usage mode:(SAUVMode)mode {
    _mode = mode;
    CGImageRef image = [usage.image CGImageForProposedRect:NULL context:nil hints:nil];
    if (image) CGImageRetain(image);
    if (_image) CGImageRelease(_image);
    _image = image;
    _picked = usage.picked;
    _faces = mode == SAUVModeFace ? (_picked ? @[_picked] : @[]) : usage.faces;
    _extent = CGRectNull;
    if (mode == SAUVModeTexture) {
        _extent = CGRectMake(0, 0, 1, 1);
    } else {
        for (SAUVFace *face in _faces) _extent = CGRectUnion(_extent, face.bounds);
    }
    [self reset];
    if (CGRectIsNull(_extent)) return @"No UV coordinates";
    return [NSString stringWithFormat:@"U %.3f … %.3f    V %.3f … %.3f",
            CGRectGetMinX(_extent), CGRectGetMaxX(_extent), CGRectGetMinY(_extent), CGRectGetMaxY(_extent)];
}

- (CGPoint)origin {
    return CGPointMake(NSMidX(self.bounds) + _pan.x, NSMidY(self.bounds) + _pan.y);
}

- (void)mouseDown:(NSEvent *)event {
    if (event.clickCount == 2) [self reset];
}

- (void)mouseDragged:(NSEvent *)event {
    _pan.x += event.deltaX;
    _pan.y -= event.deltaY;
    self.needsDisplay = YES;
}

- (void)scrollWheel:(NSEvent *)event {
    CGPoint point = [self convertPoint:event.locationInWindow fromView:nil];
    CGFloat amount = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.012 : 0.12);
    CGFloat next = MIN(128, MAX(0.5, _zoom * exp(amount)));
    CGPoint center = self.origin;
    _pan.x += (point.x - center.x) * (1 - next / _zoom);
    _pan.y += (point.y - center.y) * (1 - next / _zoom);
    _zoom = next;
    self.needsDisplay = YES;
}

- (void)drawRect:(NSRect)dirtyRect {
    [[NSColor.blackColor colorWithAlphaComponent:0.78] setFill];
    NSRectFill(self.bounds);
    CGContextRef context = NSGraphicsContext.currentContext.CGContext;
    if (CGRectIsNull(_extent) || !context) return;

    CGFloat aspect = _image ? (CGFloat)CGImageGetWidth(_image) / CGImageGetHeight(_image) : 1;
    CGFloat scale = _zoom * MIN((NSWidth(self.bounds) - 20) / MAX(0.001, _extent.size.width * aspect),
                                (NSHeight(self.bounds) - 20) / MAX(0.001, _extent.size.height));
    CGSize tile = CGSizeMake(scale * aspect, scale);
    CGPoint center = self.origin;
    CGRect extent = _extent;
    // V runs down the source image, while the AppKit canvas is Y-up.
    CGPoint (^project)(CGPoint) = ^CGPoint(CGPoint uv) {
        return CGPointMake(center.x + (uv.x - CGRectGetMidX(extent)) * tile.width,
                           center.y - (uv.y - CGRectGetMidY(extent)) * tile.height);
    };
    CGContextClipToRect(context, self.bounds);
    if (_image) {
        CGPoint start = project(CGPointMake(floor(CGRectGetMinX(extent)), ceil(CGRectGetMaxY(extent))));
        CGContextSaveGState(context);
        // Keep the true UV range centered, even when it crosses a tile boundary.
        CGFloat width = MAX(1, extent.size.width * tile.width);
        CGFloat height = MAX(1, extent.size.height * tile.height);
        CGContextClipToRect(context, CGRectMake(center.x - width / 2, center.y - height / 2, width, height));
        CGContextTranslateCTM(context, start.x, start.y);
        CGContextSetInterpolationQuality(context, tile.width > CGImageGetWidth(_image) * 2
                                         ? kCGInterpolationNone : kCGInterpolationHigh);
        CGContextDrawTiledImage(context, CGRectMake(0, 0, tile.width, tile.height), _image);
        CGContextRestoreGState(context);
    }
    if (_mode == SAUVModeTexture) return;
    void (^addFace)(SAUVFace *, CGMutablePathRef) = ^(SAUVFace *face, CGMutablePathRef path) {
        CGPoint a = project(face.a), b = project(face.b), c = project(face.c);
        CGPathMoveToPoint(path, NULL, a.x, a.y);
        CGPathAddLineToPoint(path, NULL, b.x, b.y);
        CGPathAddLineToPoint(path, NULL, c.x, c.y);
        CGPathCloseSubpath(path);
    };
    CGContextSetLineJoin(context, kCGLineJoinRound);
    if (_mode == SAUVModeLayout) {
        CGMutablePathRef outline = CGPathCreateMutable();
        for (SAUVFace *face in _faces) addFace(face, outline);
        CGContextSetStrokeColorWithColor(context, [NSColor.systemCyanColor colorWithAlphaComponent:0.87].CGColor);
        CGContextSetLineWidth(context, 0.85);
        CGContextAddPath(context, outline);
        CGContextStrokePath(context);
        CGPathRelease(outline);
    }
    if (_picked) {
        CGMutablePathRef face = CGPathCreateMutable();
        addFace(_picked, face);
        CGContextSetStrokeColorWithColor(context, NSColor.systemYellowColor.CGColor);
        CGContextSetFillColorWithColor(context, [NSColor.systemYellowColor colorWithAlphaComponent:0.20].CGColor);
        CGContextSetLineWidth(context, 2);
        CGContextAddPath(context, face);
        CGContextDrawPath(context, kCGPathFillStroke);
        CGPathRelease(face);
    }
}

@end

@interface SAInspector () <NSTableViewDataSource, NSTableViewDelegate>
@end

@implementation SAInspector {
    NSArray<SATextureUsage *> *_usages;
    NSTableView *_table;
    SAUVCanvas *_canvas;
    NSTextField *_detail;
    NSTextField *_coordinates;
    NSSegmentedControl *_modes;
    NSButton *_highlight;
    NSMutableArray<SCNNode *> *_highlightedNodes;
    NSMutableArray<SCNGeometry *> *_originalGeometries;
}

- (instancetype)initWithPlacement:(SAPlacement *)placement root:(SCNNode *)root hit:(SCNHitTestResult *)hit {
    self = [super initWithFrame:NSZeroRect];
    if (!self) return nil;
    _usages = SACollectUsage(root, hit);
    _table = [NSTableView new];
    _canvas = [[SAUVCanvas alloc] initWithFrame:NSZeroRect];
    _detail = [NSTextField labelWithString:@""];
    _coordinates = [NSTextField labelWithString:@""];
    _modes = [NSSegmentedControl segmentedControlWithLabels:@[@"Texture", @"UV layout", @"Picked face"]
                                             trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(updatePreview)];
    _highlight = [NSButton checkboxWithTitle:@"Highlight in city" target:self action:@selector(updateHighlight)];
    _highlightedNodes = [NSMutableArray array];
    _originalGeometries = [NSMutableArray array];

    self.appearance = [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua];
    self.wantsLayer = YES;
    self.layer.backgroundColor = [NSColor colorWithWhite:0.115 alpha:0.98].CGColor;
    self.layer.cornerRadius = 14;

    NSTextField *title = [NSTextField labelWithString:placement.model];
    title.font = [NSFont systemFontOfSize:18 weight:NSFontWeightSemibold];
    title.lineBreakMode = NSLineBreakByTruncatingMiddle;
    title.toolTip = placement.model;
    NSInteger triangles = 0, textures = 0;
    for (SATextureUsage *usage in _usages) {
        triangles += usage.triangles;
        if (usage.name.length) textures++;
    }
    NSTextField *summary = [NSTextField labelWithString:[NSString stringWithFormat:
        @"%ld triangles    ·    %ld textures    ·    %@.txd", (long)triangles, (long)textures, placement.dictionary]];
    summary.textColor = NSColor.secondaryLabelColor;
    summary.lineBreakMode = NSLineBreakByTruncatingTail;
    NSImage *closeImage = [NSImage imageWithSystemSymbolName:@"xmark.circle.fill" accessibilityDescription:@"Close inspector"];
    NSButton *close = [NSButton buttonWithImage:closeImage target:self action:@selector(dismiss)];
    close.bordered = NO;
    close.toolTip = @"Close inspector (Esc)";
    NSStackView *heading = [NSStackView stackViewWithViews:@[title, [NSView new], close]];

    NSScrollView *list = [NSScrollView new];
    list.documentView = _table;
    list.hasVerticalScroller = YES;
    list.autohidesScrollers = YES;
    _table.usesAlternatingRowBackgroundColors = YES;
    _table.rowHeight = 32;
    _table.allowsEmptySelection = NO;
    _table.style = NSTableViewStylePlain;
    NSTableColumn *names = [[NSTableColumn alloc] initWithIdentifier:@"texture"];
    names.title = @"Texture";
    names.width = 242;
    NSTableColumn *counts = [[NSTableColumn alloc] initWithIdentifier:@"count"];
    counts.title = @"Triangles";
    counts.width = 76;
    counts.resizingMask = 0;
    counts.headerCell.alignment = NSTextAlignmentRight;
    [_table addTableColumn:names];
    [_table addTableColumn:counts];
    _table.columnAutoresizingStyle = NSTableViewFirstColumnOnlyAutoresizingStyle;
    _table.dataSource = self;
    _table.delegate = self;

    _detail.font = [NSFont systemFontOfSize:13 weight:NSFontWeightSemibold];
    _detail.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _coordinates.font = [NSFont monospacedDigitSystemFontOfSize:12 weight:NSFontWeightRegular];
    _coordinates.textColor = NSColor.secondaryLabelColor;
    _modes.segmentDistribution = NSSegmentDistributionFillEqually;
    _modes.selectedSegment = SAUVModeLayout;
    _highlight.state = NSControlStateValueOn;
    _canvas.toolTip = @"Scroll to zoom, drag to pan, double-click to fit";

    NSStackView *stack = [NSStackView stackViewWithViews:@[heading, summary, list, _detail, _modes, _canvas, _coordinates, _highlight]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 9;
    [stack setCustomSpacing:2 afterView:heading];
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [self addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.topAnchor constraintEqualToAnchor:self.topAnchor constant:16],
        [stack.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-16],
        [stack.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-16],
        [list.heightAnchor constraintEqualToAnchor:_canvas.heightAnchor multiplier:0.77]
    ]];
    for (NSView *view in @[heading, summary, list, _detail, _modes, _canvas]) {
        [view.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;
    }

    [_table reloadData];
    if (_usages.count) {
        NSUInteger row = [_usages indexOfObjectPassingTest:^BOOL(SATextureUsage *usage, NSUInteger index __unused, BOOL *stop __unused) {
            return [usage.parts containsObject:hit.node];
        }];
        if (row == NSNotFound) row = 0;
        [_table selectRowIndexes:[NSIndexSet indexSetWithIndex:row] byExtendingSelection:NO];
        __weak NSTableView *table = _table;
        dispatch_async(dispatch_get_main_queue(), ^{
            [table scrollRowToVisible:row];
        });
    }
    return self;
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return _usages.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)column row:(NSInteger)row {
    SATextureUsage *usage = _usages[row];
    if ([column.identifier isEqualToString:@"count"]) {
        NSTextField *text = [NSTextField labelWithString:[NSString stringWithFormat:@"%ld", (long)usage.triangles]];
        text.font = [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightRegular];
        text.alignment = NSTextAlignmentRight;
        return [NSStackView stackViewWithViews:@[[NSView new], text]];
    }
    NSImageView *icon = [NSImageView new];
    icon.image = usage.image;
    icon.imageScaling = NSImageScaleProportionallyUpOrDown;
    [icon.widthAnchor constraintEqualToConstant:30].active = YES;
    [icon.heightAnchor constraintEqualToConstant:28].active = YES;
    NSTextField *label = [NSTextField labelWithString:usage.name.length ? usage.name : @"Untextured"];
    label.lineBreakMode = NSLineBreakByTruncatingMiddle;
    NSStackView *cell = [NSStackView stackViewWithViews:@[icon, label, [NSView new]]];
    cell.toolTip = label.stringValue;
    return cell;
}

- (SATextureUsage *)selectedUsage {
    NSInteger row = _table.selectedRow;
    return row >= 0 && (NSUInteger)row < _usages.count ? _usages[row] : nil;
}

- (void)tableViewSelectionDidChange:(NSNotification *)notification {
    SATextureUsage *usage = [self selectedUsage];
    if (!usage) return;
    NSImageRep *representation = usage.image.representations.firstObject;
    NSString *size = representation
        ? [NSString stringWithFormat:@"%ld × %ld px", (long)representation.pixelsWide, (long)representation.pixelsHigh]
        : @"Missing PNG";
    NSString *name = usage.name.length ? [NSString stringWithFormat:@"%@   ·   %@", usage.name, size] : @"Untextured";
    _detail.stringValue = name;
    _detail.toolTip = name;
    [_modes setEnabled:usage.picked != nil forSegment:SAUVModeFace];
    [_modes setEnabled:usage.faces.count > 0 forSegment:SAUVModeLayout];
    [_modes setEnabled:usage.image != nil forSegment:SAUVModeTexture];
    if (_modes.selectedSegment < 0 || ![_modes isEnabledForSegment:_modes.selectedSegment]) {
        _modes.selectedSegment = usage.faces.count ? SAUVModeLayout : SAUVModeTexture;
    }
    [self updatePreview];
    [self updateHighlight];
}

- (void)dismiss {
    if ([self.superview isKindOfClass:SAViewer.class]) [(SAViewer *)self.superview dismissInspector];
}

- (void)updatePreview {
    SATextureUsage *usage = [self selectedUsage];
    NSInteger mode = _modes.selectedSegment;
    if (!usage || mode < SAUVModeTexture || mode > SAUVModeFace) return;
    NSString *coordinates = [_canvas displayUsage:usage mode:mode];
    _coordinates.stringValue = usage.faces.count ? coordinates : @"No UV coordinates";
    [self.window makeFirstResponder:self.superview];
}

- (void)clearHighlight {
    [_highlightedNodes enumerateObjectsUsingBlock:^(SCNNode *node, NSUInteger index, BOOL *stop __unused) {
        node.geometry = self->_originalGeometries[index];
    }];
    [_highlightedNodes removeAllObjects];
    [_originalGeometries removeAllObjects];
}

- (void)updateHighlight {
    [self clearHighlight];
    if (_highlight.state != NSControlStateValueOn) return;
    // Cloned placements share geometry. Tint only this instance.
    for (SCNNode *node in self.selectedUsage.parts) {
        SCNGeometry *original = node.geometry;
        SCNGeometry *copy = [original copy];
        SCNMaterial *material = [original.firstMaterial copy];
        if (!copy || !material) continue;
        [_highlightedNodes addObject:node];
        [_originalGeometries addObject:original];
        material.emission.contents = [NSColor colorWithRed:0.02 green:0.36 blue:0.40 alpha:1];
        copy.materials = @[material];
        node.geometry = copy;
    }
}

@end
