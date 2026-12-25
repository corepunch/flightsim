#import "Checks.h"
#import <AppKit/AppKit.h>
#import <Metal/Metal.h>
#import "Shared.h"
#import "../../../tools/review/NativeSceneMovie.h"

// Actual session, normal controls, no actor/model injection. The optional
// external pack is selected before HRenderer creates its regular instances.
static simd_float4x4 Look(simd_float3 eye,simd_float3 target) {
    simd_float3 z=simd_normalize(eye-target),x=simd_normalize(simd_cross((simd_float3){0,1,0},z)),y=simd_cross(z,x);
    return (simd_float4x4){.columns={{x.x,x.y,x.z,0},{y.x,y.y,y.z,0},{z.x,z.y,z.z,0},{eye.x,eye.y,eye.z,1}}};
}
static NSImage *NativeImage(SCNRenderer *renderer,CGSize size,double time) {
    [SCNTransaction flush];
    NSImage *image=[renderer snapshotAtTime:time withSize:size antialiasingMode:SCNAntialiasingModeMultisampling2X];
    HCheck(image);return image;
}
static NSData *Snapshot(SCNRenderer *renderer,CGSize size,double time,BOOL png) {
    NSImage *image=NativeImage(renderer,size,time);
    NSBitmapImageRep *bitmap=[NSBitmapImageRep imageRepWithData:image.TIFFRepresentation];
    NSData *data=[bitmap representationUsingType:png?NSBitmapImageFileTypePNG:NSBitmapImageFileTypeJPEG
                         properties:png?@{}:@{NSImageCompressionFactor:@.88}];
    HCheck(data.length>10000);return data;
}
static void Save(NSData *data,NSString *folder,NSString *name) {
    HCheck([data writeToFile:[folder stringByAppendingPathComponent:name] atomically:YES]);
}
static HPerson *Person(HWorld *world,NSString *identity) {
    if([identity isEqual:@"player"])return world.player;
    for(HPerson *person in world.npcs) if([person.identifier isEqual:identity])return person;
    return nil;
}
// The observer uses the same physical camera clearance as normal gameplay.
// Angle is relative to the actor's current real heading; no actor transform
// or animation state is changed. The opposite side is considered only when
// the preferred boom would be obstructed by the actual world geometry.
static BOOL Observe(HRenderer *view,HWorld *world,SCNNode *camera,NSString *identity,double angle) {
    HPerson *actor=Person(world,identity);
    SCNNode *root=[view.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:identity] recursively:YES];
    if(!actor||!root||root.hidden)return NO;
    float height=HAppearanceHeight(actor.appearance);
    simd_float3 center=root.simdWorldPosition+(simd_float3){0,height*.51f,0};
    simd_float2 d=HForward(actor.yaw);
    simd_float3 forward={d.x,0,d.y},right={-d.y,0,d.x};
    float distance=height*2.15f;
    simd_float3 boom=distance*(cos(angle)*forward+sinf(angle)*right)+(simd_float3){0,.08f,0};
    HarborCameraFrame frame={.focus=center,.boom=boom,.target=center,.fieldOfView=38};
    simd_float3 eye=[view followEye:frame world:world];
    if(simd_distance(eye,center)<height*1.45f) {
        frame.boom=distance*(cos(angle)*forward-sinf(angle)*right)+(simd_float3){0,.08f,0};
        simd_float3 alternate=[view followEye:frame world:world];
        if(simd_distance(alternate,center)>simd_distance(eye,center))eye=alternate;
    }
    float clearDistance=simd_distance(eye,center);
    if(clearDistance<height*.80f)return NO;
    // Use the physical clearance to preserve full-body framing if the
    // observer boom is shortened by a real nearby building.
    camera.camera.fieldOfView=fmin(70,fmax(38,2*atan(height*.58/clearDistance)*180/M_PI));
    camera.simdTransform=Look(eye,center);
    return YES;
}
static NSArray<NSDictionary *> *MovieSections(NSDictionary *env) {
    NSString *json=env[@"HARBOR_REVIEW_MOVIE_SECTIONS"];
    NSArray *rows=json?[NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding] options:0 error:NULL]:nil;
    if(!json)rows=@[@{@"from":@([env[@"HARBOR_REVIEW_MOVIE_FROM"]doubleValue]),
                      @"to":@(env[@"HARBOR_REVIEW_MOVIE_TO"]?[env[@"HARBOR_REVIEW_MOVIE_TO"]doubleValue]:26),
                      @"actor":env[@"HARBOR_REVIEW_MOVIE_ACTOR"]?:@"",@"angle":@.58}];
    HCheck([rows isKindOfClass:NSArray.class]&&rows.count);
    double previous=0;
    for(NSDictionary *row in rows) {
        HCheck([row isKindOfClass:NSDictionary.class]&&HNumber(row[@"from"])&&HNumber(row[@"to"]));
        double begin=[row[@"from"]doubleValue],end=[row[@"to"]doubleValue];
        HCheck(isfinite(begin)&&isfinite(end)&&begin>=previous&&end>begin&&end<=26);
        HCheck(!row[@"actor"]||[row[@"actor"]isKindOfClass:NSString.class]);
        HCheck(!row[@"angle"]||(HNumber(row[@"angle"])&&isfinite([row[@"angle"]doubleValue])));
        previous=end;
    }
    return rows;
}
// Native geometry sources may have interleaved backing. Preserve the exact
// packed per-semantic float3 oracle instead of assuming a renderer layout.
static NSData *PackedFloat3(SCNGeometrySource *source) {
    HCheck(source && source.floatComponents && source.componentsPerVector==3 &&
           source.bytesPerComponent==sizeof(float) && source.vectorCount>0);
    NSUInteger size=3*sizeof(float),count=source.vectorCount,offset=source.dataOffset,stride=source.dataStride;
    NSData *data=source.data;
    HCheck(stride>=size && offset<=data.length && size<=data.length-offset &&
           count-1<=(data.length-offset-size)/stride);
    if (!offset && stride==size && data.length==count*size) return data;
    NSMutableData *packed=[NSMutableData dataWithLength:count*size];
    for(NSUInteger i=0;i<count;++i)memcpy((uint8_t*)packed.mutableBytes+i*size,
        (const uint8_t*)data.bytes+offset+i*stride,size);
    return packed;
}
static NSDictionary *ReadActor(HRenderer *view,HWorld *world,NSString *identity,BOOL geometry) {
    HPerson *person=Person(world,identity);
    NSDictionary *receipt=[view characterReceiptForIdentity:identity];
    if(!person||!receipt)return nil;
    NSMutableDictionary *row=receipt.mutableCopy;
    row[@"appearance"]=person.appearance;row[@"clothVariant"]=@(person.clothVariant);
    row[@"activity"]=@(person.activity);row[@"gait"]=@(person.gait);row[@"speed"]=@(person.speed);
    row[@"position"]=@[@(person.position.x),@(person.position.y)];row[@"yaw"]=@(person.yaw);
    row[@"agenda"]=@(person.agenda!=nil);row[@"patrol"]=@(person.patrol!=nil);
    SCNNode *root=[view.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:identity] recursively:YES];
    if(root&&!root.hidden&&geometry) {
        SCNNode *mesh=[root childNodeWithName:@"Harbor:character:external" recursively:YES];
        if(mesh&&!mesh.hidden) {
            SCNGeometrySource *p=[mesh.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticVertex].firstObject;
            SCNGeometrySource *n=[mesh.geometry geometrySourcesForSemantic:SCNGeometrySourceSemanticNormal].firstObject;
            HCheck(p && n && p.vectorCount==n.vectorCount);
            row[@"nativePositions"]=PackedFloat3(p);row[@"nativeNormals"]=PackedFloat3(n);
            simd_float4x4 transform=mesh.simdWorldTransform;
            row[@"meshWorldTransform"]=[NSData dataWithBytes:&transform length:sizeof(transform)];
        }
    }
    return row;
}
static void SaveTrace(NSString *out,NSArray *trace,NSArray *perf) {
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:@{@"trace":trace,@"publishMs":perf}
        format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    Save(data,out,@"trace.plist");
}
static void SceneReceipt(HRenderer *view,HWorld *world,NSString *out,NSString *label) {
    NSMutableArray *actors=[NSMutableArray array];
    for(HPerson *person in world.npcs) {
        SCNNode *root=[view.scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:person.identifier] recursively:YES];
        if(!root||root.hidden||simd_distance(world.player.position,person.position)>30)continue;
        NSDictionary *row=ReadActor(view,world,person.identifier,NO);
        if(row) {
            NSMutableDictionary *small=row.mutableCopy;[small removeObjectForKey:@"worldPose"];
            [actors addObject:small];
        }
    }
    NSDictionary *receipt=@{@"elapsed":@(world.elapsed),@"player":@[@(world.player.position.x),@(world.player.position.y)],
        @"cameraYaw":@(world.cameraYaw),@"targetID":world.targetID?:@"", @"actors":actors};
    NSData *data=[NSPropertyListSerialization dataWithPropertyList:receipt format:NSPropertyListBinaryFormat_v1_0 options:0 error:NULL];
    Save(data,out,[label stringByAppendingString:@".plist"]);
}
int main(int argc,const char **argv){@autoreleasepool{
    HCheck(argc>=2);
    FSSetGame(@"HarborDistrict");[NSApplication sharedApplication];
    NSString *out=@(argv[1]);
    NSFileManager *files=NSFileManager.defaultManager;
    [files createDirectoryAtPath:out withIntermediateDirectories:YES attributes:nil error:NULL];
    NSMutableArray *watch=[NSMutableArray arrayWithObject:@"player"];
    for(int i=2;i<argc;i++)[watch addObject:@(argv[i])];
    SCNScene *scene=[SCNScene scene];SCNNode *camera=[SCNNode node];[scene.rootNode addChildNode:camera];
    WorldScene *worldScene=[[WorldScene alloc]initWithParent:scene.rootNode];
    HSession *session=[[HSession alloc]initWithMapDirectory:HTestMapDirectory() questPack:nil
        checkpoints:NO checkpointDirectory:nil scene:scene camera:camera parent:scene.rootNode worldScene:worldScene];
    HCheck(session);[session setSoundEnabled:NO];
    HWorld *world=[session valueForKey:@"_game"];HRenderer *view=[session valueForKey:@"_renderer"];HCheck(world&&view);
    BOOL capture=!NSProcessInfo.processInfo.environment[@"HARBOR_REVIEW_NO_CAPTURE"];
    SCNRenderer *renderer=capture?[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil]:nil;
    HCheck(!capture||renderer);renderer.scene=scene;renderer.pointOfView=camera;renderer.playing=YES;
    // SceneKit's offscreen SpriteKit overlay can wait indefinitely when
    // toggled across varying observer image sizes. Keep the actual scene
    // renderer independent; use a separate HUD snapshot only once at end.
    CGSize size=CGSizeMake(1464,824);
    simd_float2 waypoints[]={{-70.4,-112.4},{-32.5,-112.4},{-32.0,-111.15},{-22.0,-111.15},{-22.0,-113.5},{-16.4,-113.5}};
    NSUInteger waypoint=0;
    NSMutableArray *trace=[NSMutableArray array],*perf=[NSMutableArray array];double renderTime=0;
    NSDictionary *env=NSProcessInfo.processInfo.environment;
    NSString *movieName=env[@"HARBOR_REVIEW_MOVIE"];
    NSArray *sections=movieName?MovieSections(env):@[];
    CGSize movieSize=CGSizeMake(960,540);
    NativeSceneMovie *movie=movieName?[[NativeSceneMovie alloc]initWithURL:[NSURL fileURLWithPath:[out stringByAppendingPathComponent:movieName]]
        size:movieSize framesPerSecond:30]:nil;
    HCheck(!movieName||(capture&&movie));
    int limit=env[@"HARBOR_REVIEW_SHORT_MOVIE"]&&movie?(int)ceil([sections.lastObject[@"to"]doubleValue]*60):26*60;
    for(int step=0;step<limit;++step)@autoreleasepool{
        HarborInput input={0};
        while(waypoint<sizeof(waypoints)/sizeof(*waypoints) && simd_distance(world.player.position,waypoints[waypoint])<.28)++waypoint;
        if(waypoint<sizeof(waypoints)/sizeof(*waypoints)){
            simd_float2 delta=waypoints[waypoint]-world.player.position, direction=simd_normalize(delta);
            simd_float2 forward=HForward(world.cameraYaw),right={-forward.y,forward.x};
            float speed=fminf(1,simd_length(delta)*.75f);
            input.move=(simd_float2){simd_dot(direction,right),simd_dot(direction,forward)}*speed;
        }
        // Real camera input lowers the walking view toward the user's angle.
        if(step==12*60)input.lookDelta=(simd_float2){0,.18};
        CFAbsoluteTime begin=CFAbsoluteTimeGetCurrent();
        [session tick:1.f/60 input:input viewport:size];
        [perf addObject:@((CFAbsoluteTimeGetCurrent()-begin)*1000)];
        BOOL detailed=step>=21*60&&step<=28*60;
        if(detailed||step<12*60) {
            NSMutableDictionary *frame=[NSMutableDictionary dictionaryWithObject:@(world.elapsed) forKey:@"elapsed"];
            for(NSString *identity in watch) {
                NSDictionary *row=ReadActor(view,world,identity,detailed&&step%4==0);
                if(row)frame[identity]=row;
            }
            [trace addObject:frame];
        }
        if(step==0||step==6*60-1||step==10*60-1||step==23*60-1||step==24*60-1||
           step==25*60-1||step==26*60-1) {
            SaveTrace(out,trace,perf);
            NSString *label=[NSString stringWithFormat:@"route-%04d",step+1];
            renderTime=fmax(renderTime+1./120,world.elapsed);
            if(capture)Save(Snapshot(renderer,size,renderTime,YES),out,[label stringByAppendingString:@".png"]);
            SceneReceipt(view,world,out,label);
            printf("CAP %s elapsed=%.3f player=%.3f,%.3f\n",label.UTF8String,world.elapsed,world.player.position.x,world.player.position.y);fflush(stdout);
        }
        // Optional silent actual-video proof at a fixed presentation rate.
        // An observer may follow one real actor, but never changes its world
        // position, yaw or motion. Restore the normal camera immediately.
        if(movie&&step%2==1)for(NSDictionary *section in sections) {
            if(step<[section[@"from"]doubleValue]*60||step>=[section[@"to"]doubleValue]*60)continue;
            simd_float4x4 original=camera.simdTransform;
            CGFloat fov=camera.camera.fieldOfView;
            NSString *identity=section[@"actor"];
            double angle=section[@"angle"]?[section[@"angle"]doubleValue]:.58;
            if(identity.length)HCheck(Observe(view,world,camera,identity,angle));
            renderTime=fmax(renderTime+1./120,world.elapsed);
            HCheck([movie appendImage:NativeImage(renderer,movieSize,renderTime)]);
            camera.simdTransform=original;camera.camera.fieldOfView=fov;
            break;
        }
        // Read-only observer camera, same actual actor/time and world. Use
        // close native screenshots at a fixed set of phases; no pose writes.
        if(capture&&step==25*60-1) {
            simd_float4x4 original=camera.simdTransform;
            CGFloat fov=camera.camera.fieldOfView;
            for(NSString *identity in watch) {
                HPerson *actor=Person(world,identity);if(!actor||simd_distance(world.player.position,actor.position)>20)continue;
                SCNNode *root=[scene.rootNode childNodeWithName:[@"Harbor:pedestrian:" stringByAppendingString:identity] recursively:YES];
                if(!root||root.hidden)continue;
                for(int face=0;face<3;face++) {
                    const double angles[]={.58,M_PI_2,M_PI-.58};
                    if(!Observe(view,world,camera,identity,angles[face]))continue;
                    renderTime+=1./120;
                    NSString *label=[NSString stringWithFormat:@"%@-%04d-%d.png",identity,step+1,face];
                    Save(Snapshot(renderer,CGSizeMake(680,840),renderTime,YES),out,label);
                }
            }
            camera.simdTransform=original;camera.camera.fieldOfView=fov;
        }
    }
    SaveTrace(out,trace,perf);
    if(movie) { HCheck([movie finish]);printf("MOVIE %s %lu actual frames at 30fps; silent video only\n",movieName.UTF8String,(unsigned long)movie.frameCount); }
    // One authentic HSession HUD snapshot at the normal camera/resolution.
    if(capture&&NSProcessInfo.processInfo.environment[@"HARBOR_REVIEW_HUD"]) {
        SCNRenderer *hudRenderer=[SCNRenderer rendererWithDevice:MTLCreateSystemDefaultDevice() options:nil];
        HCheck(hudRenderer);hudRenderer.scene=scene;hudRenderer.pointOfView=camera;
        hudRenderer.overlaySKScene=session.hud;hudRenderer.playing=YES;
        Save(Snapshot(hudRenderer,size,world.elapsed,YES),out,@"game-with-hud.png");
    }
    return 0;
}}
