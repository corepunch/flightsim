#import "HUDPainter.h"
#import <SpriteKit/SpriteKit.h>
#import <objc/runtime.h>
#import <TargetConditionals.h>
#import <math.h>

typedef struct { __unsafe_unretained SKNode *node; double z; float alpha; unsigned order; } Item;
enum { MaxNodes=1024, MaxQuads=8192, MaxBatches=1024, MaxDepth=64 };
static int Order(const void *l,const void *r){
    const Item *a=l,*b=r;return a->z<b->z?-1:a->z>b->z?1:(a->order>b->order)-(a->order<b->order);
}
static bool RGBA(SKColor *c,CGFloat alpha,uint32_t *out){
    CGFloat r,g,b,a;
#if TARGET_OS_OSX
    c=[c colorUsingColorSpace:NSColorSpace.extendedLinearSRGBColorSpace];if(!c)return false;
    [c getRed:&r green:&g blue:&b alpha:&a];
#else
    CGColorSpaceRef space=CGColorSpaceCreateWithName(kCGColorSpaceExtendedLinearSRGB);
    CGColorRef linear=CGColorCreateCopyByMatchingToColorSpace(space,kCGRenderingIntentDefault,c.CGColor,NULL);
    CGColorSpaceRelease(space);if(!linear)return false;
    const CGFloat *v=CGColorGetComponents(linear);if(CGColorGetNumberOfComponents(linear)!=4){CGColorRelease(linear);return false;}
    r=v[0];g=v[1];b=v[2];a=v[3];CGColorRelease(linear);
#endif
    if(!isfinite(r)||!isfinite(g)||!isfinite(b)||!isfinite(a)||r<0||g<0||b<0||r>1||g>1||b>1)return false;
    *out=(uint32_t)lround(r*255)|((uint32_t)lround(g*255)<<8)|((uint32_t)lround(b*255)<<16)|((uint32_t)lround(a*alpha*255)<<24);return true;
}
static bool Near(CGFloat a,CGFloat b){return fabs(a-b)<.0001;}
static BOOL SimpleContainer(SKNode *n){
    // Accept project SKNode subclasses, not built-in rendering types like
    // SKVideoNode, SKEmitterNode, SKLightNode or an unknown future SDK node.
    Class c=n.class;
    while(c!=SKNode.class){
        if(!c||[NSBundle bundleForClass:c]==[NSBundle bundleForClass:SKNode.class])return NO;
        c=class_getSuperclass(c);
    }
    return YES;
}
@implementation HUDSceneSnapshot{
    NSMutableData *_items,*_quadSpace,*_batchSpace;
    NSString *_unsupported;
    NSUInteger _visited;
}
- (NSString *)unsupported{return _unsupported;}
- (instancetype)init{if((self=[super init])){
    _items=[NSMutableData data];_quadSpace=[NSMutableData dataWithLength:MaxQuads*sizeof(HUDQuad)];
    _batchSpace=[NSMutableData dataWithLength:MaxBatches*sizeof(HUDBatch)];}return self;}
- (BOOL)fail:(NSString*)reason{_unsupported=reason;return NO;}
- (BOOL)collect:(SKNode*)n into:(NSMutableData*)items z:(double)z alpha:(float)alpha depth:(unsigned)depth{
    if(n.hidden||n.alpha==0)return YES;
    if(depth>MaxDepth||++_visited>MaxNodes)return [self fail:@"scene traversal budget"];
    z+=n.zPosition;alpha*=n.alpha;
    if(!isfinite(z)||!isfinite(alpha)||alpha<0||alpha>1)return [self fail:@"invalid transform/opacity"];
    bool crop=[n isKindOfClass:SKCropNode.class];
    if(crop||[n isKindOfClass:SKSpriteNode.class]||[n isKindOfClass:SKShapeNode.class]||[n isKindOfClass:SKLabelNode.class]){
        Item item={n,z,alpha,(unsigned)_visited};[items appendBytes:&item length:sizeof(item)];
    }else if(!SimpleContainer(n))return [self fail:NSStringFromClass(n.class)];
    // Crops group descendants as one layer at the parent's painter depth.
    if(!crop)for(SKNode *child in n.children)if(![self collect:child into:items z:z alpha:alpha depth:depth+1])return NO;
    return YES;
}
- (BOOL)mask:(SKCropNode*)crop scene:(SKScene*)scene clip:(HUDClip*)clip{
    SKShapeNode *s=(SKShapeNode*)crop.maskNode;uint32_t f,t;
    if(![s isKindOfClass:SKShapeNode.class]||s.hidden||s.alpha!=1||s.children.count||!s.path||s.fillShader||s.strokeShader||
       s.fillTexture||s.strokeTexture||!RGBA(s.fillColor,1,&f)||!RGBA(s.strokeColor,1,&t)||(f>>24)!=255||(t>>24)!=0)return [self fail:@"unsupported crop mask"];
    CGRect r=CGPathGetPathBoundingBox(s.path);bool rect=CGPathIsRect(s.path,NULL);
    if(!rect){CGPathRef ellipse=CGPathCreateWithEllipseInRect(r,NULL);bool circle=CGPathEqualToPath(s.path,ellipse);
        CGPathRelease(ellipse);if(!circle)return [self fail:@"non-rectangle/ellipse crop"];}
    CGAffineTransform m=CGAffineTransformTranslate(CGAffineTransformIdentity,s.position.x,s.position.y);
    m=CGAffineTransformRotate(m,s.zRotation);m=CGAffineTransformScale(m,s.xScale,s.yScale);
    CGPoint (^point)(CGFloat,CGFloat)=^CGPoint(CGFloat x,CGFloat y){return [crop convertPoint:CGPointApplyAffineTransform(CGPointMake(x,y),m) toNode:scene];};
    CGPoint o=point(r.origin.x,r.origin.y),a=point(CGRectGetMaxX(r),r.origin.y),b=point(r.origin.x,CGRectGetMaxY(r));
    CGFloat ax=a.x-o.x,ay=a.y-o.y,bx=b.x-o.x,by=b.y-o.y;
    if(rect){
        if(!((Near(ay,0)&&Near(bx,0))||(Near(ax,0)&&Near(by,0))))return [self fail:@"rotated rectangle crop"];
        CGFloat x2=o.x+ax+bx,y2=o.y+ay+by;
        clip->left=MAX(clip->left,MIN(o.x,x2));clip->bottom=MAX(clip->bottom,MIN(o.y,y2));
        clip->right=MIN(clip->right,MAX(o.x,x2));clip->top=MIN(clip->top,MAX(o.y,y2));
    }else{
        CGFloat w=hypot(ax,ay),h=hypot(bx,by);if(!Near(w,h)||fabs(ax*bx+ay*by)>.0001*MAX(1,w*h)||clip->radius>=0)return [self fail:@"nested/elliptical circle crop"];
        clip->cx=o.x+(ax+bx)*.5;clip->cy=o.y+(ay+by)*.5;clip->radius=w*.5;
    }
    return YES;
}
- (void)transform:(SKNode*)n from:(uint32_t)start list:(HUDList*)list scene:(SKScene*)scene {
    CGPoint o=[n convertPoint:CGPointZero toNode:scene],a=[n convertPoint:CGPointMake(1,0) toNode:scene],b=[n convertPoint:CGPointMake(0,1) toNode:scene];
    CGFloat ax=a.x-o.x,ay=a.y-o.y,bx=b.x-o.x,by=b.y-o.y;
    for(uint32_t i=start;i<list->quadCount;i++){
        HUDQuad v=list->quads[i];HUDQuad *q=&list->quads[i];q->x=o.x+ax*v.x+bx*v.y;q->y=o.y+ay*v.x+by*v.y;
        q->ax=ax*v.ax+bx*v.ay;q->ay=ay*v.ax+by*v.ay;q->bx=ax*v.bx+bx*v.by;q->by=ay*v.bx+by*v.by;
        if(!isfinite(q->x)||!isfinite(q->y)||!isfinite(q->ax)||!isfinite(q->ay)||!isfinite(q->bx)||!isfinite(q->by))list->invalid=true;
    }
}
- (BOOL)emitChildren:(SKNode*)owner scene:(SKScene*)scene alpha:(float)alpha clip:(HUDClip)clip
                list:(HUDList*)list assets:(id<HUDSceneAssets>)assets depth:(unsigned)depth {
    if(depth>MaxDepth)return [self fail:@"crop depth exceeded"];
    NSMutableData *items=depth?[NSMutableData data]:_items;items.length=0;
    for(SKNode *child in owner.children)if(![self collect:child into:items z:0 alpha:alpha depth:depth])return NO;
    Item *data=items.mutableBytes;size_t count=items.length/sizeof(*data);if(count>1)qsort(data,count,sizeof(*data),Order);
    for(size_t i=0;i<count;i++){
        SKNode *n=data[i].node;CGFloat opacity=data[i].alpha;uint32_t start=list->quadCount;
        if([n isKindOfClass:SKCropNode.class]){
            HUDClip c=clip;if(![self mask:(id)n scene:scene clip:&c]||![self emitChildren:n scene:scene alpha:opacity clip:c list:list assets:assets depth:depth+1])return NO;
            continue;
        }else if([n isKindOfClass:SKSpriteNode.class]){
            SKSpriteNode *s=(id)n;uint32_t rgba,index=HUD_NO_TEXTURE;CGRect uv=CGRectMake(0,0,1,1);
            if(s.shader||s.normalTexture||s.lightingBitMask||s.blendMode!=SKBlendModeAlpha||
               !CGRectEqualToRect(s.centerRect,CGRectMake(0,0,1,1))||(s.texture&&s.colorBlendFactor!=0))
                return [self fail:@"unsupported sprite shader/blend/nine-slice"];
            if(!RGBA(s.texture?SKColor.whiteColor:s.color,opacity,&rgba))return [self fail:@"sprite color gamut"];
            if(s.texture&&![assets resolveTexture:s.texture index:&index uv:&uv])return [self fail:@"sprite texture not bound"];
            HUDQuad q={.x=-s.anchorPoint.x*s.size.width,.y=-s.anchorPoint.y*s.size.height,.ax=s.size.width,.by=s.size.height,
                .u0=uv.origin.x,.v0=uv.origin.y,.u1=CGRectGetMaxX(uv),.v1=CGRectGetMaxY(uv),.rgba=rgba};
            if(!HUDListDraw(list,q,s.texture?HUDPremultipliedTexture:HUDSolid,index,clip))return [self fail:@"draw-list rejected sprite"];
        }else if([n isKindOfClass:SKLabelNode.class]){
            if(![assets appendLabel:(id)n alpha:opacity clip:clip to:list])return [self fail:@"unsupported glyph/layout"];
        }else if([n isKindOfClass:SKShapeNode.class]){
            if(![assets appendShape:(id)n alpha:opacity clip:clip to:list])return [self fail:@"unsupported shape"];
        }
        [self transform:n from:start list:list scene:scene];if(list->invalid)return [self fail:@"invalid draw packet"];
    }
    return YES;
}
- (HUDPacket*)capture:(SKScene*)scene assets:(id<HUDSceneAssets>)assets{
    if(!NSThread.isMainThread)return nil;
    _unsupported=nil;_visited=0;
    uint32_t bg=0;
    if(!scene||!assets||!RGBA(scene.backgroundColor,1,&bg)||(bg>>24)||scene.camera||scene.shouldEnableEffects||
       !CGPointEqualToPoint(scene.anchorPoint,CGPointZero)||scene.hidden||scene.alpha!=1||scene.filter||scene.shader){
        [self fail:@"unsupported scene effects/camera/anchor/background"];return nil;}
    HUDCanvas c={scene.size.width,scene.size.height};HUDList l;
    if(!HUDListBegin(&l,c,_quadSpace.mutableBytes,MaxQuads,_batchSpace.mutableBytes,MaxBatches)||
       ![self emitChildren:scene scene:scene alpha:1 clip:HUDViewportClip(c) list:&l assets:assets depth:0])return nil;
    return [HUDPacket packetFromList:&l textures:assets.packetTextures];
}
@end
