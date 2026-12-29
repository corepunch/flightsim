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
    for (NSString *side in @[@"Left",@"Right"]) {
        SCNNode *shoulder=Bone(actor.skeleton,[side stringByAppendingString:@"Arm"]).presentationNode;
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

static NSColor *Ink(int rgb) {
    return [NSColor colorWithSRGBRed:((rgb>>16)&255)/255. green:((rgb>>8)&255)/255. blue:(rgb&255)/255. alpha:1];
}

static void Label(NSString *text, CGFloat x, CGFloat y, CGFloat size, int color, BOOL centered) {
    NSDictionary *attrs=@{NSFontAttributeName:[NSFont systemFontOfSize:size weight:NSFontWeightSemibold],
                          NSForegroundColorAttributeName:Ink(color)};
    NSSize bounds=[text sizeWithAttributes:attrs];
    [text drawAtPoint:NSMakePoint(round(x-(centered?bounds.width/2:0)),round(y-bounds.height/2)) withAttributes:attrs];
}

static void SaveRoster(SCNRenderer *renderer, HMotionSet *motions, NSURL *output) {
    NSArray *roles=@[motions.playerAppearance,motions.wardAppearance,motions.pikeAppearance];
    NSArray *labels=@[@"Player",@"Ward",@"Pike"];
    NSMutableArray *cast=[roles mutableCopy];
    for(HMotionSet *family in @[motions,motions.female])
        for(NSString *key in motions.civilianCast)
            if([motions motionForAppearance:key]==family && ![cast containsObject:key]) [cast addObject:key];
    HCheck(cast.count==motions.civilianCast.count+1);
    const int columns=6, width=320, height=466, line=62, header=104, margin=24;
    int rows=(int)(cast.count+columns-1)/columns;
    int w=columns*width+2*margin,h=rows*(height+line)+header+margin;
    NSBitmapImageRep *sheet=[[NSBitmapImageRep alloc] initWithBitmapDataPlanes:NULL
        pixelsWide:w pixelsHigh:h bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES
        isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
    NSGraphicsContext *context=[NSGraphicsContext graphicsContextWithBitmapImageRep:sheet];
    [NSGraphicsContext saveGraphicsState];
    NSGraphicsContext.currentContext=context;
    [Ink(0xeff3f4) setFill];NSRectFill(NSMakeRect(0,0,w,h));
    [Ink(0x192f3a) setFill];NSRectFill(NSMakeRect(0,h-header,w,header));
    [Ink(0x66ddbe) setFill];NSRectFill(NSMakeRect(38,h-74,6,44));
    Label(@"Harbor District",64,h-50,41,0xffffff,NO);
    Label(@"CHARACTER ROSTER",414,h-52,20,0xb3c5ce,NO);
    Label([NSString stringWithFormat:@"%lu characters",(unsigned long)cast.count],w-146,h-52,25,0x80e4ca,YES);
    [NSGraphicsContext restoreGraphicsState];
    SCNNode *camera=renderer.pointOfView;
    camera.camera.projectionDirection=SCNCameraProjectionDirectionVertical;
    camera.camera.orthographicScale=1.04;
    Look(camera,(simd_float3){-.34,1.08,-5},(simd_float3){0,.935,0});
    renderer.scene.background.contents=NSColor.clearColor;
    [renderer.scene.rootNode addChildNode:Light(SCNLightTypeDirectional,320,(simd_float3){3,2,2})];
    double time=0;
    for(NSUInteger i=0;i<cast.count;i++) @autoreleasepool {
        NSString *key=cast[i];
        HSkinnedPerson *actor=[HSkinnedPerson make:key];HCheck(actor);
        HPerson *person=[[HPerson alloc] initWithID:key position:(simd_float2){0,0} yaw:0 appearance:key];
        [renderer.scene.rootNode addChildNode:actor.node];
        [actor apply:person driverTake:nil progress:0 dt:.25];
        [renderer updateAtTime:(time+=.25)];
        NSImage *tile=[renderer snapshotAtTime:time withSize:CGSizeMake(width,height)
                                 antialiasingMode:SCNAntialiasingModeMultisampling4X];
        [actor.node removeFromParentNode];
        int row=(int)i/columns;
        int pad=row==rows-1?(int)(columns*rows-cast.count)*width/2:0;
        int x=margin+(int)i%columns*width+pad,y=h-header-(row+1)*(height+line);
        NSString *profile=[key substringFromIndex:[key rangeOfString:@"-"].location+1];
        NSString *title=[[profile stringByReplacingOccurrencesOfString:@"-" withString:@" "] capitalizedString];
        if(i<roles.count)title=[NSString stringWithFormat:@"%@  ·  %@",labels[i],title];
        [NSGraphicsContext saveGraphicsState];NSGraphicsContext.currentContext=context;
        if(i%columns==0 && row>0) {
            [Ink(0xc9d5d9) setFill];NSRectFill(NSMakeRect(margin,y+height+line,w-2*margin,2));
        }
        [tile drawInRect:NSMakeRect(x,y+line,width,height)];
        Label(title,x+width/2,y+36,25,i<roles.count?0x006854:0x203745,YES);
        [NSGraphicsContext restoreGraphicsState];
    }
    NSData *image=[sheet representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
    HCheck([image writeToURL:[output URLByAppendingPathComponent:@"roster.png"] atomically:YES]);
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
        if (argc>2 && !strcmp(argv[2],"--sheet")) {
            SaveRoster(renderer,motions,output);
            return 0;
        }
        NSArray *cast=[@[motions.playerAppearance] arrayByAddingObjectsFromArray:motions.civilianCast];
        float minDrop=INFINITY;NSUInteger frames=0;double time=0;
        for (NSString *key in cast) @autoreleasepool {
            HSkinnedPerson *actor=[HSkinnedPerson make:key];HCheck(actor && Bone(actor.skeleton,@"LeftHand") && Bone(actor.skeleton,@"RightFoot"));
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
            BOOL female=[motions motionForAppearance:key]==motions.female;
            if(female||[key isEqualToString:HPlayerAppearance()]) {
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
