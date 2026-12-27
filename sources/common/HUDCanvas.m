#import "Common.h"
#if TARGET_OS_OSX
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

// Dynamic triangles share a draw until a clip or static mesh changes.
@implementation FXHUDCanvas {
    FXHUDGlyphs *_font;
    id<MTLDevice> _device;
    NSMutableArray<id<MTLBuffer>> *_meshes;
    NSMutableData *_stream, *_batches;
    CGRect _clip;
}
- (instancetype)initWithGlyphs:(FXHUDGlyphs *)glyphs device:(id<MTLDevice>)device {
    if (!(self=[super init])) return nil;
    _device=device; _meshes=[NSMutableArray array];
    _font=glyphs; _batches=[NSMutableData data];
    return self;
}
- (NSData *)vertices { return _stream; }
- (NSData *)runs { return _batches; }
- (void)beginFrame:(CGSize)size {
    _size=size; _thumbnail=nil;
    // Do not keep overview-sized storage behind the small live radar.
    if (!_stream || _stream.length>512*1024) _stream=[NSMutableData data];
    else _stream.length=0;
    _batches.length=0;
    [_meshes removeAllObjects];
    [self resetClip];
}
- (void)clip:(CGRect)rect { _clip=CGRectIntersection((CGRect){CGPointZero,_size},rect); }
- (void)resetClip { _clip=(CGRect){CGPointZero,_size}; }
- (FXHUDVertex *)reserve:(NSUInteger)n {
    NSUInteger start=_stream.length/sizeof(FXHUDVertex);
    NSUInteger count=_batches.length/sizeof(FXHUDRun);
    FXHUDRun *runs=_batches.mutableBytes;
    if (count && !runs[count-1].mesh && CGRectEqualToRect(_clip,runs[count-1].clip)) runs[count-1].count+=n;
    else {
        FXHUDRun run={_clip,start,n};
        [_batches appendBytes:&run length:sizeof(run)];
    }
    [_stream increaseLengthBy:n*sizeof(FXHUDVertex)];
    return (FXHUDVertex *)_stream.mutableBytes+start;
}
static inline FXHUDVertex Solid(CGPoint point,uint32_t color) {
    return (FXHUDVertex){point.x,point.y,UINT16_MAX,0,color};
}
- (void)triangle:(CGPoint)a b:(CGPoint)b c:(CGPoint)c color:(uint32_t)rgba {
    FXHUDVertex *v=[self reserve:3];
    v[0]=Solid(a,rgba); v[1]=Solid(b,rgba); v[2]=Solid(c,rgba);
}
- (void)triangles:(const simd_float2 *)points count:(NSUInteger)n transform:(CGAffineTransform)xf color:(uint32_t)color {
    if (!n) return;
    FXHUDVertex *v=[self reserve:n];
    for (NSUInteger i=0;i<n;i++)
        v[i]=Solid(CGPointApplyAffineTransform(CGPointMake(points[i].x,points[i].y),xf),color);
}
// A static fill is uploaded once per chart window. Its vertices stay in
// local metres, so panning or rotating only changes the draw transform.
- (id<MTLBuffer>)uploadPoints:(NSData *)points {
    if(!points.length || points.length%(3*sizeof(simd_float2)))return nil;
    return [_device newBufferWithBytes:points.bytes length:points.length options:MTLResourceStorageModeShared];
}
- (void)mesh:(id<MTLBuffer>)mesh first:(NSUInteger)first count:(NSUInteger)n transform:(CGAffineTransform)xf color:(uint32_t)color {
    if(!mesh || !n || n%3 || first>mesh.length/sizeof(simd_float2) || n>mesh.length/sizeof(simd_float2)-first)return;
    if(_meshes.lastObject!=mesh)[_meshes addObject:mesh];
    FXHUDRun run={_clip,first,n,(uint32_t)_meshes.count,color,xf};
    [_batches appendBytes:&run length:sizeof(run)];
}
- (id<MTLBuffer>)meshForRun:(FXHUDRun)run { return run.mesh?_meshes[run.mesh-1]:nil; }
- (void)quad:(CGRect)r uv:(CGRect)uv mode:(int)mode color:(uint32_t)color {
    if (CGRectIsEmpty(r) || !CGRectIntersectsRect(r,_clip)) return;
    uint16_t left=UINT16_MAX,right=UINT16_MAX,top=0,bottom=0;
    if(mode){
        unsigned mask=mode==2?32768:0;
        left=mask | lround(CGRectGetMinX(uv)*32766);
        right=mask | lround(CGRectGetMaxX(uv)*32766);
        top=lround(CGRectGetMinY(uv)*65535);
        bottom=lround(CGRectGetMaxY(uv)*65535);
    }
    float x=CGRectGetMinX(r),y=CGRectGetMinY(r),X=CGRectGetMaxX(r),Y=CGRectGetMaxY(r);
    FXHUDVertex *v=[self reserve:6];
    v[0]=v[3]=(FXHUDVertex){x,y,left,bottom,color};
    v[1]=(FXHUDVertex){X,y,right,bottom,color};
    v[2]=v[4]=(FXHUDVertex){X,Y,right,top,color};
    v[5]=(FXHUDVertex){x,Y,left,top,color};
}
- (void)fill:(CGRect)r color:(uint32_t)color { [self quad:r uv:CGRectZero mode:0 color:color]; }
- (void)line:(CGPoint)a to:(CGPoint)b width:(CGFloat)w color:(uint32_t)c {
    CGPoint d=PointSub(b,a);
    CGFloat length=PointLength(d);
    if(length<.001 || w<=0) return;
    CGPoint p=PointScale(CGPointMake(-d.y,d.x),.5*w/length);
    FXHUDVertex *v=[self reserve:6];
    v[0]=v[3]=Solid(PointAdd(a,p),c); v[1]=Solid(PointSub(a,p),c);
    v[2]=v[4]=Solid(PointSub(b,p),c); v[5]=Solid(PointAdd(b,p),c);
}
- (void)disc:(CGPoint)p radius:(CGFloat)r color:(uint32_t)c {
    if(r<=0) return;
    int segments=MIN(48,MAX(10,(int)ceil(r*1.6)));
    CGPoint a=CGPointMake(p.x+r,p.y);
    FXHUDVertex *v=[self reserve:3];
    for(int i=1;i<=segments;i++){
        CGFloat angle=i*(2*M_PI/segments);
        CGPoint b=CGPointMake(p.x+r*cos(angle),p.y+r*sin(angle));
        *v++=Solid(p,c); *v++=Solid(a,c); *v++=Solid(b,c); a=b;
    }
}
- (void)image:(NSImage *)thumbnail in:(CGRect)rect {
    if(!thumbnail)return;
    _thumbnail=thumbnail;
    [self quad:rect uv:CGRectMake(0,0,1,1) mode:2 color:0xffffffff];
}
- (CGFloat)widthOf:(NSString *)text size:(CGFloat)size {
    CGFloat width=0;
    for(NSUInteger i=0;i<text.length;i++)width+=[_font glyph:[text characterAtIndex:i]].advance;
    return width*size;
}
- (void)text:(NSString *)text at:(CGPoint)p size:(CGFloat)size color:(uint32_t)color {
    CGFloat x=p.x, baseline=p.y-size*.82;
    for(NSUInteger i=0;i<text.length;i++) {
        unichar ch=[text characterAtIndex:i];
        if(ch=='\n'){ baseline-=size*1.2; x=p.x; continue; }
        FXHUDGlyph glyph=[_font glyph:ch];
        CGRect r=CGRectApplyAffineTransform(glyph.bounds,CGAffineTransformMake(size,0,0,size,x,baseline));
        if(ch!=' ') [self quad:r uv:glyph.uv mode:1 color:color];
        x+=glyph.advance*size;
    }
}
- (CGFloat)paragraph:(NSString *)text in:(CGRect)box size:(CGFloat)size color:(uint32_t)color {
    CGFloat used=0;
    for(NSUInteger i=0;i<text.length && used+size<=box.size.height;) {
        NSUInteger end=i,space=NSNotFound;
        CGFloat width=0;
        while(end<text.length){
            unichar ch=[text characterAtIndex:end];
            if(ch=='\n')break;
            if(ch==' ')space=end;
            width+=[_font glyph:ch].advance*size;
            if(width>box.size.width && end>i){ if(space!=NSNotFound && space>i)end=space; break; }
            end++;
        }
        [self text:[text substringWithRange:NSMakeRange(i,end-i)] at:CGPointMake(box.origin.x,CGRectGetMaxY(box)-used)
              size:size color:color];
        used+=size*1.2; i=end;
        if(i<text.length && [text characterAtIndex:i]=='\n') i++;
        else while(i<text.length && [text characterAtIndex:i]==' ')i++;
    }
    return used;
}
@end
#endif
