#import "Checks.h"
#import "Common.h"
@interface HWalkAgenda (PassiveFootTraffic)
@property(nonatomic,readonly) NSInteger goal,current,lastNode,work,home,retreat;
@property(nonatomic,readonly) BOOL visiting,dwelling;
@property(nonatomic,readonly) float blockedAge;
@property(nonatomic,readonly) NSDictionary<NSNumber *,id<HSignal>> *gates;
@property(nonatomic,readonly) HPerson *yieldTo;
@end
int main(int argc,char **argv){@autoreleasepool{
 HCheck(argc==2);FSSetGame(@"HarborDistrict");
 NSURL *map=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];SCNScene *scene=SCNScene.scene;SCNNode *cam=SCNNode.node;[scene.rootNode addChildNode:cam];
 WorldScene *presentation=[[WorldScene alloc]initWithParent:scene.rootNode];
 __attribute__((objc_precise_lifetime)) HSession *session=[[HSession alloc]initWithMapDirectory:map scene:scene camera:cam parent:scene.rootNode worldScene:presentation];
 HWorld *w=[session valueForKey:@"game"];HCheck(w.ambientPopulationEnabled);w.checkpointingEnabled=NO;
 [w.player enter:HActivityOnFoot vehicle:nil at:(simd_float2){841,-108.222}];
 // Fixed, unobtrusive observer. The two measured real zebra centerlines and graph
 // endpoints are the same in both map packs; never force an assignment or position.
 for(int tick=0;tick<=460*60;tick++)@autoreleasepool{
  if(tick)[w tick:(HarborInput){0} dt:1.f/60 aspect:16.f/9];
  if(tick%15)continue;
  for(HPerson *p in w.npcs)if(p.activity==HActivityOnFoot&&p.agenda){
   HWalkAgenda *a=p.agenda;simd_float2 v=p.position;int site=fabsf(v.y+140.9f)<3.05f?0:fabsf(v.y+11.1f)<3.05f?1:-1;
   if(v.x<814.95f||v.x>845.05f)site=-1;
   BOOL original=[p.identifier isEqual:@"resident-41280"];if(site<0&&!original)continue;
   printf("P\t%d\t%d\t%s\t%.3f\t%.3f\t%ld\t%ld\t%ld\t%d\t%.3f\t%.2f\t%ld\t%ld\t%ld\n",tick,site,p.identifier.UTF8String,v.x,v.y,(long)a.goal,(long)a.lastNode,(long)a.destination,a.dwelling,p.speed,a.blockedAge,(long)a.retreat,(long)a.home,(long)a.work);
   if(site>=0&&a.retreat>=0&&p.patrol&&a.retreat<(NSInteger)p.patrol.route.count&&a.yieldTo){
      simd_float2 q=HVec(p.patrol.route[a.retreat]);
      printf("Y\t%d\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%s\t%ld\n",tick,site,p.identifier.UTF8String,v.x,v.y,q.x,q.y,a.yieldTo.identifier.UTF8String,(long)a.retreat);
   }
   if(site>=0&&p.patrol&&!a.dwelling&&tick%60==0){
      HPatrol *path=p.patrol;float center=site==0?-140.9f:-11.1f;
      for(NSNumber *k in a.gates){
          NSInteger ix=k.integerValue;if(ix<1||ix>=(NSInteger)path.route.count)continue;
          simd_float2 start=HVec(path.route[ix-1]),next=HVec(path.route[ix]);
          if(fminf(fabsf(start.x-818),fabsf(start.x-842))>1.5f||fabsf(start.y-center)>1.1f||fabsf(next.x-start.x)<.2f||fabsf(next.y-start.y)>.12f)continue;
          if(ix<path.next-18||ix>path.next+18)continue;
          printf("L\t%d\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%ld\t%ld\t%d\n",tick,site,p.identifier.UTF8String,v.x,v.y,start.x,start.y,next.x,next.y,(long)ix,(long)path.next,path.waiting);
      }
   }
   if(site>=0&&p.patrol&&!a.dwelling&&a.blockedAge>.85f&&p.patrol.next<p.patrol.route.count&&tick%60==0){
      HPatrol *path=p.patrol;NSInteger target=a.retreat>=0?a.retreat:path.next;
      simd_float2 aim=HVec(path.route[target]),d=aim-v;float len=simd_length(d);
      simd_float2 q=len>.001?v+d/len*fminf(len,(a.retreat>=0?.85f:path.speed)/60):v;
      HPerson *blocker=nil;float best=.64f*.64f;for(HPerson *o in w.npcs)if(o!=p&&o.activity==HActivityOnFoot){
        float sq=simd_distance_squared(o.position,q);if(sq<best&&sq<simd_distance_squared(o.position,v)+.0001f){best=sq;blocker=o;}
      }
      printf("C\t%d\t%d\t%s\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%.3f\t%ld\t%d\t%d\t%s\t%.3f\n",tick,site,p.identifier.UTF8String,v.x,v.y,aim.x,aim.y,q.x,q.y,(long)a.lastNode,path.waiting,path.crossing?[path.crossing allowsWalkingAt:w.elapsed]:1,blocker?blocker.identifier.UTF8String:"-",sqrtf(best));
   }
  }
  if(tick%600==0){for(HCar *c in w.cars)if([c.identifier isEqual:@"bus-1-1"]){printf("B\t%d\t%.3f\t%.3f\t%.3f\t%ld\t%.3f\n",tick,c.position.x,c.position.y,c.speed,(long)c.bus.next,c.bus.opening);break;}}
 }
 printf("END real=460 steps=27600 initial-roster=%.3f,%.3f\n",w.player.position.x,w.player.position.y);return 0;
}}