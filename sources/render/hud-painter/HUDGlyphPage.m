#import "HUDPainter.h"
#import <stdlib.h>
#import <math.h>

typedef struct { CGGlyph glyph; uint16_t x,y,w,h; float offsetX,offsetY; } Glyph;
static int Order(const void *a,const void *b){
    CGGlyph x=((const Glyph*)a)->glyph,y=((const Glyph*)b)->glyph;return (x>y)-(x<y);
}
static size_t PageSize(size_t n){size_t v=1;while(v<n)v*=2;return v;}
@implementation HUDGlyphPage {
    CTFontRef _font;
    CGFloat _scale;
    NSMutableData *_entries;
    id<MTLTexture> _texture;
}
- (id<MTLTexture>)texture{return _texture;}
- (instancetype)initWithDevice:(id<MTLDevice>)d font:(CTFontRef)font glyphs:(const CGGlyph *)glyphs
                         count:(size_t)count pixelScale:(CGFloat)scale strokeWidth:(CGFloat)stroke {
    if(!(self=[super init])||!font||!glyphs||!count||count>4096||!isfinite(scale)||scale<=0||scale>8||!isfinite(stroke)||stroke<0)return nil;
    _font=CFRetain(font);_scale=scale;
    _entries=[NSMutableData dataWithLength:count*sizeof(Glyph)];Glyph *e=_entries.mutableBytes;
    for(size_t i=0;i<count;i++)e[i].glyph=glyphs[i];
    qsort(e,count,sizeof(Glyph),Order);
    size_t n=0,x=0,y=0,maxX=1,rowH=0;
    for(size_t i=0;i<count;i++){
        CGGlyph g=e[i].glyph;if(n&&e[n-1].glyph==g)continue;
        Glyph slot={.glyph=g};
        CGPathRef path=CTFontCreatePathForGlyph(font,g,NULL);
        if(!path){
            CGRect b=CTFontGetBoundingRectsForGlyphs(font,kCTFontOrientationDefault,&g,NULL,1);
            if(!CGRectIsEmpty(b))return nil; // visible bitmap/color glyph is not empty space
        }else{
            CGRect b=CGPathGetPathBoundingBox(path);CGPathRelease(path);
            if(!CGRectIsEmpty(b)){
                // Two blank texels (linear filtering gutter); round stroke join cannot extend beyond half-width.
                CGFloat inset=stroke*.5+2/scale;
                CGFloat ox=floor((CGRectGetMinX(b)-inset)*scale),oy=floor((CGRectGetMinY(b)-inset)*scale);
                CGFloat w=ceil((CGRectGetMaxX(b)+inset)*scale)-ox,h=ceil((CGRectGetMaxY(b)+inset)*scale)-oy;
                if(!isfinite(w)||!isfinite(h)||w<1||h<1||w>512||h>512)return nil;
                if(x+w>512){x=0;y+=rowH;rowH=0;}
                if(y+h>512)return nil;
                slot.x=x;slot.y=y;slot.w=w;slot.h=h;slot.offsetX=ox/scale;slot.offsetY=oy/scale;
                x+=slot.w;maxX=MAX(maxX,x);rowH=MAX(rowH,slot.h);
            }
        }
        e[n++]=slot;
    }
    [_entries setLength:n*sizeof(Glyph)];e=_entries.mutableBytes;
    size_t pw=PageSize(maxX),ph=PageSize(MAX(2,y+rowH));NSMutableData *data=[NSMutableData dataWithLength:pw*ph];
    uint8_t *pixels=data.mutableBytes;CGColorSpaceRef gray=CGColorSpaceCreateDeviceGray();
    CGContextRef ctx=CGBitmapContextCreate(pixels,pw,ph,8,pw,gray,kCGImageAlphaNone);CGColorSpaceRelease(gray);if(!ctx)return nil;
    CGContextSetGrayFillColor(ctx,1,1);CGContextSetGrayStrokeColor(ctx,1,1);
    // Hand Metal a documented top-first atlas even if the native context stores
    // bottom rows first. Probe a known pixel once, not glyphs or an entire image.
    CGContextFillRect(ctx,CGRectMake(0,0,1,1));CGContextFlush(ctx);
    bool bottomFirst=pixels[0]==255;
    if(!bottomFirst&&pixels[(ph-1)*pw]!=255){CGContextRelease(ctx);return nil;}
    CGContextSetGrayFillColor(ctx,0,1);CGContextFillRect(ctx,CGRectMake(0,0,pw,ph));CGContextSetGrayFillColor(ctx,1,1);
    for(size_t i=0;i<n;i++){
        Glyph g=e[i];if(!g.w)continue;
        CGPathRef p=CTFontCreatePathForGlyph(font,g.glyph,NULL);
        CGContextSaveGState(ctx);CGContextTranslateCTM(ctx,g.x-g.offsetX*scale,g.y-g.offsetY*scale);
        CGContextScaleCTM(ctx,scale,scale);CGContextAddPath(ctx,p);
        if(stroke){CGContextSetLineWidth(ctx,stroke);CGContextSetLineJoin(ctx,kCGLineJoinRound);CGContextStrokePath(ctx);}
        else CGContextFillPath(ctx);
        CGContextRestoreGState(ctx);CGPathRelease(p);
    }
    CGContextRelease(ctx);
    if(bottomFirst){uint8_t row[512];for(size_t i=0;i<ph/2;i++){uint8_t *a=pixels+i*pw,*b=pixels+(ph-1-i)*pw;memcpy(row,a,pw);memcpy(a,b,pw);memcpy(b,row,pw);}}
    MTLTextureDescriptor *desc=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatR8Unorm width:pw height:ph mipmapped:NO];
    desc.usage=MTLTextureUsageShaderRead;_texture=[d newTextureWithDescriptor:desc];if(!_texture)return nil;
    _texture.label=@"HUD/immutable-glyph-coverage";
    [_texture replaceRegion:MTLRegionMake2D(0,0,pw,ph) mipmapLevel:0 withBytes:pixels bytesPerRow:pw];return self;
}
- (BOOL)appendRun:(CTRunRef)run atBaseline:(CGPoint)baseline pageIndex:(uint32_t)page rgba:(uint32_t)rgba clip:(HUDClip)c to:(HUDList*)list {
    if(!list||list->invalid)return NO;
    CTFontRef f=run?CFDictionaryGetValue(CTRunGetAttributes(run),kCTFontAttributeName):NULL;
    if(!f||!CFEqual(f,_font)||!CGAffineTransformIsIdentity(CTRunGetTextMatrix(run))){list->invalid=true;return NO;}
    const Glyph *entries=_entries.bytes;size_t n=_entries.length/sizeof(Glyph);
    for(CFIndex i=0;i<CTRunGetGlyphCount(run);i++){
        CGGlyph g;CGPoint pt;CTRunGetGlyphs(run,CFRangeMake(i,1),&g);CTRunGetPositions(run,CFRangeMake(i,1),&pt);
        Glyph key={.glyph=g};const Glyph *r=bsearch(&key,entries,n,sizeof(Glyph),Order);
        if(!r){list->invalid=true;return NO;}if(!r->w)continue;
        float w=_texture.width,h=_texture.height;
        HUDQuad q={.x=baseline.x+pt.x+r->offsetX,.y=baseline.y+pt.y+r->offsetY,.ax=r->w/_scale,.by=r->h/_scale,
            .u0=r->x/w,.v0=1-(r->y+r->h)/h,.u1=(r->x+r->w)/w,.v1=1-r->y/h,.rgba=rgba};
        if(!HUDListDraw(list,q,HUDGlyphCoverage,page,c))return NO;
    }
    return YES;
}
- (void)dealloc{if(_font)CFRelease(_font);}
@end
