#include "HCityResponse.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
int main(void){
assert(!HCityStaticContactSeverity(0,0,1,14,12,1));assert(!HCityStaticContactSeverity(1,1,1,14,12,1));
assert(!HCityStaticContactSeverity(1,0,0,14,12,1));assert(!HCityStaticContactSeverity(1,0,1,3,7,1));assert(!HCityStaticContactSeverity(1,0,1,8,2,1));
assert(!HCityStaticContactSeverity(1,0,1,-9,7,1));assert(!HCityStaticContactSeverity(1,0,1,10,7,0));assert(!HCityStaticContactSeverity(1,0,1,10,NAN,1));
assert(HCityStaticContactSeverity(1,0,1,8,6,1)==1);assert(HCityStaticContactSeverity(1,0,1,-10,8,-.4)==2);assert(HCityStaticContactSeverity(1,0,1,13,11,1)==3);
float ext[3]={1,1,3},a[3]={-2,0,0},b[3]={2,0,0};
assert(HCitySightCrossesBox(a,b,ext));b[0]=-1;assert(!HCitySightCrossesBox(a,b,ext));a[1]=b[1]=2;b[0]=2;assert(!HCitySightCrossesBox(a,b,ext));
HCityResponseState st;HCityResponseReset(&st);
HCityIncident ev={1,917,HIncidentDamage,2,true,true,true,false,{10,30,.1f}};
ev.playerResponsible=false;assert(!HCityResponseReport(&st,ev));ev.playerResponsible=true;
ev.sameLayer=false;assert(!HCityResponseReport(&st,ev));ev.sameLayer=true;
ev.observed=false;assert(!HCityResponseReport(&st,ev));ev.observed=true;
ev.storyAuthorized=true;assert(!HCityResponseReport(&st,ev));ev.storyAuthorized=false;
assert(HCityResponseReport(&st,ev)&&st.level==2&&HCityResponseBudget(&st)==1);
assert(!HCityResponseReport(&st,ev));ev.eventID=2;assert(!HCityResponseReport(&st,ev));
ev.subjectID=918;assert(HCityResponseReport(&st,ev)&&st.level==3&&HCityResponseBudget(&st)==2);
for(int i=0;i<1200;i++)HCityResponseTick(&st,1.0/30,false,(HResponsePoint){0});
assert(!st.level&&!st.targetValid&&!HCityResponseBudget(&st));
puts("PASS: game contact transition, responsibility, damage, same event and speed-loss gates.");}
