#include <assert.h>
#include <math.h>
#include <stdio.h>
float HSoundApproach(float,float,float,float);
float HSoundMotorRate(float,float,int);
float HSoundPlayerGain(float,float);
float HSoundRoadGain(float);
float HSoundTrafficGain(float,float,float);
float HSoundPan(float,float);
float HSoundTownGain(float,float,float);
float HSoundWaterGain(float,float);
float HSoundStepGain(float,int);
int HSoundHiddenFoot(float*,float,float,float,int);
int HSoundFootContacts(double,double);
int main(void){
    // True idle, throttle response, gear change and reverse.
    assert(HSoundMotorRate(0,0,0)==1.f);
    assert(HSoundMotorRate(0,1,0)>HSoundMotorRate(0,0,0));
    assert(HSoundMotorRate(7.99,1,0)>HSoundMotorRate(8.01,1,0));
    assert(HSoundMotorRate(-12,.4,0)==HSoundMotorRate(12,.4,0));
    assert(HSoundMotorRate(0,0,1)==1.f);
    float maxDrive=0,maxWalk=0;
    for(int i=0;i<1100;i++){
        float v=i*.05f;
        for(int p=0;p<=10;p++){
            float pedal=p*.1f;
            for(int d=0;d<2;d++)assert(HSoundMotorRate(v,pedal,d)>=1.f&&HSoundMotorRate(v,pedal,d)<=3.2f);
            float other=3*HSoundTrafficGain(0,v,1);
            float amb=HSoundTownGain(10,0,0)+HSoundWaterGain(1,0);
            maxDrive=fmaxf(maxDrive,HSoundPlayerGain(v,pedal)+HSoundRoadGain(v)+other+amb);
            maxWalk=fmaxf(maxWalk,HSoundStepGain(v,1)+other+amb);
        }
    }
    assert(maxDrive<.92f&&maxWalk<.70f);
    assert(HSoundRoadGain(0)==0&&HSoundRoadGain(10)<HSoundRoadGain(20));
    assert(HSoundTrafficGain(0,0,1)>HSoundTrafficGain(10,0,1));
    assert(HSoundTrafficGain(10,10,1)>4*HSoundTrafficGain(25,10,1));
    assert(HSoundTrafficGain(48,20,1)==0);
    assert(HSoundTrafficGain(5,12,0)<HSoundTrafficGain(5,12,1)*.25f);
    assert(HSoundPan(8,8)>.85f&&HSoundPan(-8,8)<-.85f&&HSoundPan(0,0)==0);
    assert(HSoundTownGain(0,1,1)<HSoundTownGain(5,0,0));
    assert(HSoundWaterGain(0,0)==0&&HSoundWaterGain(1,1)<HSoundWaterGain(1,0)*.16f);
    float gain=0;
    for(int i=0;i<10;i++)gain=HSoundApproach(gain,1,.01f,.10f);
    assert(fabsf(gain-(1-expf(-1)))<1e-5f);
    assert(HSoundApproach(.4,1,0,.1)==.4f);
    float phase=0;int count=0;
    for(int i=0;i<600;i++)count+=HSoundHiddenFoot(&phase,1.3f/60,1.3f,1.f/60,1);
    assert(count==17);
    assert(HSoundHiddenFoot(&phase,20,1.3f,1.f/60,1)==0&&phase==0);
    assert(HSoundHiddenFoot(&phase,.05f,2,1.f/60,0)==0);
    assert(HSoundFootContacts(.49,.50)==1&&HSoundFootContacts(.50,.51)==0);
    assert(HSoundFootContacts(.99,1.01)==1&&HSoundFootContacts(1.1,1.1)==0);
    assert(HSoundFootContacts(1.5,0)==0&&HSoundFootContacts(.1,10)==0);
    printf("PASS: 24,200 RPM/gain cases, monotonic distance/pan/occlusion, frame-rate independent easing, 17 stride contacts/13m and teleport/airborne rejection. Worst summed drive %.3f, walk %.3f.\n",maxDrive,maxWalk);
    return 0;
}

