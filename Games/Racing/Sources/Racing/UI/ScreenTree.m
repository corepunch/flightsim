#import "UI.h"
#import <CoreFoundation/CoreFoundation.h>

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
        NSURL *url = [NSBundle.mainBundle URLForResource:@"skin" withExtension:@"json" subdirectory:@"UI"];
        NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
        id root = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
        if ([root isKindOfClass:NSDictionary.class])
            json = root;
        else {
            NSLog(@"Skin: UI/skin.json is missing or unreadable");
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
        NSLog(@"Skin: no colors.%@ in UI/skin.json", name);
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
@interface TreeNode : NSObject
@property ScreenNodeKind kind;
@property NSInteger parent, columns;
@property ScreenButtonRole role;
@property double weight;
@property BOOL fullWidth;
@property BOOL clear, readable, scrolls;
@property(nonatomic, copy) NSString *identifier, *title, *kicker, *action, *icon, *dataSource;
@property(nonatomic, strong) id visible, enabled, selected;
@end
@implementation TreeNode
@end
static id TreeFlag(NSDictionary *object, NSString *key, NSString *place, NSMutableArray *problems) {
    id value = object[key];
    if (!value) return nil;
    if ([value isKindOfClass:NSString.class] && [value hasPrefix:@"$"]) return value;
    if ([value isKindOfClass:NSNumber.class] &&
        CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID())
        return value;
    [problems
        addObject:[NSString stringWithFormat:@"%@: \"%@\" must be true, false or \"$name\"", place, key]];
    return nil;
}
static void TreeRead(id json, NSInteger parent, double weight, NSMutableArray<TreeNode *> *nodes,
                     NSMutableArray<NSString *> *problems) {
    NSDictionary *o = [json isKindOfClass:NSDictionary.class] ? json : @{};
    NSString *type = [o[@"type"] isKindOfClass:NSString.class] ? o[@"type"] : @"";
    int named = ScreenNodeKindNamed(type.UTF8String);
    if (named < 0) {
        [problems addObject:[NSString stringWithFormat:@"unknown node type \"%@\"", type]];
        return;
    }
    ScreenNodeKind kind = named;
    NSString *place = TreeString(o[@"id"]) ?: TreeString(o[@"action"]) ?: type;
    if (parent >= 0 && !ScreenNodeAllowsChild(nodes[parent].kind, kind))
        [problems addObject:[NSString stringWithFormat:@"a %@ cannot go there", type]];
    for (NSString *key in o)
        if (!ScreenNodeAccepts(kind, key.UTF8String))
            [problems addObject:[NSString stringWithFormat:@"%@: a %@ has no \"%@\"", place, type, key]];
    NSString *required = [NSString stringWithUTF8String:ScreenNodeRequires(kind)];
    for (NSString *key in [required componentsSeparatedByString:@" "])
        if (key.length && !o[key])
            [problems addObject:[NSString stringWithFormat:@"%@: a %@ needs \"%@\"", place, type, key]];
    TreeNode *n = [TreeNode new];
    n.kind = kind;
    n.parent = parent;
    n.weight = weight;
    n.fullWidth = [o[@"fullWidth"] isKindOfClass:NSNumber.class] && [o[@"fullWidth"] boolValue];
    n.identifier = TreeString(o[@"id"]);
    n.title = TreeString(o[@"title"]);
    n.kicker = TreeString(o[@"kicker"]);
    n.action = TreeString(o[@"action"]);
    n.icon = TreeString(o[@"icon"]);
    n.dataSource = TreeString(o[@"dataSource"]);
    n.visible = TreeFlag(o, @"visible", place, problems);
    n.enabled = TreeFlag(o, @"enabled", place, problems);
    n.selected =
        kind == ScreenNodeMenu ? TreeString(o[@"selected"]) : TreeFlag(o, @"selected", place, problems);
    n.scrolls = [o[@"scrolls"] isKindOfClass:NSNumber.class] ? [o[@"scrolls"] boolValue] : NO;
    if (n.icon && ![n.icon hasPrefix:@"$"] && ScreenIconNamed(n.icon.UTF8String) < 0)
        [problems addObject:[NSString stringWithFormat:@"%@: unknown icon \"%@\"", place, n.icon]];
    if (TreeString(o[@"role"])) {
        int role = ScreenRoleNamed([o[@"role"] UTF8String]);
        if (role < 0)
            [problems addObject:[NSString stringWithFormat:@"%@: unknown role \"%@\"", place, o[@"role"]]];
        else
            n.role = role;
    }
    if (o[@"width"]) {
        if (![o[@"width"] isEqual:@"readable"])
            [problems addObject:[NSString stringWithFormat:@"%@: \"width\" can only be \"readable\"", place]];
        n.readable = YES;
    }
    if (kind == ScreenNodeToolbar && TreeString(o[@"style"])) {
        int style = ScreenToolbarStyleNamed([o[@"style"] UTF8String]);
        if (style < 0)
            [problems addObject:[NSString stringWithFormat:@"%@: unknown toolbar style \"%@\"", place,
                                                           o[@"style"]]];
        n.clear = style == ScreenToolbarClear;
    }
    NSArray *children = [o[@"children"] isKindOfClass:NSArray.class] ? o[@"children"] : @[];
    NSArray *weights = nil;
    if (kind == ScreenNodeUniformGrid) {
        n.columns = [o[@"columns"] isKindOfClass:NSNumber.class] ? [o[@"columns"] integerValue] : 0;
        if (n.columns < 1)
            [problems addObject:[NSString stringWithFormat:@"%@: \"columns\" is how many, 1 or more", place]];
    } else if (kind == ScreenNodeGrid) {
        id candidate = o[@"columns"];
        BOOL valid =
            [candidate isKindOfClass:NSArray.class] && [candidate count] == children.count && children.count;
        if (valid)
            for (id v in candidate)
                if (![v isKindOfClass:NSNumber.class] || [v doubleValue] <= 0) {
                    valid = NO;
                    break;
                }
        if (valid)
            weights = candidate;
        else
            [problems
                addObject:[NSString stringWithFormat:@"%@: \"columns\" lists a width for each child", place]];
    }
    NSInteger index = nodes.count;
    [nodes addObject:n];
    for (NSUInteger i = 0; i < children.count; i++)
        TreeRead(children[i], index, weights ? [weights[i] doubleValue] : 1, nodes, problems);
}
static NSArray<TreeNode *> *TreeNamed(NSString *name) {
    static NSMutableDictionary *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary new]; });
    NSArray *cached = cache[name];
    if (cached) return cached;
    NSMutableArray<NSString *> *problems = [NSMutableArray new];
    NSMutableArray<TreeNode *> *nodes = [NSMutableArray new];
    NSURL *url = [NSBundle.mainBundle URLForResource:name withExtension:@"json" subdirectory:@"UI/screens"];
    NSData *data = url ? [NSData dataWithContentsOfURL:url] : nil;
    id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    if (json)
        TreeRead(json, -1, 1, nodes, problems);
    else
        [problems addObject:@"missing or not JSON"];
    if (nodes.count && [nodes[0] kind] != ScreenNodeScreen) [problems addObject:@"the root must be a Screen"];
    if (nodes.count > 1 && [nodes[1] kind] != ScreenNodeToolbar)
        [problems addObject:@"a Screen starts with its Toolbar"];
    NSInteger top = 0, bars = 0, backs = 0;
    NSMutableSet *names = [NSMutableSet new];
    for (TreeNode *n in nodes) {
        if (n.parent == 0) {
            top++;
            if (n.kind == ScreenNodeToolbar) bars++;
        }
        if (n.kind == ScreenNodeButton && n.role == ScreenRoleBack) backs++;
        NSString *key = n.kind == ScreenNodeButton ? n.action : n.identifier;
        if (key) {
            if ([names containsObject:key])
                [problems addObject:[NSString stringWithFormat:@"\"%@\" names two nodes", key]];
            [names addObject:key];
        }
        if (n.kind == ScreenNodeList || n.kind == ScreenNodeReport)
            [problems addObject:[NSString stringWithFormat:@"%@: Arcline does not draw List or Report nodes",
                                                           n.identifier ?: @"node"]];
    }
    if (bars != 1 || top != 2) [problems addObject:@"a Screen holds one Toolbar and one body node"];
    if (backs > 1) [problems addObject:@"a Toolbar has one back button"];
    for (NSString *p in problems) NSLog(@"ScreenTree: UI/screens/%@.json: %@", name, p);
    if (problems.count) return nil;
    cache[name] = nodes;
    return nodes;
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
    NSArray<TreeNode *> *_tree;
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
            TreeNode *n = tree[i];
            NSNumber *key = @(i);
            if (n.kind == ScreenNodeToolbar) {
                _plate.hidden = n.clear;
                _divider.hidden = n.clear;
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
        TreeNode *n = _tree[index];
        if (![self flag:n.visible fallback:YES]) return YES;
        index = n.parent;
    }
    return NO;
}
- (void)bind {
    for (NSUInteger i = 0; i < _tree.count; i++) {
        TreeNode *n = _tree[i];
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
- (void)bindMenu:(NSUInteger)index node:(TreeNode *)node container:(UIView *)container {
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
        TreeNode *n = _tree[i];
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
