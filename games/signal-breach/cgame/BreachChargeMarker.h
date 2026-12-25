#pragma once
#import "BreachBoard.h"
#include <math.h>
#import "../../../sources/world/World.h"

// Tactical charge warnings are a deliberately separate visual language
// from the gold selection/blue path/red shot rings: four broad red corner
// brackets stay inside the precise locked tile, not through walls.
enum { BreachChargeWarningColor = 0xff5d4c };
static inline simd_float3 BreachChargeWarningCenter(const BreachTacticsMap *map,GridCell cell,id<WorldCollisionV1> collision) {
    simd_float3 center=BreachBoardCenter(map,cell,0);
    float top=center.y;
    if(map->elevation && collision) {
        // Sample actual support under the bracket corners and limbs.
        // A cell may contain three baked treads; the warning is a horizontal
        // tactical glyph above their highest actual surface, not a floating
        // actor or an X-ray overlay. A flat tile needs only the tiny bias.
        for(int x=-1;x<=1;x+=2)for(int z=-1;z<=1;z+=2)for(int k=0;k<3;k++) {
            simd_float3 p=center+(simd_float3){x*(k==1?.39f:.665f),0,z*(k==2?.39f:.665f)};
            simd_float3 high=p+(simd_float3){0,.36f,0},low=p-(simd_float3){0,.36f,0};
            WorldTrace support=[collision traceFrom:high to:low mins:0 maxs:0 purpose:WorldTraceSolid];
            if(support.hit&&!support.startSolid&&support.normal.y>.8f)
                top=fmaxf(top,high.y+(low.y-high.y)*support.fraction);
        }
    }
    center.y=top+.045f;return center;
}
