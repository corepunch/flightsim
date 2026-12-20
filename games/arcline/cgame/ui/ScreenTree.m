#import "Common.h"
#import "UI.h"

static NSString *TreeString(id value) {
    return [value isKindOfClass:NSString.class] ? value : nil;
}
static NSDictionary *TreeDictionary(id value) {
    return [value isKindOfClass:NSDictionary.class] ? value : @{};
}
static NSInteger TreeInteger(id value, NSInteger fallback) {
    return [value isKindOfClass:NSNumber.class] ? [value integerValue] : fallback;
}

@implementation Skin
+ (NSDictionary *)json {
    static NSDictionary *json;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURL *url = FSURL(@"ui", @"skin", @"json");
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([root isKindOfClass:NSDictionary.class])
            json = root;
        else {
            NSLog(@"Skin: ui/skin.json is missing or unreadable");
            json = @{};
        }
    });
    return json;
}
+ (ScreenSkinStyle)style {
    int n = ScreenSkinStyleNamed((TreeString([self json][@"style"]) ?: @"neon").UTF8String);
    return n < 0 ? ScreenSkinNeon : n;
}
+ (CGFloat)cornerRadius {
    id value = TreeDictionary([self json][@"metrics"])[@"cornerRadius"];
    return [value isKindOfClass:NSNumber.class] ? [value doubleValue] : 10;
}
+ (UIColor *)color:(NSString *)name {
    id c = TreeDictionary([self json][@"colors"])[name];
    BOOL valid = [c isKindOfClass:NSArray.class] && [c count] >= 3;
    if (valid)
        for (id part in c)
            if (![part isKindOfClass:NSNumber.class]) {
                valid = NO;
                break;
            }
    if (!valid) {
        NSLog(@"Skin: no colors.%@ in ui/skin.json", name);
        return [UIColor colorWithRed:1 green:0 blue:1 alpha:1];
    }
    return [UIColor colorWithRed:[c[0] doubleValue] green:[c[1] doubleValue] blue:[c[2] doubleValue] alpha:1];
}
+ (NSString *)symbol:(NSString *)icon {
    return TreeString(TreeDictionary([self json][@"icons"])[icon]) ?: @"chevron.right";
}
+ (void)glow:(CALayer *)layer color:(UIColor *)color on:(BOOL)on {
    CGFloat radius = ScreenSkinGlowRadius(self.style);
    layer.shadowColor = color.CGColor;
    layer.shadowOffset = CGSizeZero;
    layer.shadowRadius = on ? radius : 0;
    layer.shadowOpacity = on && radius > 0 ? ScreenSkinGlowOpacity : 0;
}
@end
static NSArray<ScreenTreeNode *> *TreeNamed(NSString *name) {
    static NSMutableDictionary<NSString *, NSArray<ScreenTreeNode *> *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary new]; });
    NSArray<ScreenTreeNode *> *cached = cache[name];
    if (cached) return cached;
    ScreenTree *tree = [ScreenTree named:name];
    if (!tree) return nil;
    for (ScreenTreeNode *node in tree.nodes) {
        if (node.kind == ScreenNodeList || node.kind == ScreenNodeReport) {
            NSLog(@"ScreenTree: ui/screens/%@.json: %@: Arcline does not draw List or Report nodes",
                  name, node.identifier ?: @"node");
            return nil;
        }
    }
    cache[name] = tree.nodes;
    return tree.nodes;
}
@implementation ScreenMenuItem
- (instancetype)initWithID:(NSString *)identifier title:(NSString *)title enabled:(BOOL)enabled {
    if ((self = [super init])) {
        _id = [identifier copy];
        _title = [title copy];
        _enabled = enabled;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    return [[ScreenMenuItem allocWithZone:zone] initWithID:_id title:_title enabled:_enabled];
}
- (BOOL)isEqual:(id)o {
    if (![o isKindOfClass:ScreenMenuItem.class]) return NO;
    ScreenMenuItem *item = o;
    return [_id isEqual:item.id] && [_title isEqual:item.title] && _enabled == item.enabled;
}
- (NSUInteger)hash {
    return _id.hash ^ _title.hash ^ _enabled;
}
@end
@interface ToolbarButton : RaceFocusButton
@property(nonatomic) BOOL collapsed;
- (void)showTitle:(NSString *)title
             icon:(NSString *)icon
          primary:(BOOL)primary
         selected:(BOOL)selected
          enabled:(BOOL)enabled;
+ (double)labelWidth:(NSString *)title;
@end
@implementation ToolbarButton {
    UIView *_plate;
    UIImageView *_symbol;
    UILabel *_label;
    BOOL _primary, _chosen, _nextChevron;
}
+ (double)labelWidth:(NSString *)title {
    return ceil([title.uppercaseString sizeWithAttributes:@{
                    NSFontAttributeName : [UI font:ScreenToolbarButtonSize weight:UIFontWeightHeavy wide:YES]
                }]
                    .width);
}
- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.layer.cornerRadius = Skin.cornerRadius;
        _plate = [UIView new];
        _plate.userInteractionEnabled = NO;
        _plate.layer.cornerRadius = Skin.cornerRadius;
        _symbol = [UIImageView new];
        _symbol.contentMode = UIViewContentModeCenter;
        _symbol.userInteractionEnabled = NO;
        _label = [UI label:@""
                      font:[UI font:ScreenToolbarButtonSize weight:UIFontWeightHeavy wide:YES]
                     color:UI.cyan
                     align:NSTextAlignmentLeft];
        _label.translatesAutoresizingMaskIntoConstraints = YES;
        _label.userInteractionEnabled = NO;
        _label.adjustsFontSizeToFitWidth = NO;
        _label.lineBreakMode = NSLineBreakByTruncatingTail;
        [self addSubview:_plate];
        [self addSubview:_symbol];
        [self addSubview:_label];
        self.isAccessibilityElement = YES;
        self.accessibilityTraits = UIAccessibilityTraitButton;
    }
    return self;
}
- (void)showTitle:(NSString *)title
             icon:(NSString *)icon
          primary:(BOOL)primary
         selected:(BOOL)selected
          enabled:(BOOL)enabled {
    _label.text = title.uppercaseString;
    self.accessibilityLabel = title;
    _nextChevron = [icon isEqualToString:@"next"];
    _symbol.image = [UI symbol:[Skin symbol:icon] size:_nextChevron ? 12 : 17
                        weight:UIImageSymbolWeightHeavy];
    _primary = primary;
    _chosen = selected;
    self.enabled = enabled;
    [self restyle];
    [self setNeedsLayout];
}
- (void)setCollapsed:(BOOL)collapsed {
    if (_collapsed == collapsed) return;
    _collapsed = collapsed;
    [self restyle];
    [self setNeedsLayout];
}
- (void)restyle {
    BOOL filled = _primary && !_collapsed && _label.text.length;
    UIColor *tint = filled ? UI.ink : _chosen ? UI.magenta : UI.cyan;
    _plate.hidden = !filled;
    _plate.backgroundColor = UI.magenta;
    [Skin glow:_plate.layer color:_plate.backgroundColor on:filled];
    _symbol.tintColor = tint;
    _label.textColor = tint;
    _label.hidden = _collapsed;
    self.alpha = self.enabled ? 1 : ScreenSkinDisabledOpacity;
}
- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat icon = ScreenToolbarIconSize, padding = ScreenToolbarButtonPadding;
    _plate.frame = CGRectInset(self.bounds, 0, (self.bounds.size.height - ScreenToolbarPrimaryHeight) / 2);
    if (_collapsed || !_label.text.length) {
        _symbol.frame = CGRectMake(CGRectGetMidX(self.bounds) - icon / 2,
                                   CGRectGetMidY(self.bounds) - icon / 2, icon, icon);
        return;
    }
    if (_nextChevron) {
        CGFloat labelWidth = [ToolbarButton labelWidth:_label.text];
        CGFloat symbolWidth = ceil(_symbol.image.size.width);
        CGFloat gap = 4;
        CGFloat x = CGRectGetMidX(self.bounds) - (labelWidth + gap + symbolWidth) / 2;
        _label.frame = CGRectMake(x, 0, labelWidth, self.bounds.size.height);
        _symbol.frame = CGRectMake(CGRectGetMaxX(_label.frame) + gap,
                                   CGRectGetMidY(self.bounds) - icon / 2, symbolWidth, icon);
        return;
    }
    _symbol.frame = CGRectMake(padding, CGRectGetMidY(self.bounds) - icon / 2, icon, icon);
    CGFloat left = padding + icon + ScreenToolbarIconGap;
    _label.frame =
        CGRectMake(left, 0, MAX(0, self.bounds.size.width - padding - left + 1), self.bounds.size.height);
}
- (void)setHighlighted:(BOOL)highlighted {
    [super setHighlighted:highlighted];
    self.alpha = highlighted ? 0.55 : (self.enabled ? 1 : ScreenSkinDisabledOpacity);
}
@end
@interface TreeMenu : NSObject
@property(nonatomic, copy) NSArray<ScreenMenuItem *> *items;
@property NSInteger selected;
@property(nonatomic, copy) NSArray<GlowButton *> *buttons;
@end
@implementation TreeMenu
@end
static CGRect TreeFrame(ScreenRect r) {
    return CGRectMake(r.x, r.y, r.width, r.height);
}
@implementation ScreenTreeView {
    NSArray<ScreenTreeNode *> *_tree;
    UIView *_plate, *_divider;
    UILabel *_titleLabel, *_kickerLabel;
    NSMutableDictionary<NSNumber *, ToolbarButton *> *_buttons;
    NSMutableDictionary<NSNumber *, CreditsPill *> *_pills;
    NSMutableDictionary<NSNumber *, UIView *> *_containers;
    NSMutableDictionary<NSNumber *, TreeMenu *> *_menus;
}
- (instancetype)initNamed:(NSString *)name
                   values:(NSDictionary<NSString *, id> *)values
                    views:(NSDictionary<NSString *, UIView *> *)views {
    NSArray *tree = TreeNamed(name);
    if (!tree) return nil;
    if ((self = [super initWithFrame:CGRectZero])) {
        _tree = tree;
        _values = [values copy];
        _buttons = [NSMutableDictionary new];
        _pills = [NSMutableDictionary new];
        _containers = [NSMutableDictionary new];
        _menus = [NSMutableDictionary new];
        _plate = [UIView new];
        _divider = [UIView new];
        _plate.backgroundColor = [UI.ink colorWithAlphaComponent:ScreenToolbarPlateOpacity];
        _divider.backgroundColor = [UI.cyan colorWithAlphaComponent:ScreenToolbarDividerOpacity];
        _titleLabel = [UI label:@""
                           font:[UI font:ScreenToolbarTitleSize weight:UIFontWeightBlack wide:YES]
                          color:UI.cyan
                          align:NSTextAlignmentLeft];
        _kickerLabel = [UI label:@""
                            font:[UI font:ScreenToolbarKickerSize weight:UIFontWeightBold wide:YES]
                           color:[UI.cyan colorWithAlphaComponent:0.65]
                           align:NSTextAlignmentLeft];
        for (UILabel *l in @[ _titleLabel, _kickerLabel ]) {
            l.translatesAutoresizingMaskIntoConstraints = YES;
            l.lineBreakMode = NSLineBreakByTruncatingTail;
        }
        _titleLabel.minimumScaleFactor = 0.8;
        _titleLabel.accessibilityTraits = UIAccessibilityTraitHeader;
        _kickerLabel.adjustsFontSizeToFitWidth = NO;
        [self addSubview:_plate];
        [self addSubview:_divider];
        [self addSubview:_titleLabel];
        [self addSubview:_kickerLabel];
        for (NSUInteger i = 0; i < tree.count; i++) {
            ScreenTreeNode *n = tree[i];
            NSNumber *key = @(i);
            if (n.kind == ScreenNodeToolbar) {
                _plate.hidden = n.toolbarStyle == ScreenToolbarClear;
                _divider.hidden = n.toolbarStyle == ScreenToolbarClear;
            } else if (n.kind == ScreenNodeButton) {
                ToolbarButton *b = [ToolbarButton new];
                b.tag = i;
                [b addTarget:self
                              action:@selector(buttonTapped:)
                    forControlEvents:RacePrimaryAction];
                _buttons[key] = b;
                [self addSubview:b];
            } else if (n.kind == ScreenNodeReadout) {
                CreditsPill *p = [CreditsPill new];
                _pills[key] = p;
                [self addSubview:p];
            } else if (n.kind == ScreenNodeView || n.kind == ScreenNodeMenu) {
                UIView *container = [UIView new];
                _containers[key] = container;
                [self addSubview:container];
                UIView *content = n.identifier ? views[n.identifier] : nil;
                if (content) {
                    content.translatesAutoresizingMaskIntoConstraints = NO;
                    [container addSubview:content];
                    [NSLayoutConstraint activateConstraints:@[
                        [content.topAnchor constraintEqualToAnchor:container.topAnchor],
                        [content.bottomAnchor constraintEqualToAnchor:container.bottomAnchor],
                        [content.leadingAnchor constraintEqualToAnchor:container.leadingAnchor],
                        [content.trailingAnchor constraintEqualToAnchor:container.trailingAnchor]
                    ]];
                }
            }
        }
        [self bind];
    }
    return self;
}
- (UIButton *)primaryButton {
    for (NSUInteger i = 0; i < _tree.count; i++) {
        ToolbarButton *b = _buttons[@(i)];
        if (_tree[i].role == ScreenRolePrimary && b.enabled && !b.hidden) return b;
    }
    return nil;
}
- (UIButton *)buttonForMenu:(NSString *)identifier index:(NSInteger)index {
    for (NSNumber *key in _menus) {
        if (![_tree[key.unsignedIntegerValue].identifier isEqualToString:identifier] ||
            [_containers[key] isHidden]) continue;
        NSArray<GlowButton *> *buttons = _menus[key].buttons;
        if (index >= 0 && index < (NSInteger)buttons.count && buttons[index].enabled) return buttons[index];
    }
    return nil;
}
- (void)buttonTapped:(ToolbarButton *)button {
    [UI haptic:RaceFeedbackStyleLight intensity:nil];
    [self.delegate screen:self perform:_tree[button.tag].action ?: @""];
}
- (void)setValues:(NSDictionary<NSString *, id> *)values {
    _values = [values copy];
    [self bind];
}
- (BOOL)flag:(id)written fallback:(BOOL)fallback {
    if (!written) return fallback;
    if ([written isKindOfClass:NSString.class])
        return TreeInteger(_values[[written substringFromIndex:1]], 0) != 0;
    return [written isKindOfClass:NSNumber.class] ? [written boolValue] : fallback;
}
- (NSString *)text:(NSString *)written {
    if (!written.length) return nil;
    if (![written hasPrefix:@"$"]) return written;
    id value = _values[[written substringFromIndex:1]];
    return [value isKindOfClass:NSString.class] && [value length] ? value : nil;
}
- (BOOL)hidden:(NSInteger)index {
    while (index >= 0) {
        ScreenTreeNode *n = _tree[index];
        if (![self flag:n.visible fallback:YES]) return YES;
        index = n.parent;
    }
    return NO;
}
- (void)bind {
    for (NSUInteger i = 0; i < _tree.count; i++) {
        ScreenTreeNode *n = _tree[i];
        NSNumber *key = @(i);
        BOOL gone = [self hidden:i];
        ToolbarButton *b = _buttons[key];
        CreditsPill *p = _pills[key];
        UIView *container = _containers[key];
        if (n.kind == ScreenNodeToolbar) {
            _titleLabel.text = [self text:n.title].uppercaseString;
            _kickerLabel.text = [self text:n.kicker].uppercaseString;
        } else if (b) {
            b.hidden = gone;
            [b showTitle:[self text:n.title]
                    icon:[self text:n.icon] ?: @"next"
                 primary:n.role == ScreenRolePrimary
                selected:[self flag:n.selected fallback:NO]
                 enabled:[self flag:n.enabled fallback:YES]];
        } else if (p) {
            p.hidden = gone;
            [p show:n.dataSource ? TreeInteger(_values[n.dataSource], 0) : 0];
        } else if (container) {
            container.hidden = gone;
            if (n.kind == ScreenNodeMenu) [self bindMenu:i node:n container:container];
        }
    }
    [self setNeedsLayout];
}
- (void)bindMenu:(NSUInteger)index node:(ScreenTreeNode *)node container:(UIView *)container {
    id bound = node.dataSource ? _values[node.dataSource] : nil;
    NSArray *items = [bound isKindOfClass:NSArray.class] ? bound : @[];
    for (id item in items)
        if (![item isKindOfClass:ScreenMenuItem.class]) {
            items = @[];
            break;
        }
    NSInteger selected = [node.selected isKindOfClass:NSString.class] && [node.selected length]
                             ? TreeInteger(_values[[node.selected substringFromIndex:1]], -1)
                             : -1;
    NSNumber *key = @(index);
    TreeMenu *old = _menus[key];
    if (old && [old.items isEqualToArray:items] && old.selected == selected) return;
    for (GlowButton *b in old.buttons) [b removeFromSuperview];
    NSMutableArray *buttons = [NSMutableArray new];
    NSString *identifier = node.identifier ?: @"";
    __weak typeof(self) weak = self;
    for (NSUInteger i = 0; i < items.count; i++) {
        ScreenMenuItem *item = items[i];
        GlowButton *b = [[GlowButton alloc] initWithTitle:item.title
                                                     tint:i == selected ? UI.magenta : UI.cyan
                                                   filled:i == selected
                                                     size:17];
        b.translatesAutoresizingMaskIntoConstraints = YES;
        b.enabled = item.enabled;
        if (i != selected) b.backgroundColor = UI.panel;
        b.onTap = ^{
            ScreenTreeView *strong = weak;
            if (strong) [strong.delegate screen:strong choose:i of:identifier];
        };
        [container addSubview:b];
        [buttons addObject:b];
    }
    TreeMenu *menu = [TreeMenu new];
    menu.items = [[NSArray alloc] initWithArray:items copyItems:YES];
    menu.selected = selected;
    menu.buttons = buttons;
    _menus[key] = menu;
}
- (void)safeAreaInsetsDidChange {
    [super safeAreaInsetsDidChange];
    [self setNeedsLayout];
}
- (void)layoutSubviews {
    [super layoutSubviews];
    NSUInteger count = _tree.count;
    ScreenNode *solved = calloc(count, sizeof(ScreenNode));
    for (NSUInteger i = 0; i < count; i++) {
        ScreenTreeNode *n = _tree[i];
        ScreenNode *s = &solved[i];
        s->kind = n.kind;
        s->parent = (int)n.parent;
        s->role = n.role;
        s->columns = (int)n.columns;
        s->weight = n.weight;
        s->fullWidth = n.fullWidth;
        s->hidden = [self hidden:i];
        s->readable = n.readable;
        s->scrolls = n.scrolls;
        NSString *title = [self text:n.title];
        if (n.kind == ScreenNodeButton && title)
            s->contentWidth = [ToolbarButton labelWidth:title];
        else if (n.kind == ScreenNodeReadout)
            s->contentWidth = [CreditsPill width:n.dataSource ? TreeInteger(_values[n.dataSource], 0) : 0];
        else if (n.kind == ScreenNodeToolbar && _titleLabel.text)
            s->contentWidth =
                ceil([_titleLabel.text sizeWithAttributes:@{NSFontAttributeName : _titleLabel.font}].width);
    }
    UIEdgeInsets insets = self.safeAreaInsets;
    ScreenChrome chrome =
        ScreenTreeSolve(solved, (int)count, self.bounds.size.width, self.bounds.size.height,
                        (ScreenEdges){insets.top, insets.left, insets.bottom, insets.right});
    _plate.frame = TreeFrame(chrome.bar);
    _divider.frame = CGRectMake(0, CGRectGetMaxY(_plate.frame) - ScreenToolbarDividerHeight,
                                self.bounds.size.width, ScreenToolbarDividerHeight);
    [self layoutTitle:TreeFrame(chrome.lane)];
    for (NSUInteger i = 0; i < count; i++) {
        NSNumber *key = @(i);
        CGRect r = TreeFrame(solved[i].frame);
        ToolbarButton *b = _buttons[key];
        CreditsPill *p = _pills[key];
        UIView *container = _containers[key];
        if (b) {
            b.collapsed = solved[i].collapsed;
            b.frame = r;
        } else if (p)
            p.frame = CGRectMake(CGRectGetMinX(r), CGRectGetMidY(r) - ScreenToolbarReadoutHeight / 2,
                                 r.size.width, ScreenToolbarReadoutHeight);
        else if (container) {
            container.frame = r;
            TreeMenu *menu = _menus[key];
            if (menu) {
                ScreenRowGrid grid = ScreenMenuFit((int)menu.items.count, r.size.width, r.size.height);
                ScreenRect slot = {0, 0, r.size.width, r.size.height};
                for (NSUInteger j = 0; j < menu.buttons.count; j++)
                    menu.buttons[j].frame = TreeFrame(ScreenRowCell(grid, slot, (int)j));
            }
        }
    }
    free(solved);
}
- (void)layoutTitle:(CGRect)lane {
    NSString *kicker = _kickerLabel.text ?: @"";
    CGFloat width = [kicker sizeWithAttributes:@{NSFontAttributeName : _kickerLabel.font}].width;
    _kickerLabel.hidden = !kicker.length || width > lane.size.width;
    _titleLabel.hidden = !_titleLabel.text.length;
    CGFloat th = _titleLabel.hidden ? 0 : ceil(_titleLabel.font.lineHeight),
            kh = _kickerLabel.hidden ? 0 : ceil(_kickerLabel.font.lineHeight), gap = th > 0 && kh > 0 ? 1 : 0;
    CGFloat y = CGRectGetMidY(lane) - (th + kh + gap) / 2;
    _kickerLabel.frame = CGRectMake(CGRectGetMinX(lane), y, lane.size.width, kh);
    y += kh + gap;
    _titleLabel.frame = CGRectMake(CGRectGetMinX(lane), y, lane.size.width, th);
}
@end
