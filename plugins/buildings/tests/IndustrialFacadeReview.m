#import "../src/LCBuilding.h"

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

int main(int argc,char **argv){@autoreleasepool{
    CHECK(argc==2);NSError *err=nil;
    LCRegionalPlans *plans=[[LCRegionalPlans alloc] initWithData:[NSData dataWithContentsOfFile:@(argv[1])] error:&err];
    CHECK(plans && !err);LCSurveyGrid grid;CHECK(LCSurveyGridInit(&grid,plans.low));
    NSInteger cladding=Photo(@"photo_corrugated"),brick=Photo(@"photo_brick");
    NSMutableIndexSet *service=[NSMutableIndexSet indexSetWithIndex:cladding];[service addIndex:8];[service addIndex:11];[service addIndex:LCMeshJoint];
    NSMutableIndexSet *blind=[NSMutableIndexSet indexSetWithIndex:cladding];[blind addIndex:brick];
    NSArray *panels=LCArchitectureCatalog()[@"panels"];
    unsigned checked=0,services=0,corrected=0,murals=0;BOOL target=NO;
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
    return 0;
}}
