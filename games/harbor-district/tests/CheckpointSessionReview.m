#import "Checks.h"
#import "Common.h"
@interface HWalkAgenda (PassiveFootTraffic)
@property(nonatomic,readonly) NSInteger goal,current,lastNode,work,home,retreat;
@property(nonatomic,readonly) BOOL visiting,dwelling;
@property(nonatomic,readonly) float blockedAge;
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
  }
  if(tick%600==0){for(HCar *c in w.cars)if([c.identifier isEqual:@"bus-1-1"]){printf("B\t%d\t%.3f\t%.3f\t%.3f\t%ld\t%.3f\n",tick,c.position.x,c.position.y,c.speed,(long)c.bus.next,c.bus.opening);break;}}
 }
 printf("END real=460 steps=27600 initial-roster=%.3f,%.3f\n",w.player.position.x,w.player.position.y);return 0;
}}