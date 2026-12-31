#import "CityRender.h"
#import "../../city/src/City.h"

enum { MaskSide = 128 };
// Half-open bounds can include 128. Preserve paint order for overlaps.
typedef struct { uint8_t x0,x1,y0,y1,u,v; } WindowStamp;
_Static_assert(sizeof(WindowStamp)==6,"Mask cache keys are exactly six bytes per rectangle");

static void AppendWindow(NSMutableData *key,LCFeatureMark m) {
    // Metadata V runs upward; the actual photo and mesh UV run downward.
    float left=m.u0,right=m.u1,top=1-m.v1,bottom=1-m.v0;
    float marginU=.065f*(right-left),marginV=.065f*(bottom-top);
    int x0=MAX(0,(int)ceilf((left+marginU)*MaskSide)), x1=MIN(MaskSide,(int)floorf((right-marginU)*MaskSide));
    int y0=MAX(0,(int)ceilf((top+marginV)*MaskSide)), y1=MIN(MaskSide,(int)floorf((bottom-marginV)*MaskSide));
    if(x0>=x1 || y0>=y1)return;
    WindowStamp stamp={x0,x1,y0,y1,
        (uint8_t)roundf(simd_clamp((left+right)*.5f,0,1)*255),
        (uint8_t)roundf(simd_clamp((top+bottom)*.5f,0,1)*255)};
    [key appendBytes:&stamp length:sizeof(stamp)];
}

@implementation LCNightWindowMasks {
    id<MTLDevice> _device;
    id<MTLTexture> _unlit;
    NSMapTable<NSData *,id<MTLTexture>> *_textures;
}
- (instancetype)initWithDevice:(id<MTLDevice>)device {
    return [self initWithDevice:device illuminated:YES];
}
- (instancetype)initWithDevice:(id<MTLDevice>)device illuminated:(BOOL)illuminated {
    if (!(self=[super init])) return nil;
    _device=device;
    if (illuminated) _textures=[NSMapTable strongToWeakObjectsMapTable];
    else {
        // Fixed daylight has one constant coverage value for every facade.
        // Keep the material program and its varying layout identical.
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:MTLPixelFormatRG8Unorm
                                                                                width:1 height:1 mipmapped:NO];
        d.usage=MTLTextureUsageShaderRead;
        d.storageMode=MTLStorageModeShared;
        _unlit=[device newTextureWithDescriptor:d];
        if (!_unlit) [NSException raise:NSMallocException format:@"Cannot allocate unlit window mask"];
        _unlit.label=@"Unlit windows";
        uint16_t off=0;
        [_unlit replaceRegion:MTLRegionMake2D(0,0,1,1) mipmapLevel:0 withBytes:&off bytesPerRow:2];
    }
    return self;
}
- (BOOL)hasWindow:(LCPhotoRecord *)record fittedGrid:(NSDictionary *)grid {
    if (grid) return [grid[@"columns"] intValue]>0 && [grid[@"rows"] intValue]>0;
    for (int i=0;record && i<record.featureCount;i++)
        if ([record featureAtIndex:i].kind==LCFeatureWindow) return YES;
    return NO;
}
- (SCNMaterialProperty *)propertyForRecord:(LCPhotoRecord *)record fittedGrid:(NSDictionary *)grid {
    if (_unlit) return [self hasWindow:record fittedGrid:grid] ?
        [SCNMaterialProperty materialPropertyWithContents:_unlit] : nil;
    NSMutableData *key=[NSMutableData data]; BOOL hasWindow=NO;
    if(grid){
        int columns=[grid[@"columns"] intValue],rows=[grid[@"rows"] intValue];
        float left=[grid[@"left"] floatValue],head=[grid[@"head"] floatValue],sill=[grid[@"sill"] floatValue];
        for(int r=0;r<rows;r++)for(int c=0;c<columns;c++){
            hasWindow=YES;
            AppendWindow(key,(LCFeatureMark){.kind=LCFeatureWindow,.u0=(c+left)/columns,.u1=(c+1-left)/columns,
                       .v0=1-(r+sill)/rows,.v1=1-(r+head)/rows});
        }
    }else for(int i=0;i<record.featureCount;i++){
        LCFeatureMark m=[record featureAtIndex:i]; if(m.kind!=LCFeatureWindow)continue;
        hasWindow=YES;AppendWindow(key,m);
    }
    // A geometrically empty window yields a blank texture, not "no window".
    if(!hasWindow)return nil;
    id<MTLTexture> tex=[_textures objectForKey:key];
    if(!tex){
        const WindowStamp *stamps=key.bytes;
        NSUInteger count=key.length/sizeof(*stamps);
        // An occupied texel with a zero UV center would collide with the
        // empty RG sentinel. Keep explicit coverage for that recipe.
        BOOL compact=YES;
        for(NSUInteger i=0;i<count;i++){
            if(stamps[i].u==0 && stamps[i].v==0){compact=NO;break;}
        }
        MTLPixelFormat format=compact?MTLPixelFormatRG8Unorm:MTLPixelFormatRGBA8Unorm;
        MTLTextureDescriptor *d=[MTLTextureDescriptor texture2DDescriptorWithPixelFormat:format width:MaskSide height:MaskSide mipmapped:NO];
        d.usage=MTLTextureUsageShaderRead;
        tex=[_device newTextureWithDescriptor:d];
        if(!tex && compact){
            compact=NO;
            d.pixelFormat=MTLPixelFormatRGBA8Unorm;
            tex=[_device newTextureWithDescriptor:d];
        }
        if(!tex)return nil;

        NSUInteger stride=compact?2:4;
        NSMutableData *pixels=[NSMutableData dataWithLength:MaskSide*MaskSide*stride];
        uint8_t *dst=pixels.mutableBytes;
        for(NSUInteger i=0;i<count;i++){
            WindowStamp v=stamps[i];
            for(int y=v.y0;y<v.y1;y++)for(int x=v.x0;x<v.x1;x++){
                uint8_t *p=dst+stride*(y*MaskSide+x);
                p[0]=v.u;p[1]=v.v;
                if(!compact)p[2]=p[3]=255;
            }
        }
        [tex replaceRegion:MTLRegionMake2D(0,0,MaskSide,MaskSide) mipmapLevel:0 withBytes:dst bytesPerRow:MaskSide*stride];
        // A live sampler owns the texture. Keep only the immutable recipe
        // in the index so retiring its final draw can release the bitmap.
        [_textures setObject:tex forKey:[key copy]];
    }
    return [SCNMaterialProperty materialPropertyWithContents:tex];
}
@end
