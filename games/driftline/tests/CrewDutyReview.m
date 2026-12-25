// Native fixture for the actual game hull, duty graph, role roster and runtime
// locomotion importer. Invoke from a staged isolated Driftline .app with the
// selected candidate's exact final compiled BSPs, sidecars and crew pack.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "Skeletal.h"
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <CommonCrypto/CommonDigest.h>
#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1); } }while(0)
@interface DWorld (CrewReviewOnly)
- (void)enterInterior:(NSString *)name spawn:(NSString *)spawn;
@end
static NSURL *noRealSave(id self,SEL sel) {
  static NSURL *url;static dispatch_once_t once;dispatch_once(&once,^{url=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString]];});return url;
}
static float hdist(simd_float3 a,simd_float3 b){return hypotf(a.x-b.x,a.z-b.z);}
// Real authored player from DWorld, not a synthetic stand-in. Verify that
// the selected pack and node-owned playback release, and that reopening
// preserves the identical source sample. Keep the second library for the
// existing all-six-interior motion review.
static DPeople *CheckPeopleLifetime(DWorld *world) {
  BOOL local=DPeople.localPackRequested;
  __weak DPeople *priorLibrary=nil;
  __weak id priorPack=nil,priorNode=nil,priorMaterial=nil;
  NSDictionary *before=nil;
  @autoreleasepool {
    __attribute__((objc_precise_lifetime)) DPeople *library=[DPeople new];CHECK([library runtimeReady]);priorLibrary=library;
    if(local){priorPack=[library valueForKey:@"localPack"];CHECK(priorPack);}
    SCNNode *node=[library nodeForPerson:world.player];CHECK(node);priorNode=node;
    if(local){priorMaterial=[DPeople externalMaterialsForNode:node].firstObject;CHECK(priorMaterial);}
    CHECK([DPeople pose:node person:world.player visible:YES interiorRevision:world.interiorRevision dt:.125f]);
    before=[DPeople animationReceipt:node];CHECK([before[@"provider"] isEqual:local?@"external":@"stock"]);
  }
  @autoreleasepool { [SCNTransaction flush]; }
  CHECK(!priorLibrary&&!priorPack&&!priorNode&&!priorMaterial);
  DPeople *reopened=[DPeople new];CHECK([reopened runtimeReady]);
  @autoreleasepool {
    SCNNode *node=[reopened nodeForPerson:world.player];CHECK(node);
    CHECK([DPeople pose:node person:world.player visible:YES interiorRevision:world.interiorRevision dt:.125f]);
    CHECK([before isEqual:[DPeople animationReceipt:node]]);
  }
  fprintf(stderr,"PASS Driftline %s library, node playback and exact reopening pose\n",local?"owner-local":"stock");
  return reopened;
}
int main(int argc,char **argv){@autoreleasepool{
  BOOL lifetimeOnly=argc==2&&strcmp(argv[1],"--lifetime-only")==0;CHECK(argc==1||lifetimeOnly);
  FSSetGame(@"Driftline"); EngineRegisterPackages(EngineRegistry.shared);
  method_setImplementation(class_getInstanceMethod(DWorld.class,@selector(saveURL)),(IMP)noRealSave);
  NSError *error=nil;DTrade*t=[DTrade loadDefault:&error];CHECK(t);DWorld*w=[[DWorld alloc]initWithTrade:t];CHECK(w);
  DPeople *characters=CheckPeopleLifetime(w);
  if(lifetimeOnly)return 0; // Default still runs every actual authored interior below.
  BOOL local=[DPeople localPackRequested];
  CC_SHA256_CTX worldDigest;CC_SHA256_Init(&worldDigest);
  NSDictionary *all=FSJSON(FSURL(@"maps",@"crew-shifts",@"json"));CHECK([all[@"interiors"] count]==6);
  for(NSString*k in @[@"ship",@"drift",@"freeport",@"helix",@"cinder",@"sluice"]){@autoreleasepool{
    [w enterInterior:k spawn:@"start"];w.activity=DOnFoot;
    CHECK([w.interior isEqualToString:k]);NSArray<DPerson*> *cast=w.crew;NSDictionary*spec=all[@"interiors"][k];CHECK(cast.count==[spec[@"crew"] count]);
    NSMutableArray<SCNNode*> *nodes=[NSMutableArray array],*arms=[NSMutableArray array];
    NSMutableArray<NSArray<SCNMaterial *> *> *materials=[NSMutableArray array];
    float travel[32]={0},peak[32]={0},stepMax[32]={0},minGap=INFINITY;
    simd_float3 before[32];CHECK(cast.count<32);
    NSUInteger movingSamples=0,idleSamples=0;
    for (NSUInteger i=0;i<cast.count;i++) {
      DPerson *p=cast[i];before[i]=p.position;
      SCNNode *n=[characters nodeForPerson:p];CHECK(n);
      NSDictionary *receipt=[DPeople animationReceipt:n];
      CHECK([receipt[@"provider"] isEqual:local?@"external":@"stock"]);
      if (local) {
        NSArray *mats=[DPeople externalMaterialsForNode:n];CHECK(mats.count>0);
        CHECK([receipt[@"worldPose"] isKindOfClass:NSData.class] && [receipt[@"worldPose"] length]>0);
        CHECK([receipt[@"model"] length]>0);
        for (NSArray *other in materials) for (SCNMaterial *m in mats) CHECK(![other containsObject:m]);
        [materials addObject:mats];
      } else {
        SCNNode *arm=[n childNodeWithName:@"Armature" recursively:YES];CHECK(arm);
        __block BOOL bound=NO;
        [n enumerateChildNodesUsingBlock:^(SCNNode *part,BOOL *stop){
          if (part.skinner&&part.skinner.bones.count==22&&part.geometry.firstMaterial.diffuse.contents) bound=YES;
        }];CHECK(bound);
        [arms addObject:arm];
      }
      [nodes addObject:n];
      CHECK([DPeople pose:n person:p visible:YES interiorRevision:w.interiorRevision dt:0]);
    }
    for(int tick=0;tick<3600;tick++){@autoreleasepool{
      // Actual DWorld step, no position/speed/role assignment injection.
      [w step:1.f/30 input:(DInput){0}];
      CHECK(w.activity==DOnFoot && [w.interior isEqualToString:k]);
      for(NSUInteger i=0;i<cast.count;i++){
        DPerson*p=cast[i];float s=hdist(p.position,before[i]);travel[i]+=s;stepMax[i]=fmaxf(stepMax[i],s);peak[i]=fmaxf(peak[i],p.speed);before[i]=p.position;
        CHECK(isfinite(s)&&s<.15f&&fabsf(p.position.y)<6.f);
        float physical[]={p.position.x,p.position.y,p.position.z,p.yaw,p.speed};
        CC_SHA256_Update(&worldDigest,physical,sizeof(physical));
        uint64_t visits=p.dutyVisits;CC_SHA256_Update(&worldDigest,&visits,sizeof(visits));
        SCNNode *n=nodes[i];
        n.simdPosition=p.position;n.simdEulerAngles=(simd_float3){0,p.yaw+(float)M_PI,0};
        CHECK([DPeople pose:n person:p visible:YES interiorRevision:w.interiorRevision dt:1.f/30]);
        // Check the actual common semantic timeline instead of accepting a
        // detached bind pose or a newly loaded body during every action.
        if (tick%15==0) {
          NSDictionary *receipt=[DPeople animationReceipt:n];NSString *semantic=receipt[@"semantic"];
          CHECK(([@[@"idle",@"walk",@"run"] containsObject:semantic]));
          double phase=[receipt[@"phase"] doubleValue];CHECK(isfinite(phase)&&phase>=0&&phase<1);
          CHECK([receipt[@"interiorRevision"] unsignedIntegerValue]==w.interiorRevision && fabs([receipt[@"sampleTravelMetres"] doubleValue]-s)<1e-6);
          if ([semantic isEqual:@"idle"]) idleSamples++;else movingSamples++;
          if (local) {
            CHECK([receipt[@"provider"] isEqual:@"external"] && [receipt[@"visible"] boolValue]);
            CHECK([DPeople externalMaterialsForNode:n]==materials[i]);
            CHECK([receipt[@"worldPose"] length]>0);
            SCNNode *mesh=n.childNodes.firstObject;CHECK(mesh.geometry);
            CHECK([mesh.geometry.materials isEqualToArray:materials[i]]);
          } else CHECK([(SCNNode*)arms[i] animationKeys].count>0);
        }
        for(NSUInteger j=i+1;j<cast.count;j++){if(fabsf(p.position.y-cast[j].position.y)<1.3f) minGap=fminf(minGap,hdist(p.position,cast[j].position));}
      }
    }}
    for(NSUInteger i=0;i<cast.count;i++){
      DPerson*p=cast[i];NSDictionary*row=spec[@"crew"][i];CHECK([p.role isEqualToString:row[@"role"]]);CHECK((!p.uniform&&!row[@"uniform"])||[p.uniform isEqual:row[@"uniform"]]);
      if([row[@"goals"] count]>1){CHECK(p.dutyVisits>=2&&travel[i]>2.f&&peak[i]>.7f);}else{CHECK(p.dutyVisits==1&&travel[i]<.01f);}
      if(row[@"hurryGoal"])CHECK(peak[i]>3.f);
      printf("%s %s | visits=%lu walk/run %.2fm peak %.2fm/s step %.3fm actual duty %s\n",k.UTF8String,p.role.UTF8String,(unsigned long)p.dutyVisits,travel[i],peak[i],stepMax[i],p.dutyRoom.UTF8String);
    }
    CHECK(minGap>.65f && movingSamples>0 && idleSamples>0);printf("PASS %s actual DWorld roster (%s); minimum gap %.3fm; %lu moving / %lu idle source samples\n",k.UTF8String,local?"explicit local":"stock 22-joint",minGap,(unsigned long)movingSamples,(unsigned long)idleSamples);
  }}
  unsigned char digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256_Final(digest,&worldDigest);
  printf("Actual world motion digest ");for(NSUInteger i=0;i<sizeof(digest);i++)printf("%02x",digest[i]);puts("");
  puts("PASS all six actual Driftline DWorld interiors; integrated male/female gait recipes, support, role goals, no re-spawn or teleport.");return 0;
}}
