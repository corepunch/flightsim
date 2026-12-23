#import "Review.h"

// Locate real, unobstructed native wall placements for each authored decal.
// Run the resulting four camera lines through SurveyReview --view (same game
// renderer/materials). The audit itself does not need Metal.
typedef struct { float x,y,z,nx,ny,nz,u,v; } ArtVertex;

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==2,@"Pass the cooked map directory");
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        int count[20]={0};
        float best[4]={INFINITY,INFINITY,INFINITY,INFINITY};
        simd_float3 eyes[4],targets[4];
        float sizes[4]={0};
        NSMutableArray<NSDictionary *> *alternatives=[NSMutableArray array];
        for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) {
            NSError *error=nil;
            NSArray *plans=[city.architecture plansForKey:key error:&error];
            ReviewRequire(plans!=nil,error.localizedDescription);
            for (LCRegionalBuilding *plan in plans) {
            LCMesh *shell=nil;
            for (LCBuildingWall *wall in plan.walls) {
                LCBuildingMural art;
                if (!LCBuildingWallMural(wall,plan,&art)) continue;
                ReviewRequire(art.index>=0 && art.index<20,@"Invalid atlas cell");
                ++count[art.index];
                if (art.index<16) continue;
                NSInteger i=art.index-16;
                if (!shell) shell=LCBuildingGenerateAtDetail(@[plan],LCBuildingDetailClose).shell;
                ReviewRequire(art.bottom < plan.street+1,@"Original design is not on a street wall");
                simd_float2 p=wall.start+wall.along*(art.left+art.width/2);
                simd_float2 n={wall.along.y,-wall.along.x};
                NSUInteger matched=0;
                for (LCMeshGroup *group in shell.groups) if (group.slot==LCMeshStreetArt) {
                    const uint32_t *ids=group.indices.bytes;const ArtVertex *points=shell.vertices.bytes;
                    for (NSUInteger j=0;j<group.indices.length/sizeof(*ids);++j) {
                        ArtVertex v=points[ids[j]];
                        simd_float2 q={v.x,v.z},d=q-p;
                        float plane=simd_dot(d,n),along=simd_dot(d,wall.along);
                        if (fabsf(plane-.024f)<.003f && fabsf(fabsf(along)-art.width/2)<.003f &&
                            (fabsf(v.y-art.bottom)<.003f || fabsf(v.y-art.bottom-art.height)<.003f)) {
                            ReviewRequire(v.u>=i*.25f-.001f && v.u<=(i+1)*.25f+.001f &&
                                          v.v>=.8f-.001f && v.v<=1.001f,@"Wrong original decal UV cell");
                            ++matched;
                        }
                    }
                }
                ReviewRequire(matched==6,@"Original mural policy result has no matching native decal triangles");
                simd_float2 eye=p+n*fmaxf(4,art.width*2.35f)+wall.along*.75f;
                if (![city contains:eye margin:.5f]) continue;
                float floor=[city bed:eye];
                if (floor<0 || [city blocks:eye radius:.4f altitude:floor+1.6f travelHeight:nil]) continue;
                simd_float3 from=LCAtHeight(eye,floor+1.65f),to=LCAtHeight(p,art.bottom+art.height/2);
                BOOL clear=YES;
                for (float t=.12;t<.9;t+=.08) {
                    simd_float3 q=simd_mix(from,to,(simd_float3){t,t,t});
                    if ([city blocks:q.xz radius:.12f altitude:q.y travelHeight:nil]) {clear=NO;break;}
                }
                float score=simd_distance(eye,world.player.position)-30*art.width;
                if (clear) {
                    [alternatives addObject:@{@"tag":@(i),@"score":@(score),@"style":@(plan.style),
                        @"width":@(art.width),@"eye":@[@(from.x),@(from.y),@(from.z)],
                        @"target":@[@(to.x),@(to.y),@(to.z)],@"runs":@(wall.runs.count)}];
                    if (score<best[i]) { best[i]=score;eyes[i]=from;targets[i]=to;sizes[i]=art.width; }
                }
            }
            }
        }
        printf("atlas placement counts");
        for (int i=0;i<20;++i) printf(" %d:%d",i,count[i]);
        puts("");
        for (int i=0;i<4;++i) {
            ReviewRequire(count[i+16]>0 && isfinite(best[i]),@"Missing unobstructed original design");
            simd_float3 e=eyes[i],t=targets[i];
            printf("authored-%d %g %g %g %g %g %g  # width %.2fm\n",i,e.x,e.y,e.z,t.x,t.y,t.z,sizes[i]);
            NSArray *rows=[[alternatives filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"tag == %d",i]]
                           sortedArrayUsingDescriptors:@[[NSSortDescriptor sortDescriptorWithKey:@"score" ascending:YES]]];
            for (NSUInteger j=0;j<MIN(4,rows.count);++j) {
                NSDictionary *row=rows[j];NSArray *a=row[@"eye"],*b=row[@"target"];
                printf("candidate-%d-%lu %.3f %.3f %.3f %.3f %.3f %.3f # style %d width %.2f runs %d\n",
                       i,j,[a[0] floatValue],[a[1] floatValue],[a[2] floatValue],[b[0] floatValue],[b[1] floatValue],[b[2] floatValue],
                       [row[@"style"] intValue],[row[@"width"] floatValue],[row[@"runs"] intValue]);
            }
        }
    }
    return 0;
}
