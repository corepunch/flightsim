#import "BreachTacticsBadge.h"
#import "BreachBoard.h"
#import <CoreText/CoreText.h>

static CGContextRef Canvas(size_t width,size_t height) {
    CGColorSpaceRef space=CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx=CGBitmapContextCreate(NULL,width,height,8,0,space,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(space);
    return ctx;
}

static void DrawText(CGContextRef ctx,NSString *text,CGFloat size,CGFloat x,CGFloat y) {
    CTFontRef font=CTFontCreateWithName(CFSTR("Menlo-Bold"),size,NULL);
    NSAttributedString *label=[[NSAttributedString alloc] initWithString:text
        attributes:@{(__bridge NSString *)kCTFontAttributeName:(__bridge id)font,
                     (__bridge NSString *)kCTForegroundColorFromContextAttributeName:@YES}];
    CTLineRef line=CTLineCreateWithAttributedString((__bridge CFAttributedStringRef)label);
    CGFloat advance=CTLineGetTypographicBounds(line,NULL,NULL,NULL);
    CGContextSetTextMatrix(ctx,CGAffineTransformIdentity);
    CGContextSetTextPosition(ctx,x-advance*.5,y-CTFontGetCapHeight(font)*.5);
    CTLineDraw(line,ctx);
    CFRelease(line);
    CFRelease(font);
}

static SCNMaterial *LabelMaterial(CGContextRef ctx,BOOL depthTest) {
    SCNMaterial *material=[SCNMaterial material];
    material.lightingModelName=SCNLightingModelConstant;
    material.blendMode=SCNBlendModeAlpha;
    material.readsFromDepthBuffer=depthTest;
    material.writesToDepthBuffer=NO;
    material.diffuse.contents=(__bridge_transfer id)CGBitmapContextCreateImage(ctx);
    material.diffuse.mipFilter=SCNFilterModeLinear;
    CGContextRelease(ctx);
    return material;
}

SCNPlane *BreachTacticsGoalLabel(NSString *text) {
    CGContextRef ctx=Canvas(256,64);
    if (!ctx) return nil;
    CGContextSetRGBFillColor(ctx,1,.85,.54,1);
    DrawText(ctx,text,26,128,32);
    SCNPlane *plane=[SCNPlane planeWithWidth:128 height:32];
    plane.firstMaterial=LabelMaterial(ctx,NO);
    return plane;
}

// MARK: - Action points

// Diagonal steps can reach every cell in an AP-radius square.
enum { BadgeSpan=2*BreachTacticsMaxAP+1, MaxBadges=BreachTacticsMaxLevels*BadgeSpan*BadgeSpan,
       BadgeTiles=8 };
_Static_assert(BreachTacticsMaxAP<=BadgeTiles,"Expand the badge atlas for additional AP values");

static SCNMaterial *BadgeAtlas(void) {
    CGContextRef ctx=Canvas(64*BadgeTiles,64);
    if (!ctx) return nil;
    for (int ap=0;ap<BreachTacticsMaxAP;ap++) {
        CGRect ring=CGRectMake(64*ap+5,5,54,54);
        CGContextSetRGBFillColor(ctx,.022,.049,.062,.92);
        CGContextFillEllipseInRect(ctx,ring);
        const CGFloat green=ap ? .96 : .81, blue=ap ? .93 : .53;
        CGContextSetRGBStrokeColor(ctx,ap ? .84 : 1,green,blue,1);
        CGContextSetLineWidth(ctx,3);
        CGContextStrokeEllipseInRect(ctx,ring);
        CGContextSetRGBFillColor(ctx,1,green,blue,1);
        DrawText(ctx,@(ap).stringValue,38,64*ap+32,32);
    }
    return LabelMaterial(ctx,YES);
}

@implementation BreachTacticsBadges {
    SCNMaterial *_atlas;
    simd_float3 _centers[MaxBadges], _right, _up;
    int _remaining[MaxBadges], _count;
}

- (void)showMoves:(const BreachTactics *)game unit:(int)unit fog:(const BreachTacticsFog *)fog {
    BreachTacticsCell cells[MaxBadges];
    const int count=BreachTacticsReachable(game,unit,cells,_remaining,MaxBadges);
    _count=0;
    for (int i=0;i<count;i++) {
        if (BreachTacticsVisibility(fog,game->map,cells[i])!=BreachVisible) continue;
        _centers[_count]=BreachBoardCenter(game->map,cells[i],.19f);
        _remaining[_count++]=_remaining[i];
    }
    [self rebuild];
}

// A pan changes only the camera. All badges share one mesh and one atlas,
// with their corners updated together when zoom or camera orientation changes.
- (void)faceRight:(simd_float3)right up:(simd_float3)up diameter:(float)diameter {
    right*=diameter*.5f;
    up*=diameter*.5f;
    if (simd_equal(_right,right) && simd_equal(_up,up)) return;
    _right=right;
    _up=up;
    if (!self.hidden) [self rebuild];
}

- (void)rebuild {
    if (!_count) { self.geometry=nil; return; }
    if (!_atlas) _atlas=BadgeAtlas();
    if (!_atlas) return;
    SCNVector3 vertices[4*MaxBadges];
    CGPoint uv[4*MaxBadges];
    uint16_t indices[6*MaxBadges];
    for (int i=0;i<_count;i++) {
        int base=i*4;
        for (int j=0;j<4;j++) {
            int x=j&1, y=j>>1;
            vertices[base+j]=SCNVector3FromFloat3(_centers[i]+(x?_right:-_right)+(y?_up:-_up));
            uv[base+j]=CGPointMake((_remaining[i]+x)/(CGFloat)BadgeTiles,1-y);
        }
        uint16_t quad[]={base,base+1,base+2,base+2,base+1,base+3};
        memcpy(indices+6*i,quad,sizeof quad);
    }
    SCNGeometrySource *positions=[SCNGeometrySource geometrySourceWithVertices:vertices count:4*_count];
    SCNGeometrySource *coords=[SCNGeometrySource geometrySourceWithTextureCoordinates:uv count:4*_count];
    NSData *data=[NSData dataWithBytes:indices length:6*_count*sizeof(*indices)];
    SCNGeometryElement *faces=[SCNGeometryElement geometryElementWithData:data
        primitiveType:SCNGeometryPrimitiveTypeTriangles primitiveCount:2*_count bytesPerIndex:sizeof(*indices)];
    SCNGeometry *mesh=[SCNGeometry geometryWithSources:@[positions,coords] elements:@[faces]];
    mesh.firstMaterial=_atlas;
    self.geometry=mesh;
}
@end
