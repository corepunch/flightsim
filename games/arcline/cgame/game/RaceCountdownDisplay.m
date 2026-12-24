#import "RaceCountdownDisplay.h"
#import <UIKit/UIKit.h>

static SCNMaterial *CountdownMaterial(UIColor *color, CGFloat glow) {
    SCNMaterial *material = [SCNMaterial material];
    material.lightingModelName = SCNLightingModelConstant;
    material.diffuse.contents = color;
    material.emission.contents = color;
    material.emission.intensity = glow;
    return material;
}

static SCNNode *CountdownGlyph(NSString *text, BOOL start) {
    SCNText *letters = [SCNText textWithString:text extrusionDepth:8];
    letters.font = [UIFont fontWithName:@"AvenirNext-HeavyItalic" size:64] ?:
                       [UIFont systemFontOfSize:64 weight:UIFontWeightHeavy];
    letters.chamferRadius = 1.5;
    letters.flatness = .25;
    UIColor *face = start ? [UIColor colorWithRed:.52 green:1 blue:.57 alpha:1]
                          : [UIColor colorWithRed:1 green:.86 blue:.53 alpha:1];
    UIColor *edge = start ? [UIColor colorWithRed:.13 green:.72 blue:.30 alpha:1]
                          : [UIColor colorWithRed:.93 green:.53 blue:.13 alpha:1];
    UIColor *side = start ? [UIColor colorWithRed:.06 green:.29 blue:.15 alpha:1]
                          : [UIColor colorWithRed:.36 green:.17 blue:.05 alpha:1];
    SCNMaterial *front = CountdownMaterial(face, .34),
                *back = CountdownMaterial(side, .06),
                *bevel = CountdownMaterial(edge, .14);
    letters.materials = @[ front, back, back, bevel, bevel ];
    SCNNode *node = [SCNNode node];
    node.name = [@"countdown-" stringByAppendingString:text];
    SCNNode *mesh = [SCNNode nodeWithGeometry:letters];
    mesh.castsShadow = NO;
    SCNVector3 lo, hi;
    if ([mesh getBoundingBoxMin:&lo max:&hi]) {
        // Put the middle of the visible mesh at the parent's actual rotation origin.
        mesh.position = SCNVector3Make(-(lo.x + hi.x) * .5f,
                                       -(lo.y + hi.y) * .5f,
                                       -(lo.z + hi.z) * .5f);
        CGFloat size = fmin(.86 / fmax(hi.y - lo.y, 1), 1.9 / fmax(hi.x - lo.x, 1));
        node.scale = SCNVector3Make(size, size, size);
    }
    [node addChildNode:mesh];
    node.hidden = YES;
    return node;
}

@implementation RaceCountdownDisplay {
    SCNNode *_rig;
    NSArray<SCNNode *> *_glyphs;
    SCNNode *_visible;
    float _age, _duration;
}
- (instancetype)initWithCameraNode:(SCNNode *)camera {
    if ((self = [super init])) {
        _rig = [SCNNode node];
        _rig.name = @"race-countdown";
        [camera addChildNode:_rig];
        NSMutableArray<SCNNode *> *glyphs = [NSMutableArray array];
        for (NSString *text in @[ @"GO", @"1", @"2", @"3" ]) {
            SCNNode *glyph = CountdownGlyph(text, glyphs.count == 0);
            [_rig addChildNode:glyph];
            [glyphs addObject:glyph];
        }
        _glyphs = [glyphs copy];
    }
    return self;
}
- (void)showTick:(NSInteger)tick {
    if (tick < 0 || tick >= (NSInteger)_glyphs.count) return;
    [self clear];
    _age = 0;
    _duration = tick == 0 ? 1.14f : .97f;
    _visible = _glyphs[tick];
    _visible.hidden = NO;
    [self advance:0];
}
- (void)advance:(float)dt {
    if (!_visible) return;
    _age += dt;
    if (_age >= _duration) {
        [self clear];
        return;
    }
    float enter = fminf(1, _age / .105f);
    float exit = fmaxf(0, (_age / _duration - .52f) / .48f);
    float travel = exit * exit;
    float pop = .76f + .24f * (1 - (1 - enter) * (1 - enter));
    _rig.position = SCNVector3Make(0, .48f + .28f * travel, -3.8f - 6.4f * travel);
    // The top edge tips away from the viewer; no yaw or sideways roll.
    _visible.eulerAngles = SCNVector3Make(-.12f - 2.9f * travel, 0, 0);
    _rig.scale = SCNVector3Make(pop, pop, pop);
    _rig.opacity = 1 - travel;
}
- (void)clear {
    _visible.hidden = YES;
    _visible = nil;
}
@end
