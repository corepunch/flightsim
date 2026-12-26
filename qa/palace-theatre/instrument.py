"""Use the published Harbor landmark camera path, only on the two theatre street surveys."""
from pathlib import Path
src=Path('games/harbor-district/tests/LandmarkStreetReview.m').read_text()
a=src.index('    for(NSUInteger i=0;i<sizeof(views)');b=src.index('    r.pointOfView=nil;',a)
src=src[:a]+'''    for(NSUInteger i=0;i<sizeof(itinerary)/sizeof(*itinerary);i++){
        LandmarkItineraryShot s=itinerary[i];
        if(!strstr(s.name,"palace-theatre-house"))continue;
        unsigned n=0;
        for(int j=0;j<4;j++)if(HasObserver(w,s.eyes[j],s.target)){
            char name[96];snprintf(name,sizeof(name),"%s-%d",s.name,j);
            Shot(w,view,r,out,(LandmarkShot){name,s.eyes[j],s.target,s.field},YES);n++;
        }
        HCheck(n>=1);
    }
    puts("PASS real legal theatre street/skyline cameras");
'''+src[b:]
k='        [view updateWorld:w dt:.05f viewport:size];'
update='''        [view updateWorld:w dt:.05f viewport:size];
        id scenery=[view valueForKeyPath:@"district.scenery"];
        HCheck(scenery);
        for(unsigned i=0;i<1200&&![[scenery valueForKey:@"buildingsReady"]boolValue];++i){
            [view updateWorld:w dt:0 viewport:size];[SCNTransaction flush];usleep(2500);
        }
        HCheck([[scenery valueForKey:@"buildingsReady"]boolValue]);'''
assert src.count(k)==1;src=src.replace(k,update).replace('#import "Checks.h"','#import "Checks.h"\n#include <unistd.h>')
# The same game/texture roots and full ordinary renderer link as the earlier local-interior reviews.
Path('games/harbor-district/tests/GrandMeridianReview.m').write_text(src)
# Count the actual two compiled roofs (all three native LODs) and their legal
# unchanged floor separately; local-light sources still come from the normal scene.
src=Path('games/harbor-district/tests/GrandMeridianReview.m').read_text()
mark='int main(int argc,char **argv)'
check=r'''
static void CheckCrownMeshes(NSURL *map,BOOL current){
    NSError *error=nil;LCRegionalPlans *plans=[[LCRegionalPlans alloc]initWithData:[NSData dataWithContentsOfURL:[map URLByAppendingPathComponent:@"buildings.plan"]] error:&error];
    HCheck(plans&&!error);LCSurveyGrid grid;HCheck(LCSurveyGridInit(&grid,plans.low));
    NSUInteger found=0;
    for(NSInteger j=0;j<LCSurveyGridCount(grid);j++)@autoreleasepool {
        for(LCRegionalBuilding *p in [plans plansForKey:j error:&error]) {
            if(p.seed!=1414225537 && p.seed!=1145716208 && p.seed!=1466728528)continue;
            found++;
            for(int lod=0;lod<3;lod++) {
                LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(@[p],lod);
                NSUInteger triangles=0,glyphs=0,nv=0;NSMutableSet *slots=[NSMutableSet new];
                LCMesh *meshes[]={geometry.shell,geometry.upper,geometry.street,geometry.balconies};
                for(int k=0;k<4;k++)if(meshes[k]){
                    LCMesh *m=meshes[k];const float *v=m.vertices.bytes;NSUInteger count=m.vertices.length/LCMeshStride;nv+=count;
                    for(LCMeshGroup *g in m.groups){const uint32_t *idx=g.indices.bytes;[slots addObject:@(g.slot)];
                        triangles+=g.indices.length/12;
                        for(NSUInteger q=0;q<g.indices.length/4;q++){HCheck(idx[q]<count);const float *x=v+idx[q]*8;HCheck(isfinite(x[0]+x[1]+x[2]+x[6]+x[7]));}
                        if(g.slot==LCMeshLetters)glyphs+=g.indices.length/12;
                    }
                }
                if(current && p.seed==1145716208){
                    HCheck(glyphs==76 && [slots containsObject:@(LCMeshGreenPaintedTrim)]);
                    HCheck(triangles<800);
                }
                if(current && p.seed==1466728528){
                    HCheck(glyphs==56 && [slots containsObject:@(LCMeshDeckLight)] && [slots containsObject:@(LCMeshGreenPaintedTrim)]);
                    HCheck(triangles<800);
                }
                printf("ACTUAL roof seed=%ld lod=%d tris=%lu vertices=%lu glyphTris=%lu slots=%lu\n",(long)p.seed,lod,triangles,nv,glyphs,slots.count);
            }
        }
        HCheck(!error);
    }
    HCheck(found==3);
}
'''
assert src.count(mark)==1;src=src.replace(mark,check+mark)
anchor='    for(NSUInteger i=0;i<sizeof(itinerary)/sizeof(*itinerary);i++){'
assert src.count(anchor)==1
src=src.replace(anchor,'    CheckCrownMeshes(map,candidate);\n'+anchor)
Path('games/harbor-district/tests/GrandMeridianReview.m').write_text(src)
