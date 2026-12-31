#import "../native/CityLighting.h"
#import "../native/CityPresentation.h"

float HCityConfigureView(NSDictionary *presentation) {
    static float metres;
    static dispatch_once_t once;
    dispatch_once(&once,^{
        id configured=presentation[@"cityViewMetres"];
        float fallback=[configured isKindOfClass:NSNumber.class] ? [configured floatValue] : 525;
        float requested=[NSProcessInfo.processInfo.environment[@"CITY_VIEW_METRES"] floatValue];
        if(!isfinite(requested) || requested<96)requested=fallback;
        metres=isfinite(requested) && requested>=96 ? fminf(525,requested) : 525;
    });
    return metres;
}

float LCCityViewDistance(void) { return HCityConfigureView(nil); }

LCPaint *LCCityPaint(uint32_t rgb, CGFloat alpha) {
    return [LCPaint colorWithRed:((rgb >> 16) & 255)/255.0 green:((rgb >> 8) & 255)/255.0
                           blue:(rgb & 255)/255.0 alpha:alpha];
}
