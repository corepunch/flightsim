#import "../native/CityLighting.h"
#import "../native/CityNative.h"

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
