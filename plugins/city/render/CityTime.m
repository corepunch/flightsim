#import "CityRender.h"
#import "../../../sources/render/SkyPanorama.h"

typedef struct {
    float hour,ambient,sun,fill,street,reflection,windows;
    uint32_t ambientColor,sunColor,fillColor;
    simd_float3 skyScale,skyLift;
    float fogStart,fogEnd,fogExponent;
} DayKey;

// All day keys at noon use the exact approved daytime palette and intensity.
// Twilight evolves over hours of simulation, not a series of instant presets.
static const DayKey Night={0,330,0,205,1,.18f,.95f,0x8393ae,0xffd0a6,0x8097b6,
                            {.105f,.145f,.255f},{.012f,.018f,.040f},95,515,2.25f};
static const DayKey Day={12,700,1040,320,0,1,0,0xa3adb8,0xfff7e6,0xb2c2d6,
                          {1,1,1},{0,0,0},115,525,2.4f};

static simd_float3 RGB(uint32_t rgb) {
    return (simd_float3){(rgb>>16)&255,(rgb>>8)&255,rgb&255}/255.f;
}
static float Mix(float a,float b,float t) { return a+(b-a)*t; }
static float Smooth(float x) { return x*x*(3-2*x); }

LCDayState LCCityDayState(float hour) {
    hour=LCCityHour(0,1800,hour);
    DayKey keys[]={Night,Night,
        {5.65f,370,90,195,.82f,.42f,.75f,0x8999b7,0xffb779,0x97aacc,
            {.48f,.49f,.69f},{.16f,.055f,.025f},102,520,2.3f},
        {6.8f,535,540,270,.22f,.79f,.25f,0xa5adbc,0xffd1a0,0xa9bad2,
            {.84f,.84f,.95f},{.11f,.045f,.017f},110,525,2.4f},
        Day,Day,Day,
        {17.65f,605,870,270,.08f,.89f,.08f,0xa0a8b7,0xffd4a0,0x9caecf,
            {.96f,.87f,.95f},{.09f,.033f,.009f},113,525,2.4f},
        {18.9f,455,360,205,.57f,.55f,.52f,0x9398b1,0xffac72,0x8ba3c9,
            {.68f,.48f,.68f},{.20f,.067f,.018f},108,522,2.35f},
        {20.f,310,25,175,.94f,.29f,.88f,0x808bb0,0xff9f71,0x7897c5,
            {.26f,.27f,.46f},{.074f,.024f,.034f},100,517,2.3f},
        Night,Night};
    keys[1].hour=4.8f;keys[4].hour=8.5f;keys[5].hour=12;keys[6].hour=16.2f;
    keys[10].hour=21.15f;keys[11].hour=24;
    int next=1;
    while (next<11 && hour>keys[next].hour) ++next;
    DayKey a=keys[next-1],b=keys[next];
    float t=Smooth(simd_clamp((hour-a.hour)/(b.hour-a.hour),0,1));
    float elevation=fmaxf(0,sinf((hour-6.f)*(float)M_PI/12.f));
    LCDayState out={0};out.hour=hour;
    out.ambient=Mix(a.ambient,b.ambient,t);out.sun=Mix(a.sun,b.sun,t);out.fill=Mix(a.fill,b.fill,t);
    out.street=Mix(a.street,b.street,t);out.reflection=Mix(a.reflection,b.reflection,t);out.windows=Mix(a.windows,b.windows,t);
    out.ambientColor=simd_mix(RGB(a.ambientColor),RGB(b.ambientColor),t);
    out.sunColor=simd_mix(RGB(a.sunColor),RGB(b.sunColor),t);out.fillColor=simd_mix(RGB(a.fillColor),RGB(b.fillColor),t);
    out.sky=(LCSkyGrade){simd_mix(a.skyScale,b.skyScale,t),simd_mix(a.skyLift,b.skyLift,t)};
    out.fogStart=Mix(a.fogStart,b.fogStart,t);out.fogEnd=Mix(a.fogEnd,b.fogEnd,t);out.fogExponent=Mix(a.fogExponent,b.fogExponent,t);
    out.sunPitch=-.04f-.80f*elevation;out.sunYaw=-2.15f+(hour-12.f)*(float)M_PI/12.f;
    out.fillYaw=.9f+(hour-12.f)*(float)M_PI/12.f;
    return out;
}

LCDayState LCCityWeatherDayState(LCDayState day,LCWeatherState weather) {
    // The old approved clear palette/clock is bit-for-bit unchanged.
    if(weather.clouds==0&&weather.haze==0)return day;
    float c=LCWeatherUnit(weather.clouds),h=LCWeatherUnit(weather.haze),d=1-day.street;
    LCWeatherFactors f=LCWeatherFactorsAt(weather,d);
    day.ambient*=f.ambient;day.sun*=f.sun;day.fill*=f.fill;
    day.ambientColor=simd_mix(day.ambientColor,(simd_float3){.71f,.75f,.79f},d*(.28f*c+.10f*h));
    day.sunColor=simd_mix(day.sunColor,(simd_float3){.88f,.91f,.96f},d*(.65f*c+.18f*h));
    day.fillColor=simd_mix(day.fillColor,(simd_float3){.74f,.79f,.84f},d*(.28f*c+.10f*h));
    day.reflection*=f.reflection;
    // Only the sea-horizon haze gets a modest scattering lift. The actual
    // two sky photos retain their cloud structure and zenith colours.
    day.sky.scale*=1-.045f*h*d;
    day.sky.horizonLift+=(simd_float3){.075f,.090f,.105f}*(h*d);
    day.fogStart*=f.fogStart;day.fogEnd*=f.fogEnd;day.fogExponent*=f.fogExponent;
    return day;
}

simd_float3 LCGradeSkyColor(LCSkyGrade grade,simd_float3 rgb,float horizonWeight) {
    return simd_clamp(rgb*grade.scale+grade.horizonLift*horizonWeight,0.f,1.f);
}

static LCSkyGrade IdentityGrade(void) { return (LCSkyGrade){{1,1,1},{0,0,0}}; }
static float GradeDelta(LCSkyGrade a,LCSkyGrade b) {
    return fmaxf(simd_reduce_max(simd_abs(a.scale-b.scale)),simd_reduce_max(simd_abs(a.horizonLift-b.horizonLift)));
}

static float SkyDelta(LCSkyAppearance a,LCSkyAppearance b) {
    return fmaxf(GradeDelta(a.grade,b.grade),LCWeatherDelta(a.weather,b.weather));
}
static size_t SkyByteCount(size_t width,size_t height) {
    return width&&height&&width<=SIZE_MAX/4&&height<=SIZE_MAX/(width*4)?width*height*4:0;
}
static CGImageRef SkyImage(NSData *pixels,size_t width,size_t height) {
    if(!pixels.length||pixels.length!=SkyByteCount(width,height))return NULL;
    CGDataProviderRef data=CGDataProviderCreateWithCFData((__bridge CFDataRef)pixels);
    if(!data)return NULL;
    CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef result=CGImageCreate(width,height,8,32,width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast,data,NULL,YES,kCGRenderingIntentDefault);
    CGColorSpaceRelease(rgb);CGDataProviderRelease(data);
    return result;
}

@implementation LCPreparedSkyRaster
- (instancetype)initWithRGBA:(NSData *)pixels width:(size_t)width height:(size_t)height {
    if(!pixels||!pixels.length||pixels.length!=SkyByteCount(width,height))return nil;
    if((self=[super init])){
        // A prepared NSData is immutable and the image provider retains
        // precisely that allocation; a mutable external input is frozen.
        _pixels=pixels.copy;
        _width=width;_height=height;
        CGImageRef image=SkyImage(_pixels,width,height);
        if(!image)return nil;
        _image=CFBridgingRelease(image);
    }
    return self;
}
@end

static NSData *SkyPixels(CGImageRef photo,size_t width,size_t height) {
    size_t size=SkyByteCount(width,height);
    void *bytes=size?calloc(1,size):NULL;
    if(!bytes)return nil;
    CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context=CGBitmapContextCreate(bytes,width,height,8,width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if(!context){free(bytes);return nil;}
    CGContextDrawImage(context,CGRectMake(0,0,width,height),photo);
    CGContextRelease(context);
    return [[NSData alloc]initWithBytesNoCopy:bytes length:size freeWhenDone:YES];
}

LCPreparedSkyRaster *LCCityPrepareSky(CGImageRef upper,BOOL clearStyle,LCPaint **horizonColor,simd_float3 *horizonRGB) {
    *horizonColor=LCCityPaint(0x9aafc4,1);
    *horizonRGB=(simd_float3){154,175,196}/255.f;
    if(!upper)return nil;
    CGImageRef panorama=SkyPanoramaCreate(upper);
    if(!panorama)return nil;
    size_t width=CGImageGetWidth(panorama),height=CGImageGetHeight(panorama),size=SkyByteCount(width,height);
    uint8_t *pixels=size?calloc(1,size):NULL;
    if(!pixels){CGImageRelease(panorama);return nil;}
    CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context=CGBitmapContextCreate(pixels,width,height,8,width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if(!context){free(pixels);CGImageRelease(panorama);return nil;}
    // The existing mirrored panorama and display conversion are unchanged.
    // Release that transient source before producing the owned final raster.
    CGContextDrawImage(context,CGRectMake(0,0,width,height),panorama);
    CGImageRelease(panorama);
    const simd_float3 target={154,183,207};
    if(clearStyle) for(size_t i=0;i<width*height;++i) {
        uint8_t *p=pixels+4*i;
        if(!p[3])continue;
        float scale=p[3]/255.f;
        simd_float3 color=(simd_float3){p[0],p[1],p[2]}/scale;
        float luma=fminf(1,simd_reduce_add(color)/(3*255));
        float lift=.52f+.42f*(1-luma);
        color=simd_clamp((color+(target-color)*lift)*scale,0.f,255.f);
        p[0]=(uint8_t)color.x;p[1]=(uint8_t)color.y;p[2]=(uint8_t)color.z;
    }
    // Preserve the original direct equatorial sample and its exact
    // horizon color/rounding for the atmosphere across all bearings.
    NSUInteger band=MAX(1,height/64),count=0;
    simd_float3 horizon={0,0,0};
    for(NSUInteger y=height/2-band;y<height/2+band;++y)for(NSUInteger x=0;x<width;++x) {
        uint8_t *p=pixels+4*(y*width+x);
        if(!p[3])continue;
        horizon+=(simd_float3){p[0],p[1],p[2]}*(255.f/p[3]);
        ++count;
    }
    if(count){
        horizon/=count;
        *horizonRGB=horizon/255.f;
        *horizonColor=LCCityPaint(((uint32_t)roundf(horizon.x)<<16)|((uint32_t)roundf(horizon.y)<<8)|
                                  (uint32_t)roundf(horizon.z),1);
    }
    CGContextRelease(context);
    NSData *rgba=[[NSData alloc]initWithBytesNoCopy:pixels length:size freeWhenDone:YES];
    return [[LCPreparedSkyRaster alloc]initWithRGBA:rgba width:width height:height];
}

@implementation LCPhotoSky {
    id _original,_overcastOriginal;
    NSData *_base,*_overcast;
    size_t _width,_height;
    dispatch_queue_t _worker;
    LCSkyAppearance _installed,_readyAppearance;
    id _readyPhoto;
    BOOL _pending;
    NSUInteger _epoch;
}

- (instancetype)initWithPhoto:(CGImageRef)photo {return [self initWithPhoto:photo overcast:NULL];}
- (instancetype)initWithPhoto:(CGImageRef)photo overcast:(CGImageRef)overcast {
    if(!photo||!(self=[super init]))return nil;
    _original=(__bridge id)photo;
    _width=CGImageGetWidth(photo);_height=CGImageGetHeight(photo);
    _base=SkyPixels(photo,_width,_height);if(!_base)return nil;
    if(overcast) {
        if(CGImageGetWidth(overcast)!=_width||CGImageGetHeight(overcast)!=_height)return nil;
        _overcastOriginal=(__bridge id)overcast;_overcast=SkyPixels(overcast,_width,_height);
        if(!_overcast)return nil;
    }
    [self prepareWorker];
    return self;
}
- (instancetype)initWithRaster:(LCPreparedSkyRaster *)clear overcast:(LCPreparedSkyRaster *)overcast {
    if(!clear||!(self=[super init]))return nil;
    _width=clear.width;_height=clear.height;
    _original=clear.image;_base=clear.pixels;
    if(overcast){
        if(overcast.width!=_width||overcast.height!=_height)return nil;
        _overcastOriginal=overcast.image;_overcast=overcast.pixels;
    }
    [self prepareWorker];
    return self;
}
- (void)prepareWorker {
    _worker=dispatch_queue_create("city.photo-sky",DISPATCH_QUEUE_SERIAL);
    _installed=(LCSkyAppearance){IdentityGrade(),{0,0}};
}

- (id)photo:(LCSkyAppearance)appearance {
    LCSkyGrade grade=appearance.grade;float clouds=appearance.weather.clouds;
    BOOL identity=GradeDelta(grade,IdentityGrade())<.0001f;
    if(identity&&clouds<.0001f)return _original;
    if(identity&&clouds>.9999f&&_overcastOriginal)return _overcastOriginal;
    NSMutableData *copy=[_base mutableCopy];uint8_t *pixels=copy.mutableBytes;
    const uint8_t *cloudPixels=_overcast.bytes;
    // Same horizon/zenith mapping as the original time grade. The source
    // images are display-referred tonemapped photographs, not generated skies.
    for(size_t y=0;y<_height;y++) {
        float latitude=1.f-fabsf(2.f*((float)y+.5f)/(float)_height-1.f);
        simd_float3 lift=grade.horizonLift*(latitude*latitude*latitude)*255.f;
        for(size_t x=0;x<_width;x++) {
            size_t offset=4*(y*_width+x);uint8_t *p=pixels+offset;
            simd_float3 c={p[0],p[1],p[2]};
            if(cloudPixels&&clouds>0){const uint8_t *q=cloudPixels+offset;c=simd_mix(c,(simd_float3){q[0],q[1],q[2]},clouds);}
            c=simd_clamp(c*grade.scale+lift,0.f,255.f);
            p[0]=(uint8_t)(c.x+.5f);p[1]=(uint8_t)(c.y+.5f);p[2]=(uint8_t)(c.z+.5f);
        }
    }
    CGImageRef result=SkyImage(copy,_width,_height);
    return result?CFBridgingRelease(result):nil;
}

- (LCSkyGrade)apply:(LCSkyGrade)grade toScene:(SCNScene *)scene initial:(BOOL)initial {
    return [self applyAppearance:(LCSkyAppearance){grade,{0,0}} toScene:scene initial:initial].grade;
}
- (LCSkyAppearance)applyAppearance:(LCSkyAppearance)appearance toScene:(SCNScene *)scene initial:(BOOL)initial {
    appearance.weather.clouds=_overcast?LCWeatherUnit(appearance.weather.clouds):0;
    appearance.weather.haze=LCWeatherUnit(appearance.weather.haze);
    BOOL direct=GradeDelta(appearance.grade,IdentityGrade())<.0001f&&
        (appearance.weather.clouds<.0001f||appearance.weather.clouds>.9999f);
    if(initial||direct) {
        // On clear noon (or a full ungraded cloud photograph) swap the
        // retained source, not a resampled/generated frame. An epoch keeps
        // a slow old worker from later overwriting the exact restored photo.
        @synchronized(self) {
            if(_pending||_readyPhoto)++_epoch;
            _readyPhoto=nil;
        }
        // Endpoint state, not just approximate grade equality, must be
        // exact when returning to clear; avoid a tiny residual weather
        // weight keeping the old sun/fog policy from being restored.
        if(initial||SkyDelta(_installed,appearance)>0) {
            id image=[self photo:appearance];
            if(image){scene.background.contents=image;_installed=appearance;}
        }
        return _installed;
    }
    // Worker only: one bounded in-flight blend, coalesce tiny increments.
    // Scene/background is only touched by the caller's presentation thread.
    @synchronized(self) {
        if(_readyPhoto) {
            if(SkyDelta(_readyAppearance,appearance)<.025f){scene.background.contents=_readyPhoto;_installed=_readyAppearance;}
            _readyPhoto=nil;
        }
        if(!_pending&&SkyDelta(_installed,appearance)>.006f) {
            _pending=YES;NSUInteger epoch=_epoch;
            dispatch_async(_worker,^{
                @autoreleasepool {
                    id image=[self photo:appearance];
                    @synchronized(self) {
                        if(image&&self->_epoch==epoch){self->_readyPhoto=image;self->_readyAppearance=appearance;}
                        self->_pending=NO;
                    }
                }
            });
        }
    }
    return _installed;
}
@end
