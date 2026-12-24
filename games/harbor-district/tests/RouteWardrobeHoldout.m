#import "Checks.h"
#import "Common.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

@interface HWalkNetwork (CastDiversityFixture)
- (NSString *)appearanceForSeed:(NSNumber *)seed;
@end
@interface HWalkAgenda (CastDiversityFixture)
@property(nonatomic,readonly) NSInteger goal;
@end

static uint32_t Read32(const uint8_t **p) {
    uint32_t v;memcpy(&v,*p,4);*p+=4;return CFSwapInt32LittleToHost(v);
}
static uint64_t Add(uint64_t hash,uint64_t v) {
    for(int i=0;i<8;i++){hash^=(v>>(8*i))&255;hash*=1099511628211ULL;}
    return hash;
}
// Two independent graph loads in opposite lookup order, not two accesses
// to the same mutable resident cache. Every real seed and licensed look.
static HWalkNetwork *CheckColdIdentity(LCCityMap *city) {
    NSDictionary *packed=city.pedestrianNetwork;
    NSData *encoded=[[NSData alloc] initWithBase64EncodedString:packed[@"packed"] options:0];
    NSData *raw=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(raw.length>16);
    const uint8_t *p=(const uint8_t *)raw.bytes+4;uint32_t n=Read32(&p);
    HWalkNetwork *a=[[HWalkNetwork alloc]initWithData:packed city:city],
                 *b=[[HWalkNetwork alloc]initWithData:packed city:city];
    HCheck(a&&b&&a.logicalCount==b.logicalCount);
    // The same observer can compile against baseline runtime for a genuine
    // matched before/after motion and real screenshot. Baseline has no
    // cold stable assignment API; don't pretend it passes the new check.
    if(![a respondsToSelector:@selector(appearanceForSeed:)]||!packed[@"wardrobe"]) {
        printf("CASTCOLD baseline has no deterministic logical origin assignment.\n");return nil;
    }
    NSMutableDictionary<NSNumber *,NSString *> *looks=[NSMutableDictionary dictionary];
    NSSet *allowed=[NSSet setWithArray:HCivilianCast()];
    for(uint32_t i=0;i<n;++i) {
        NSString *look=[a appearanceForSeed:@(i)];if(!look)continue;
        HCheck([allowed containsObject:look]);looks[@(i)]=look;
    }
    HCheck(looks.count==a.logicalCount);
    for(uint32_t j=n;j>0;--j) {
        NSNumber *node=@(j-1);NSString *look=[b appearanceForSeed:node];
        HCheck(look==looks[node]||[look isEqualToString:looks[node]]);
    }
    HCheck([NSSet setWithArray:looks.allValues].count==allowed.count);
    // Decorative bytes and stamps can fail, yet the real walk network must live.
    // These are isolated parser controls, not proofs that the cast looks good.
    NSNumber *sample=looks.allKeys.firstObject;HCheck(sample);
    NSMutableDictionary *stale=[packed[@"wardrobe"] mutableCopy];HCheck(stale);
    stale[@"seedLayout"]=@([stale[@"seedLayout"] unsignedIntValue]^1u);
    NSMutableDictionary *alternate=packed.mutableCopy;alternate[@"wardrobe"]=stale;
    HWalkNetwork *fallback=[[HWalkNetwork alloc]initWithData:alternate city:city];
    HCheck(fallback&&fallback.logicalCount==a.logicalCount&&![fallback appearanceForSeed:sample]);
    NSMutableDictionary *bad=[packed[@"wardrobe"] mutableCopy];bad[@"packed"]=@"?!";alternate[@"wardrobe"]=bad;
    fallback=[[HWalkNetwork alloc]initWithData:alternate city:city];
    HCheck(fallback&&fallback.logicalCount==a.logicalCount&&![fallback appearanceForSeed:sample]);
    uint64_t digest=1469598103934665603ULL;
    for(uint32_t i=0;i<n;++i)if(looks[@(i)]) {
        digest=Add(digest,i);digest=Add(digest,[HCivilianCast() indexOfObject:looks[@(i)]]);
    }
    printf("CASTCOLD %lu actual logical origins, %lu existing looks, reverse order exact cold match %016llx.\n",
           (unsigned long)looks.count,(unsigned long)allowed.count,(unsigned long long)digest);
    return a;
}
static void Save(SCNRenderer *renderer,NSURL *file,float time,CGSize size) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSBitmapImageRep *bitmap=[[NSBitmapImageRep alloc] initWithData:image.TIFFRepresentation];
    NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck(png.length&&[png writeToURL:file atomically:YES]);
}
static void Observe(NSString *site,simd_float2 stance,simd_float2 target,HWalkNetwork *cold,NSURL *output,BOOL census) {
    // Use the ordinary packaged session, not a population fixture. Keep the
    // session alive while the same native 60 Hz simulation advances below.
    FSSetGame(@"HarborDistrict");NSString *path=NSProcessInfo.processInfo.environment[@"HARBOR_TEST_MAP"];
    HCheck(path.length);NSURL *map=[NSURL fileURLWithPath:path isDirectory:YES];SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
    __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
    HWorld *world=[session valueForKey:@"game"];HCheck(session&&world&&[world.serviceResponseReview[@"enabled"] boolValue]);
    world.checkpointingEnabled=NO;
    LCCityMap *city=(LCCityMap *)world.city;HCheck(world.ambientPopulationEnabled);
    HCheck(![city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];world.cameraYaw=HBearing(target-stance);
    HRenderer *view=nil;SCNRenderer *renderer=nil;
    if(!census){
        view=HTestRenderer(world);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(view&&device);
        renderer=[SCNRenderer rendererWithDevice:device options:nil];
        renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;
    }
    CGSize size=CGSizeMake(1280,720);
    NSMutableDictionary<NSString *,NSString *> *identities=[NSMutableDictionary dictionary];
    // Actual co-presence, not fabricated origins/visitors or image data.
    // Same pair samples and motion digest as the regular native review.
    NSMutableDictionary<NSNumber *,NSMutableData *> *coPresence=census?[NSMutableDictionary dictionary]:nil;
    uint64_t pairs[4]={},same[4]={},motion=1469598103934665603ULL;
    float radii[]={6,9,16,24};
    // Fixed timestamps include the earlier industrial yard01 witness (97.2s).
    // No selected/staged models or camera-dependent look changes.
    int times[]={1800,3600,5832,7200,10800};
    for(int i=1;i<=180*60;++i) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        if(i%30&&i!=5832)continue;
        NSMutableArray<HPerson *> *active=[NSMutableArray array];
        for(HPerson *person in world.npcs) {
            if(person.activity!=HActivityOnFoot||!person.agenda||person.agenda.seed<0)continue;
            if(cold)HCheck([person.appearance isEqualToString:[cold appearanceForSeed:@(person.agenda.seed)]]);
            NSString *prior=identities[person.identifier];if(prior&&cold)HCheck([prior isEqualToString:person.appearance]);
            identities[person.identifier]=person.appearance;
            motion=Add(motion,person.agenda.seed);motion=Add(motion,(int64_t)lroundf(person.position.x*1000));
            motion=Add(motion,(int64_t)lroundf(person.position.y*1000));motion=Add(motion,person.agenda.goal);
            motion=Add(motion,person.agenda.destination);motion=Add(motion,person.agenda.completedTrips);
            motion=Add(motion,person.patrol.next);motion=Add(motion,(int64_t)lroundf(person.speed*1000));
            if(simd_distance(person.position,stance)<60)[active addObject:person];
        }
        for(NSUInteger a=0;a<active.count;++a)for(NSUInteger b=a+1;b<active.count;++b) {
            float d=simd_distance(active[a].position,active[b].position);
            BOOL duplicate=[active[a].appearance isEqualToString:active[b].appearance];
            for(int r=0;r<4;++r)if(d<radii[r]){pairs[r]++;same[r]+=duplicate;}
            if(coPresence&&d<radii[3]){
                uint32_t i=(uint32_t)active[a].agenda.seed,j=(uint32_t)active[b].agenda.seed;
                NSNumber *key=@(((uint64_t)MIN(i,j)<<32)|MAX(i,j));
                NSMutableData *record=coPresence[key];
                if(!record){record=[NSMutableData dataWithLength:4*sizeof(uint32_t)];coPresence[key]=record;}
                uint32_t *counts=record.mutableBytes;
                for(int r=0;r<4;++r)if(d<radii[r])counts[r]++;
            }
        }
        // Keep ordinary camera updates separate from the comparison sample;
        // same camera, timing, live simulation and world positions both runs.
        if(view)[view updateWorld:world dt:(i==5832?.2f:i==5850?.3f:.5f) viewport:size];
        for(int t=0;t<5;++t)if(renderer&&i==times[t]) {
            NSString *name=[NSString stringWithFormat:@"%@-%03d.png",site,(int)lroundf(i/60.f)];
            Save(renderer,[output URLByAppendingPathComponent:name],world.elapsed,size);
            printf("CASTSHOT %s t=%.1f nearby60=%lu\n",site.UTF8String,world.elapsed,(unsigned long)active.count);
        }
    }
    HCheck(identities.count>0);
    printf("CASTLIVE %s %lu identities, motion digest %016llx, sampled same-look pair counts ",
           site.UTF8String,(unsigned long)identities.count,(unsigned long long)motion);
    for(int r=0;r<4;++r)printf("%.0fm=%llu/%llu ",radii[r],(unsigned long long)same[r],(unsigned long long)pairs[r]);
    puts("");
    if(coPresence){
        NSMutableString *csv=[NSMutableString stringWithString:@"seed_a,seed_b,near6,near9,near16,near24\n"];
        for(NSNumber *key in [coPresence.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
            uint64_t pair=key.unsignedLongLongValue;const uint32_t *counts=coPresence[key].bytes;
            [csv appendFormat:@"%u,%u,%u,%u,%u,%u\n",(uint32_t)(pair>>32),(uint32_t)pair,counts[0],counts[1],counts[2],counts[3]];
        }
        NSURL *file=[output URLByAppendingPathComponent:[site stringByAppendingString:@"-pairs.csv"]];
        HCheck([csv writeToURL:file atomically:YES encoding:NSUTF8StringEncoding error:NULL]);
        printf("CASTPAIR %s %lu real resident pairs; %s\n",site.UTF8String,(unsigned long)coPresence.count,file.lastPathComponent.UTF8String);
    }
    fflush(stdout);
}
// The six held-out regions are fixed regular map strata selected before any
// paired look result. Ground only the observer at the nearest real graph node;
// never influence a resident, target, route, start time, or outfit.
static simd_float2 NearestFootway(LCCityMap *city,simd_float2 aim){
    NSData *encoded=[[NSData alloc] initWithBase64EncodedString:city.pedestrianNetwork[@"packed"] options:0];
    NSData *raw=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(raw.length>16);
    const uint8_t *p=(const uint8_t *)raw.bytes+4;uint32_t n=Read32(&p);p+=8;HCheck(raw.length>=16ull+8ull*n);
    float best=INFINITY;simd_float2 result={0};
    for(uint32_t i=0;i<n;++i){simd_float2 point;memcpy(&point,p+8ull*i,8);float d=simd_distance_squared(point,aim);
        if(d>=best||[city blocks:point radius:.38f altitude:[city surface:point from:nil] travelHeight:nil])continue;
        best=d;result=point;}
    HCheck(isfinite(best));return result;
}
// Six prospectively fixed 3 x 2 sector probes; choose nearest walkable point
// with >=65 original logical addresses within 60m, without evaluating any outfits.
// These are separate camera worlds; no entry in these captures is input to the bake.
int main(int argc,const char *argv[]) {@autoreleasepool {
    HCheck(argc==4);
    NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];NSInteger k=atoi(argv[2]);HCheck(k>=0&&k<6);
    LCCityMap *city=HTestCity();HWalkNetwork *cold=CheckColdIdentity(city);
    const simd_float2 aim[]={ {-743.483f,-610.304f},{111.963f,-611.993f},{658.f,-621.69f},{-766.793f,631.f},{108.045f,631.f},{757.8f,609.f} };
    simd_float2 stance=NearestFootway(city,aim[k]),target=stance+LC2(20,0);
    NSString *site=[NSString stringWithFormat:@"route-hold-%ld",(long)k];
    printf("ACTUAL HELD-OUT OBSERVER %s %.3f,%.3f; no actor, viewpoint or identity input to the bake.\n",site.UTF8String,stance.x,stance.y);
    Observe(site,stance,target,cold,output,strcmp(argv[3],"--photo")!=0);return 0;
}}

