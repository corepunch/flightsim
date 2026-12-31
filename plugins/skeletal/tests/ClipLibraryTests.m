#import "../Skeletal.h"
#import <QuartzCore/QuartzCore.h>

static NSDictionary *TrackState(SCNNode *node) {
    NSMutableDictionary *state=[NSMutableDictionary dictionary];
    for (NSString *key in node.animationKeys) {
        SCNAnimationPlayer *p=[node animationPlayerForKey:key];
        state[key]=@[@(p.animation.timeOffset),@(p.blendFactor),@(p.speed),@(p.paused)];
    }
    return state.copy;
}
static void ManualPresentation(SkeletalClip *walk,SkeletalClip *run,SkeletalClip *clocked) {
    NSDictionary *clips=@{@0:walk,@1:run};
    SCNNode *reference=[SCNNode node];
    SkeletalPlayer *continuous=[[SkeletalPlayer alloc]initWithNode:reference clips:clips];
    SkeletalPlayer *retiring=nil;
    __weak SCNNode *oldNode=nil;
    __weak SCNAnimationPlayer *oldTrack=nil;
    @autoreleasepool {
        SCNNode *node=[SCNNode node];oldNode=node;
        retiring=[[SkeletalPlayer alloc]initWithNode:node clips:clips];
        for (SkeletalPlayer *p in @[continuous,retiring]) {
            [p applyFrame:(SkeletalFrame){0,.3} deltaTime:.1];
            [p applyFrame:(SkeletalFrame){1,.55} deltaTime:.04];
            [p sampleFrame:(SkeletalFrame){0,.42}];
            [p applyFrame:(SkeletalFrame){0,.85} deltaTime:.02];
            [p sampleFrame:(SkeletalFrame){1,.61}];
            p.paused=YES;
        }
        NSCAssert(retiring.isBlending && [TrackState(node) isEqual:TrackState(reference)],@"Interrupted fade and samples match before retirement");
        oldTrack=[node animationPlayerForKey:walk.key];
        NSCAssert([retiring suspendManualPresentation] && !node.animationKeys.count && ![retiring suspendManualPresentation],@"Retire only the actual manual presentation once");
    }
    @autoreleasepool { [SCNTransaction flush]; [NSRunLoop.currentRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.05]]; }
    NSCAssert(!oldNode && !oldTrack,@"Neither the retired armature nor native player is retained by its logical track state");
    SCNNode *rebound=[SCNNode node];
    NSCAssert([retiring resumeManualPresentationOnNode:rebound] && ![retiring resumeManualPresentationOnNode:reference],@"Explicitly rebind once");
    NSCAssert(retiring.isBlending && [TrackState(rebound) isEqual:TrackState(reference)],@"All held samples, paused flags and interrupted fade weights survive rebinding");
    for (SkeletalPlayer *p in @[continuous,retiring]) p.paused=NO;
    for (NSUInteger i=0;i<20;i++) {
        SkeletalFrame frame={i<4?0:1,.7+i*.017};
        for (SkeletalPlayer *p in @[continuous,retiring]) [p applyFrame:frame deltaTime:1./60];
        NSCAssert([TrackState(rebound) isEqual:TrackState(reference)] && retiring.isBlending==continuous.isBlending,@"Same subsequent manual fade schedule and exact samples");
    }
    SCNNode *clockNode=[SCNNode node];SkeletalPlayer *clock=[[SkeletalPlayer alloc]initWithNode:clockNode clips:@{@0:clocked}];
    [clock applyFrame:(SkeletalFrame){0,.2}];
    SCNAnimationPlayer *player=[clockNode animationPlayerForKey:clocked.key];
    NSCAssert(player && ![clock suspendManualPresentation] && player==[clockNode animationPlayerForKey:clocked.key],@"Native clock cannot be silently frozen by manual lease API");
}

static void WriteTake(NSURL *url,double duration) {
    SCNScene *scene=[SCNScene scene];
    SCNNode *rig=[SCNNode node];rig.name=@"Armature";
    [scene.rootNode addChildNode:rig];
    CABasicAnimation *source=[CABasicAnimation animationWithKeyPath:@"position.x"];
    source.fromValue=@0;source.toValue=@2;source.duration=duration;
    SCNAnimation *animation=[SCNAnimation animationWithCAAnimation:source];
    [rig addAnimationPlayer:[SCNAnimationPlayer animationPlayerWithAnimation:animation] forKey:@"take"];
    NSCAssert([scene writeToURL:url options:nil delegate:nil progressHandler:nil],@"Write synthetic authored animation");
}

int main(void) {
    @autoreleasepool {
        NSURL *temp=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
                     URLByAppendingPathComponent:NSUUID.UUID.UUIDString isDirectory:YES];
        NSCAssert([NSFileManager.defaultManager createDirectoryAtURL:temp withIntermediateDirectories:YES attributes:nil error:NULL],@"Fixture folder");
        NSURL *url=[temp URLByAppendingPathComponent:@"motion.scn"];
        WriteTake(url,1.5);
        SkeletalClipLibrary *library=[SkeletalClipLibrary new];
        NSError *error=nil;
        SkeletalClip *a=[library clipAtURL:url armature:@"Armature" looping:YES blendDuration:.14 trackKey:@"walk" usesPlayerClock:NO error:&error];
        SkeletalClip *b=[library clipAtURL:url armature:@"Armature" looping:YES blendDuration:.14 trackKey:@"walk" usesPlayerClock:NO error:&error];
        SkeletalClip *finite=[library clipAtURL:url armature:@"Armature" looping:NO blendDuration:.14 trackKey:@"walk" usesPlayerClock:NO error:&error];
        SkeletalClip *fade=[library clipAtURL:url armature:@"Armature" looping:YES blendDuration:.25 trackKey:@"walk" usesPlayerClock:NO error:&error];
        SkeletalClip *otherKey=[library clipAtURL:url armature:@"Armature" looping:YES blendDuration:.14 trackKey:@"run" usesPlayerClock:NO error:&error];
        SkeletalClip *clocked=[library clipAtURL:url armature:@"Armature" looping:YES blendDuration:.14 trackKey:@"walk" usesPlayerClock:YES error:&error];
        NSCAssert(a && a==b && a!=finite && a!=fade && a!=otherKey && a!=clocked && !error,@"Only exact playback variants share a source clip");
        NSCAssert(fabs(a.duration-1.5)<1e-6 && [a.key isEqual:@"walk"] && !a.usesPlayerClock &&
                  [otherKey.key isEqual:@"run"] && clocked.usesPlayerClock,@"Preserve source duration, explicit track key and clock mode");
        error=nil;
        NSCAssert(![library clipAtURL:url armature:@"missing" looping:YES blendDuration:.14 trackKey:@"walk" usesPlayerClock:NO error:&error] && error,@"Missing armature must fail closed");
        SCNNode *first=[SCNNode node],*second=[SCNNode node],*third=[SCNNode node];
        SkeletalPlayer *p=[[SkeletalPlayer alloc]initWithNode:first clips:@{@0:a}];
        SkeletalPlayer *q=[[SkeletalPlayer alloc]initWithNode:second clips:@{@0:b}];
        SkeletalPlayer *r=[[SkeletalPlayer alloc]initWithNode:third clips:@{@0:finite}];
        [p applyFrame:(SkeletalFrame){0,1.8}];[q applyFrame:(SkeletalFrame){0,.8}];[r applyFrame:(SkeletalFrame){0,1.8}];
        SCNAnimationPlayer *pp=[first animationPlayerForKey:@"walk"],*qq=[second animationPlayerForKey:@"walk"],*rr=[third animationPlayerForKey:@"walk"];
        NSCAssert(pp && qq && pp!=qq && pp.animation!=qq.animation && fabs(pp.animation.timeOffset-.3)<1e-6 &&
                  fabs(qq.animation.timeOffset-.8)<1e-6 && fabs(rr.animation.timeOffset-1.5)<1e-6,@"Actor-local playback and loop/clamp endpoints");
        [p applyFrame:(SkeletalFrame){0,.1}];
        NSCAssert(fabs(pp.animation.timeOffset-.1)<1e-6 && fabs(qq.animation.timeOffset-.8)<1e-6,@"One actor does not mutate another");
        ManualPresentation(a,otherKey,clocked);
        __weak SkeletalClip *expired;
        @autoreleasepool {
            SkeletalClip *temporary=[library clipAtURL:url armature:@"Armature" looping:NO blendDuration:.53 trackKey:nil usesPlayerClock:NO error:NULL];
            NSCAssert(temporary,@"An independent unused variant");
            expired=temporary;
        }
        NSCAssert(!expired,@"The index cannot keep an unused clip alive");
        // New source generation under the same name must not mutate
        // live recipes and must not return the stale old animation.
        NSURL *replacement=[temp URLByAppendingPathComponent:@"replacement.scn"];
        WriteTake(replacement,2.0);
        NSCAssert([NSFileManager.defaultManager removeItemAtURL:url error:NULL] &&
                  [NSFileManager.defaultManager moveItemAtURL:replacement toURL:url error:NULL],@"Change the generated fixture in place");
        SkeletalClip *new=[library clipAtURL:url armature:@"Armature" looping:YES blendDuration:.14 trackKey:@"walk" usesPlayerClock:NO error:NULL];
        NSCAssert(new && new!=a && fabs(new.duration-2.0)<1e-6 && fabs(a.duration-1.5)<1e-6,@"Source generation invalidation");
        NSCAssert([NSFileManager.defaultManager removeItemAtURL:temp error:NULL],@"Remove only generated fixtures");
        puts("PASS: file-backed clip registration, complete playback variants, actor-local clocks, weak ownership and source replacement");
    }
}
