#import "Checks.h"
#import "Common.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

// The baseline can compile this same observer against the exact untouched
// shipping source. These candidate methods are invoked only in candidate mode.
@interface HWalkNetwork (ClothReview)
- (NSString *)appearanceForSeed:(NSNumber *)seed;
- (NSUInteger)clothVariantForSeed:(NSNumber *)seed;
@end
@interface HWalkAgenda (ClothReview)
@property(nonatomic,readonly) NSInteger goal;
@end
static uint32_t Word(const uint8_t **p){uint32_t v;memcpy(&v,*p,4);*p+=4;return CFSwapInt32LittleToHost(v);}
static uint64_t Add(uint64_t hash,uint64_t v){for(int i=0;i<8;i++){hash^=(v>>(8*i))&255;hash*=1099511628211ULL;}return hash;}
static uint64_t TextHash(uint64_t hash,NSString *s){const unsigned char *p=(const unsigned char*)s.UTF8String;while(*p){hash^=*p++;hash*=1099511628211ULL;}return hash;}
static uint32_t Mix(uint32_t x){x^=x>>16;x*=0x7feb352du;x^=x>>15;x*=0x846ca68bu;return x^(x>>16);}
static uint32_t Origin(simd_float2 p){uint32_t x=(uint32_t)(int64_t)llround((double)p.x*1000),z=(uint32_t)(int64_t)llround((double)p.y*1000);return Mix(x^Mix(z^0x9e3779b9u));}
static NSUInteger Cloth(HPerson *p){return [p respondsToSelector:NSSelectorFromString(@"clothVariant")]?[[p valueForKey:@"clothVariant"] unsignedIntegerValue]:0;}
static NSData *Raw(LCCityMap *city){NSDictionary *g=city.pedestrianNetwork;NSData *encoded=[[NSData alloc]initWithBase64EncodedString:g[@"packed"] options:0];NSData *raw=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(raw.length>16);return raw;}
static HWalkNetwork *Cold(LCCityMap *city,BOOL control){
    NSDictionary *packed=city.pedestrianNetwork;NSData *raw=Raw(city);const uint8_t *p=(const uint8_t*)raw.bytes+4;uint32_t n=Word(&p);p+=8;HCheck(raw.length>=16ull+8ull*n);
    HWalkNetwork *a=[[HWalkNetwork alloc]initWithData:packed city:city],*b=[[HWalkNetwork alloc]initWithData:packed city:city];HCheck(a&&b&&a.logicalCount==b.logicalCount);
    if(control){HCheck(![a respondsToSelector:@selector(appearanceForSeed:)]);printf("STOCK inherited first-admission cast, %lu ordinary logical residents\n",(unsigned long)a.logicalCount);return nil;}
    HCheck([a respondsToSelector:@selector(appearanceForSeed:)]&&[a respondsToSelector:@selector(clothVariantForSeed:)]&&packed[@"clothColors"]);
    NSDictionary *spec=packed[@"clothColors"];NSData *bits=[[NSData alloc]initWithBase64EncodedString:spec[@"packed"] options:0];HCheck(bits.length==(a.logicalCount+3)/4);
    NSMutableDictionary *choices=[NSMutableDictionary dictionary];NSArray *cast=HCivilianCast();uint64_t digest=1469598103934665603ULL;NSUInteger index=0;
    for(uint32_t i=0;i<n;++i){
        NSString *appearance=[a appearanceForSeed:@(i)];if(!appearance)continue;
        simd_float2 xy;memcpy(&xy,p+8ull*i,8);
        NSString *expected=cast[Mix([packed[@"randomIdentity"] isEqual:@"spatial-mm-v1"]?Origin(xy):i)%cast.count];
        NSUInteger v=[a clothVariantForSeed:@(i)],q=(((const uint8_t*)bits.bytes)[index/4]>>(2*(index%4)))&3u;
        HCheck([expected isEqual:appearance]&&v==q);++index;
        choices[@(i)]=@[appearance,@(v)];digest=Add(digest,i);digest=Add(digest,[cast indexOfObject:appearance]);digest=Add(digest,v);
    }
    HCheck(index==a.logicalCount&&choices.count==a.logicalCount);
    for(uint32_t j=n;j>0;--j){NSNumber *key=@(j-1);NSString *look=[b appearanceForSeed:key];NSArray *row=choices[key];HCheck((!look&&!row)||([look isEqual:row[0]]&&[b clothVariantForSeed:key]==[row[1] unsignedIntegerValue]));}
    // Corrupt decorative metadata can never erase routes or change source base.
    NSMutableDictionary *bad=[packed mutableCopy],*table=[spec mutableCopy];table[@"seedLayout"]=@([table[@"seedLayout"] unsignedIntValue]^1);bad[@"clothColors"]=table;
    HWalkNetwork *fallback=[[HWalkNetwork alloc]initWithData:bad city:city];HCheck(fallback&&fallback.logicalCount==a.logicalCount);
    for(NSNumber *seed in choices){
        NSArray *row=choices[seed];HCheck([[fallback appearanceForSeed:seed] isEqual:row[0]]);
        simd_float2 xy;memcpy(&xy,p+8ull*seed.unsignedIntegerValue,8);
        NSUInteger expected=Mix(([packed[@"randomIdentity"] isEqual:@"spatial-mm-v1"]?Origin(xy):seed.unsignedIntValue)^0xc6ef3720u)&3u;
        HCheck([fallback clothVariantForSeed:seed]==expected);
    }
    printf("COLD %lu exact canonical bases + 2-bit colorway, independent reverse lookup/stale fallback PASS %016llx\n",(unsigned long)choices.count,(unsigned long long)digest);return a;
}
static simd_float2 Nearest(LCCityMap *city,simd_float2 aim){
    NSData *raw=Raw(city);const uint8_t *p=(const uint8_t*)raw.bytes+4;uint32_t n=Word(&p);p+=8;float best=INFINITY;simd_float2 result={0};
    for(uint32_t i=0;i<n;++i){simd_float2 q;memcpy(&q,p+8ull*i,8);float d=simd_distance_squared(q,aim);if(d>=best||[city blocks:q radius:.38f altitude:[city surface:q from:nil] travelHeight:nil])continue;best=d;result=q;}
    HCheck(isfinite(best));return result;
}
static void Save(SCNRenderer *renderer,NSURL *file,float time,CGSize size){
    renderer.sceneTime=time;[renderer updateAtTime:time];NSImage *image=[renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeNone];
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];HCheck(png.length&&[png writeToURL:file atomically:YES]);
}
static NSUInteger VisibleMaterialProof(HRenderer *view,HWorld *world,BOOL control){
    NSUInteger shown=0;for(HPerson *p in world.npcs){
        if(p.activity!=HActivityOnFoot||!p.agenda||p.agenda.seed<0)continue;
        SCNNode *actor=[view.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:p.identifier] recursively:YES];
        if(!actor||actor.hidden)continue;
        __block SCNMaterial *material=nil;[actor enumerateChildNodesUsingBlock:^(SCNNode *n,BOOL *stop){if(n.skinner){material=(n.skinner.baseGeometry?:n.geometry).firstMaterial;*stop=YES;}}];HCheck(material);
        BOOL dyed=[material.shaderModifiers[SCNShaderModifierEntryPointSurface] containsString:@"dyeMask"];
        HCheck(dyed==(!control&&Cloth(p)>0));++shown;
    }return shown;
}
static void Observe(NSString *site,simd_float2 stance,simd_float2 target,HWalkNetwork *cold,NSURL *output,BOOL control,BOOL fresh,BOOL grid,BOOL photo){
    HWorld *world=nil;
    // The historical gates reproduce their exact native HTestWorld source.
    // New fixed prospective sectors use the ordinary packaged HSession,
    // with all current city population, services and vehicle behaviour.
    __attribute__((objc_precise_lifetime)) HSession *session=nil;SCNScene *scene=nil;
    if(fresh){
        FSSetGame(@"HarborDistrict");NSURL *map=HTestMapDirectory();scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
        WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
        session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
        world=[session valueForKey:@"_game"];HCheck(session&&world&&[world.serviceResponseReview[@"enabled"] boolValue]);
    }else world=HTestWorld();
    HCheck(world&&world.ambientPopulationEnabled);world.checkpointingEnabled=NO;
    LCCityMap *city=(LCCityMap*)world.city;HCheck(![city blocks:stance radius:.38f altitude:[city surface:stance from:nil] travelHeight:nil]);
    [world.player enter:HActivityOnFoot vehicle:nil at:stance];world.cameraYaw=HBearing(target-stance);
    HRenderer *view=nil;SCNRenderer *renderer=nil;if(photo){view=HTestRenderer(world);renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];HCheck(renderer.device);renderer.scene=view.scene;renderer.pointOfView=view.camera;renderer.playing=YES;}
    NSMutableDictionary *identities=[NSMutableDictionary dictionary];NSSet *previous=[NSSet set];NSMutableSet *revisited=[NSMutableSet set],*benchIDs=[NSMutableSet set];
    uint64_t pairs[4]={},same[4]={},baseSame[4]={},motion=1469598103934665603ULL,extended=1469598103934665603ULL,vehicles=1469598103934665603ULL;
    uint64_t personSamples=0,gaitSamples[3]={},benchSamples=0,carSamples=0;NSUInteger maxActive=0,shown=0;
    float radii[]={6,9,16,24};float radius=grid?130:60;int seconds=grid?90:180,interval=grid?90:30,sampleCount=0;CGSize size=CGSizeMake(960,540);
    for(int tick=1;tick<=seconds*60;++tick) @autoreleasepool {
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        if(tick%interval&&(grid||tick!=5832))continue;++sampleCount;
        NSMutableArray<HPerson*> *active=[NSMutableArray array];NSMutableSet *seen=[NSMutableSet set];
        for(HPerson *p in world.npcs){
            if(p.activity!=HActivityOnFoot||!p.agenda||p.agenda.seed<0)continue;
            NSUInteger v=Cloth(p);HCheck(v<4);if(cold)HCheck([p.appearance isEqual:[cold appearanceForSeed:@(p.agenda.seed)]]&&v==[cold clothVariantForSeed:@(p.agenda.seed)]);
            NSArray *look=@[p.appearance,@(v)];NSArray *prior=identities[p.identifier];if(prior){HCheck([prior isEqual:look]);if(![previous containsObject:p.identifier])[revisited addObject:p.identifier];}identities[p.identifier]=look;[seen addObject:p.identifier];
            motion=Add(motion,p.agenda.seed);motion=Add(motion,(int64_t)lroundf(p.position.x*1000));motion=Add(motion,(int64_t)lroundf(p.position.y*1000));
            motion=Add(motion,p.agenda.goal);motion=Add(motion,p.agenda.destination);motion=Add(motion,p.agenda.completedTrips);motion=Add(motion,p.patrol.next);motion=Add(motion,(int64_t)lroundf(p.speed*1000));
            extended=Add(extended,p.agenda.seed);extended=Add(extended,(int64_t)lroundf(p.yaw*10000));extended=Add(extended,p.gait);extended=Add(extended,p.patrol.waiting);extended=Add(extended,p.benchProgress?(int64_t)lroundf(p.benchProgress.floatValue*10000)+1:0);
            HCheck(p.gait>=0&&p.gait<3);++gaitSamples[p.gait];++personSamples;
            if(p.benchProgress){++benchSamples;[benchIDs addObject:p.identifier];}
            if(simd_distance(p.position,stance)<radius)[active addObject:p];
        }
        previous=seen.copy;maxActive=MAX(maxActive,active.count);
        for(HCar *c in world.cars){vehicles=TextHash(vehicles,c.identifier);vehicles=Add(vehicles,(int64_t)lroundf(c.position.x*1000));vehicles=Add(vehicles,(int64_t)lroundf(c.position.y*1000));vehicles=Add(vehicles,(int64_t)lroundf(c.speed*1000));++carSamples;}
        for(NSUInteger i=0;i<active.count;++i)for(NSUInteger j=i+1;j<active.count;++j){
            HPerson *a=active[i],*b=active[j];float d=simd_distance(a.position,b.position);BOOL eq=[a.appearance isEqual:b.appearance];BOOL visual=eq&&(Cloth(a)==Cloth(b));
            for(int r=0;r<4;++r)if(d<radii[r]){++pairs[r];baseSame[r]+=eq;same[r]+=visual;}
        }
        if(view)[view updateWorld:world dt:(tick==5832?.2f:tick==5850?.3f:.5f) viewport:size];
        if(renderer&&tick==5832){
            Save(renderer,[output URLByAppendingPathComponent:[site stringByAppendingString:@"-97.png"]],world.elapsed,size);
            shown=VisibleMaterialProof(view,world,control);
        }
    }
    HCheck(identities.count>0);
    NSDictionary *result=@{@"site":site,@"control":@(control),@"seconds":@(seconds),@"radius":@(radius),@"interval":@(interval),@"sampleCount":@(sampleCount),@"stance":@[@(stance.x),@(stance.y)],@"identities":identities,
       @"motion":[NSString stringWithFormat:@"%016llx",(unsigned long long)motion],@"extended":[NSString stringWithFormat:@"%016llx",(unsigned long long)extended],
       @"vehicles":[NSString stringWithFormat:@"%016llx",(unsigned long long)vehicles],@"personSamples":@(personSamples),@"carSamples":@(carSamples),@"gaitSamples":@[@(gaitSamples[0]),@(gaitSamples[1]),@(gaitSamples[2])],
       @"pairs":@[@(pairs[0]),@(pairs[1]),@(pairs[2]),@(pairs[3])],@"baseSame":@[@(baseSame[0]),@(baseSame[1]),@(baseSame[2]),@(baseSame[3])],@"same":@[@(same[0]),@(same[1]),@(same[2]),@(same[3])],
       @"benchSamples":@(benchSamples),@"benchIDs":[benchIDs.allObjects sortedArrayUsingSelector:@selector(compare:)],@"revisited":[revisited.allObjects sortedArrayUsingSelector:@selector(compare:)],@"maxActive":@(maxActive),@"materialShown":@(shown)};
    NSData *data=[NSJSONSerialization dataWithJSONObject:result options:NSJSONWritingSortedKeys error:nil];HCheck(data&&[data writeToURL:[output URLByAppendingPathComponent:[site stringByAppendingString:@".json"]] atomically:YES]);
    printf("CLOTH LIVE %s %s residents=%lu samples=%d pairs6/9=%llu/%llu visual6/9=%llu/%llu bench=%llu revisit=%lu shown=%lu motion=%016llx\n",
       site.UTF8String,control?"stock":"canonical",(unsigned long)identities.count,sampleCount,(unsigned long long)pairs[0],(unsigned long long)pairs[1],(unsigned long long)same[0],(unsigned long long)same[1],(unsigned long long)benchSamples,(unsigned long)revisited.count,(unsigned long)shown,(unsigned long long)motion);fflush(stdout);
}
int main(int argc,const char *argv[]){@autoreleasepool{
    HCheck(argc>=4);BOOL control=!strcmp(argv[3],"--control");BOOL candidate=!strcmp(argv[3],"--candidate");HCheck(control||candidate);
    NSInteger k=atoi(argv[2]);HCheck(k>=0&&k<82);NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
    LCCityMap *city=HTestCity();HWalkNetwork *cold=Cold(city,control);simd_float2 stance,target;NSString *site;BOOL fresh=k>=74,grid=k>=10&&k<74;
    if(k==0){site=@"yard-01";stance=LC2(-778.35f,660.513f);target=LC2(-801,665.03f);}
    else if(k==1){site=@"downtown";stance=HTestSurvey().spawn;target=stance+LC2(20,0);}
    else if(k==2){site=@"north-headland";stance=LC2(878,-207);target=LC2(906,-193);}
    else if(k==3){site=@"old-town";stance=LC2(-465,75.727f);target=LC2(-445,75.727f);}
    else if(k<10){int a=(int)k-4;site=[NSString stringWithFormat:@"hold-%d-%d",a%3,a/3];stance=Nearest(city,LC2(-650+650*(a%3),-480+960*(a/3)));target=stance+LC2(20,0);}
    else if(grid){int a=(int)k-10,x=a%8,z=a/8;site=[NSString stringWithFormat:@"survey-%02d-%02d",x,z];stance=Nearest(city,LC2(-859+239*x,-829+233*z));target=stance+LC2(20,0);}
    else{
        // Predeclared fresh 4x2 rotated regular geometry probes; never based
        // on a cast outcome or training/archived actor/shot. Native nearest
        // legal footway bounds the observer, not residents or their paths.
        int a=(int)k-74;float x=-720+480*(a%4),z=-350+700*(a/4),r=(float)M_PI*13/180;
        simd_float2 aim={cosf(r)*x-sinf(r)*z+47,sinf(r)*x+cosf(r)*z-23};
        site=[NSString stringWithFormat:@"fresh-%02d",a];stance=Nearest(city,aim);target=stance+LC2(20,0);
    }
    BOOL photo=(k==0||k==1||fresh);Observe(site,stance,target,cold,output,control,fresh,grid,photo);return 0;
}}
