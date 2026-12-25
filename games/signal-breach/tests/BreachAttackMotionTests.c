#include "../cgame/BreachAttackMotion.h"
#include <assert.h>
#include <stdio.h>

static void cycle(float tick){
    BreachAttackMotionClock a={0},b={0};
    BreachAttackMotionSample sample=BreachSampleContactMotion(&a,true,0);
    assert(sample.anticipation==0 && sample.strike==0 && sample.progress==0);
    float time=0,peakStrike=0,peakTime=0;
    while(time<BreachContactDurationSeconds){
        float next=fminf(time+tick,BreachContactDurationSeconds);
        sample=BreachSampleContactMotion(&a,true,next-time);
        if(sample.strike>peakStrike){peakStrike=sample.strike;peakTime=next;}
        assert(sample.anticipation>=0 && sample.anticipation<=1 && sample.strike>=0 && sample.strike<=1);
        assert(a.elapsed<=BreachContactDurationSeconds && !b.active && b.elapsed==0);
        time=next;
    }
    assert(fabsf(peakTime-BreachContactImpactSeconds)<tick+.001f && peakStrike>.80f);
    assert(sample.strike<.0001f && sample.anticipation==0);
    // Held input cannot repeat a strike. New command gets a fresh clock.
    sample=BreachSampleContactMotion(&a,true,1);
    assert(sample.strike==0 && sample.anticipation==0 && sample.progress==1);
    BreachSampleContactMotion(&a,false,0);
    BreachSampleContactMotion(&a,true,0);
    sample=BreachSampleContactMotion(&a,true,BreachContactImpactSeconds);
    assert(fabsf(sample.strike-1)<.00001f);
    sample=BreachSampleContactMotion(&a,false,.03f);
    assert(sample.strike==0 && !a.active);
}
int main(void){
    for(int fps=20;fps<=144;fps+=4)cycle(1.f/fps);
    puts("Contact motion: 32 frame rates, single stroke, exact strike, cloned clocks and reset passed");
    return 0;
}
