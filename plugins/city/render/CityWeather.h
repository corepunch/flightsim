#pragma once
#include <math.h>
#include <stdbool.h>
#include <string.h>

// Presentation-only atmosphere. No wall clock, RNG, world state, gameplay
// or traffic inputs: save/resume and repeated elapsed times agree exactly.
typedef enum { LCWeatherCycle, LCWeatherClear, LCWeatherOvercast, LCWeatherHaze } LCWeatherMode;
typedef struct { float clouds,haze; } LCWeatherState;

// An explicit fixed weather is independent of the clock. Old fixed-hour
// QA fixtures remain clear by default, including long traffic captures.
static inline LCWeatherMode LCWeatherModeForOverride(const char *text,bool fixedHour) {
    if(text&&*text) {
        if(!strcmp(text,"clear"))return LCWeatherClear;
        if(!strcmp(text,"overcast"))return LCWeatherOvercast;
        if(!strcmp(text,"haze"))return LCWeatherHaze;
        if(!strcmp(text,"cycle"))return LCWeatherCycle;
    }
    return fixedHour?LCWeatherClear:LCWeatherCycle;
}
static inline float LCWeatherUnit(float t) { return fminf(1,fmaxf(0,t)); }
static inline float LCWeatherSmooth(double x,double from,double to) {
    float t=LCWeatherUnit((float)((x-from)/(to-from)));
    return t*t*(3-2*t);
}
static inline float LCWeatherMix(float a,float b,float t) { return a+(b-a)*t; }
static inline LCWeatherState LCWeatherAt(double seconds,LCWeatherMode mode) {
    const LCWeatherState clear={0,0},cloud={1,0},haze={.38f,1};
    switch(mode) {
        case LCWeatherClear:return clear;
        case LCWeatherOvercast:return cloud;
        case LCWeatherHaze:return haze;
        default:break;
    }
    // Twelve-minute deterministic coastal sequence. Smoothstep gives zero
    // slope at all boundaries and exact clear at both sides of the wrap.
    if(!isfinite(seconds)||seconds<=0)return clear;
    double t=fmod(seconds,720.);
    if(t<=90||t>=570)return clear;
    if(t<165)return (LCWeatherState){LCWeatherSmooth(t,90,165),0};
    if(t<=285)return cloud;
    if(t<375){float a=LCWeatherSmooth(t,285,375);return (LCWeatherState){LCWeatherMix(cloud.clouds,haze.clouds,a),a};}
    if(t<=480)return haze;
    float a=1-LCWeatherSmooth(t,480,570);
    return (LCWeatherState){haze.clouds*a,a};
}
static inline float LCWeatherDelta(LCWeatherState a,LCWeatherState b) {
    return fmaxf(fabsf(a.clouds-b.clouds),fabsf(a.haze-b.haze));
}

// Relative to the existing approved day/night lighting, not a second time
// curve. Cloud softens the key light and maintains ambient/form readability;
// coastal haze limits the far view but does not erase nearby blocks.
// A real night remains dark, with its original lamp/window timing.
typedef struct {
    float ambient,sun,fill,reflection,fogStart,fogEnd,fogExponent,shadowRadius,shadowOpacity;
} LCWeatherFactors;
static inline LCWeatherFactors LCWeatherFactorsAt(LCWeatherState state,float daylight) {
    float c=LCWeatherUnit(state.clouds),h=LCWeatherUnit(state.haze),d=LCWeatherUnit(daylight);
    return (LCWeatherFactors){
        1+d*(.17f*c+.05f*h),1-.80f*c-.12f*h,1+d*(.18f*c+.08f*h),
        1-.18f*c-.08f*h,1-.17f*c-.43f*h,1-.17f*c-.47f*h,1-.06f*c-.18f*h,
        // Filter radii are in sun-map texels; cloud/haze still soften the sun.
        .65f+1.54f*c+.74f*h,.95f-.38f*c-.10f*h
    };
}
