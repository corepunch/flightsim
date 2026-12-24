// Compare genuine packed maps, not synthetic walls. Only existing secondary
// window elevations are allowed to change; the original address and every
// door, lot, floor, shopfront UV and collision packet stay the same.
#import "Checks.h"

static NSData *Read(NSString *directory,NSString *name) {
    NSData *data=[NSData dataWithContentsOfFile:[directory stringByAppendingPathComponent:name]];
    HCheck(data.length);return data;
}
static BOOL SameFacadeRect(LCFacadeRect a,LCFacadeRect b) {
    return a.l==b.l&&a.r==b.r&&a.b==b.b&&a.t==b.t;
}
static void StreetEqual(LCRegionalBuilding *a,LCBuildingWall *x,LCRegionalBuilding *b,LCBuildingWall *y) {
    HCheck(LCStreetProjection(a,x)==LCStreetProjection(b,y));
    NSData *old=LCStreetTiles(a,x),*next=LCStreetTiles(b,y);HCheck(old.length==next.length);
    const LCStreetTile *p=old.bytes,*q=next.bytes;
    for(NSUInteger i=0;i<old.length/sizeof(*p);i++) {
        HCheck(p[i].slot==q[i].slot&&SameFacadeRect(p[i].area,q[i].area)&&
            p[i].window.measured==q[i].window.measured&&p[i].window.depth==q[i].window.depth&&
            SameFacadeRect(p[i].window.rect,q[i].window.rect)&&simd_equal(p[i].uvOrigin,q[i].uvOrigin)&&simd_equal(p[i].uvSize,q[i].uvSize));
        LCPlateSign s=p[i].marquee,t=q[i].marquee;
        HCheck(SameFacadeRect(s.rect,t.rect)&&s.depth==t.depth&&s.paint==t.paint&&s.edgeRGB==t.edgeRGB&&
            s.print.slot==t.print.slot&&simd_equal(s.print.origin,t.print.origin)&&simd_equal(s.print.size,t.print.size)&&simd_equal(s.miter,t.miter));
    }
}
static NSUInteger Triangles(LCBuildingOutput *o) {
    NSUInteger count=0;
    for(id item in @[o.shell?:NSNull.null,o.upper?:NSNull.null,o.street?:NSNull.null,o.balconies?:NSNull.null]) {
        if(item==NSNull.null)continue;
        for(LCMeshGroup *group in ((LCMesh *)item).groups)
            count+=group.indices.length/(3*sizeof(uint32_t));
    }
    return count;
}
static NSUInteger CheckSecondary(LCRegionalBuilding *plan,LCBuildingWall *wall) {
    HCheck(!wall.front&&!wall.mainFront&&!wall.streetFront&&!wall.utilityWall&&wall.shops.count==0);
    HCheck(wall.width>=5.5f&&plan.floors>=2&&[wall hasBase:plan]&&wall.runs.count==1);
    HCheck(wall.runs.firstObject.count>0);
    // The existing ordinary secondary street tile routine returns windows,
    // never an entrance or another shop sign.
    NSData *data=LCStreetTiles(plan,wall);const LCStreetTile *tiles=data.bytes;
    HCheck(data.length);
    NSUInteger ground=0,upper=0;
    for(NSUInteger i=0;i<data.length/sizeof(*tiles);i++){
        LCStreetTile t=tiles[i];
        HCheck(t.window.measured&&t.marquee.depth==0&&t.area.l>=0&&t.area.r<=wall.width+.002f);
        LCWindowBay bay;
        HCheck(LCBuildingWallWindow(wall,LCFacadeRectCenter(t.window.rect),plan,&bay));
        ++ground;
    }
    for(NSInteger floor=1;floor<plan.floors;){
        NSRange range=[wall exposure:plan floor:floor];
        HCheck(range.location!=NSNotFound&&NSMaxRange(range)>floor);
        for(LCPhotoTile *tile in LCPhotoElevationTiles(plan,wall.runs.firstObject,range)){
            LCPlate *plate=LCPhotoElevationPlate(tile,LCBuildingDetailClose);
            const LCPlateOpening *open=plate.openings.bytes;
            for(NSUInteger j=0;j<plate.openings.length/sizeof(*open);j++){
                LCFacadeRect r=open[j].bay.rect;LCWindowBay measured;
                HCheck(r.l>=-.002f&&r.r<=wall.width+.002f&&r.b>=[plan floorBase:1]-.002f&&r.t<=plan.top+.002f);
                HCheck(LCBuildingWallWindow(wall,LCFacadeRectCenter(r),plan,&measured));
                ++upper;
            }
        }
        floor=NSMaxRange(range);
    }
    HCheck(ground>0&&upper>0);
    printf("SIDE seed %ld at %.3f %.3f span %.3f, floors %ld, %lu ground %lu upper actual photo windows\n",
        (long)plan.seed,wall.start.x,wall.start.y,wall.width,(long)plan.floors,(unsigned long)ground,(unsigned long)upper);
    return ground+upper;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc==3);
        NSString *old=@(argv[1]),*next=@(argv[2]);
        HCheck([Read(old,@"buildings.bin") isEqual:Read(next,@"buildings.bin")]);
        NSError *error=nil;
        LCRegionalPlans *a=[[LCRegionalPlans alloc]initWithData:Read(old,@"buildings.plan") error:&error];
        LCRegionalPlans *b=[[LCRegionalPlans alloc]initWithData:Read(next,@"buildings.plan") error:&error];
        HCheck(a&&b&&!error&&simd_equal(a.low,b.low)&&a.low.x==a.low.y&&a.low.x==-1000);
        NSInteger length=(NSInteger)(-a.low.x/50),changed=0,totalPlans=0,totalWalls=0,windowCount=0,oldTriangles=0,newTriangles=0;
        BOOL target=NO,control=NO;
        for(NSInteger cell=0;cell<length*length;cell++) @autoreleasepool {
            NSArray *before=[a plansForKey:cell error:&error],*after=[b plansForKey:cell error:&error];
            HCheck(before&&after&&before.count==after.count&&!error);
            for(NSUInteger i=0;i<before.count;i++){
                LCRegionalBuilding *p=before[i],*q=after[i];++totalPlans;
                HCheck(p.seed==q.seed&&p.floors==q.floors&&p.style==q.style&&p.use==q.use&&p.wear==q.wear&&
                    p.street==q.street&&p.bottom==q.bottom&&p.top==q.top&&p.walls.count==q.walls.count&&
                    [p.outline isEqual:q.outline]&&[p.roof isEqual:q.roof]&&simd_equal(p.low,q.low)&&simd_equal(p.high,q.high));
                for(NSInteger floor=0;floor<=p.floors;floor++)HCheck([p floorBase:floor]==[q floorBase:floor]);
                NSUInteger newSides=0;
                for(NSUInteger j=0;j<p.walls.count;j++){
                    LCBuildingWall *x=p.walls[j],*y=q.walls[j];++totalWalls;
                    HCheck(simd_equal(x.start,y.start)&&simd_equal(x.along,y.along)&&x.width==y.width&&x.base==y.base&&x.top==y.top&&
                        simd_equal(x.light,y.light)&&simd_equal(x.groundAtEnds,y.groundAtEnds)&&x.utilityWall==y.utilityWall&&
                        x.mainFront==y.mainFront&&x.streetFront==y.streetFront&&x.advertising==y.advertising);
                    HCheck((!x.front&&!y.front)||(x.front&&y.front&&x.front.openings.count==y.front.openings.count));
                    for(NSUInteger k=0;k<x.front.openings.count;k++) {
                        LCBuildingOpening *l=x.front.openings[k],*r=y.front.openings[k];
                        HCheck(l.left==r.left&&l.right==r.right&&l.sill==r.sill&&l.layout==r.layout);
                    }
                    if(x.front||x.streetFront)StreetEqual(p,x,q,y);
                    if(!x.runs.count&&y.runs.count){
                        HCheck(!x.front&&!x.utilityWall&&!x.streetFront);
                        windowCount+=CheckSecondary(q,y);++newSides;++changed;
                        if(q.seed==751776644&&j==2)target=YES;
                    }else{
                        HCheck(x.runs.count==y.runs.count);
                        for(NSUInteger k=0;k<x.runs.count;k++){
                            LCBuildingRun *l=x.runs[k],*r=y.runs[k];
                            HCheck(l.left==r.left&&l.right==r.right&&l.count==r.count&&[l.clearance isEqual:r.clearance]);
                        }
                        if(q.seed==751776644&&j==4){HCheck(!x.runs.count&&!y.runs.count);control=YES;}
                    }
                }
                if(newSides){
                    NSUInteger prior=Triangles(LCBuildingGenerateAtDetail(@[p],LCBuildingDetailClose));
                    NSUInteger actual=Triangles(LCBuildingGenerateAtDetail(@[q],LCBuildingDetailClose));
                    HCheck(actual<=prior+800*newSides);
                    oldTriangles+=prior;newTriangles+=actual;
                }
            }
        }
        HCheck(changed==25&&target&&control&&totalPlans==1444);
        printf("PASS %ld new secondary walls / %ld walls / %ld plans, %ld actual measured photo windows, close triangles in changed plans %ld -> %ld; original lot/door/floor/shop UV/collision unchanged\n",
            (long)changed,(long)totalWalls,(long)totalPlans,(long)windowCount,(long)oldTriangles,(long)newTriangles);
    }
    return 0;
}
