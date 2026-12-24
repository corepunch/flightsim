#import "Checks.h"
#import "../cgame/HCharacterAnimation.h"
#import "../cgame/HCharacterVisual.h"
#import "Shared.h"

// A streaming native oracle for independently computed expectations. The
// executable contains no retail source record, bone name or rig-specific
// count. A caller supplies an explicit validated owner-local manifest. It
// emits only the sampled runtime buffers, never changes any source packet.
static NSDictionary *ReadPlist(NSString *root, NSDictionary *row) {
    NSDictionary *doc = [NSDictionary dictionaryWithContentsOfFile:[root stringByAppendingPathComponent:row[@"file"]]];
    HCheck(doc);
    return doc;
}
static void Stream(NSData *data) {
    HCheck(data && fwrite(data.bytes,1,data.length,stdout)==data.length);
}
int main(int argc,const char **argv) { @autoreleasepool {
    HCheck(argc==2);FSSetGame(@"HarborDistrict");
    NSString *path=@(argv[1]), *root=path.stringByDeletingLastPathComponent;
    HCheck([NSProcessInfo.processInfo.environment[@"HARBOR_LOCAL_CHARACTER_PACK"] isEqual:path]);
    // Test the same strict loader as the normal game before reading any
    // profile, including ordered bind signatures and SHA256-pinned streams.
    NSError *error=nil;HCheck(HPrepareCharacterVisuals(&error));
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
        NSMutableDictionary *families=[@{@"default":ordinary.copy}mutableCopy];
        for (NSString *motion in doc[@"motionSets"]) {
            NSMutableDictionary *selected=ordinary.mutableCopy;
            NSDictionary *rows=doc[@"motionSets"][motion];
            for (NSString *semantic in rows) {
                SkeletalOffsetClip *clip=[[SkeletalOffsetClip alloc]initWithSemantic:semantic rig:rig record:rows[semantic]];
                HCheck(clip&&ordinary[semantic]);selected[semantic]=clip;
            }
            families[motion]=selected.copy;
        }
        clips[key]=families.copy;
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
            SkeletalOffsetClip *clip=clips[rigKey][row[@"motionSet"]?:@"default"][semantic];HCheck(clip.looping);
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
