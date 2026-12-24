// Manual native SceneKit proof of the actual original fitted door families.
// Same HVehicleArt, HCarTracks and HSkinnedPerson as the shipping renderer.
#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

static void Camera(SCNNode *node, simd_float3 eye, simd_float3 center) {
    simd_float3 back=simd_normalize(eye-center);
    simd_float3 right=simd_normalize(simd_cross((simd_float3){0,1,0},back));
    simd_float3 up=simd_cross(back,right);
    simd_float4x4 transform=matrix_identity_float4x4;
    transform.columns[0]=(simd_float4){right.x,right.y,right.z,0};
    transform.columns[1]=(simd_float4){up.x,up.y,up.z,0};
    transform.columns[2]=(simd_float4){back.x,back.y,back.z,0};
    transform.columns[3]=(simd_float4){eye.x,eye.y,eye.z,1};
    node.simdTransform=transform;
}
static void Frame(SCNRenderer *renderer,double now, CGSize size) {
    renderer.sceneTime=0;
    [renderer updateAtTime:now];
    [renderer snapshotAtTime:now withSize:size antialiasingMode:SCNAntialiasingModeNone];
}
static NSArray<NSValue *> *Joints(HSkinnedPerson *actor) {
    NSMutableArray *out=[NSMutableArray array];
    NSArray *names=@[@"Pelvis",@"Spine_1",@"Spine_2",@"Head",@"L_UpperArm",@"L_ForeArm",@"L_Hand",@"L_Finger",@"R_Hand",@"R_Finger",
                     @"L_Thigh",@"L_Calf",@"L_Foot",@"R_Thigh",@"R_Calf",@"R_Foot"];
    for(NSString *name in names) {
        SCNNode *joint=[actor.skeleton childNodeWithName:name recursively:YES];
        HCheck(joint);
        simd_float3 p=joint.presentationNode.simdWorldPosition;
        HCheck(isfinite(p.x)&&isfinite(p.y)&&isfinite(p.z));
        float xyz[]={p.x,p.y,p.z};[out addObject:[NSValue valueWithBytes:&xyz objCType:@encode(float[3])]];
    }
    return out;
}
static float Difference(NSArray<NSValue *> *a,NSArray<NSValue *> *b) {
    HCheck(a.count==b.count);
    float max=0;
    for(NSUInteger i=0;i<a.count;++i) {
        float x[3],y[3];[a[i] getValue:&x size:sizeof(x)];[b[i] getValue:&y size:sizeof(y)];
        max=fmaxf(max,simd_distance((simd_float3){x[0],x[1],x[2]},(simd_float3){y[0],y[1],y[2]}));
    }
    return max;
}

static void Pose(HSkinnedPerson *actor,SCNNode *anchor,HCarModel *model,HCarTracks *track,
                 NSUInteger frame,BOOL exiting,NSString *appearance,HVehicleArt *art,HVehicleMounted *mounted) {
    HCarSide side=track.side;HCarSample s=[track frame:frame];
    float facing=side==HCarSideLeft?M_PI_2:-M_PI_2;
    simd_float4x4 transform=simd_matrix4x4(simd_quaternion(-facing,(simd_float3){0,1,0}));
    float h=HAppearanceHeight(appearance),shift=HVehicleSeatReferenceCushion*(1-h/HVehicleSeatReferenceHeight)*s.seatBlend;
    transform.columns[3]=(simd_float4){s.offset.x,s.lift+shift,s.offset.y,1};
    anchor.simdTransform=transform;
    [art setOpening:side==HCarSideLeft?s.opening:0 forPanel:HVehiclePanelFrontLeft on:mounted];
    [art setOpening:side==HCarSideRight?s.opening:0 forPanel:HVehiclePanelFrontRight on:mounted];
    float t=(float)frame/(track.frameCount-1);
    NSString *take=HVehicleTake(exiting?HCarExitTake(side):HCarEntryTake(side),model.entryProfile);
    [actor apply:nil driverTake:take progress:exiting?1-t:t dt:.2];
}

static void Light(SCNScene *scene,SCNLightType type,NSColor *color,float power,simd_float3 euler) {
    SCNNode *node=SCNNode.node;node.light=SCNLight.light;node.light.type=type;
    node.light.color=color;node.light.intensity=power;node.simdEulerAngles=euler;
    if(type==SCNLightTypeDirectional){node.light.castsShadow=YES;node.light.shadowMapSize=CGSizeMake(1024,1024);node.light.shadowRadius=2;}
    [scene.rootNode addChildNode:node];
}
static void Save(NSImage *image,NSURL *dir,NSString *name) {
    NSData *png=[[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation] representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck([png writeToURL:[dir URLByAppendingPathComponent:name] atomically:NO]);
}
int main(int argc,const char *argv[]) {
    @autoreleasepool {
        if(argc!=2)return 2;
        NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:NULL]);
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(device);
        SCNScene *scene=SCNScene.scene;scene.background.contents=[NSColor colorWithRed:.45 green:.51 blue:.55 alpha:1];
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.playing=YES;
        SCNNode *camera=SCNNode.node;camera.camera=SCNCamera.camera;camera.camera.fieldOfView=42;
        [scene.rootNode addChildNode:camera];renderer.pointOfView=camera;
        Light(scene,SCNLightTypeAmbient,[NSColor colorWithRed:.84 green:.91 blue:1 alpha:1],475,(simd_float3){0,0,0});
        Light(scene,SCNLightTypeDirectional,[NSColor colorWithRed:1 green:.96 blue:.87 alpha:1],950,(simd_float3){-.80,-.65,0});
        SCNFloor *floor=SCNFloor.floor;floor.reflectivity=0;floor.firstMaterial.diffuse.contents=[NSColor colorWithWhite:.44 alpha:1];
        SCNNode *ground=[SCNNode nodeWithGeometry:floor];ground.position=SCNVector3Make(0,-.015,0);[scene.rootNode addChildNode:ground];

        NSError *error=nil;
        NSArray<HCarTracks *> *tracks=[HCarTracks entryTracksWithError:&error];HCheck(tracks.count==2);
        NSArray<HCarModel *> *models=[HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:&error];HCheck(models.count==11);
        HVehicleArtLibrary *library=[HVehicleArtLibrary new];double now=1;
        NSArray *review=@[@"harbor-panel-sedan",@"marlin",@"pico",@"muelle",@"cayo",@"sierra"];
        float maximumReverse=0,maximumSeam=0;int comparisons=0;
        for(HCarModel *model in models) @autoreleasepool {
            HVehicleArt *art=[library required:model];HCheck(art);
            SCNNode *car=SCNNode.node;[scene.rootNode addChildNode:car];
            HVehicleMounted *mounted=[art mountOn:car paint:0x527F8C disc:0 livery:-1 wear:0];
            SCNNode *anchor=SCNNode.node;[scene.rootNode addChildNode:anchor];
            HSkinnedPerson *actor=[HSkinnedPerson make:@"player"];HCheck(actor);
            [anchor addChildNode:actor.node];
            for(HCarTracks *base in tracks) {
                HCarTracks *track=[base fittedTo:model];BOOL left=track.side==HCarSideLeft;
                float sign=left?-1:1;
                simd_float3 target=(simd_float3){sign*.45,.91,model.seat.z-.1};
                Camera(camera,target+(simd_float3){sign*4.2,1.25,1.45},target);
                // Actual original frame; reverse reads the same clip and
                // mirrored sample time, not an independently authored exit.
                for(NSNumber *f in @[@5,@11,@17,@23,@(track.frameCount-1)]) {
                    NSUInteger i=f.unsignedIntegerValue;
                    Pose(actor,anchor,model,track,i,NO,@"player",art,mounted);
                    Frame(renderer,now+=.2,CGSizeMake(32,32));
                    // Let SceneKit publish the seek on the next actual render;
                    // a single presentation frame can be stale during a clip switch.
                    NSArray *f0=Joints(actor);
                    Frame(renderer,now+=.01,CGSizeMake(32,32));
                    NSArray *forward=Joints(actor);
                    float d1=Difference(f0,forward);
                    Pose(actor,anchor,model,track,i,YES,@"player",art,mounted);
                    Frame(renderer,now+=.2,CGSizeMake(32,32));
                    NSArray *r0=Joints(actor);
                    Frame(renderer,now+=.01,CGSizeMake(32,32));
                    float d2=Difference(r0,Joints(actor)),dif=Difference(forward,Joints(actor));
                    if(d1>.003f||d2>.003f||dif>.003f)printf("comparison %s %s %lu: first forward %.6f first reverse %.6f actual diff %.6f\n",model.identifier.UTF8String,left?"left":"right",(unsigned long)i,d1,d2,dif);
                    maximumReverse=fmaxf(maximumReverse,dif);
                    comparisons++;
                    if([review containsObject:model.identifier]) {
                        NSImage *image=[renderer snapshotAtTime:now withSize:CGSizeMake(660,500) antialiasingMode:SCNAntialiasingModeMultisampling4X];
                        Save(image,out,[NSString stringWithFormat:@"%@-%@-%02lu.png",model.identifier,left?@"left":@"right",(unsigned long)i]);
                    }
                }
                // Compare exact final door frame and independently sampled
                // static mounted driver pose after changing the world anchor.
                Pose(actor,anchor,model,track,track.frameCount-1,NO,@"player",art,mounted);
                Frame(renderer,now+=.2,CGSizeMake(32,32));
                NSArray *door=Joints(actor);HCarSample sample=track.seat;
                simd_float4x4 seat=matrix_identity_float4x4;seat.columns[3]=(simd_float4){sample.offset.x,sample.lift,sample.offset.y,1};
                anchor.simdTransform=seat;
                [actor apply:nil driverTake:HVehicleTake(@"seat-driver",model.seatProfile) progress:1 dt:0];
                Frame(renderer,now+=.2,CGSizeMake(32,32));
                maximumSeam=fmaxf(maximumSeam,Difference(door,Joints(actor)));
            }
            printf("%s fitted original entry/exit and seat joins checked\n",model.identifier.UTF8String);
            [anchor removeFromParentNode];[car removeFromParentNode];
        }
        printf("%d native bidirectional comparisons, max entry/reverse %.6fm, seat continuity %.6fm\n",comparisons,maximumReverse,maximumSeam);
        HCheck(maximumReverse<.003f&&maximumSeam<.006f);
        return 0;
    }
}
