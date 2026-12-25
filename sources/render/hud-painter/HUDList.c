#include "HUDPainter.h"
#include <math.h>
#include <string.h>

static bool Canvas(HUDCanvas c){return isfinite(c.width)&&isfinite(c.height)&&c.width>0&&c.height>0;}
bool HUDListBegin(HUDList *l,HUDCanvas c,HUDQuad *q,uint32_t qn,HUDBatch *b,uint32_t bn){
    if (!l) return false;
    *l=(HUDList){.canvas=c,.quads=q,.batches=b,.quadLimit=qn,.batchLimit=bn,
        .invalid=!q||!b||!qn||!bn||!Canvas(c)};
    return !l->invalid;
}
HUDClip HUDViewportClip(HUDCanvas c){return (HUDClip){.right=c.width,.top=c.height,.radius=-1};}
bool HUDListDraw(HUDList *l,HUDQuad q,uint32_t kind,uint32_t tex,HUDClip c){
    if(!l||l->invalid)return false;
    const float values[]={q.x,q.y,q.ax,q.ay,q.bx,q.by,q.u0,q.v0,q.u1,q.v1,c.left,c.bottom,c.right,c.top,c.cx,c.cy,c.radius};
    for(size_t i=0;i<sizeof(values)/sizeof(*values);i++) if(!isfinite(values[i])){l->invalid=true;return false;}
    if(kind>HUDGlyphCoverage||(kind==HUDSolid)!=(tex==HUD_NO_TEXTURE)){l->invalid=true;return false;}
    if(c.right<=c.left||c.top<=c.bottom||c.radius==0||!(q.rgba>>24))return true;
    HUDState s={c,kind};
    HUDBatch *batch=l->batchCount?l->batches+l->batchCount-1:NULL;
    bool same=batch&&batch->texture==tex&&!memcmp(&batch->state,&s,sizeof(s));
    if(l->quadCount>=l->quadLimit||(!same&&l->batchCount>=l->batchLimit)){l->invalid=true;return false;}
    if(!same){batch=&l->batches[l->batchCount++];*batch=(HUDBatch){l->quadCount,0,tex,s};}
    l->quads[l->quadCount++]=q;batch->count++;
    return true;
}
