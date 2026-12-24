#import "SpaceRender.h"
#import "Shared.h"

@implementation CapitalView

#pragma mark - Prototypes

// The asset's parts with the style's materials, matched by source material
// name. Geometry is copied from the shared ModelInfo so each style can carry
// its own materials.
+ (SCNNode *)prototypeForAsset:(NSString *)asset style:(NSString *)style {
    static NSMutableDictionary<NSString *, SCNNode *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
    NSString *key = [NSString stringWithFormat:@"%@|%@", asset, style];
    @synchronized (cache) {
        if (cache[key]) return cache[key];
        SCNNode *root = [SCNNode node];
        for (SCNNode *src in [ModelInfo capitalAsset:asset].nodes) {
            SCNGeometry *g = [src.geometry copy];
            ApplyHullStyle(g, style);
            SCNNode *n = [SCNNode nodeWithGeometry:g];
            n.name = src.name;
            n.simdTransform = src.simdTransform;
            n.castsShadow = YES;
            [root addChildNode:n];
        }
        cache[key] = root;
        return root;
    }
}

+ (instancetype)viewWithModel:(NSString *)model {
    NSArray *f = [model componentsSeparatedByString:@":"];
    if (f.count < 3 || ![f[0] isEqualToString:@"cap"]) return nil;
    return [[self alloc] initWithAsset:f[1] style:f[2]];
}

- (instancetype)initWithAsset:(NSString *)asset style:(NSString *)style {
    if ((self = [super init])) {
        _info = [ModelInfo capitalAsset:asset];
        _node = [[CapitalView prototypeForAsset:asset style:style] clone];
        _node.name = asset;
        NSMutableArray *parts = [NSMutableArray array];
        for (SCNNode *n in _node.childNodes) {
            if ([n.name isEqualToString:@"Body"]) _body = n;
            if ([ModelInfo partKindForName:n.name] >= 0) [parts addObject:n];
        }
        _parts = parts;
    }
    return self;
}

- (void)setDeadParts:(uint64_t)mask {
    if (mask == _deadParts) return;
    _deadParts = mask;
    for (NSUInteger i = 0; i < _parts.count && i < MAX_PARTS; i++) _parts[i].hidden = (mask >> i) & 1;
}

- (NSUInteger)countParts:(SubsystemKind)kind alive:(BOOL)aliveOnly {
    NSUInteger n = 0;
    const GameModelInfo *mi = _info.info;
    for (int i = 0; i < mi->numParts; i++)
        if (mi->parts[i].kind == kind && (!aliveOnly || !((_deadParts >> i) & 1))) n++;
    return n;
}

@end
