#import "Checks.h"

typedef struct {float x,y,z,nx,ny,nz,u,v;} CourseVertex;

static BOOL VertexAt(LCMesh *mesh,NSInteger material,simd_float3 point,simd_float3 normal) {
    const CourseVertex *v=mesh.vertices.bytes;
    for(LCMeshGroup *g in mesh.groups) if(g.slot==material) {
        const uint32_t *indices=g.indices.bytes;
        for(NSUInteger i=0;i<g.indices.length/sizeof(*indices);i++) {
            CourseVertex a=v[indices[i]];
            if(simd_distance(LC3(a.x,a.y,a.z),point)<.002f && simd_distance(LC3(a.nx,a.ny,a.nz),normal)<.001f) return YES;
        }
    }
    return NO;
}

void HCheckGroundCourses(LCCityMap *city) {
    NSUInteger flush=0,veneer=0,dressed=0,thresholds=0;BOOL reference=NO;
    for(NSInteger k=0;k<LCSurveyGridCount(city.grid);k++) @autoreleasepool {
        for(LCRegionalBuilding *p in [city.architecture plansForKey:k error:NULL]) {
            for(LCBuildingWall *w in p.walls) {
                LCGroundSection s=LCStreetCladding(p,w);
                if(!s.face){++flush;continue;}
                HCheck(p.floors>=2 && [w hasBase:p] && !w.facingRoof && !w.utilityWall && !LCDetachedUse(p.use));
                HCheck(s.face>0 && s.face<=s.cap && s.cap<=.20f && s.finish<LCMeshMaterialCount());
                if(s.bandHeight) ++dressed;else ++veneer;
                // No projecting volume may close the existing headroom or move a
                // physical sill toward an approach, including a door on graded ground.
                simd_float2 frontOut=LC2(w.along.y,-w.along.x);
                for(LCBuildingOpening *o in w.front.openings) {
                    ++thresholds;
                    simd_float2 center=w.start+w.along*((o.left+o.right)*.5f)+frontOut*(s.face*.50f);
                    for(int i=0;i<3;i++) {
                        float h=i==0?o.sill-.05f:i==1?o.sill+.05f:w.front.lintel-.15f;
                        HCheck(![city blocks:center radius:.002f altitude:h travelHeight:nil]);
                    }
                }
                if(p.seed!=1954895829 || !w.mainFront) continue; // six-storey Skyline East photo regression
                HCheck(!reference);reference=YES;
                LCStreetCourse c=LCStreetCourseForWall(p,w);
                HCheck(fabsf(c.turns.x-1)<.001f && fabsf(c.turns.y-1)<.001f);
                HCheck(fabsf(s.face-.12f)<.001f && fabsf(s.cap-.18f)<.001f && fabsf(s.bandHeight-.16f)<.001f);
                simd_float2 along=w.along,out=LC2(along.y,-along.x);
                BOOL (^blocked)(float,float,float)=^BOOL(float x,float depth,float y) {
                    return [city blocks:w.start+along*x+out*depth radius:.002f altitude:y travelHeight:nil];
                };
                LCBuildingOpening *entry=w.front.openings.firstObject;
                HCheck(entry && w.front.openings.count==1);
                float y=entry.sill+1,x=(entry.left+entry.right)*.5f,head=[p floorBase:1];
                HCheck(blocked(1,s.face-.01f,y) && !blocked(1,s.face+.01f,y));
                HCheck(blocked(1,s.cap-.01f,head-.04f) && !blocked(1,s.cap+.01f,head-.04f));
                HCheck(!blocked(1,.03f,head+.02f));
                HCheck(!blocked(x,s.face*.5f,entry.sill-.05f)); // no extra step in the approach
                HCheck(!blocked(x,s.face*.5f,y) && !blocked(x,.015f,y) && blocked(x,-.015f,y));
                // The two skin strips join at the diagonal bisector, without
                // the missing square in a pair of independently offset walls.
                HCheck(blocked(-s.face*.76f,s.face*.74f,y));
                HCheck(!blocked(-s.face*1.24f,s.face*1.24f,y));
                NSData *tiles=LCStreetTiles(p,w);
                const LCStreetTile *bays=tiles.bytes;
                HCheck(bays[0].window.measured);
                LCWindowBay hit;
                HCheck(LCBuildingWallWindow(w,LCFacadeRectCenter(bays[0].window.rect),p,&hit));
                HCheck(simd_distance(LCFacadeRectCenter(hit.rect),LCFacadeRectCenter(bays[0].window.rect))<.001f &&
                       fabsf(hit.depth-s.face)<.001f);
                simd_float2 apex=w.start+out*s.cap-along*s.cap;
                for(int lod=LCBuildingDetailSkyline;lod<=LCBuildingDetailClose;lod++) {
                    LCBuildingOutput *geometry=LCBuildingGenerateAtDetail(@[p],lod);
                    simd_float3 top=LC3(apex.x,head,apex.y);
                    HCheck(VertexAt(geometry.shell,s.finish,top,LC3(0,1,0)));
                    HCheck(VertexAt(geometry.shell,s.finish,top,LC3(out.x,0,out.y)));
                    // The stone projection must never translate the door plane at any LOD.
                    float inset=lod==LCBuildingDetailClose?.14f:0;
                    simd_float2 d=w.start+along*entry.left-out*inset;
                    HCheck(VertexAt(geometry.shell,LCMeshEntrance,LC3(d.x,entry.sill,d.y),LC3(out.x,0,out.y)));
                    if(lod==LCBuildingDetailClose) {
                        simd_float2 g=w.start+along*hit.rect.l;
                        simd_float3 paneNormal=LC3(out.x,0,out.y),back=LC3(g.x,hit.rect.b,g.y);
                        HCheck(VertexAt(geometry.shell,bays[0].slot,back,paneNormal));
                        HCheck(!VertexAt(geometry.street,bays[0].slot,back,paneNormal));
                        // The surveyed backing plane does not move when a
                        // real pane is shattered, but its ownership does.
                        NSData *panes=LCWindowBayPanes(hit);
                        HCheck(hit.finish==LCWindowOriginal&&panes.length>=sizeof(LCFacadeRect));
                        const LCFacadeRect *lights=panes.bytes;
                        LCBuildingDamage *damage=@{LCWindowBayKey(hit,w):[NSSet setWithObject:LCFacadeRectKey(lights[0])]};
                        LCBuildingOutput *broken=LCBuildingGenerate(@[p],@[@(lod)],damage,nil);
                        simd_float2 damaged=w.start+along*lights[0].l;
                        simd_float3 hole=LC3(damaged.x,lights[0].b,damaged.y);
                        HCheck(VertexAt(broken.street,LCMeshWindowRecess,hole,paneNormal));
                        HCheck(!VertexAt(broken.shell,bays[0].slot,hole,paneNormal));
                        if(panes.length>=2*sizeof(LCFacadeRect)){
                            simd_float2 adjacent=w.start+along*lights[1].l;
                            HCheck(VertexAt(broken.street,bays[0].slot,LC3(adjacent.x,lights[1].b,adjacent.y),paneNormal));
                        }
                    }
                }
            }
        }
    }
    HCheck(reference && dressed && veneer && flush>dressed+veneer);
    printf("PASS: %lu dressed-stone faces, %lu thin veneers, %lu unchanged faces and %lu open surveyed thresholds; Skyline East seam, door, glass, all LODs and collision verified.\n",
           (unsigned long)dressed,(unsigned long)veneer,(unsigned long)flush,(unsigned long)thresholds);
}
