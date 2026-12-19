#import "World.h"

@implementation WorldScene {
    __weak SCNNode *_parent;
}
- (instancetype)initWithParent:(SCNNode *)parent {
    if ((self = [super init])) _parent = parent;
    return self;
}
- (void)setRenderer:(id<WorldRenderer>)renderer {
    if (_renderer == renderer) return;
    [_renderer.node removeFromParentNode];
    _renderer = renderer;
    if (renderer) [_parent addChildNode:renderer.node];
}
- (void)bakeWithQueue:(id<MTLCommandQueue>)queue {
    if ([_renderer respondsToSelector:_cmd]) [_renderer bakeWithQueue:queue];
}
- (void)updateForCamera:(SCNNode *)camera viewport:(CGSize)viewport time:(double)time {
    if ([_renderer respondsToSelector:_cmd]) [_renderer updateForCamera:camera viewport:viewport time:time];
}
@end
