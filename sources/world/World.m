#import "World.h"

@implementation WorldSurfaceRecipe
- (instancetype)init {
    if ((self = [super init])) {
        _tint = (simd_float3){1, 1, 1};
        _emissionScale = 1;
    }
    return self;
}
@end

void WorldEnumerateStaticMaterials(id<WorldRenderer> renderer, WorldStaticMaterialVisitor visitor) {
    if (!renderer || !visitor) return;
    if ([renderer respondsToSelector:@selector(enumerateStaticMaterials:)]) {
        [renderer enumerateStaticMaterials:visitor];
        return;
    }
    NSHashTable *seen=[[NSHashTable alloc] initWithOptions:NSPointerFunctionsObjectPointerPersonality capacity:0];
    [renderer.node enumerateHierarchyUsingBlock:^(SCNNode *node, BOOL *stop) {
        (void)stop;
        for (SCNMaterial *material in node.geometry.materials) {
            if ([seen containsObject:material]) continue;
            [seen addObject:material];
            visitor(node.name ?: material.name ?: @"",material);
        }
    }];
}

@implementation WorldScene {
    __weak SCNNode *_parent;
}
- (instancetype)initWithParent:(SCNNode *)parent {
    return [self initWithParent:parent device:nil];
}
- (instancetype)initWithParent:(SCNNode *)parent device:(id<MTLDevice>)device {
    if ((self = [super init])) {_parent = parent; _device=device;}
    return self;
}
- (void)setRenderer:(id<WorldRenderer>)renderer {
    if (_renderer == renderer) return;
    [_renderer.node removeFromParentNode];
    _renderer = renderer;
    if (renderer) [_parent addChildNode:renderer.node];
}
- (BOOL)takeRendererFrom:(WorldScene *)staging {
    if (!staging || staging == self || !staging.renderer) return NO;
    id<WorldRenderer> next = staging.renderer;
    staging.renderer = nil;
    self.renderer = next;
    return YES;
}
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue {
    if ([_renderer respondsToSelector:_cmd]) [_renderer bakeWithQueue:queue];
}
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    if ([_renderer respondsToSelector:_cmd]) [_renderer updateForCamera:camera viewport:viewport time:time];
}
@end
