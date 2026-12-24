#import "Checks.h"
#import "LocalPreviewStorage.h"
#include <unistd.h>

static NSArray *CheckpointDefinitions(void) {
    // Deliberately small authored campaign; real stock map is not needed to
    // verify the mission codec. Tests never open the user's save directory.
    NSArray *source=@[
      @{@"id":@"tip",@"title":@"Tip",@"steps":@[
          @{@"kind":@"talk",@"target":@"contact",@"objective":@"Get tip"},
          @{@"kind":@"arrive",@"zone":@[@0,@0],@"radius":@1,@"objective":@"Finish tip"}]},
      @{@"id":@"choice",@"title":@"Choose press",@"steps":@[
          @{@"kind":@"arrive",@"radius":@1,@"objective":@"Choose",@"options":@[
              @{@"zone":@[@5,@10],@"text":@"Press A"},
              @{@"zone":@[@8,@10],@"text":@"Press B"}]}]},
      @{@"id":@"delivery",@"title":@"Delivery",@"timeLimit":@60,@"steps":@[
          @{@"kind":@"load",@"radius":@2,@"objective":@"Load bundles"},
          @{@"kind":@"arrive",@"radius":@1,@"minimum":@2,@"stop":@YES,@"requireVehicle":@YES,
            @"objective":@"Deliver",@"bonus":@"Two done",@"ending":@"Full ending",@"options":@[
              @{@"zone":@[@20,@20],@"text":@"One served",@"name":@"One"},
              @{@"zone":@[@30,@20],@"text":@"Two served",@"name":@"Two"},
              @{@"zone":@[@40,@20],@"text":@"Three served",@"name":@"Three"}]}]}
    ];
    NSError *error=nil;
    NSData *data=[NSJSONSerialization dataWithJSONObject:source options:0 error:&error];
    NSArray *definitions=HDecodeMissions(data,[NSSet setWithObject:@"contact"],[NSSet setWithObject:@"parked-192"],NO,&error);
    HCheck(definitions.count==3 && !error);return definitions;
}
static BOOL Event(HMissionLog *log,NSString *kind,NSString *actor,simd_float2 point,BOOL driving,float time) {
    return [log record:kind actor:actor position:point driving:driving speed:0 actors:nil time:time permitsZone:^BOOL(NSDictionary *zone){(void)zone;return YES;}];
}
static BOOL Load(HMissionLog *log,simd_float2 point,float time) {
    return Event(log,@"load",@"parked-192",point,YES,time);
}
static BOOL Delivery(HMissionLog *log,simd_float2 point,float time) {
    return Event(log,@"arrive",@"parked-192",point,YES,time);
}
static NSDictionary *Replacing(NSDictionary *row,NSString *key,id value) {
    NSMutableDictionary *copy=[row mutableCopy];
    if(value)copy[key]=value;else [copy removeObjectForKey:key];
    return copy;
}
static void RejectBoundary(HMissionLog *running,id raw) {
    NSInteger mission=running.missionIndex,step=running.stepIndex;
    NSDictionary *press=running.press;
    NSError *error=nil;
    HCheck(![running restoredBoundary:raw time:42 error:&error] && error);
    HCheck(running.missionIndex==mission && running.stepIndex==step && running.press==press);
}
static NSDictionary *CheckMissionCodec(NSArray *definitions) {
    HMissionLog *log=[[HMissionLog alloc]initWithDefinitions:definitions];
    HCheck(!log.completedBoundary);
    HCheck(Event(log,@"talk",@"contact",0,NO,1));
    HCheck(log.stepIndex==1&&!log.completedBoundary);
    HCheck(Event(log,@"arrive",nil,0,NO,2));
    NSDictionary *tip=log.completedBoundary;
    HCheck([tip isEqual:@{@"completed":@1,@"after":@"tip"}]);
    HCheck(Event(log,@"arrive",nil,(simd_float2){8,10},NO,5));
    NSDictionary *choice=log.completedBoundary;
    HCheck([choice[@"after"] isEqual:@"choice"]&&[choice[@"completed"] intValue]==2);
    HCheck([choice[@"press"] isEqual:@{@"mission":@"choice",@"step":@0,@"option":@1}]);
    HCheck(log.press==definitions[1][@"steps"][0][@"options"][1]);
    HCheck(!Load(log,(simd_float2){5,10},6)&&!log.loadedCar);
    HCheck(Load(log,(simd_float2){8,10},7)&&!log.completedBoundary);
    HCheck(Delivery(log,(simd_float2){20,20},8)&&!log.completedBoundary&&log.pending.count==2);
    // Cold resume is a new log with the original authored choice object,
    // new empty timed attempt, and no loaded-car/partial-delivery state.
    NSError *error=nil;
    HMissionLog *cold=[log restoredBoundary:choice time:500 error:&error];
    HCheck(cold&&!error&&cold!=log&&cold.missionIndex==2&&cold.stepIndex==0);
    HCheck(!cold.loadedCar&&cold.press==definitions[1][@"steps"][0][@"options"][1]&&[cold.step[@"kind"] isEqual:@"load"]);
    HCheck([cold promptAt:500]&&[[cold promptAt:500] containsString:@"Press B"]);
    HCheck(![cold retryIfExpiredAt:1000]); // saved clock does not consume new attempt
    HCheck(!Load(cold,(simd_float2){5,10},501));
    HCheck(Load(cold,(simd_float2){8,10},502));
    HCheck([cold.loadedCar isEqual:@"parked-192"]&&!cold.completedBoundary);
    HCheck(![cold record:@"arrive" actor:@"other-car" position:(simd_float2){20,20} driving:YES speed:0 actors:nil time:503 permitsZone:^BOOL(NSDictionary *zone){(void)zone;return YES;}]);
    HCheck(Delivery(cold,(simd_float2){20,20},503));
    HCheck(![cold retryIfExpiredAt:561]&&[cold retryIfExpiredAt:562]);
    HCheck(cold.stepIndex==0&&!cold.loadedCar&&!cold.canFinish);
    HCheck(Load(cold,(simd_float2){8,10},563));
    HCheck(Delivery(cold,(simd_float2){30,20},564));
    HCheck(Delivery(cold,(simd_float2){20,20},565)&&cold.canFinish);
    [cold finishAt:566];
    NSDictionary *partial=cold.completedBoundary;
    HCheck(partial && !cold.step && !cold.fullDelivery);
    HCheck([partial[@"delivery"][@"visits"] isEqual:@[@1,@0]]);
    HMissionLog *partialCold=[cold restoredBoundary:partial time:700 error:&error];
    HCheck(partialCold&&partialCold.missionIndex==definitions.count&&!partialCold.step&&!partialCold.fullDelivery);
    HCheck([[partialCold promptAt:700] isEqual:@"Press B\nTwo served\nOne served"]);
    HCheck([partialCold completedBoundary]&&[[partialCold completedBoundary] isEqual:partial]);
    HMissionLog *full=[log restoredBoundary:choice time:800 error:&error];
    HCheck(Load(full,(simd_float2){8,10},801));
    HCheck(Delivery(full,(simd_float2){40,20},802));
    HCheck(Delivery(full,(simd_float2){20,20},803));
    HCheck(Delivery(full,(simd_float2){30,20},804)&&full.fullDelivery&&!full.step);
    NSDictionary *complete=full.completedBoundary;
    HMissionLog *fullCold=[log restoredBoundary:complete time:900 error:&error];
    HCheck(fullCold&&fullCold.fullDelivery&&!fullCold.step);
    HCheck([[fullCold promptAt:900] isEqual:@"Press B\nThree served\nOne served\nTwo served\nFull ending"]);
    HCheck([[fullCold completedBoundary] isEqual:complete]);
    HCheck([[[fullCold copy] completedBoundary] isEqual:complete]);

    for(id malformed in @[@YES,@1.5,@-1,@4,@(9007199254740992.0),@"2",NSNull.null])
        RejectBoundary(log,Replacing(choice,@"completed",malformed));
    for(id malformed in @[@[],@"bad",@1,@{},NSNull.null,Replacing(choice[@"press"],@"option",@2),
                           Replacing(choice[@"press"],@"mission",@"tip"),Replacing(choice[@"press"],@"step",@1)])
        RejectBoundary(log,Replacing(choice,@"press",malformed));
    RejectBoundary(log,Replacing(choice,@"press",nil));
    RejectBoundary(log,Replacing(choice,@"after",@"tip"));
    RejectBoundary(log,Replacing(choice,@"unknown",@1));
    RejectBoundary(log,@[@"not",@"a",@"record"]);
    RejectBoundary(log,Replacing(complete,@"delivery",nil));
    for(id malformed in @[@[],@"bad",@1,@{},NSNull.null,
                           Replacing(complete[@"delivery"],@"visits",@[@0]),
                           Replacing(complete[@"delivery"],@"visits",@[@1,@1]),
                           Replacing(complete[@"delivery"],@"visits",@[@1,@3]),
                           Replacing(complete[@"delivery"],@"visits",@"three"),
                           Replacing(complete[@"delivery"],@"press",@1),
                           Replacing(complete[@"delivery"],@"mission",@"choice")])
        RejectBoundary(log,Replacing(complete,@"delivery",malformed));
    HCheck(![log restoredBoundary:choice time:NAN error:&error]&&error);
    HCheck(log.stepIndex==1 && log.pending.count==2); // failed restores left live attempt intact
    puts("PASS: cold mission cursor, authored press choice, timed retry, minimum/full endings and malformed-boundary rejection.");
    return complete;
}
static NSData *ReadFile(NSURL *url) { return [NSData dataWithContentsOfURL:url]; }
static void CheckStorage(NSArray *definitions,NSDictionary *progress) {
    NSString *identity=HCheckpointIdentity(definitions,@"smena");
    NSString *other=HCheckpointIdentity(definitions,@"other-survey");
    NSArray *roundTrip=[NSJSONSerialization JSONObjectWithData:
        [NSJSONSerialization dataWithJSONObject:definitions options:0 error:nil] options:0 error:nil];
    HCheck(identity.length==64&&[identity isEqual:HCheckpointIdentity(roundTrip,@"smena")]);
    HCheck(other.length==64&&![identity isEqual:other]);
    HCheck(![identity isEqual:HCheckpointIdentity(@[],@"smena")]);
    HCheck(![[HCheckpointStore alloc]initWithIdentity:@"../bad" directory:nil]);
    NSFileManager *files=NSFileManager.defaultManager;
    NSURL *root=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:[@"HarborCheckpointTests-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSURL *directory=[root URLByAppendingPathComponent:@"checkpoints" isDirectory:YES];
    NSURL *backup=[root URLByAppendingPathComponent:@"displaced" isDirectory:YES];
    NSError *error=nil;
    HCheck([files createDirectoryAtURL:root withIntermediateDirectories:YES attributes:nil error:&error]);
    @try {
        HCheckpointStore *store=[[HCheckpointStore alloc]initWithIdentity:identity directory:directory];
        HCheckpointStore *otherStore=[[HCheckpointStore alloc]initWithIdentity:other directory:directory];
        HCheck(store&&otherStore);
        error=nil;HCheck(![store read:&error]&&!error);
        NSDictionary *good=@{@"progress":progress,@"elapsed":@804.0,@"player":@{@"position":@[@3,@7],@"yaw":@1.2}};
        HCheck([store write:good error:&error]&&!error);
        NSURL *file=[directory URLByAppendingPathComponent:[identity stringByAppendingPathExtension:@"json"]];
        NSURL *otherFile=[directory URLByAppendingPathComponent:[other stringByAppendingPathExtension:@"json"]];
        NSData *bytes=ReadFile(file);
        HCheck(bytes.length>100&&bytes.length<4096);
        HCheckpointStore *cold=[[HCheckpointStore alloc]initWithIdentity:identity directory:directory];
        HCheck([[cold read:&error] isEqual:good]&&!error);
        HCheck(![otherStore read:&error]&&!error);
        NSDictionary *later=Replacing(good,@"elapsed",@1000.0);
        HCheck([otherStore write:later error:&error]);
        NSData *otherBytes=ReadFile(otherFile);
        HCheck(otherBytes.length>0&&![otherBytes isEqual:bytes]);

        // Both deterministic validation errors leave the actual previous file.
        error=nil;HCheck(![store write:@{@"invalid":[NSDate date]} error:&error]&&error&&[ReadFile(file) isEqual:bytes]);
        NSString *huge=[@"" stringByPaddingToLength:40000 withString:@"x" startingAtIndex:0];
        error=nil;HCheck(![store write:@{@"huge":huge} error:&error]&&error&&[ReadFile(file) isEqual:bytes]);
        // Genuine atomic-write denial: a non-root runner cannot create an
        // auxiliary file or replace the destination in a read-only folder.
        if(geteuid()!=0) {
            HCheck([files setAttributes:@{NSFilePosixPermissions:@0555} ofItemAtPath:directory.path error:nil]);
            error=nil;BOOL written=[store write:later error:&error];
            HCheck([files setAttributes:@{NSFilePosixPermissions:@0700} ofItemAtPath:directory.path error:nil]);
            HCheck(!written&&error&&[ReadFile(file) isEqual:bytes]);
        }
        // Root-independent I/O failure: block parent creation without
        // deleting the real previously saved bytes, then restore directory.
        HCheck([files moveItemAtURL:directory toURL:backup error:nil]);
        NSURL *blocked=[NSURL fileURLWithPath:directory.path isDirectory:NO];
        HCheck([@"not a directory" writeToURL:blocked atomically:YES encoding:NSUTF8StringEncoding error:nil]);
        error=nil;BOOL written=[store write:later error:&error];
        HCheck([files removeItemAtURL:blocked error:nil]);
        HCheck([files moveItemAtURL:backup toURL:directory error:nil]);
        HCheck(!written&&error&&[ReadFile(file) isEqual:bytes]);

        // Only disposable test file is intentionally corrupted; reader
        // rejects without touching a running log or overwriting anything.
        for(NSData *bad in @[
            [@"{\"version\":" dataUsingEncoding:NSUTF8StringEncoding],
            otherBytes,
            [NSJSONSerialization dataWithJSONObject:@{@"version":@2,@"identity":identity,@"world":good} options:0 error:nil],
            [NSJSONSerialization dataWithJSONObject:@{@"version":@YES,@"identity":identity,@"world":good} options:0 error:nil],
            [NSJSONSerialization dataWithJSONObject:@{@"version":@1,@"identity":identity,@"world":good,@"extra":@1} options:0 error:nil],
            [NSMutableData dataWithLength:32769]
        ]){
            HCheck([bad writeToURL:file options:NSDataWritingAtomic error:nil]);
            error=nil;HCheck(![cold read:&error]&&error&&[ReadFile(file) isEqual:bad]);
        }
        HCheck([bytes writeToURL:file options:NSDataWritingAtomic error:nil]);
        NSURL *displaced=[directory URLByAppendingPathComponent:@"original.json"];
        HCheck([files moveItemAtURL:file toURL:displaced error:nil]);
        HCheck([files createSymbolicLinkAtURL:file withDestinationURL:displaced error:nil]);
        error=nil;HCheck(![cold read:&error]&&error);
        error=nil;HCheck(![store write:later error:&error]&&error&&[ReadFile(displaced) isEqual:bytes]);
        HCheck([files removeItemAtURL:file error:nil]&&[files moveItemAtURL:displaced toURL:file error:nil]);
        error=nil;HCheck([[cold read:&error] isEqual:good]&&!error);
        HCheck([store write:later error:&error]&&[[cold read:&error] isEqual:later]); // atomic replacement
        HCheck(![ReadFile(file) isEqual:bytes]);
        HCheck([store clear:&error]&&[store clear:&error]);
        error=nil;HCheck(![store read:&error]&&!error);
        HCheck([[otherStore read:&error] isEqual:later]&&[ReadFile(otherFile) isEqual:otherBytes]);
    } @finally {
        [files setAttributes:@{NSFilePosixPermissions:@0700} ofItemAtPath:directory.path error:nil];
        [files removeItemAtURL:root error:nil];
    }
    puts("PASS: isolated campaign identity and cold store round-trip, actual atomic replacement and I/O failure, malformed/truncated/foreign/oversize/symlink rejection, reset isolation.");
}
static void CheckPreviewStorage(NSArray *definitions,NSDictionary *progress) {
    NSFileManager *files=NSFileManager.defaultManager;
    NSURL *root=[[NSURL fileURLWithPath:NSTemporaryDirectory() isDirectory:YES]
        URLByAppendingPathComponent:[@"HarborPrivateCheckpoints-" stringByAppendingString:NSUUID.UUID.UUIDString] isDirectory:YES];
    root=root.URLByResolvingSymlinksInPath;
    NSString *identity=HCheckpointIdentity(definitions,@"smena");
    NSString *name=[identity stringByAppendingPathExtension:@"json"];
    NSURL *a=LocalPreviewDirectory(root,@"HarborDistrict",@"com.corepunch.harbor.qa-a");
    NSURL *b=LocalPreviewDirectory(root,@"HarborDistrict",@"com.corepunch.harbor.qa-b");
    HCheck(a&&b&&![a isEqual:b]&&!LocalPreviewDirectory(root,@"HarborDistrict",@"../foreign"));
    NSURL *release=[[root URLByAppendingPathComponent:@"com.corepunch.harbor.qa-a" isDirectory:YES]
        URLByAppendingPathComponent:@"HarborDistrict" isDirectory:YES];
    NSURL *releaseFile=[release URLByAppendingPathComponent:name];
    NSData *sentinel=[@"Release sentinel" dataUsingEncoding:NSUTF8StringEncoding];
    HCheck([files createDirectoryAtURL:release withIntermediateDirectories:YES attributes:nil error:nil]);
    HCheck([sentinel writeToURL:releaseFile atomically:YES]);
    @try {
        HCheckpointStore *first=[[HCheckpointStore alloc]initWithIdentity:identity directory:a strictDirectory:YES];
        HCheckpointStore *second=[[HCheckpointStore alloc]initWithIdentity:identity directory:b strictDirectory:YES];
        NSError *error=nil;
        HCheck(first&&second&&![first read:&error]&&!error);
        HCheck([first write:@{@"progress":progress} error:&error]&&!error);
        HCheckpointStore *cold=[[HCheckpointStore alloc]initWithIdentity:identity directory:a strictDirectory:YES];
        HCheck([[cold read:&error] isEqual:@{@"progress":progress}]&&!error);
        HCheck(![second read:&error]&&!error&&[ReadFile(releaseFile) isEqual:sentinel]);
        NSURL *redirect=[b URLByAppendingPathComponent:name];
        HCheck([files createSymbolicLinkAtURL:redirect withDestinationURL:releaseFile error:nil]);
        HCheck(![[HCheckpointStore alloc]initWithIdentity:identity directory:b strictDirectory:YES]);
        error=nil;HCheck(![second read:&error]&&error);
        error=nil;HCheck(![second write:@{} error:&error]&&error);
        error=nil;HCheck(![second clear:&error]&&error&&[ReadFile(releaseFile) isEqual:sentinel]);
        HCheck([files removeItemAtURL:redirect error:nil]);
        HCheck([files createDirectoryAtURL:redirect withIntermediateDirectories:YES attributes:nil error:nil]);
        HCheck(![[HCheckpointStore alloc]initWithIdentity:identity directory:b strictDirectory:YES]);
        HCheck([files removeItemAtURL:b error:nil]);
        HCheck([files createSymbolicLinkAtURL:b withDestinationURL:release error:nil]);
        HCheck(!LocalPreviewDirectory(root,@"HarborDistrict",@"com.corepunch.harbor.qa-b"));
        HCheck(![[HCheckpointStore alloc]initWithIdentity:identity directory:b strictDirectory:YES]);
        HCheck([ReadFile(releaseFile) isEqual:sentinel]);
    } @finally {[files removeItemAtURL:root error:nil];}
    puts("PASS: explicitly selected local preview has distinct cold checkpoint storage; regular-file/location enforcement and release sentinel isolation.");
}
void HCheckCheckpoints(void) {
    @autoreleasepool {
        NSArray *definitions=CheckpointDefinitions();
        NSDictionary *progress=CheckMissionCodec(definitions);
        CheckStorage(definitions,progress);
        CheckPreviewStorage(definitions,progress);
    }
}
