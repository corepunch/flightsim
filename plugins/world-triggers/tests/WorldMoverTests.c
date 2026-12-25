#include "../WorldTriggers.h"
#include <assert.h>
#include <limits.h>
#include <stdio.h>
static bool occupied(void *ctx,WTBox old,WTBox next) {
    (void)old; return WTMoverTrace(next,*(WTPoint*)ctx,*(WTPoint*)ctx,(WTPoint){0},(WTPoint){0},NULL);
}
int main(void) {
    WTMover door={{{-500,0,-100},{500,2000,100}},{0,2000,0},4};
    WTMoverState s={0}; WTBox b; double f=-1;
    WTPoint a={0,1000,-1000},z={0,1000,1000},zero={0};
    assert(WTMoverBounds(&door,s,&b)&&WTMoverTrace(b,a,z,zero,zero,&f)&&f==.45);
    assert(WTMoverTrace(b,a,z,(WTPoint){-80,-400,-100},(WTPoint){80,400,100},&f)&&f==.4);
    assert(WTMoverSetGoal(&door,&s,true));
    for(unsigned i=1;i<=4;i++)assert(WTMoverStep(&door,&s,NULL,NULL)&&s.phase==i);
    assert(!s.direction&&WTMoverBounds(&door,s,&b)&&!WTMoverTrace(b,a,z,zero,zero,&f));
    assert(WTMoverSetGoal(&door,&s,false));
    WTPoint occupant={0,1750,0}; assert(!WTMoverStep(&door,&s,occupied,&occupant)&&s.phase==4);
    assert(WTMoverStep(&door,&s,NULL,NULL)&&s.phase==3);
    assert(WTMoverSetGoal(&door,&s,true)&&WTMoverStep(&door,&s,NULL,NULL)&&s.phase==4);
    WTMover lift={{{0,-50,0},{500,0,500}},{0,2300,0},23}; s=(WTMoverState){0};
    assert(WTMoverSetGoal(&lift,&s,true));
    for(int i=0;i<23;i++)assert(WTMoverStep(&lift,&s,NULL,NULL));
    assert(WTMoverBounds(&lift,s,&b)&&b.max.y==2300);
    lift.travel.x=INT_MAX; assert(!WTMoverValid(&lift));
    puts("PASS: physical door rays/hulls, authoritative motion, clear opening, occupied closing, reversal, lift endpoint");
}
