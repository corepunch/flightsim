#import "UI.h"

// MARK: - Icons

// The authored icon atlas: a column for each ScreenIcon up to AtlasIcons, a
// row for each state.
typedef NS_ENUM(NSInteger, IconState) { IconNormal, IconSelected, IconHover, IconPressed, IconDisabled, IconStateCount };
enum { AtlasIcons = ScreenIconBindings + 1 };

// Centers of the authored glyph ink inside each atlas tile. Keeping these
// anchors per state aligns the artwork without changing or recoloring it.
static const CGPoint IconInkCenters[IconStateCount][AtlasIcons] = {
    {{0.5772, 0.4400}, {0.5882, 0.4400}, {0.5791, 0.4367}, {0.5534, 0.4333}, {0.5377, 0.4400}, {0.5286, 0.4400}, {0.5062, 0.4100}, {0.4838, 0.4233}, {0.4981, 0.4400}, {0.4990, 0.4500}, {0.4800, 0.4300}, {0.4342, 0.4333}, {0.4152, 0.4300}, {0.4194, 0.4200}},
    {{0.5739, 0.4367}, {0.5882, 0.4367}, {0.5791, 0.4333}, {0.5534, 0.4300}, {0.5410, 0.4367}, {0.5286, 0.4367}, {0.5062, 0.4067}, {0.4838, 0.4200}, {0.4981, 0.4333}, {0.4990, 0.4433}, {0.4800, 0.4300}, {0.4276, 0.4300}, {0.4152, 0.4233}, {0.4194, 0.4100}},
    {{0.5806, 0.4767}, {0.5882, 0.4733}, {0.5791, 0.4767}, {0.5534, 0.4700}, {0.5377, 0.4767}, {0.5319, 0.4700}, {0.5095, 0.4467}, {0.4838, 0.4500}, {0.5014, 0.4700}, {0.4990, 0.4800}, {0.4800, 0.4633}, {0.4309, 0.4667}, {0.4185, 0.4567}, {0.4194, 0.4467}},
    {{0.5705, 0.5033}, {0.5882, 0.4933}, {0.5791, 0.4933}, {0.5534, 0.4900}, {0.5410, 0.4967}, {0.5286, 0.4967}, {0.5062, 0.4667}, {0.4838, 0.4767}, {0.5048, 0.4967}, {0.4990, 0.5000}, {0.4800, 0.4867}, {0.4309, 0.4867}, {0.4185, 0.4800}, {0.4194, 0.4733}},
    {{0.5705, 0.5233}, {0.5882, 0.5233}, {0.5791, 0.5233}, {0.5534, 0.5100}, {0.5410, 0.5200}, {0.5286, 0.5200}, {0.5062, 0.4900}, {0.4838, 0.5067}, {0.5014, 0.5233}, {0.4990, 0.5233}, {0.4766, 0.5167}, {0.4342, 0.5133}, {0.4185, 0.5067}, {0.4194, 0.4967}}
};

// The atlas has no art for the icons past its last column; they draw as "next".
static NSInteger AtlasColumn(ScreenIcon icon) { return icon >= 0 && icon < AtlasIcons ? icon : ScreenIconNext; }

static SKTexture *IconTexture(ScreenIcon icon, IconState state) {
    static SKTexture *atlas;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ atlas = [SKTexture textureWithImageNamed:@"UI/Icons/TitleBar.png"]; });
    CGRect tile = CGRectMake((CGFloat)AtlasColumn(icon) / AtlasIcons, (CGFloat)(IconStateCount - 1 - state) / IconStateCount,
                             1.0 / AtlasIcons, 1.0 / IconStateCount);
    return [SKTexture textureWithRect:tile inTexture:atlas];
}

// MARK: - Parts

// A toolbar button: its geometry, artwork and state stay together.
@interface UIScreenControl : NSObject
@property (nonatomic) SKNode *node;
@property (nonatomic) CGRect rect;
@property (nonatomic, copy) NSString *action;
@property (nonatomic) ScreenIcon icon;
@property (nonatomic) SKSpriteNode *sprite;
@property (nonatomic) BOOL enabled, selected, hovered, pressed;
@end
@implementation UIScreenControl
- (IconState)state {
    if (!_enabled) return IconDisabled;
    if (_pressed) return IconPressed;
    if (_hovered) return IconHover;
    return _selected ? IconSelected : IconNormal;
}
- (void)update {
    IconState state = self.state;
    _sprite.texture = IconTexture(_icon, state);
    _sprite.anchorPoint = IconInkCenters[state][AtlasColumn(_icon)];
}
@end

// A List's or Menu's rows, for hit testing.
@interface UIScreenChoices : NSObject
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic) UIListView *list;
@property (nonatomic, copy) NSArray<NSValue *> *rects;     // a Menu's buttons
@property (nonatomic, copy) NSArray<MenuChoice *> *choices;
@end
@implementation UIScreenChoices
@end

@interface UIScreenReport : NSObject
@property (nonatomic) TextViewport *viewport;
@property (nonatomic) CGFloat offset;
@end
@implementation UIScreenReport
@end

static const CGFloat ReportGutter = 10;

static NSString *Shout(NSString *text) { return text.localizedUppercaseString; }

// MARK: - UIScreenView

@implementation UIScreenView {
    __weak id<UIScreenDelegate> _delegate;
    ScreenTreeLayout *_layout;
    CGSize _size;
    UIRGB _accent;
    SKNode *_toolbar;
    SKShapeNode *_focusOutline;
    NSMutableArray<UIScreenControl *> *_controls;
    NSMutableArray<UIScreenChoices *> *_choices;
    NSMutableArray<UIScreenReport *> *_reports;
    NSMutableDictionary<NSString *, SKNode *> *_views;
}

+ (instancetype)screenNamed:(NSString *)name size:(CGSize)size insets:(ScreenInsets)insets
                     values:(NSDictionary<NSString *, id> *)values delegate:(id<UIScreenDelegate>)delegate {
    return [self screenNamed:name size:size insets:insets values:values accent:UIAccent delegate:delegate];
}

+ (instancetype)screenNamed:(NSString *)name size:(CGSize)size insets:(ScreenInsets)insets
                     values:(NSDictionary<NSString *, id> *)values accent:(UIRGB)accent delegate:(id<UIScreenDelegate>)delegate {
    ScreenTree *tree = [ScreenTree named:name];
    if (!tree) return nil;
    UIScreenView *screen = [self new];
    screen->_delegate = delegate;
    screen->_size = size;
    screen->_accent = accent;
    ScreenEdges safe = { insets.top, insets.left, insets.bottom, insets.right };
    screen->_layout = [[ScreenTreeLayout alloc] initWithTree:tree values:values size:size safe:safe
                                                     measure:^CGFloat(ScreenTreeNode *node, NSString *text) {
        if (node.kind == ScreenNodeReadout) return UISkinPillWidth(text, ScreenToolbarReadoutHeight);
        CGFloat fontSize = node.kind == ScreenNodeToolbar ? ScreenToolbarTitleSize : ScreenToolbarButtonSize;
        return ceil(CGRectGetWidth(UIButtonLabel(Shout(text), fontSize, CGPointZero).frame));
    }];
    [screen build];
    return screen;
}

// The solver's frames run down from the top left; SpriteKit's run up.
- (CGRect)flip:(ScreenRect)rect {
    return CGRectMake(rect.x, _size.height - rect.y - rect.height, rect.width, rect.height);
}

- (BOOL)compact { return _layout.chrome.compact; }
- (CGRect)bar { return [self flip:_layout.chrome.bar]; }
- (CGRect)body { return [self flip:_layout.chrome.body]; }

- (CGRect)frameOf:(NSString *)name {
    NSUInteger index = [_layout indexOf:name];
    return index == NSNotFound || [_layout hiddenAt:index] ? CGRectNull : [self flip:[_layout frameAt:index]];
}

- (SKNode *)viewOf:(NSString *)identifier { return _views[identifier]; }

- (NSArray<SKNode *> *)controls {
    NSMutableArray<SKNode *> *nodes = [NSMutableArray array];
    for (UIScreenControl *control in _controls) [nodes addObject:control.node];
    return nodes;
}

#pragma mark - Building

- (void)build {
    _controls = [NSMutableArray array];
    _choices = [NSMutableArray array];
    _reports = [NSMutableArray array];
    _views = [NSMutableDictionary dictionary];
    NSArray<ScreenTreeNode *> *nodes = _layout.tree.nodes;
    for (NSUInteger i = 0; i < nodes.count; i++) {
        if ([_layout hiddenAt:i]) continue;
        ScreenTreeNode *node = nodes[i];
        CGRect frame = [self flip:[_layout frameAt:i]];
        id source = node.dataSource ? _layout.values[node.dataSource] : nil;
        switch (node.kind) {
            case ScreenNodeToolbar: [self buildToolbar:i]; break;
            case ScreenNodeList: [self buildList:node model:source frame:frame]; break;
            case ScreenNodeMenu: [self buildMenu:node choices:source index:i frame:frame]; break;
            case ScreenNodeReport: [self buildReport:node model:source frame:frame]; break;
            default: break;
        }
    }
}

- (void)buildToolbar:(NSUInteger)toolbar {
    NSArray<ScreenTreeNode *> *nodes = _layout.tree.nodes;
    CGRect bar = self.bar;
    _toolbar = [SKNode node];
    _toolbar.zPosition = 3;
    [self addChild:_toolbar];
    if (nodes[toolbar].toolbarStyle == ScreenToolbarPlain) {
        SKSpriteNode *plate = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIBackground, ScreenToolbarPlateOpacity)
                                                           size:bar.size];
        plate.position = RectCenter(bar);
        [_toolbar addChild:plate];
        SKSpriteNode *rule = [SKSpriteNode spriteNodeWithColor:UIColorWithOpacity(UIInk, ScreenToolbarDividerOpacity)
                                                          size:CGSizeMake(CGRectGetWidth(bar), ScreenToolbarDividerHeight)];
        rule.position = CGPointMake(CGRectGetMidX(bar), CGRectGetMinY(bar) + ScreenToolbarDividerHeight / 2);
        rule.zPosition = 0.5;
        [_toolbar addChild:rule];
    } else {
        // Over a screen's own art the bar is only a shade, running out below its controls.
        CGFloat depth = CGRectGetHeight(bar) * 1.6;
        SKSpriteNode *scrim = UISkinScrim(CGSizeMake(CGRectGetWidth(bar), depth), 0.8);
        scrim.position = CGPointMake(CGRectGetMinX(bar), CGRectGetMaxY(bar) - depth);
        [_toolbar addChild:scrim];
    }
    for (NSUInteger i = toolbar + 1; i < nodes.count; i++) {
        if (nodes[i].parent != (NSInteger)toolbar || [_layout hiddenAt:i]) continue;
        CGRect rect = [self flip:[_layout frameAt:i]];
        if (nodes[i].kind == ScreenNodeButton) [self addControl:i rect:rect];
        else {
            SKNode *pill = UISkinPillWithAccent([_layout titleAt:i] ?: @"", ScreenToolbarReadoutHeight, _accent);
            pill.position = RectCenter(rect);
            pill.zPosition = 1;
            [_toolbar addChild:pill];
        }
    }
    [self buildTitle:toolbar];
}

- (void)addControl:(NSUInteger)index rect:(CGRect)rect {
    UIScreenControl *control = [UIScreenControl new];
    control.rect = rect;
    control.action = _layout.tree.nodes[index].action;
    control.icon = [_layout iconAt:index];
    control.enabled = [_layout enabledAt:index];
    control.selected = [_layout selectedAt:index];
    SKNode *node = [SKNode node];
    node.name = control.action;
    node.zPosition = 1;
    control.node = node;
    control.sprite = [SKSpriteNode spriteNodeWithTexture:IconTexture(control.icon, control.state)];
    control.sprite.size = CGSizeMake(ScreenToolbarIconSize, ScreenToolbarIconSize);
    [control update];
    [node addChild:control.sprite];
    NSString *title = [_layout titleAt:index];
    // The primary action is the skin's filled button while its label shows.
    BOOL filled = _layout.tree.nodes[index].role == ScreenRolePrimary && title.length && ![_layout collapsedAt:index];
    if (filled) {
        CGRect surface = CGRectInset(rect, 0, (CGRectGetHeight(rect) - ScreenToolbarPrimaryHeight) / 2);
        SKShapeNode *plate = UISkinSurfaceWithAccent(surface, UIButtonFilled, _accent);
        plate.zPosition = -0.5;
        if (!control.enabled) plate.alpha = ScreenSkinDisabledOpacity;
        [node addChild:plate];
        // The authored glyph takes the colour of the text on the accent.
        control.sprite.color = UISkinOnAccent();
        control.sprite.colorBlendFactor = 1;
    }
    if ([_layout collapsedAt:index] || !title.length) {
        control.sprite.position = RectCenter(rect);
    } else {
        CGFloat left = CGRectGetMinX(rect) + ScreenToolbarButtonPadding;
        control.sprite.position = CGPointMake(left + ScreenToolbarIconSize / 2, CGRectGetMidY(rect));
        CGFloat text = left + ScreenToolbarIconSize + ScreenToolbarIconGap;
        SKLabelNode *label = UIButtonLabel(Shout(title), ScreenToolbarButtonSize, CGPointMake(text, CGRectGetMidY(rect)));
        label.horizontalAlignmentMode = SKLabelHorizontalAlignmentModeLeft;
        if (filled) label.fontColor = UISkinOnAccent();
        else if (control.selected) label.fontColor = UIColorWithOpacity(_accent, 1);
        UIFitControlLabel(label, MAX(1, CGRectGetMaxX(rect) - ScreenToolbarButtonPadding - text + 1));
        UICenterLabelVertically(label, CGRectGetMidY(rect));
        if (!control.enabled) label.alpha = ScreenSkinDisabledOpacity;
        [node addChild:label];
    }
    [_toolbar addChild:node];
    [_controls addObject:control];
}

// The kicker over the title, together centred on the buttons' axis. The
// kicker goes when the lane cannot hold it whole; the title tightens before
// it is cut.
- (void)buildTitle:(NSUInteger)toolbar {
    CGRect lane = [self flip:_layout.chrome.lane];
    NSString *title = [_layout titleAt:toolbar], *kicker = [_layout kickerAt:toolbar];
    SKLabelNode *(^line)(NSString *, CGFloat, CGFloat) = ^SKLabelNode *(NSString *text, CGFloat size, CGFloat opacity) {
        SKLabelNode *label = UIInterfaceLabel(size, UIColorWithOpacity(UIInk, opacity), SKLabelHorizontalAlignmentModeLeft,
                                              SKLabelVerticalAlignmentModeCenter);
        label.text = Shout(text);
        label.zPosition = 1;
        return label;
    };
    if (kicker.length) {
        // On its own the kicker is the bar's only line, so it reads a little larger.
        _kickerLabel = line(kicker, title.length ? ScreenToolbarKickerSize : ScreenToolbarKickerSize + 2, 0.65);
        if (CGRectGetWidth(_kickerLabel.frame) > CGRectGetWidth(lane)) _kickerLabel = nil;
    }
    if (title.length) {
        _titleLabel = line(title, ScreenToolbarTitleSize, 1);
        _titleLabel.fontName = UIInterfaceBoldFont;
        CGFloat width = CGRectGetWidth(_titleLabel.frame);
        if (width > CGRectGetWidth(lane))
            _titleLabel.fontSize = MAX(ScreenToolbarTitleSize * 0.8, ScreenToolbarTitleSize * CGRectGetWidth(lane) / width);
        UIFitControlLabel(_titleLabel, CGRectGetWidth(lane));
    }
    const CGFloat gap = 3;
    CGFloat titleHeight = _titleLabel ? CGRectGetHeight(_titleLabel.frame) : 0;
    CGFloat kickerHeight = _kickerLabel ? CGRectGetHeight(_kickerLabel.frame) : 0;
    CGFloat bottom = CGRectGetMidY(lane) - (titleHeight + kickerHeight + (_titleLabel && _kickerLabel ? gap : 0)) / 2;
    if (_titleLabel) {
        _titleLabel.position = CGPointMake(CGRectGetMinX(lane), 0);
        UICenterLabelVertically(_titleLabel, bottom + titleHeight / 2);
        [_toolbar addChild:_titleLabel];
        bottom += titleHeight + gap;
    }
    if (_kickerLabel) {
        _kickerLabel.position = CGPointMake(CGRectGetMinX(lane), 0);
        UICenterLabelVertically(_kickerLabel, bottom + kickerHeight / 2);
        [_toolbar addChild:_kickerLabel];
    }
}

- (void)buildList:(ScreenTreeNode *)node model:(ListModel *)model frame:(CGRect)frame {
    if (![model isKindOfClass:ListModel.class]) return;
    UIListView *list = [[UIListView alloc] initWithList:model region:frame style:node.fitted ? UIListFitted : UIListScrolling
                                                compact:self.compact];
    [self addChild:list];
    _views[node.identifier] = list;
    UIScreenChoices *choices = [UIScreenChoices new];
    choices.identifier = node.identifier;
    choices.list = list;
    [_choices addObject:choices];
}

- (void)buildMenu:(ScreenTreeNode *)node choices:(NSArray<MenuChoice *> *)items index:(NSUInteger)index frame:(CGRect)frame {
    if (![items isKindOfClass:NSArray.class] || !items.count) return;
    NSInteger selected = [_layout selectionAt:index];
    ScreenRowGrid grid = ScreenMenuFit((int)items.count, CGRectGetWidth(frame), CGRectGetHeight(frame));
    ScreenRect slot = [_layout frameAt:index];
    // Narrow columns take a smaller face and a third line before a label is cut.
    BOOL narrow = grid.columnWidth < ScreenMenuColumnWidth;
    SKNode *menu = [SKNode node];
    NSMutableArray<NSValue *> *rects = [NSMutableArray array];
    for (NSUInteger i = 0; i < items.count; i++) {
        CGRect rect = [self flip:ScreenRowCell(grid, slot, (int)i)];
        SKShapeNode *button = UISkinButton(rect, items[i].title, (NSInteger)i == selected ? UIButtonFilled : UIButtonQuiet,
                                           narrow ? 15 : 17, narrow ? 3 : 2);
        button.name = items[i].identifier;
        if (!items[i].enabled) button.alpha = ScreenSkinDisabledOpacity;
        [menu addChild:button];
        [rects addObject:BoxRect(rect)];
    }
    [self addChild:menu];
    _views[node.identifier] = menu;
    UIScreenChoices *choices = [UIScreenChoices new];
    choices.identifier = node.identifier;
    choices.rects = rects;
    choices.choices = items;
    [_choices addObject:choices];
}

- (void)buildReport:(ScreenTreeNode *)node model:(ReportModel *)model frame:(CGRect)frame {
    if (![model isKindOfClass:ReportModel.class]) return;
    CGFloat width = MAX(1, MIN(ScreenReportWidth, CGRectGetWidth(frame) - 2 * ReportGutter));
    UIReportView *view = [[UIReportView alloc] initWithReport:model width:width compact:self.compact];
    view.position = UIScrollContentPosition(frame, view.contentSize, 0);
    SKNode *content = [SKNode node];
    [content addChild:view];
    UIScreenReport *report = [UIScreenReport new];
    report.viewport = [[TextViewport alloc] initWithRect:frame content:content];
    [self addChild:report.viewport];
    [_reports addObject:report];
    _views[node.identifier] = view;
}

#pragma mark - Input

- (NSString *)toolbarActionAfter:(NSString *)action step:(NSInteger)step {
    NSMutableArray<NSString *> *actions = [NSMutableArray array];
    for (UIScreenControl *control in _controls)
        if (control.enabled) [actions addObject:control.action];
    NSInteger count = actions.count;
    if (!count) return nil;
    NSUInteger found = [actions indexOfObject:action ?: @""];
    NSInteger index = found == NSNotFound ? (step < 0 ? 0 : count - 1) : (NSInteger)found;
    return actions[(index + (step < 0 ? -1 : 1) + count) % count];
}

- (BOOL)activateAction:(NSString *)action {
    for (UIScreenControl *control in _controls) {
        if (control.enabled && [control.action isEqualToString:action]) {
            [_delegate screen:self performAction:control.action];
            return YES;
        }
    }
    return NO;
}

- (void)focusAction:(NSString *)action {
    [_focusOutline removeFromParent];
    _focusOutline = nil;
    for (UIScreenControl *control in _controls) {
        if (![control.action isEqualToString:action]) continue;
        _focusOutline = UISkinToolbarFocusRing(control.rect, _accent);
        _focusOutline.zPosition = 2;
        [_toolbar addChild:_focusOutline];
        break;
    }
}

// The delegate may rebuild its scene, and with it this screen, so it is told last.
- (BOOL)activateAt:(CGPoint)point {
    id<UIScreenDelegate> delegate = _delegate;
    for (UIScreenControl *control in _controls) {
        if (!CGRectContainsPoint(control.rect, point)) continue;
        NSString *action = control.enabled ? control.action : nil;
        if (action) [delegate screen:self performAction:action];
        return YES;
    }
    for (UIScreenChoices *choices in _choices) {
        NSUInteger item = choices.list ? [choices.list entryAt:point] : NSNotFound;
        for (NSUInteger i = 0; i < choices.rects.count; i++)
            if (CGRectContainsPoint(UnboxRect(choices.rects[i]), point)) item = i;
        if (item == NSNotFound) continue;
        NSString *identifier = choices.identifier;
        if ((choices.list || choices.choices[item].enabled) && [delegate respondsToSelector:@selector(screen:chooseItem:of:)])
            [delegate screen:self chooseItem:item of:identifier];
        return YES;
    }
    return NO;
}

- (void)beginAt:(CGPoint)point {
    for (UIScreenControl *control in _controls) {
        control.pressed = control.enabled && CGRectContainsPoint(control.rect, point);
        [control update];
    }
}

- (void)endPress {
    for (UIScreenControl *control in _controls) {
        control.pressed = NO;
        [control update];
    }
}

- (BOOL)scrollBy:(CGFloat)delta at:(CGPoint)point {
    for (UIScreenReport *report in _reports) {
        if (!CGRectContainsPoint(report.viewport.rect, point)) continue;
        report.offset = MIN(report.viewport.limit, MAX(0, report.offset + delta));
        [report.viewport showOffset:report.offset];
        return YES;
    }
    return NO;
}

- (void)registerHover:(UIHover *)hover {
    // The full hit target drives the authored icon states; there is no outline to light.
    CGPathRef empty = CGPathCreateMutable();
    for (UIScreenControl *control in _controls) {
        if (!control.enabled) continue;
        __weak UIScreenControl *live = control;
        [hover addButton:control.node rect:control.rect accent:UIInk outline:empty hoverChanged:^(BOOL hovered) {
            live.hovered = hovered;
            [live update];
        }];
    }
    CGPathRelease(empty);
    for (UIScreenChoices *choices in _choices) {
        [choices.list registerHover:hover];
        SKNode *menu = choices.list ? nil : _views[choices.identifier];
        for (NSUInteger i = 0; i < choices.rects.count; i++)
            if (choices.choices[i].enabled) [hover addButton:menu.children[i] rect:UnboxRect(choices.rects[i]) accent:_accent];
    }
}

- (void)revealAfter:(NSTimeInterval)delay {
    NSUInteger i = 0;
    for (UIScreenControl *control in _controls) UIMotionSlideIn(control.node, CGVectorMake(0, 44), delay + 0.05 * i++, 0.32);
    if (_kickerLabel) UIMotionDecode(_kickerLabel, delay, 0.4);
    if (_titleLabel) UIMotionDecode(_titleLabel, delay + 0.07, 0.45);
}

@end
