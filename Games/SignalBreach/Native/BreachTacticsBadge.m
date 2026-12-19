#import "BreachTacticsBadge.h"
#import <CoreText/CoreText.h>

static SCNMaterial *BadgeMaterial(int remaining) {
    const size_t size=64;
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,size,size,8,0,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    SCNMaterial *material=[SCNMaterial material];
    material.lightingModelName=SCNLightingModelConstant;
    material.blendMode=SCNBlendModeAlpha;
    material.doubleSided=YES;
    material.readsFromDepthBuffer=YES;
    material.writesToDepthBuffer=NO;
    if (!ctx) {
        material.transparency=0;
        return material;
    }
    CGRect ring=CGRectMake(5,5,54,54);
    CGContextSetRGBFillColor(ctx,.022,.049,.062,.92);
    CGContextFillEllipseInRect(ctx,ring);
    const CGFloat green=remaining ? .96 : .81;
    const CGFloat blue=remaining ? .93 : .53;
    CGContextSetRGBStrokeColor(ctx,remaining ? .84 : 1,green,blue,1);
    CGContextSetLineWidth(ctx,3);
    CGContextStrokeEllipseInRect(ctx,ring);
    CTFontRef font=CTFontCreateWithName(CFSTR("Menlo-Bold"),38,NULL);
    NSAttributedString *label=[[NSAttributedString alloc] initWithString:[NSString stringWithFormat:@"%d",remaining]
        attributes:@{(__bridge NSString *)kCTFontAttributeName:(__bridge id)font,
                     (__bridge NSString *)kCTForegroundColorFromContextAttributeName:@YES}];
    CTLineRef line=CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)label);
    CGFloat advance=CTLineGetTypographicBounds(line,NULL,NULL,NULL);
    CGContextSetRGBFillColor(ctx,1,green,blue,1);
    CGContextSetTextMatrix(ctx,CGAffineTransformIdentity);
    CGContextSetTextPosition(ctx,(size-advance)*.5,(size-CTFontGetCapHeight(font))*.5);
    CTLineDraw(line,ctx);
    CFRelease(line);
    CFRelease(font);
    CGImageRef image=CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    material.diffuse.contents=(__bridge_transfer id)image;
    material.diffuse.mipFilter=SCNFilterModeLinear;
    return material;
}

SCNNode *BreachTacticsCreateAPBadge(void) {
    SCNNode *badge=[SCNNode nodeWithGeometry:[SCNPlane planeWithWidth:1 height:1]];
    badge.constraints=@[[SCNBillboardConstraint billboardConstraint]];
    badge.castsShadow=NO;
    badge.renderingOrder=3;
    return badge;
}

void BreachTacticsSetAPBadgeValue(SCNNode *badge,int remaining) {
    static NSMutableDictionary<NSNumber *,SCNMaterial *> *cache;
    static dispatch_once_t once;
    dispatch_once(&once,^{ cache=[NSMutableDictionary dictionary]; });
    @synchronized (cache) {
        NSNumber *key=@(remaining);
        SCNMaterial *material=cache[key];
        if (!material) cache[key]=material=BadgeMaterial(remaining);
        badge.geometry.firstMaterial=material;
    }
}
