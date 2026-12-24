#import "Review.h"

typedef struct {float x,y,z,nx,ny,nz,u,v;} RoofVertex;
static vector_float3 Position(RoofVertex v){return LC3(v.x,v.y,v.z);}
static vector_float2 UV(RoofVertex v){return LC2(v.u,v.v);}
static BOOL Close(vector_float3 a,vector_float3 b){return simd_distance_squared(a,b)<.000003f;}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==4,@"Expected MAP result.json before|after");
        BOOL after=[@(argv[3]) isEqual:@"after"];
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        NSArray<SCNMaterial *> *palette=ReviewPalette(city);
        NSArray *panels=LCArchitectureCatalog()[@"panels"];
        NSMutableDictionary *materials=[NSMutableDictionary dictionary];
        NSMutableArray *audit=[NSMutableArray array];
        NSUInteger houses=0,sourceFaces=0,uvChecks=0,roofTris=0,allTris=0;
        for (NSInteger cell=0;cell<LCSurveyGridCount(city.grid);cell++) @autoreleasepool {
            NSError *error=nil;
            NSArray<LCRegionalBuilding *> *plans=[city.architecture plansForKey:cell error:&error];
            ReviewRequire(plans && !error,@"Invalid cooked data");
            for(LCRegionalBuilding *p in plans) {
                if(!LCDetachedUse(p.use)||p.floors!=1)continue;
                houses++;
                BOOL pitched=p.roofDetails.vertices.length>0;
                NSInteger slot=LCHouseRoofSlot(p);
                if(!pitched&&p.use==LCBuildingUseVilla)slot=4; // old flat override
                NSDictionary *panel=slot>=LCMeshPanelStart()&&slot<LCMeshWeatheredPlaster()?panels[slot-LCMeshPanelStart()]:nil;
                NSString *name=panel[@"name"]?:@"membrane";
                SCNMaterial *mat=palette[slot];
                if(after) {
                    if(slot==4) ReviewRequire(!pitched&&p.use!=LCBuildingUseShack,@"Pitch/membrane mismatch");
                    else {
                        ReviewRequire(panel[@"roofKind"]!=nil,@"Not a dedicated roof material");
                        ReviewRequire(mat.diffuse.wrapS==SCNWrapModeRepeat&&mat.diffuse.wrapT==SCNWrapModeRepeat&&
                                      mat.diffuse.mipFilter==SCNFilterModeLinear&&mat.diffuse.maxAnisotropy>=4,@"Incorrect roof sampling");
                        ReviewRequire(mat.normal.contents&&mat.normal.wrapS==SCNWrapModeRepeat&&
                                      mat.normal.wrapT==SCNWrapModeRepeat&&mat.normal.mipFilter==SCNFilterModeLinear&&
                                      fabsf(mat.normal.contentsTransform.m11-mat.diffuse.contentsTransform.m11)<.000001f,@"Missing or inconsistent physical roof relief");
                        ReviewRequire(fabsf(mat.diffuse.contentsTransform.m11-1.f/[panel[@"tileMeters"] floatValue])<.000001f,@"Incorrect actual metre-scale repeat");
                    }
                    if(p.roofDetails.finish==LCBuildingRoofZinc||p.use==LCBuildingUseShack)
                        ReviewRequire([name isEqual:@"roof-zinc-seam"],@"Zinc roof with inappropriate tile");
                }
                materials[name]=@([materials[name] unsignedIntegerValue]+1);
                LCMeshBatch *batch=[LCMeshBatch new];LCRoofAtDetail(batch,p,LCBuildingDetailClose);
                LCMesh *mesh=batch.mesh;const RoofVertex *verts=mesh.vertices.bytes;
                LCMeshGroup *surface=nil;NSUInteger tris=0;
                for(LCMeshGroup *g in mesh.groups){tris+=g.indices.length/12;if(g.slot==slot)surface=g;}
                ReviewRequire(surface.indices.length>0,@"Missing real roof geometry");
                NSUInteger ntri=surface.indices.length/12;roofTris+=ntri;allTris+=tris;
                const uint32_t *idx=surface.indices.bytes;
                const vector_float3 *authored=p.roofDetails.vertices.bytes;
                for(NSUInteger i=0;i+2<p.roofDetails.vertices.length/sizeof(*authored);i+=3){
                    vector_float3 pos[]={authored[i],authored[i+2],authored[i+1]};
                    vector_float3 raw=simd_cross(pos[1]-pos[0],pos[2]-pos[0]);
                    if(simd_length_squared(raw)<1e-10f)continue;
                    vector_float3 n=simd_normalize(raw);if(n.y<=.01f)continue;
                    sourceFaces++;
                    for(int t=0;t<3;t++)pos[t].y+=p.top;
                    BOOL found=NO;RoofVertex match[3];
                    for(NSUInteger f=0;f<ntri&&!found;f++){
                        int hits=0;
                        for(int t=0;t<3;t++)for(int j=0;j<3;j++){
                            RoofVertex vv=verts[idx[f*3+j]];
                            if(Close(Position(vv),pos[t])) { match[t]=vv;hits++;break;}
                        }
                        found=hits==3;
                    }
                    ReviewRequire(found,@"Source roof triangle disappeared");
                    if(after) {
                        for(int t=0;t<3;t++){
                            int j=(t+1)%3;vector_float3 v=pos[j]-pos[t];vector_float2 uv=UV(match[j])-UV(match[t]);
                            ReviewRequire(fabsf(simd_length(v)-simd_length(uv))<.003f,@"Stretched roof texture");
                            if(simd_length_squared(n.xz)>.0001f){
                                vector_float3 course=simd_normalize(LC3(n.z,0,-n.x));
                                ReviewRequire(fabsf(uv.x-simd_dot(v,course))<.003f&&
                                              fabsf(uv.y-simd_dot(v,simd_cross(course,n)))<.003f,@"Rotated or reversed roof courses");
                            }
                            uvChecks++;
                        }
                    }
                }
                [audit addObject:@{@"seed":@(p.seed),@"district":@(p.districtArt),@"use":@(p.use),@"pitched":@(pitched),
                                   @"name":name,@"roofTriangles":@(ntri),@"allRoofTriangles":@(tris)}];
            }
        }
        ReviewRequire(houses>=500&&sourceFaces>2500&&(!after||uvChecks==3*sourceFaces),@"Incomplete real low-rise geometry scan");
        if(after) ReviewRequire(materials.count>=5,@"Collapsed roof variety");
        NSDictionary *result=@{@"houses":@(houses),@"sourceFaces":@(sourceFaces),@"uvChecks":@(uvChecks),
            @"roofTriangles":@(roofTris),@"allRoofTriangles":@(allTris),@"materials":materials,@"plans":audit};
        NSData *bytes=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingPrettyPrinted|NSJSONWritingSortedKeys error:NULL];
        ReviewRequire([bytes writeToFile:@(argv[2]) atomically:YES],@"Cannot save roof audit");
        printf("PASS %s: %lu one-storey houses, %lu actual pitched face matches, %lu metre/course UV checks, %lu roof triangles, %lu finishes\n",argv[3],
               (unsigned long)houses,(unsigned long)sourceFaces,(unsigned long)uvChecks,(unsigned long)roofTris,(unsigned long)materials.count);
    }
    return 0;
}
