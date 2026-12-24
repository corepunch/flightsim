#import "../cgame/Driftline.h"
#import "Shared.h"
#import "World.h"
#import <Cocoa/Cocoa.h>

#define CHECK(x) do { if(!(x)) { fprintf(stderr,"FAIL %d: %s\n",__LINE__,#x);exit(1); } } while(0)
@interface DWorld (PreviewSaveWitness)
- (NSURL *)saveURL;
- (void)save;
@end

int main(void) { @autoreleasepool {
    FSSetGame(@"Driftline");EngineRegisterPackages(EngineRegistry.shared);
    NSURL *testRoot=[NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString] isDirectory:YES];
    NSString *firstID=@"com.corepunch.driftline.test-preview-a",*secondID=@"com.corepunch.driftline.test-preview-b";
    NSURL *a=DLocalPreviewSaveDirectory(testRoot,firstID),*b=DLocalPreviewSaveDirectory(testRoot,secondID);
    CHECK(a && b && ![a isEqual:b] && !DLocalPreviewSaveDirectory(testRoot,@"../escape"));
    CHECK([a.path isEqual:[[testRoot.URLByResolvingSymlinksInPath.path stringByAppendingPathComponent:@"DriftlineLocalCharacterPreviews"] stringByAppendingPathComponent:firstID]]);
    // A sentinel release-style save inside our disposable test root must not
    // be selected by either separately named preview, even on a cold reload.
    NSURL *release=[testRoot URLByAppendingPathComponent:@"Driftline" isDirectory:YES];
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:release withIntermediateDirectories:YES attributes:nil error:NULL]);
    NSData *sentinel=[@"release-sentinel-not-a-career" dataUsingEncoding:NSUTF8StringEncoding];
    NSURL *sentinelURL=[release URLByAppendingPathComponent:@"save.json"];
    CHECK([sentinel writeToURL:sentinelURL atomically:YES]);
    DTrade *trade=[DTrade loadDefault:NULL];CHECK(trade);
    DWorld *first=[[DWorld alloc]initWithTrade:trade saveDirectory:a];
    CHECK(first && [first.saveURL isEqual:[a URLByAppendingPathComponent:@"save.json"]] &&
          trade.ledger.credits==600 && [first.interior isEqual:@"drift"]);
    // Real existing commerce, actual owned fleet and monetary state.
    CHECK([trade buy:@"food" tonnes:1 at:@"drift" error:NULL]);
    NSDictionary *expected=first.careerState;
    [first save];
    CHECK([first.saveURL checkResourceIsReachableAndReturnError:NULL]);
    DWorld *reloaded=[[DWorld alloc]initWithTrade:[DTrade loadDefault:NULL] saveDirectory:a];
    CHECK(reloaded && [reloaded.careerState isEqual:expected] && reloaded.trade.ledger.credits<600);
    DWorld *separate=[[DWorld alloc]initWithTrade:[DTrade loadDefault:NULL] saveDirectory:b];
    CHECK(separate && separate.trade.ledger.credits==600 && ![separate.saveURL checkResourceIsReachableAndReturnError:NULL]);
    CHECK([[NSData dataWithContentsOfURL:sentinelURL] isEqual:sentinel]);
    // A redirect created in an explicit preview is refused, not used to read
    // or overwrite a release-style file. Both worlds remain on the same
    // isolated test root, entirely outside the actual user's career.
    NSURL *redirect=[b URLByAppendingPathComponent:@"save.json"];
    CHECK([NSFileManager.defaultManager createSymbolicLinkAtURL:redirect withDestinationURL:sentinelURL error:NULL]);
    CHECK(![[DWorld alloc]initWithTrade:[DTrade loadDefault:NULL] saveDirectory:b]);
    [separate save];CHECK([[NSData dataWithContentsOfURL:sentinelURL] isEqual:sentinel]);
    CHECK([NSFileManager.defaultManager removeItemAtURL:redirect error:NULL]);
    CHECK([NSFileManager.defaultManager createDirectoryAtURL:redirect withIntermediateDirectories:YES attributes:nil error:NULL]);
    CHECK(![[DWorld alloc]initWithTrade:[DTrade loadDefault:NULL] saveDirectory:b]);
    CHECK(![[DWorld alloc]initWithTrade:[DTrade loadDefault:NULL] saveDirectory:sentinelURL]);
    CHECK([NSFileManager.defaultManager removeItemAtURL:testRoot error:NULL]);
    puts("PASS actual cold preview career save/reload and real paid goods, distinct bundle directories, release sentinel untouched, malformed explicit location fails closed.");
    return 0;
}}
