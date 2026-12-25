// Disposable hosted load, parse and document semantics probe. The game-mode arm still runs
// its real unmodified public gameplay witness. The two loader implementations differ only in name validation.
#import "../../../plugins/bsp/render/BSPGeometry.h"
#import <mach/mach.h>
#import <malloc/malloc.h>
#import <sys/resource.h>
#import <libproc.h>
#include <stdint.h>
#include <unistd.h>
static void HQVM(uint64_t *a) {
 task_vm_info_data_t vm={};mach_msg_type_number_t nr=TASK_VM_INFO_COUNT;CHECK(task_info(mach_task_self(),TASK_VM_INFO,(task_info_t)&vm,&nr)==KERN_SUCCESS);
 malloc_statistics_t h={};malloc_zone_statistics(NULL,&h);struct rusage_info_v4 ri={};CHECK(proc_pid_rusage(getpid(),RUSAGE_INFO_V4,(rusage_info_t*)&ri)==0);
 a[0]=vm.phys_footprint;a[1]=ri.ri_lifetime_max_phys_footprint;a[2]=h.size_in_use;a[3]=h.blocks_in_use;a[4]=h.max_size_in_use;
}
static NSArray *HQU64(const uint64_t *a) {return @[@(a[0]),@(a[1]),@(a[2]),@(a[3]),@(a[4])];}
static double HQUSTime(void) { struct rusage u={};CHECK(!getrusage(RUSAGE_SELF,&u));return u.ru_utime.tv_sec+u.ru_stime.tv_sec+(u.ru_utime.tv_usec+u.ru_stime.tv_usec)*1e-6; }
static uint64_t HQHash(uint64_t h,const void*p,size_t n){const uint8_t*b=p;while(n--){h^=*b++;h*=1099511628211ULL;}return h;}
static uint64_t HQStr(uint64_t h,NSString*s){const char*p=s.UTF8String?:"";return HQHash(h,p,strlen(p)+1);}
static NSNumber *HQObjectHash(id img,NSData*data,NSMapTable *cache){
 if(!img&&!data)return @0;
 id object=img?:data;NSNumber *w=[cache objectForKey:object];if(w)return w;
 uint64_t h=14695981039346656037ULL;
 if(data){h=HQHash(h,data.bytes,data.length);}
 else if(CFGetTypeID((__bridge CFTypeRef)img)==CGImageGetTypeID()){
    CGImageRef image=(__bridge CGImageRef)img;NSUInteger a[]={CGImageGetWidth(image),CGImageGetHeight(image),CGImageGetBytesPerRow(image),CGImageGetBitsPerPixel(image)};h=HQHash(h,a,sizeof a);
    CFDataRef bits=CGDataProviderCopyData(CGImageGetDataProvider(image));CHECK(bits);h=HQHash(h,CFDataGetBytePtr(bits),CFDataGetLength(bits));CFRelease(bits);
 }else h=HQStr(h,NSStringFromClass([img class]));
 w=@(h);[cache setObject:w forKey:object];return w;
}
static NSDictionary *HQFingerprint(BSPWorld*world){
 NSMapTable*cache=[NSMapTable mapTableWithKeyOptions:NSPointerFunctionsObjectPointerPersonality|NSPointerFunctionsStrongMemory valueOptions:NSPointerFunctionsStrongMemory];
 __block uint64_t h=14695981039346656037ULL,geo=0,tri=0,streams=0;
 [world.node enumerateHierarchyUsingBlock:^(SCNNode*n,BOOL*stop){
  if(!n.geometry)return;geo++;h=HQStr(h,n.name);SCNGeometry*g=n.geometry;
  for(SCNGeometrySource*gs in g.geometrySources){
   NSUInteger meta[]={gs.vectorCount,gs.componentsPerVector,gs.bytesPerComponent,gs.dataOffset,gs.dataStride,gs.floatComponents,gs.data.length};h=HQHash(h,meta,sizeof meta);h=HQStr(h,gs.semantic);
   uint64_t d=[HQObjectHash(nil,gs.data,cache)unsignedLongLongValue];h=HQHash(h,&d,sizeof d);streams++;
  }
  for(SCNGeometryElement*e in g.geometryElements){NSUInteger meta[]={e.primitiveType,e.primitiveCount,e.bytesPerIndex,e.data.length};h=HQHash(h,meta,sizeof meta);uint64_t d=[HQObjectHash(nil,e.data,cache)unsignedLongLongValue];h=HQHash(h,&d,sizeof d);tri+=e.primitiveCount;}
  for(SCNMaterial*m in g.materials){h=HQStr(h,m.name);uint64_t d=[HQObjectHash(m.multiply.contents,nil,cache)unsignedLongLongValue];h=HQHash(h,&d,sizeof d);}
 }];
 CHECK(geo&&tri&&streams);return @{@"hash":[NSString stringWithFormat:@"%016llx",(unsigned long long)h],@"geometry":@(geo),@"triangles":@(tri),@"streams":@(streams)};
}
static int HQNamesLoad(NSString *file,NSString *output,NSString *omit,BOOL skipDigest) { @autoreleasepool {
 NSData *data=[NSData dataWithContentsOfFile:file options:NSDataReadingMappedIfSafe error:NULL];CHECK(data.length>144);
 uint64_t before[5],hot[5],steady[5];NSMutableArray<NSString*>*order=[NSMutableArray array];
 __attribute__((objc_precise_lifetime)) BSPWorld *world=nil;
 SCNMaterial *neutral=[SCNMaterial material];neutral.lightingModelName=SCNLightingModelConstant;neutral.diffuse.contents=NSColor.whiteColor;
 // NOTE: this is a parser benchmark, not a fully textured shipping RAM claim.
 // Game witness below uses the ordinary DRenderer/asset resolver on the same binary.
 HQVM(before);double t0=CACurrentMediaTime(),cpu=HQUSTime(),elapsed=0;
 @autoreleasepool {
  world=[[BSPWorld alloc]initWithFile:data unitsPerMeter:32 materialFor:^SCNMaterial*(NSString *name,CGSize*pixels){[order addObject:name];*pixels=CGSizeMake(256,256);return [name isEqual:omit]?nil:neutral;}error:NULL];
  cpu=HQUSTime()-cpu;elapsed=CACurrentMediaTime()-t0;HQVM(hot);
 } HQVM(steady);
 CHECK([NSSet setWithArray:order].count==order.count);NSMutableDictionary *res=[@{@"ok":@(world!=nil),@"calls":order,@"elapsedMs":@(elapsed*1000),@"cpuMs":@(cpu*1000),@"before":HQU64(before),@"hot":HQU64(hot),@"retained":HQU64(steady)}mutableCopy];
 if(world&&!skipDigest)res[@"nativeOutput"]=HQFingerprint(world);
 CHECK([[NSJSONSerialization dataWithJSONObject:res options:0 error:nil]writeToFile:output atomically:YES]);
 return 0;
} }
int main(int argc,char **argv){
 if(argc>=4&&!strcmp(argv[1],"--map"))return HQNamesLoad(@(argv[2]),@(argv[3]),argc>4?@(argv[4]):@"",getenv("BSP_NO_HASH")!=NULL);
 return HQNativeGameRoute(argc,argv);
}
