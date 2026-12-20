#import "Common.h"

@interface ScreenTreeNode ()
@property (nonatomic) ScreenNodeKind kind;
@property (nonatomic) NSInteger parent;
@property (nonatomic, copy) NSString *identifier, *title, *kicker, *action, *icon, *dataSource;
@property (nonatomic) id visible, enabled, selected;
@property (nonatomic) ScreenButtonRole role;
@property (nonatomic) ScreenToolbarStyle toolbarStyle;
@property (nonatomic) NSInteger columns;
@property (nonatomic) BOOL fullWidth;
@property (nonatomic) CGFloat weight;
@property (nonatomic) BOOL readable, scrolls, fitted;
@end

@implementation ScreenTreeNode
@end

static BOOL IsBinding(id value) { return [value isKindOfClass:NSString.class] && [value hasPrefix:@"$"]; }

// "$name" or a boolean; anything else is a fault.
static id FlagValue(id json, NSString *key, NSString *where, NSMutableArray<NSString *> *problems) {
    id value = json[key];
    if (!value) return nil;
    if (IsBinding(value) || value == (id)kCFBooleanTrue || value == (id)kCFBooleanFalse) return value;
    [problems addObject:[NSString stringWithFormat:@"%@: \"%@\" must be true, false or \"$name\"", where, key]];
    return nil;
}

@implementation ScreenTree

+ (instancetype)named:(NSString *)name {
    NSMutableArray<NSString *> *problems = [NSMutableArray array];
    NSURL *url = FSURL(@"ui/screens", name, @"json");
    id json = url ? FSJSON(url) : nil;
    if (!json) [problems addObject:@"missing or not JSON"];
    ScreenTree *tree = json ? [self treeWithJSON:json problems:problems] : nil;
    for (NSString *problem in problems) NSLog(@"ScreenTree: UI/screens/%@.json: %@", name, problem);
    return tree;
}

+ (instancetype)treeWithJSON:(id)json problems:(NSMutableArray<NSString *> *)problems {
    NSUInteger before = problems.count;
    NSMutableArray<ScreenTreeNode *> *nodes = [NSMutableArray array];
    [self read:json parent:-1 weight:0 into:nodes problems:problems];
    if (nodes.count && nodes[0].kind != ScreenNodeScreen) [problems addObject:@"the root must be a Screen"];
    NSUInteger toolbars = 0, bodies = 0, backs = 0;
    NSMutableSet<NSString *> *names = [NSMutableSet set];
    for (ScreenTreeNode *node in nodes) {
        if (node.parent == 0) node.kind == ScreenNodeToolbar ? toolbars++ : bodies++;
        if (node.kind == ScreenNodeButton && node.role == ScreenRoleBack) backs++;
        NSString *name = node.kind == ScreenNodeButton ? node.action : node.identifier;
        if (!name) continue;
        if ([names containsObject:name]) [problems addObject:[NSString stringWithFormat:@"\"%@\" names two nodes", name]];
        [names addObject:name];
    }
    if (nodes.count > 1 && nodes[1].kind != ScreenNodeToolbar) [problems addObject:@"a Screen starts with its Toolbar"];
    if (toolbars != 1 || bodies != 1) [problems addObject:@"a Screen holds one Toolbar and one body node"];
    if (backs > 1) [problems addObject:@"a Toolbar has one back button"];
    if (problems.count > before) return nil;
    ScreenTree *tree = [self new];
    tree->_nodes = [nodes copy];
    return tree;
}

+ (void)read:(id)json parent:(NSInteger)parent weight:(CGFloat)weight into:(NSMutableArray<ScreenTreeNode *> *)nodes
    problems:(NSMutableArray<NSString *> *)problems {
    NSString *type = JSONString(json, @"type");
    int kind = ScreenNodeKindNamed(type.UTF8String);
    if (![json isKindOfClass:NSDictionary.class] || kind < 0) {
        [problems addObject:[NSString stringWithFormat:@"unknown node type \"%@\"", type ?: @""]];
        return;
    }
    NSString *where = JSONString(json, @"id") ?: JSONString(json, @"action") ?: type;
    if (parent >= 0 && !ScreenNodeAllowsChild(nodes[parent].kind, kind))
        [problems addObject:[NSString stringWithFormat:@"%@ cannot hold a %@", @(ScreenNodeKindNames[nodes[parent].kind]), type]];
    for (NSString *key in json) {
        if (!ScreenNodeAccepts(kind, key.UTF8String))
            [problems addObject:[NSString stringWithFormat:@"%@: a %@ has no \"%@\"", where, type, key]];
    }
    for (NSString *key in [@(ScreenNodeRequires(kind)) componentsSeparatedByString:@" "]) {
        if (key.length && !json[key]) [problems addObject:[NSString stringWithFormat:@"%@: a %@ needs \"%@\"", where, type, key]];
    }

    ScreenTreeNode *node = [ScreenTreeNode new];
    node.kind = kind;
    node.parent = parent;
    node.weight = weight;
    node.fullWidth = JSONBool(json, @"fullWidth", NO);
    node.identifier = JSONString(json, @"id");
    node.title = JSONString(json, @"title");
    node.kicker = JSONString(json, @"kicker");
    node.action = JSONString(json, @"action");
    node.icon = JSONString(json, @"icon");
    node.dataSource = JSONString(json, @"dataSource");
    node.visible = FlagValue(json, @"visible", where, problems);
    node.enabled = FlagValue(json, @"enabled", where, problems);
    node.selected = FlagValue(json, @"selected", where, problems);
    node.scrolls = JSONBool(json, @"scrolls", false);
    if (node.icon && !IsBinding(node.icon) && ScreenIconNamed(node.icon.UTF8String) < 0)
        [problems addObject:[NSString stringWithFormat:@"%@: unknown icon \"%@\"", where, node.icon]];
    NSString *role = JSONString(json, @"role");
    if (role && ScreenRoleNamed(role.UTF8String) < 0)
        [problems addObject:[NSString stringWithFormat:@"%@: unknown role \"%@\"", where, role]];
    node.role = role ? MAX(0, ScreenRoleNamed(role.UTF8String)) : ScreenRoleAction;
    id width = json[@"width"];
    if (width && ![width isEqual:@"readable"])
        [problems addObject:[NSString stringWithFormat:@"%@: \"width\" can only be \"readable\"", where]];
    node.readable = width != nil;
    NSString *style = JSONString(json, @"style");
    if (kind == ScreenNodeToolbar) {
        if (style && ScreenToolbarStyleNamed(style.UTF8String) < 0)
            [problems addObject:[NSString stringWithFormat:@"%@: unknown toolbar style \"%@\"", where, style]];
        node.toolbarStyle = style ? MAX(0, ScreenToolbarStyleNamed(style.UTF8String)) : ScreenToolbarPlain;
    } else if (style) {
        if (![style isEqualToString:@"fitted"])
            [problems addObject:[NSString stringWithFormat:@"%@: a List's \"style\" can only be \"fitted\"", where]];
        node.fitted = YES;
    }
    NSInteger index = (NSInteger)nodes.count;
    [nodes addObject:node];

    NSArray *children = [json[@"children"] isKindOfClass:NSArray.class] ? json[@"children"] : @[];
    id columns = json[@"columns"];
    NSArray<NSNumber *> *weights = nil;
    if (kind == ScreenNodeUniformGrid) {
        node.columns = JSONInt(json, @"columns", 0);
        if (node.columns < 1) [problems addObject:[NSString stringWithFormat:@"%@: \"columns\" is how many, 1 or more", where]];
    } else if (kind == ScreenNodeGrid) {
        // One relative width for each column.
        weights = [columns isKindOfClass:NSArray.class] ? columns : nil;
        for (id value in weights) if (![value isKindOfClass:NSNumber.class] || [value doubleValue] <= 0) weights = nil;
        if (weights.count != children.count || !weights.count) {
            [problems addObject:[NSString stringWithFormat:@"%@: \"columns\" lists a width for each child", where]];
            weights = nil;
        }
    }
    for (NSUInteger i = 0; i < children.count; i++)
        [self read:children[i] parent:index weight:weights ? weights[i].doubleValue : 1 into:nodes problems:problems];
}

@end

// MARK: - Layout

BOOL ScreenTreeNodeHidden(NSArray<ScreenTreeNode *> *nodes, NSUInteger index, BOOL (^visible)(ScreenTreeNode *)) {
    for (NSInteger i = (NSInteger)index; i >= 0; i = nodes[i].parent)
        if (!visible(nodes[i])) return YES;
    return NO;
}

ScreenChrome ScreenTreeSolveNodes(NSArray<ScreenTreeNode *> *nodes, ScreenNode *solved, CGSize size, ScreenEdges safe,
                                  BOOL (^visible)(ScreenTreeNode *), CGFloat (^width)(NSUInteger index, BOOL hidden)) {
    for (NSUInteger i = 0; i < nodes.count; i++) {
        ScreenTreeNode *node = nodes[i];
        BOOL hidden = !visible(node) || (node.parent >= 0 && solved[node.parent].hidden);
        solved[i] = (ScreenNode){
            .kind = node.kind, .parent = (int)node.parent, .role = node.role, .columns = (int)node.columns,
            .weight = node.weight, .fullWidth = node.fullWidth, .hidden = hidden, .readable = node.readable, .scrolls = node.scrolls,
        };
        solved[i].contentWidth = width(i, hidden);
    }
    return ScreenTreeSolve(solved, (int)nodes.count, size.width, size.height, safe);
}

@implementation ScreenTreeLayout {
    NSMutableData *_solved;     // ScreenNode per tree node
}

- (BOOL)flag:(id)value fallback:(BOOL)fallback {
    if (!value) return fallback;
    if (IsBinding(value)) {
        id bound = _values[[value substringFromIndex:1]];
        return [bound respondsToSelector:@selector(boolValue)] ? [bound boolValue] : NO;
    }
    return [value boolValue];
}

// A written text is a catalog key; "$name" takes the screen's value instead.
- (NSString *)text:(NSString *)written {
    if (!written.length) return nil;
    if (!IsBinding(written)) return L10n(written);
    id bound = _values[[written substringFromIndex:1]];
    return [bound isKindOfClass:NSString.class] && [bound length] ? bound : nil;
}

- (instancetype)initWithTree:(ScreenTree *)tree values:(NSDictionary<NSString *, id> *)values
                        size:(CGSize)size safe:(ScreenEdges)safe
                     measure:(CGFloat (^)(ScreenTreeNode *node, NSString *text))measure {
    if (!(self = [super init])) return nil;
    _tree = tree;
    _values = [values copy] ?: @{};
    NSUInteger count = tree.nodes.count;
    _solved = [NSMutableData dataWithLength:sizeof(ScreenNode) * MAX(count, (NSUInteger)1)];
    _chrome = ScreenTreeSolveNodes(tree.nodes, _solved.mutableBytes, size, safe, ^BOOL(ScreenTreeNode *node) {
        return [self flag:node.visible fallback:YES];
    }, ^CGFloat(NSUInteger index, BOOL hidden) {
        ScreenTreeNode *node = tree.nodes[index];
        BOOL measured = node.kind == ScreenNodeButton || node.kind == ScreenNodeReadout || node.kind == ScreenNodeToolbar;
        NSString *text = measured ? [self titleAt:index] : nil;
        return text.length && measure && !hidden ? measure(node, text) : 0;
    });
    return self;
}

- (const ScreenNode *)solved:(NSUInteger)index {
    return index < _tree.nodes.count ? (const ScreenNode *)_solved.bytes + index : NULL;
}

- (ScreenRect)frameAt:(NSUInteger)index {
    const ScreenNode *node = [self solved:index];
    return node ? node->frame : (ScreenRect){ 0, 0, 0, 0 };
}
- (BOOL)hiddenAt:(NSUInteger)index { const ScreenNode *node = [self solved:index]; return !node || node->hidden; }
- (BOOL)collapsedAt:(NSUInteger)index { const ScreenNode *node = [self solved:index]; return node && node->collapsed; }
- (BOOL)enabledAt:(NSUInteger)index {
    return index < _tree.nodes.count && [self flag:_tree.nodes[index].enabled fallback:YES];
}
- (BOOL)selectedAt:(NSUInteger)index {
    return index < _tree.nodes.count && [self flag:_tree.nodes[index].selected fallback:NO];
}

- (NSInteger)selectionAt:(NSUInteger)index {
    id written = index < _tree.nodes.count ? _tree.nodes[index].selected : nil;
    id bound = IsBinding(written) ? _values[[written substringFromIndex:1]] : nil;
    return [bound isKindOfClass:NSNumber.class] ? [bound integerValue] : -1;
}

- (NSString *)titleAt:(NSUInteger)index {
    if (index >= _tree.nodes.count) return nil;
    ScreenTreeNode *node = _tree.nodes[index];
    if (node.kind != ScreenNodeReadout) return [self text:node.title];
    id value = _values[node.dataSource];
    return [value isKindOfClass:NSString.class] ? value : [value description];
}

- (NSString *)kickerAt:(NSUInteger)index {
    return index < _tree.nodes.count ? [self text:_tree.nodes[index].kicker] : nil;
}

- (ScreenIcon)iconAt:(NSUInteger)index {
    if (index >= _tree.nodes.count) return ScreenIconNext;
    NSString *written = _tree.nodes[index].icon;
    NSString *name = IsBinding(written) ? _values[[written substringFromIndex:1]] : written;
    int icon = [name isKindOfClass:NSString.class] ? ScreenIconNamed(name.UTF8String) : -1;
    return icon < 0 ? ScreenIconNext : (ScreenIcon)icon;
}

- (NSUInteger)indexOf:(NSString *)name {
    NSArray<ScreenTreeNode *> *nodes = _tree.nodes;
    for (NSUInteger i = 0; i < nodes.count; i++) {
        NSString *own = nodes[i].kind == ScreenNodeButton ? nodes[i].action : nodes[i].identifier;
        if ([own isEqualToString:name]) return i;
    }
    return NSNotFound;
}

@end
