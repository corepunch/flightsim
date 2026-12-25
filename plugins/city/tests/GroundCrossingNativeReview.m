#import "Review.h"
// Read-only over the real packaged terrain, fixtures, solids, lane geometry
// and source certificates. Deliberately never starts a world tick, population,
// input, renderer, or traffic controller; diagnostic failures are NOT waived.
int main(int argc,char **argv){
 @autoreleasepool {
    if(argc!=2)return 2;
    NSError *error=nil;
    HWorld *world=[[HWorld alloc]initWithDirectory:[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES]
        content:nil deferTraffic:YES error:&error];
    if(!world){NSLog(@"Native diagnostic cannot load original city: %@",error);return 2;}
    NSUInteger ground=0,deck=0;BOOL observed=NO;
    for(LCLocalZebraCrossing *cross in world.city.localYieldCrossings){
        if(cross.ground){++ground;if(cross.walk==3117)for(LCLocalZebraApproach *a in cross.approaches)if(a.flow==16)observed=YES;}
        else ++deck;
    }
    printf("GROUND_CERT_NATIVE_RECEIPT acceptedGround=%lu deck=%lu observedFlow16=%d; no gameplay or shipping acceptance\n",(unsigned long)ground,(unsigned long)deck,observed);fflush(stdout);
    return ground>0&&deck==1?0:1;
 }
}
