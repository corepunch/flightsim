#import "../src/LCBuilding.h"

static void Require(BOOL ok,NSString *message) {
    if(!ok)[NSException raise:@"RoofEquipmentReview" format:@"%@",message];
}
static void ConcaveRoof(void) {
    vector_float2 outline[]={LC2(0,0),LC2(10,0),LC2(10,4),LC2(4,4),LC2(4,10),LC2(0,10)};
    LCRegionalBuilding *p=[[LCRegionalBuilding alloc] initWithContour:[NSData dataWithBytes:outline length:sizeof(outline)] walls:@[] height:10 floors:3 ground:3 seed:123];
    Require(p!=nil,@"concave fixture");
    LCRoofDevice device={.axis=LC2(1,0),.half=LC2(.75f,.6f),.center=LC2(2,7),.kind=LCRoofAirHandler};
    Require(LCRoofEquipmentFits(p,device),@"legal arm of L-shaped roof rejected");
    device.center=LC2(5,5);Require(!LCRoofEquipmentFits(p,device),@"equipment spanning absent deck");
    device.center=LC2(9.25f,2);Require(!LCRoofEquipmentFits(p,device),@"equipment too close to roof edge");
    device.center=LC2(3.2f,3.8f);device.axis=simd_normalize(LC2(1,1));
    Require(!LCRoofEquipmentFits(p,device),@"rotated equipment spans notch");
    device.center=LC2(2,7);device.axis=LC2(0,0);
    Require(!LCRoofEquipmentFits(p,device),@"degenerate service axis");
    device.axis=LC2(1,0);device.half=LC2(NAN,.5f);
    Require(!LCRoofEquipmentFits(p,device),@"non-finite footprint");
}
// Verify actual wall relationship independently, not by calling the fitter.
static void CheckSite(LCRegionalBuilding *p,LCRoofDevice d) {
    BOOL attached=NO,corner=NO;
    for(LCBuildingWall *w in p.walls) if(w.top==p.top) {
        vector_float2 diff=d.center-w.start;
        float proj=simd_dot(diff,w.along);
        float dist=simd_length(diff-w.along*fminf(w.width,fmaxf(0,proj)));
        float axis=fabsf(simd_dot(w.along,d.axis));
        if(axis>.999f && dist>=d.half.y+.65f && dist<=d.half.y+2.f && proj>=d.half.x && proj<=w.width-d.half.x)attached=YES;
        if(axis<.55f && dist<3.16f)corner=YES;
    }
    Require(attached,@"missing real service bay");
    if(d.kind==LCRoofTank) {
        Require(p.floors>=4 && ((p.use==LCBuildingUseApartments && p.style==LCBuildingStyleTenement) || p.usesHistoricBrick),@"tank on unsuitable building stock");
        Require(corner,@"midspan tank without surveyed support corner");
    }
}
static NSInteger CheckMesh(LCMesh *mesh,LCRegionalBuilding *plan,NSData *layout) {
    const LCRoofDevice *d=layout.bytes; const float *v=mesh.vertices.bytes;
    NSUInteger nv=mesh.vertices.length/LCMeshStride;NSInteger total=0;
    for(NSUInteger i=0;i<nv;i++) {
        const float *a=v+8*i; vector_float2 q=LC2(a[0],a[2]); BOOL inside=NO;
        for(NSUInteger j=0;j<layout.length/sizeof(*d);j++) {
            vector_float2 k=q-d[j].center,side=LC2(-d[j].axis.y,d[j].axis.x);
            float height=d[j].kind==LCRoofTank?4.23f:d[j].kind==LCRoofAirHandler?1.27f:.89f;
            if(fabsf(simd_dot(k,d[j].axis))<=d[j].half.x+.002f && fabsf(simd_dot(k,side))<=d[j].half.y+.002f && a[1]<=plan.top+height)inside=YES;
        }
        Require(inside && a[1]>=plan.top-.001f,@"mesh escapes fitted envelope");
        vector_float3 n=LC3(a[3],a[4],a[5]);
        Require(isfinite(a[6])&&isfinite(a[7])&&fabsf(simd_length(n)-1)<.01f,@"UV or normal");
    }
    for(LCMeshGroup *g in mesh.groups) {
        Require(g.slot==8||g.slot==11||g.slot==32||g.slot==LCMeshGuardCap||g.slot==LCMeshWoodWalk||g.slot==LCMeshJoint||g.slot==LCArchitecturePanelNamed(@"roof-zinc-seam"),@"untextured equipment face");
        MeshIndexSpan idx=g.indexSpan;total+=idx.count/3;
        for(NSUInteger i=0;i<idx.count;i+=3) {
            Require(MeshIndexAt(idx,i)<nv&&MeshIndexAt(idx,i+1)<nv&&MeshIndexAt(idx,i+2)<nv,@"indices");
            const float *a=v+8*MeshIndexAt(idx,i),*b=v+8*MeshIndexAt(idx,i+1),*c=v+8*MeshIndexAt(idx,i+2);
            vector_float3 A=LC3(a[0],a[1],a[2]),B=LC3(b[0],b[1],b[2]),C=LC3(c[0],c[1],c[2]),n=LC3(a[3],a[4],a[5]);
            Require(simd_dot(simd_cross(B-A,C-A),n)>.000001f,@"winding or degenerate");
        }
    }
    return total;
}
int main(int argc,const char *argv[]) {@autoreleasepool {
    ConcaveRoof();
    if(argc<2){puts("PASS: concave roof interior and rotated notch/edge rejection.");return 0;}
    NSError *err=nil;
    LCRegionalPlans *plans=[[LCRegionalPlans alloc] initWithData:[NSData dataWithContentsOfFile:@(argv[1])] error:&err];
    Require(plans!=nil,@"plan load"); LCSurveyGrid grid;Require(LCSurveyGridInit(&grid,plans.low),@"grid");
    NSInteger count[3]={},tri[3]={},maximum[3]={},buildings=0,with=0,hotels=0,lowRetail=0;
    for(NSInteger k=0;k<LCSurveyGridCount(grid);k++) {
        NSArray *rows=[plans plansForKey:k error:&err];Require(rows!=nil&&!err,@"roof tile decode");
        for(LCRegionalBuilding *p in rows) {
            buildings++;NSData *data=LCRoofEquipmentPlan(p);
            Require([data isEqual:LCRoofEquipmentPlan(p)],@"unstable recipe");if(!data.length)continue;with++;
            if(p.use==LCBuildingUseHotel)hotels++;
            if(p.use==LCBuildingUseRetail && p.floors==1)lowRetail++;
            const LCRoofDevice *d=data.bytes;NSUInteger n=data.length/sizeof(*d);
            Require(n<=2 && !LCDetachedUse(p.use) && !p.roofDetails.vertices.length && !p.open,@"invalid roof type or device budget");
            for(NSUInteger i=0;i<n;i++) {
                Require(LCRoofEquipmentFits(p,d[i]),@"roof fit");CheckSite(p,d[i]);count[d[i].kind]++;
                for(NSUInteger j=0;j<i;j++)Require(simd_distance(d[i].center,d[j].center)>simd_length(d[i].half)+simd_length(d[j].half)+1.19f,@"overlapping equipment");
            }
            for(int detail=0;detail<=2;detail++) {
                LCMeshBatch *m=[LCMeshBatch new];LCRoofEquipmentDraw(m,p,detail);
                NSInteger nt=CheckMesh(m.mesh,p,data);
                BOOL tank=NO;for(NSUInteger i=0;i<n;i++)if(d[i].kind==LCRoofTank)tank=YES;
                if(detail==LCBuildingDetailSkyline)Require((nt>0)==tank,@"wrong skyline plant");
                tri[detail]+=nt;maximum[detail]=MAX(maximum[detail],nt);
            }
        }
    }
    printf("Buildings %ld, with equipment %ld; vents/air handlers/tanks %ld/%ld/%ld; skyline/flat/close triangles %ld/%ld/%ld (max %ld/%ld/%ld).\n",
           (long)buildings,(long)with,(long)count[0],(long)count[1],(long)count[2],(long)tri[0],(long)tri[1],(long)tri[2],(long)maximum[0],(long)maximum[1],(long)maximum[2]);
    printf("Equipped hotel roofs %ld, one-storey shops %ld.\n",(long)hotels,(long)lowRetail);
    Require(hotels>0&&lowRetail>0,@"commercial roof demand lost");
    Require(with>100&&count[0]>0&&count[1]>0&&count[2]>0&&maximum[2]<350,@"coverage or mesh budget");
    puts("PASS: actual roof containment, setbacks, deterministic identity, LODs, UVs and triangle budgets.");
}return 0;}
