#include "../WorldTriggers.h"
#include <assert.h>
#include <stdlib.h>
#include <stdio.h>
#include <string.h>

typedef struct { WTEvent e[256]; int count; WTWorld *world; } Log;
static void capture(void *ctx,WTEvent e) {
    Log *l=ctx; assert(l->count<256); l->e[l->count++]=e;
    if(l->world)assert(!WTWorldAdvance(l->world,e.tick,capture,ctx));
}
static void entry(WTWorld *w,uint32_t team,uint64_t tick,int y,Log *l) {
    assert(WTWorldMove(w,25,team,(WTPoint){-10,y,0},(WTPoint){50,y,0},tick,capture,l));
}
int main(void) {
    uint32_t ids[]={1,8}; WTVolume vs[]={
        {{{20,-2,-2},{24,2,2}},10,8,1,0,0,false,0},
        {{{5,-2,-2},{10,2,2}},20,1,1,4,0,false,0},
        {{{5,-2,-2},{12,2,2}},19,8,1,0,0,true,0},
        {{{1,-2,-2},{3,2,2}},30,1,2,10,5,false,0},
        {{{6,-2,-2},{15,2,2}},29,8,2,0,5,true,0},
    };
    WTWorld *w=WTWorldCreate(vs,5,ids,2); assert(w&&WTWorldVolumeCount(w)==5);
    Log l={.world=w}; entry(w,1,10,2,&l); assert(!l.count); // tangent
    entry(w,1,10,0,&l); assert(l.count==3&&l.e[0].trigger==19&&l.e[1].trigger==20&&l.e[2].trigger==10);
    entry(w,1,11,0,&l); assert(l.count==4&&l.e[3].trigger==10); // once and cooldown
    entry(w,2,11,0,&l); assert(l.count==4);
    assert(WTWorldAdvance(w,15,capture,&l)&&l.count==4);
    size_t n=WTWorldSaveSize(w); uint8_t *save=malloc(n),*other=malloc(n); assert(save&&other&&WTWorldSave(w,save,n));
    WTVolume shuffled[]={vs[3],vs[1],vs[2],vs[0],vs[4]}; WTWorld *copy=WTWorldCreate(shuffled,5,ids,2);
    assert(copy&&WTWorldRestore(copy,save,n)); assert(WTWorldSave(copy,other,n)&&!memcmp(save,other,n));
    save[n-12]=255; assert(!WTWorldRestore(copy,save,n)); save[n-12]=0;
    assert(WTWorldSave(copy,other,n)&&!memcmp(save,other,n));
    Log replay={.world=copy}; assert(WTWorldAdvance(copy,23,capture,&replay)); assert(replay.count==2);
    assert(replay.e[0].trigger==29&&replay.e[0].actor==25&&replay.e[0].tick==16&&replay.e[1].trigger==30);
    assert(!WTWorldAdvance(copy,22,capture,&replay));
    assert(WTWorldMove(copy,25,1,(WTPoint){6,1,0},(WTPoint){8,1,0},24,capture,&replay)&&replay.count==2); // holding
    assert(WTWorldMove(copy,1,1,(WTPoint){-5,0,0},(WTPoint){5,0,0},25,capture,&replay)&&replay.count==2);
    assert(WTWorldMove(copy,1,1,(WTPoint){5,0,0},(WTPoint){6,0,0},25,capture,&replay)&&replay.count==3);
    assert(!WTWorldMove(copy,0,1,(WTPoint){0},(WTPoint){5,0,0},25,capture,&replay));
    vs[0].id=20; assert(!WTWorldCreate(vs,5,ids,2)); vs[0].id=10;
    vs[0].target=42; assert(!WTWorldCreate(vs,5,ids,2)); vs[0].target=1;
    WTWorld *changed=WTWorldCreate(vs,5,ids,2); assert(changed&&!WTWorldRestore(changed,save,n));
    WTVolume rooms[]={{{{0,0,0},{10,10,10}},11,8,1,0,0,false,2},
                      {{{0,0,10},{10,10,20}},12,8,1,0,0,false,3},
                      {{{0,0,0},{10,10,10}},90,1,2,0,0,false,0},
                      {{{2,0,2},{8,10,8}},300,1,1,0,0,false,1}};
    WTWorld *zones=WTWorldCreateRegions(rooms,4,ids,2);WTContact contact={0};Log z={0};assert(zones);
    WTPoint p={2,0,2};assert(WTWorldTrackPoint(zones,&contact,p,1,1,1,capture,&z)&&contact.target==1&&z.e[0].trigger==300);
    p.x=0;assert(WTWorldTrackPoint(zones,&contact,p,1,1,2,capture,&z)&&contact.target==8&&z.count==2);
    p.z=10;assert(WTWorldTrackPoint(zones,&contact,p,1,1,3,capture,&z)&&z.count==2);
    p.z=20;assert(WTWorldTrackPoint(zones,&contact,p,1,1,4,capture,&z)&&z.count==2);
    p.z=21;assert(WTWorldTrackPoint(zones,&contact,p,1,1,5,capture,&z)&&!contact.target&&!z.e[2].trigger&&z.count==3);
    assert(!WTWorldSaveSize(zones)&&!WTWorldSave(zones,save,n)&&!WTWorldRestore(zones,save,n));
    assert(!WTWorldAdvance(zones,2,capture,&z)&&!WTWorldMove(zones,1,1,p,p,2,capture,&z));
    WTWorldDestroy(zones);
    WTWorldDestroy(changed); WTWorldDestroy(w); WTWorldDestroy(copy); free(other); free(save);
    puts("PASS: ordered swept enter, tangency, team routing, cooldown, once, delayed tie-break, save/restore, invalid bindings");
}
