#import "Review.h"
#include <float.h>

static uint64_t Digest(uint64_t h,const void *bytes,NSUInteger length) {
    const uint8_t *p=bytes;for(NSUInteger i=0;i<length;++i){h^=p[i];h*=1099511628211ULL;}return h;
}
static NSString *Hex(uint64_t n){return [NSString stringWithFormat:@"%016llx",(unsigned long long)n];}
static NSDictionary *MeshAudit(LCRegionalBuilding *p,LCBuildingDetail level) {
    LCBuildingOutput *o=LCBuildingGenerateAtDetail(@[p],level);
    LCMesh *parts[]={o.shell,o.upper,o.street,o.balconies};NSUInteger tri=0,groups=0;uint64_t digest=14695981039346656037ULL;
    NSMutableDictionary *slots=[NSMutableDictionary dictionary];
    vector_float3 low=LC3(FLT_MAX,FLT_MAX,FLT_MAX),high=LC3(-FLT_MAX,-FLT_MAX,-FLT_MAX);
    for(int i=0;i<4;i++) {
        LCMesh *m=parts[i];digest=Digest(digest,&i,sizeof(i));if(!m)continue;
        digest=Digest(digest,m.vertices.bytes,m.vertices.length);digest=Digest(digest,m.colors.bytes,m.colors.length);
        ReviewRequire(!(m.vertices.length%LCMeshStride),@"Invalid vertex stride");
        const uint8_t *v=m.vertices.bytes;
        for(NSUInteger j=0;j<m.vertices.length;j+=LCMeshStride){
            float p[3];memcpy(p,v+j,sizeof(p));vector_float3 q=LC3(p[0],p[1],p[2]);
            low=simd_min(low,q);high=simd_max(high,q);
        }
        for(LCMeshGroup *g in m.groups){
            NSInteger slot=g.slot;NSUInteger n=g.indexCount/3;tri+=n;groups++;
            ReviewRequire(g.indexCount%3==0,@"Unexpected triangle packet");
            digest=Digest(digest,&slot,sizeof(slot));MeshIndexSpan ids=g.indexSpan;for(NSUInteger k=0;k<ids.count;++k){uint32_t x=MeshIndexAt(ids,k);digest=Digest(digest,&x,sizeof(x));}
            NSString *key=[NSString stringWithFormat:@"%ld",(long)slot];slots[key]=@([slots[key] unsignedIntegerValue]+n);
        }
    }
    ReviewRequire(tri&&groups,@"Missing native building shell");
    return @{@"triangles":@(tri),@"groups":@(groups),@"digest":Hex(digest),@"slots":slots,
             @"bounds":@[@(low.x),@(low.y),@(low.z),@(high.x),@(high.y),@(high.z)]};
}

static NSDictionary *AccessAudit(LCRegionalBuilding *p) {
    uint64_t h=14695981039346656037ULL;NSUInteger doors=0,windows=0;
    for(LCBuildingWall *w in p.walls) {
        for(LCBuildingOpening *d in w.front.openings){
            float info[]={d.left,d.right,d.sill,w.front.lintel};NSInteger layout=d.layout;
            h=Digest(h,info,sizeof(info));h=Digest(h,&layout,sizeof(layout));doors++;
        }
        if(p.use!=LCBuildingUseVilla)continue;
        // Sample actual game hit-testing at sub-window resolution; collect
        // each distinct real aperture once, not the ornamental frame.
        NSMutableSet<NSData *> *seen=[NSMutableSet set];
        for(float x=.08f;x<w.width;x+=.29f) for(float y=w.base+.08f;y<w.top;y+=.23f){
            LCWindowBay bay;
            if(LCHouseWindow(w,LC2(x,y),p,&bay)) {
                float r[]={bay.rect.l,bay.rect.r,bay.rect.b,bay.rect.t,bay.depth};
                NSData *key=[NSData dataWithBytes:r length:sizeof(r)];
                if(![seen containsObject:key]){[seen addObject:key];h=Digest(h,r,sizeof(r));windows++;}
            }
        }
    }
    return @{@"doors":@(doors),@"windows":@(windows),@"digest":Hex(h)};
}

int main(int argc,const char *argv[]) {
 @autoreleasepool {
    ReviewRequire(argc==3,@"Expected MAP result.json");
    HWorld *world=ReviewWorld([NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]);LCCityMap *city=(LCCityMap *)world.city;
    NSMutableArray *audit=[NSMutableArray array];NSUInteger villas=0,shelters=0,controls=0;
    for(NSInteger cell=0;cell<LCSurveyGridCount(city.grid);cell++) @autoreleasepool {
        NSError *error=nil;NSArray<LCRegionalBuilding *> *plans=[city.architecture plansForKey:cell error:&error];
        ReviewRequire(plans&&!error,@"Invalid cooked plan");
        for(LCRegionalBuilding *p in plans){
            if(!LCDetachedUse(p.use)&&p.use!=LCBuildingUseShelter)continue;
            BOOL villa=p.use==LCBuildingUseVilla,shelter=p.use==LCBuildingUseShelter;
            if(villa)villas++;else if(shelter)shelters++;else controls++;
            NSMutableDictionary *row=[@{@"seed":@(p.seed),@"district":@(p.districtArt),@"use":@(p.use),@"floors":@(p.floors),@"access":AccessAudit(p)} mutableCopy];
            if(villa)row[@"family"]=@(LCHouseVillaFamily(p));
            row[@"close"]=MeshAudit(p,LCBuildingDetailClose);
            if(villa||shelter){row[@"flat"]=MeshAudit(p,LCBuildingDetailFlat);row[@"skyline"]=MeshAudit(p,LCBuildingDetailSkyline);}
            [audit addObject:row];
        }
    }
    ReviewRequire(villas==126&&shelters==29&&controls>=500,@"Incomplete real villa/carport/control survey");
    NSDictionary *result=@{@"villas":@(villas),@"shelters":@(shelters),@"controls":@(controls),@"plans":audit};
    NSData *bytes=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:NULL];
    ReviewRequire([bytes writeToFile:@(argv[2]) atomically:YES],@"Cannot save villa art audit");
    printf("PASS native real %lu villas, %lu carports, %lu unchanged-control detached homes surveyed, actual LOD triangles, doors and sampled window hit geometry\n",(unsigned long)villas,(unsigned long)shelters,(unsigned long)controls);
 }
 return 0;
}
