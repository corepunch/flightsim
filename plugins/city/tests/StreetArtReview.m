#import "Review.h"
#import "../../buildings/scene-kit/LCScene.h"

// Locate real, unobstructed native wall placements for each authored decal.
// Run the resulting four camera lines through SurveyReview --view (same game
// renderer/materials). The audit itself does not need Metal.
typedef struct { float x,y,z,nx,ny,nz,u,v; } ArtVertex;

// These are measured from the shipped alpha, independently checked by
// check-architecture.py. Test what the final triangles/UVs paint, not the
// size requested by the authoring policy.
static const simd_ushort4 inkBounds[] = {
#include "../../buildings/src/LCGraffitiBounds.inc"
};
// Compare ordered world-space triangles, not vertex IDs: unrelated facade
// detail changes mesh indexing across streaming LODs, but never the ink.
static NSData *PaintTriangles(LCMesh *mesh) {
    NSMutableData *triangles=[NSMutableData data];
    const ArtVertex *points=mesh.vertices.bytes;
    for (LCMeshGroup *group in mesh.groups) if (LCMeshIsStreetArt(group.slot)) {
        NSInteger slot=group.slot;[triangles appendBytes:&slot length:sizeof(slot)];
        const uint32_t *ids=group.indices.bytes;
        for (NSUInteger j=0;j<group.indices.length/sizeof(*ids);++j) {
            ArtVertex point=points[ids[j]];simd_float2 uv=LCStreetArtAtlasUV(slot,LC2(point.u,point.v));point.u=uv.x;point.v=uv.y;
            [triangles appendBytes:&point length:sizeof(point)];
        }
    }
    return triangles;
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        ReviewRequire(argc==2,@"Pass the cooked map directory");
        HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);
        LCCityMap *city=(LCCityMap *)world.city;
        NSArray<SCNMaterial *> *signPalette=ReviewPalette(city);
        SCNMaterial *parking;
        @autoreleasepool { parking=LCParkingLetter(signPalette[LCMeshLetters]); }
        SCNMaterial *sign=signPalette[LCMeshLetters];
        ReviewRequire(parking!=sign && sign.diffuse.contents && parking.diffuse.contents==sign.diffuse.contents,
                      @"Parking and street signs must share one glyph sheet across weak slot lookups");
        // Exercise the runtime photo factory, including the reduced tiled path.
        SCNMaterial *photo=LCArchitecturePhoto(@"photo_concrete",NO);
        NSURL *source=LCBuildingTextureFile(@"photo_concrete.jpg");
        ReviewRequire([photo.diffuse.contents isEqual:source] && [photo.name isEqual:source.path],
                      @"The city palette must not decode every photo at launch");
        ReviewRequire(photo.diffuse.mipFilter==SCNFilterModeLinear && photo.diffuse.maxAnisotropy==8,
                      @"Photo sampling changed");
        SCNMaterial *tile=LCArchitecturePhoto(@"photo_concrete",YES);
        ReviewRequire(CFGetTypeID((__bridge CFTypeRef)tile.diffuse.contents)==CGImageGetTypeID(),
                      @"Tiled photos must retain their reduced raster");
        int count[28]={0};
        unsigned walls=0,painted=0,roofs=0,letters=0,overpainted=0;
        float minTag=INFINITY,maxTag=0;
        float minInk=INFINITY,maxInk=0,minGround=INFINITY,maxAspectError=0;
        float best[4]={INFINITY,INFINITY,INFINITY,INFINITY};
        simd_float3 eyes[4],targets[4];
        float sizes[4]={0};
        NSMutableArray<NSDictionary *> *alternatives=[NSMutableArray array];
        for (NSInteger key=0;key<LCSurveyGridCount(city.grid);++key) {
            NSError *error=nil;
            NSArray *plans=[city.architecture plansForKey:key error:&error];
            ReviewRequire(plans!=nil,error.localizedDescription);
            for (LCRegionalBuilding *plan in plans) {
            LCMesh *shell=nil; BOOL checkedPaintLODs=NO;
            for (LCBuildingWall *wall in plan.walls) {
                ++walls; LCBuildingMural art;
                if (!LCBuildingWallMural(wall,plan,&art)) continue;
                ReviewRequire(art.index>=0 && (art.index<20 || (art.index>=24 && art.index<28)),@"Invalid atlas cell");
                ++count[art.index];
                if (!shell) shell=LCBuildingGenerateAtDetail(@[plan],LCBuildingDetailClose).shell;
                simd_float2 p=wall.start+wall.along*(art.left+art.width/2);
                simd_float2 n={wall.along.y,-wall.along.x};
                NSUInteger matched=0;
                float lo=INFINITY,hi=-INFINITY,bottom=INFINITY,top=-INFINITY,ul=INFINITY,ur=-INFINITY,vt=INFINITY,vb=-INFINITY;
                simd_ushort4 ink=inkBounds[art.index];
                float pixel=art.width/(ink.z-ink.x);
                NSInteger primarySlot=LCMeshStreetArtPageSlot(LCStreetArtPageForIndex(art.index),NO);
                for (LCMeshGroup *group in shell.groups) if (group.slot==primarySlot) {
                    const uint32_t *ids=group.indices.bytes;const ArtVertex *points=shell.vertices.bytes;
                    for (NSUInteger j=0;j<group.indices.length/sizeof(*ids);++j) {
                        ArtVertex v=points[ids[j]];
                        simd_float2 q={v.x,v.z},d=q-p;
                        float plane=simd_dot(d,n),along=simd_dot(d,wall.along);
                        if (fabsf(plane-.024f)>.003f || fabsf(fabsf(along)-art.width/2-pixel)>.003f ||
                            (fabsf(v.y-art.bottom+pixel)>.003f && fabsf(v.y-art.bottom-art.height-pixel)>.003f)) continue;
                        ReviewRequire(v.u>=-.00001f && v.u<=1.00001f && v.v>=-.00001f && v.v<=1.00001f,@"Art UV crosses physical page");
                        simd_float2 uv=LCStreetArtAtlasUV(group.slot,LC2(v.u,v.v));float u=uv.x*1024, vv=uv.y*2048;
                        lo=fminf(lo,along); hi=fmaxf(hi,along); bottom=fminf(bottom,v.y);top=fmaxf(top,v.y);
                        ul=fminf(ul,u);ur=fmaxf(ur,u);vt=fminf(vt,vv);vb=fmaxf(vb,vv); ++matched;
                    }
                }
                ReviewRequire(matched==6,@"Policy result has no matching pair of native decal triangles");
                ReviewRequire(fabsf(ul-ink.x+1)<.01f && fabsf(ur-ink.z-1)<.01f &&
                              fabsf(vt-ink.y+1)<.01f && fabsf(vb-ink.w-1)<.01f,@"Wrong atlas crop or gutter");
                float inkWidth=(hi-lo)*(ink.z-ink.x)/(ur-ul),inkHeight=(top-bottom)*(ink.w-ink.y)/(vb-vt);
                float aspectError=fabsf(inkWidth/inkHeight-(float)(ink.z-ink.x)/(ink.w-ink.y));
                ReviewRequire(inkWidth>=3.999f && inkWidth<=8.001f && aspectError<.002f,@"Warped or out-of-range painted graffiti");
                ReviewRequire(art.left-pixel>0 && art.left+art.width+pixel<wall.width &&
                              bottom>wall.base && top<wall.top,@"Print crosses physical panel edge");
                NSRange band=[wall roofBand:plan];
                BOOL roof=wall.facingRoof || wall.base>plan.street+1;
                if (band.location!=NSNotFound) ReviewRequire(bottom>=[plan floorBase:band.location] && top<=[plan floorBase:NSMaxRange(band)],@"Crosses occupied storey");
                if (!roof) for (int j=0;j<=32;j++) {
                    simd_float2 q=p+wall.along*(art.width*(j/32.f-.5f))+n*.04f;
                    minGround=fminf(minGround,art.bottom-[city bed:q]);
                    ReviewRequire(art.bottom>[city bed:q]+.1f,@"Ground obscures painted area");
                }
                ++painted; roofs+=roof; minInk=fminf(minInk,inkWidth);maxInk=fmaxf(maxInk,inkWidth);maxAspectError=fmaxf(maxAspectError,aspectError);
                if (art.index>=24) ++letters;
                LCBuildingMural tag;
                if (LCBuildingWallOverpaint(wall,plan,art,&tag)) {
                    ReviewRequire(art.index>=24 && tag.left>art.left && tag.left+tag.width<art.left+art.width &&
                                  tag.bottom>art.bottom && tag.bottom+tag.height<art.bottom+art.height,@"Overpaint leaves existing letter piece");
                    simd_ushort4 ti=inkBounds[tag.index];
                    const ArtVertex *points=shell.vertices.bytes;
                    NSInteger tagSlot=LCMeshStreetArtPageSlot(LCStreetArtPageForIndex(tag.index),YES);
                    ReviewRequire(LCMeshIsStreetArtOverpaint(tagSlot) && tagSlot!=primarySlot,@"Overpaint has no separate painter role");
                    float minX=INFINITY,maxX=-INFINITY,minU=INFINITY,maxU=-INFINITY,minV=INFINITY,maxV=-INFINITY;NSUInteger matchedTag=0;
                    float tagPixel=tag.width/(ti.z-ti.x);
                    for(LCMeshGroup *group in shell.groups)if(group.slot==tagSlot) {
                        const uint32_t *ids=group.indices.bytes;
                        for(NSUInteger j=0;j<group.indices.length/sizeof(*ids);j++) {
                            ArtVertex v=points[ids[j]];simd_float2 rel=LC2(v.x,v.z)-wall.start;
                            float x=simd_dot(rel,wall.along);
                            if(fabsf(simd_dot(rel,n)-.024f)>.003f ||
                               (fabsf(x-tag.left+tagPixel)>.003f && fabsf(x-tag.left-tag.width-tagPixel)>.003f) ||
                               (fabsf(v.y-tag.bottom+tagPixel)>.003f && fabsf(v.y-tag.bottom-tag.height-tagPixel)>.003f))continue;
                            ReviewRequire(v.u>=-.00001f && v.u<=1.00001f && v.v>=-.00001f && v.v<=1.00001f,@"Tag UV crosses physical page");
                            simd_float2 uv=LCStreetArtAtlasUV(group.slot,LC2(v.u,v.v));float u=uv.x*1024,vv=uv.y*2048;
                            minX=fminf(minX,x);maxX=fmaxf(maxX,x);minU=fminf(minU,u);maxU=fmaxf(maxU,u);minV=fminf(minV,vv);maxV=fmaxf(maxV,vv);matchedTag++;
                        }
                    }
                    ReviewRequire(matchedTag==6 && fabsf(minU-ti.x+1)<.01f && fabsf(maxU-ti.z-1)<.01f && fabsf(minV-ti.y+1)<.01f && fabsf(maxV-ti.w-1)<.01f,@"Missing painter-layer signature or exact archived gutters");
                    float w=(maxX-minX)*(ti.z-ti.x)/(maxU-minU);
                    ReviewRequire(fabsf(w-tag.width)<.003f && w>1.f && w<2.6f,@"Wrong visible signature width");
                    if (!checkedPaintLODs) {
                        NSData *close=PaintTriangles(shell);
                        for (LCBuildingDetail level=LCBuildingDetailSkyline; level<LCBuildingDetailClose; level++) {
                            LCMesh *lod=LCBuildingGenerateAtDetail(@[plan],level).shell;
                            ReviewRequire([close isEqual:PaintTriangles(lod)],@"Paint UV, vertex position or compositing order changes across LOD");
                        }
                        // Actual SceneKit adapter must mount the independent
                        // painter tier without copying the original vertex data,
                        // moving the plane or giving either decal a shadow.
                        NSMutableArray *palette=[NSMutableArray array];
                        for(NSInteger slot=0;slot<LCMeshMaterialCount();slot++)[palette addObject:SCNMaterial.material];
                        for(NSInteger page=0;page<LCStreetArtPageCount;page++) {
                            SCNMaterial *material=palette[LCMeshStreetArtPageSlot(page,NO)];
                            material.transparency=.83;material.writesToDepthBuffer=NO;
                            palette[LCMeshStreetArtPageSlot(page,YES)]=material;
                        }
                        SCNNode *root=SCNNode.node;
                        LCSceneInstallBuilding(LCBuildingGenerateAtDetail(@[plan],LCBuildingDetailClose),root,palette);
                        SCNNode *primary=[root childNodeWithName:@"street-art" recursively:NO],*signature=[root childNodeWithName:@"street-art-overpaint" recursively:NO];
                        ReviewRequire(primary && signature && primary.renderingOrder==2 && signature.renderingOrder==3 && !primary.castsShadow && !signature.castsShadow,@"Invalid painter node order");
                        SCNGeometrySource *a=[primary.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
                        SCNGeometrySource *b=[signature.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
                        ReviewRequire(a && b && a.data==b.data,@"Painter layer duplicated original vertex backing");
                        ReviewRequire([primary.geometry.materials containsObject:palette[primarySlot]] && [signature.geometry.materials containsObject:palette[tagSlot]],@"Wrong exact page material owning painter role");
                        checkedPaintLODs=YES;
                    }
                    minTag=fminf(minTag,w);maxTag=fmaxf(maxTag,w);++overpainted;
                }
                if (art.index<16 || art.index>=20) continue;
                NSInteger i=art.index-16;
                ReviewRequire(!roof,@"Original design is not on a street wall");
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
        ReviewRequire(painted>0 && roofs>0 && minInk<4.01f && maxInk>7.99f,@"Missing wall-width range or roof sample");
        printf("%u walls, %u painted (%u street / %u roof), native ink %.3f…%.3fm, max aspect error %.6f; minimum surveyed ground clearance %.3fm\n",
               walls,painted,painted-roofs,roofs,minInk,maxInk,maxAspectError,minGround);
        ReviewRequire(overpainted>0 && overpainted*2<letters,@"Overpaint should be occasional");
        printf("%u of %u letter pieces have a second tag, visible %.3f…%.3fm; all 3 native LODs byte-identical; remaining pieces unlayered\n",overpainted,letters,minTag,maxTag);
        printf("atlas placement counts");
        for (int i=0;i<28;++i) if(i<20 || i>=24) printf(" %d:%d",i,count[i]);
        puts("");
        for (int i=0;i<28;++i) if(i<20 || i>=24) ReviewRequire(count[i]>0,@"Missing decal design in the real city");
        const int writing[]={0,1,2,5,7,8,10,11,13,14,15,16};int standalone=0;
        for (NSUInteger j=0;j<sizeof(writing)/sizeof(*writing);++j) standalone+=count[writing[j]];
        ReviewRequire(standalone>0 && standalone*4<painted,@"Thin signatures have replaced most large-scale painted pieces");
        printf("%d standalone single-colour handstyles, %d wide outlines, stencils or filled letters\n",standalone,painted-standalone);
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
