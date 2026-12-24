#import "../src/City.h"

id<HCity> HCityOpen(NSURL *directory, NSArray<NSURL *> *roots, NSData *layout, NSError **error) {
    return [LCCityMap open:directory roots:roots layout:layout error:error];
}

static double ClockOption(NSString *key,double fallback,double minimum,double maximum) {
    NSString *value=NSProcessInfo.processInfo.environment[key];
    if (!value.length) return fallback;
    const char *input=value.UTF8String;char *end=NULL;double parsed=strtod(input,&end);
    return end!=input && !*end && isfinite(parsed) && parsed>=minimum && parsed<=maximum ? parsed : fallback;
}

static double ClockSetting(NSDictionary *settings,NSString *key,double fallback,double minimum,double maximum) {
    id value=settings[key];
    if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value)==CFBooleanGetTypeID()) return fallback;
    double number=[value doubleValue];return isfinite(number)&&number>=minimum&&number<=maximum ? number : fallback;
}

float LCCityHour(double simulationSeconds,double daySeconds,float initialHour) {
    if (!isfinite(daySeconds) || daySeconds<=0) daySeconds=1800;
    if (!isfinite(simulationSeconds)) simulationSeconds=0;
    if (!isfinite(initialHour)) initialHour=12;
    double hour=fmod(initialHour+24*simulationSeconds/daySeconds,24);
    return (float)(hour<0 ? hour+24 : hour);
}

HCityClock HCityClockForRoots(NSArray<NSURL *> *roots) {
    NSDictionary *clock=nil;
    for (NSURL *root in roots) {
        id value=LCReadCityJSON(root,@"environment/time-of-day.json",NULL);
        if ([value isKindOfClass:NSDictionary.class]) { clock=value;break; }
    }
    return (HCityClock){
        ClockOption(@"HARBOR_DAY_SECONDS",ClockSetting(clock,@"daySeconds",1800,60,86400),60,86400),
        (float)ClockOption(@"HARBOR_START_HOUR",ClockSetting(clock,@"initialHour",12,0,24),0,24),
        (float)ClockOption(@"HARBOR_FIXED_HOUR",-1,0,24)
    };
}

float HCityClockHour(HCityClock clock,double simulationSeconds) {
    return clock.fixedHour>=0 ? LCCityHour(0,clock.daySeconds,clock.fixedHour)
                              : LCCityHour(simulationSeconds,clock.daySeconds,clock.initialHour);
}
