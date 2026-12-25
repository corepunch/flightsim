#import <AppKit/AppKit.h>
#import <SceneKit/SceneKit.h>
#import <Metal/Metal.h>
#import <mach/mach.h>
#import <malloc/malloc.h>
#import "SkeletalLocalCharacterPack.h"
#define CHECK(x) do {if(!(x)){fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1);}}while(0)
static NSHashTable *Inputs;
void ObserveSkinRecord(NSData *d){[Inputs addObject:d];}
static NSDictionary *Stats(void){malloc_statistics_t s={0};malloc_zone_statistics(NULL,&s);task_vm_info_data_t vm={0};mach_msg_type_number_t n=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&n)==KERN_SUCCESS);
 return @{@"liveMalloc":@(s.size_in_use),@"liveBlocks":@(s.blocks_in_use),@"footprint":@(vm.phys_footprint)};}
int main(int argc,char**argv){@autoreleasepool{
 CHECK(argc==4);
 NSString*arm=@(argv[1]),*folder=@(argv[2]);NSURL*directory=[NSURL fileURLWithPath:folder isDirectory:YES];
 NSDictionary*totals=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"totals.json"]] options:0 error:NULL];
 NSURL*url=[directory URLByAppendingPathComponent:[arm stringByAppendingPathExtension:@"json"]];
 Inputs=[NSHashTable hashTableWithOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsWeakMemory];
 // Warm both display frameworks before initial census in every fresh process.
 SCNScene*scene=SCNScene.scene;id<MTLDevice>dev=MTLCreateSystemDefaultDevice();CHECK(dev&&scene);
 NSMutableDictionary*report=[NSMutableDictionary new];report[@"before"]=Stats();BOOL exact=[arm isEqual:@"source"];
 @autoreleasepool{
   SkeletalLocalPack *pack;@autoreleasepool{pack=[[SkeletalLocalPack alloc]initWithURL:url];CHECK(pack);}
   CHECK(pack.comparisonOnly==exact&&pack.appearanceKeys.count==37);CHECK(pack.retainedSkinInfluenceBytes==[totals[exact?@"sourceBytes":@"compactBytes"] unsignedLongLongValue]);
   report[@"sharedInfluenceBytes"]=@(pack.retainedSkinInfluenceBytes);report[@"originalModelRecordObjectsAlive"]=@(Inputs.allObjects.count);
   // All real source plist/autorelease parsers have drained, and no mesh
   // inspection or image readback is retaining the measured native sources.
   report[@"mounted"]=Stats();
   NSMutableArray *actors=[NSMutableArray new];
   for(NSString*k in pack.appearanceKeys)@autoreleasepool{
      CHECK([pack validateAppearance:k family:@"fixture" requiredClips:@[]]);SkeletalLocalCharacter*a=[pack characterForAppearance:k variant:0 identity:k targetHeight:1.8];
      SkeletalMotionRequest walk={@"walk",SkeletalMotionClockDistance,0,YES,NO,0,.7f};CHECK(a.node && [a applyRequest:walk deltaTime:1./60.]);
      [scene.rootNode addChildNode:a.node];[actors addObject:a];
   }
   CHECK(actors.count==37);report[@"actors"]=Stats();for(SkeletalLocalCharacter*a in actors)[a.node removeFromParentNode];
   [SCNTransaction flush];
 }
 report[@"after"]=Stats();report[@"originalRecordsAfterRelease"]=@(Inputs.allObjects.count);
 NSData*d=[NSJSONSerialization dataWithJSONObject:report options:NSJSONWritingSortedKeys error:NULL];CHECK([d writeToFile:@(argv[3]) atomically:YES]);
 printf("%s %s\n",argv[1],[[NSString alloc]initWithData:d encoding:NSUTF8StringEncoding].UTF8String); return 0;
}}
