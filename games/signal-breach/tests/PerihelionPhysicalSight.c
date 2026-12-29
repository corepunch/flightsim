// Independent full-board physical LOS oracle: the generated fixtures contain
// the exact native board and the actual compiled axial solid brush bounds.
#include "../game/BreachTactics.h"
#include "PerihelionBoardFixture.h"
#include "PerihelionOpaqueFixture.h"
#include <assert.h>
#include <math.h>
#include <stdio.h>

static bool Interval(double ax,double az,double bx,double bz,const double *r,double *entry,double *exit){
    const double a[2]={ax,az},b[2]={bx,bz};double t0=0,t1=1;
    for(int c=0;c<2;++c){
        double d=b[c]-a[c];if(d==0){if(a[c]<r[c]||a[c]>r[c+2])return false;continue;}
        double x=(r[c]-a[c])/d,y=(r[c+2]-a[c])/d;
        t0=fmax(t0,fmin(x,y));t1=fmin(t1,fmax(x,y));if(t0>t1)return false;
    }
    *entry=t0;*exit=t1;return true;
}
static bool Walkable(char c){return c=='.'||c=='E';}
int main(void){
    GridSize size={map.width,map.height,map.levels};int clear=0,blocked=0,physicalBlocked=0,grazes=0;
    for(int a=0;a<map.width*map.height;++a){
        if(!Walkable(tiles[a]))continue;GridCell p=GridCellAt(size,a);
        for(int b=a+1;b<map.width*map.height;++b){
            if(!Walkable(tiles[b]))continue;GridCell q=GridCellAt(size,b);
            bool logic=BreachTacticsHasSight(&map,p,q);if(logic)++clear;else ++blocked;
            double first=1,last=0;int hits=0;
            for(int i=0;i<sizeof(walls)/sizeof(walls[0]);++i){
                double enter,leave;
                if(!Interval(map.originX+1.5*p.x,map.originZ+1.5*p.z,map.originX+1.5*q.x,map.originZ+1.5*q.z,walls[i],&enter,&leave))continue;
                ++hits;first=fmin(first,enter);last=fmax(last,leave);
                // Grid's documented grazing-corner exception is a zero-length
                // point contact. No true interior interval may be called clear.
                if(logic&&leave-enter>1e-10){fprintf(stderr,"logical clear shot crosses solid: %d,%d to %d,%d interval=%.12g\n",p.x,p.z,q.x,q.z,leave-enter);return 1;}
            }
            if(logic&&hits){assert(last-first<=1e-10);++grazes;}
            if(!logic&&hits)++physicalBlocked;
        }
    }
    printf("exact full-board physical sight: clear=%d blocked=%d real obstacles=%d zero-length single corner grazes=%d\n",clear,blocked,physicalBlocked,grazes);
    assert(clear==38730&&blocked==110601&&physicalBlocked>20000&&grazes==119);
    return 0;
}
