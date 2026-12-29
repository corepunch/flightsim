#include "HDeliveryRun.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
/* Compact test stations exercise same ordered gates/dwell contract as the
 * actual serialized proof. Host is responsible for collision validation. */
static HDeliveryPlan Plan={11,160,173,2,3.3,5,8,11,12.3,14,18,1.5,10};
static HDeliveryObservation Obs(uint64_t owner,float progress,float speed) {
    return (HDeliveryObservation){owner,progress,speed,.01f,true,true,true,true,true,true};
}
static float Step(HDeliveryRun *r,HDeliveryObservation o){return HDeliveryStep(r,Plan,o,.1f);}
static void Reach(HDeliveryRun *r,float to) {
    while(r->progress<to-.001f){
        float next=fminf(to,r->progress+.125f);
        HDeliveryObservation o=Obs(99,next,.2f);
        Step(r,o);
    }
}
static void RealStations(void) {
    // Exact stations derived from the serialized yard-05.json candidate;
    // geometry already checked independently. This tests adapter sequencing,
    // not physical native motion.
    HDeliveryPlan actual={11,160,173,37.873673f,39.169016f,46.553074f,
                         77.575916f,104.700264f,105.999664f,113.591284f,
                         139.858026f,1.5f,10};
    assert(HDeliveryPlanValid(actual));
    HDeliveryRun run={0};HDeliveryCandidate c={99,11,.33f,.2f,1,true,true};
    assert(HDeliveryBegin(&run,actual,c)&&run.progress>.3f);
    const float stops[]={actual.entryHold,actual.apronStop,actual.exitHold,actual.rejoin};
    for(int stage=0;stage<4;stage++){
        float target=stops[stage]-(stage==3?0:.1f);
        while(run.progress<target-.001f){
            HDeliveryObservation o=Obs(99,fminf(target,run.progress+.04f),1.5f);
            HDeliveryStep(&run,actual,o,1.f/30);
        }
        HDeliveryObservation o=Obs(99,target,stage==3?1.5f:0);
        float cap=HDeliveryStep(&run,actual,o,1.f/30);
        if(stage==0||stage==2) {
            assert(cap==0); // settle even .1m before exact hold; no advance
            o.sidewalkClear=false;assert(HDeliveryStep(&run,actual,o,1.f/30)==0);
            o.sidewalkClear=true;assert(HDeliveryStep(&run,actual,o,1.f/30)>0);
        } else if(stage==1) {
            assert(cap==0&&run.phase==HDeliveryDwell);
            for(int i=0;i<299;i++)HDeliveryStep(&run,actual,o,1.f/30);
            assert(run.phase==HDeliveryDwell);
            HDeliveryStep(&run,actual,o,1.f/30);assert(run.phase==HDeliveryOutbound);
        } else assert(run.phase==HDeliveryReadyResume);
    }
    assert(HDeliveryComplete(&run,99,true));
}
int main(void) {
    assert(HDeliveryPlanValid(Plan));
    HDeliveryPlan wrong=Plan;wrong.exitHold=wrong.apronStop;
    assert(!HDeliveryPlanValid(wrong));
    HDeliveryRun run={0};
    HDeliveryCandidate c={99,11,0,.2f,1,true,true};
    HDeliveryCandidate bad=c;bad.eligible=false;
    assert(!HDeliveryBegin(&run,Plan,bad)&&!run.owner);
    bad=c;bad.flow=12;assert(!HDeliveryBegin(&run,Plan,bad));
    bad=c;bad.sourceOffset=2;assert(!HDeliveryBegin(&run,Plan,bad));
    bad=c;bad.groundLevel=false;assert(!HDeliveryBegin(&run,Plan,bad));
    assert(HDeliveryBegin(&run,Plan,c));assert(!HDeliveryBegin(&run,Plan,c));
    assert(Step(&run,Obs(98,0,0))==0);
    assert(Step(&run,Obs(99,8,1))==0&&run.phase==HDeliveryApproach&&run.progress==0);
    Reach(&run,2);HDeliveryObservation o=Obs(99,2,0);
    assert(Step(&run,o)==0&&run.phase==HDeliveryEntryWait);
    o.sidewalkClear=false;assert(Step(&run,o)==0&&run.phase==HDeliveryEntryWait);
    o.sidewalkClear=true;o.downstreamClear=false;assert(Step(&run,o)==0);
    o.downstreamClear=true;assert(Step(&run,o)>0&&run.phase==HDeliveryInbound);
    o.progress=2.1;o.speed=.1f;o.sidewalkClear=false;assert(Step(&run,o)==0);
    Reach(&run,8);o=Obs(99,8,0);assert(Step(&run,o)==0&&run.phase==HDeliveryDwell);
    for(int i=0;i<30;i++)assert(Step(&run,o)==0);
    float elapsed=run.dwellElapsed;
    o.bodyAtCheckpoint=false;assert(Step(&run,o)==0&&run.dwellElapsed==elapsed);
    o.bodyAtCheckpoint=true;
    for(int i=0;i<69;i++)assert(Step(&run,o)==0);
    assert(run.phase==HDeliveryDwell);
    assert(Step(&run,o)==0&&run.phase==HDeliveryOutbound);
    Reach(&run,11);o=Obs(99,11,0);assert(Step(&run,o)==0&&run.phase==HDeliveryExitWait);
    o.sidewalkClear=false;assert(Step(&run,o)==0);
    o.sidewalkClear=true;o.downstreamClear=false;assert(Step(&run,o)==0);
    o.downstreamClear=true;assert(Step(&run,o)>0&&run.phase==HDeliveryRejoining);
    Reach(&run,17.75f);o=Obs(99,17.85f,.2f);o.downstreamClear=false;assert(Step(&run,o)==0);
    o=Obs(99,17.95f,.2f);o.continuousRejoin=false;assert(Step(&run,o)==0&&run.phase==HDeliveryRejoining);
    o.continuousRejoin=true;assert(Step(&run,o)>0&&run.phase==HDeliveryReadyResume);
    assert(!HDeliveryComplete(&run,99,false)&&run.owner==99);
    assert(!HDeliveryComplete(&run,98,true)&&run.owner==99);
    assert(HDeliveryComplete(&run,99,true)&&!run.owner&&run.phase==HDeliveryIdle);
    RealStations();
    puts("PASS: live identity, wrong flow/layer, reservation, two real holds, paused dwell, walker/lane checks, no early handoff, atomic resume");
}
