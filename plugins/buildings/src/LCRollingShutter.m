#import "LCRollingShutter.h"

@implementation LCRollingShutter {
    float _height;
}

- (instancetype)initWithNode:(SCNNode *)node height:(float)height {
    if ((self = [super init])) {
        _height = height;
        _node = node;
        // Keep the pitch of visible slats. Hidden slats collapse into the header.
        node.geometry.shaderModifiers = @{SCNShaderModifierEntryPointGeometry:
            @"#pragma arguments\nfloat gateLift;\nfloat gateHeight;\n#pragma body\n"
             "_geometry.position.y = min(_geometry.position.y + gateLift, gateHeight);"};
        [node.geometry setValue:@(height) forKey:@"gateHeight"];
        [self setOpen:0];
    }
    return self;
}

- (void)setOpen:(float)fraction {
    float t = fmaxf(0, fminf(1, fraction));
    _node.hidden = t == 1;
    [_node.geometry setValue:@(t * _height) forKey:@"gateLift"];
}
@end
