// Portable, actual weather policy used by the SceneKit presentation.
#include "../render/CityWeather.h"
#include <assert.h>
#include <stdio.h>

int main(void) {
    LCWeatherState clear=LCWeatherAt(0,LCWeatherCycle),cloud=LCWeatherAt(240,LCWeatherCycle),haze=LCWeatherAt(420,LCWeatherCycle);
    assert(clear.clouds==0&&clear.haze==0);
    assert(cloud.clouds==1&&cloud.haze==0);
    assert(haze.clouds==.38f&&haze.haze==1);
    assert(LCWeatherDelta(clear,LCWeatherAt(720,LCWeatherCycle))==0);
    assert(LCWeatherDelta(clear,LCWeatherAt(-1,LCWeatherCycle))==0);
    assert(LCWeatherDelta(clear,LCWeatherAt(NAN,LCWeatherCycle))==0);
    assert(LCWeatherModeForOverride(NULL,true)==LCWeatherClear);
    assert(LCWeatherModeForOverride("bad",true)==LCWeatherClear);
    assert(LCWeatherModeForOverride(NULL,false)==LCWeatherCycle);
    assert(LCWeatherModeForOverride("cycle",true)==LCWeatherCycle);
    assert(LCWeatherModeForOverride("overcast",true)==LCWeatherOvercast);
    assert(LCWeatherModeForOverride("haze",false)==LCWeatherHaze);
    assert(LCWeatherModeForOverride("clear",false)==LCWeatherClear);
    LCWeatherFactors f=LCWeatherFactorsAt(clear,1);
    assert(f.ambient==1&&f.sun==1&&f.fill==1&&f.reflection==1&&f.fogStart==1&&f.fogEnd==1&&f.fogExponent==1&&f.shadowRadius==.65f&&f.shadowOpacity==.95f);
    const float clearRadius=f.shadowRadius;
    float maxStep=0;
    for(int tick=0;tick<720*60;++tick) {
        double t=(double)tick/60.;LCWeatherState a=LCWeatherAt(t,LCWeatherCycle),b=LCWeatherAt(t+1./60.,LCWeatherCycle);
        assert(LCWeatherDelta(a,LCWeatherAt(t+1440.,LCWeatherCycle))<.000002f);
        assert(LCWeatherDelta(a,LCWeatherAt(t,LCWeatherCycle))==0);
        assert(a.clouds>=0&&a.clouds<=1&&a.haze>=0&&a.haze<=1);
        maxStep=fmaxf(maxStep,LCWeatherDelta(a,b));
        for(int i=0;i<2;++i) {
            f=LCWeatherFactorsAt(a,(float)i);
            assert(f.sun>=.19f&&f.sun<=1&&f.ambient>=1&&f.fill>=1&&f.reflection>=.73f);
            assert(f.fogStart*115>40&&f.fogEnd*525>220&&f.fogEnd*525>f.fogStart*115+120);
            assert(f.shadowRadius>=.65f&&f.shadowRadius<2.5f&&f.shadowOpacity>=.55f&&f.shadowOpacity<=.95f);
            if(!i)assert(f.ambient==1&&f.fill==1); // no brightened nighttime fill
        }
        assert(LCWeatherDelta(clear,LCWeatherAt(t,LCWeatherClear))==0);
        assert(LCWeatherDelta(cloud,LCWeatherAt(t,LCWeatherOvercast))==0);
        assert(LCWeatherDelta(haze,LCWeatherAt(t,LCWeatherHaze))==0);
    }
    assert(maxStep<.00035f);
    LCWeatherFactors c=LCWeatherFactorsAt(cloud,1),h=LCWeatherFactorsAt(haze,1);
    assert(c.sun<.25f&&c.ambient>1.1f&&c.shadowRadius>3*clearRadius&&c.shadowOpacity<.60f);
    assert(h.fogEnd<c.fogEnd&&h.fogStart<c.fogStart&&h.sun>c.sun);
    printf("PASS 43200 deterministic 60Hz weather ticks + exact wrap/clear override; max weight/frame %.7f\n",maxStep);
    printf("Clear noon sun=1040 fog=115..525; overcast sun=%.0f fog=%.0f..%.0f shadow=%.2f; coastal haze sun=%.0f fog=%.0f..%.0f shadow=%.2f\n",1040*c.sun,115*c.fogStart,525*c.fogEnd,c.shadowRadius,1040*h.sun,115*h.fogStart,525*h.fogEnd,h.shadowRadius);
    return 0;
}
