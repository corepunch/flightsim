#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>

// A fast native studio using the *shipping* HSkinnedPerson renderer and
// animation players. Never renders a generated drawing or a second mesh.
static SCNNode *Bone(SCNNode *rig,NSString *name) {
    SCNNode *node=[rig childNodeWithName:name recursively:YES];HCheck(node);return node;
}

static float WristDrop(HSkinnedPerson *actor) {
    float result=INFINITY;
    for (NSString *side in @[@"L_",@"R_"]) {
        SCNNode *shoulder=Bone(actor.skeleton,[side stringByAppendingString:@"UpperArm"]).presentationNode;
        SCNNode *wrist=Bone(actor.skeleton,[side stringByAppendingString:@"Hand"]).presentationNode;
        result=fminf(result,shoulder.simdWorldPosition.y-wrist.simdWorldPosition.y);
    }
    return result;
}

static void SaveFrame(SCNRenderer *renderer,NSURL *output,NSString *name,CGSize size,double *time) {
    // SceneKit publishes a new camera pose on a new update time. Reusing the
    // last timestamp after switching views can show the previous frustum.
    renderer.sceneTime=0;
    [renderer updateAtTime:(*time+=1./120)];
    NSImage *image=[renderer snapshotAtTime:*time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling4X];
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    HCheck(bitmap);NSData *png=[bitmap representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck([png writeToURL:[output URLByAppendingPathComponent:[name stringByAppendingPathExtension:@"png"]] atomically:NO]);
}

// A direct orthonormal camera avoids the antiparallel look-at singularity
// when a frontal camera has to point exactly along world +Z.
static void Look(SCNNode *view,simd_float3 eye,simd_float3 target) {
    simd_float3 forward=simd_normalize(target-eye);
    simd_float3 right=simd_normalize(simd_cross(forward,(simd_float3){0,1,0}));
    simd_float3 up=simd_cross(right,forward);
    view.simdTransform=(simd_float4x4){.columns={{right.x,right.y,right.z,0},
        {up.x,up.y,up.z,0},{-forward.x,-forward.y,-forward.z,0},{eye.x,eye.y,eye.z,1}}};
}

static SCNNode *Light(NSString *type,CGFloat intensity,simd_float3 position) {
    SCNNode *node=SCNNode.node;node.light=SCNLight.light;node.light.type=type;node.light.intensity=intensity;
    node.simdPosition=position;[node simdLookAt:(simd_float3){0,1,0}];return node;
}

int main(int argc,const char *argv[]) {
    @autoreleasepool {
        HCheck(argc>=2);NSURL *output=[NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        [NSFileManager.defaultManager createDirectoryAtURL:output withIntermediateDirectories:YES attributes:nil error:NULL];
        id<MTLDevice> device=MTLCreateSystemDefaultDevice();HCheck(device);
        SCNScene *scene=SCNScene.scene;scene.background.contents=[NSColor colorWithRed:.25 green:.29 blue:.31 alpha:1];
        [scene.rootNode addChildNode:Light(SCNLightTypeAmbient,650,(simd_float3){0,3,-4})];
        [scene.rootNode addChildNode:Light(SCNLightTypeDirectional,950,(simd_float3){-3,6,-5})];
        SCNNode *view=SCNNode.node;view.camera=SCNCamera.camera;view.camera.usesOrthographicProjection=YES;
        [scene.rootNode addChildNode:view];
        SCNRenderer *renderer=[SCNRenderer rendererWithDevice:device options:nil];renderer.scene=scene;renderer.pointOfView=view;renderer.playing=YES;
        HMotionSet *motions=[HMotionSet load:[HDataDirectory() URLByAppendingPathComponent:@"people"] error:NULL];
        HCheck(motions.female);
        NSArray *cast=[@[@"player"] arrayByAddingObjectsFromArray:motions.civilianCast];
        float minDrop=INFINITY;NSUInteger frames=0;double time=0;
        for (NSString *key in cast) @autoreleasepool {
            HSkinnedPerson *actor=[HSkinnedPerson make:key];HCheck(actor && Bone(actor.skeleton,@"L_Hand") && Bone(actor.skeleton,@"R_Foot"));
            HPerson *person=[[HPerson alloc] initWithID:key position:(simd_float2){0,0} yaw:0 appearance:key];
            [scene.rootNode addChildNode:actor.node];
            // Explicitly interrupt several blends mid-fade, then complete a
            // loop on each true gait. SceneKit presentation bones are sampled
            // after every actual render, not just model transforms.
            float speeds[]={0,1.35,4.25,1.35,0,4.25,0};
            for (int i=0;i<sizeof(speeds)/sizeof(*speeds);i++) {
                person.speed=speeds[i];
                int count=i==1 || i==5 ? 13 : (i==2 || i==4 ? 3 : 7);
                for (int step=0;step<count;step++) {
                    [actor apply:person driverTake:nil progress:0 dt:1./60];
                    [renderer snapshotAtTime:(time+=1./60) withSize:CGSizeMake(24,24) antialiasingMode:SCNAntialiasingModeNone];
                    float drop=WristDrop(actor);minDrop=fminf(minDrop,drop);HCheck(drop>.045f);
                    CGFloat sum=0;NSUInteger active=0;
                    for (NSString *slot in actor.skeleton.animationKeys) {
                        SCNAnimationPlayer *animation=[actor.skeleton animationPlayerForKey:slot];
                        if (animation) {sum+=animation.blendFactor;active++;}
                    }
                    HCheck(fabs(sum-1)<.001 && active<=3);frames++;
                }
            }
            // Same physical camera scale and lighting for the actual cast,
            // plus close frontal, 3/4 and profile views of the new heads.
            person.speed=0;
            [actor apply:person driverTake:nil progress:0 dt:.25];
            [renderer snapshotAtTime:(time+=.25) withSize:CGSizeMake(24,24) antialiasingMode:SCNAntialiasingModeNone];
            float height=HAppearanceHeight(key);
            view.camera.orthographicScale=1.05;Look(view,(simd_float3){-.8,.92,-3},(simd_float3){0,.95,0});
            SaveFrame(renderer,output,[key stringByAppendingString:@"-body"],CGSizeMake(370,510),&time);
            BOOL woman=[motions motionForAppearance:key]==motions.female;
            if(woman||[key isEqualToString:@"player"]) {
                const simd_float3 offsets[]={{0,0,-1.2},{-.85,0,-.85},{-1.2,0,0}};
                const char *names[]={"front","three-quarter","profile"};
                simd_float3 target={0,height-.15f,0};view.camera.orthographicScale=.22;
                for(int face=0;face<3;face++) {
                    Look(view,target+offsets[face],target);
                    SaveFrame(renderer,output,[NSString stringWithFormat:@"%@-head-%s",key,names[face]],CGSizeMake(420,420),&time);
                }
            }
            [actor.node removeFromParentNode];
        }
        printf("PASS: %lu real cast meshes, %lu interrupted native motion frames; minimum wrist drop %.3fm, no unweighted or T-pose interval.\n",(unsigned long)cast.count,(unsigned long)frames,minDrop);
    }
    return 0;
}
