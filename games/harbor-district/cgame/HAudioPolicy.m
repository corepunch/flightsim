// Harbor sound policy: portable numerical code, no engine dependencies.
// Production declarations belong in the existing Harbor.h.
#include <math.h>

static float Clamp(float x,float low,float high) { return fminf(high,fmaxf(low,x)); }
static float Smooth(float a,float b,float x) {
    float t=Clamp((x-a)/(b-a),0,1);return t*t*(3-2*t);
}
float HSoundApproach(float current,float target,float seconds,float constant) {
    if (!(seconds>0) || !isfinite(seconds)) return current;
    return current+(target-current)*(-expm1f(-fminf(seconds,.25f)/fmaxf(constant,.01f)));
}
float HSoundMotorRate(float speed,float accelerator,int diesel) {
    float v=Clamp(fabsf(speed),0,55),pedal=Clamp(accelerator,0,1);
    // A small automatic gearbox model. Rate is actual resampling/pitch,
    // not AVAudioPlayer.rate (which preserves pitch). Revs fall at a shift.
    // The CC0 motor loops are steady idle recordings. Keep them at their
    // recorded pitch at idle; relative pitch follows the simulated gearbox.
    // Avoid extreme resampling or saturation across the low-speed shifts.
    float idle=diesel?650:800,ratio;
    if(diesel)ratio=v<6?155:v<11?100:v<18?66:v<26?47:35;
    else ratio=v<8?175:v<14?108:v<22?72:v<32?52:39;
    float rev=idle+v*ratio+pedal*(diesel?220:350)*(1-.68f*Smooth(0,12,v));
    return Clamp(rev/idle,1.0f,3.2f);
}
float HSoundPlayerGain(float speed,float accelerator) {
    return .13f+.105f*Clamp(accelerator,0,1)+.075f*Smooth(0,23,fabsf(speed));
}
float HSoundRoadGain(float speed) { return .115f*Smooth(.5f,24,fabsf(speed)); }
float HSoundTrafficGain(float distance,float speed,float visibility) {
    float d=fmaxf(distance,0);
    if(!isfinite(distance)||d>=48)return 0;
    float falloff=(1-Smooth(27,48,d))/(1+(d/7)*(d/7));
    return .105f*falloff*(.54f+.46f*Smooth(0,15,fabsf(speed)))*(.23f+.77f*Clamp(visibility,0,1));
}
float HSoundPan(float side,float distance) {
    return Clamp(.88f*side/fmaxf(2,distance),-.88f,.88f);
}
float HSoundTownGain(float activeTraffic,float night,float shelter) {
    return (.027f+.040f*Smooth(0,10,activeTraffic))*(1-.28f*Clamp(night,0,1))*(1-.57f*Clamp(shelter,0,1));
}
float HSoundWaterGain(float coast,float shelter) {
    return .073f*Clamp(coast,0,1)*(1-.85f*Clamp(shelter,0,1));
}
float HSoundStepGain(float speed,int landing) {
    return landing?.24f:.12f+.10f*Smooth(.75f,6.5f,fabsf(speed));
}
// Distance fallback ONLY while the actual foot animation is hidden (photo
// mode). Ordinary gameplay should trigger at the existing Mixamo stride
// phase boundaries instead of creating a second walking clock.
int HSoundHiddenFoot(float *phase,float metres,float speed,float dt,int grounded) {
    if(!grounded||speed<.22f||!isfinite(metres)||metres<0||metres>speed*dt+.15f){
        *phase=0;return 0;
    }
    float stride=.75f+.60f*Smooth(1.3f,6.5f,speed);
    *phase+=metres/stride;
    int count=(int)floorf(*phase);
    *phase-=count;
    return count>2?2:count;
}
int HSoundFootContacts(double before,double after) {
    if(!isfinite(before)||!isfinite(after)||after<before||after-before>2)return 0;
    int n=(int)(floor(after*2)-floor(before*2));
    return n>2?2:n;
}

