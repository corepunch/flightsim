#import "Common.h"
#if TARGET_OS_OSX
#import <CoreText/CoreText.h>

// Single-channel coverage. No strings, boxed glyphs or rasterized labels are
// retained. Cell zero covers the fallback glyph, including missing characters.
@implementation FXHUDGlyphs {
    NSData *_pixels;
    uint8_t _latin[256];
    uint16_t _extra[64];
    uint8_t _indices[64], _count;
    FXHUDGlyph _metrics[256];
}
- (instancetype)init {
    if (!(self=[super init])) return nil;
    NSMutableData *bitmap=[NSMutableData dataWithLength:512*512];
    CGContextRef context=CGBitmapContextCreate(bitmap.mutableBytes,512,512,8,512,NULL,kCGImageAlphaOnly);
    if (!context) return nil;
    CGContextSetGrayFillColor(context,1,1);
    CTFontRef font=CTFontCreateWithName(CFSTR("Helvetica Neue"),23,NULL);
    NSString *characters=@"? !\"#$%&'()*+,-./0123456789:;<=>@ABCDEFGHIJKLMNOPQRSTUVWXYZ[\\]^_`abcdefghijklmnopqrstuvwxyz{|}~"
        @"ÀÁÂÃÄÅÆÇÈÉÊËÌÍÎÏÐÑÒÓÔÕÖØÙÚÛÜÝÞßàáâãäåæçèéêëìíîïðñòóôõöøùúûüýþÿ"
        @"‘’‚‛“”„‟–—…·•°ºª€£¥©®™×÷←→↑↓↔✓✕";
    for(NSUInteger i=0;i<MIN(256,characters.length);i++){
        UniChar c=[characters characterAtIndex:i];
        CGGlyph glyph;
        if(!CTFontGetGlyphsForCharacters(font,&c,&glyph,1) || !glyph)continue;
        if(c<256) _latin[c]=i;
        else if(_count<64) { _extra[_count]=c; _indices[_count++]=i; }
        else continue;
        CGFloat x=(i%16)*32,y=(i/16)*32;
        CGPoint pen=CGPointMake(x+3,512-y-25);
        CGContextSaveGState(context);
        CGContextClipToRect(context,CGRectMake(x+1,512-y-31,30,30));
        CTFontDrawGlyphs(font,&glyph,&pen,1,context);
        CGContextRestoreGState(context);
        CGFloat advance=CTFontGetAdvancesForGlyphs(font,kCTFontOrientationDefault,&glyph,NULL,1);
        _metrics[i]=(FXHUDGlyph){CGRectMake(x/512,y/512,1./16,1./16),
            CGRectMake(-3./23,-7./23,32./23,32./23),advance/23};
    }
    CFRelease(font);
    CGContextRelease(context);
    _pixels=bitmap;
    return self;
}
- (NSData *)takePixels { NSData *page=_pixels; _pixels=nil; return page; }
- (FXHUDGlyph)glyph:(unichar)c {
    if(c<256)return _metrics[_latin[c]];
    for(unsigned i=0;i<_count;i++)if(_extra[i]==c)return _metrics[_indices[i]];
    return _metrics[0];
}
@end
#endif
