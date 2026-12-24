// Native fixture for the actual game hull, duty graph, role roster and runtime
// locomotion importer. Invoke from a staged isolated Driftline .app with the
// selected candidate's exact final compiled BSPs, sidecars and crew pack.
#import "../cgame/Driftline.h"
#import "Shared.h"
#import "Skeletal.h"
#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x); exit(1); } }while(0)
@interface DWorld (CrewReviewOnly)
- (void)enterInterior:(NSString *)name spawn:(NSString *)spawn;
@end
static NSURL *noRealSave(id self,SEL sel) {return [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:@"driftline-crew-isolated-no-real-save.json"]];}
static float hdist(simd_float3 a,simd_float3 b){return hypotf(a.x-b.x,a.z-b.z);}
int main(int argc,char **argv){@autoreleasepool{
  FSSetGame(@"Driftline"); EngineRegisterPackages(EngineRegistry.shared);
  method_setImplementation(class_getInstanceMethod(DWorld.class,@selector(saveURL)),(IMP)noRealSave);
  NSError *error=nil;DTrade*t=[DTrade loadDefault:&error];CHECK(t);DWorld*w=[[DWorld alloc]initWithTrade:t];CHECK(w);
  NSDictionary *all=FSJSON(FSURL(@"maps",@"crew-shifts",@"json"));CHECK([all[@"interiors"] count]==6);
  for(NSString*k in @[@"ship",@"drift",@"freeport",@"helix",@"cinder",@"sluice"]){@autoreleasepool{
    [w enterInterior:k spawn:@"start"];w.activity=DOnFoot;
    CHECK([w.interior isEqualToString:k]);NSArray<DPerson*> *cast=w.crew;NSDictionary*spec=all[@"interiors"][k];CHECK(cast.count==[spec[@"crew"] count]);
    NSMutableArray<SCNNode*>*nodes=[NSMutableArray array];NSMutableArray<SCNNode*>*arms=[NSMutableArray array];float travel[32]={0},peak[32]={0},stepMax[32]={0},minGap=INFINITY;simd_float3 before[32];CHECK(cast.count<32);
    for (NSUInteger i=0;i<cast.count;i++) {
      DPerson*p=cast[i];before[i]=p.position;SCNNode*n=[DPeople nodeForAppearance:p.appearance];CHECK(n);SCNNode*arm=[n childNodeWithName:@"Armature" recursively:YES];CHECK(arm);
      __block BOOL bound=NO;[n enumerateChildNodesUsingBlock:^(SCNNode*part,BOOL*stop){ if(part.skinner&&part.skinner.bones.count==22&&part.geometry.firstMaterial.diffuse.contents)bound=YES; }];CHECK(bound);
      [nodes addObject:n];[arms addObject:arm];
    }
    for(int tick=0;tick<3600;tick++){@autoreleasepool{
      // Actual DWorld step, no position/speed/role assignment injection.
      [w step:1.f/30 input:(DInput){0}];
      CHECK(w.activity==DOnFoot && [w.interior isEqualToString:k]);
      for(NSUInteger i=0;i<cast.count;i++){
        DPerson*p=cast[i];float s=hdist(p.position,before[i]);travel[i]+=s;stepMax[i]=fmaxf(stepMax[i],s);peak[i]=fmaxf(peak[i],p.speed);before[i]=p.position;
        CHECK(isfinite(s)&&s<.15f&&fabsf(p.position.y)<6.f);
        SCNNode*n=nodes[i];n.simdPosition=p.position;n.simdEulerAngles=(simd_float3){0,p.yaw+(float)M_PI,0};[DPeople pose:n speed:p.speed dt:1.f/30];
        CHECK([(SCNNode*)arms[i] animationKeys].count>0); // production clip track never absent
        for(NSUInteger j=i+1;j<cast.count;j++){if(fabsf(p.position.y-cast[j].position.y)<1.3f) minGap=fminf(minGap,hdist(p.position,cast[j].position));}
      }
    }}
    for(NSUInteger i=0;i<cast.count;i++){
      DPerson*p=cast[i];NSDictionary*row=spec[@"crew"][i];CHECK([p.role isEqualToString:row[@"role"]]);
      if([row[@"goals"] count]>1){CHECK(p.dutyVisits>=2&&travel[i]>2.f&&peak[i]>.7f);}else{CHECK(p.dutyVisits==1&&travel[i]<.01f);}
      if(row[@"hurryGoal"])CHECK(peak[i]>3.f);
      printf("%s %s | visits=%lu walk/run %.2fm peak %.2fm/s step %.3fm actual duty %s\n",k.UTF8String,p.role.UTF8String,(unsigned long)p.dutyVisits,travel[i],peak[i],stepMax[i],p.dutyRoom.UTF8String);
    }
    CHECK(minGap>.65f);printf("PASS %s actual DWorld roster with 22-bone runtime gait tracks; minimum gap %.3fm\n",k.UTF8String,minGap);
  }}
  puts("PASS all six actual Driftline DWorld interiors; integrated male/female gait recipes, support, role goals, no re-spawn or teleport.");return 0;
}}
