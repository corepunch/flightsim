// Observe signage on the original HWorld and production city renderer. Cameras
// only; do not move a single resident, coach, fixture, parking bay or door.
#import "Checks.h"
#import <Metal/Metal.h>
static void StreetShot(HWorld *w,HRenderer *v,SCNRenderer *r,LCFixture *f,int side,NSURL *out,NSString *name) {
    BOOL pole=f.kind==LCFixtureStop;float yaw=f.yaw;
    simd_float2 front=(simd_float2){sinf(yaw),cosf(yaw)}*side,t={front.y,-front.x};
    simd_float3 target=f.position+(simd_float3){0,pole?2.19f:2.22f,0},eye={0};BOOL found=NO;
    for(int j=0;j<4&&!found;j++)for(int k=0;k<5&&!found;k++){
        float steps[]={0,.45f,-.45f,.85f,-.85f};simd_float2 p=target.xz+front*(2.45f+j*.52f)+t*steps[k];NSNumber *y=[w.city groundSurfaceAt:p];
        if(!y||fabsf(y.floatValue-f.position.y)>.45f||[w.city blocks:p radius:.14 altitude:y.floatValue+1.65f travelHeight:y])continue;
        simd_float3 pos={p.x,y.floatValue+1.65f,p.y};BOOL clear=YES;
        for(int i=1;i<=14&&clear;i++){simd_float3 q=simd_mix(pos,target,(float)i/17);NSNumber *base=[w.city groundSurfaceAt:q.xz];
            if(!base||[w.city blocks:q.xz radius:.09 altitude:q.y travelHeight:base])clear=NO;
            for(HCar *c in w.cars)if([c bodyDistanceTo:q.xz]<.15){clear=NO;break;}}
        if(clear){eye=pos;found=YES;}
    }HCheck(found);
    CGSize sz=CGSizeMake(960,640);SCNNode *orientation=SCNNode.node;orientation.simdPosition=eye;
    [orientation simdLookAt:target up:(simd_float3){0,1,0} localFront:(simd_float3){0,0,-1}];
    simd_float4x4 pose=orientation.simdTransform;v.camera.camera.fieldOfView=36;
    for(int i=0;i<36;i++)@autoreleasepool{[v updateWorld:w dt:1.f/30 viewport:sz cameraPose:&pose];[SCNTransaction flush];[NSThread sleepForTimeInterval:.009];}
    NSImage *im=[r snapshotAtTime:w.elapsed+.01 withSize:sz antialiasingMode:SCNAntialiasingModeMultisampling4X];
    NSBitmapImageRep *rep=[[NSBitmapImageRep alloc] initWithData:im.TIFFRepresentation];NSData *jpg=[rep representationUsingType:NSBitmapImageFileTypeJPEG properties:@{NSImageCompressionFactor:@.85}];
    HCheck(jpg.length&&jpg.length<512*1024&&[jpg writeToURL:[out URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"jpg"]] atomically:YES]);
    printf("ACTUAL curb %s: fixture %.3f,%.3f designation %s eye %.2f,%.2f altitude %.2f\n",name.UTF8String,f.position.x,f.position.z,f.transitLabel.UTF8String?:"BUS (unserved)",eye.x,eye.z,eye.y);
}
int main(int argc,char **argv){@autoreleasepool{
    if(argc!=3)return 2;NSError *e=nil;NSURL *out=[NSURL fileURLWithPath:@(argv[2]) isDirectory:YES];HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:&e]);
    HWorld *w=[[HWorld alloc]initWithDirectory:[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES] content:nil error:&e];HCheck(w&&[w.city isKindOfClass:LCCityMap.class]);
    LCCityMap *city=(LCCityMap *)w.city;NSMutableSet *observed=[NSMutableSet set];NSUInteger serviceReferences=0,poles=0,underCanopies=0,unserved=0,unservedShelters=0;
    LCFixture *shared=nil,*shelter=nil,*plain=nil;
    for(LCFixture *f in city.fixtures){
        if(f.kind!=LCFixtureStop&&f.kind!=LCFixtureShelter){HCheck(!f.transitLabel);continue;}
        if(f.kind==LCFixtureStop){
            NSMutableSet *expected=[NSMutableSet set];
            for(NSDictionary *line in city.busServices)for(NSArray *a in line[@"stops"]){simd_float2 p;HCheck(LCJSONPoint(a,&p));
                if(simd_distance(p,f.position.xz)<.001f)[expected addObject:LCCityServiceNumber(line[@"id"])];}
            NSString *exact=[[[expected allObjects] sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@"/"];
            HCheck([(f.transitLabel?:@"") isEqual:exact]);serviceReferences+=expected.count;
            if(expected.count){poles++;[observed unionSet:expected];if(expected.count>1){HCheck(!shared);shared=f;}}
            else {unserved++;if(!plain)plain=f;}
        }else if(f.transitLabel){++underCanopies;if(!shelter)shelter=f;}else ++unservedShelters;
    }
    HCheck(poles==19&&observed.count==3&&serviceReferences==20&&underCanopies==6&&unserved==13&&unservedShelters==18&&shared&&shelter&&plain);
    HCheck([shared.transitLabel isEqual:@"02/03"]);
    HRenderer *v=HTestRenderer(w);id<MTLDevice> gpu=MTLCreateSystemDefaultDevice();HCheck(gpu&&v);
    SCNRenderer *r=[SCNRenderer rendererWithDevice:gpu options:nil];r.scene=v.scene;r.pointOfView=v.camera;r.playing=YES;
    StreetShot(w,v,r,shared,1,out,@"shared-02-03-front");StreetShot(w,v,r,shared,-1,out,@"shared-02-03-reverse");
    StreetShot(w,v,r,shelter,1,out,@"served-shelter");StreetShot(w,v,r,plain,1,out,@"unserved-pictogram");
    printf("PASS physical signage: 20/20 service entries, 19 served poles, 6 actual paired shelters, 13 generic poles, 18 unserved shelters blank; shared 02/03 sampled both faces\n");return 0;
}}
