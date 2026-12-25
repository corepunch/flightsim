#import "../src/LCBuilding.h"
#import "../scene-kit/LCScene.h"

#define CHECK(x) if(!(x)) [NSException raise:NSInternalInconsistencyException format:@"Failed %s line %d",#x,__LINE__]
static NSInteger Photo(NSString *name) {
    NSArray *panels=LCArchitectureCatalog()[@"panels"];
    NSUInteger i=[panels indexOfObjectPassingTest:^BOOL(NSDictionary *d,NSUInteger index,BOOL *stop){return [d[@"name"] isEqual:name];}];
    CHECK(i!=NSNotFound);return LCMeshPanelStart()+i;
}
static unsigned AuditMesh(LCMesh *mesh,LCBuildingWall *w,NSIndexSet *allowed,float maxDepth) {
    CHECK(mesh);const float *v=mesh.vertices.bytes;
    for(NSUInteger j=0;j<mesh.vertices.length/LCMeshStride;j++) {
        float x=v[8*j]-w.start.x,z=v[8*j+2]-w.start.y;
        float a=x*w.along.x+z*w.along.y,d=z*w.along.x-x*w.along.y;
        CHECK(a>=-.001f && a<=w.width+.001f && d>=-.001f && d<=maxDepth+.001f);
        CHECK(v[8*j+1]>=w.base-.001f && v[8*j+1]<=w.top+.001f);
        CHECK(fabsf(v[8*j+3]*v[8*j+3]+v[8*j+4]*v[8*j+4]+v[8*j+5]*v[8*j+5]-1)<.01f);
        CHECK(isfinite(v[8*j+6]) && isfinite(v[8*j+7]));
    }
    unsigned tris=0;for(LCMeshGroup *g in mesh.groups){CHECK([allowed containsIndex:g.slot]);tris+=(unsigned)g.indices.length/12;}
    return tris;
}

static void AuditGhost(LCRegionalBuilding *plan,LCBuildingWall *wall,LCIndustrialServiceLayout layout,LCBuildingMural sign) {
    CHECK(sign.index>=20 && sign.index<24 && sign.width>=2.8f);
    NSInteger bay=(NSInteger)floorf((sign.left+sign.width*.5f)/layout.pitch);
    CHECK(sign.left>bay*layout.pitch+layout.rib*.5f+.1f && sign.left+sign.width<(bay+1)*layout.pitch-layout.rib*.5f-.1f);
    CHECK(sign.bottom>=layout.footing+.2f && sign.bottom+sign.height<=layout.ventBottom-.35f+.001f);
    const float h[]={108,115,185,119};CHECK(fabsf(sign.width/sign.height-244/h[sign.index-20])<.001f);
    for(NSInteger detail=0;detail<3;detail++) {
        LCBuildingOutput *output=LCBuildingGenerateAtDetail(@[plan],(LCBuildingDetail)detail);
        LCMesh *mesh=output.shell;const float *v=mesh.vertices.bytes;NSUInteger hit=0;
        NSInteger targetSlot=LCMeshStreetArtPageSlot(LCStreetArtPageForIndex(sign.index),NO);
        NSMutableArray<NSNumber *> *paintSlots=[NSMutableArray array];
        for(LCMeshGroup *group in mesh.groups)if(LCMeshIsStreetArt(group.slot)&&!LCMeshIsStreetArtOverpaint(group.slot))[paintSlots addObject:@(group.slot)];
        for(LCMeshGroup *group in mesh.groups)if(group.slot==targetSlot) {
            const uint32_t *idx=group.indices.bytes;
            for(NSUInteger i=0;i<group.indices.length/4;i++) {
                const float *p=v+8*idx[i];simd_float2 uv=LCStreetArtAtlasUV(group.slot,LC2(p[6],p[7]));if(uv.y<1280.f/2048 || uv.y>=1536.f/2048)continue;
                float x=p[0]-wall.start.x,z=p[2]-wall.start.y;
                float a=x*wall.along.x+z*wall.along.y,d=z*wall.along.x-x*wall.along.y;
                if(fabsf(d+.024f)>.002f)continue;
                CHECK(a>=sign.left-.002f && a<=sign.left+sign.width+.002f && p[1]>=sign.bottom-.002f && p[1]<=sign.bottom+sign.height+.002f);
                CHECK(uv.x>=(sign.index-20)/4.f && uv.x<=(sign.index-19)/4.f && uv.y<1.f);hit++;
            }
        }
        CHECK(hit==6);
        NSMutableArray *palette=[NSMutableArray array];
        for(NSInteger i=0;i<LCMeshMaterialCount();i++)[palette addObject:[SCNMaterial material]];
        for(NSNumber *slot in paintSlots){SCNMaterial *paint=palette[slot.integerValue];paint.transparency=.83;paint.writesToDepthBuffer=NO;}
        SCNNode *root=[SCNNode node];LCSceneInstallBuilding(output,root,palette);
        SCNNode *art=[root childNodeWithName:@"street-art" recursively:NO],*shell=[root childNodeWithName:@"shell" recursively:NO];
        CHECK(art && shell && art.renderingOrder>shell.renderingOrder && !art.castsShadow && art.geometry.materials.count==paintSlots.count);
        for(NSUInteger i=0;i<paintSlots.count;i++) {
            SCNMaterial *paint=palette[paintSlots[i].integerValue];
            CHECK(art.geometry.materials[i]==paint && ![shell.geometry.materials containsObject:paint] && paint.readsFromDepthBuffer && !paint.writesToDepthBuffer);
        }
        CHECK([art.geometry.materials containsObject:palette[targetSlot]]);

    }
}

int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==2);NSError *err=nil;
    LCRegionalPlans *plans=[[LCRegionalPlans alloc] initWithData:[NSData dataWithContentsOfFile:@(argv[1])] error:&err];
    CHECK(plans && !err);LCSurveyGrid grid;CHECK(LCSurveyGridInit(&grid,plans.low));
    NSInteger cladding=Photo(@"photo_corrugated"),brick=Photo(@"photo_brick");
    NSMutableIndexSet *service=[NSMutableIndexSet indexSetWithIndex:cladding];[service addIndex:8];[service addIndex:11];[service addIndex:LCMeshJoint];
    NSMutableIndexSet *blind=[NSMutableIndexSet indexSetWithIndex:cladding];[blind addIndex:brick];
    NSArray *panels=LCArchitectureCatalog()[@"panels"];
    unsigned checked=0,services=0,corrected=0,murals=0,signs=0,variants=0;BOOL target=NO;
    for(NSInteger k=0;k<LCSurveyGridCount(grid);k++)for(LCRegionalBuilding *p in [plans plansForKey:k error:&err])for(LCBuildingWall *w in p.walls) {
        checked++;
        LCIndustrialServiceLayout layout;
        BOOL eligible=LCIndustrialServiceWallLayout(p,w,&layout);
        CHECK(eligible==LCIndustrialServiceWallEligible(p,w));
        NSInteger old=LCBlindWallSlot(p)-LCMeshPanelStart();
        NSString *name=old>=0&&(NSUInteger)old<panels.count ? panels[old][@"name"] : nil;
        BOOL composite=[@[@"building_side4",@"building_side6",@"wall_steel_corrugated_2tone"] containsObject:name?:@""];
        BOOL expected=!p.open && p.style==LCBuildingStyleFactory && p.use==LCBuildingUseEnclosed &&
            !w.plate && !w.runs.count && !w.front.openings.count && composite;
        LCBuildingMural sign;BOOL signedWall=LCBuildingWallGhostSign(w,p,&sign);
        CHECK(!signedWall || eligible);
        if(signedWall) {LCBuildingMural prior;CHECK(!LCBuildingWallMural(w,p,&prior));AuditGhost(p,w,layout,sign);signs++;variants|=1u<<(sign.index-20);}
        if(eligible) {
            services++;CHECK(layout.count>=2 && layout.count<=12 && fabsf(layout.pitch*layout.count-w.width)<.001f);
            CHECK(layout.footing>w.base && layout.top<w.top && layout.ventBottom<layout.top);
            LCBuildingMural mural;if(LCBuildingWallMural(w,p,&mural))murals++;
            if(p.seed==2142436488)target=YES;
        }
        if(expected && !eligible)corrected++;
        if(!eligible && !expected) {
            LCMeshBatch *reject=[LCMeshBatch new];LCElevation e={.plan=p,.wall=w,.shell=reject,.detail=LCBuildingDetailClose};
            CHECK(!LCIndustrialServiceWallDraw(e) && !LCIndustrialBlindWallDraw(e) && !reject.vertexCount);
            continue;
        }
        for(NSInteger i=0;i<3;i++) {
            LCMeshBatch *batch=[LCMeshBatch new];LCElevation e={.plan=p,.wall=w,.shell=batch,.upper=batch,.street=batch,.detail=(LCBuildingDetail)i};
            if(eligible) {
                CHECK(LCIndustrialServiceWallDraw(e));unsigned tris=AuditMesh(batch.mesh,w,service,i==LCBuildingDetailClose?.045f:0);
                CHECK((i==LCBuildingDetailSkyline && tris==6) || (i==LCBuildingDetailFlat && tris<=125) || (i==LCBuildingDetailClose && tris<=210));
            } else {
                CHECK(!LCIndustrialServiceWallDraw(e) && LCIndustrialBlindWallDraw(e));
                unsigned tris=AuditMesh(batch.mesh,w,blind,0);CHECK(tris==2 || tris==4);
            }
        }
    }
    CHECK(!err && checked>7000 && services>=19 && corrected>0 && target && murals>=12);
    printf("PASS: %u actual walls, %u exposed opaque service walls, %u coherent blind composite-panel repairs, %u retained service murals, 3 LODs.\n",checked,services,corrected,murals);
    CHECK(signs>=4 && variants==15);
    printf("PASS: %u genuine aspect-correct industrial ghost marks, all four variants, no old mural or vent overlap, 3 LODs.\n",signs);
    return 0;
}}
