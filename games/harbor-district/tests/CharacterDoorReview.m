// Native actual external-model action continuity against every cooked vehicle.
// This is an opt-in studio authoring witness, not a second gameplay renderer.
#import "Checks.h"
#import "Common.h"
#import "../cgame/HCharacterVisual.h"
#import <Metal/Metal.h>
#import <AppKit/AppKit.h>
#include <errno.h>
#include <stdlib.h>

static HCarSample Sample(HCarTracks *track,float frame) {
    NSUInteger lo=MIN((NSUInteger)floorf(frame),track.frameCount-1),hi=MIN(lo+1,track.frameCount-1);
    float t=frame-lo;HCarSample a=[track frame:lo],b=[track frame:hi];
    return (HCarSample){.offset=a.offset+(b.offset-a.offset)*t,.opening=a.opening+(b.opening-a.opening)*t,
        .lift=a.lift+(b.lift-a.lift)*t,.seatBlend=a.seatBlend+(b.seatBlend-a.seatBlend)*t};
}
static void Anchor(SCNNode *node,HCarSample s,HCarSide side,BOOL seated,float height) {
    float facing=side==HCarSideLeft?M_PI_2:-M_PI_2;
    simd_float4x4 M=seated?matrix_identity_float4x4:simd_matrix4x4(simd_quaternion(-facing,(simd_float3){0,1,0}));
    float shift=HVehicleSeatReferenceCushion*(1-height/HVehicleSeatReferenceHeight)*s.seatBlend;
    M.columns[3]=(simd_float4){s.offset.x,s.lift+shift,s.offset.y,1};node.simdTransform=M;
}
static NSData *Positions(SCNNode *node) {
    SCNGeometrySource *source=[node.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
    HCheck(source&&source.floatComponents&&source.componentsPerVector==3&&source.bytesPerComponent==sizeof(float));
    const uint8_t *base=source.data.bytes;NSUInteger stride=source.dataStride;
    simd_float4x4 transform=node.simdWorldTransform;
    NSMutableData *out=[NSMutableData dataWithLength:source.vectorCount*sizeof(simd_float3)];simd_float3 *p=out.mutableBytes;
    for(NSUInteger i=0;i<source.vectorCount;i++){
        float xyz[3];memcpy(xyz,base+source.dataOffset+i*stride,sizeof(xyz));
        p[i]=simd_mul(transform,(simd_float4){xyz[0],xyz[1],xyz[2],1}).xyz;
        HCheck(isfinite(p[i].x)&&isfinite(p[i].y)&&isfinite(p[i].z));
    }
    return out;
}
static float Difference(NSData *a,NSData *b) {
    HCheck(a.length==b.length&&a.length%sizeof(simd_float3)==0);const simd_float3 *p=a.bytes,*q=b.bytes;float max=0;
    for(NSUInteger i=0;i<a.length/sizeof(*p);i++)max=fmaxf(max,simd_distance(p[i],q[i]));return max;
}
static void Camera(SCNNode *cam,simd_float3 eye,simd_float3 target) {
    simd_float3 back=simd_normalize(eye-target),right=simd_normalize(simd_cross((simd_float3){0,1,0},back)),up=simd_cross(back,right);
    cam.simdTransform=(simd_float4x4){.columns={{right.x,right.y,right.z,0},{up.x,up.y,up.z,0},{back.x,back.y,back.z,0},{eye.x,eye.y,eye.z,1}}};
}
static void Light(SCNScene *scene,SCNLightType type,float intensity,simd_float3 angles) {
    SCNNode *n=SCNNode.node;n.light=SCNLight.light;n.light.type=type;n.light.intensity=intensity;n.simdEulerAngles=angles;[scene.rootNode addChildNode:n];
}
static void Save(SCNRenderer *r,NSURL *out,NSString *name,double time) {
    NSImage *image=[r snapshotAtTime:time withSize:CGSizeMake(860,640) antialiasingMode:SCNAntialiasingModeMultisampling2X];
    NSData *png=[[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation]representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck(png.length>1000&&[png writeToURL:[out URLByAppendingPathComponent:name] atomically:YES]);
}
int main(int argc,char **argv){@autoreleasepool{
    HCheck(argc==2||argc==4||argc==5);[NSApplication sharedApplication];FSSetGame(@"HarborDistrict");NSError *error=nil;HCharacterVisualLibrary *characters=[[HCharacterVisualLibrary alloc]initWithError:&error];HCheck(characters);
    // The default remains the real player. An explicit actual cast recipe
    // and variant exercises the same provider/clock/vehicle track for an
    // assigned resident; never manufacture a separate test-only model.
    NSString *appearance=argc>=4?@(argv[2]):@"player";
    BOOL player=[appearance isEqual:@"player"];
    HCheck(player||[HCivilianCast() containsObject:appearance]);
    NSUInteger variant=0;
    if(argc>=4){char *end=NULL;errno=0;unsigned long value=strtoul(argv[3],&end,10);HCheck(!errno&&end!=argv[3]&&!*end&&value<=15);variant=value;}
    NSString *captureProfile=argc==5?@(argv[4]):nil;
    HCheck(!captureProfile||[HVehicleEntryProfiles() containsObject:captureProfile]);
    NSString *identity=player?@"player":@"character-door-review";
    NSURL *out=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];HCheck([NSFileManager.defaultManager createDirectoryAtURL:out withIntermediateDirectories:YES attributes:nil error:nil]);
    BOOL capture=NSProcessInfo.processInfo.environment[@"HARBOR_ACTIONS_NO_CAPTURE"]==nil;
    SCNScene *scene=SCNScene.scene;scene.background.contents=[NSColor colorWithRed:.35 green:.41 blue:.45 alpha:1];
    SCNNode *camera=SCNNode.node;camera.camera=SCNCamera.camera;camera.camera.fieldOfView=43;[scene.rootNode addChildNode:camera];
    Light(scene,SCNLightTypeAmbient,560,(simd_float3){0,0,0});Light(scene,SCNLightTypeDirectional,880,(simd_float3){-.55,-.7,0});
    SCNFloor *f=SCNFloor.floor;f.reflectivity=0;f.firstMaterial.diffuse.contents=[NSColor colorWithWhite:.25 alpha:1];SCNNode *floor=[SCNNode nodeWithGeometry:f];floor.position=SCNVector3Make(0,-.015,0);[scene.rootNode addChildNode:floor];
    SCNRenderer *renderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];HCheck(renderer);renderer.scene=scene;renderer.pointOfView=camera;
    NSArray<HCarTracks *> *tracks=[HCarTracks entryTracksWithError:&error];HCheck(tracks.count==2);
    NSArray<HCarModel *> *models=[HCarModel lineupIn:[HDataDirectory() URLByAppendingPathComponent:@"vehicles"] error:&error];HCheck(models.count==11);
    HVehicleArtLibrary *library=[HVehicleArtLibrary new];id<HCharacterVisual> actor=[characters characterWithIdentity:identity appearance:appearance clothVariant:variant];HCheck(actor&&actor.externalPack);
    SCNNode *anchor=SCNNode.node;[scene.rootNode addChildNode:anchor];[anchor addChildNode:actor.node];SCNNode *originalNode=actor.node;NSString *model=actor.animationReceipt[@"model"];
    float height=HAppearanceHeight(appearance),reverseError=0,seatError=0;NSUInteger comparisons=0;double time=0;
    NSArray *visual=@[@"harbor-panel-sedan",@"sirocco",@"pico",@"muelle",@"cayo",@"sierra"];
    for(HCarModel *car in models)@autoreleasepool{
        HVehicleArt *art=[library required:car];HCheck(art);SCNNode *vehicle=SCNNode.node;[scene.rootNode addChildNode:vehicle];HVehicleMounted *mounted=[art mountOn:vehicle paint:0x527F8C disc:0 livery:-1 wear:0];
        for(HCarTracks *base in tracks){HCarTracks *track=[base fittedTo:car];BOOL left=track.side==HCarSideLeft;float sign=left?-1:1;
            NSString *enter=HVehicleTake(HCarEntryTake(track.side),car.entryProfile),*exit=HVehicleTake(HCarExitTake(track.side),car.entryProfile);
            simd_float3 target={sign*.42f,.90f,car.seat.z-.1f};Camera(camera,target+(simd_float3){sign*3.8f,1.15f,1.4f},target);
            // Test every quarter of the original physical track: the
            // adapted clip stores half-frame source samples, so quarter
            // offsets also exercise the actual native rigid interpolation
            // between adjacent adapted samples (not keys alone).
            for(NSUInteger j=0;j<=4*(track.frameCount-1);j++)@autoreleasepool{
                float frame=.25f*j,progress=frame/(track.frameCount-1);HCarSample s=Sample(track,frame);Anchor(anchor,s,track.side,NO,height);
                HCheck([actor playAction:HCharacterActionForTake(enter,progress) identity:identity player:player deltaTime:1.f/60]);NSData *a=Positions(actor.node);
                HCheck([actor playAction:HCharacterActionForTake(exit,1-progress) identity:identity player:player deltaTime:1.f/60]);NSData *b=Positions(actor.node);
                reverseError=fmaxf(reverseError,Difference(a,b));comparisons++;
                HCheck(actor.node==originalNode&&[actor.animationReceipt[@"model"]isEqual:model]);
                if(capture&&(!captureProfile||[car.entryProfile isEqual:captureProfile])&&[visual containsObject:car.identifier]&&(j==20||j==44||j==62||j==76||j==104||j==4*(track.frameCount-1))){
                    [art setOpening:left?s.opening:0 forPanel:HVehiclePanelFrontLeft on:mounted];[art setOpening:left?0:s.opening forPanel:HVehiclePanelFrontRight on:mounted];
                    Save(renderer,out,[NSString stringWithFormat:@"%@-%@-%03lu.png",car.identifier,left?@"left":@"right",(unsigned long)j],time+=.02);
                }
            }
            HCarSample seat=track.seat;Anchor(anchor,seat,track.side,NO,height);HCheck([actor playAction:HCharacterActionForTake(enter,1) identity:identity player:player deltaTime:0]);NSData *a=Positions(actor.node);
            Anchor(anchor,seat,track.side,YES,height);NSString *seated=HVehicleTake(@"seat-driver",car.seatProfile);HCheck([actor playAction:HCharacterActionForTake(seated,1) identity:identity player:player deltaTime:0]);NSData *b=Positions(actor.node);seatError=fmaxf(seatError,Difference(a,b));
            [art setOpening:0 forPanel:HVehiclePanelFrontLeft on:mounted];[art setOpening:0 forPanel:HVehiclePanelFrontRight on:mounted];
            if(capture&&(!captureProfile||[car.entryProfile isEqual:captureProfile])&&[visual containsObject:car.identifier])Save(renderer,out,[NSString stringWithFormat:@"%@-%@-seated.png",car.identifier,left?@"left":@"right"],time+=.02);
        }
        [vehicle removeFromParentNode];
    }
    NSLog(@"Actual native %@ same external model, %lu entry/reverse pose comparisons, max %.6fm, 22 seat anchors max %.6fm",model,(unsigned long)comparisons,reverseError,seatError);
    HCheck(reverseError<.0005f&&seatError<.0005f);return 0;
}}
