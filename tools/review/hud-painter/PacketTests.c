#include "../../../sources/render/hud-painter/HUDPainter.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>
int main(void){
    HUDCanvas c={400,225}; HUDQuad buf[5],q={.ax=2,.by=8,.rgba=0xff112233};HUDBatch batches[3];HUDList l;
    HUDClip full=HUDViewportClip(c),circle=full;circle.radius=5;circle.cx=30;circle.cy=80;
    assert(HUDListBegin(&l,c,buf,5,batches,3));
    assert(HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full));assert(HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full));
    assert(HUDListDraw(&l,q,HUDGlyphCoverage,1,circle));assert(HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full));
    assert(l.quadCount==4&&l.batchCount==3&&batches[0].count==2&&batches[1].first==2&&batches[2].first==3);
    q.rgba=0;assert(HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full)&&l.quadCount==4);q.rgba=0xffffffff;
    assert(!HUDListDraw(&l,q,HUDGlyphCoverage,1,full)&&l.invalid&&l.quadCount==4);
    assert(!HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full)); // entire packet fails, no silent half-HUD
    assert(HUDListBegin(&l,c,buf,1,batches,1));assert(!HUDListDraw(&l,q,HUDSolid,2,full));
    assert(HUDListBegin(&l,c,buf,1,batches,1));assert(!HUDListDraw(&l,q,HUDGlyphCoverage,HUD_NO_TEXTURE,full));
    assert(HUDListBegin(&l,c,buf,1,batches,1));q.x=NAN;assert(!HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full));
    assert(!HUDListBegin(&l,(HUDCanvas){0,45},buf,5,batches,3));
    assert(HUDListBegin(&l,c,buf,1,batches,1));q.x=0;circle.radius=0;
    assert(HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,circle)&&l.quadCount==0);
    assert(HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full));assert(!HUDListDraw(&l,q,HUDSolid,HUD_NO_TEXTURE,full)&&l.invalid);
    puts("HUD packet: order, batching, bounded overflow, empty clip/alpha, ABI and malformed inputs passed");
}
