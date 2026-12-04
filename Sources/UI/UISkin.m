#import "UI.h"

SKColor *UISkinOnAccent(void) { return UIColorWithOpacity(UIBackground, 1); }

static UIRGB Mix(UIRGB a, UIRGB b, CGFloat t) {
    return (UIRGB){ a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t };
}

// MARK: - Glow

// One blurred rounded rectangle, stretched to any size by its nine slices.
// The shape is drawn outside the bitmap and only its shadow lands inside, so
// the texture is the halo alone.
static const CGFloat GlowCore = 24;

static SKTexture *GlowTexture(CGFloat radius, CGFloat blur) {
    static NSMutableDictionary<NSString *, SKTexture *> *textures;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ textures = [NSMutableDictionary dictionary]; });
    NSString *key = [NSString stringWithFormat:@"%.1f/%.1f", radius, blur];
    @synchronized (textures) {
        if (textures[key]) return textures[key];
        const CGFloat scale = 2, margin = blur * 2, side = GlowCore + 2 * radius + 2 * margin;
        size_t pixels = (size_t)ceil(side * scale);
        CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
        CGContextRef context = CGBitmapContextCreate(NULL, pixels, pixels, 8, 0, space,
                                                     (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
        CGContextScaleCTM(context, scale, scale);
        CGColorRef white = CGColorCreate(space, (CGFloat[]){ 1, 1, 1, 1 });
        CGColorSpaceRelease(space);
        CGContextSetShadowWithColor(context, CGSizeMake(side * scale, 0), blur * scale, white);
        CGRect shape = CGRectMake(margin - side, margin, side - 2 * margin, side - 2 * margin);
        CGPathRef path = CGPathCreateWithRoundedRect(shape, radius, radius, NULL);
        CGContextAddPath(context, path);
        CGContextSetFillColorWithColor(context, white);
        CGContextFillPath(context);
        CGPathRelease(path);
        CGColorRelease(white);
        CGImageRef image = CGBitmapContextCreateImage(context);
        CGContextRelease(context);
        SKTexture *texture = [SKTexture textureWithCGImage:image];
        CGImageRelease(image);
        textures[key] = texture;
        return texture;
    }
}

// A halo of `color` around `rect`, to sit under an opaque surface.
static SKNode *Glow(CGRect rect, UIRGB color) {
    CGFloat blur = ScreenSkinGlowRadius(UIThemeStyle());
    if (blur <= 0) return nil;
    CGFloat radius = MAX(0, MIN(UICornerRadius, MIN(CGRectGetWidth(rect), CGRectGetHeight(rect)) / 2));
    CGFloat margin = blur * 2, side = GlowCore + 2 * radius + 2 * margin, edge = (margin + radius) / side;
    SKSpriteNode *glow = [SKSpriteNode spriteNodeWithTexture:GlowTexture(radius, blur) size:CGSizeMake(side, side)];
    glow.centerRect = CGRectMake(edge, edge, 1 - 2 * edge, 1 - 2 * edge);
    glow.xScale = (CGRectGetWidth(rect) + 2 * margin) / side;
    glow.yScale = (CGRectGetHeight(rect) + 2 * margin) / side;
    glow.position = RectCenter(rect);
    glow.color = UIColorWithOpacity(color, 1);
    glow.colorBlendFactor = 1;
    glow.alpha = ScreenSkinGlowOpacity;
    glow.zPosition = -0.1;
    return glow;
}

// MARK: - Controls

SKShapeNode *UISkinSurface(CGRect rect, UIButtonLook look) {
    return UISkinSurfaceWithAccent(rect, look, UIAccent);
}

SKShapeNode *UISkinSurfaceWithAccent(CGRect rect, UIButtonLook look, UIRGB accent) {
    UIRGB tint = look == UIButtonQuiet ? UIInk : accent;
    if (look != UIButtonFilled) {
        SKShapeNode *surface = UIRoundedShape(rect, UIColorWithOpacity(tint, ScreenSkinOutlineOpacity),
                                              UIColorWithOpacity(Mix(UIPanel, tint, ScreenSkinTintOpacity), 0.92));
        surface.lineWidth = ScreenSkinOutlineWidth;
        return surface;
    }
    SKShapeNode *surface = UIRoundedShape(rect, SKColor.clearColor, UIColorWithOpacity(tint, 1));
    surface.lineWidth = 0;
    SKNode *glow = Glow(rect, tint);
    if (glow) [surface addChild:glow];
    if (UIThemeStyle() == ScreenSkinHeritage) {
        // A painted plate: a dark keyline just inside its edge.
        SKShapeNode *keyline = UIRoundedShape(CGRectInset(rect, 3, 3), UIColorWithOpacity(UIBackground, 0.45), SKColor.clearColor);
        [surface addChild:keyline];
    }
    return surface;
}

SKShapeNode *UISkinToolbarFocusRing(CGRect control, UIRGB accent) {
    ScreenRect frame = ScreenToolbarFocusFrame((ScreenRect){ CGRectGetMinX(control), CGRectGetMinY(control),
                                                               CGRectGetWidth(control), CGRectGetHeight(control) });
    CGFloat radius = ScreenToolbarFocusRadius(frame, UICornerRadius);
    CGRect bounds = CGRectMake(frame.x, frame.y, frame.width, frame.height);
    SKShapeNode *ring = [SKShapeNode shapeNodeWithRect:bounds cornerRadius:radius];
    ring.strokeColor = UIColorWithOpacity(accent, ScreenSkinOutlineOpacity);
    ring.fillColor = SKColor.clearColor;
    ring.lineWidth = ScreenSkinOutlineWidth;
    return ring;
}

SKShapeNode *UISkinButton(CGRect rect, NSString *text, UIButtonLook look, CGFloat fontSize, NSUInteger lines) {
    SKShapeNode *button = UISkinSurface(rect, look);
    SKLabelNode *label = UIButtonLabel(text, fontSize, RectCenter(rect));
    label.fontColor = look == UIButtonFilled ? UISkinOnAccent() : UIColorWithOpacity(look == UIButtonQuiet ? UIInk : UIAccent, 1);
    label.numberOfLines = lines > 1 ? 0 : 1;
    label.preferredMaxLayoutWidth = MAX(1, CGRectGetWidth(rect) - 20);
    label.lineBreakMode = lines > 1 ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
    if (lines > 1) UIFitMultilineButtonLabel(label, text, lines, CGRectGetHeight(rect) - 4);
    else UIFitControlLabel(label, label.preferredMaxLayoutWidth);
    UICenterLabelVertically(label, CGRectGetMidY(rect));
    label.zPosition = 0.1;
    [button addChild:label];
    return button;
}

SKShapeNode *UISkinCard(CGRect rect, BOOL selected) {
    SKShapeNode *card = UISkinCardWithAccent(rect, selected, UIAccent);
    if (selected) card.fillColor = UIColorWithOpacity(Mix(UIPanel, UIAccent, 0.14), 0.94);
    return card;
}

SKShapeNode *UISkinCardWithAccent(CGRect rect, BOOL selected, UIRGB accent) {
    SKShapeNode *card = selected
        ? UIRoundedShape(rect, UIColorWithOpacity(accent, 0.9), UIColorWithOpacity(Mix(UIPanel, accent, 0.06), 0.94))
        : UIRoundedShape(rect, UIColorWithOpacity(UIInk, 0.22), UIColorWithOpacity(UIPanel, 0.9));
    card.lineWidth = selected ? ScreenSkinOutlineWidth : 1;
    return card;
}

static SKLabelNode *PillLabel(NSString *text, CGFloat height) {
    SKLabelNode *label = UIButtonLabel(text, MAX(11, height * 0.46), CGPointZero);
    label.fontColor = UIColorWithOpacity(UIWhite, 1);
    return label;
}

CGFloat UISkinPillWidth(NSString *text, CGFloat height) {
    return ceil(CGRectGetWidth(PillLabel(text, height).frame)) + height;
}

SKNode *UISkinPill(NSString *text, CGFloat height) {
    return UISkinPillWithAccent(text, height, UIAccent);
}

SKNode *UISkinPillWithAccent(NSString *text, CGFloat height, UIRGB accent) {
    return UISkinPillWithColors(text, height, accent, UIWhite);
}

SKNode *UISkinPillWithColors(NSString *text, CGFloat height, UIRGB accent, UIRGB textColor) {
    CGFloat width = UISkinPillWidth(text, height);
    CGRect rect = CGRectMake(-width / 2, -height / 2, width, height);
    CGPathRef path = CGPathCreateWithRoundedRect(rect, height / 2, height / 2, NULL);
    SKShapeNode *pill = [SKShapeNode shapeNodeWithPath:path];
    CGPathRelease(path);
    pill.fillColor = UIColorWithOpacity(UIWhite, 0.07);
    pill.strokeColor = UIColorWithOpacity(accent, 0.45);
    pill.lineWidth = 1;
    SKLabelNode *label = PillLabel(text, height);
    label.fontColor = UIColorWithOpacity(textColor, 1);
    UICenterLabelVertically(label, 0);
    [pill addChild:label];
    return pill;
}

SKSpriteNode *UISkinScrim(CGSize size, CGFloat opacity) {
    static SKTexture *ramp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // A column of white whose alpha eases from clear at the bottom to full at the top.
        enum { Steps = 64 };
        uint8_t pixels[Steps * 4];
        for (int i = 0; i < Steps; i++) {
            CGFloat t = (CGFloat)i / (Steps - 1);
            uint8_t alpha = (uint8_t)lround(255 * t * t * (3 - 2 * t));
            memset(&pixels[i * 4], alpha, 4);
        }
        ramp = [SKTexture textureWithData:[NSData dataWithBytes:pixels length:sizeof pixels] size:CGSizeMake(1, Steps)];
    });
    SKSpriteNode *scrim = [SKSpriteNode spriteNodeWithTexture:ramp size:size];
    scrim.anchorPoint = CGPointZero;
    scrim.color = UIColorWithOpacity(UIBackground, 1);
    scrim.colorBlendFactor = 1;
    scrim.alpha = opacity;
    return scrim;
}

SKSpriteNode *UISkinSideScrim(CGSize size, CGFloat opacity) {
    // A quarter turn about the bottom left corner lays the ramp's top along the left edge.
    SKSpriteNode *scrim = UISkinScrim(CGSizeMake(size.height, size.width), opacity);
    scrim.zRotation = M_PI_2;
    scrim.position = CGPointMake(size.width, 0);
    return scrim;
}
