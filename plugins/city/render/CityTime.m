#import "CityRender.h"

typedef struct {
    float hour,ambient,sun,fill,street,reflection,windows;
    uint32_t ambientColor,sunColor,fillColor;
    simd_float3 skyScale,skyLift;
    float fogStart,fogEnd,fogExponent;
} DayKey;

// All day keys at noon use the exact approved daytime palette and intensity.
// Twilight evolves over hours of simulation, not a series of instant presets.
static const DayKey Night={0,245,0,165,1,.18f,.95f,0x7286ac,0xffd0a6,0x7495c3,
                            {.105f,.145f,.255f},{.012f,.018f,.040f},95,515,2.25f};
static const DayKey Day={12,700,1040,320,0,1,0,0xa3adb8,0xfff7e6,0xb2c2d6,
                          {1,1,1},{0,0,0},115,525,2.4f};

static simd_float3 RGB(uint32_t rgb) {
    return (simd_float3){(rgb>>16)&255,(rgb>>8)&255,rgb&255}/255.f;
}
static float Mix(float a,float b,float t) { return a+(b-a)*t; }
static float Smooth(float x) { return x*x*(3-2*x); }

float LCCityHour(double simulationSeconds,double daySeconds,float initialHour) {
    if (!isfinite(daySeconds) || daySeconds<=0) daySeconds=1800;
    if (!isfinite(simulationSeconds)) simulationSeconds=0;
    if (!isfinite(initialHour)) initialHour=12;
    double hour=fmod(initialHour+24*simulationSeconds/daySeconds,24);
    return (float)(hour<0 ? hour+24 : hour);
}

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

simd_float3 LCGradeSkyColor(LCSkyGrade grade,simd_float3 rgb,float horizonWeight) {
    return simd_clamp(rgb*grade.scale+grade.horizonLift*horizonWeight,0.f,1.f);
}

static LCSkyGrade IdentityGrade(void) { return (LCSkyGrade){{1,1,1},{0,0,0}}; }
static float GradeDelta(LCSkyGrade a,LCSkyGrade b) {
    return fmaxf(simd_reduce_max(simd_abs(a.scale-b.scale)),simd_reduce_max(simd_abs(a.horizonLift-b.horizonLift)));
}

@implementation LCPhotoSky {
    id _original;
    NSData *_base;
    size_t _width,_height;
    dispatch_queue_t _worker;
    LCSkyGrade _installed,_readyGrade;
    id _readyPhoto;
    BOOL _pending,_identity;
}

- (instancetype)initWithPhoto:(CGImageRef)photo {
    if (!photo || !(self=[super init])) return nil;
    _original=(__bridge id)photo;
    _width=CGImageGetWidth(photo);_height=CGImageGetHeight(photo);
    CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef context=CGBitmapContextCreate(NULL,_width,_height,8,_width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    CGColorSpaceRelease(rgb);
    if (!context) return nil;
    CGContextDrawImage(context,CGRectMake(0,0,_width,_height),photo);
    _base=[NSData dataWithBytes:CGBitmapContextGetData(context) length:_width*_height*4];
    CGContextRelease(context);
    _worker=dispatch_queue_create("city.photo-sky",DISPATCH_QUEUE_SERIAL);
    _installed=IdentityGrade();
    _identity=YES;
    return self;
}

- (id)photo:(LCSkyGrade)grade {
    if (GradeDelta(grade,IdentityGrade())<.0001f) return _original;
    NSMutableData *copy=[_base mutableCopy];uint8_t *pixels=copy.mutableBytes;
    // Row weight keeps the dusk tint near the real photo's horizon while
    // preserving its cloud structure and zenith. No synthetic image assets.
    for (size_t y=0;y<_height;y++) {
        float latitude=1.f-fabsf(2.f*((float)y+.5f)/(float)_height-1.f);
        simd_float3 lift=grade.horizonLift*(latitude*latitude*latitude)*255.f;
        for (size_t x=0;x<_width;x++) {
            uint8_t *p=pixels+4*(y*_width+x);
            simd_float3 c=simd_clamp((simd_float3){p[0],p[1],p[2]}*grade.scale+lift,0.f,255.f);
            p[0]=(uint8_t)(c.x+.5f);p[1]=(uint8_t)(c.y+.5f);p[2]=(uint8_t)(c.z+.5f);
        }
    }
    CGDataProviderRef data=CGDataProviderCreateWithCFData((__bridge CFDataRef)copy);
    CGColorSpaceRef rgb=CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGImageRef result=CGImageCreate(_width,_height,8,32,_width*4,rgb,(CGBitmapInfo)kCGImageAlphaPremultipliedLast,data,NULL,YES,kCGRenderingIntentDefault);
    CGColorSpaceRelease(rgb);CGDataProviderRelease(data);
    return result ? CFBridgingRelease(result) : _original;
}

- (LCSkyGrade)apply:(LCSkyGrade)grade toScene:(SCNScene *)scene initial:(BOOL)initial {
    if (initial || GradeDelta(grade,IdentityGrade())<.0001f) {
        @synchronized(self) {
            _identity=GradeDelta(grade,IdentityGrade())<.0001f;
            _readyPhoto=nil;
        }
        if (initial || GradeDelta(_installed,grade)>.0001f) {
            scene.background.contents=[self photo:grade];_installed=grade;
        }
        return _installed;
    }
    // Never allocate/grade a panorama on the frame thread during play. A
    // single worker coalesces very small colour increments; completed work
    // is installed on the caller's scene thread, not from a background task.
    @synchronized(self) {
        _identity=NO;
        if (_readyPhoto) {
            if (GradeDelta(_readyGrade,grade)<.025f) { scene.background.contents=_readyPhoto;_installed=_readyGrade; }
            _readyPhoto=nil;
        }
        if (!_pending && GradeDelta(_installed,grade)>.006f) {
            _pending=YES;
            dispatch_async(_worker,^{
                @autoreleasepool {
                    id graded=[self photo:grade];
                    @synchronized(self) {
                        if (!self->_identity) { self->_readyPhoto=graded;self->_readyGrade=grade; }
                        self->_pending=NO;
                    }
                }
            });
        }
    }
    return _installed;
}
@end
