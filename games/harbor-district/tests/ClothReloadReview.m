#import "Checks.h"
#import "Common.h"
#import <Metal/Metal.h>
static const CGSize Viewport={1280,720};
static HSession *Open(NSURL *map,NSData *pack,NSURL *directory,SCNScene **sceneOut,SCNNode **cameraOut) {
    SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
    WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
    HSession *s=[[HSession alloc]initWithMapDirectory:map questPack:pack checkpoints:YES checkpointDirectory:directory scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
    HCheck(s);*sceneOut=scene;*cameraOut=cam;return s;
}
static NSDictionary *Collect(HWorld *world,HWalkNetwork *cold,int frames){
    NSMutableDictionary *seen=[NSMutableDictionary dictionary];
    for(int i=0;i<frames;++i)@autoreleasepool{
        [world tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
        if(i%30)continue;
        for(HPerson *p in world.npcs){
            if(!p.agenda||p.agenda.seed<0)continue;
            NSNumber *key=@(p.agenda.seed);
            HCheck([p.appearance isEqual:[cold appearanceForSeed:key]]&&p.clothVariant==[cold clothVariantForSeed:key]);
            NSArray *value=@[p.appearance,@(p.clothVariant)];NSArray *old=seen[p.identifier];HCheck(!old||[old isEqual:value]);seen[p.identifier]=value;
        }
    }
    HCheck(seen.count>0);return seen.copy;
}

static NSSet<NSString*> *CurrentResidentIDs(HWorld *world) {
    NSMutableSet *ids=[NSMutableSet set];
    for(HPerson *p in world.npcs)if(p.activity==HActivityOnFoot&&p.agenda&&p.agenda.seed>=0)[ids addObject:p.identifier];
    return ids.copy;
}
static simd_float2 FarFootway(HWorld *world,simd_float2 spawn) {
    LCCityMap *city=(LCCityMap*)world.city;
    NSData *encoded=[[NSData alloc]initWithBase64EncodedString:city.pedestrianNetwork[@"packed"] options:0];
    NSData *raw=[encoded decompressedDataUsingAlgorithm:NSDataCompressionAlgorithmZlib error:nil];HCheck(raw.length>16);
    const uint8_t *bytes=raw.bytes;uint32_t n=0;memcpy(&n,bytes+4,4);n=CFSwapInt32LittleToHost(n);HCheck(raw.length>=16ull+8ull*n);
    // Farthest actual ground footway from the original player spawn. The
    // observer moves, never the ordinary residents or any selected actor.
    float best=0;simd_float2 target=spawn;
    for(uint32_t i=0;i<n;++i){simd_float2 p;memcpy(&p,bytes+16+8ull*i,8);float d=simd_distance_squared(p,spawn);
        if(d<=best||![city groundSurfaceAt:p]||[city blocks:p radius:.38f altitude:[city surface:p from:nil] travelHeight:nil])continue;
        best=d;target=p;
    }
    HCheck(best>700.f*700.f);return target;
}
int main(int argc,const char *argv[]){@autoreleasepool{
    FSSetGame(@"HarborDistrict");HCheck(MTLCreateSystemDefaultDevice());NSURL *map=HTestMapDirectory();
    HSurvey *survey=[[HSurvey alloc]initWithDirectory:map error:nil];HCheck(survey);simd_float2 spawn=survey.spawn;
    // The existing real checkpoint review's disposable two-step campaign,
    // never the owner's story save. The first step completes through actual
    // HSession startup input and the real checkpoint writer.
    NSData *pack=[NSJSONSerialization dataWithJSONObject:@[
       @{@"id":@"cold-test-start",@"title":@"Opening checkpoint",@"steps":@[@{@"kind":@"arrive",@"objective":@"Reach opening checkpoint",@"zone":@[@(spawn.x),@(spawn.y)],@"radius":@2}]},
       @{@"id":@"cold-test-hidden",@"title":@"Find the car",@"steps":@[@{@"kind":@"drive",@"target":@"parked-192",@"search":@[@-60,@-124.7],@"objective":@"Search the north curb.",@"moved":@"Follow the mark."}]}
    ] options:0 error:nil];
    NSURL *tmp=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES] URLByAppendingPathComponent:[@"HarborClothCheckpoint-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];NSFileManager *files=NSFileManager.defaultManager;
    @try{
        SCNScene *scene=nil;SCNNode *camera=nil;HSession *session=Open(map,pack,tmp,&scene,&camera);HWorld *world=[session valueForKey:@"_game"];
        HCheck(world.missions.missionIndex==0);
        [session tick:1.f/60 input:(HarborInput){0} viewport:Viewport];HCheck(world.missions.missionIndex==1);
        NSArray *saved=[files contentsOfDirectoryAtURL:tmp includingPropertiesForKeys:nil options:0 error:nil];HCheck(saved.count==1);
        NSData *bytes=[NSData dataWithContentsOfURL:saved[0]];HCheck(bytes.length>100);NSDictionary *record=[NSJSONSerialization JSONObjectWithData:bytes options:0 error:nil];NSDictionary *state=record[@"world"];
        // The shipping checkpoint deliberately excludes ambient population;
        // it preserves authored mission contacts/states. No save format edit.
        HCheck([state[@"contacts"] isKindOfClass:NSArray.class]);for(NSDictionary *p in state[@"contacts"])HCheck(![p[@"id"] hasPrefix:@"resident-"]);
        HWalkNetwork *a=[[HWalkNetwork alloc]initWithData:((LCCityMap*)world.city).pedestrianNetwork city:world.city];HCheck(a);float savedTime=world.elapsed;
        NSDictionary *before=Collect(world,a,60*60);
        session=nil;world=nil;scene=nil;camera=nil;
        session=Open(map,pack,tmp,&scene,&camera);world=[session valueForKey:@"_game"];
        HCheck(world.missions.missionIndex==1&&fabsf(world.elapsed-savedTime)<.001f&&[[NSData dataWithContentsOfURL:saved[0]] isEqual:bytes]);
        HWalkNetwork *b=[[HWalkNetwork alloc]initWithData:((LCCityMap*)world.city).pedestrianNetwork city:world.city];HCheck(b);
        NSDictionary *after=Collect(world,b,60*60);
        NSUInteger overlap=0;for(NSString *key in before)if(after[key]){HCheck([before[key] isEqual:after[key]]);++overlap;}
        HCheck(overlap>0&&[[NSData dataWithContentsOfURL:saved[0]] isEqual:bytes]);
        printf("PASS real original HSession checkpoint cold reload: %lu/%lu residents before/after, %lu actual common identities unchanged base+cloth; authored checkpoint bytes preserved, no ambient cast rows serialized.\n",(unsigned long)before.count,(unsigned long)after.count,(unsigned long)overlap);

        // Actual same-session unloading and re-admission, not just a
        // repeated dictionary lookup and not an injected resident.
        world.checkpointingEnabled=NO;
        NSMutableSet *departed=[CurrentResidentIDs(world) mutableCopy];[departed intersectSet:[NSSet setWithArray:after.allKeys]];HCheck(departed.count>0);
        simd_float2 remote=FarFootway(world,spawn);
        [world.player enter:HActivityOnFoot vehicle:nil at:remote];
        Collect(world,b,45*60);
        [departed minusSet:CurrentResidentIDs(world)];
        HCheck(departed.count>0);
        [world.player enter:HActivityOnFoot vehicle:nil at:spawn];
        NSDictionary *returned=Collect(world,b,60*60);NSUInteger sameSession=0;
        for(NSString *identity in departed)if(returned[identity]){
            HCheck(after[identity]&&[returned[identity] isEqual:after[identity]]);++sameSession;
        }
        HCheck(sameSession>0&&[[NSData dataWithContentsOfURL:saved[0]] isEqual:bytes]);
        printf("PASS real same-session observer leave/revisit %.1fm: %lu residents actually left active set, %lu naturally re-admitted with exact original canonical base+cloth; authored save unchanged.\n",
               simd_distance(remote,spawn),(unsigned long)departed.count,(unsigned long)sameSession);
    }@finally{[files removeItemAtURL:tmp error:nil];}
    return 0;
}}
