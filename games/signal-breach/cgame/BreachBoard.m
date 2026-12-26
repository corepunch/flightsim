#import "BreachBoard.h"
#include <limits.h>

// MARK: - Tactical grid

static int GridNumber(id object,int fallback) {
    if (![object isKindOfClass:NSNumber.class]) return fallback;
    double v=[object doubleValue];
    return isfinite(v) && v>=INT_MIN && v<=INT_MAX && trunc(v)==v ? (int)v : fallback;
}
static BOOL ParseDepotCell(id row,BreachTacticsCell *cell) {
    if (![row isKindOfClass:NSArray.class] || [row count]<3) return NO;
    *cell=(BreachTacticsCell){GridNumber(row[0],-1),GridNumber(row[1],-1),GridNumber(row[2],-1)};
    return cell->x>=0 && cell->z>=0 && cell->level>=0;
}
static BOOL GridMask(id rows,int count,uint8_t *bytes) {
    if (![rows isKindOfClass:NSArray.class] || [rows count]!=(NSUInteger)count) return NO;
    for (int i=0;i<count;i++) {
        int n=GridNumber(rows[i],-1);
        if (n<0 || n>15) return NO;
        bytes[i]=(uint8_t)n;
    }
    return YES;
}
BOOL BreachLoadGrid(id object, BreachTacticsMap *map, BreachBoardStorage *storage) {
    *map=(BreachTacticsMap){0};
    if (![object isKindOfClass:NSDictionary.class]) return NO;
    NSDictionary *grid=object;
    map->width=GridNumber(grid[@"width"],0);
    map->height=GridNumber(grid[@"height"],0);
    map->levels=GridNumber(grid[@"levels"],0);
    if (map->width<1 || map->width>BreachTacticsMaxWidth || map->height<1 ||
        map->height>BreachTacticsMaxHeight || map->levels!=1) return NO;
    int count=map->width*map->height*map->levels;
    id origin=grid[@"origin"], tiles=grid[@"tiles"], units=grid[@"units"];
    if (![origin isKindOfClass:NSArray.class] || [origin count]!=2 ||
        ![origin[0] isKindOfClass:NSNumber.class] || ![origin[1] isKindOfClass:NSNumber.class] ||
        ![tiles isKindOfClass:NSString.class] || ![units isKindOfClass:NSArray.class]) return NO;
    NSData *ascii=[tiles dataUsingEncoding:NSASCIIStringEncoding allowLossyConversion:NO];
    if (ascii.length!=(NSUInteger)count || !GridMask(grid[@"edges"],count,storage->movement) ||
        [units count]<1 || [units count]>BreachTacticsMaxUnits || !ParseDepotCell(grid[@"exit"],&map->exit)) return NO;
    map->originX=[origin[0] floatValue]; map->originZ=[origin[1] floatValue];
    if (!isfinite(map->originX) || !isfinite(map->originZ)) return NO;
    memcpy(storage->tiles,ascii.bytes,ascii.length);
    map->tiles=storage->tiles; map->edgeMask=storage->movement; map->requireExtraction=true;
    if (grid[@"sightEdges"]) {
        if (!GridMask(grid[@"sightEdges"],count,storage->sight)) return NO;
        map->sightMask=storage->sight;
    }
    if (grid[@"doorEdges"]) {
        NSArray *edges=grid[@"doorEdges"];
        if (![edges isKindOfClass:NSArray.class] || edges.count>BreachTacticsMaxWidth) return NO;
        if (edges.count) map->doorEdges=storage->doorEdges;
        map->doorEdgeCount=(int)edges.count;
        for (int i=0;i<map->doorEdgeCount;i++) {
            NSArray *e=edges[i];
            if (![e isKindOfClass:NSArray.class] || e.count!=4) return NO;
            storage->doorEdges[i]=(BreachTacticsDoorEdge){
                {GridNumber(e[0],-1),GridNumber(e[1],-1),0},
                {GridNumber(e[2],-1),GridNumber(e[3],-1),0}
            };
        }
    }
    id destinations=grid[@"destinations"];
    if (![destinations isKindOfClass:NSArray.class] || [destinations count]<1 ||
        [destinations count]>BreachTacticsMaxDestinations) return NO;
    map->destinationCount=(int)[destinations count];
    for (int i=0;i<map->destinationCount;i++)
        if (!ParseDepotCell(destinations[i],&map->destinations[i]) || [destinations[i] count]!=3) return NO;
    map->unitCount=(int)[units count];
    for (int i=0;i<map->unitCount;i++) {
        id row=units[i];
        BreachTacticsCell cell;
        if (!ParseDepotCell(row,&cell) || [row count]!=4) return NO;
        int enemy=GridNumber(row[3],-1);
        if (enemy<0 || enemy>1) return NO;
        map->starts[i]=(BreachTacticsUnit){.cell=cell,.hp=enemy?3:BreachTacticsMaxHP,
                                          .ap=enemy?0:BreachTacticsMaxAP,.enemy=enemy!=0};
    }
    map->corporal=GridNumber(grid[@"corporal"],-1);
    return map->corporal>=0 && map->corporal<map->unitCount && !map->starts[map->corporal].enemy;
}
