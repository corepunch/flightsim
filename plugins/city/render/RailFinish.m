#import "CityRender.h"
#import "../../buildings/src/LCBuilding.h"
#import <CoreText/CoreText.h>

static SCNMaterial *RailPhoto(NSArray<NSURL *> *roots,NSString *name,float metres) {
    SCNMaterial *material = [SCNMaterial material];
    material.name = [@"Station " stringByAppendingString:name];
    material.lightingModelName = SCNLightingModelLambert;
    material.locksAmbientWithDiffuse = YES;
    material.diffuse.contents = LCCityImage(roots,[NSString stringWithFormat:@"rail/%@.jpg",name],0);
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.diffuse.maxAnisotropy = 4;
    if (metres>0) {
        material.diffuse.contentsTransform = SCNMatrix4MakeScale(1/metres,1/metres,1);
        material.diffuse.wrapS = material.diffuse.wrapT = SCNWrapModeRepeat;
    }
    return material;
}

extern NSArray<SCNMaterial*> *LCReviewCreateRailCityInputs(void);
NSArray<SCNMaterial *> *LCRailPalette(NSArray<NSURL *> *roots,NSArray<SCNMaterial *> *city) {
    NSArray<SCNMaterial*> *s=city?@[city[7],city[8],city[11],city[LCMeshWarning]]:LCReviewCreateRailCityInputs();
    SCNMaterial *cream = LCArchitecturePhoto(@"plastered_wall_02",YES);
    cream.multiply.contents = LCCityPaint(0xf5f1d1,1);
    SCNMaterial *tactile = [s[3] copy];
    tactile.multiply.contents = LCCityPaint(0x25c6ff,1);
    NSArray *materials = @[s[0],s[1],s[2],RailPhoto(roots,@"steel",1),cream,RailPhoto(roots,@"roof",2),
             RailPhoto(roots,@"deck",2),tactile,RailPhoto(roots,@"tile",2),RailPhoto(roots,@"wall",0),
             LCCityMaterial(0xfff3cf,YES),s[1]];
    for (SCNMaterial *material in materials) LCUseVertexVisibility(material,NO);
    return materials;
}

static void RailPrint(CGContextRef ink,NSString *text,CGFloat x,CGFloat width,LCPaint *color) {
    CTFontRef font = CTFontCreateWithName(CFSTR("HelveticaNeue-Bold"),76,NULL);
    NSDictionary *attributes = @{(__bridge NSString *)kCTFontAttributeName:(__bridge id)font,
                                 (__bridge NSString *)kCTForegroundColorAttributeName:(__bridge id)color.CGColor};
    NSAttributedString *label = [[NSAttributedString alloc] initWithString:text attributes:attributes];
    CTLineRef line = CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)label);
    CGRect bounds = CTLineGetBoundsWithOptions(line,kCTLineBoundsUseGlyphPathBounds);
    CGFloat scale = fmin(1,width/fmax(1,CGRectGetWidth(bounds)));
    CGContextSaveGState(ink);
    CGContextTranslateCTM(ink,x+width/2,68);
    CGContextScaleCTM(ink,scale,scale);
    CGContextSetTextPosition(ink,-CGRectGetMidX(bounds),-CGRectGetMidY(bounds));
    CTLineDraw(line,ink);
    CGContextRestoreGState(ink);
    CFRelease(line);
    CFRelease(font);
}

SCNMaterial *LCRailNameplate(NSString *name) {
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
    CGContextRef ink = CGBitmapContextCreate(NULL,512,128,8,0,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    LCPaint *navy = [LCPaint colorWithRed:.045 green:.10 blue:.16 alpha:1];
    CGContextSetFillColorWithColor(ink,navy.CGColor);
    CGContextFillRect(ink,CGRectMake(0,0,512,128));
    CGContextSetRGBFillColor(ink,.16,.77,.93,1);
    CGContextFillRect(ink,CGRectMake(0,0,512,9));
    CGContextFillEllipseInRect(ink,CGRectMake(18,24,88,88));
    RailPrint(ink,@"H",18,88,navy);
    RailPrint(ink,name,115,380,LCCityPaint(0xffffff,1));
    SCNMaterial *material = LCCityMaterial(0xffffff,YES);
    material.name = [@"Station sign " stringByAppendingString:name];
    material.diffuse.contents = CFBridgingRelease(CGBitmapContextCreateImage(ink));
    CGContextRelease(ink);
    material.diffuse.mipFilter = SCNFilterModeLinear;
    material.diffuse.maxAnisotropy = 4;
    return material;
}
