#import "Checks.h"
#import "../cgame/HCharacterAnimation.h"
#import "../cgame/HCharacterVisual.h"
#import "Shared.h"
#import "SkeletalLocalCharacterPack.h"

// Read the same pinned manifest as the game and compare sampled runtime buffers.
static NSDictionary *ReadPlist(NSString *root, NSDictionary *row) {
    NSDictionary *doc = [NSDictionary dictionaryWithContentsOfFile:[root stringByAppendingPathComponent:row[@"file"]]];
    HCheck(doc);
    return doc;
}
static void Stream(NSData *data) {
    HCheck(data && fwrite(data.bytes,1,data.length,stdout)==data.length);
}
// The actual selected pack must live exactly as long as its session owner
// and live actors, not for the lifetime of the review process. Reopening
// the same manifest yields the same source model and sampled pose.
static void CheckCharacterLibraryLifetime(void) {
    NSDictionary *firstReceipt=nil;
    for (int pass=0;pass<2;++pass) {
        __weak HCharacterVisualLibrary *priorLibrary=nil;
        __weak id priorPack=nil,priorProfile=nil,priorVisual=nil,priorNode=nil;
        @autoreleasepool {
            NSError *error=nil;
            __attribute__((objc_precise_lifetime)) HCharacterVisualLibrary *library=[[HCharacterVisualLibrary alloc]initWithError:&error];
            HCheck(library&&!error);
            priorLibrary=library;priorPack=[library valueForKey:@"pack"];
            __attribute__((objc_precise_lifetime)) id<HCharacterVisual> actor=[library characterWithIdentity:@"player" appearance:@"player" clothVariant:0];
            id<HCharacterVisual> second=[library characterWithIdentity:@"player" appearance:@"player" clothVariant:0];
            HCheck(actor.node&&second.node&&actor.node!=second.node);
            NSString *expected=HCharacterRoster.shared.roles[[@"patrol-" stringByAppendingString:HAppearanceFamily(@"player")]].variants.firstObject;
            HCheck([actor.animationReceipt[@"model"] isEqual:expected]);
            fprintf(stderr,"PASS patrol %s\n",expected.UTF8String);
            priorVisual=actor;
            priorProfile=[[(id)actor valueForKey:@"character"] valueForKey:@"profile"];
            HCheck(priorProfile && priorProfile==[[(id)second valueForKey:@"character"] valueForKey:@"profile"]);
            HCheck(actor.presentationHeight>0 && [actor suspendPresentation] && [actor resumePresentation]);
            priorNode=actor.node;
            [actor setVisible:YES];
            HCharacterAction idle={HCharacterActionIdle,HCharacterClockTime,HCharacterAnchorGround,0,0,NSNotFound};
            HCharacterAction walk={HCharacterActionWalk,HCharacterClockDistance,HCharacterAnchorGround,0,1.5f,NSNotFound};
            HCheck([actor playAction:idle identity:@"player" player:YES deltaTime:.125f]);
            HCheck([actor playAction:walk identity:@"player" player:YES deltaTime:.25f]);
            NSDictionary *receipt=actor.animationReceipt;
            HCheck([receipt[@"provider"] isEqual:@"external"]&&[receipt[@"worldPose"] length]);
            if(pass)HCheck([firstReceipt isEqual:receipt]);else firstReceipt=receipt;
            // Sample both jumps on a separate playback. Preserve the streaming
            // oracle's established idle/walk/run record order and byte count.
            for (NSString *key in @[@"jump", @"jump-running"]) {
                double seconds=[second verticalMotionDuration:key];
                HCheck(seconds>0);
                HCheck(isfinite(seconds));
                HPerson *person=[[HPerson alloc] initWithID:@"player" position:0 yaw:0 appearance:@"player"];
                person.speed=[key isEqual:@"jump-running"] ? 4 : 0;
                [person advanceJump:YES dt:0];
                HCheck(fabs(person.jumpDuration-seconds)<1.e-6);
                [person advanceJump:YES dt:(float)(seconds/2)];
                HCharacterAction jump=HCharacterActionForActor(person);
                HCheck([HCharacterActionSemantic(jump) isEqual:key] && fabs(jump.progress-.5)<1.e-5);
                [second setVisible:YES];
                HCheck([second playAction:jump identity:@"player" player:YES deltaTime:seconds/2]);
                HCheck([second.animationReceipt[@"semantic"] isEqual:key]);
                HCheck([second.animationReceipt[@"worldPose"] length]);
                [person advanceJump:NO dt:(float)seconds];
                HCheck(!person.jumpElapsed);
                fprintf(stderr,"PASS %s, native %.3fs, single vertical trajectory\n",key.UTF8String,seconds);
            }
            HCheck(priorLibrary&&priorPack&&priorProfile&&priorVisual&&priorNode);
        }
        @autoreleasepool { [SCNTransaction flush]; }
        HCheck(!priorLibrary&&!priorPack&&!priorProfile&&!priorVisual&&!priorNode);
    }
    fprintf(stderr,"PASS owner-local Harbor character library, actor and node release and exact reopening pose\n");
}
int main(int argc,const char **argv) { @autoreleasepool {
    BOOL lifetimeOnly=argc==2&&strcmp(argv[1],"--lifetime-only")==0;
    BOOL patrolArg=argc==3&&strcmp(argv[1],"-HarborPatrol")==0&&
        (!strcmp(argv[2],"male")||!strcmp(argv[2],"female"));
    HCheck(argc==1||lifetimeOnly||patrolArg);FSSetGame(@"HarborDistrict");
    NSString *path=HCharacterPackURL().path, *root=path.stringByDeletingLastPathComponent;
    HCheck(path.length);
    NSString *stale=[@"" stringByPaddingToLength:64 withString:@"0" startingAtIndex:0];
    HCheck(![[SkeletalLocalPack alloc] initWithURL:HCharacterPackURL() manifestSHA256:stale]);
    // Test the same strict loader as the normal game before reading any
    // profile, including ordered bind signatures and SHA256-pinned streams.
    CheckCharacterLibraryLifetime();
    if(lifetimeOnly || patrolArg)return 0; // Only the no-argument sampler writes binary pose data.
    NSError *error=nil;
    NSDictionary *manifest=[NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:path] options:0 error:&error];
    HCheck(manifest && !error);
    NSMutableDictionary *rigs=[NSMutableDictionary dictionary],*clips=[NSMutableDictionary dictionary];
    for (NSString *key in manifest[@"rigs"]) { @autoreleasepool {
        NSDictionary *doc=ReadPlist(root,manifest[@"rigs"][key]);
        SkeletalOffsetRig *rig=[[SkeletalOffsetRig alloc]initWithNames:doc[@"names"] parents:doc[@"parents"] bindWorld:doc[@"bindWorld"]];
        HCheck(rig);rigs[key]=rig;
        NSMutableDictionary *ordinary=[NSMutableDictionary dictionary];
        for (NSString *semantic in @[@"idle",@"walk",@"run"]) {
            SkeletalOffsetClip *clip=[[SkeletalOffsetClip alloc]initWithSemantic:semantic rig:rig record:doc[@"clips"][semantic]];
            HCheck(clip);ordinary[semantic]=clip;
        }
        HCheck(!doc[@"motionSets"]);
        clips[key]=ordinary.copy;
    }}
    NSDictionary *profiles=manifest[@"profiles"];
    NSArray *keys=[profiles.allKeys sortedArrayUsingSelector:@selector(compare:)];
    for(NSString *key in keys) { @autoreleasepool {
        NSDictionary *row=profiles[key],*doc=ReadPlist(root,row);
        NSString *rigKey=row[@"rig"];SkeletalOffsetRig *rig=rigs[rigKey];
        NSUInteger count=[doc[@"vertexCount"]unsignedIntegerValue];
        SkeletalOffsetSkin *skin=[[SkeletalOffsetSkin alloc]initWithRig:rig starts:doc[@"starts"] records:doc[@"records"] basis:doc[@"rawToScene"] vertexCount:count];
        HCheck(skin);unsigned samples=0;double sum=0,worst=0;
        for(NSString *semantic in @[@"idle",@"walk",@"run"]) {
            SkeletalOffsetClip *clip=clips[rigKey][semantic];HCheck(clip.looping);
            for(NSUInteger i=0;i<clip.frameCount*2;i++) { @autoreleasepool {
                // Every genuine key and every adjacent half-frame, including
                // the last-to-first wrap, sampled by the production runtime.
                double begin=CFAbsoluteTimeGetCurrent();
                NSData *pose=[clip samplePhase:(double)i/(clip.frameCount*2)],*p=nil,*n=nil;
                HCheck([skin evaluate:pose positions:&p normals:&n]);
                double dt=CFAbsoluteTimeGetCurrent()-begin;sum+=dt;worst=fmax(worst,dt);++samples;
                HCheck(p.length==count*12 && n.length==p.length && pose.length==rig.names.count*128);
                Stream(pose);Stream(p);Stream(n);
            }}
        }
        fprintf(stderr,"native sample+skin %s %u samples %lu vertices mean %.4fms max %.4fms\n", key.UTF8String,samples,(unsigned long)count,sum*1000/samples,worst*1000);
        fflush(stderr);
    }}
    HCheck(fflush(stdout)==0);
    return 0;
}}
